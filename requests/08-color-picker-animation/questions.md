# Questions and answers

Asked 2026-12-04, after studying the `mkpx` harness, requests 06 and 07, and the color picker
page (`app/lib/editor/color_picker_page.dart`, `color_derive.dart`).

## 1. Concept

**Q.** What should the color picker animation show? (Several may be chosen.)

- The page, alive (recommended): a miniature of the color picker page. The marker roams the
  color square as the hue goes once around, the sliders follow, and the Shades and Harmonies
  strips recolor live, with the harmony chip stepping Analogous, Complement, Triad, Square.
  Colors come from the real picker math.
- One color in, many out: a single drop of color falls into the picker and fans out into a
  shade ramp and its harmonies, which then paint a small pixel scene (a gem or potion). The
  drop's hue changes each cycle.
- Harmony wheel: a perceptual color wheel with spokes that turn around it, morphing between
  the four harmony kinds, with the resulting swatches lined up below.
- Sprite recolored by the ramp: a small pixel-art character shaded with the nine-step ramp.

**A.** "The page, alive" and "One color in, many out", as separate alternatives.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256, 96x128 (portrait).

**A.** Both 128x128 and 64x64 each: four separate animations in total.

## 3. Caption

**Q.** Should the animation carry words? No words (recommended), a live hex code, or the word
COLOR.

**A.** No words.

## 4. Layers

**Q.** How should the layers be organized?

- Named, no empties (recommended): one named layer per element; a frame carries only the layers
  that hold pixels.
- Same stack every frame.

**A.** Named, no empties.

## How it is built

    python make_scripts.py                       # writes the four .txt scripts
    mkpx run page-128.txt save:picker-page-128.mkpx
    mkpx run page-64.txt  save:picker-page-64.mkpx
    mkpx run drop-128.txt save:picker-drop-128.mkpx
    mkpx run drop-64.txt  save:picker-drop-64.mkpx

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel (rectangle selections, one `FillSelection` per rectangle). All four
scripts pass `assert.roundtrip`, and no frame carries an empty layer.

## Decided without asking

- **The real math.** Every shade and harmony swatch is computed by a Python port of
  `app/lib/editor/color_derive.dart` (OKLCH shade ramp, OKLCH harmonies), so the strips show
  what the real page shows for the same color.
- **Two sizes, drawn twice.** Both sizes share one layout on a 64-unit grid, but each is painted
  at its own resolution: the 128 files are not the 64 files scaled up (the color square, the
  slider tracks, the round marker and the gem facets use every pixel).
- **The page, alive** (`picker-page-128.mkpx`, `picker-page-64.mkpx`; 48 frames of 125 ms, 6 s,
  12 layers). The page in its landscape arrangement: app bar with Back and OK, the color square
  and hue ramp on the left; before/after and the four sliders (hue, saturation, value, alpha)
  on the right; the Shades strip, the harmony chips and the Harmonies strip below. The hue goes
  once around while the marker draws a closed curve in the square, so the loop is seamless.
  The chosen chip steps Analogous, Complement, Triad, Square every 1.5 s and flashes when it
  changes; with no words, each chip shows one dot per color of its kind (5, 2, 3, 4). Layers:
  Backdrop, App bar, Color square, Hue ramp, Markers, Before and after, Sliders, Slider knobs,
  Shades, Harmony chips, Harmonies, Rings.
- **One color in, many out** (`picker-drop-128.mkpx`, `picker-drop-64.mkpx`; 128 frames of
  125 ms, 16 s, 2 to 6 layers a frame). A drop falls and splashes; its nine-step shade ramp fans
  out from the middle; its triad pops in below; a large gem is painted facet by facet, dark to
  light, with the ramp, and two small gems take the other two triad colors (each shaded with
  its own ramp); sparkles; then everything dissolves into the backdrop for the next drop. Four
  drops: coral, amber, teal, violet. Every cycle starts and ends on the bare backdrop, so the
  loop is seamless. Layers: Backdrop, Shades, Harmonies, Gem, Small gems, Sparkles, Drop.
- **Script size.** `page-128.txt` is 12.8 MB because the color square is a new 56 x 56 gradient
  on every frame, one rectangle per pixel.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
