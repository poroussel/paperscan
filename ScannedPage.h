/*
 * Project: PaperScan
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-11-28 by philou
 *
 * A scanned page, assembled from rows as they arrive
 */

#ifndef _SCANNEDPAGE_H
#define _SCANNEDPAGE_H

#import <AppKit/AppKit.h>

/*
 * An 8-bit gray or RGB image filled in row by row during a scan. Not
 * thread-safe: use it from one thread only.
 */
@interface ScannedPage : NSObject
{
  NSMutableData *buffer;
  int width, height, channels, dpi;
  int rows[3];            /* rows received, per channel for three-pass */
  BOOL threePass;
  NSBitmapImageRep *preview;  /* shares buffer's bytes */
}

/* height is -1 when unknown; the page then grows with the rows added. */
- (id)initWithWidth:(int)w height:(int)h channels:(int)c dpi:(int)d;
/* Adds rows of 8-bit samples starting at row first. channel is -1, or
   for a three-pass scan the channel (0-2) the rows carry. */
- (void)addRows:(NSData *)data first:(int)first channel:(int)channel;
/* The page as scanned so far, white where no row arrived yet, or nil
   before the first row of a page of unknown height. It shares the
   page's bytes: it is updated in place, but replaced when a page of
   unknown height grows, and is only valid while the page exists. */
- (NSBitmapImageRep *)preview;
/* An owned copy of the rows received, or nil and sets *error. */
- (NSBitmapImageRep *)image:(NSString **)error;
@end

#endif
