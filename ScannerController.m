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

#import <AppKit/AppKit.h>
#import "ScannerController.h"
#include <signal.h>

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
  RELEASE(resolutions);
  RELEASE(modes);
  RELEASE(mode);
  RELEASE(page);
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

/* Returns the index of the named option, or -1 if the device has none. */
- (SANE_Int)_optionIndex:(const char *)optionName descriptor:(const SANE_Option_Descriptor **)descriptor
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

/*
 * Reads the available scan modes from the open device. Returns its
 * current mode, or nil if the mode cannot be set.
 */
- (NSString *)_readModes
{
  const SANE_Option_Descriptor *odr;
  NSMutableArray *list = [NSMutableArray array];
  SANE_Int index;
  const SANE_String_Const *s;
  char *value;
  NSString *current = nil;

  index = [self _optionIndex:SANE_NAME_SCAN_MODE descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || odr->type != SANE_TYPE_STRING
      || odr->constraint_type != SANE_CONSTRAINT_STRING_LIST) {
    NSDebugLLog(@"PaperScan", @"%@: no settable mode option", model);
    return nil;
  }

  for (s = odr->constraint.string_list; *s; s++)
    [list addObject:[NSString stringWithUTF8String:*s]];

  value = malloc(odr->size);
  if (value && sane_control_option(handle, index, SANE_ACTION_GET_VALUE,
				   value, NULL) == SANE_STATUS_GOOD)
    current = [NSString stringWithUTF8String:value];
  free(value);

  NSDebugLLog(@"PaperScan", @"%@: modes %@, current %@", model, list, current);
  modes = [list copy];
  return current;
}

/*
 * Reads the available resolutions from the open device. Returns its
 * current resolution in dpi, or 0 if the resolution cannot be set.
 */
- (int)_readResolutions
{
  const SANE_Option_Descriptor *odr;
  NSMutableArray *list = [NSMutableArray array];
  SANE_Int index;
  SANE_Word value;
  int i, current = 0;

  index = [self _optionIndex:SANE_NAME_SCAN_RESOLUTION descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || (odr->type != SANE_TYPE_INT && odr->type != SANE_TYPE_FIXED)) {
    NSDebugLLog(@"PaperScan", @"%@: no settable resolution option", model);
    return 0;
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
    current = word_to_dpi(value, odr->type);

  /* Keep the device's current value selectable. */
  if (current > 0
      && ![list containsObject:[NSNumber numberWithInt:current]]) {
    [list addObject:[NSNumber numberWithInt:current]];
    [list sortUsingSelector:@selector(compare:)];
  }

  NSDebugLLog(@"PaperScan", @"%@: resolutions %@, current %d",
	      model, list, current);
  resolutions = [list copy];
  return current;
}

/* SANE option names and preference keys of the adjustments. */
static const char *adjustment_options[PSAdjustmentCount] = {
  SANE_NAME_BRIGHTNESS, SANE_NAME_CONTRAST
};
static NSString * const adjustment_keys[PSAdjustmentCount] = {
  @"Brightness", @"Contrast"
};

static double word_to_double(SANE_Word w, SANE_Value_Type type)
{
  return type == SANE_TYPE_FIXED ? SANE_UNFIX(w) : w;
}

/* Returns v clamped to the adjustment's range and rounded to its steps. */
static double adjustment_round(double v, double min, double max, double quant)
{
  if (quant > 0)
    v = min + floor((v - min) / quant + 0.5) * quant;
  return v < min ? min : v > max ? max : v;
}

/*
 * Reads adjustment a from the open device: it is available when the
 * option is active and settable in the current mode, with a range. Its
 * value stays the one chosen if still in range (even if it was unavailable
 * meanwhile), else becomes pref if valid, else the device's current value.
 */
- (void)_readAdjustment:(PSAdjustment)a preference:(id)pref
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;
  SANE_Word w;
  double v;

  adjust[a].available = NO;
  index = [self _optionIndex:adjustment_options[a] descriptor:&odr];
  if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap)
      || !SANE_OPTION_IS_SETTABLE(odr->cap)
      || (odr->type != SANE_TYPE_INT && odr->type != SANE_TYPE_FIXED)
      || odr->size != sizeof(SANE_Word)
      || odr->constraint_type != SANE_CONSTRAINT_RANGE
      || sane_control_option(handle, index, SANE_ACTION_GET_VALUE, &w, NULL)
	 != SANE_STATUS_GOOD) {
    NSDebugLLog(@"PaperScan", @"%@: no settable %s option", model,
		adjustment_options[a]);
    return;
  }
  adjust[a].available = YES;
  adjust[a].min = word_to_double(odr->constraint.range->min, odr->type);
  adjust[a].max = word_to_double(odr->constraint.range->max, odr->type);
  adjust[a].quant = word_to_double(odr->constraint.range->quant, odr->type);
  v = adjust[a].value;
  if (!adjust[a].chosen || v < adjust[a].min || v > adjust[a].max) {
    /* Numbers may come back as strings from the defaults database. */
    if ([pref respondsToSelector:@selector(doubleValue)]
	        && [pref doubleValue] >= adjust[a].min
	        && [pref doubleValue] <= adjust[a].max)
      v = [pref doubleValue];
    else
      v = word_to_double(w, odr->type);
  }
  adjust[a].value = adjustment_round(v, adjust[a].min, adjust[a].max, adjust[a].quant);
  adjust[a].chosen = YES;
  NSDebugLLog(@"PaperScan", @"%@: %s %g..%g step %g, value %g", model,
	      adjustment_options[a], adjust[a].min, adjust[a].max,
	      adjust[a].quant, adjust[a].value);
}

/*
 * Preferences are kept per scanner model in the "Scanners" default, a
 * dictionary of { Mode = ...; Resolution = ...; Brightness = ...;
 * Contrast = ...; } keyed by vendor and model. The device name is not
 * used: for USB scanners it changes with the port they are plugged into.
 */
static NSString * const PSScannersDefault = @"Scanners";

- (NSString *)preferencesKey
{
  return [NSString stringWithFormat:@"%@ %@", vendor, model];
}

/* Returns the preferences saved for this scanner model, or nil. */
- (NSDictionary *)_preferences
{
  NSDictionary *all, *prefs;

  all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:PSScannersDefault];
  prefs = [all objectForKey:[self preferencesKey]];
  return [prefs isKindOfClass:[NSDictionary class]] ? prefs : nil;
}

/* Saves the settings used, as the ones to select next time. */
- (void)_savePreferences
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *all, *prefs = [NSMutableDictionary dictionary];
  int a;

  all = AUTORELEASE([[defaults dictionaryForKey:PSScannersDefault] mutableCopy]);
  if (!all)
    all = [NSMutableDictionary dictionary];
  if (mode)
    [prefs setObject:mode forKey:@"Mode"];
  if (resolution > 0)
    [prefs setObject:[NSNumber numberWithInt:resolution] forKey:@"Resolution"];
  for (a = 0; a < PSAdjustmentCount; a++)
    if (adjust[a].available)
      [prefs setObject:[NSNumber numberWithDouble:adjust[a].value]
		forKey:adjustment_keys[a]];
  [all setObject:prefs forKey:[self preferencesKey]];
  [defaults setObject:all forKey:PSScannersDefault];
  [defaults synchronize];
}

- (void)readOptions
{
  NSDictionary *prefs = [self _preferences];
  NSString *current;
  id pref;
  int dpi, a;

  DESTROY(modes);
  DESTROY(resolutions);
  if (![self openDevice]) {
    DESTROY(mode);
    resolution = 0;
    for (a = 0; a < PSAdjustmentCount; a++)
      adjust[a].available = NO;
    return;
  }
  /* Each setting keeps the value chosen if the device still offers it,
     else takes the saved preference, else the device's own value. */
  current = [self _readModes];
  if (!mode || ![modes containsObject:mode]) {
    pref = [prefs objectForKey:@"Mode"];
    if ([pref isKindOfClass:[NSString class]] && [modes containsObject:pref])
      ASSIGN(mode, pref);
    else
      ASSIGN(mode, current);
  }
  /* The other options can depend on the mode. */
  [self _applyMode];
  dpi = [self _readResolutions];
  if (![resolutions containsObject:[NSNumber numberWithInt:resolution]]) {
    /* Numbers may come back as strings from the defaults database. */
    pref = [prefs objectForKey:@"Resolution"];
    if ([pref respondsToSelector:@selector(intValue)]
	&& [resolutions containsObject:[NSNumber numberWithInt:[pref intValue]]])
      resolution = [pref intValue];
    else
      resolution = dpi;
  }
  for (a = 0; a < PSAdjustmentCount; a++)
    [self _readAdjustment:a preference:[prefs objectForKey:adjustment_keys[a]]];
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

- (BOOL)hasAdjustment:(PSAdjustment)a
{
  return adjust[a].available;
}

- (double)minimumOfAdjustment:(PSAdjustment)a
{
  return adjust[a].min;
}

- (double)maximumOfAdjustment:(PSAdjustment)a
{
  return adjust[a].max;
}

- (double)valueOfAdjustment:(PSAdjustment)a
{
  return adjust[a].value;
}

- (void)setValue:(double)v ofAdjustment:(PSAdjustment)a
{
  if (adjust[a].available)
    adjust[a].value = adjustment_round(v, adjust[a].min, adjust[a].max, adjust[a].quant);
}

/* Sends the chosen adjustments to the open device. */
- (void)_applyAdjustments
{
  const SANE_Option_Descriptor *odr;
  SANE_Int index;
  SANE_Word w;
  SANE_Status status;
  int a;

  for (a = 0; a < PSAdjustmentCount; a++) {
    if (!adjust[a].available)
      continue;
    index = [self _optionIndex:adjustment_options[a] descriptor:&odr];
    if (index < 0 || !SANE_OPTION_IS_ACTIVE(odr->cap))
      continue;
    w = odr->type == SANE_TYPE_FIXED ? SANE_FIX(adjust[a].value)
				     : (SANE_Word)floor(adjust[a].value + 0.5);
    status = sane_control_option(handle, index, SANE_ACTION_SET_VALUE, &w, NULL);
    if (status != SANE_STATUS_GOOD)
      NSLog(@"Error setting %s to %g: %s", adjustment_options[a],
	    adjust[a].value, sane_strstatus(status));
  }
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
      row[x] = depth == 1 ? 255 - sample_at(line, x, depth) : sample_at(line, x, depth);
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
		            userInfo:[NSDictionary dictionaryWithObject:progress forKey:@"progress"]];
}

/*
 * Scan thread side. Lines are converted as they arrive and sent to the
 * main thread in batches; the scan thread never touches the image being
 * assembled.
 */

/* Sends the rows in batch to the main thread, then empties it. */
- (void)_sendRows:(NSMutableData *)batch first:(int)first channel:(int)channel
{
  NSDictionary *info;

  if ([batch length] == 0)
    return;
  info = [NSDictionary dictionaryWithObjectsAndKeys:
			 AUTORELEASE([batch copy]), @"rows",
		       [NSNumber numberWithInt:first], @"first",
		       [NSNumber numberWithInt:channel], @"channel",
		       nil];
  [self performSelectorOnMainThread:@selector(_receiveRows:)
			 withObject:info
		      waitUntilDone:NO];
  [batch setLength:0];
}

/*
 * Reads the current frame until EOF, sending converted rows at most
 * every 0.1 s. Returns NO and sets *error on failure (error is left nil
 * when the scan was cancelled).
 */
- (BOOL)_readFrame:(const SANE_Parameters *)params error:(NSString **)error
{
  SANE_Status status;
  SANE_Int len;
  SANE_Byte buffer[32768];
  NSMutableData *pending = [NSMutableData data];   /* incomplete raw line */
  NSMutableData *batch = [NSMutableData data];     /* converted rows */
  NSDate *lastSend = [NSDate date];
  int width = params->pixels_per_line;
  int bpl = params->bytes_per_line;
  int rowBytes = width * (params->format == SANE_FRAME_GRAY ? 1 : 3);
  int channel = -1, row = 0, batchFirst = 0, lines, i;
  double frameSize, pass = 0, passes = 1, done, reported = -1;
  unsigned long received = 0;

  /* Three-pass scanners send red, green then blue frames. */
  if (params->format >= SANE_FRAME_RED && params->format <= SANE_FRAME_BLUE) {
    channel = params->format - SANE_FRAME_RED;
    pass = channel;
    passes = 3;
  }
  frameSize = (double)bpl * params->lines;
  if (params->lines <= 0)
    [self performSelectorOnMainThread:@selector(_notifyProgress:)
			   withObject:[NSNumber numberWithDouble:-1]
			waitUntilDone:NO];

  while ((status = sane_read(handle, buffer, sizeof(buffer), &len)) == SANE_STATUS_GOOD) {
    if (cancelRequested)
      break;
    received += len;
    NSDebugLLog(@"PaperScan", @"Read %d bytes, total %lu of %d",
		len, received, params->lines > 0 ? bpl * params->lines : -1);

    /* Convert every complete line received so far. */
    [pending appendBytes:buffer length:len];
    lines = [pending length] / bpl;
    for (i = 0; i < lines; i++) {
      [batch increaseLengthBy:rowBytes];
      convert_line((const unsigned char *)[pending bytes] + i * bpl,
		   (unsigned char *)[batch mutableBytes] + [batch length] - rowBytes,
		   width, params->depth, params->format);
    }
    row += lines;
    [pending replaceBytesInRange:NSMakeRange(0, lines * bpl)
		       withBytes:NULL
			  length:0];
    if ([lastSend timeIntervalSinceNow] <= -0.1) {
      [self _sendRows:batch first:batchFirst channel:channel];
      batchFirst = row;
      lastSend = [NSDate date];
    }

    /* Report at most once per percent. */
    if (params->lines > 0) {
      done = (pass + received / frameSize) / passes;
      if (done - reported >= 0.01) {
	reported = done;
	[self performSelectorOnMainThread:@selector(_notifyProgress:)
			       withObject:[NSNumber numberWithDouble:done]
			    waitUntilDone:NO];
      }
    }
  }

  /* The scan thread itself cancels, when closing the device. */
  if (cancelRequested)
    return NO;
  if (status != SANE_STATUS_EOF) {
    *error = [NSString stringWithFormat:NSLocalizedString(@"Error reading scan data: %s", nil),
		       sane_strstatus(status)];
    return NO;
  }
  [self _sendRows:batch first:batchFirst channel:channel];
  return YES;
}

/*
 * sane_start() that keeps the process's SIGCHLD handler. Some backends
 * install their own and leave it there (plustek, whose handler only logs),
 * which hides child exits from GNUstep: NSTask then never posts
 * NSTaskDidTerminateNotification, and unpaper seems to run forever.
 */
static SANE_Status start_scan(SANE_Handle handle)
{
  struct sigaction chld;
  BOOL saved = (sigaction(SIGCHLD, NULL, &chld) == 0);
  SANE_Status status = sane_start(handle);

  if (saved)
    sigaction(SIGCHLD, &chld, NULL);
  return status;
}

/*
 * Scans one page, sending its geometry and then its rows to the main
 * thread. Returns NO and sets *error on failure (error is left nil when
 * the scan was cancelled).
 */
- (BOOL)_scan:(NSString **)error
{
  SANE_Parameters params, first;
  SANE_Status status;
  BOOL started = NO;
  NSDictionary *info;
  int dpi;

  if (![self openDevice]) {
    *error = NSLocalizedString(@"Unable to open the scanner", nil);
    return NO;
  }
  /* Mode first: changing it can reset other options. */
  [self _applyMode];
  [self _applyResolution];
  [self _applyAdjustments];
  [self _scanFullArea];
  dpi = [self _deviceResolution];

  do {
    if (cancelRequested)
      goto fail;
    status = start_scan(handle);
    if (status != SANE_STATUS_GOOD) {
      *error = [NSString stringWithFormat:NSLocalizedString(@"Error starting scan: %s", nil),
			 sane_strstatus(status)];
      goto fail;
    }
    status = sane_get_parameters(handle, &params);
    if (status != SANE_STATUS_GOOD) {
      *error = [NSString stringWithFormat:NSLocalizedString(@"Error getting scan parameters: %s", nil),
			 sane_strstatus(status)];
      goto fail;
    }
    if (params.depth != 1 && params.depth != 8 && params.depth != 16) {
      *error = [NSString stringWithFormat:NSLocalizedString(@"Unsupported depth: %d", nil),
			 params.depth];
      goto fail;
    }
    if (params.format != SANE_FRAME_GRAY && params.format != SANE_FRAME_RGB
	&& (params.format < SANE_FRAME_RED || params.format > SANE_FRAME_BLUE)) {
      *error = [NSString stringWithFormat:NSLocalizedString(@"Unsupported frame format: %d", nil),
			 params.format];
      goto fail;
    }
    if (params.pixels_per_line <= 0 || params.bytes_per_line <= 0) {
      *error = NSLocalizedString(@"The scanner returned no image data", nil);
      goto fail;
    }

    if (!started) {
      /* The main thread prepares the image from the first frame. */
      first = params;
      info = [NSDictionary dictionaryWithObjectsAndKeys:
	       [NSNumber numberWithInt:params.pixels_per_line], @"width",
	       [NSNumber numberWithInt:params.lines > 0 ? params.lines : -1], @"height",
	       [NSNumber numberWithInt:params.format == SANE_FRAME_GRAY ? 1 : 3], @"channels",
	       [NSNumber numberWithInt:dpi], @"dpi",
	       nil];
      [self performSelectorOnMainThread:@selector(_scanStarted:)
			     withObject:info
			  waitUntilDone:NO];
      started = YES;
    } else if (params.pixels_per_line != first.pixels_per_line) {
      *error = NSLocalizedString(@"The scanner sent frames of different widths", nil);
      goto fail;
    }

    if (![self _readFrame:&params error:error])
      goto fail;
  } while (!params.last_frame);

  [self closeDevice];
  return YES;

 fail:
  /* Whatever failed after a cancel request is the cancel itself. */
  if (cancelRequested)
    *error = nil;
  [self closeDevice];
  return NO;
}

- (void)_scanThread:(id)argument
{
  NSString *error = nil;
  NSDictionary *info;
  CREATE_AUTORELEASE_POOL(pool);

  if ([self _scan:&error])
    info = [NSDictionary dictionary];
  else if (error)
    info = [NSDictionary dictionaryWithObject:error forKey:@"error"];
  else
    info = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
				       forKey:@"cancelled"];
  [self performSelectorOnMainThread:@selector(_scanEnded:)
			 withObject:info
		      waitUntilDone:NO];
  RELEASE(pool);
}

/*
 * Main thread side: hands the rows to the page. These methods run in
 * the order the scan thread queued them.
 */

- (void)_notifyUpdated
{
  if (![page preview])
    return;
  [[NSNotificationCenter defaultCenter]
    postNotificationName:PSScanUpdated
		  object:self
		userInfo:[NSDictionary dictionaryWithObject:[page preview]
						     forKey:@"image"]];
}

- (void)_scanStarted:(NSDictionary *)info
{
  page = [[ScannedPage alloc]
	   initWithWidth:[[info objectForKey:@"width"] intValue]
		  height:[[info objectForKey:@"height"] intValue]
		channels:[[info objectForKey:@"channels"] intValue]
		     dpi:[[info objectForKey:@"dpi"] intValue]];
  [self _notifyUpdated];
}

- (void)_receiveRows:(NSDictionary *)info
{
  [page addRows:[info objectForKey:@"rows"]
	  first:[[info objectForKey:@"first"] intValue]
	channel:[[info objectForKey:@"channel"] intValue]];
  [self _notifyUpdated];
}

- (void)_scanEnded:(NSDictionary *)info
{
  NSString *error = NSLocalizedString(@"The scanner returned no image data", nil);

  if ([info count] == 0) {
    info = [page finish:&error]
	   ? [NSDictionary dictionaryWithObject:page forKey:@"page"]
	   : [NSDictionary dictionaryWithObject:error forKey:@"error"];
  }
  /* Observers stop using the preview when the scan finishes, and keep
     the finished page if they want it. */
  [[NSNotificationCenter defaultCenter] postNotificationName:PSScanFinished
						      object:self
						    userInfo:info];
  DESTROY(page);
}

- (void)startScan
{
  [self _savePreferences];
  cancelRequested = NO;
  DESTROY(page);
  [NSThread detachNewThreadSelector:@selector(_scanThread:)
			   toTarget:self
			 withObject:nil];
}

/*
 * Stops a running scan: the scan thread notices it before starting a
 * frame or after its current read, and cancels then. SANE allows calling
 * sane_cancel() from another thread, but some backends do not support
 * it: plustek then hangs in sane_read() for good.
 */
- (void)cancelScan
{
  cancelRequested = YES;
}
@end

NSString * const PSDeviceListUpdated = @"PSDeviceListUpdated";
NSString * const PSScanFinished = @"PSScanFinished";
NSString * const PSScanProgress = @"PSScanProgress";
NSString * const PSScanUpdated = @"PSScanUpdated";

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

  status = sane_get_devices(&devices, SANE_FALSE);
  if (status != SANE_STATUS_GOOD) {
    NSLog(@"Error while getting list of devices : %s", sane_strstatus(status));
  } else {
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
  }
  /* Posted even on failure, so that observers stop waiting. */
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
