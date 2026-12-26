/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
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
 * An 8-bit gray or RGB image filled in row by row during a scan, then,
 * once finished, the scanned image, which can be rotated and encoded for
 * saving. A page can also be made finished from an image file. Not
 * thread-safe: use it from one thread only.
 */
@interface ScannedPage : NSObject
{
  NSMutableData *buffer;
  int width, height, channels, dpi;
  int rows[3];            /* rows received, per channel for three-pass */
  BOOL threePass;
  NSBitmapImageRep *preview;  /* shares buffer's bytes */
  NSBitmapImageRep *image;    /* once finished */
  NSBitmapImageRep *scan;     /* image as scanned, for revertToScan */
}

/* height is -1 when unknown; the page then grows with the rows added. */
- (id)initWithWidth:(int)w height:(int)h channels:(int)c dpi:(int)d;
/* The finished pages in data, a PNG, TIFF, JPEG... file: one, or as many
   as a TIFF file has, without its thumbnails. They are converted to
   8-bit gray or RGB, with the resolution the file records. Returns nil
   and sets *error if any of them cannot be read. */
+ (NSArray *)pagesWithData:(NSData *)data error:(NSString **)error;
/* The images of finished pages as one LZW-compressed TIFF file, or nil
   if they cannot be encoded. */
+ (NSData *)TIFFDataWithPages:(NSArray *)pages;
/* Adds rows of 8-bit samples starting at row first. channel is -1, or
   for a three-pass scan the channel (0-2) the rows carry. */
- (void)addRows:(NSData *)data first:(int)first channel:(int)channel;
/* The page as scanned so far, white where no row arrived yet, or nil
   before the first row of a page of unknown height. It shares the
   page's bytes: it is updated in place, but replaced when a page of
   unknown height grows, and is nil once the page is finished. */
- (NSBitmapImageRep *)preview;
/* Ends the scan: makes the image from the rows received and frees
   them. Returns NO and sets *error if there are no usable rows. Rows
   can no longer be added afterwards. */
- (BOOL)finish:(NSString **)error;

/* The methods below need a finished page. */
/* The image, nil until finished. */
- (NSBitmapImageRep *)image;
/* Replaces the image with rep, an 8-bit meshed gray or RGB bitmap
   such as an earlier image, to undo a change. */
- (void)setImage:(NSBitmapImageRep *)rep;
/* Turns the image 90 degrees clockwise. */
- (void)rotate;
/* Keeps only the part of the image inside region (in pixels, origin at
   the top-left). Returns NO if that part is empty. */
- (BOOL)crop:(NSRect)region;
/* The image encoded for a file with the given extension: JPEG for
   jpg/jpeg, LZW-compressed TIFF for tif/tiff, otherwise PNG with its
   resolution recorded. */
- (NSData *)dataForFileType:(NSString *)extension;
/* The resolution in dpi, or 0 if unknown. */
- (int)dpi;
/* The image as a binary PGM (gray) or PPM (RGB) file. */
- (NSData *)pnmData;
/* Replaces the image with an 8-bit binary PGM or PPM file, keeping the
   resolution. Returns NO and sets *error if the data cannot be read. */
- (BOOL)setImageFromPNMData:(NSData *)data error:(NSString **)error;
/* The image as scanned, or as read by pagesWithData:error:. */
- (NSBitmapImageRep *)scan;
/* YES if the image was rotated, cropped or replaced since it was
   scanned. */
- (BOOL)isModified;
/* Undoes the rotations, crops and replacements: back to the image as
   scanned. */
- (void)revertToScan;
@end

#endif
