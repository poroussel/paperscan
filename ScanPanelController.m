/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-12-15 by philou
 *
 * The scanner panel
 */

#import <AppKit/AppKit.h>
#import <Renaissance/Renaissance.h>
#import "ScanPanelController.h"
#import "PSDocument.h"

/*
 * The scanner last chosen is kept in the "Scanner" default as
 * { Model = "vendor model"; Device = name; }. The device name tells
 * scanners of the same model apart, but for USB scanners it changes
 * with the port, so the model alone is enough when the name is gone.
 */
static NSString * const PSScannerDefault = @"Scanner";

@interface ScanPanelController (Private)
- (void)_scannerSelected;
- (void)_updateResolutions:(Scanner *)scanner;
- (void)_updateModes:(Scanner *)scanner;
- (void)_updateAdjustments:(Scanner *)scanner;
@end

@implementation ScanPanelController

- (id)init
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

  if (!(self = [super init]))
    return nil;
  sctrl = [ScannerController new];
  if (!sctrl || ![NSBundle loadGSMarkupNamed:@"ScanPanel" owner:self]) {
    DESTROY(self);
    return nil;
  }
  /* Its close button only hides it: the Scan menu item shows it again. */
  [panel setReleasedWhenClosed:NO];
  [nc addObserver:self
	 selector:@selector(deviceListUpdated:)
	     name:PSDeviceListUpdated
	   object:nil];
  /* Whether a page can be added changes with the frontmost document. */
  [nc addObserver:self
	 selector:@selector(applicationUpdated:)
	     name:NSApplicationDidUpdateNotification
	   object:NSApp];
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
  /* _updateModes: and _updateResolutions: enable them again. */
  [pubMode setEnabled:NO];
  [pubResolution setEnabled:NO];
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
  [sctrl buildDeviceList];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [sctrl release];
  [scanningScanner release];
  [scanTitle release];
  [super dealloc];
}

- (void)showPanel
{
  [panel makeKeyAndOrderFront:self];
}

- (BOOL)isScanning
{
  return scanningScanner != nil;
}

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
    [self _updateResolutions:nil];
    [self _updateModes:nil];
    [self _updateAdjustments:nil];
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

- (Scanner *)selectedScanner
{
  NSArray *devices = [sctrl availableScanner];
  NSInteger index = [pubScanner selectedItem] ? [[pubScanner selectedItem] tag] : -1;

  if (index < 0 || index >= (NSInteger)[devices count])
    return nil;
  return [devices objectAtIndex:index];
}

/* Fills the resolution popup from the scanner's options. */
- (void)_updateResolutions:(Scanner *)scanner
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
- (void)_updateModes:(Scanner *)scanner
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
- (void)_updateAdjustments:(Scanner *)scanner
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

  [btScan setEnabled:(scanner != nil)];
  [scanner readOptions];
  [self _updateModes:scanner];
  [self _updateResolutions:scanner];
  [self _updateAdjustments:scanner];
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
  [self _updateResolutions:scanner];
  [self _updateAdjustments:scanner];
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

- (void)_cancelScan
{
  [btScan setEnabled:NO];
  [btScan setTitle:[NSString stringWithFormat:@" %@ ",
					  NSLocalizedString(@"Cancelling...", nil)]];
  [scanningScanner cancelScan];
}

- (void)cancelScanAndTerminate
{
  terminateAfterScan = YES;
  [self _cancelScan];
}

/* The frontmost document if a page can be added to it now, or nil. */
- (PSDocument *)_documentToAddTo
{
  PSDocument *doc = [[NSDocumentController sharedDocumentController]
		      currentDocument];

  return [doc canAddPage] ? doc : nil;
}

- (void)_updateAddButton
{
  BOOL enabled = !scanningScanner && [self selectedScanner]
    && [self _documentToAddTo];

  if ([btAdd isEnabled] != enabled)
    [btAdd setEnabled:enabled];
}

- (void)applicationUpdated:(NSNotification *)not
{
  [self _updateAddButton];
}

/* Scans into doc, which shows the scan as it comes. */
- (void)_scanInto:(PSDocument *)doc scanner:(Scanner *)scanner
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

  /* The scanner's device stays open until the scan finishes: reading
     its options again would close it. */
  [pubScanner setEnabled:NO];
  [pubResolution setEnabled:NO];
  [pubMode setEnabled:NO];
  [brightnessSlider setEnabled:NO];
  [contrastSlider setEnabled:NO];
  [btScan setTitle:[NSString stringWithFormat:@" %@ ",
					  NSLocalizedString(@"Cancel", nil)]];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  ASSIGN(scanningScanner, scanner);
  [self _updateAddButton];
  [nc addObserver:self
	 selector:@selector(scanFinished:)
	     name:PSScanFinished
	   object:scanner];
  [nc addObserver:self
	 selector:@selector(scanProgress:)
	     name:PSScanProgress
	   object:scanner];
  [doc scanWithScanner:scanner];
}

/* Scans into a new document. */
- (void)scanPage:(id)sender
{
  NSDocumentController *dc = [NSDocumentController sharedDocumentController];
  Scanner *scanner = [self selectedScanner];
  PSDocument *doc;

  /* While scanning, the button cancels. Some scanners only stop after
     a while (plustek finishes warming up first). */
  if (scanningScanner) {
    [self _cancelScan];
    return;
  }
  if (!scanner)
    return;
  doc = [dc openUntitledDocumentOfType:[dc defaultType] display:YES];
  if (doc)
    [self _scanInto:doc scanner:scanner];
}

/* Scans another page of the frontmost document. */
- (void)addPage:(id)sender
{
  Scanner *scanner = [self selectedScanner];
  PSDocument *doc = [self _documentToAddTo];

  if (scanningScanner || !scanner || !doc)
    return;
  /* As a new document would be: while the panel is key, Undo is for it. */
  [[NSApp mainWindow] makeKeyWindow];
  [self _scanInto:doc scanner:scanner];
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

/* The document shows the page or the error: only restore the panel. */
- (void)scanFinished:(NSNotification *)not
{
  Scanner *scanner = [self selectedScanner];

  [[NSNotificationCenter defaultCenter] removeObserver:self
						  name:nil
						object:scanningScanner];
  DESTROY(scanningScanner);
  [btScan setTitle:scanTitle];
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  [pubScanner setEnabled:YES];
  [pubResolution setEnabled:([[scanner resolutions] count] > 0)];
  [pubMode setEnabled:([[scanner modes] count] > 0)];
  [self _updateAdjustments:scanner];
  [btScan setEnabled:(scanner != nil)];
  /* The document may only see the end of the scan after this. */
  [self performSelector:@selector(_updateAddButton)
	     withObject:nil
	     afterDelay:0];
  if (terminateAfterScan)
    [NSApp replyToApplicationShouldTerminate:YES];
}

@end
