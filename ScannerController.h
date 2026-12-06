/* 
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2012-05-10 23:40:08 +0200 by philou
 * 
 */
 
#ifndef _SCANNERCONTROLLER_H
#define _SCANNERCONTROLLER_H

#include <sane/sane.h>
#include <sane/saneopts.h>
#import "ScannedPage.h"

/* Image adjustments a scanner may offer. */
typedef enum {
  PSBrightness,
  PSContrast,
  PSAdjustmentCount
} PSAdjustment;

@interface Scanner : NSObject
{
  NSString *name;
  NSString *vendor;
  NSString *model;
  NSString *type;
  BOOL open;
  SANE_Handle handle;
  NSArray *resolutions;   /* NSNumbers in dpi, nil if not settable */
  int resolution;         /* dpi to scan at, 0 for the device default */
  NSArray *modes;         /* NSStrings, nil if not settable */
  NSString *mode;         /* mode to scan in, nil for the device default */
  struct {
    BOOL available;       /* active and settable in the chosen mode */
    BOOL chosen;          /* value set, kept while unavailable */
    double min, max, quant;
    double value;         /* in the option's unit, usually percent */
  } adjust[PSAdjustmentCount];
  volatile BOOL cancelRequested;

  ScannedPage *page;      /* being scanned; main thread only */
}

- (id)initWithSANEDevice:(SANE_Device *)device;
- (NSString *)model;
- (NSString *)name;
/* "vendor model": identifies the model whatever port it is on. */
- (NSString *)preferencesKey;
- (BOOL)openDevice;
- (void)closeDevice;
- (BOOL)isOpen;
/* Reads the device's modes, resolutions and adjustments for the chosen
   mode. Each setting keeps the value chosen if the device still offers
   it, else takes the one last used with this scanner model, else the
   device's own. Call it again after changing the mode. */
- (void)readOptions;
- (NSArray *)resolutions;
- (int)resolution;
- (void)setResolution:(int)dpi;
- (NSArray *)modes;
- (NSString *)mode;
- (void)setMode:(NSString *)aMode;
/* Whether the device handles adjustment a in the chosen mode. */
- (BOOL)hasAdjustment:(PSAdjustment)a;
- (double)minimumOfAdjustment:(PSAdjustment)a;
- (double)maximumOfAdjustment:(PSAdjustment)a;
- (double)valueOfAdjustment:(PSAdjustment)a;
/* Sets adjustment a, rounded to the steps the device allows. */
- (void)setValue:(double)v ofAdjustment:(PSAdjustment)a;
/* Saves the mode and resolution as this scanner model's preferences,
   then scans in the background. */
- (void)startScan;
- (void)cancelScan;
@end

extern NSString * const PSDeviceListUpdated;
/* Posted on the main thread with the Scanner as object and either
   a finished "page" (ScannedPage), an "error" (NSString) or "cancelled"
   in userInfo. */
extern NSString * const PSScanFinished;
/* Posted on the main thread during a scan with a "progress" NSNumber
   in userInfo: 0 to 1, or -1 when the scan length is unknown. */
extern NSString * const PSScanProgress;
/* Posted on the main thread when the scan starts and as rows arrive, with
   the partial scan as an "image" (NSBitmapImageRep) in userInfo. It is
   updated in place, or replaced by a taller one when the scan length is
   unknown, and is only valid until PSScanFinished. */
extern NSString * const PSScanUpdated;

@interface ScannerController : NSObject
{
}

- (void)buildDeviceList;
- (NSArray *)availableScanner;
@end

#endif
