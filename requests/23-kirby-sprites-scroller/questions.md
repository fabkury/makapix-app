# Notes

Made 2026-12-19. No questions were asked.

The sheet could not be downloaded from the session (spriters-resource.com answers automated clients
with a Cloudflare check), so the user attached it: `sheet.png`, 104 x 60, signed "MADE BY ARABICO…
PLS CREDIT IF USED!". **Credit Arabico when this is posted.**

## How it is built

    python extract.py         # sheet.png -> sprites/, sprites.json, contact.png
    python make.py            # preview.png, preview.gif
    python make.py --build    # kirby-sprites-scroller.mkpx (needs cargo build -p makapix-ffi --release)

`extract.py` cuts the sheet by its grid: 22 characters, two poses each (44 cells; the list is in its
header). It checks that every box is ringed by the page color and that nothing but the credit text
is left outside the boxes. `make.py` draws each frame as seven layers and paints them into the engine
with `MaskStamp`s, then loads the saved file and compares all frames with the drawing.

| File | Size | Frames | Loop | Layers a frame |
|---|---|---|---|---|
| `kirby-sprites-scroller.mkpx` | 64 x 64 | 168 | 10.1 s | 7 |

Layers, bottom first: Backdrop, Clouds, Lower line, Upper line, Border stripes, Border trim, Border
stars.

Checked: the engine read the file back identical to the drawing on all 168 frames, and the contact
sheet and six preview frames were looked over. Not opened in the app or on a device.

## Decided without asking

- **The border is 16 pixels, not 32.** A 64 x 64 canvas with a 32 x 32 center leaves 16 on each side.
- **Sprites at their own size** (8 x 8, one 12 x 12), not doubled, so every pixel of the picture is
  one size. Eleven characters a line; the upper line walks left, the lower one right, one pixel
  every 60 ms; a pose is held about 300 ms.
- Characters are mirrored to look where they walk. Five were judged to look left on the sheet
  (`FACES_LEFT` in `extract.py`); several look straight out and may seem to walk backward.
- The window keeps the sheet's own two purples: the sprites use all sixteen PICO-8 colors, so any
  PICO-8 backdrop would swallow one of them. The border is PICO-8: candy stripes that slide, a
  cream trim, eight stars marching clockwise.
- The loop is exact: lines, clouds, stripes and stars all return to the start after 168 frames.
