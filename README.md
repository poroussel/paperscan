# PaperScan

PaperScan is a small GNUstep scanner front-end built on SANE.

## Features

- Lists the scanners SANE finds and lets you pick one, in a scanner panel
- Scans the whole scanner bed in the chosen mode (gray, color, ...) and resolution
- Adjusts brightness and contrast, when the scanner supports them
- Opens each scan in its own window, shows the page while it is being
  scanned, with a progress bar, and can cancel the scan
- Opens PNG, TIFF and JPEG files, and saves pages in any of these formats,
  keeping their resolution
- Exports the pages as a PDF file of the same paper size
- Opens and saves TIFF files with several pages, shown one at a time
- Scans more pages into the frontmost window, to save them together
- Reorders and deletes pages
- Rotates the image 90° clockwise
- Crops the image to a region dragged out on it (click or Escape to clear)
- Cleans up the image with [unpaper](https://github.com/unpaper/unpaper),
  when it is installed: all its corrections at once, or only straightening,
  dark edge removal or speck removal
- Undoes and redoes page changes, rotations, crops and clean-ups, and
  reverts the image to the scan or to the saved file
- Asks to save unsaved pages when they are closed or on quitting
- Remembers the last mode, resolution, brightness and contrast used with each scanner model
- Remembers the scanner last chosen and selects it again at startup
- Remembers where the scanner panel and the last page window were
- Available in English, French, Spanish, Italian, German, Dutch and Portuguese

## Dependencies

- GNUstep (base, gui and make)
- Renaissance
- SANE
- zlib
- unpaper (optional, at run time, for the Unpaper menu)

On Debian/Ubuntu:

    # apt-get install libsane-dev librenaissance-dev libgnustep-gui-dev zlib1g-dev
    # apt-get install unpaper

## Building

    $ . "$(gnustep-config --variable=GNUSTEP_MAKEFILES)/GNUstep.sh"
    $ make
    $ gopen PaperScan.app

Sourcing `GNUstep.sh` is only needed if your shell does not already set
up the GNUstep environment. Build with `make debug=yes` to get debug
logs when running with `--GNU-Debug=PaperScan`.

## License

PaperScan is free software, released under the GNU General Public
License, version 2 or (at your option) any later version. See `COPYING`.

## AI usage

I used PaperScan as a Renaissance learning tool a long time ago and
left it unfinished. I resurrected it for 2 reasons :

* my trusty old scanner isn't supported on recent Windows
* building experience with LLM usage.

Most of the recent code was written by claude under supervision, which
means I won't reject a contribution made with AI assistance.
