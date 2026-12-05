# Questions and answers

Asked 2026-12-05, after reading ADR 0064, 0065 and 0066, `docs/live-layers/DESIGN.md`, the
Effect verbs in `crates/engine/src/session/parse.rs`, and request 10 (how a layered animation is
generated as DSL and built with `mkpx`).

## Round 1

### 1. File format

**Q.** The engine on main already has Live layers and Effects (v11 `.mkpx`, `MKPX_LIVE=1`).
Should the files actually use the feature, or only depict it with ordinary pixel layers?

- Real v11 + v10 twin (recommended): each animation is built with real Live layers and real
  Effects and saved as v11; a second copy with everything applied to pixels is saved as v10,
  which opens in today's 1.24.0 and looks identical.
- Real v11 only.
- Pixel layers only (v10).

**A.** Real v11 + v10 twin.

### 2. Concepts

**Q.** Which two concepts? The look follows the art (a hand-animated creature while Effects
switch on one after another); Keep live (the Draft, the Commit pill's third choice, then the
shape re-edited while its Effects keep up); Neon sign (an art piece made only of Live layers and
Effects); Layer sandwich (an exploded view of a layer stack).

**A.** The look follows the art, Keep live, and Neon sign. "I changed my mind: 3 alternatives,
total 6 output files."

### 3. Words

**Q.** Should words appear in the art? Symbols only (recommended), English labels, or you decide.

**A.** "You decide."

### 4. Canvas size

**Q.** One at 128 and one at 64 (recommended), both 64, or both 128?

**A.** One at 128, one at 64. (Asked when there were two; with three, the mapping is mine, see
"Decided without asking".)

## How it is built

    python make_scripts.py     # writes NAME.txt and NAME-pixels.txt for the three animations
    MKPX_LIVE=1 mkpx run NAME.txt  save:NAME.mkpx         assert.roundtrip    # v11
    mkpx run NAME-pixels.txt       save:NAME-pixels.mkpx  assert.roundtrip    # v10

`make_scripts.py` writes DSL only; the engine paints every pixel. A Pixel layer is rectangle
fills; a Live layer is a figure Draft kept with `ShapeKeepLive()`; Effects are `AddEffect` and
`SetEffectOn`. `NAME-pixels.txt` is the same script with `ApplyEffects` or `RasterizeLayer` on
every layer that needs it at the end of each frame. Checked on 2026-12-05 with the engine at
`b23290d7`: all six pass `assert.roundtrip`, and every frame the engine renders from a v11 script
is byte-identical to the same frame of its v10 twin.

| File | Format | Canvas | Frames | Loop |
|---|---|---|---|---|
| `look-follows-art.mkpx` / `-pixels.mkpx` | v11 / v10 | 64 x 64 | 48 | 4.56 s |
| `keep-live.mkpx` / `-pixels.mkpx` | v11 / v10 | 128 x 128 | 37 | 6.66 s |
| `neon-sign.mkpx` / `-pixels.mkpx` | v11 / v10 | 128 x 128 | 24 | 2.4 s |

The v11 files open only in a `-Live` build (or `mkpx` with `MKPX_LIVE=1`); shipped apps answer
"made with a newer version". The format is unreleased: if it changes before launch, rebuild the
files from the scripts.

## Decided without asking

- **Sizes.** The slime at 64 x 64; Keep live and the neon sign at 128 x 128 (the pill, the
  handles and the tubes need the room).
- **The look follows the art.** A pale slime hops in an 8-frame cycle on ONE Pixel layer
  ("Slime", droplets included). Each hop adds to that layer's Effect list: Outline; Drop
  shadow; a Gradient overlay (Multiply, Bayer dither, so the face survives); HSV, whose hue
  turns once per hop; then Palettize to four greens plus a second, white Outline, with the HSV
  still in the list but switched off. Five chips along the bottom light up as each Effect
  arrives (a struck-through chip is an Effect switched off), and an "fx" mark lights at the top.
  Layers: Backdrop, Slime, Effect chips, fx mark.
- **Keep live.** A mock of the editor: canvas, layer strip, and the Commit pill with its three
  buttons in the app's order and colors (cancel, commit, Keep live). The triangle is a "Draft"
  Pixel layer (stamped by the Triangle tool) until the tap on Keep live; from then on it is a
  real Shape layer, with a chip and kind badge in the strip. It takes an Outline, then a Drop
  shadow (the chip gains the fx mark), is reopened with its handles, and is resized, tip-leaned,
  turned and recolored twice while both Effects keep up; a tap on commit, a held final frame,
  an empty beat, and the loop starts over. Layers: Screen, Draft or Shape, Draft handles,
  Sparkles, Layer strip, Commit pill, Touch.
- **Neon sign.** Everything but the brick wall is a Live layer: a filled Rectangle for the board
  (Outline, Drop shadow), a hollow Rectangle tube, nine Lines spelling LIVE, and an ice cream
  cone (Triangle, two Lines, two Ellipses, a cherry). Each tube carries four Effects: a Color
  overlay for unlit glass (off while lit), two stacked translucent Outlines for the glow, and
  an HSV that turns the hue once per loop, so the loop is seamless. The V stutters by flipping
  those switches. Four twinkles are crossed Lines spun and pulsed by a Transform. Up to 27
  layers a frame.
- **Words.** The neon sign says LIVE; the other two use only symbols ("fx", icons).
- **No Text or Emoji layers.** The shell draws those (fonts, layout, the emoji set), and their
  settings blob is the shell's; a script cannot make one the editor would redraw correctly.
- **The slime and Keep live loops restart with a cut** (the Effects drop, the canvas empties);
  the neon sign loops seamlessly.
- **The empty folder.** `requests/11-live-layers-effects-animation/` already existed, empty,
  when this request arrived; it was used rather than opening a 12.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
