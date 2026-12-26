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

#ifndef _SCANPANELCONTROLLER_H
#define _SCANPANELCONTROLLER_H

#import <AppKit/AppKit.h>
#import "ScannerController.h"

/*
 * Owns the scanner panel (ScanPanel.gsmarkup): the scanner, mode,
 * resolution, brightness and contrast to scan with, the Scan button,
 * which scans into a new document, and the Add button, which adds a
 * page to the frontmost one. One scan runs at a time.
 */
@interface ScanPanelController : NSObject
{
  IBOutlet NSPanel *panel;
  IBOutlet NSPopUpButton *pubScanner;
  IBOutlet NSPopUpButton *pubResolution;
  IBOutlet NSPopUpButton *pubMode;
  IBOutlet NSButton *btScan;
  IBOutlet NSButton *btAdd;
  IBOutlet NSProgressIndicator *progress;
  IBOutlet NSSlider *brightnessSlider;
  IBOutlet NSTextField *brightnessValue;
  IBOutlet NSSlider *contrastSlider;
  IBOutlet NSTextField *contrastValue;

  ScannerController *sctrl;
  Scanner *scanningScanner;   /* non-nil while a scan runs */
  NSString *scanTitle;        /* the Scan button's title */
  BOOL terminateAfterScan;    /* quitting: terminate once it is over */
}

/* Loads the panel and starts looking for scanners. */
- (id)init;
- (void)showPanel;
- (BOOL)isScanning;
/* Cancels the scan, then lets the application terminate when it is
   over (it replied NSTerminateLater). */
- (void)cancelScanAndTerminate;

- (void)scanPage:(id)sender;
- (void)addPage:(id)sender;
- (void)setScanner:(id)sender;
- (void)setResolution:(id)sender;
- (void)setMode:(id)sender;
- (void)setBrightness:(id)sender;
- (void)setContrast:(id)sender;
- (Scanner *)selectedScanner;
@end

#endif
