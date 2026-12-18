# Questions and answers

Asked 2026-12-17, after reading requests 15 and 17 (how a layered animation is generated as DSL
and built with `mkpx`) and the FFI's WebP export.

## 1. Concepts (two questions, four candidates each, any number to pick)

**Q.** Which of these should become animations? Part 1: Layers pulled apart, Onion-skin walk
cycle, Mirror mandala, Palette swap. Part 2: One pixel to 4 megapixels, Watch replay, Text tool
typewriter, Dither sunset.

**A.** Not answered (both left empty), so the six were chosen for the user: Layers pulled apart,
Onion-skin walk cycle, Mirror mandala, Palette swap, Text tool typewriter, Dither sunset.

## 2. Canvas size and WebP scale

**Q.** 128 canvas with WebP 8x (recommended), 128 with WebP 4x, 64 with WebP 16x, or 128 with
WebP at both 1x and 8x?

**A.** 128 canvas, WebP 8x (1024 x 1024).

## 3. Words

**Q.** Name + feature line (recommended), name + line + makapix.club, name only, or no words?

**A.** Name + feature line: "Makapix Editor" and one short line naming what is shown. English,
in the app's bundled fonts. No call to action.

## How it is built

    cargo build -p makapix-cli -p makapix-ffi --release
    python make_scripts.py --build    # six scripts, then mkpx (the .mkpx) and render_webp.py (the .webp)

`kit.py` (from request 17) holds the pixel layers, the reader of the app's `.mkf` fonts and the
script writer; `common.py` the colors, the title and the caption all six share; `layers.py`,
`onion.py`, `mirror.py`, `palette.py`, `typer.py` and `dither.py` each compose one animation
frame by frame as a stack of named layers. The scripts are DSL only and the engine paints every
pixel: rectangle fills and `MaskStamp`s. Plain v10 `.mkpx`, no Live layers, 100 ms a frame.

`render_webp.py` loads the app's engine library and calls the app's own `mkpx_export_webp` at
8x, so each `.webp` is what Export in the app would write for that file: 1024 x 1024, lossless,
hard pixels, looping forever.

| Files (`.mkpx` + `.webp`) | Shows | Frames | Loop | Layers a frame |
|---|---|---|---|---|
| `makapix-editor-layers-pulled-apart` | Layers | 58 | 5.8 s | 8 to 9 |
| `makapix-editor-onion-skin-walk` | Frames, Onion | 62 | 6.2 s | 5 to 8 |
| `makapix-editor-mirror-mandala` | Mirror | 76 | 7.6 s | 6 to 12 |
| `makapix-editor-palette-swap` | Palettes | 75 | 7.5 s | 13 to 14 |
| `makapix-editor-text-tool` | Text tool | 101 | 10.1 s | 5 to 7 |
| `makapix-editor-dither-sunset` | Gradient, Dither | 94 | 9.4 s | 8 to 10 |

Checked: `assert.roundtrip.bytes` passes on all six. Each WebP was read back: 1024 x 1024, the
frame count and durations of its `.mkpx`, loop count 0, no lossy chunk, and every 8 x 8 block
one color; six frames of each were looked over. Not opened in the app, on a device, or uploaded
to any social site (some sites convert animated WebP, or refuse it).

## Decided without asking

- **The six concepts**, since the concept questions were left empty. Left out: "One pixel to
  4 megapixels" and "Watch replay".
- **Captions**: "Every drawing has layers", "Animate frame by frame", "Mirror every stroke",
  "One drawing, any palette", "Pixel fonts built in", "Gradients and dither".
- **Only shipped features are shown.** Nothing says "coming soon" and no version is named.
- **Pictures of the idea, not of the screen.** The film strip, palette row and font chip are
  simplified; the tilted sheets, the swatch-by-swatch palette change and the left-to-right
  wipes of the sunset are staging, not things the app animates that way.
- **Mirror** shows eight-fold symmetry (four axes). **Text tool** shows Pixellari, Monogram,
  Terminal, Arcade Cabinet, Kirsch and Tiny5, each at 1x. **Onion** shows the frame before as a
  faded ghost of its real pixels, and the one before that fainter.
- The first frame of each file is its loop point, not always its best still (the Text tool and
  the mandala open nearly empty); pick a later frame if a site wants a cover image.
