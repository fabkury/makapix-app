# Blur is a coat that mixes the layer toward a blurred copy of itself

**Decided and implemented 2026-11-29** (user request, a study of the options, then four design
questions). Engine: `ToolKind::Blur`, `StrokeCoat::prime_blur`, `BlurField`, `blur_layer`,
`tent_blur` and `mix_pm` in `crates/engine/src/coat.rs`; `Session::prime_blur` / `blur_sync` in
`crates/engine/src/session.rs`. Shell: the `Blur` tile in `tools.dart`, its options row in
`editor_page.controls.dart`, hide-on-arrival in `tools.dart` / `editor_page.engine.dart`.
Extends ADR 0007 (single-coat strokes), ADR 0008 (AA), ADR 0018 (hidden tools) and ADR 0046
(Stroke Draft).

**What.** **Blur** is a row-3 paint tool: a single-coat brush that softens the pixels already on
the active layer. Its options row holds Size, Shape, Intensity, the AA chip (round brush only),
Mirror and Draft. It paints no color.

**How.** The stroke lays coverage only, through the same dabs as Dodge and Burn. When the coat
opens, the engine blurs the stroke's layer once into a private buffer (the *blur source*), and
`resolve` mixes each covered pixel toward that buffer by its coverage. Because the layer stays
pristine while a coat is live (ADR 0007), the blur is always computed from the pre-stroke pixels:
scrubbing back and forth cannot deepen it, and the commit lands exactly what the preview showed.
Lifting and stroking again blurs the blurred pixels, which is the existing "another stroke,
another coat" rule.

This is the first coat whose `resolve` is not a pure function of the one pixel under it. The
neighborhood lives in the blur source, a copy, so `commit_into` never reads a pixel it already
wrote.

**Decisions (user, 2026-11-29).**

- **Intensity is the blur radius.** It maps onto a tent radius of 0 to 32 pixels through its
  square (radius = 32 x (Intensity / 255)^2), so the low half of the slider stays fine-grained over
  gentle blurs and the strong radii sit near the top. A radius between two integers mixes the two
  neighboring tents, so every slider step is a slightly stronger blur. The slider opens at 90, a
  radius of about 4. (Revised 2026-11-30, user decisions: the first build was linear up to 8 px,
  opening at 128, and read as too weak. Declined: 12, 16 and 24 px maxima; a linear curve; keeping
  the opening at 128.) Declined: a fixed small kernel with Intensity as the mix amount (a Draft could never exceed
  one light pass).
- **Alpha blurs with color.** Silhouettes soften and color spreads into transparent pixels, which
  leaves semi-transparent pixels at edges. Declined: colors only (every pixel keeps its alpha); a
  "Keep alpha" chip offering both.
- **In a Stroke Draft the Intensity belongs to the Draft.** It is read live, like the Dodge and
  Burn strength: the artist paints a region, then moves the slider and watches the whole Draft
  re-blur before committing. Size, Shape, AA and Symmetry still freeze stroke by stroke.
- **The AA chip gives the brush a soft rim.** The round Blur brush joins Brush and Eraser under
  the shared AA flag: rim pixels carry fractional coverage and move only part of the way toward
  the blurred value. Size 1 and the Square brush stay hard.
- **It ships hidden from the row-3 grid.** On a fresh install through `kDefaultHiddenTools`. On an
  install that already saved its own hidden set, ADR 0018's "new tools are visible by
  construction" would have shown it, so a tool in `kHiddenOnArrivalTools` is added to the saved
  set once (`tool_hidden_arrived_v1` records that it happened). After that the user's choice
  stands: showing Blur is never undone.
- **Shift+B selects it** (pairs with B = Brush). **The tile is `Icons.blur_on`.**
- **A whole-layer button leads the options row** (added 2026-11-30). An icon-only button
  (`Icons.image`) lays one coat of Blur over every pixel of the active layer, exactly as if a
  stroke had covered the canvas: verb `BlurLayer()`. The selection clips it like a stroke. With
  Draft on it joins the Stroke Draft as one stroke, so the Intensity stays live and Undo takes it
  back; with Draft off it is one undo step at once. Declined: the literal picture emoji (it
  renders differently per platform); an icon with a word; always applying at once; ignoring the
  selection; a place after Intensity or before Draft.

**Engine rules.**

- **Integer-exact.** The kernel is a separable tent (weights `r + 1 - |d|`), computed as two
  running box sums per axis, so its cost does not grow with the radius. No transcendental is
  involved.
- **Color is averaged alpha-weighted.** A transparent pixel's stored RGB never bleeds into an
  edge, and a flat area comes back byte-identical, so a stroke over one writes nothing and
  records no undo step.
- **The kernel reads the canvas window only** and repeats the edge pixel past it. Pixels parked
  in the overscan gutter (ADR 0030) never bleed in, and the canvas border does not fade.
- **The selection clips writes, not reads.** A blurred pixel inside the selection still takes
  color from its neighbors outside it.
- **The blur source follows its inputs.** It is keyed on the layer's content hash, the Intensity
  and the canvas rect, and re-checked after every verb, so a journaled edit to the layer under an
  open coat, or a live Intensity change in a Draft, rebuilds it. Preview and commit read the same
  buffer either way.
- **No pattern gate, no Repeat.** Like Dodge and Burn. Strokes stay out of the Repeat set
  (ADR 0017).
- **`BlurLayer()` from another tool commits at once.** A Draft opened by it would not survive
  the engine's Draft sync (the tool does not match), so only the Blur tool can draft it. It is
  not a Repeat operation.
- **Journal.** `SelectTool(Blur)` and `BlurLayer()` are new tokens, so the journal epoch does not move. An older app
  replaying such a journal skips that line and draws the strokes with the tool selected before it.

**Memory.** The blur source is four bytes per canvas pixel, at most 1 MiB at 512×512, plus about
12 MiB of scratch while it is built (64-bit sums: the full radius overflows 32 bits). It lives with the coat, is never saved, and an open Draft is
already not a checkpoint moment.

**Accepted limits.**

- Blur makes many new colors and semi-transparent pixels. Blurred tiles lose the INDEXED and RLE
  encodings and cost more undo budget, as Soft airbrush strokes do.
- The blur is computed in sRGB space, like every other operation in the engine.
- Only the active layer is read and written. A frame-wide Blur (the Eraser's Frame scope) would
  need one blur source per layer and was left out.
- At full Intensity a small canvas turns nearly uniform: 32 px is wider than many drawings.
