/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-12-26 by philou
 *
 * Writes scanned pages as a PDF file
 */

#include <stdlib.h>
#include <zlib.h>
#import <AppKit/AppKit.h>
#import "PDFWriter.h"
#import "ScannedPage.h"

static const float jpegQuality = 0.85;

/* A4, and the largest page PDF viewers must accept, in points. */
static const double a4Width = 595.28, a4Height = 841.89;
static const double maxPageSize = 14400;

/* Objects 1 and 2 are the catalog and the page tree; each page then has
   three: the page, its content and its image. */
#define PAGE_OBJECT(i) (3 + 3 * (i))

static void append_format(NSMutableData *out, NSString *format, ...)
{
  va_list ap;
  NSString *s;

  va_start(ap, format);
  s = [[NSString alloc] initWithFormat:format arguments:ap];
  va_end(ap);
  [out appendData:[s dataUsingEncoding:NSASCIIStringEncoding]];
  [s release];
}

/* A PDF number. Made from integers, so that no locale can put a comma
   in it. */
static NSString *pdf_number(double value)
{
  long hundredths = (long)(value * 100 + 0.5);

  return [NSString stringWithFormat:@"%ld.%02ld", hundredths / 100,
		   hundredths % 100];
}

/* The size of the page in points. */
static NSSize page_size(ScannedPage *page)
{
  NSBitmapImageRep *rep = [page image];
  NSSize size = [rep size];
  double w = [rep pixelsWide], h = [rep pixelsHigh], scale;

  if ([page dpi] > 0 && size.width >= 1 && size.height >= 1
      && size.width <= maxPageSize && size.height <= maxPageSize)
    return size;
  /* Unknown resolution: fit the image to A4, upright or on its side. */
  scale = w > h ? MIN(a4Height / w, a4Width / h)
    : MIN(a4Width / w, a4Height / h);
  return NSMakeSize(MAX(1, w * scale), MAX(1, h * scale));
}

/*
 * The image as zlib-compressed rows of 1-bit pixels (1 is white), or
 * nil if it has any pixel that is neither black nor white.
 */
static NSData *black_and_white_data(NSBitmapImageRep *rep)
{
  NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], x, y, c;
  NSInteger spp = [rep samplesPerPixel], rowBytes = (w + 7) / 8;
  const unsigned char *src;
  unsigned char *dst;
  NSMutableData *bits = [NSMutableData dataWithLength:rowBytes * h];
  NSMutableData *out;
  uLongf length;

  dst = [bits mutableBytes];
  for (y = 0; y < h; y++, dst += rowBytes) {
    src = [rep bitmapData] + y * [rep bytesPerRow];
    for (x = 0; x < w; x++, src += spp) {
      if (src[0] != 0 && src[0] != 255)
	return nil;
      for (c = 1; c < spp; c++)
	if (src[c] != src[0])
	  return nil;
      if (src[0])
	dst[x / 8] |= 0x80 >> (x % 8);
    }
  }
  length = compressBound([bits length]);
  out = [NSMutableData dataWithLength:length];
  if (compress2([out mutableBytes], &length, [bits bytes], [bits length],
		Z_BEST_COMPRESSION) != Z_OK)
    return nil;
  [out setLength:length];
  return out;
}

/* Appends the image as object number. Returns NO if it cannot be
   encoded. */
static BOOL append_image(NSMutableData *out, NSBitmapImageRep *rep, int number)
{
  NSData *data = black_and_white_data(rep);
  NSString *space = @"DeviceGray", *filter = @"FlateDecode";
  int bits = 1;

  if (!data) {
    bits = 8;
    filter = @"DCTDecode";
    if ([rep samplesPerPixel] == 3)
      space = @"DeviceRGB";
    data = [rep representationUsingType:NSJPEGFileType
			     properties:[NSDictionary dictionaryWithObject:
							[NSNumber numberWithFloat:jpegQuality]
								    forKey:NSImageCompressionFactor]];
  }
  if (![data length])
    return NO;
  append_format(out, @"%d 0 obj\n<< /Type /XObject /Subtype /Image"
		@" /Width %ld /Height %ld /ColorSpace /%@ /BitsPerComponent %d"
		@" /Filter /%@ /Length %lu >>\nstream\n",
		number, (long)[rep pixelsWide], (long)[rep pixelsHigh], space,
		bits, filter, (unsigned long)[data length]);
  [out appendData:data];
  append_format(out, @"\nendstream\nendobj\n");
  return YES;
}

NSData *pdf_with_pages(NSArray *pages)
{
  NSMutableData *out = [NSMutableData data];
  int count = [pages count], objects = PAGE_OBJECT(count), i, n;
  unsigned long *offsets, xref;   /* where each object starts */
  BOOL ok = YES;

  if (count == 0)
    return nil;
  offsets = calloc(objects, sizeof(*offsets));
  if (!offsets)
    return nil;
  /* The comment's high bytes mark the file as binary. */
  append_format(out, @"%%PDF-1.4\n");
  [out appendBytes:"%\xe2\xe3\xcf\xd3\n" length:6];

  offsets[1] = [out length];
  append_format(out, @"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");
  offsets[2] = [out length];
  append_format(out, @"2 0 obj\n<< /Type /Pages /Count %d /Kids [", count);
  for (i = 0; i < count; i++)
    append_format(out, @" %d 0 R", PAGE_OBJECT(i));
  append_format(out, @" ] >>\nendobj\n");

  for (i = 0; i < count && ok; i++) {
    CREATE_AUTORELEASE_POOL(pool);
    ScannedPage *page = [pages objectAtIndex:i];
    NSSize size = page_size(page);
    NSString *w = pdf_number(size.width), *h = pdf_number(size.height);
    NSString *content;

    n = PAGE_OBJECT(i);
    offsets[n] = [out length];
    append_format(out, @"%d 0 obj\n<< /Type /Page /Parent 2 0 R"
		  @" /MediaBox [ 0 0 %@ %@ ] /Contents %d 0 R"
		  @" /Resources << /XObject << /Im %d 0 R >> >> >>\nendobj\n",
		  n, w, h, n + 1, n + 2);
    /* Draws the image over the whole page. */
    content = [NSString stringWithFormat:@"q %@ 0 0 %@ 0 0 cm /Im Do Q", w, h];
    offsets[n + 1] = [out length];
    append_format(out, @"%d 0 obj\n<< /Length %lu >>\nstream\n%@\nendstream\nendobj\n",
		  n + 1, (unsigned long)[content length], content);
    offsets[n + 2] = [out length];
    ok = [page image] && append_image(out, [page image], n + 2);
    RELEASE(pool);
  }

  /* Each entry must be exactly 20 bytes long. */
  xref = [out length];
  append_format(out, @"xref\n0 %d\n0000000000 65535 f \n", objects);
  for (n = 1; n < objects; n++)
    append_format(out, @"%010lu 00000 n \n", offsets[n]);
  append_format(out, @"trailer\n<< /Size %d /Root 1 0 R >>\n"
		@"startxref\n%lu\n%%%%EOF\n", objects, xref);
  free(offsets);
  return ok ? out : nil;
}
