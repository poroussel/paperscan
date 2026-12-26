/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-12-15 by philou
 *
 * A document: pages, scanned or read from an image file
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
- (void)_registerPagesUndoNamed:(NSString *)name;
- (void)_showPage;
- (void)_stopUnpaper;
- (void)_unpaper:(PSUnpaperCorrection)c;
@end

@implementation PSDocument

- (id)init
{
  if ((self = [super init]))
    pages = [NSMutableArray new];
  return self;
}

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
  [pages release];
  [page release];
  [pageBar release];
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
  /* It comes and goes in the box. */
  [pageBar retain];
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

/* Shows which page is shown, unless there is only one. While scanning it
   is the one to come. */
- (void)_updatePageBar
{
  NSUInteger count = [pages count] + (scanner ? 1 : 0), index;

  if (count > 1 && ![pageBar superview]) {
    /* The box takes its size as the smallest it can have. */
    [(id)pageBar sizeToFitContent];
    [box addView:pageBar];
    [box setHorizontalAlignment:GSAutoLayoutAlignCenter forView:pageBar];
  } else if (count <= 1 && [pageBar superview]) {
    [box removeView:pageBar];
  }
  if (count <= 1)
    return;
  index = scanner ? count - 1 : [pages indexOfObjectIdenticalTo:page];
  [pageLabel setStringValue:[NSString stringWithFormat:@"%lu / %lu",
				      (unsigned long)index + 1,
				      (unsigned long)count]];
  [previousButton setEnabled:!scanner && index > 0];
  [nextButton setEnabled:!scanner && index + 1 < count];
}

/* Shows the page, or nothing while the next one is scanned: the scan
   shows itself in scanUpdated:. */
- (void)_showPage
{
  NSBitmapImageRep *rep = scanner ? nil : [page image];
  NSImage *img = nil;

  if (rep) {
    img = AUTORELEASE([[NSImage alloc] initWithSize:[rep size]]);
    [img addRepresentation:rep];
  }
  [imageView setImage:img];
  [imageView setAllowsSelection:(rep != nil)];
  [self _updatePageBar];
}

/* Makes aPage, one of the pages, the one shown, without a selection. */
- (void)_goToPage:(ScannedPage *)aPage
{
  ASSIGN(page, aPage);
  [imageView setSelection:NSZeroRect];
  [self _showPage];
}

- (void)nextPage:(id)sender
{
  NSUInteger index = [pages indexOfObjectIdenticalTo:page];

  if (page && !scanner && index + 1 < [pages count])
    [self _goToPage:[pages objectAtIndex:index + 1]];
}

- (void)previousPage:(id)sender
{
  NSUInteger index = [pages indexOfObjectIdenticalTo:page];

  if (page && !scanner && index > 0)
    [self _goToPage:[pages objectAtIndex:index - 1]];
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
  NSArray *newPages = [ScannedPage pagesWithData:data error:&message];
  NSUInteger index = page ? [pages indexOfObjectIdenticalTo:page] : 0;

  if (!newPages) {
    if (error)
      *error = [NSError errorWithDomain:NSCocoaErrorDomain
				   code:NSFileReadCorruptFileError
			       userInfo:[NSDictionary dictionaryWithObject:message
								  forKey:NSLocalizedDescriptionKey]];
    return NO;
  }
  /* Reverting to the saved file: unpaper would replace it. */
  [self _stopUnpaper];
  [pages setArray:newPages];
  [self _goToPage:[pages objectAtIndex:MIN(index, [pages count] - 1)]];
  return YES;
}

/* YES if a file of this type can hold several pages. */
- (BOOL)_typeHoldsPages:(NSString *)type
{
  return [[[NSDocumentController sharedDocumentController]
	    fileExtensionsFromType:type] containsObject:@"tiff"];
}

/* Several pages are only offered the types that keep them all. */
- (NSArray *)writableTypesForSaveOperation:(NSSaveOperationType)op
{
  NSEnumerator *e = [[super writableTypesForSaveOperation:op] objectEnumerator];
  NSMutableArray *types = [NSMutableArray array];
  NSString *type;

  while ((type = [e nextObject]))
    if ([pages count] <= 1 || [self _typeHoldsPages:type])
      [types addObject:type];
  return types;
}

/* YES if saving the document as the type it has would lose pages. */
- (BOOL)_needsOtherType
{
  return [pages count] > 1 && ![self _typeHoldsPages:[self fileType]];
}

/* Save asks for another file rather than fail: GNUstep moves the old one
   away before it asks for the data, and would not put it back. */
- (void)saveDocumentWithDelegate:(id)delegate
		 didSaveSelector:(SEL)didSaveSelector
		     contextInfo:(void *)contextInfo
{
  if ([self _needsOtherType])
    [self runModalSavePanelForSaveOperation:NSSaveAsOperation
				   delegate:delegate
			    didSaveSelector:didSaveSelector
				contextInfo:contextInfo];
  else
    [super saveDocumentWithDelegate:delegate
		    didSaveSelector:didSaveSelector
			contextInfo:contextInfo];
}

/* The save panel starts with the document's type, so give it one that is
   offered, until the document is saved in another file. */
- (void)runModalSavePanelForSaveOperation:(NSSaveOperationType)op
				 delegate:(id)delegate
			  didSaveSelector:(SEL)didSaveSelector
			      contextInfo:(void *)contextInfo
{
  NSString *type = nil, *file = RETAIN([self fileName]);

  /* The delegate may close the document once it is saved. */
  RETAIN(self);
  if ([self _needsOtherType]) {
    type = RETAIN([self fileType]);
    [self setFileType:[[self writableTypesForSaveOperation:op] objectAtIndex:0]];
  }
  [super runModalSavePanelForSaveOperation:op
				  delegate:delegate
			   didSaveSelector:didSaveSelector
			       contextInfo:contextInfo];
  if (type && (file == [self fileName] || [file isEqual:[self fileName]]))
    [self setFileType:type];
  RELEASE(type);
  RELEASE(file);
  RELEASE(self);
}

- (NSData *)dataOfType:(NSString *)type error:(NSError **)error
{
  NSArray *exts = [[NSDocumentController sharedDocumentController]
		    fileExtensionsFromType:type];
  NSString *message = NSLocalizedString(@"Unable to encode the image", nil);
  NSData *data = nil;

  if ([pages count] <= 1)
    data = [page dataForFileType:[exts count] ? [exts objectAtIndex:0]
				 : @"png"];
  else if ([self _typeHoldsPages:type])
    data = [ScannedPage TIFFDataWithPages:pages];
  else   /* a TIFF file named .png, say */
    message = NSLocalizedString(@"Only TIFF files can hold several pages", nil);
  if (!data && error)
    *error = [NSError errorWithDomain:NSCocoaErrorDomain
				 code:NSFileWriteUnknownError
			     userInfo:[NSDictionary dictionaryWithObject:message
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
  data = pdf_with_pages(pages);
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
   the scan is over, after asking to save the other pages. */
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

- (BOOL)canAddPage
{
  return page && ![self isBusy];
}

- (void)scanWithScanner:(Scanner *)aScanner
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  NSEnumerator *e;
  NSWindowController *wc;

  if ([self isBusy])
    return;
  ASSIGN(scanner, aScanner);
  closeAfterScan = NO;
  if (!page)
    scanNumber = ++lastScanNumber;
  [self _showPage];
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
    /* The first page cannot be undone: there would be nothing left. */
    if (page)
      [self _registerPagesUndoNamed:NSLocalizedString(@"Add Page", nil)];
    else
      [self updateChangeCount:NSChangeDone];
    [pages addObject:scanned];
    [self _goToPage:scanned];
    return;
  }
  [self _showPage];
  if (error && !closeAfterScan)
    NSRunAlertPanel(NSLocalizedString(@"Scan failed", nil), @"%@",
		    NSLocalizedString(@"OK", nil), nil, nil, error);
  if (!page)
    /* Nothing to keep. */
    [self close];
  else if (closeAfterScan)
    /* Asks to save. Later, as others observe the end of the scan. */
    [[[[self windowControllers] lastObject] window]
      performSelector:@selector(performClose:)
	   withObject:self
	   afterDelay:0];
}

/*
 * Changing the image, undoably
 */

/* What an undo restores: the image of aPage and the selection on it,
   which only the page shown has. */
- (NSDictionary *)_stateOfPage:(ScannedPage *)aPage
{
  NSRect sel = aPage == page ? [imageView selection] : NSZeroRect;

  return [NSDictionary dictionaryWithObjectsAndKeys:
			 aPage, @"page",
		       [aPage image], @"image",
		       [NSValue valueWithRect:sel], @"selection",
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

/* Undoes or redoes a change, registering the opposite one, and shows
   the page it was made on. */
- (void)_restoreState:(NSDictionary *)state
{
  NSUndoManager *um = [self undoManager];
  ScannedPage *changed = [state objectForKey:@"page"];

  /* Its result would replace the image restored. */
  [self _stopUnpaper];
  [um registerUndoWithTarget:self
		    selector:@selector(_restoreState:)
		      object:[self _stateOfPage:changed]];
  [changed setImage:[state objectForKey:@"image"]];
  [self _goToPage:changed];
  [imageView setSelection:[[state objectForKey:@"selection"] rectValue]];
}

/* Records the pages, before some are added or removed, for Undo. */
- (void)_registerPagesUndoNamed:(NSString *)name
{
  NSUndoManager *um = [self undoManager];

  [um registerUndoWithTarget:self
		    selector:@selector(_restorePages:)
		      object:[NSDictionary dictionaryWithObjectsAndKeys:
					     [NSArray arrayWithArray:pages], @"pages",
					   page, @"page", nil]];
  if (name)
    [um setActionName:name];
}

/* Undoes or redoes such a change, registering the opposite one. */
- (void)_restorePages:(NSDictionary *)state
{
  /* It may work on a page that goes away. */
  [self _stopUnpaper];
  [self _registerPagesUndoNamed:nil];
  [pages setArray:[state objectForKey:@"pages"]];
  [self _goToPage:[state objectForKey:@"page"]];
}

/* Moves the page shown by offset places, if there is one there. */
- (BOOL)_canMovePageBy:(int)offset
{
  NSInteger index = [pages indexOfObjectIdenticalTo:page];

  return page && ![self isBusy] && index + offset >= 0
    && index + offset < (NSInteger)[pages count];
}

- (void)_movePageBy:(int)offset name:(NSString *)name
{
  NSUInteger index = [pages indexOfObjectIdenticalTo:page];

  if (![self _canMovePageBy:offset])
    return;
  [self _registerPagesUndoNamed:name];
  [pages exchangeObjectAtIndex:index withObjectAtIndex:index + offset];
  [self _updatePageBar];
}

- (void)movePageUp:(id)sender
{
  [self _movePageBy:-1 name:NSLocalizedString(@"Move Page Up", nil)];
}

- (void)movePageDown:(id)sender
{
  [self _movePageBy:1 name:NSLocalizedString(@"Move Page Down", nil)];
}

/* Shows the page that takes its place, or the last one. */
- (void)deletePage:(id)sender
{
  NSUInteger index = [pages indexOfObjectIdenticalTo:page];

  if ([pages count] <= 1 || [self isBusy])
    return;
  [self _registerPagesUndoNamed:NSLocalizedString(@"Delete Page", nil)];
  [pages removeObjectAtIndex:index];
  [self _goToPage:[pages objectAtIndex:MIN(index, [pages count] - 1)]];
}

- (void)rotateImage:(id)sender
{
  NSDictionary *state;
  NSRect sel = [imageView selection];
  CGFloat oldHeight;

  if (!page || [self isBusy])
    return;
  state = [self _stateOfPage:page];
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
  state = [self _stateOfPage:page];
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
  state = [self _stateOfPage:page];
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
  DESTROY(unpaperPage);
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
- (NSString *)_unpaperExtension:(ScannedPage *)aPage
{
  return [[aPage image] samplesPerPixel] == 1 ? @"pgm" : @"ppm";
}

/* Runs unpaper on the page shown with the options of correction c. The
   result replaces its image in unpaperFinished:, even if another page
   is shown by then. */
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
  ext = [self _unpaperExtension:page];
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
  ASSIGN(unpaperPage, page);
  unpaperCorrection = c;
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
}

- (void)unpaperFinished:(NSNotification *)not
{
  NSDictionary *state = [self _stateOfPage:unpaperPage];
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
				[self _unpaperExtension:unpaperPage]]];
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
  if (ok) {
    [self _registerUndo:state name:unpaper_name(unpaperCorrection)];
    /* The corrected image can be another size, its content moved: show
       it without the selection. */
    if (page == unpaperPage)
      [self _goToPage:page];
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

/*
 * Menus
 */

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  SEL action = [item action];

  /* While a scan runs its page is shown, not the one to change, and
     while unpaper runs its result would replace any change. */
  if (sel_isEqual(action, @selector(saveDocument:)))
    return page && !scanner && [super validateMenuItem:item];
  if (sel_isEqual(action, @selector(saveDocumentAs:))
      || sel_isEqual(action, @selector(saveDocumentTo:))
      || sel_isEqual(action, @selector(exportAsPDF:)))
    return page && !scanner;
  if (sel_isEqual(action, @selector(revertDocumentToSaved:)))
    return ![self isBusy] && [super validateMenuItem:item];
  if (sel_isEqual(action, @selector(nextPage:)))
    return page && !scanner && page != [pages lastObject];
  if (sel_isEqual(action, @selector(previousPage:)))
    return page && !scanner && page != [pages objectAtIndex:0];
  if (sel_isEqual(action, @selector(movePageUp:)))
    return [self _canMovePageBy:-1];
  if (sel_isEqual(action, @selector(movePageDown:)))
    return [self _canMovePageBy:1];
  if (sel_isEqual(action, @selector(deletePage:)))
    return [pages count] > 1 && ![self isBusy];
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
