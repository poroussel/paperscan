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
  [scannedPage release];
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
    [self updateAdjustments:nil];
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

- (NSSlider *)_sliderForAdjustment:(PSAdjustment)a
{
  return a == PSBrightness ? brightnessSlider : contrastSlider;
}

- (NSTextField *)_labelForAdjustment:(PSAdjustment)a
{
  return a == PSBrightness ? brightnessValue : contrastValue;
}

- (void)_showValueOfAdjustment:(PSAdjustment)a scanner:(Scanner *)scanner
{
  [[self _labelForAdjustment:a] setStringValue:
    [NSString stringWithFormat:@"%g", [scanner valueOfAdjustment:a]]];
}

/* Shows the scanner's adjustments, enabled only where the device
   handles them in the chosen mode. */
- (void)updateAdjustments:(Scanner *)scanner
{
  NSSlider *slider;
  int a;

  for (a = 0; a < PSAdjustmentCount; a++) {
    slider = [self _sliderForAdjustment:a];
    if (![scanner hasAdjustment:a]) {
      [slider setEnabled:NO];
      [[self _labelForAdjustment:a] setStringValue:@""];
      continue;
    }
    [slider setMinValue:[scanner minimumOfAdjustment:a]];
    [slider setMaxValue:[scanner maximumOfAdjustment:a]];
    [slider setDoubleValue:[scanner valueOfAdjustment:a]];
    [slider setEnabled:YES];
    [self _showValueOfAdjustment:a scanner:scanner];
  }
}

- (void)setScanner:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  [btScan setEnabled:(scanner != nil)];
  [scanner readOptions];
  [self updateModes:scanner];
  [self updateResolutions:scanner];
  [self updateAdjustments:scanner];
}

- (void)setMode:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  [scanner setMode:[pubMode titleOfSelectedItem]];
  /* Which resolutions and adjustments the device offers can depend on
     the mode. */
  [scanner readOptions];
  [self updateResolutions:scanner];
  [self updateAdjustments:scanner];
}

- (void)_adjust:(PSAdjustment)a from:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  [scanner setValue:[sender doubleValue] ofAdjustment:a];
  [self _showValueOfAdjustment:a scanner:scanner];
}

- (void)setBrightness:(id)sender
{
  [self _adjust:PSBrightness from:sender];
}

- (void)setContrast:(id)sender
{
  [self _adjust:PSContrast from:sender];
}

- (void)setResolution:(id)sender
{
  [[self selectedScanner] setResolution:[[pubResolution selectedItem] tag]];
}

- (void)scanPage:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  /* While scanning, the button cancels. Some scanners only stop after
     a while (plustek finishes warming up first). */
  if (scanningScanner) {
    [btScan setEnabled:NO];
    [btScan setTitle:[NSString stringWithFormat:@" %@ ",
					    NSLocalizedString(@"Cancelling...", nil)]];
    [scanningScanner cancelScan];
    return;
  }
  if (!scanner)
    return;
  /* The scanner's device stays open until the scan finishes. */
  [pubScanner setEnabled:NO];
  [pubResolution setEnabled:NO];
  [pubMode setEnabled:NO];
  [brightnessSlider setEnabled:NO];
  [contrastSlider setEnabled:NO];
  [btScan setTitle:[NSString stringWithFormat:@" %@ ",
					    NSLocalizedString(@"Cancel", nil)]];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  ASSIGN(previousImage, [imageView image]);
  ASSIGN(scanningScanner, scanner);
  [scanner startScan];
}

- (void)_showScannedPage
{
  NSBitmapImageRep *rep = [scannedPage image];
  NSImage *img = [[NSImage alloc] initWithSize:[rep size]];

  [img addRepresentation:rep];
  [imageView setImage:img];
  [img release];
}

- (void)scanFinished:(NSNotification *)not
{
  NSDictionary *info = [not userInfo];
  ScannedPage *page = [info objectForKey:@"page"];

  if (page) {
    ASSIGN(scannedPage, page);
    [self _showScannedPage];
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
  [self updateAdjustments:[self selectedScanner]];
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
  NSString *path;
  NSData *data;

  if (!scannedPage)
    return;
  [panel setTitle:NSLocalizedString(@"Save Image", nil)];
  [panel setAllowedFileTypes:
	   [NSArray arrayWithObjects:@"png", @"tiff", @"tif", @"jpg", @"jpeg", nil]];
  [panel setNameFieldStringValue:@"scan.png"];
  if ([panel runModal] != NSOKButton)
    return;

  path = [panel filename];
  data = [scannedPage dataForFileType:[path pathExtension]];

  if (!data || ![data writeToFile:path atomically:YES])
    NSRunAlertPanel(NSLocalizedString(@"Save failed", nil),
		    NSLocalizedString(@"Unable to write %@", nil),
		    NSLocalizedString(@"OK", nil), nil, nil, path);
}

- (void)rotateImage:(id)sender
{
  if (!scannedPage || scanningScanner)
    return;
  [scannedPage rotate];
  [self _showScannedPage];
}

- (BOOL)validateMenuItem:(id<NSMenuItem>)item
{
  if ([item action] == @selector(saveImage:))
    return scannedPage != nil;
  /* During a scan the view shows the scan, not scannedPage. */
  if ([item action] == @selector(rotateImage:))
    return scannedPage != nil && scanningScanner == nil;
  return YES;
}

@end
