/* 
 * Project: PaperScan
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
  NSLock *deviceLock;     /* guards closing against cancelScan */
  volatile BOOL cancelRequested;

  /* Image being assembled; used on the main thread only. */
  NSMutableData *scanBuffer;
  int scanWidth, scanHeight, scanChannels, scanDpi;
  int scanRows[3];        /* rows received, per channel for three-pass */
  BOOL scanThreePass;
  NSBitmapImageRep *scanPreview;  /* shares scanBuffer's bytes */
}

- (id)initWithSANEDevice:(SANE_Device *)device;
- (NSString *)model;
- (NSString *)name;
- (BOOL)openDevice;
- (void)closeDevice;
- (BOOL)isOpen;
- (void)readOptions;
- (NSArray *)resolutions;
- (int)resolution;
- (void)setResolution:(int)dpi;
- (NSArray *)modes;
- (NSString *)mode;
- (void)setMode:(NSString *)aMode;
- (void)startScan;
- (void)cancelScan;
@end

extern NSString * const PSDeviceListUpdated;
/* Posted on the main thread with the Scanner as object and either
   an "image" (NSBitmapImageRep), an "error" (NSString) or "cancelled"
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
