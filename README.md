# PaperScan

PaperScan is a small GNUstep scanner front-end built on SANE.

## Features

- Lists the scanners SANE finds and lets you pick one
- Scans the whole scanner bed in the chosen mode (gray, color, ...) and resolution
- Adjusts brightness and contrast, when the scanner supports them
- Shows the page while it is being scanned, with a progress bar, and can cancel the scan
- Rotates the scanned image 90° clockwise
- Saves the image as PNG, TIFF or JPEG, keeping its resolution, or only
  a region dragged out on it (click or Escape to clear)
- Offers to save the last scan before a new one replaces it
- Remembers the last mode, resolution, brightness and contrast used with each scanner model
- Remembers the window's size and position
- Available in English, French, Spanish, Italian, German, Dutch and Portuguese

## Dependencies

- GNUstep (base, gui and make)
- Renaissance
- SANE

On Debian/Ubuntu:

    # apt-get install libsane-dev librenaissance-dev libgnustep-gui-dev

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
