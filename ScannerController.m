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
    deviceLock = [NSLock new];
  }
  return self;
}

- (void)dealloc
{
  RELEASE(name);
  RELEASE(vendor);
  RELEASE(model);
  RELEASE(type);
  RELEASE(resolutions);
  RELEASE(modes);
  RELEASE(mode);
  RELEASE(deviceLock);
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
    [deviceLock lock];
    open = YES;
    [deviceLock unlock];
  }
  return open;
}

- (void)closeDevice
{
  [deviceLock lock];
  if (open == YES) {
    sane_cancel(handle);
    sane_close(handle);
    open = NO;
  }
  [deviceLock unlock];
}

- (BOOL)isOpen
{
  return open;
}

/* Returns the index of the named option, or -1 if the device has none. */
- (SANE_Int)_optionIndex:(const char *)optionName
		descriptor:(const SANE_Option_Descriptor **)descriptor
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;

  for (index = 1; (odr = sane_get_option_descriptor(handle, index)); index++) {
    if (odr->name && !strcmp(odr->name, optionName)) {
      if (descriptor)
	*descriptor = odr;
      return index;
    }
  }
  return -1;
}

static int word_to_dpi(SANE_Word w, SANE_Value_Type type)
{
  return type == SANE_TYPE_FIXED ? (int)(SANE_UNFIX(w) + 0.5) : w;
}

static SANE_Word dpi_to_word(int dpi, SANE_Value_Type type)
{
  return type == SANE_TYPE_FIXED ? SANE_FIX(dpi) : dpi;
}

/*
 * Lists the resolutions a range constraint allows: the usual values
 * that fall inside the range and on its steps, or its ends if none do.
 */
static NSArray *resolutions_in_range(const SANE_Range *range, SANE_Value_Type type)
{
  static const int common[] = { 75, 100, 150, 200, 300, 400, 600, 1200, 2400, 4800 };
  NSMutableArray *list = [NSMutableArray array];
  int min = word_to_dpi(range->min, type);
  int max = word_to_dpi(range->max, type);
  int quant = word_to_dpi(range->quant, type);
  unsigned i;

  for (i = 0; i < sizeof(common) / sizeof(common[0]); i++) {
    if (common[i] < min || common[i] > max)
      continue;
    if (quant > 0 && (common[i] - min) % quant != 0)
      continue;
    [list addObject:[NSNumber numberWithInt:common[i]]];
  }
  if ([list count] == 0) {
    [list addObject:[NSNumber numberWithInt:min]];
    if (max != min)
      [list addObject:[NSNumber numberWithInt:max]];
  }
  return list;
}

/* Reads the available scan modes and the current one from the open device. */
- (void)_readModes
{
  const SANE_Option_Descriptor *odr;
  NSMutableArray *list = [NSMutableArray array];
  SANE_Int index;
  const SANE_String_Const *s;
  char *value;

  index = [self _optionIndex:SANE_NAME_SCAN_MODE descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || odr->type != SANE_TYPE_STRING
      || odr->constraint_type != SANE_CONSTRAINT_STRING_LIST) {
    NSDebugLLog(@"PaperScan", @"%@: no settable mode option", model);
    return;
  }

  for (s = odr->constraint.string_list; *s; s++)
    [list addObject:[NSString stringWithUTF8String:*s]];

  value = malloc(odr->size);
  if (value && sane_control_option(handle, index, SANE_ACTION_GET_VALUE,
				   value, NULL) == SANE_STATUS_GOOD)
    mode = [[NSString alloc] initWithUTF8String:value];
  free(value);

  NSDebugLLog(@"PaperScan", @"%@: modes %@, current %@", model, list, mode);
  modes = [list copy];
}

/* Reads the available resolutions and the current one from the open device. */
- (void)_readResolutions
{
  const SANE_Option_Descriptor *odr;
  NSMutableArray *list = [NSMutableArray array];
  SANE_Int index;
  SANE_Word value;
  int i;

  index = [self _optionIndex:SANE_NAME_SCAN_RESOLUTION descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || (odr->type != SANE_TYPE_INT && odr->type != SANE_TYPE_FIXED)) {
    NSDebugLLog(@"PaperScan", @"%@: no settable resolution option", model);
    return;
  }

  switch (odr->constraint_type) {
  case SANE_CONSTRAINT_WORD_LIST:
    /* The first word is the number of values that follow. */
    for (i = 1; i <= odr->constraint.word_list[0]; i++)
      [list addObject:[NSNumber numberWithInt:
			 word_to_dpi(odr->constraint.word_list[i], odr->type)]];
    break;
  case SANE_CONSTRAINT_RANGE:
    [list setArray:resolutions_in_range(odr->constraint.range, odr->type)];
    break;
  default:
    break;
  }

  if (sane_control_option(handle, index, SANE_ACTION_GET_VALUE, &value, NULL)
      == SANE_STATUS_GOOD)
    resolution = word_to_dpi(value, odr->type);

  /* Keep the device's current value selectable. */
  if (resolution > 0
      && ![list containsObject:[NSNumber numberWithInt:resolution]]) {
    [list addObject:[NSNumber numberWithInt:resolution]];
    [list sortUsingSelector:@selector(compare:)];
  }

  NSDebugLLog(@"PaperScan", @"%@: resolutions %@, current %d",
	      model, list, resolution);
  resolutions = [list copy];
}

- (void)readOptions
{
  DESTROY(modes);
  DESTROY(mode);
  DESTROY(resolutions);
  resolution = 0;
  if (![self openDevice])
    return;
  [self _readModes];
  [self _readResolutions];
  [self closeDevice];
}

- (NSArray *)modes
{
  return modes;
}

- (NSString *)mode
{
  return mode;
}

- (void)setMode:(NSString *)aMode
{
  ASSIGN(mode, aMode);
}

/* Sends the chosen mode to the open device. */
- (void)_applyMode
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;
  SANE_Status status;
  char *value;

  if (!mode)
    return;
  index = [self _optionIndex:SANE_NAME_SCAN_MODE descriptor:&odr];
  if (index < 0 || odr->type != SANE_TYPE_STRING)
    return;
  /* The value buffer must be the option's full size. */
  value = calloc(1, odr->size);
  if (!value)
    return;
  strncpy(value, [mode UTF8String], odr->size - 1);
  status = sane_control_option(handle, index, SANE_ACTION_SET_VALUE, value, NULL);
  if (status != SANE_STATUS_GOOD)
    NSLog(@"Error setting mode to %@: %s", mode, sane_strstatus(status));
  free(value);
}

- (NSArray *)resolutions
{
  return resolutions;
}

- (int)resolution
{
  return resolution;
}

- (void)setResolution:(int)dpi
{
  resolution = dpi;
}

/* Returns the open device's current resolution in dpi, or 0 if unknown. */
- (int)_deviceResolution
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;
  SANE_Word value;

  index = [self _optionIndex:SANE_NAME_SCAN_RESOLUTION descriptor:&odr];
  if (index < 0
      || (odr->type != SANE_TYPE_INT && odr->type != SANE_TYPE_FIXED)
      || sane_control_option(handle, index, SANE_ACTION_GET_VALUE, &value, NULL)
	 != SANE_STATUS_GOOD)
    return 0;
  return word_to_dpi(value, odr->type);
}

/* Sends the chosen resolution to the open device. */
- (void)_applyResolution
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index, info;
  SANE_Word value;
  SANE_Status status;

  if (resolution <= 0)
    return;
  index = [self _optionIndex:SANE_NAME_SCAN_RESOLUTION descriptor:&odr];
  if (index < 0)
    return;
  value = dpi_to_word(resolution, odr->type);
  status = sane_control_option(handle, index, SANE_ACTION_SET_VALUE, &value, &info);
  if (status != SANE_STATUS_GOOD)
    NSLog(@"Error setting resolution to %d dpi: %s",
	  resolution, sane_strstatus(status));
  else if (info & SANE_INFO_INEXACT)
    NSLog(@"Resolution %d dpi was adjusted to %d dpi by the scanner",
	  resolution, word_to_dpi(value, odr->type));
}

/*
 * Sets a scan area option of the open device to the minimum or maximum
 * of its range. Does nothing if the option is missing or not a range.
 */
- (void)_setAreaOption:(const char *)optionName toMax:(BOOL)toMax
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;
  SANE_Word value;
  SANE_Status status;

  index = [self _optionIndex:optionName descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || (odr->type != SANE_TYPE_INT && odr->type != SANE_TYPE_FIXED)
      || odr->constraint_type != SANE_CONSTRAINT_RANGE)
    return;
  value = toMax ? odr->constraint.range->max : odr->constraint.range->min;
  status = sane_control_option(handle, index, SANE_ACTION_SET_VALUE, &value, NULL);
  if (status != SANE_STATUS_GOOD)
    NSLog(@"Error setting %s: %s", optionName, sane_strstatus(status));
}

/*
 * Makes the open device scan its whole bed. Some backends (plustek)
 * default to a small area in the top left corner.
 */
- (void)_scanFullArea
{
  /* Top left first, so bottom right is never set above or left of it. */
  [self _setAreaOption:SANE_NAME_SCAN_TL_X toMax:NO];
  [self _setAreaOption:SANE_NAME_SCAN_TL_Y toMax:NO];
  [self _setAreaOption:SANE_NAME_SCAN_BR_X toMax:YES];
  [self _setAreaOption:SANE_NAME_SCAN_BR_Y toMax:YES];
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

/*
 * Converts one raw SANE line of the given format into a row of an 8-bit
 * bitmap. Gray rows have one sample per pixel, the others three; a red,
 * green or blue frame only fills its own channel of the row.
 */
static void convert_line(const unsigned char *line, unsigned char *row,
			 int width, int depth, SANE_Frame format)
{
  int x, c;

  switch (format) {
  case SANE_FRAME_GRAY:
    for (x = 0; x < width; x++) {
      /* In 1-bit gray (lineart) SANE uses 1 for black. */
      row[x] = depth == 1 ? 255 - sample_at(line, x, depth)
			  : sample_at(line, x, depth);
    }
    break;
  case SANE_FRAME_RGB:
    for (x = 0; x < width * 3; x++)
      row[x] = sample_at(line, x, depth);
    break;
  default:
    c = format - SANE_FRAME_RED;
    for (x = 0; x < width; x++)
      row[x * 3 + c] = sample_at(line, x, depth);
    break;
  }
}

- (void)_notifyProgress:(NSNumber *)progress
{
  [[NSNotificationCenter defaultCenter]
    postNotificationName:PSScanProgress
		  object:self
		userInfo:[NSDictionary dictionaryWithObject:progress
						     forKey:@"progress"]];
}

/* Reads one frame until EOF. Returns nil and sets *error on failure. */
- (NSData *)_readFrame:(SANE_Parameters *)params error:(NSString **)error
{
  SANE_Status status;
  SANE_Int len;
  SANE_Byte buffer[32768];
  NSMutableData *data;
  double frameSize, pass = 0, passes = 1, done, reported = -1;

  if (cancelRequested)
    return nil;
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

  /* Three-pass scanners send red, green then blue frames. */
  if (params->format >= SANE_FRAME_RED && params->format <= SANE_FRAME_BLUE) {
    pass = params->format - SANE_FRAME_RED;
    passes = 3;
  }
  frameSize = (double)params->bytes_per_line * params->lines;
  if (params->lines <= 0)
    [self performSelectorOnMainThread:@selector(_notifyProgress:)
			   withObject:[NSNumber numberWithDouble:-1]
			waitUntilDone:NO];

  while ((status = sane_read(handle, buffer, sizeof(buffer), &len)) == SANE_STATUS_GOOD) {
    if (cancelRequested)
      break;
    [data appendBytes:buffer length:len];
    NSDebugLLog(@"PaperScan", @"Read %d bytes, total %lu of %d",
		len, (unsigned long)[data length],
		params->lines > 0 ? params->bytes_per_line * params->lines : -1);
    /* Report at most once per percent. */
    if (params->lines > 0) {
      done = (pass + [data length] / frameSize) / passes;
      if (done - reported >= 0.01) {
	reported = done;
	[self performSelectorOnMainThread:@selector(_notifyProgress:)
			       withObject:[NSNumber numberWithDouble:done]
			    waitUntilDone:NO];
      }
    }
  }

  /* Some backends end a cancelled read with EOF, so check the flag. */
  if (cancelRequested)
    return nil;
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
  SANE_Frame format = SANE_FRAME_GRAY;
  NSBitmapImageRep *rep;
  unsigned char *out;
  int y, c;
  int dpi;

  if (![self openDevice]) {
    *error = @"Unable to open the scanner";
    return nil;
  }
  /* Mode first: changing it can reset other options. */
  [self _applyMode];
  [self _applyResolution];
  [self _scanFullArea];
  dpi = [self _deviceResolution];

  do {
    frame = [self _readFrame:&params error:error];
    if (!frame) {
      /* Whatever failed after a cancel request is the cancel itself. */
      if (cancelRequested)
	*error = nil;
      [self closeDevice];
      return nil;
    }
    width = params.pixels_per_line;
    depth = params.depth;
    bpl = params.bytes_per_line;
    format = params.format;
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
      for (c = 0; c < 3; c++)
	convert_line((const unsigned char *)[frames[c] bytes] + y * bpl,
		     out + y * width * 3, width, depth, SANE_FRAME_RED + c);
    } else {
      convert_line((const unsigned char *)[frames[0] bytes] + y * bpl,
		   out + y * width * channels, width, depth, format);
    }
  }
  /* The size in points records the resolution, which TIFF and JPEG
     files store. */
  if (dpi > 0)
    [rep setSize:NSMakeSize(width * 72.0 / dpi, height * 72.0 / dpi)];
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
  else if (error)
    info = [NSDictionary dictionaryWithObject:error forKey:@"error"];
  else
    info = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
				       forKey:@"cancelled"];
  [self performSelectorOnMainThread:@selector(_notifyScanFinished:)
			 withObject:info
		      waitUntilDone:NO];
  RELEASE(pool);
}

- (void)startScan
{
  cancelRequested = NO;
  [NSThread detachNewThreadSelector:@selector(_scanThread:)
			   toTarget:self
			 withObject:nil];
}

/*
 * Stops a running scan. Called from the main thread while the scan
 * thread may be inside sane_read(), which SANE allows.
 */
- (void)cancelScan
{
  cancelRequested = YES;
  [deviceLock lock];
  if (open == YES)
    sane_cancel(handle);
  [deviceLock unlock];
}
@end

NSString * const PSDeviceListUpdated = @"PSDeviceListUpdated";
NSString * const PSScanFinished = @"PSScanFinished";
NSString * const PSScanProgress = @"PSScanProgress";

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
