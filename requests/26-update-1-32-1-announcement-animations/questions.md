# Questions and answers

Asked 2026-12-25, after reading the release notes of 1.32.0 and 1.32.1, the commits between
`v1.31.0+84` and `v1.32.1+92`, and how request 25 builds layered loops through the engine.

## 1. Features

**Q.** From 1.31.0 to 1.32.1, users get: frame import with layers, Open/Import from photos,
save/export of some frames, the Slow chip on more tools, and the remembered primary color. Which
three should the animations cover? Frames, Photos, Slow (recommended) / Frames, Photos, Export some /
Photos, Slow, Primary color / You choose.

**A.** Frames, Photos, Slow: 1) import frames from another drawing, layers kept; 2) Open and Import
from photos; 3) the Slow chip on Line, Shape, Gradient, Select and Curve.

## 2. Canvas

**Q.** 128x128 loops (recommended) or 64x64 loops?

**A.** 128x128 loops, like requests 18, 19 and 25.

## 3. Words

**Q.** Feature line + version (recommended) / Feature line only / No words.

**A.** Feature line only: a short English headline per feature, no version number.

## 4. Extra files

**Q.** `.mkpx` + 8x WebP (recommended) or `.mkpx` only?

**A.** `.mkpx` + 8x WebP: a lossless looping `.webp` at 8x next to each `.mkpx`.

## How it is built

    cargo build -p makapix-ffi --release
    python make.py            # preview.png, three frames of each
    python make.py 0 1 2      # the three .mkpx and .webp

`make.py` (the builder of request 25 with new scenes) composes each frame as a stack of named
layers and has the engine paint every pixel (`MaskStamp`, one per color per layer), then saves the
`.mkpx`. No Live layers: every layer is plain pixels. Fonts are the app's bundled ones, read with
`kit.py` of request 17. Each `.webp` is the engine's composite of every frame at 8x (1024 x 1024,
lossless, looping), written with Pillow.

| Files (`.mkpx` + `.webp`) | Picture | Layers a frame | Frames |
|---|---|---|---|
| `01-import-frames-layers-come-along` | Three frames picked in My Drawings fly into the open drawing's frame strip, each as two sheets (background layer and ball layer); the loop on the canvas grows | 18 | 48 |
| `02-open-from-photos` | A copy of a photo lifts off, shrinks on its way into the phone, lands on the editor canvas and turns to pixels | 13 | 48 |
| `03-slow-on-more-tools` | With the Slow chip lit, a finger drags far and the draft's end moves a quarter of the way, on Line, Shape, Gradient, Select and Curve in turn | 12 | 50 |

All three: 128 x 128, 90 ms a frame (4.3 s and 4.5 s loops).

Checked: the engine's composite of every frame of each reloaded `.mkpx` equals the picture composed
in Python; every WebP frame was read back and compared; `assert.roundtrip` passes on all three.
Three frames of each were looked at (`preview.png`). Not opened in the app or on a device, and not
watched in motion.

## Decided without asking

- **Words**: "Import frames" / "From a file or from My Drawings." / "Their layers come along.";
  "Open from photos" / "Open or Import a photo, on phones." / "Too large? It is made smaller.";
  "Slow: more tools" / "A big drag makes a small move." / "Line, Shape, Gradient, Select, Curve."
  ("Slow on more tools" is 132 pixels wide in Pixellari, so the headline has a colon instead.)
- The Slow animation lists the tools that gained the chip in 1.32.0 and 1.32.1 together, since the
  viewer comes from 1.31.0. Select stands for its Rect, Oval and Poly modes.
- The screens are pictures of the idea, not copies of the app's screens.
