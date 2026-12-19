# Notes

Made 2026-12-19, after request 23 and built the same way. No questions were asked.

The sheet was attached by the user: `sheet.png`, 423 x 213, from "The Legend of Zelda Early VRAM
(Recreation)", signed "Sprites by Mister Mike. Give credit if used." **Credit Mister Mike when this
is posted.**

## How it is built

    python extract.py         # sheet.png -> sprites/, sprites.json, contact.png
    python make.py            # preview.png, preview.gif
    python make.py --build    # zelda-vram-scroller.mkpx (needs cargo build -p makapix-ffi --release)

`extract.py` cuts the whole "Assembled" half: 66 sprites, 110 poses (34 creatures of one to four
poses, 3 large creatures, 4 effects, the block in 8 palettes, 24 item stills). It checks that every
box is ringed by the page color, that no pixel is cut twice, and that nothing in that half is left
uncut. The "VRAM" half (raw tiles) is not used. The sprite names are mine, not the sheet's.

| File | Size | Frames | Loop | Layers a frame |
|---|---|---|---|---|
| `zelda-vram-scroller.mkpx` | 64 x 64 | 504 | 25.2 s | 7 |

Layers, bottom first: Backdrop, Lower line, Upper line, Large creatures, Effects, Border blocks,
Border rings.

Checked: the engine read the file back identical to the drawing on all 504 frames, and the contact
sheet and twelve preview frames were looked over. Not opened in the app or on a device.

## Decided without asking

- As in request 23: the border is 16 pixels (64 less a 32 center), sprites are at their own size.
- **31 creatures walk the two lines** (15 above going left, 16 below going right), one pixel every
  50 ms. Nothing is mirrored: the rhino and the beetles were put on the line that goes their way.
- **The effects.** The white rings call the three large creatures into the empty window and the
  orange burst sends them off (the large dragon, then the front-view rhino with the small dragon;
  none of them fits a 16-pixel line). The same white rings pop around the border, and a block takes
  its next palette each time one pops on it.
- The border is twelve copies of the sheet's block, cycling through its eight palettes.
- The fire has one pose on the sheet; it flickers by mirroring, as the NES game does it.
- The window keeps the sheet's cell purple (in a faint checker), because the sprites' navy would be
  lost on black.

## Doubtful calls in the cut

- Golem, goblins and ghost: two cells each that may be front and back views, not two steps. They
  are played as two slow poses.
- The green sprout: two cells played as low, then risen.
- The blue dot beside the white ring is kept apart from it and not used.

## Not used

The items (24 stills), the up-facing beetles, the 8 x 8 puff and orb effects, the blue dot.
