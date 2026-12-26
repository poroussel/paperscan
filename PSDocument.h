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

#ifndef _PSDOCUMENT_H
#define _PSDOCUMENT_H

#import <AppKit/AppKit.h>
#import <Renaissance/Renaissance.h>
#import <Renaissance/GSAutoLayoutVBox.h>
#import "ScannerController.h"
#import "SelectionImageView.h"

/*
 * Pages in a window (Document.gsmarkup) showing one at a time. They are
 * either read from a PNG, TIFF or JPEG file, several from a TIFF file
 * only, or the document is made empty by the scanner panel and filled by
 * scanWithScanner:, closing itself if the scan fails or is cancelled.
 * Later scans add pages at the end, which can be undone.
 * Rotating, cropping, unpaper and Revert to Scan replace the image of
 * the page shown and can be undone.
 */
@interface PSDocument : GSMarkupDocument
{
  IBOutlet SelectionImageView *imageView;
  IBOutlet NSProgressIndicator *progress;

  IBOutlet GSAutoLayoutVBox *box;
  IBOutlet NSView *pageBar;   /* in box only when there are several pages */
  IBOutlet NSButton *previousButton;
  IBOutlet NSButton *nextButton;
  IBOutlet NSTextField *pageLabel;

  NSMutableArray *pages;      /* empty until scanned or read */
  ScannedPage *page;          /* the one shown, or nil */
  Scanner *scanner;           /* non-nil while scanning a page */
  NSImage *previewImage;      /* the scan being filled in */
  BOOL closeAfterScan;        /* closed while scanning: close once over */
  int scanNumber;             /* for the name of an unsaved scan */
  NSTask *unpaperTask;        /* non-nil while unpaper runs */
  ScannedPage *unpaperPage;   /* the page it works on */
  NSString *unpaperDir;       /* its temporary files */
  int unpaperCorrection;      /* what it does, for the Undo menu */
}

/* The unpaper executable in PATH, or nil if it is not installed. */
+ (NSString *)unpaperPath;
/* YES for the actions of the Unpaper menu. */
+ (BOOL)isUnpaperAction:(SEL)action;

/* Scans a page with the scanner's settings, and adds it at the end. */
- (void)scanWithScanner:(Scanner *)aScanner;
/* YES if it has pages and scanWithScanner: can add one now. */
- (BOOL)canAddPage;
/* YES while a scan or unpaper runs on this document. */
- (BOOL)isBusy;

/* Saves a PDF copy of the pages; the document itself stays unsaved. */
- (void)exportAsPDF:(id)sender;
- (void)nextPage:(id)sender;
- (void)previousPage:(id)sender;
/* These change the order of the pages, or remove the one shown, unless
   it is the only one. */
- (void)movePageUp:(id)sender;
- (void)movePageDown:(id)sender;
- (void)deletePage:(id)sender;
- (void)rotateImage:(id)sender;
- (void)cropImage:(id)sender;
- (void)revertToScan:(id)sender;
- (void)unpaperCleanUp:(id)sender;
- (void)unpaperStraighten:(id)sender;
- (void)unpaperRemoveDarkEdges:(id)sender;
- (void)unpaperRemoveSpecks:(id)sender;
@end

#endif
