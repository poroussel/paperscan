/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-11-29 by philou
 *
 */

#import "SelectionImageView.h"

NSString *PSSelectionChanged = @"PSSelectionChanged";

/* Space between the bounds and the image: the bezel and a margin. */
#define BORDER 4

@interface SelectionImageView (Private)
- (NSSize)_pixelSize;
- (NSRect)_imageRect;
- (NSPoint)_pixelPointForEvent:(NSEvent *)event;
- (NSRect)_viewRectForSelection:(NSRect)sel;
- (void)_changeSelection:(NSRect)sel;
@end

@implementation SelectionImageView

- (id)initWithFrame:(NSRect)frame
{
  if ((self = [super initWithFrame:frame])) {
    selection = NSZeroRect;
    [self setEditable:NO];
  }
  return self;
}

- (void)dealloc
{
  [displayImage release];
  [super dealloc];
}

/* The image's size in pixels, from its bitmap if it has one. */
- (NSSize)_pixelSize
{
  NSImageRep *rep = [[[self image] representations] lastObject];

  if ([rep pixelsWide] > 0 && [rep pixelsHigh] > 0)
    return NSMakeSize([rep pixelsWide], [rep pixelsHigh]);
  return [[self image] size];
}

/* Where the image is drawn: scaled proportionally to fit, centered,
   on whole points so that the scaled copy is drawn unscaled. */
- (NSRect)_imageRect
{
  NSRect content = NSInsetRect([self bounds], BORDER, BORDER);
  NSSize px = [self _pixelSize];
  CGFloat scale, w, h;

  if (![self image] || px.width <= 0 || px.height <= 0
      || content.size.width <= 0 || content.size.height <= 0)
    return NSZeroRect;
  scale = MIN(content.size.width / px.width, content.size.height / px.height);
  w = MAX(1, floor(px.width * scale));
  h = MAX(1, floor(px.height * scale));
  return NSMakeRect(floor(NSMinX(content) + (content.size.width - w) / 2),
		    floor(NSMinY(content) + (content.size.height - h) / 2),
		    w, h);
}

/* The pixel under the event, kept inside the image. */
- (NSPoint)_pixelPointForEvent:(NSEvent *)event
{
  NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
  NSRect r = [self _imageRect];
  NSSize px = [self _pixelSize];
  CGFloat x = (p.x - NSMinX(r)) * px.width / r.size.width;
  CGFloat y = (NSMaxY(r) - p.y) * px.height / r.size.height;

  x = MAX(0, MIN(px.width, floor(x + 0.5)));
  y = MAX(0, MIN(px.height, floor(y + 0.5)));
  return NSMakePoint(x, y);
}

/* sel, in pixels from the top-left, in view coordinates. */
- (NSRect)_viewRectForSelection:(NSRect)sel
{
  NSRect r = [self _imageRect];
  NSSize px = [self _pixelSize];
  CGFloat sx = r.size.width / px.width, sy = r.size.height / px.height;

  return NSMakeRect(floor(NSMinX(r) + NSMinX(sel) * sx),
		    floor(NSMaxY(r) - NSMaxY(sel) * sy),
		    MAX(1, floor(sel.size.width * sx)),
		    MAX(1, floor(sel.size.height * sy)));
}

- (NSRect)selection
{
  NSSize px = [self _pixelSize];
  NSRect sel;

  if (NSIsEmptyRect(selection) || ![self image])
    return NSZeroRect;
  sel = NSIntersectionRect(selection,
			   NSMakeRect(0, 0, px.width, px.height));
  return NSIsEmptyRect(sel) ? NSZeroRect : sel;
}

/* Redraws only what changes: the area between the old and new
   rectangles, or the whole image when one of them is empty, since the
   dimming then appears or disappears. */
- (void)_changeSelection:(NSRect)sel
{
  NSRect old = [self selection];

  if (sel.size.width < 1 || sel.size.height < 1)
    sel = NSZeroRect;
  if (NSEqualRects(sel, selection))
    return;
  selection = sel;
  sel = [self selection];
  if (!allowsSelection)
    return;
  if (NSIsEmptyRect(old) || NSIsEmptyRect(sel))
    [self setNeedsDisplayInRect:[self _imageRect]];
  else
    [self setNeedsDisplayInRect:
	    NSInsetRect(NSUnionRect([self _viewRectForSelection:old],
				    [self _viewRectForSelection:sel]),
			-2, -2)];
}

- (void)setSelection:(NSRect)rect
{
  [self _changeSelection:rect];
}

- (BOOL)allowsSelection
{
  return allowsSelection;
}

- (void)setAllowsSelection:(BOOL)flag
{
  allowsSelection = flag;
  [self setNeedsDisplay:YES];
}

- (void)setImage:(NSImage *)image
{
  [super setImage:image];
  DESTROY(displayImage);
  [self setNeedsDisplay:YES];
}

- (BOOL)isOpaque
{
  return NO;
}

- (BOOL)acceptsFirstResponder
{
  return allowsSelection;
}

/* Makes displayImage again if the displayed size changed. */
- (void)_updateDisplayImage:(NSSize)size
{
  NSImage *img;

  if (displayImage && NSEqualSizes([displayImage size], size))
    return;
  img = [[NSImage alloc] initWithSize:size];
  [img lockFocus];
  [[NSGraphicsContext currentContext]
    setImageInterpolation:NSImageInterpolationHigh];
  [[self image] drawInRect:NSMakeRect(0, 0, size.width, size.height)
		  fromRect:NSZeroRect
		 operation:NSCompositeCopy
		  fraction:1.0];
  [img unlockFocus];
  ASSIGN(displayImage, img);
  [img release];
}

- (void)drawRect:(NSRect)rect
{
  NSRect r = [self _imageRect];
  NSRect sel = [self selection];
  NSRect s;
  NSBezierPath *path;
  CGFloat dash[2] = { 4, 4 };

  NSDrawGrayBezel([self bounds], rect);
  if (NSIsEmptyRect(r))
    return;
  if (allowsSelection) {
    [self _updateDisplayImage:r.size];
    [displayImage drawInRect:r
		    fromRect:NSZeroRect
		   operation:NSCompositeSourceOver
		    fraction:1.0];
  } else {
    [[self image] drawInRect:r
		    fromRect:NSZeroRect
		   operation:NSCompositeSourceOver
		    fraction:1.0];
  }
  if (!allowsSelection || NSIsEmptyRect(sel))
    return;

  /* Dim the image around the selection, then outline it. */
  s = NSIntersectionRect([self _viewRectForSelection:sel], r);
  [[NSColor colorWithCalibratedWhite:0 alpha:0.45] set];
  NSRectFillUsingOperation(NSMakeRect(NSMinX(r), NSMinY(r),
				      r.size.width, NSMinY(s) - NSMinY(r)),
			   NSCompositeSourceOver);
  NSRectFillUsingOperation(NSMakeRect(NSMinX(r), NSMaxY(s),
				      r.size.width, NSMaxY(r) - NSMaxY(s)),
			   NSCompositeSourceOver);
  NSRectFillUsingOperation(NSMakeRect(NSMinX(r), NSMinY(s),
				      NSMinX(s) - NSMinX(r), s.size.height),
			   NSCompositeSourceOver);
  NSRectFillUsingOperation(NSMakeRect(NSMaxX(s), NSMinY(s),
				      NSMaxX(r) - NSMaxX(s), s.size.height),
			   NSCompositeSourceOver);

  path = [NSBezierPath bezierPathWithRect:NSInsetRect(s, 0.5, 0.5)];
  [path setLineWidth:1];
  [[NSColor whiteColor] set];
  [path stroke];
  [path setLineDash:dash count:2 phase:0];
  [[NSColor blackColor] set];
  [path stroke];
}

- (void)mouseDown:(NSEvent *)event
{
  if (!allowsSelection || NSIsEmptyRect([self _imageRect]))
    return;
  [[self window] makeFirstResponder:self];
  dragStartSelection = [self selection];
  anchor = [self _pixelPointForEvent:event];
  /* A click without dragging leaves no selection. */
  [self _changeSelection:NSZeroRect];
}

- (void)mouseDragged:(NSEvent *)event
{
  NSPoint p;

  if (!allowsSelection || NSIsEmptyRect([self _imageRect]))
    return;
  p = [self _pixelPointForEvent:event];
  [self _changeSelection:NSMakeRect(MIN(p.x, anchor.x), MIN(p.y, anchor.y),
				    fabs(p.x - anchor.x),
				    fabs(p.y - anchor.y))];
}

- (void)mouseUp:(NSEvent *)event
{
  if (!allowsSelection)
    return;
  if (!NSEqualRects([self selection], dragStartSelection))
    [[NSNotificationCenter defaultCenter]
      postNotificationName:PSSelectionChanged object:self];
}

- (void)keyDown:(NSEvent *)event
{
  NSString *chars = [event charactersIgnoringModifiers];

  if (allowsSelection && [chars length] == 1
      && [chars characterAtIndex:0] == 0x1b) {
    if (!NSIsEmptyRect([self selection])) {
      [self _changeSelection:NSZeroRect];
      [[NSNotificationCenter defaultCenter]
	postNotificationName:PSSelectionChanged object:self];
    }
    return;
  }
  [super keyDown:event];
}

@end
