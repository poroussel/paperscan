/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-11-28 by philou
 *
 */

#include <ctype.h>
#import "ScannedPage.h"

/* CRC-32 as used by PNG chunks. */
static unsigned long png_crc(const unsigned char *buf, size_t len)
{
  unsigned long crc = 0xffffffffUL;
  size_t i;
  int k;

  for (i = 0; i < len; i++) {
    crc ^= buf[i];
    for (k = 0; k < 8; k++)
      crc = (crc >> 1) ^ (0xedb88320UL & -(crc & 1));
  }
  return crc ^ 0xffffffffUL;
}

static void put_be32(unsigned char *p, unsigned long v)
{
  p[0] = (v >> 24) & 0xff;
  p[1] = (v >> 16) & 0xff;
  p[2] = (v >> 8) & 0xff;
  p[3] = v & 0xff;
}

/*
 * Returns the PNG with a pHYs chunk recording dpi inserted after IHDR,
 * since GNUstep does not write one.
 */
static NSData *png_with_dpi(NSData *png, int dpi)
{
  /* 8-byte signature + IHDR chunk (4 length + 4 type + 13 data + 4 CRC) */
  const NSUInteger ihdrEnd = 8 + 25;
  unsigned char chunk[21];
  unsigned long ppm;
  NSMutableData *out;

  if (dpi <= 0 || [png length] < ihdrEnd)
    return png;
  ppm = (unsigned long)(dpi / 0.0254 + 0.5);   /* pixels per meter */
  put_be32(chunk, 9);
  memcpy(chunk + 4, "pHYs", 4);
  put_be32(chunk + 8, ppm);
  put_be32(chunk + 12, ppm);
  chunk[16] = 1;                               /* unit: meter */
  put_be32(chunk + 17, png_crc(chunk + 4, 13));

  out = [NSMutableData dataWithBytes:[png bytes] length:ihdrEnd];
  [out appendBytes:chunk length:sizeof(chunk)];
  [out appendBytes:(const unsigned char *)[png bytes] + ihdrEnd
	    length:[png length] - ihdrEnd];
  return out;
}

/*
 * Returns a copy of rep, an 8-bit meshed bitmap, turned 90 degrees
 * clockwise, keeping its resolution, or nil for other bitmaps.
 */
static NSBitmapImageRep *rotated_clockwise(NSBitmapImageRep *rep)
{
  NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
  NSInteger bpp = [rep bitsPerPixel] / 8;
  NSInteger srcRow = [rep bytesPerRow];
  const unsigned char *src = [rep bitmapData];
  unsigned char *dst;
  NSBitmapImageRep *out;
  NSInteger x, y;

  if ([rep bitsPerSample] != 8 || [rep isPlanar] || bpp <= 0)
    return nil;
  out = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:NULL
			pixelsWide:h
			pixelsHigh:w
		     bitsPerSample:8
		   samplesPerPixel:[rep samplesPerPixel]
			  hasAlpha:[rep hasAlpha]
			  isPlanar:NO
		    colorSpaceName:[rep colorSpaceName]
		       bytesPerRow:h * bpp
		      bitsPerPixel:bpp * 8];
  dst = [out bitmapData];
  /* Source pixel (x, y) lands at column h - 1 - y of row x. */
  for (y = 0; y < h; y++)
    for (x = 0; x < w; x++)
      memcpy(dst + x * h * bpp + (h - 1 - y) * bpp,
	     src + y * srcRow + x * bpp, bpp);
  [out setSize:NSMakeSize([rep size].height, [rep size].width)];
  return AUTORELEASE(out);
}

/*
 * Returns the part of rep, an 8-bit meshed bitmap, inside region (in
 * pixels, origin at the top-left), keeping its resolution, or nil for
 * other bitmaps or an empty region.
 */
static NSBitmapImageRep *cropped(NSBitmapImageRep *rep, NSRect region)
{
  NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
  NSInteger bpp = [rep bitsPerPixel] / 8;
  NSInteger srcRow = [rep bytesPerRow];
  NSInteger x0, y0, cw, ch, y;
  NSBitmapImageRep *out;
  unsigned char *dst;

  region = NSIntersectionRect(NSIntegralRect(region), NSMakeRect(0, 0, w, h));
  if ([rep bitsPerSample] != 8 || [rep isPlanar] || bpp <= 0
      || NSIsEmptyRect(region))
    return nil;
  x0 = NSMinX(region);
  y0 = NSMinY(region);
  cw = region.size.width;
  ch = region.size.height;
  out = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:NULL
			pixelsWide:cw
			pixelsHigh:ch
		     bitsPerSample:8
		   samplesPerPixel:[rep samplesPerPixel]
			  hasAlpha:[rep hasAlpha]
			  isPlanar:NO
		    colorSpaceName:[rep colorSpaceName]
		       bytesPerRow:cw * bpp
		      bitsPerPixel:bpp * 8];
  dst = [out bitmapData];
  for (y = 0; y < ch; y++)
    memcpy(dst + y * cw * bpp,
	   [rep bitmapData] + (y0 + y) * srcRow + x0 * bpp, cw * bpp);
  [out setSize:NSMakeSize([rep size].width * cw / w,
			  [rep size].height * ch / h)];
  return AUTORELEASE(out);
}

/*
 * Returns rep encoded for a file with the given extension: JPEG for
 * jpg/jpeg, LZW-compressed TIFF for tif/tiff, otherwise PNG with its
 * resolution recorded.
 */
static NSData *encoded(NSBitmapImageRep *rep, NSString *extension)
{
  NSString *ext = [extension lowercaseString];

  if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"])
    return [rep representationUsingType:NSJPEGFileType
			     properties:[NSDictionary dictionary]];
  if ([ext isEqualToString:@"tif"] || [ext isEqualToString:@"tiff"])
    return [rep TIFFRepresentationUsingCompression:NSTIFFCompressionLZW
					    factor:0];
  return png_with_dpi([rep representationUsingType:NSPNGFileType
					properties:[NSDictionary dictionary]],
		      (int)([rep pixelsWide] * 72.0 / [rep size].width + 0.5));
}

/* YES for the color spaces of gray bitmaps. */
static BOOL is_gray(NSString *space)
{
  return [space isEqualToString:NSCalibratedWhiteColorSpace]
    || [space isEqualToString:NSDeviceWhiteColorSpace]
    || [space isEqualToString:NSCalibratedBlackColorSpace]
    || [space isEqualToString:NSDeviceBlackColorSpace];
}

/*
 * Returns rep as an 8-bit meshed gray or RGB bitmap without alpha, the
 * only kind a page holds, keeping its size: samples of other depths are
 * scaled, "black" gray is inverted and transparent pixels are laid on
 * white. Other color spaces (CMYK...) go through NSColor.
 */
static NSBitmapImageRep *page_bitmap(NSBitmapImageRep *rep)
{
  NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
  NSInteger spp = [rep samplesPerPixel], bps = [rep bitsPerSample];
  NSString *space = [rep colorSpaceName];
  BOOL gray = is_gray(space);
  BOOL rgb = [space isEqualToString:NSCalibratedRGBColorSpace]
    || [space isEqualToString:NSDeviceRGBColorSpace];
  BOOL black = [space isEqualToString:NSCalibratedBlackColorSpace]
    || [space isEqualToString:NSDeviceBlackColorSpace];
  BOOL alpha = [rep hasAlpha];
  int channels = gray ? 1 : 3;
  NSInteger colors = spp - (alpha ? 1 : 0);
  /* Where the alpha sample is, depending on the bitmap format. */
  NSInteger alphaIndex = ([rep bitmapFormat] & NSAlphaFirstBitmapFormat) ? 0 : colors;
  NSInteger first = alphaIndex == 0 && alpha ? 1 : 0;
  double maxval = bps > 0 && bps < 32 ? (double)((1UL << bps) - 1) : 0;
  /* Premultiplied samples already hold the color times alpha. */
  BOOL premultiplied = alpha
    && !([rep bitmapFormat] & NSAlphaNonpremultipliedBitmapFormat);
  NSBitmapImageRep *out;
  unsigned char *dst;
  NSUInteger pixel[5];
  NSInteger x, y, c;

  if (w <= 0 || h <= 0)
    return nil;
  /* Already right: share it. */
  if (bps == 8 && !alpha && ![rep isPlanar] && !black
      && ((gray && spp == 1) || (rgb && spp == 3))
      && [rep bytesPerRow] == w * spp)
    return rep;
  out = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:NULL
			pixelsWide:w
			pixelsHigh:h
		     bitsPerSample:8
		   samplesPerPixel:channels
			  hasAlpha:NO
			  isPlanar:NO
		    colorSpaceName:(gray ? NSDeviceWhiteColorSpace
				    : NSDeviceRGBColorSpace)
		       bytesPerRow:w * channels
		      bitsPerPixel:8 * channels];
  AUTORELEASE(out);
  [out setSize:[rep size]];
  dst = [out bitmapData];
  for (y = 0; y < h; y++)
    for (x = 0; x < w; x++, dst += channels) {
      double v[3], a = 1;
      BOOL times_alpha = NO;

      if ((gray && colors == 1) || (rgb && colors == 3)) {
	if (maxval <= 0 || spp > 5)
	  return nil;
	[rep getPixel:pixel atX:x y:y];
	for (c = 0; c < channels; c++)
	  v[c] = pixel[first + c] / maxval;
	if (black)
	  v[0] = 1 - v[0];
	if (alpha)
	  a = pixel[alphaIndex] / maxval;
	times_alpha = premultiplied;
      } else {
	NSColor *color = [[rep colorAtX:x y:y]
			   colorUsingColorSpaceName:(gray ? NSCalibratedWhiteColorSpace
						     : NSCalibratedRGBColorSpace)];

	if (!color)
	  return nil;
	if (gray) {
	  v[0] = [color whiteComponent];
	} else {
	  v[0] = [color redComponent];
	  v[1] = [color greenComponent];
	  v[2] = [color blueComponent];
	}
	a = [color alphaComponent];
      }
      /* Laid on white. */
      for (c = 0; c < channels; c++) {
	double s = (times_alpha ? v[c] : v[c] * a) + 1 - a;

	dst[c] = (unsigned char)(MAX(0, MIN(1, s)) * 255 + 0.5);
      }
    }
  return out;
}

/* A 2 or 4-byte number of a TIFF file. */
static unsigned long tiff_number(const unsigned char *p, int size, BOOL big)
{
  unsigned long n = 0;
  int i;

  for (i = 0; i < size; i++)
    n = (n << 8) | p[big ? i : size - 1 - i];
  return n;
}

/*
 * One boolean per image (directory) in a TIFF file, in order: YES for a
 * page, NO for a thumbnail or a transparency mask. If none is a page
 * they all count as one. A directory outside the file counts as an
 * image too, one that cannot be read. Returns nil for other files.
 */
static NSArray *tiff_directories(NSData *data)
{
  const unsigned char *p = [data bytes];
  unsigned long length = [data length], offset, count, i;
  NSMutableArray *found = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  BOOL big, any = NO;

  if (length < 8 || (memcmp(p, "II*\0", 4) && memcmp(p, "MM\0*", 4)))
    return nil;
  big = p[0] == 'M';
  offset = tiff_number(p + 4, 4, big);
  while (offset) {
    NSNumber *key = [NSNumber numberWithUnsignedLong:offset];
    unsigned long type = 0;

    /* A loop: libtiff stops there too. */
    if ([seen containsObject:key])
      break;
    [seen addObject:key];
    count = offset + 2 <= length ? tiff_number(p + offset, 2, big) : 0;
    if (count == 0 || offset + 2 + 12 * count + 4 > length) {
      [found addObject:[NSNumber numberWithBool:YES]];
      any = YES;
      break;
    }
    offset += 2;
    for (i = 0; i < count; i++, offset += 12)
      if (tiff_number(p + offset, 2, big) == 254)   /* NewSubfileType */
	type = tiff_number(p + offset + 8, 4, big);
    /* Bit 0: a smaller version of another image; bit 2: a mask. */
    [found addObject:[NSNumber numberWithBool:(type & 5) == 0]];
    if ((type & 5) == 0)
      any = YES;
    offset = tiff_number(p + offset, 4, big);
  }
  if (!any)
    for (i = 0; i < [found count]; i++)
      [found replaceObjectAtIndex:i withObject:[NSNumber numberWithBool:YES]];
  return found;
}

@interface ScannedPage (Private)
- (NSBitmapImageRep *)_assembledImage:(NSString **)error;
- (void)_grow:(int)n;
- (void)_makePreview:(int)h;
@end

@implementation ScannedPage

- (id)initWithWidth:(int)w height:(int)h channels:(int)c dpi:(int)d
{
  if ((self = [super init])) {
    width = w;
    height = h;
    channels = c;
    dpi = d;
    buffer = [NSMutableData new];
    /* With a known height the whole page is shown from the start, white
       until it is scanned. Otherwise the preview appears with the first
       rows and grows with them. */
    if (height > 0) {
      [self _grow:height];
      [self _makePreview:height];
    }
  }
  return self;
}

/* A finished page holding rep, converted by page_bitmap(), or nil if
   that fails. */
- (id)_initWithBitmap:(NSBitmapImageRep *)rep
{
  double d;

  if ((self = [super init])) {
    rep = page_bitmap(rep);
    if (!rep) {
      DESTROY(self);
      return nil;
    }
    width = [rep pixelsWide];
    height = [rep pixelsHigh];
    channels = [rep samplesPerPixel];
    /* A file without a resolution gets 72 dpi, its pixel size. */
    d = [rep size].width > 0 ? width * 72.0 / [rep size].width : 0;
    dpi = (int)(d + 0.5);
    if (dpi == 72)
      dpi = 0;
    ASSIGN(image, rep);
    ASSIGN(scan, rep);
  }
  return self;
}

+ (NSArray *)pagesWithData:(NSData *)data error:(NSString **)error
{
  NSMutableArray *pages = [NSMutableArray array];
  NSArray *reps = nil, *isPage = tiff_directories(data);
  NSUInteger i;

  NS_DURING
    reps = [NSBitmapImageRep imageRepsWithData:data];
    /* GNUstep leaves out the TIFF images it cannot read. Saving the
       others would lose them. */
    if (isPage && [reps count] > 0 && [reps count] != [isPage count]) {
      *error = NSLocalizedString(@"Some pages of the file cannot be read", nil);
      NS_VALUERETURN(nil, NSArray *);
    }
    for (i = 0; i < [reps count]; i++) {
      ScannedPage *page;

      if (isPage && ![[isPage objectAtIndex:i] boolValue])
	continue;
      page = [[self alloc] _initWithBitmap:[reps objectAtIndex:i]];
      if (!page) {
	[pages removeAllObjects];
	break;
      }
      [pages addObject:page];
      [page release];
    }
  NS_HANDLER
    [pages removeAllObjects];
  NS_ENDHANDLER
  if ([pages count] == 0) {
    *error = NSLocalizedString(@"Unsupported image format", nil);
    return nil;
  }
  return pages;
}

+ (NSData *)TIFFDataWithPages:(NSArray *)pages
{
  NSData *data = nil;

  NS_DURING
    data = [NSBitmapImageRep
	     TIFFRepresentationOfImageRepsInArray:[pages valueForKey:@"image"]
				 usingCompression:NSTIFFCompressionLZW
					   factor:0];
  NS_HANDLER
    data = nil;
  NS_ENDHANDLER
  return data;
}

- (void)dealloc
{
  RELEASE(preview);
  RELEASE(buffer);
  RELEASE(image);
  RELEASE(scan);
  [super dealloc];
}

/* Returns a bitmap of the given height, holding its own bytes if planes
   is NULL or sharing them. */
- (NSBitmapImageRep *)_bitmapWithPlanes:(unsigned char **)planes height:(int)h
{
  NSBitmapImageRep *rep;

  rep = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:planes
			pixelsWide:width
			pixelsHigh:h
		     bitsPerSample:8
		   samplesPerPixel:channels
			  hasAlpha:NO
			  isPlanar:NO
		    colorSpaceName:(channels == 1 ? NSDeviceWhiteColorSpace
						  : NSDeviceRGBColorSpace)
		       bytesPerRow:width * channels
		      bitsPerPixel:8 * channels];
  /* The size in points records the resolution, which TIFF and JPEG
     files store. */
  if (dpi > 0)
    [rep setSize:NSMakeSize(width * 72.0 / dpi, h * 72.0 / dpi)];
  return AUTORELEASE(rep);
}

/*
 * Makes the preview show the first h rows of the buffer, sharing its
 * bytes. Must be called again whenever the buffer may have moved.
 */
- (void)_makePreview:(int)h
{
  unsigned char *planes[1] = { [buffer mutableBytes] };

  ASSIGN(preview, [self _bitmapWithPlanes:planes height:h]);
}

/*
 * Makes the buffer hold at least n rows, new rows being white. When the
 * height is unknown it at least doubles, so it is rarely reallocated.
 */
- (void)_grow:(int)n
{
  NSUInteger rowBytes = (NSUInteger)width * channels;
  NSUInteger oldLength = [buffer length];
  NSUInteger newLength = (NSUInteger)n * rowBytes;

  if (newLength <= oldLength)
    return;
  if (height <= 0)
    newLength = MAX(newLength, 2 * oldLength);
  [buffer setLength:newLength];
  memset((unsigned char *)[buffer mutableBytes] + oldLength, 255,
	 newLength - oldLength);
}

- (void)addRows:(NSData *)data first:(int)first channel:(int)channel
{
  int rowBytes = width * channels;
  int count = rowBytes > 0 ? [data length] / rowBytes : 0;
  const unsigned char *in = [data bytes];
  unsigned char *out;
  NSUInteger i, n;

  if (image)
    return;
  /* With a known height the preview is sized for it: ignore extra rows. */
  if (height > 0 && first + count > height)
    count = height - first;
  if (count <= 0)
    return;
  [self _grow:first + count];
  out = (unsigned char *)[buffer mutableBytes] + (NSUInteger)first * rowBytes;
  n = (NSUInteger)count * rowBytes;
  if (channel < 0) {
    memcpy(out, in, n);
    rows[0] = MAX(rows[0], first + count);
  } else {
    /* A three-pass frame only carries its own channel. */
    for (i = channel; i < n; i += 3)
      out[i] = in[i];
    rows[channel] = MAX(rows[channel], first + count);
    threePass = YES;
  }
  /* Growing may have moved the buffer, and the preview gets taller. */
  if (height <= 0)
    [self _makePreview:MAX(rows[0], MAX(rows[1], rows[2]))];
}

- (NSBitmapImageRep *)preview
{
  return preview;
}

/* Returns an owned copy of the rows received, or nil and sets *error. */
- (NSBitmapImageRep *)_assembledImage:(NSString **)error
{
  NSBitmapImageRep *rep;
  int h = rows[0];

  if (threePass) {
    h = MIN(rows[0], MIN(rows[1], rows[2]));
    if (h <= 0) {
      *error = NSLocalizedString(@"Incomplete three-pass scan", nil);
      return nil;
    }
  }
  if (width <= 0 || h <= 0) {
    *error = NSLocalizedString(@"The scanner returned no image data", nil);
    return nil;
  }
  rep = [self _bitmapWithPlanes:NULL height:h];
  memcpy([rep bitmapData], [buffer bytes], (NSUInteger)h * width * channels);
  return rep;
}

- (BOOL)finish:(NSString **)error
{
  if (image)
    return YES;
  ASSIGN(image, [self _assembledImage:error]);
  if (!image)
    return NO;
  ASSIGN(scan, image);
  /* The rows are no longer needed, nor the preview sharing them. */
  DESTROY(preview);
  DESTROY(buffer);
  return YES;
}

- (NSBitmapImageRep *)image
{
  return image;
}

- (void)setImage:(NSBitmapImageRep *)rep
{
  if (image && rep)
    ASSIGN(image, rep);
}

- (void)rotate
{
  NSBitmapImageRep *rep = image ? rotated_clockwise(image) : nil;

  if (rep)
    ASSIGN(image, rep);
}

- (BOOL)crop:(NSRect)region
{
  NSBitmapImageRep *rep = image ? cropped(image, region) : nil;

  if (!rep)
    return NO;
  ASSIGN(image, rep);
  return YES;
}

- (NSData *)dataForFileType:(NSString *)extension
{
  return image ? encoded(image, extension) : nil;
}

- (int)dpi
{
  return dpi;
}

- (NSData *)pnmData
{
  NSInteger w = [image pixelsWide], h = [image pixelsHigh];
  NSInteger spp = [image samplesPerPixel];
  NSInteger rowBytes = w * spp, y;
  const unsigned char *src = [image bitmapData];
  NSMutableData *out;

  if (!image || [image bitsPerSample] != 8 || [image isPlanar]
      || [image hasAlpha] || (spp != 1 && spp != 3))
    return nil;
  out = [NSMutableData dataWithCapacity:rowBytes * h + 32];
  [out appendData:[[NSString stringWithFormat:@"P%d\n%ld %ld\n255\n",
					      spp == 1 ? 5 : 6, (long)w, (long)h]
		    dataUsingEncoding:NSASCIIStringEncoding]];
  /* Bitmap rows may be padded; PNM rows are not. */
  for (y = 0; y < h; y++)
    [out appendBytes:src + y * [image bytesPerRow] length:rowBytes];
  return out;
}

/* Reads the next number of a PNM header at *pos, skipping white space
   and comments. Returns -1 if there is none. */
static long pnm_number(const unsigned char *p, NSUInteger len, NSUInteger *pos)
{
  long n = -1;

  while (*pos < len) {
    if (p[*pos] == '#')
      while (*pos < len && p[*pos] != '\n')
	(*pos)++;
    else if (isspace(p[*pos]))
      (*pos)++;
    else
      break;
  }
  while (*pos < len && isdigit(p[*pos])) {
    n = (n < 0 ? 0 : n * 10) + (p[*pos] - '0');
    if (n > 1000000)
      return -1;
    (*pos)++;
  }
  return n;
}

- (BOOL)setImageFromPNMData:(NSData *)data error:(NSString **)error
{
  const unsigned char *p = [data bytes];
  NSUInteger len = [data length], pos = 2;
  long w, h, maxval;
  int spp;
  NSBitmapImageRep *rep;

  if (!image || len < 2 || p[0] != 'P' || (p[1] != '5' && p[1] != '6')) {
    *error = NSLocalizedString(@"Unsupported image format", nil);
    return NO;
  }
  spp = p[1] == '5' ? 1 : 3;
  w = pnm_number(p, len, &pos);
  h = pnm_number(p, len, &pos);
  maxval = pnm_number(p, len, &pos);
  /* A single white space character ends the header. */
  pos++;
  if (w <= 0 || h <= 0 || maxval != 255
      || pos > len || len - pos < (NSUInteger)(w * h * spp)) {
    *error = NSLocalizedString(@"Unsupported image format", nil);
    return NO;
  }
  rep = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:NULL
			pixelsWide:w
			pixelsHigh:h
		     bitsPerSample:8
		   samplesPerPixel:spp
			  hasAlpha:NO
			  isPlanar:NO
		    colorSpaceName:(spp == 1 ? NSDeviceWhiteColorSpace
					     : NSDeviceRGBColorSpace)
		       bytesPerRow:w * spp
		      bitsPerPixel:8 * spp];
  memcpy([rep bitmapData], p + pos, (size_t)(w * h * spp));
  if (dpi > 0)
    [rep setSize:NSMakeSize(w * 72.0 / dpi, h * 72.0 / dpi)];
  ASSIGN(image, rep);
  RELEASE(rep);
  return YES;
}

/* rotate, crop:, setImage: and setImageFromPNMData:error: replace the image,
   never change it in place, so scan stays as scanned. */
- (BOOL)isModified
{
  return image != scan;
}

- (NSBitmapImageRep *)scan
{
  return scan;
}

- (void)revertToScan
{
  if (scan)
    ASSIGN(image, scan);
}

@end
