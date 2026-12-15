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
 
#ifndef _PCAPPPROJ_APPCONTROLLER_H
#define _PCAPPPROJ_APPCONTROLLER_H

#import "ScanPanelController.h"

/*
 * The application delegate: shows the scanner panel at startup and
 * keeps the application running without documents. Documents are
 * opened, saved and closed by NSDocumentController and PSDocument.
 */
@interface AppController : NSObject
{
  ScanPanelController *scanPanel;
}

- (void)showPrefPanel:(id)sender;
- (void)showScannerPanel:(id)sender;

@end

#endif
