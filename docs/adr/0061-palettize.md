# Palettize snaps the artwork to a palette, in OKLab, and is repeatable

**Decided and implemented 2026-12-04** (user request after a Club user asked for more palette
and indexing features; a three-round design interview). Engine: `color::oklab_fixed`
(`crates/engine/src/color.rs`), `tool::Palettizer` and `palettize_region`
(`crates/engine/src/tool.rs`), the verb `Palettize` (`Session::palettize`). Shell: the
**Apply to artwork** action of a palette card on the Palettes page
(`app/lib/editor/palette_page.dart`). Takes the editor-gaps pick B7.

**What.** A palette card's menu on the Palettes page gains **Apply to artwork**. It opens a
dialog: a **Layer · Frame · All frames** switch, a **Dither** switch, **Cancel**, and **Apply**.
Every pixel in scope takes the color of its nearest palette entry. The result is one undo step.

`Palettize(palette_index, layer|frame|all, true|false)`; the scope defaults to `layer` and the
dither to off. The index names a palette of the document.

**Rules.**

- **Alpha is kept, RGB snaps.** A pixel keeps its own alpha and takes the RGB of an entry.
  Entries are compared by RGB alone. A fully transparent pixel is left alone, and a fully
  transparent entry is no color. Antialiased edges stay soft. Declined: snapping to whole RGBA
  entries, which hardens AA edges.
- **The scopes are Replace color's.** The selection clips every scope; hidden and locked layers
  are never written; only the canvas window is written, never the parked gutter. Nothing is
  recorded when no pixel changes. A missing palette, or one with no usable entry, is a no-op.
- **Ties go to the earliest entry.** Duplicate entries collapse to their first occurrence.

**The metric is OKLab, and it is frozen.** "Nearest" is the squared Euclidean distance in OKLab.
`oklab_fixed` converts in f64 with IEEE-exact operations and `util::det_pow` (the sRGB curve
and the cube root; never libm), rounds once to integers scaled by 65536, and every comparison
after that is an integer one, so the result is the same on every platform. Journals record
`Palettize`, so the constants, the scale and the rounding are a replay contract: a test pins
eight colors, and a changed pin is the bug. Declined: plain RGB distance (what Aseprite does by
default); the integer "redmean" weighting. The user chose OKLab after asking for its costs and
risks: about 150 engine lines, the frozen constants, and a second OKLab beside the color
picker's Dart one, which never has to agree with it.

A consequence worth knowing: OKLab weighs lightness heavily. With a palette of black, white and
pure red, a mid gray is nearest to the red, whose lightness it shares.

**The dither is a pair mix on the 4×4 Bayer matrix.** For each color the engine finds `near`,
its nearest entry, and `far`, the entry nearest to the color's reflection through `near` (the
entry on the other side). The pixel takes `far` where its position along the `near`→`far`
segment, as a fraction, beats the Bayer threshold `(t + ½) / 16` at its canvas coordinate. So:

- a color that is already an entry never dithers;
- the mix never exceeds half `far`, since `near` is the nearer of the two;
- the lattice is anchored to the canvas, so it is stable across frames and across a gutter
  move;
- there is no strength setting. Declined: a strength slider; nearest only.

**Palettize is repeatable** (the Repeat tile and the Echo strip, one list, ADR 0049). The record
holds the palette's colors as they were at the commit, the scope and the dither switch; a later
palette edit never changes what Repeat does. It has a Frame mode of its own, so an Echo in Frame
scope runs it once on the frame. The arming verb is new, so the journal epoch does not move (the
ADR 0040 rule). The Echo swatch shows the palette's first two colors.

**Mine, not asked.**

- The verb takes a palette index, not a color list: palette verbs are journaled, so a replay
  holds the same palette at that point, and the line stays short for a 256-color palette.
- A per-call memo resolves each distinct color once; pixel art has few of them.
- The dialog warns, as the Artwork colors page does, when an uncommitted Draft is on screen:
  Palettize writes the committed drawing.
