/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-11-29 by philou
 *
 * An image view in which the user can select a rectangle
 */

#ifndef _SELECTIONIMAGEVIEW_H
#define _SELECTIONIMAGEVIEW_H

#import <AppKit/AppKit.h>

/* Posted when the user changes the selection, object the view. */
extern NSString *PSSelectionChanged;

/*
 * Shows its image scaled proportionally to fit, and lets the user drag
 * out a rectangle on it when allowsSelection is set. A click without
 * dragging, or Escape, clears the selection.
 *
 * The selection is in pixels of the image's bitmap, with the origin at
 * the top-left corner like the bitmap rows; NSZeroRect means none.
 * Changing the image keeps it: the owner decides when it no longer
 * applies.
 *
 * While allowsSelection is set the image is drawn from a copy scaled
 * to the displayed size, made again only when that size or the image
 * changes, so dragging does not redraw the full-size image. Without it
 * (during a scan, when the image changes in place) the image is drawn
 * scaled every time and the selection is hidden.
 */
@interface SelectionImageView : NSImageView
{
  NSRect selection;
  BOOL allowsSelection;
  NSImage *displayImage;   /* the image scaled to the displayed size */
  NSPoint anchor;          /* where the drag started, in pixels */
  NSRect dragStartSelection;
}

- (NSRect)selection;
- (void)setSelection:(NSRect)rect;
- (BOOL)allowsSelection;
- (void)setAllowsSelection:(BOOL)flag;
@end

#endif
