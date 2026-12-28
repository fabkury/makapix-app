# Request 28: three loops about the new circles

Three looping animations for the Club about the circle fix of ADR 0102 (a circle is symmetric at
every size, and a filled one reaches all four sides of its box). Each is a layered `.mkpx` in
`out/`, with a looping lossless `.webp` preview beside it (the engine's renders of the saved file,
scaled to 512 x 512). All three compare the old circles with the new ones.

| File (`out/`) | Canvas | Frames | Layers | What it shows |
| --- | --- | --- | --- | --- |
| `01-circles-even-at-every-size.mkpx` | 128x128 | 46 x 140 ms (6.4 s) | 8 | The 1 px outline at every size from 5 to 28 px and back, old on the left and new on the right, at 2x. The old circle's pixels that lack a mirror twin are red, and the note under it reads "lopsided" at those sizes |
| `02-filled-circle-fills-its-box.mkpx` | 128x128 | 53 x 110 ms (5.8 s) | 10 | A box dragged from 2 x 2 to 14 x 14 and back, at 4x on a pixel grid. The pixels the old fill left empty are hatched red; under each panel is the size that was actually painted ("nothing" for the old 2 x 2) |
| `03-ring-tunnel-before-and-now.mkpx` | 64x64 | 96 x 70 ms (6.7 s) | 5 | One drawing made only of circles (a filled disc with a 1 px rim, born at the center every 4 frames and growing 2 px a frame), 48 frames with the old circles ("before"), then 48 with the new ("now") |

## The circles are the engine's own

No circle was drawn by hand or by Python. `extract.py` asks two builds of the `mkpx` harness, the
commit before the fix (`cc83199^`) and this tree, to draw a circle with the Shape tool (Ellipse,
hard edges) in every square box from 2 to 64 px, as a 1 px outline and filled, and keeps the
pixels in `circles.json`. Its own count agrees with the ADR: the old outline is not its own mirror
image at 44 of the 63 sizes, the new one at none.

## Layers (bottom to top)

- **01:** Background · Mirror lines · Circle, before · Lopsided pixels · Circle, now · Notes ·
  Headline and labels · Caption.
- **02:** Background · Pixel grid · Circle, before · Missing pixels · Circle, now · Dragged box ·
  Pointer · Notes · Headline and labels · Caption.
- **03:** Background · Discs · Rims · Label plate · Label.

Every frame has the same stack with the same names. All layers are plain pixels (no Live layers),
so the files open in production builds. Each document carries its own palette, active, beside the
Default one.

## Checks

- `assert.roundtrip.bytes` on each built document.
- Each saved file is loaded back and the engine renders every frame; all match the design exactly.
- Each loop closes: what would be drawn one frame past the end equals frame 1, layer by layer.
- A contact sheet of eight frames of each was looked at, and a few of the engine's renders.

Not done: the files were not opened in the app, not posted, and not watched in motion.

## Decided without asking

- Two at 128x128 (the comparisons need the room for words) and one at 64x64.
- Words, in English: "Rounder circles" / "The same on every side, at every size."; "Fills its box" /
  "A filled circle touches all four sides of its box."; "Before", "Now", "lopsided", "even".
  The fonts are the app's bundled Pixellari and Tiny5.
- "Lopsided" means: the outline is not the same when flipped left to right, top to bottom, or
  across a diagonal.
- The turned ovals and Select Oval, which the same fix touched, are not shown.

## Rebuild

    cargo build -p makapix-cli --release            # at the repository root
    python make.py                                   # or: make.py sweep | box | tunnel | sheet

Needs Python with NumPy and Pillow. `make.py` reads the fonts with `kit.py` of request 17 and
builds through `kit.py` of request 27 (layers to `SpriteStamp` lines, run by `mkpx`). `work/` is
not committed. To make `circles.json` again, build the harness at `cc83199^` in a spare worktree
and run `python extract.py OLD_MKPX NEW_MKPX`.
