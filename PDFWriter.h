/*
 * Project: PaperScan
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Author: Philippe Roussel <p.o.roussel@free.fr>
 *
 * Created: 2026-12-26 by philou
 *
 * Writes scanned pages as a PDF file
 */

#ifndef _PDFWRITER_H
#define _PDFWRITER_H

#import <Foundation/Foundation.h>

/*
 * A PDF file with one page per finished ScannedPage in pages, each the
 * size its image has at its resolution, or fitted to A4 when that is
 * unknown. Black and white images are stored losslessly, others as JPEG.
 * Returns nil if there are no pages or one cannot be encoded.
 */
NSData *pdf_with_pages(NSArray *pages);

#endif
