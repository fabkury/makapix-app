# Notes

Opened 2026-12-19. **Not finished: the sprite sheet could not be downloaded**, so there is no
`.mkpx` yet. spriters-resource.com answers automated clients with a Cloudflare check (HTTP 403), for
the page and for the image alike. The sheet has to be put here by hand as `sheet.png`.

## What is ready

    python extract.py sheet.png    # sprites/<animation>/<frame>.png, contact.png to check the cut
    python make.py                 # preview.png, preview.gif
    python make.py --build         # kirby-sprites-scroller.mkpx, compared frame by frame with the drawing

Both steps were run on a made-up sheet of colored blobs (not kept): 6 animations found out of 6, and
a 72-frame file that the engine read back identical to the drawing. The extractor's grouping is a
guess (rows, then wide gaps) that the real sheet may need corrected through `MANUAL`.

## Decided without asking

- **The border is 16 pixels, not 32.** A 64 x 64 canvas with a 32 x 32 center leaves 16 on each side.
- Two 16-pixel lines: the upper one moves left, the lower one right, one pixel every 60 ms.
- The loop is exact: its length is the lines' width rounded up to 24 frames (the border's period).
- Six named layers a frame: Sky and grass, Lower line, Upper line, Border stripes, Border trim,
  Border stars.

## Open until the sheet is seen

- Characters taller than 16 pixels: they are cut at the window's top edge as written.
- Which way the characters face (`FACES_RIGHT`), and whether any animation should be left out.
