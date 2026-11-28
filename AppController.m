/* 
 * Project: PaperScan
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2012-05-10 23:40:08 +0200 by philou
 *  
 * Application Controller
 */

#import <AppKit/AppKit.h>
#import <Renaissance/Renaissance.h>
#import "AppController.h"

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
 * clockwise, keeping its resolution.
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

@implementation AppController

+ (void)initialize
{
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  /*
   * Register your app's defaults here by adding objects to the
   * dictionary, eg
   *
   * [defaults setObject:anObject forKey:keyForThatObject];
   *
   */
  
  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id)init
{
  if ((self = [super init])) {
    sctrl = [ScannerController new];
    if (!sctrl)
      DESTROY(self);
  }
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [sctrl release];
  [scannedImage release];
  [scanningScanner release];
  [previousImage release];
  [previewImage release];
  [scanTitle release];
  [super dealloc];
}

- (void)deviceListUpdated:(NSNotification *)not
{
  NSArray *devices = [sctrl availableScanner];
  NSCountedSet *models = [NSCountedSet set];
  Scanner *scanner;
  NSString *title;
  NSUInteger i;

  [pubScanner removeAllItems];
  if ([devices count] == 0) {
    [pubScanner addItemWithTitle:NSLocalizedString(@"None", nil)];
    [btScan setEnabled:NO];
    [self updateResolutions:nil];
    [self updateModes:nil];
    return;
  }
  for (i = 0; i < [devices count]; i++)
    [models addObject:[[devices objectAtIndex:i] model]];
  for (i = 0; i < [devices count]; i++) {
    scanner = [devices objectAtIndex:i];
    /* NSPopUpButton drops items with a duplicate title, so tell
       scanners of the same model apart by their device name. */
    title = [scanner model];
    if ([models countForObject:title] > 1)
      title = [NSString stringWithFormat:@"%@ (%@)", title, [scanner name]];
    [pubScanner addItemWithTitle:title];
    [[pubScanner lastItem] setTag:i];
  }
  [self setScanner:pubScanner];
}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotif
{
  [NSBundle loadGSMarkupNamed: @"Main" owner: self];
  [[NSNotificationCenter defaultCenter] addObserver:self
					   selector:@selector(deviceListUpdated:)
					       name:PSDeviceListUpdated
					     object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self
					   selector:@selector(scanFinished:)
					       name:PSScanFinished
					     object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self
					   selector:@selector(scanProgress:)
					       name:PSScanProgress
					     object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self
					   selector:@selector(scanUpdated:)
					       name:PSScanUpdated
					     object:nil];
  /* The localized title from the markup, restored after a scan. */
  ASSIGN(scanTitle, [btScan title]);
  [progress setIndeterminate:NO];
  [progress setMinValue:0];
  [progress setMaxValue:1];
  [progress setDoubleValue:0];
  [imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
  [sctrl buildDeviceList];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(id)sender
{
  return NSTerminateNow;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
  return YES;
}

- (void)applicationWillTerminate:(NSNotification *)aNotif
{
}

- (void)showPrefPanel:(id)sender
{
}

- (Scanner *)selectedScanner
{
  NSArray *devices = [sctrl availableScanner];
  NSInteger index = [pubScanner selectedItem] ? [[pubScanner selectedItem] tag] : -1;

  if (index < 0 || index >= (NSInteger)[devices count])
    return nil;
  return [devices objectAtIndex:index];
}

/* Fills the resolution popup from the scanner's options. */
- (void)updateResolutions:(Scanner *)scanner
{
  NSEnumerator *e = [[scanner resolutions] objectEnumerator];
  NSNumber *dpi;

  [pubResolution removeAllItems];
  if (![[scanner resolutions] count]) {
    [pubResolution addItemWithTitle:NSLocalizedString(@"Default", nil)];
    [pubResolution setEnabled:NO];
    return;
  }
  while ((dpi = [e nextObject])) {
    [pubResolution addItemWithTitle:
		     [NSString stringWithFormat:NSLocalizedString(@"%@ dpi", nil), dpi]];
    [[pubResolution lastItem] setTag:[dpi intValue]];
  }
  [pubResolution setEnabled:YES];
  if ([pubResolution indexOfItemWithTag:[scanner resolution]] >= 0)
    [pubResolution selectItemWithTag:[scanner resolution]];
  else
    [self setResolution:pubResolution];
}

/* Fills the mode popup from the scanner's options. */
- (void)updateModes:(Scanner *)scanner
{
  [pubMode removeAllItems];
  if (![[scanner modes] count]) {
    [pubMode addItemWithTitle:NSLocalizedString(@"Default", nil)];
    [pubMode setEnabled:NO];
    return;
  }
  [pubMode addItemsWithTitles:[scanner modes]];
  [pubMode setEnabled:YES];
  if ([scanner mode] && [pubMode indexOfItemWithTitle:[scanner mode]] >= 0)
    [pubMode selectItemWithTitle:[scanner mode]];
  else
    [self setMode:pubMode];
}

- (void)setScanner:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  [btScan setEnabled:(scanner != nil)];
  [scanner readOptions];
  [self updateModes:scanner];
  [self updateResolutions:scanner];
}

- (void)setMode:(id)sender
{
  [[self selectedScanner] setMode:[pubMode titleOfSelectedItem]];
}

- (void)setResolution:(id)sender
{
  [[self selectedScanner] setResolution:[[pubResolution selectedItem] tag]];
}

- (void)scanPage:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  /* While scanning, the button cancels. */
  if (scanningScanner) {
    [btScan setEnabled:NO];
    [scanningScanner cancelScan];
    return;
  }
  if (!scanner)
    return;
  /* The scanner's device stays open until the scan finishes. */
  [pubScanner setEnabled:NO];
  [pubResolution setEnabled:NO];
  [pubMode setEnabled:NO];
  [btScan setTitle:[NSString stringWithFormat:@" %@ ",
					    NSLocalizedString(@"Cancel", nil)]];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  ASSIGN(previousImage, [imageView image]);
  ASSIGN(scanningScanner, scanner);
  [scanner startScan];
}

- (void)scanFinished:(NSNotification *)not
{
  NSDictionary *info = [not userInfo];
  NSBitmapImageRep *rep = [info objectForKey:@"image"];

  if (rep) {
    NSImage *img;

    ASSIGN(scannedImage, rep);
    img = [[NSImage alloc] initWithSize:[rep size]];
    [img addRepresentation:rep];
    [imageView setImage:img];
    [img release];
  } else {
    /* Cancelled or failed: show what was there before. */
    [imageView setImage:previousImage];
    if ([info objectForKey:@"error"])
      NSRunAlertPanel(NSLocalizedString(@"Scan failed", nil), @"%@", NSLocalizedString(@"OK", nil), nil, nil,
		      [info objectForKey:@"error"]);
  }
  DESTROY(previewImage);
  DESTROY(previousImage);
  DESTROY(scanningScanner);
  [btScan setTitle:scanTitle];
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  [pubScanner setEnabled:YES];
  [pubResolution setEnabled:([[[self selectedScanner] resolutions] count] > 0)];
  [pubMode setEnabled:([[[self selectedScanner] modes] count] > 0)];
  [btScan setEnabled:YES];
}

- (void)scanProgress:(NSNotification *)not
{
  double value = [[[not userInfo] objectForKey:@"progress"] doubleValue];

  if (value < 0) {
    [progress setIndeterminate:YES];
    [progress startAnimation:self];
  } else {
    [progress setDoubleValue:value];
  }
}

- (void)scanUpdated:(NSNotification *)not
{
  NSBitmapImageRep *rep = [[not userInfo] objectForKey:@"image"];

  if ([[previewImage representations] lastObject] != rep) {
    NSImage *img = [[NSImage alloc] initWithSize:[rep size]];

    [img addRepresentation:rep];
    ASSIGN(previewImage, img);
    [img release];
    [imageView setImage:previewImage];
  } else {
    /* The bitmap changed in place; drop any cached rendering. */
    [previewImage recache];
    [imageView setNeedsDisplay:YES];
  }
}

- (void)saveImage:(id)sender
{
  NSSavePanel *panel = [NSSavePanel savePanel];
  NSString *path, *ext;
  NSData *data;

  if (!scannedImage)
    return;
  [panel setTitle:NSLocalizedString(@"Save Image", nil)];
  [panel setAllowedFileTypes:
	   [NSArray arrayWithObjects:@"png", @"tiff", @"tif", @"jpg", @"jpeg", nil]];
  [panel setNameFieldStringValue:@"scan.png"];
  if ([panel runModal] != NSOKButton)
    return;

  path = [panel filename];
  ext = [[path pathExtension] lowercaseString];
  if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"])
    data = [scannedImage representationUsingType:NSJPEGFileType
				      properties:[NSDictionary dictionary]];
  else if ([ext isEqualToString:@"tif"] || [ext isEqualToString:@"tiff"])
    data = [scannedImage TIFFRepresentationUsingCompression:NSTIFFCompressionLZW
						     factor:0];
  else
    data = png_with_dpi([scannedImage representationUsingType:NSPNGFileType
					   properties:[NSDictionary dictionary]],
			(int)([scannedImage pixelsWide] * 72.0
			      / [scannedImage size].width + 0.5));

  if (!data || ![data writeToFile:path atomically:YES])
    NSRunAlertPanel(NSLocalizedString(@"Save failed", nil),
		    NSLocalizedString(@"Unable to write %@", nil),
		    NSLocalizedString(@"OK", nil), nil, nil, path);
}

- (void)rotateImage:(id)sender
{
  NSBitmapImageRep *rep;
  NSImage *img;

  if (!scannedImage || scanningScanner)
    return;
  rep = rotated_clockwise(scannedImage);
  if (!rep)
    return;
  ASSIGN(scannedImage, rep);
  img = [[NSImage alloc] initWithSize:[rep size]];
  [img addRepresentation:rep];
  [imageView setImage:img];
  [img release];
}

- (BOOL)validateMenuItem:(id<NSMenuItem>)item
{
  if ([item action] == @selector(saveImage:))
    return scannedImage != nil;
  /* During a scan the view shows the scan, not scannedImage. */
  if ([item action] == @selector(rotateImage:))
    return scannedImage != nil && scanningScanner == nil;
  return YES;
}

@end
