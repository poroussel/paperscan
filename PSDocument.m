/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-12-15 by philou
 *
 * A document: one page, scanned or read from an image file
 */

#import "PSDocument.h"
#import "PDFWriter.h"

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

/* The name of each correction, for the Undo menu item. */
static NSString *unpaper_name(PSUnpaperCorrection c)
{
  switch (c) {
  case PSUnpaperStraighten:
    return NSLocalizedString(@"Straighten", nil);
  case PSUnpaperRemoveDarkEdges:
    return NSLocalizedString(@"Remove Dark Edges", nil);
  case PSUnpaperRemoveSpecks:
    return NSLocalizedString(@"Remove Specks", nil);
  default:
    return NSLocalizedString(@"Clean Up", nil);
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

/* Numbers the scans not yet saved, for their window titles. */
static int lastScanNumber = 0;

/* Where the next document window is restored from, and saved to. */
static NSString * const PSDocumentFrameName = @"Document";

@interface PSDocument (Private)
- (void)_showPage;
- (void)_stopUnpaper;
- (void)_unpaper:(PSUnpaperCorrection)c;
@end

@implementation PSDocument

+ (NSString *)unpaperPath
{
  static NSString *unpaperPath = nil;
  static BOOL searched = NO;

  if (!searched) {
    ASSIGN(unpaperPath, find_unpaper());
    searched = YES;
  }
  return unpaperPath;
}

+ (BOOL)isUnpaperAction:(SEL)action
{
  return sel_isEqual(action, @selector(unpaperCleanUp:))
    || sel_isEqual(action, @selector(unpaperStraighten:))
    || sel_isEqual(action, @selector(unpaperRemoveDarkEdges:))
    || sel_isEqual(action, @selector(unpaperRemoveSpecks:));
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [self _stopUnpaper];
  [page release];
  [scanner release];
  [previewImage release];
  [super dealloc];
}

- (NSString *)windowNibName
{
  return @"Document";
}

- (void)windowControllerDidLoadNib:(NSWindowController *)wc
{
  NSWindow *window = [wc window];
  NSArray *docs = [[NSDocumentController sharedDocumentController] documents];
  NSUInteger i, moves = 0;

  [super windowControllerDidLoadNib:wc];
  /* Each window opens where and as large as the last one closed,
     moved down a little from any other one there. Moving can land on
     another window, so look again, at most once per window. */
  [window setFrameUsingName:PSDocumentFrameName];
  for (i = 0; i < [docs count] && moves < [docs count]; i++) {
    PSDocument *doc = [docs objectAtIndex:i];
    NSWindow *other = [[[doc windowControllers] lastObject] window];

    if (doc != self && other && other != window
	&& NSEqualPoints([other frame].origin, [window frame].origin)) {
      [window setFrameTopLeftPoint:
		[window cascadeTopLeftFromPoint:
			  NSMakePoint(NSMinX([other frame]),
				      NSMaxY([other frame]))]];
      moves++;
      i = -1;
    }
  }
  [[NSNotificationCenter defaultCenter]
    addObserver:self
       selector:@selector(windowWillClose:)
	   name:NSWindowWillCloseNotification
	 object:window];
  /* The box took the image's initial size as its smallest one, which
     would cut off what is in a smaller window. */
  [box setMinimumSize:NSMakeSize(100, 100) forView:imageView];
  [progress setIndeterminate:NO];
  [progress setMinValue:0];
  [progress setMaxValue:1];
  [progress setDoubleValue:0];
  [self _showPage];
}

- (void)windowWillClose:(NSNotification *)not
{
  [[not object] saveFrameUsingName:PSDocumentFrameName];
}

/* A scan not saved yet is named after its number. */
- (NSString *)displayName
{
  if (![self fileName] && scanNumber > 0)
    return [NSString stringWithFormat:NSLocalizedString(@"Scan %d", nil),
		     scanNumber];
  return [super displayName];
}

/* Shows the page, or nothing before it is scanned. */
- (void)_showPage
{
  NSBitmapImageRep *rep = [page image];
  NSImage *img = nil;

  if (rep) {
    img = AUTORELEASE([[NSImage alloc] initWithSize:[rep size]]);
    [img addRepresentation:rep];
  }
  [imageView setImage:img];
  [imageView setAllowsSelection:(rep != nil)];
}

- (BOOL)isBusy
{
  return scanner != nil || unpaperTask != nil;
}

/*
 * Reading and writing
 */

- (BOOL)readFromData:(NSData *)data
	      ofType:(NSString *)type
	       error:(NSError **)error
{
  NSString *message = nil;
  ScannedPage *newPage = AUTORELEASE([[ScannedPage alloc] initWithData:data
								 error:&message]);

  if (!newPage) {
    if (error)
      *error = [NSError errorWithDomain:NSCocoaErrorDomain
				   code:NSFileReadCorruptFileError
			       userInfo:[NSDictionary dictionaryWithObject:message
								  forKey:NSLocalizedDescriptionKey]];
    return NO;
  }
  /* Reverting to the saved file: unpaper would replace it. */
  [self _stopUnpaper];
  ASSIGN(page, newPage);
  [imageView setSelection:NSZeroRect];
  [self _showPage];
  return YES;
}

- (NSData *)dataOfType:(NSString *)type error:(NSError **)error
{
  NSArray *exts = [[NSDocumentController sharedDocumentController]
		    fileExtensionsFromType:type];
  NSData *data = [page dataForFileType:[exts count] ? [exts objectAtIndex:0]
					  : @"png"];

  if (!data && error)
    *error = [NSError errorWithDomain:NSCocoaErrorDomain
				 code:NSFileWriteUnknownError
			     userInfo:[NSDictionary dictionaryWithObject:
						      NSLocalizedString(@"Unable to encode the image", nil)
								  forKey:NSLocalizedDescriptionKey]];
  return data;
}

/* An unsaved scan is offered its name, with the extension of its type.
   GNUstep runs the panel with the document's file name, which it has
   none of yet, so pass the name here rather than to prepareSavePanel:. */
- (NSInteger)runModalSavePanel:(NSSavePanel *)savePanel
	     withAccessoryView:(NSView *)accessoryView
{
  NSArray *exts = [[NSDocumentController sharedDocumentController]
		    fileExtensionsFromType:[self fileType]];

  if ([self fileName])
    return [super runModalSavePanel:savePanel withAccessoryView:accessoryView];
  if (accessoryView)
    [savePanel setAccessoryView:accessoryView];
  return [savePanel runModalForDirectory:[savePanel directory]
				    file:[[self displayName]
					   stringByAppendingPathExtension:
					     [exts count] ? [exts objectAtIndex:0]
					     : @"png"]];
}

/* PDF is not one of the document types: pages cannot be read back from
   it, GNUstep's Save To refuses to write types that cannot be read, and
   the Open panel would offer PDF files. */
- (void)exportAsPDF:(id)sender
{
  NSSavePanel *savePanel = [NSSavePanel savePanel];
  NSString *file = [self fileName], *directory, *name, *error = nil;
  NSData *data;

  if (!page || scanner)
    return;
  directory = file ? [file stringByDeletingLastPathComponent]
    : [savePanel directory];
  name = file ? [[file lastPathComponent] stringByDeletingPathExtension]
    : [self displayName];
  [savePanel setTitle:NSLocalizedString(@"Export as PDF", nil)];
  [savePanel setAccessoryView:nil];
  [savePanel setAllowedFileTypes:[NSArray arrayWithObject:@"pdf"]];
  if ([savePanel runModalForDirectory:directory
				 file:[name stringByAppendingPathExtension:@"pdf"]]
      != NSOKButton)
    return;
  file = [savePanel filename];
  data = pdf_with_pages([NSArray arrayWithObject:page]);
  if (!data)
    error = NSLocalizedString(@"Unable to encode the image", nil);
  else if (![data writeToFile:file atomically:YES])
    error = [NSString stringWithFormat:NSLocalizedString(@"Unable to write %@", nil),
		      file];
  if (error)
    NSRunAlertPanel(NSLocalizedString(@"Export failed", nil), @"%@",
		    NSLocalizedString(@"OK", nil), nil, nil, error);
}

/*
 * Closing
 */

/* Closing the window of a scan cancels it; the document closes when
   the scan is over. */
- (BOOL)canCloseDocument
{
  if (scanner) {
    closeAfterScan = YES;
    [scanner cancelScan];
    return NO;
  }
  return [super canCloseDocument];
}

- (void)close
{
  [self _stopUnpaper];
  [super close];
}

/*
 * Scanning
 */

- (void)scanWithScanner:(Scanner *)aScanner
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  NSEnumerator *e;
  NSWindowController *wc;

  if (page || scanner)
    return;
  ASSIGN(scanner, aScanner);
  scanNumber = ++lastScanNumber;
  e = [[self windowControllers] objectEnumerator];
  while ((wc = [e nextObject]))
    [wc synchronizeWindowTitleWithDocumentName];
  [nc addObserver:self
	 selector:@selector(scanFinished:)
	     name:PSScanFinished
	   object:scanner];
  [nc addObserver:self
	 selector:@selector(scanProgress:)
	     name:PSScanProgress
	   object:scanner];
  [nc addObserver:self
	 selector:@selector(scanUpdated:)
	     name:PSScanUpdated
	   object:scanner];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  [scanner startScan];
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
    /* The preview changes in place: no selecting on it. */
    [imageView setAllowsSelection:NO];
    [imageView setImage:previewImage];
  } else {
    /* The bitmap changed in place; drop any cached rendering. */
    [previewImage recache];
    [imageView setNeedsDisplay:YES];
  }
}

- (void)scanFinished:(NSNotification *)not
{
  NSDictionary *info = [not userInfo];
  ScannedPage *scanned = [info objectForKey:@"page"];
  NSString *error = [info objectForKey:@"error"];

  [[NSNotificationCenter defaultCenter] removeObserver:self
						  name:nil
						object:scanner];
  DESTROY(scanner);
  DESTROY(previewImage);
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  /* A page that arrived before a cancel took effect is kept, even if
     the window was closed meanwhile: it can be closed again. */
  if (scanned) {
    ASSIGN(page, scanned);
    [self _showPage];
    [self updateChangeCount:NSChangeDone];
    return;
  }
  [imageView setImage:nil];
  if (error && !closeAfterScan)
    NSRunAlertPanel(NSLocalizedString(@"Scan failed", nil), @"%@",
		    NSLocalizedString(@"OK", nil), nil, nil, error);
  /* Nothing to keep. */
  [self close];
}

/*
 * Changing the image, undoably
 */

/* What an undo restores: the image and the selection on it. */
- (NSDictionary *)_state
{
  return [NSDictionary dictionaryWithObjectsAndKeys:
			 [page image], @"image",
		       [NSValue valueWithRect:[imageView selection]], @"selection",
		       nil];
}

/* Records state, taken before a change named name, for Undo. */
- (void)_registerUndo:(NSDictionary *)state name:(NSString *)name
{
  NSUndoManager *um = [self undoManager];

  [um registerUndoWithTarget:self
		    selector:@selector(_restoreState:)
		      object:state];
  [um setActionName:name];
}

/* Undoes or redoes a change, registering the opposite one. */
- (void)_restoreState:(NSDictionary *)state
{
  NSUndoManager *um = [self undoManager];

  /* Its result would replace the image restored. */
  [self _stopUnpaper];
  [um registerUndoWithTarget:self
		    selector:@selector(_restoreState:)
		      object:[self _state]];
  [page setImage:[state objectForKey:@"image"]];
  [self _showPage];
  [imageView setSelection:[[state objectForKey:@"selection"] rectValue]];
}

- (void)rotateImage:(id)sender
{
  NSDictionary *state;
  NSRect sel = [imageView selection];
  CGFloat oldHeight;

  if (!page || [self isBusy])
    return;
  state = [self _state];
  oldHeight = [[page image] pixelsHigh];
  [page rotate];
  [self _registerUndo:state name:NSLocalizedString(@"Rotate", nil)];
  [self _showPage];
  /* Turn the selection with the page: the top-left corner of the
     rotated selection is the bottom-left one of the old one. */
  if (!NSIsEmptyRect(sel))
    [imageView setSelection:NSMakeRect(oldHeight - NSMaxY(sel), NSMinX(sel),
				       sel.size.height, sel.size.width)];
}

- (void)cropImage:(id)sender
{
  NSDictionary *state;
  NSRect sel = [imageView selection];

  if (!page || [self isBusy] || NSIsEmptyRect(sel))
    return;
  state = [self _state];
  if (![page crop:sel])
    return;
  [self _registerUndo:state name:NSLocalizedString(@"Crop", nil)];
  [imageView setSelection:NSZeroRect];
  [self _showPage];
}

- (void)revertToScan:(id)sender
{
  NSDictionary *state;

  if (![page isModified] || [self isBusy])
    return;
  state = [self _state];
  [page revertToScan];
  [self _registerUndo:state name:NSLocalizedString(@"Revert to Scan", nil)];
  /* The selection was made on the rotated or corrected image. */
  [imageView setSelection:NSZeroRect];
  [self _showPage];
}

/*
 * unpaper
 */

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
  [self _removeUnpaperDir];
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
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

/* The extension of the PNM files unpaper reads and writes. */
- (NSString *)_unpaperExtension
{
  return [[page image] samplesPerPixel] == 1 ? @"pgm" : @"ppm";
}

/* Runs unpaper on the page with the options of correction c. The result
   replaces the page in unpaperFinished:. */
- (void)_unpaper:(PSUnpaperCorrection)c
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *unpaperPath = [PSDocument unpaperPath];
  NSData *pnm;
  NSString *dir, *ext, *input, *output, *errors;
  NSMutableArray *args;
  NSTask *task;
  BOOL launched = YES;

  if (!page || [self isBusy] || !unpaperPath)
    return;
  pnm = [page pnmData];
  if (!pnm)
    return;
  dir = [NSString stringWithFormat:@"PaperScan-%@",
		  [[NSProcessInfo processInfo] globallyUniqueString]];
  ASSIGN(unpaperDir, [NSTemporaryDirectory()
		       stringByAppendingPathComponent:dir]);
  /* Name the files after their type: FFmpeg, which unpaper 7 reads and
     writes them with, goes by the extension. */
  ext = [self _unpaperExtension];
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
  if ([page dpi] > 0)
    [args addObjectsFromArray:
	    [NSArray arrayWithObjects:@"--dpi",
		     [NSString stringWithFormat:@"%d", [page dpi]], nil]];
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
  unpaperCorrection = c;
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
}

- (void)unpaperFinished:(NSNotification *)not
{
  NSDictionary *state = [self _state];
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
				[self _unpaperExtension]]];
    data = [NSData dataWithContentsOfFile:output];
    if (!data)
      error = NSLocalizedString(@"Unpaper produced no image", nil);
    else
      ok = [page setImageFromPNMData:data error:&error];
  } else {
    error = [self _unpaperErrors];
  }
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  [progress setDoubleValue:0];
  if (ok) {
    [self _registerUndo:state name:unpaper_name(unpaperCorrection)];
    /* The corrected image can be another size, its content moved. */
    [imageView setSelection:NSZeroRect];
    [self _showPage];
  }
  DESTROY(unpaperTask);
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

/*
 * Menus
 */

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  SEL action = [item action];

  /* While a scan runs there is no page yet, and while unpaper runs
     its result would replace any change. */
  if (sel_isEqual(action, @selector(saveDocument:)))
    return page && !scanner && [super validateMenuItem:item];
  if (sel_isEqual(action, @selector(saveDocumentAs:))
      || sel_isEqual(action, @selector(saveDocumentTo:))
      || sel_isEqual(action, @selector(exportAsPDF:)))
    return page && !scanner;
  if (sel_isEqual(action, @selector(revertDocumentToSaved:)))
    return ![self isBusy] && [super validateMenuItem:item];
  if (sel_isEqual(action, @selector(revertToScan:)))
    return [page isModified] && ![self isBusy];
  if (sel_isEqual(action, @selector(cropImage:)))
    return page && ![self isBusy] && !NSIsEmptyRect([imageView selection]);
  if (sel_isEqual(action, @selector(rotateImage:))
      || [PSDocument isUnpaperAction:action])
    return page && ![self isBusy];
  return [super validateMenuItem:item];
}

@end
