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
 
#ifndef _PCAPPPROJ_APPCONTROLLER_H
#define _PCAPPPROJ_APPCONTROLLER_H

#import "ScannerController.h"
#import "SelectionImageView.h"

@interface AppController : NSObject
{
  IBOutlet NSPopUpButton *pubScanner;
  IBOutlet NSPopUpButton *pubResolution;
  IBOutlet NSPopUpButton *pubMode;
  IBOutlet SelectionImageView *imageView;
  IBOutlet NSButton *btScan;
  IBOutlet NSProgressIndicator *progress;
  IBOutlet NSSlider *brightnessSlider;
  IBOutlet NSTextField *brightnessValue;
  IBOutlet NSSlider *contrastSlider;
  IBOutlet NSTextField *contrastValue;

  ScannerController *sctrl;
  ScannedPage *scannedPage;   /* the last finished scan */
  BOOL pageUnsaved;           /* scannedPage changed since last saved */
  Scanner *scanningScanner;   /* non-nil while a scan runs */
  NSImage *previousImage;     /* shown again if the scan fails */
  NSImage *previewImage;      /* the scan being filled in */
  NSString *scanTitle;        /* the Scan button's title */
  NSString *unpaperPath;      /* nil if unpaper is not installed */
  NSTask *unpaperTask;        /* non-nil while unpaper runs */
  NSString *unpaperDir;       /* its temporary files */
  ScannedPage *unpaperPage;   /* the page it corrects */
}

- (void)showPrefPanel:(id)sender;
- (void)scanPage:(id)sender;
- (void)saveImage:(id)sender;
- (void)rotateImage:(id)sender;
- (void)unpaperCleanUp:(id)sender;
- (void)unpaperStraighten:(id)sender;
- (void)unpaperRemoveDarkEdges:(id)sender;
- (void)unpaperRemoveSpecks:(id)sender;
- (void)revertToScan:(id)sender;
- (void)setScanner:(id)sender;
- (void)setResolution:(id)sender;
- (void)setMode:(id)sender;
- (void)setBrightness:(id)sender;
- (void)setContrast:(id)sender;
- (Scanner *)selectedScanner;
- (void)updateResolutions:(Scanner *)scanner;
- (void)updateModes:(Scanner *)scanner;
- (void)updateAdjustments:(Scanner *)scanner;

@end

#endif
