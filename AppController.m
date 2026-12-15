/* 
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2012-05-10 23:40:08 +0200 by philou
 *  
 * Application Controller
 */

#import <AppKit/AppKit.h>
#import <Renaissance/Renaissance.h>
#import "AppController.h"
#import "PSDocument.h"

@interface AppController (Private)
- (void)_removeUnpaperMenu;
@end

@implementation AppController

+ (void)initialize
{
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  /*
   * Register your app's defaults here by adding objects to the
   * dictionary, eg
   *
   * [defaults setObject:anObject forKey:keyForThatObject];
   *
   */
  
  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)dealloc
{
  [scanPanel release];
  [super dealloc];
}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotif
{
  scanPanel = [ScanPanelController new];
  [scanPanel showPanel];
  /* unpaper is optional: without it, no Unpaper menu. */
  if (![PSDocument unpaperPath])
    [self _removeUnpaperMenu];
}

/* Removes the main menu's item whose submenu holds the unpaper
   actions. Found by action, since its title is translated. */
- (void)_removeUnpaperMenu
{
  NSMenu *main = [NSApp mainMenu];
  NSArray *items = [main itemArray];
  NSUInteger i, j;

  for (i = 0; i < [items count]; i++) {
    NSMenu *sub = [[items objectAtIndex:i] submenu];
    NSArray *subItems = [sub itemArray];

    for (j = 0; j < [subItems count]; j++)
      if ([PSDocument isUnpaperAction:[[subItems objectAtIndex:j] action]]) {
	[main removeItem:[items objectAtIndex:i]];
	return;
      }
  }
}

/* The scanner panel shows at startup instead of an empty document. */
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)app
{
  return NO;
}

/* The documents were reviewed already. A scan must stop before SANE
   goes away: cancel it and terminate once it is over. */
- (NSApplicationTerminateReply)applicationShouldTerminate:(id)sender
{
  if ([scanPanel isScanning]) {
    [scanPanel cancelScanAndTerminate];
    return NSTerminateLater;
  }
  return NSTerminateNow;
}

/* The menu and the scanner panel stay, to scan or open a page. */
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
  return NO;
}

- (void)showPrefPanel:(id)sender
{
}

- (void)showScannerPanel:(id)sender
{
  [scanPanel showPanel];
}

@end
