/* 
 * Project: PaperScan
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2012-05-10 23:40:08 +0200 by philou
 *  
 */

#import <AppKit/AppKit.h>
#import "ScannerController.h"

@implementation Scanner
- (id)initWithSANEDevice:(SANE_Device *)device
{
  if ((self = [super init])) {
    name = [[NSString alloc] initWithCString:device->name];
    vendor = [[NSString alloc] initWithCString:device->vendor];
    model = [[NSString alloc] initWithCString:device->model];
    type = [[NSString alloc] initWithCString:device->type];
    open = NO;
  }
  return self;
}

- (void)dealloc
{
  RELEASE(name);
  RELEASE(vendor);
  RELEASE(model);
  RELEASE(type);
  [super dealloc];
}

- (NSString *)description
{
  return model;
}
- (NSString *)model
{
  return model;
}
- (NSString *)name
{
  return name;
}

- (BOOL)openDevice
{
  SANE_Status status;
 
  if (open == YES) {
    NSLog(@"Device already opened");
    return YES;
  }
  status = sane_open([name cString], &handle);
  if (status != SANE_STATUS_GOOD) {
    NSLog(@"Error opening device : %s", sane_strstatus(status));
    open = NO;
  } else {
    open = YES;
  }
  return open;
}

- (void)closeDevice
{
  if (open == YES) {
    sane_cancel(handle);
    sane_close(handle);
    open = NO;
  }
}

- (BOOL)isOpen
{
  return open;
}

static char *sane_value_type[] = {
  "Bool",
  "Int",
  "Fixed",
  "String",
  "Button",
  "Group"
};

- (void)readOptions
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;

  if ([self openDevice]) {
    index = 0;
    while ((odr = sane_get_option_descriptor(handle, index))) {
      index++;

      if (!odr->name)
	continue;

      NSLog(@"%s | %s | %s", odr->name, odr->title, odr->desc);

      if (!strcmp(odr->name, "resolution")) {
	NSLog(@"Type : %s", sane_value_type[odr->type]);
	switch (odr->constraint_type) {
	case SANE_CONSTRAINT_RANGE:
	  NSLog(@" min %d max %d quant %d", odr->constraint.range->min, odr->constraint.range->max, odr->constraint.range->quant);
	  break;
	case SANE_CONSTRAINT_WORD_LIST:
	  NSLog(@"Word list");
	  break;
	default:
	  NSLog(@"Other constraint");
	}
      }
    }
    [self closeDevice];
  }
}

/* Returns sample i of a scan line as an 8-bit value. */
static unsigned char sample_at(const unsigned char *line, int i, int depth)
{
  switch (depth) {
  case 1:
    return (line[i / 8] & (0x80 >> (i % 8))) ? 255 : 0;
  case 16:
    return ((const uint16_t *)line)[i] >> 8;
  default:
    return line[i];
  }
}

/* Reads one frame until EOF. Returns nil and sets *error on failure. */
- (NSData *)_readFrame:(SANE_Parameters *)params error:(NSString **)error
{
  SANE_Status status;
  SANE_Int len;
  SANE_Byte buffer[32768];
  NSMutableData *data;

  status = sane_start(handle);
  if (status != SANE_STATUS_GOOD) {
    *error = [NSString stringWithFormat:@"Error starting scan: %s",
		       sane_strstatus(status)];
    return nil;
  }
  status = sane_get_parameters(handle, params);
  if (status != SANE_STATUS_GOOD) {
    *error = [NSString stringWithFormat:@"Error getting scan parameters: %s",
		       sane_strstatus(status)];
    return nil;
  }
  if (params->depth != 1 && params->depth != 8 && params->depth != 16) {
    *error = [NSString stringWithFormat:@"Unsupported depth: %d",
		       params->depth];
    return nil;
  }
  if (params->lines > 0)
    data = [NSMutableData dataWithCapacity:params->bytes_per_line * params->lines];
  else
    data = [NSMutableData data];

  while ((status = sane_read(handle, buffer, sizeof(buffer), &len)) == SANE_STATUS_GOOD) {
    [data appendBytes:buffer length:len];
    NSDebugLLog(@"PaperScan", @"Read %d bytes, total %lu of %d",
		len, (unsigned long)[data length],
		params->lines > 0 ? params->bytes_per_line * params->lines : -1);
  }

  if (status != SANE_STATUS_EOF) {
    *error = [NSString stringWithFormat:@"Error reading scan data: %s",
		       sane_strstatus(status)];
    return nil;
  }
  return data;
}

/*
 * Scans one page and converts it to an 8-bit gray or RGB bitmap.
 * Returns nil and sets *error on failure.
 */
- (NSBitmapImageRep *)_scanImage:(NSString **)error
{
  SANE_Parameters params;
  NSData *frames[3] = { nil, nil, nil };
  NSData *frame;
  int width = 0, height = 0, depth = 0, bpl = 0, channels = 0;
  BOOL threePass = NO;
  NSBitmapImageRep *rep;
  unsigned char *out;
  int x, y, c;

  if (![self openDevice]) {
    *error = @"Unable to open the scanner";
    return nil;
  }

  do {
    frame = [self _readFrame:&params error:error];
    if (!frame) {
      [self closeDevice];
      return nil;
    }
    width = params.pixels_per_line;
    depth = params.depth;
    bpl = params.bytes_per_line;
    switch (params.format) {
    case SANE_FRAME_GRAY:
      channels = 1;
      frames[0] = frame;
      break;
    case SANE_FRAME_RGB:
      channels = 3;
      frames[0] = frame;
      break;
    case SANE_FRAME_RED:
    case SANE_FRAME_GREEN:
    case SANE_FRAME_BLUE:
      channels = 3;
      threePass = YES;
      frames[params.format - SANE_FRAME_RED] = frame;
      break;
    default:
      *error = [NSString stringWithFormat:@"Unsupported frame format: %d",
			 params.format];
      [self closeDevice];
      return nil;
    }
  } while (!params.last_frame);
  [self closeDevice];

  /* Use the data actually received, since lines may be -1 (unknown). */
  height = [frames[0] length] / bpl;
  if (threePass) {
    for (c = 0; c < 3; c++) {
      if (!frames[c]) {
	*error = @"Incomplete three-pass scan";
	return nil;
      }
      height = MIN(height, (int)([frames[c] length] / bpl));
    }
  }
  if (width <= 0 || height <= 0) {
    *error = @"The scanner returned no image data";
    return nil;
  }

  rep = [[NSBitmapImageRep alloc]
	  initWithBitmapDataPlanes:NULL
			pixelsWide:width
			pixelsHigh:height
		     bitsPerSample:8
		   samplesPerPixel:channels
			  hasAlpha:NO
			  isPlanar:NO
		    colorSpaceName:(channels == 1 ? NSDeviceWhiteColorSpace
						  : NSDeviceRGBColorSpace)
		       bytesPerRow:width * channels
		      bitsPerPixel:8 * channels];
  out = [rep bitmapData];

  for (y = 0; y < height; y++) {
    if (threePass) {
      for (c = 0; c < 3; c++) {
	const unsigned char *line = (const unsigned char *)[frames[c] bytes] + y * bpl;
	for (x = 0; x < width; x++)
	  out[(y * width + x) * 3 + c] = sample_at(line, x, depth);
      }
    } else {
      const unsigned char *line = (const unsigned char *)[frames[0] bytes] + y * bpl;
      for (x = 0; x < width * channels; x++) {
	unsigned char v = sample_at(line, x, depth);
	/* In 1-bit gray (lineart) SANE uses 1 for black. */
	if (depth == 1 && channels == 1)
	  v = 255 - v;
	out[y * width * channels + x] = v;
      }
    }
  }
  return AUTORELEASE(rep);
}

- (void)_notifyScanFinished:(NSDictionary *)info
{
  [[NSNotificationCenter defaultCenter] postNotificationName:PSScanFinished
						      object:self
						    userInfo:info];
}

- (void)_scanThread:(id)argument
{
  NSString *error = nil;
  NSBitmapImageRep *rep;
  NSDictionary *info;
  CREATE_AUTORELEASE_POOL(pool);

  rep = [self _scanImage:&error];
  if (rep)
    info = [NSDictionary dictionaryWithObject:rep forKey:@"image"];
  else
    info = [NSDictionary dictionaryWithObject:error forKey:@"error"];
  [self performSelectorOnMainThread:@selector(_notifyScanFinished:)
			 withObject:info
		      waitUntilDone:NO];
  RELEASE(pool);
}

- (void)startScan
{
  [NSThread detachNewThreadSelector:@selector(_scanThread:)
			   toTarget:self
			 withObject:nil];
}
@end

NSString * const PSDeviceListUpdated = @"PSDeviceListUpdated";
NSString * const PSScanFinished = @"PSScanFinished";

static NSLock *devarrayLock;
static NSMutableArray *devarray;

@implementation ScannerController
- (id)init
{
  SANE_Int version;
  SANE_Status status;

  if ((self = [super init])) {
    status = sane_init(&version, NULL);
    if (status != SANE_STATUS_GOOD) {
      NSLog(@"Unable to initialize sane : %s", sane_strstatus(status));
      DESTROY(self);
      return nil;
    }
    devarrayLock = [NSLock new];
    devarray = [NSMutableArray new];
    [self availableScanner];
  }
  return self;
}

- (void)dealloc
{
  sane_exit();
  [devarray release];
  [devarrayLock release];
  [super dealloc];
}

- (void)_notifyListBuilt:(id)argument
{
  [[NSNotificationCenter defaultCenter] postNotificationName:PSDeviceListUpdated
						      object:nil];
}

- (void)_buildDeviceList:(id)argument
{
  SANE_Status status;
  const SANE_Device **devices;
  Scanner *scan;
  CREATE_AUTORELEASE_POOL(pool);

  status = sane_get_devices(&devices, SANE_TRUE);
  if (status != SANE_STATUS_GOOD) {
    NSLog(@"Error while getting list of devices : %s", sane_strstatus(status));
    RELEASE(pool);
    return;
  }
  [devarrayLock lock];
  [devarray removeAllObjects];
  while (*devices) {
    scan = [[Scanner alloc] initWithSANEDevice:(SANE_Device *)*devices];
    [devarray addObject:scan];
    [scan release];
    devices++;
  }
  [devarrayLock unlock];
  NSLog(@"Found %lu device(s)", [devarray count]);
  [self performSelectorOnMainThread:@selector(_notifyListBuilt:) 
			 withObject:nil 
		      waitUntilDone:NO];
  RELEASE(pool);
}

- (void)buildDeviceList
{
  [NSThread detachNewThreadSelector:@selector(_buildDeviceList:) 
			   toTarget:self 
			 withObject:nil];
}

- (NSArray *)availableScanner
{
  NSArray *array;

  [devarrayLock lock];
  array = [NSArray arrayWithArray:devarray];
  [devarrayLock unlock];
  return array;
}

@end
