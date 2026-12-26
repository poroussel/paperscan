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

#ifndef _PSDOCUMENT_H
#define _PSDOCUMENT_H

#import <AppKit/AppKit.h>
#import <Renaissance/Renaissance.h>
#import <Renaissance/GSAutoLayoutVBox.h>
#import "ScannerController.h"
#import "SelectionImageView.h"

/*
 * A page in its own window (Document.gsmarkup). It is either read from
 * a PNG, TIFF or JPEG file, or made empty by the scanner panel and
 * filled by scanWithScanner:, closing itself if the scan fails or is
 * cancelled. Rotating, cropping, unpaper and Revert to Scan replace the
 * page's image and can be undone.
 */
@interface PSDocument : GSMarkupDocument
{
  IBOutlet SelectionImageView *imageView;
  IBOutlet NSProgressIndicator *progress;
  IBOutlet GSAutoLayoutVBox *box;

  ScannedPage *page;          /* nil until scanned or read */
  Scanner *scanner;           /* non-nil while scanning into this page */
  NSImage *previewImage;      /* the scan being filled in */
  BOOL closeAfterScan;        /* closed while scanning: close once over */
  int scanNumber;             /* for the name of an unsaved scan */
  NSTask *unpaperTask;        /* non-nil while unpaper runs */
  NSString *unpaperDir;       /* its temporary files */
  int unpaperCorrection;      /* what it does, for the Undo menu */
}

/* The unpaper executable in PATH, or nil if it is not installed. */
+ (NSString *)unpaperPath;
/* YES for the actions of the Unpaper menu. */
+ (BOOL)isUnpaperAction:(SEL)action;

/* Scans a page into this empty document with the scanner's settings. */
- (void)scanWithScanner:(Scanner *)aScanner;
/* YES while a scan or unpaper runs on this page. */
- (BOOL)isBusy;

/* Saves a PDF copy of the page; the document itself stays unsaved. */
- (void)exportAsPDF:(id)sender;
- (void)rotateImage:(id)sender;
- (void)cropImage:(id)sender;
- (void)revertToScan:(id)sender;
- (void)unpaperCleanUp:(id)sender;
- (void)unpaperStraighten:(id)sender;
- (void)unpaperRemoveDarkEdges:(id)sender;
- (void)unpaperRemoveSpecks:(id)sender;
@end

#endif
