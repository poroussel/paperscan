/*
 * Project: PaperScan
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-11-28 by philou
 *
 */

#import "ScannedPage.h"

@interface ScannedPage (Private)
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

- (void)dealloc
{
  RELEASE(preview);
  RELEASE(buffer);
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

- (NSBitmapImageRep *)image:(NSString **)error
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

@end
