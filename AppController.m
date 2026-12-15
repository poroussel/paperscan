/* 
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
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

/* The unpaper options of each correction in the Unpaper menu. */
typedef enum {
  PSUnpaperCleanUp,
  PSUnpaperStraighten,
  PSUnpaperRemoveDarkEdges,
  PSUnpaperRemoveSpecks
} PSUnpaperCorrection;

static NSArray *unpaper_options(PSUnpaperCorrection c)
{
  switch (c) {
  case PSUnpaperStraighten:
    /* Deskewing needs the mask scan, which finds the content. */
    return [NSArray arrayWithObjects:@"--no-blackfilter", @"--no-noisefilter",
		    @"--no-blurfilter", @"--no-grayfilter", @"--no-mask-center",
		    @"--no-border-scan", @"--no-wipe", @"--no-border", nil];
  case PSUnpaperRemoveDarkEdges:
    return [NSArray arrayWithObjects:@"--no-noisefilter", @"--no-blurfilter",
		    @"--no-grayfilter", @"--no-deskew", @"--no-mask-center", nil];
  case PSUnpaperRemoveSpecks:
    return [NSArray arrayWithObjects:@"--no-blackfilter", @"--no-grayfilter",
		    @"--no-deskew", @"--no-mask-scan", @"--no-mask-center",
		    @"--no-border-scan", @"--no-wipe", @"--no-border", nil];
  default:
    /* All of unpaper's default processing. */
    return [NSArray array];
  }
}

/* The unpaper executable in PATH, or nil. */
static NSString *find_unpaper(void)
{
  NSString *path = [[[NSProcessInfo processInfo] environment]
		     objectForKey:@"PATH"];
  NSEnumerator *e = [[path componentsSeparatedByString:@":"] objectEnumerator];
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *dir, *file;

  while ((dir = [e nextObject])) {
    if (![dir length])
      continue;
    file = [dir stringByAppendingPathComponent:@"unpaper"];
    if ([fm isExecutableFileAtPath:file])
      return file;
  }
  return nil;
}

static BOOL is_unpaper_action(SEL action)
{
  return action == @selector(unpaperCleanUp:)
    || action == @selector(unpaperStraighten:)
    || action == @selector(unpaperRemoveDarkEdges:)
    || action == @selector(unpaperRemoveSpecks:);
}

@interface AppController (Private)
- (BOOL)_savePage;
- (void)_removeUnpaperMenu;
- (void)_stopUnpaper;
- (void)_scannerSelected;
@end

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
  [self _stopUnpaper];
  [unpaperPath release];
  [super dealloc];
}

/*
 * The scanner last chosen is kept in the "Scanner" default as
 * { Model = "vendor model"; Device = name; }. The device name tells
 * scanners of the same model apart, but for USB scanners it changes
 * with the port, so the model alone is enough when the name is gone.
 */
static NSString * const PSScannerDefault = @"Scanner";

/* Returns the index in devices of the scanner last chosen, or 0. */
- (NSUInteger)_indexOfSavedScanner:(NSArray *)devices
{
  NSDictionary *saved;
  NSString *model, *name;
  NSUInteger i, found = NSNotFound;
  Scanner *scanner;

  saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:PSScannerDefault];
  model = [saved objectForKey:@"Model"];
  name = [saved objectForKey:@"Device"];
  if (![model isKindOfClass:[NSString class]])
    return 0;
  for (i = 0; i < [devices count]; i++) {
    scanner = [devices objectAtIndex:i];
    if (![[scanner preferencesKey] isEqualToString:model])
      continue;
    if ([name isKindOfClass:[NSString class]] && [[scanner name] isEqualToString:name])
      return i;
    if (found == NSNotFound)
      found = i;
  }
  return found == NSNotFound ? 0 : found;
}

/* Saves the selected scanner, as the one to select next time. */
- (void)_saveSelectedScanner
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  Scanner *scanner = [self selectedScanner];

  if (!scanner)
    return;
  [defaults setObject:[NSDictionary dictionaryWithObjectsAndKeys:
				      [scanner preferencesKey], @"Model",
				    [scanner name], @"Device", nil]
	       forKey:PSScannerDefault];
  [defaults synchronize];
}

- (void)deviceListUpdated:(NSNotification *)not
{
  NSArray *devices = [sctrl availableScanner];
  NSCountedSet *models = [NSCountedSet set];
  Scanner *scanner;
  NSString *title;
  NSUInteger i;

  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  [pubScanner setEnabled:YES];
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
  [pubScanner selectItemAtIndex:[self _indexOfSavedScanner:devices]];
  [self _scannerSelected];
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
  [[NSNotificationCenter defaultCenter] addObserver:self
					   selector:@selector(selectionChanged:)
					       name:PSSelectionChanged
					     object:imageView];
  /* The localized title from the markup, restored after a scan. */
  ASSIGN(scanTitle, [btScan title]);
  [progress setIndeterminate:NO];
  [progress setMinValue:0];
  [progress setMaxValue:1];
  [progress setDoubleValue:0];
  /* Finding scanners can take a while (network backends especially):
     show it until deviceListUpdated: fills the popup. */
  [pubScanner removeAllItems];
  [pubScanner addItemWithTitle:NSLocalizedString(@"Searching for scanners...", nil)];
  [pubScanner setEnabled:NO];
  /* updateModes: and updateResolutions: enable them again. */
  [pubMode setEnabled:NO];
  [pubResolution setEnabled:NO];
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
  [sctrl buildDeviceList];
  /* unpaper is optional: without it, no Unpaper menu. */
  ASSIGN(unpaperPath, find_unpaper());
  if (!unpaperPath)
    [self _removeUnpaperMenu];
}

/* Removes the main menu's item whose submenu holds the unpaper
   actions. Found by action, since its title is translated. */
- (void)_removeUnpaperMenu
{
  NSMenu *main = [NSApp mainMenu];
  NSArray *items = [main itemArray];
  NSUInteger i, j;

  for (i = 0; i < [items count]; i++) {
    NSMenu *sub = [[items objectAtIndex:i] submenu];
    NSArray *subItems = [sub itemArray];

    for (j = 0; j < [subItems count]; j++)
      if (is_unpaper_action([[subItems objectAtIndex:j] action])) {
	[main removeItem:[items objectAtIndex:i]];
	return;
      }
  }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(id)sender
{
  [self _stopUnpaper];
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

/* Shows the options of the scanner selected in the popup. */
- (void)_scannerSelected
{
  Scanner *scanner = [self selectedScanner];

  [btScan setEnabled:(scanner != nil && !unpaperTask)];
  [scanner readOptions];
  [self updateModes:scanner];
  [self updateResolutions:scanner];
  [self updateAdjustments:scanner];
}

- (void)setScanner:(id)sender
{
  [self _saveSelectedScanner];
  [self _scannerSelected];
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

/*
 * Offers to save the last scan before it is replaced. Returns NO if the
 * user cancels, or chose to save and the page was not saved.
 */
- (BOOL)_confirmDiscardPage
{
  if (!scannedPage || !pageUnsaved)
    return YES;
  switch (NSRunAlertPanel(NSLocalizedString(@"Save the previous scan?", nil),
			  NSLocalizedString(@"The last scanned image has not been saved. The new scan will replace it.", nil),
			  NSLocalizedString(@"Save", nil),
			  NSLocalizedString(@"Don't Save", nil),
			  NSLocalizedString(@"Cancel", nil))) {
  case NSAlertDefaultReturn:
    return [self _savePage];
  case NSAlertAlternateReturn:
    return YES;
  default:
    return NO;
  }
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
  if (!scanner || unpaperTask || ![self _confirmDiscardPage])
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
  /* The view shows the scan while it arrives: no selecting on it. The
     selection stays, for the previous image if the scan fails. */
  [imageView setAllowsSelection:NO];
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
    pageUnsaved = YES;
    [self _showScannedPage];
    [imageView setSelection:NSZeroRect];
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
  [imageView setAllowsSelection:(scannedPage != nil)];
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

/* Asks where to save the page and saves it. Returns YES once saved. */
- (BOOL)_savePage
{
  NSSavePanel *panel = [NSSavePanel savePanel];
  NSString *path;
  NSData *data;

  if (!scannedPage)
    return NO;
  [panel setTitle:NSLocalizedString(@"Save Image", nil)];
  [panel setAllowedFileTypes:
	   [NSArray arrayWithObjects:@"png", @"tiff", @"tif", @"jpg", @"jpeg", nil]];
  [panel setNameFieldStringValue:@"scan.png"];
  if ([panel runModal] != NSOKButton)
    return NO;

  path = [panel filename];
  /* Only the selected part, if any. */
  data = [scannedPage dataForFileType:[path pathExtension]
				region:[imageView selection]];

  if (!data || ![data writeToFile:path atomically:YES]) {
    NSRunAlertPanel(NSLocalizedString(@"Save failed", nil),
		    NSLocalizedString(@"Unable to write %@", nil),
		    NSLocalizedString(@"OK", nil), nil, nil, path);
    return NO;
  }
  pageUnsaved = NO;
  return YES;
}

- (void)saveImage:(id)sender
{
  [self _savePage];
}

- (void)rotateImage:(id)sender
{
  NSRect sel = [imageView selection];
  CGFloat oldHeight;

  if (!scannedPage || scanningScanner || unpaperTask)
    return;
  oldHeight = [[scannedPage image] pixelsHigh];
  [scannedPage rotate];
  pageUnsaved = YES;
  [self _showScannedPage];
  /* Turn the selection with the page: the top-left corner of the
     rotated selection is the bottom-left one of the old one. */
  if (!NSIsEmptyRect(sel))
    [imageView setSelection:NSMakeRect(oldHeight - NSMaxY(sel), NSMinX(sel),
				       sel.size.height, sel.size.width)];
}

/* The file a save writes depends on the selection. */
- (void)selectionChanged:(NSNotification *)not
{
  if (scannedPage)
    pageUnsaved = YES;
}

/* Removes unpaper's temporary files. */
- (void)_removeUnpaperDir
{
  if (unpaperDir)
    [[NSFileManager defaultManager] removeFileAtPath:unpaperDir handler:nil];
  DESTROY(unpaperDir);
}

/* Stops a running unpaper, dropping its result. */
- (void)_stopUnpaper
{
  if (!unpaperTask)
    return;
  [[NSNotificationCenter defaultCenter]
    removeObserver:self
	      name:NSTaskDidTerminateNotification
	    object:unpaperTask];
  if ([unpaperTask isRunning]) {
    [unpaperTask terminate];
    [unpaperTask waitUntilExit];
  }
  DESTROY(unpaperTask);
  DESTROY(unpaperPage);
  [self _removeUnpaperDir];
}

/* The last lines unpaper wrote to stderr, without FFmpeg's chatter. */
- (NSString *)_unpaperErrors
{
  NSString *log = [NSString stringWithContentsOfFile:
			      [unpaperDir stringByAppendingPathComponent:@"errors"]];
  NSEnumerator *e = [[log componentsSeparatedByString:@"\n"] objectEnumerator];
  NSMutableArray *lines = [NSMutableArray array];
  NSString *line;

  while ((line = [e nextObject]))
    if ([line length] && ![line hasPrefix:@"["])
      [lines addObject:line];
  if ([lines count] > 5)
    [lines removeObjectsInRange:NSMakeRange(0, [lines count] - 5)];
  return [lines componentsJoinedByString:@"\n"];
}

/* Runs unpaper on the page with the options of correction c. The result
   replaces the page in unpaperFinished:. */
- (void)_unpaper:(PSUnpaperCorrection)c
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSData *pnm;
  NSString *dir, *ext, *input, *output, *errors;
  NSMutableArray *args;
  NSTask *task;
  BOOL launched = YES;

  if (!scannedPage || scanningScanner || unpaperTask || !unpaperPath)
    return;
  pnm = [scannedPage pnmData];
  if (!pnm)
    return;
  dir = [NSString stringWithFormat:@"PaperScan-%@",
		  [[NSProcessInfo processInfo] globallyUniqueString]];
  ASSIGN(unpaperDir, [NSTemporaryDirectory()
		       stringByAppendingPathComponent:dir]);
  /* Name the files after their type: FFmpeg, which unpaper 7 reads and
     writes them with, goes by the extension. */
  ext = [[scannedPage image] samplesPerPixel] == 1 ? @"pgm" : @"ppm";
  input = [unpaperDir stringByAppendingPathComponent:
			[@"input" stringByAppendingPathExtension:ext]];
  output = [unpaperDir stringByAppendingPathComponent:
			 [@"output" stringByAppendingPathExtension:ext]];
  errors = [unpaperDir stringByAppendingPathComponent:@"errors"];
  if (![fm createDirectoryAtPath:unpaperDir attributes:nil]
      || ![pnm writeToFile:input atomically:NO]
      || ![fm createFileAtPath:errors contents:nil attributes:nil]) {
    NSRunAlertPanel(NSLocalizedString(@"Unpaper failed", nil),
		    NSLocalizedString(@"Unable to write %@", nil),
		    NSLocalizedString(@"OK", nil), nil, nil, unpaperDir);
    [self _removeUnpaperDir];
    return;
  }

  args = [NSMutableArray arrayWithObjects:@"--overwrite", @"--type", ext, nil];
  if ([scannedPage dpi] > 0)
    [args addObjectsFromArray:
	    [NSArray arrayWithObjects:@"--dpi",
		     [NSString stringWithFormat:@"%d", [scannedPage dpi]], nil]];
  [args addObjectsFromArray:unpaper_options(c)];
  [args addObject:input];
  [args addObject:output];

  task = [NSTask new];
  [task setLaunchPath:unpaperPath];
  [task setArguments:args];
  [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardError:[NSFileHandle fileHandleForWritingAtPath:errors]];
  [[NSNotificationCenter defaultCenter]
    addObserver:self
       selector:@selector(unpaperFinished:)
	   name:NSTaskDidTerminateNotification
	 object:task];
  NS_DURING
    [task launch];
  NS_HANDLER
    launched = NO;
  NS_ENDHANDLER
  if (!launched) {
    [[NSNotificationCenter defaultCenter] removeObserver:self
						    name:NSTaskDidTerminateNotification
						  object:task];
    [task release];
    [self _removeUnpaperDir];
    NSRunAlertPanel(NSLocalizedString(@"Unpaper failed", nil),
		    NSLocalizedString(@"Unable to run %@", nil),
		    NSLocalizedString(@"OK", nil), nil, nil, unpaperPath);
    return;
  }
  unpaperTask = task;
  ASSIGN(unpaperPage, scannedPage);
  /* No new scan while the page is being corrected. */
  [btScan setEnabled:NO];
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
}

- (void)unpaperFinished:(NSNotification *)not
{
  NSString *output, *error = nil;
  NSData *data;
  BOOL ok = NO;

  [[NSNotificationCenter defaultCenter]
    removeObserver:self
	      name:NSTaskDidTerminateNotification
	    object:unpaperTask];
  if ([unpaperTask terminationStatus] == 0) {
    output = [unpaperDir stringByAppendingPathComponent:
			   [@"output" stringByAppendingPathExtension:
				[[unpaperPage image] samplesPerPixel] == 1
			      ? @"pgm" : @"ppm"]];
    data = [NSData dataWithContentsOfFile:output];
    if (!data)
      error = NSLocalizedString(@"Unpaper produced no image", nil);
    else
      ok = [unpaperPage setImageFromPNMData:data error:&error];
  } else {
    error = [self _unpaperErrors];
  }
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  [btScan setEnabled:([self selectedScanner] != nil)];
  if (ok && unpaperPage == scannedPage) {
    pageUnsaved = YES;
    /* The corrected image can be another size, its content moved. */
    [imageView setSelection:NSZeroRect];
    [self _showScannedPage];
  }
  DESTROY(unpaperTask);
  DESTROY(unpaperPage);
  [self _removeUnpaperDir];
  if (!ok)
    NSRunAlertPanel(NSLocalizedString(@"Unpaper failed", nil), @"%@",
		    NSLocalizedString(@"OK", nil), nil, nil,
		    [error length] ? error
		    : NSLocalizedString(@"Unpaper did not finish", nil));
}

- (void)unpaperCleanUp:(id)sender
{
  [self _unpaper:PSUnpaperCleanUp];
}

- (void)unpaperStraighten:(id)sender
{
  [self _unpaper:PSUnpaperStraighten];
}

- (void)unpaperRemoveDarkEdges:(id)sender
{
  [self _unpaper:PSUnpaperRemoveDarkEdges];
}

- (void)unpaperRemoveSpecks:(id)sender
{
  [self _unpaper:PSUnpaperRemoveSpecks];
}

- (void)revertToScan:(id)sender
{
  if (![scannedPage isModified] || scanningScanner || unpaperTask)
    return;
  [scannedPage revertToScan];
  pageUnsaved = YES;
  /* The selection was made on the rotated or corrected image. */
  [imageView setSelection:NSZeroRect];
  [self _showScannedPage];
}

- (BOOL)validateMenuItem:(id<NSMenuItem>)item
{
  SEL action = [item action];

  if (action == @selector(saveImage:))
    return scannedPage != nil;
  /* During a scan the view shows the scan, not scannedPage, and while
     unpaper runs its result would replace any change. Reverting is only
     useful after a rotation or a correction. */
  if (action == @selector(revertToScan:))
    return [scannedPage isModified] && !scanningScanner && !unpaperTask;
  if (action == @selector(rotateImage:) || is_unpaper_action(action))
    return scannedPage != nil && scanningScanner == nil && unpaperTask == nil;
  return YES;
}

@end
