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
  [scannedImage release];
  [super dealloc];
}

- (void)deviceListUpdated:(NSNotification *)not
{
  NSArray *devices = [sctrl availableScanner];
  NSEnumerator *e = [devices objectEnumerator];
  Scanner *scanner;

  [pubScanner removeAllItems];
  if ([devices count] == 0) {
    [pubScanner addItemWithTitle:@"None"];
    [btScan setEnabled:NO];
    [self updateResolutions:nil];
    return;
  }
  while ((scanner = [e nextObject])) {
    [pubScanner addItemWithTitle:[scanner model]];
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
  [imageView setImageScaling:NSScaleProportionally];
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
  NSInteger index = [pubScanner indexOfSelectedItem];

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
    [pubResolution addItemWithTitle:@"Default"];
    [pubResolution setEnabled:NO];
    return;
  }
  while ((dpi = [e nextObject])) {
    [pubResolution addItemWithTitle:
		     [NSString stringWithFormat:@"%@ dpi", dpi]];
    [[pubResolution lastItem] setTag:[dpi intValue]];
  }
  [pubResolution setEnabled:YES];
  if ([pubResolution indexOfItemWithTag:[scanner resolution]] >= 0)
    [pubResolution selectItemWithTag:[scanner resolution]];
  else
    [self setResolution:pubResolution];
}

- (void)setScanner:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  [btScan setEnabled:(scanner != nil)];
  [scanner readOptions];
  [self updateResolutions:scanner];
}

- (void)setResolution:(id)sender
{
  [[self selectedScanner] setResolution:[[pubResolution selectedItem] tag]];
}

- (void)scanPage:(id)sender
{
  Scanner *scanner = [self selectedScanner];

  if (!scanner)
    return;
  /* The scanner's device stays open until the scan finishes. */
  [btScan setEnabled:NO];
  [pubScanner setEnabled:NO];
  [pubResolution setEnabled:NO];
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
    NSRunAlertPanel(@"Scan failed", @"%@", @"OK", nil, nil,
		    [info objectForKey:@"error"]);
  }
  [pubScanner setEnabled:YES];
  [pubResolution setEnabled:([[[self selectedScanner] resolutions] count] > 0)];
  [btScan setEnabled:YES];
}

- (void)saveImage:(id)sender
{
  NSSavePanel *panel = [NSSavePanel savePanel];
  NSString *path, *ext;
  NSData *data;

  if (!scannedImage)
    return;
  [panel setTitle:@"Save Image"];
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
    data = [scannedImage representationUsingType:NSPNGFileType
				      properties:[NSDictionary dictionary]];

  if (!data || ![data writeToFile:path atomically:YES])
    NSRunAlertPanel(@"Save failed", @"Unable to write %@", @"OK", nil, nil,
		    path);
}

- (BOOL)validateMenuItem:(id<NSMenuItem>)item
{
  if ([item action] == @selector(saveImage:))
    return scannedImage != nil;
  return YES;
}

@end
