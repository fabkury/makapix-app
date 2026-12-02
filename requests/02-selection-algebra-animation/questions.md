# Questions and answers

Asked 2026-12-02, after studying the request, the selection verbs in the action-script DSL
(`SelectTool(SelectRect|SelectEllipse|SelectCircle|...)`, `SetSelectionMode(Replace|Add|Subtract|
Intersect)`, `FillSelection()`, `InvertSelection()`), and request 01's generator.

## 1. Concept

**Q.** What should the animation show? Every pixel will come from real selection verbs, whichever
you pick.

- **Four-act Venn (recommended)**: one stage, two shapes A (circle) and B (square). Four acts in
  turn: Replace, Add, Subtract, Intersect. Each act: A appears with marching ants, B sweeps in,
  the result region lights up, hold, next act.
- 2x2 operator grid: four panels at once, one per mode.
- Scene built by algebra: a night scene assembled from Subtract/Add/Intersect shapes.

**A.** Four-act Venn.

## 2. Canvas

**Q.** Canvas size?

- **128x128 (recommended)**
- 64x64
- 256x256

**A.** 128x128.

## 3. Labels

**Q.** How should each mode be labeled inside the artwork?

- **Pixel symbols (recommended)**: small glyphs, language-neutral.
- Words in a tiny pixel font.
- No labels.

**A.** Pixel symbols.

## 4. Outputs

**Q.** Besides the `.mkpx`, any extra outputs in the request folder?

- .mkpx + animated WebP (recommended)
- **.mkpx only**

**A.** .mkpx only (plus the generator and the script it ran, for the audit trail).

## Decided without asking

- The `mkpx` CLI cannot write a `.mkpx` from a script, so the file comes from a tiny standalone
  generator in this folder that path-depends on `crates/engine` (the approach chosen in
  request 01). No change to the shipped crates.

## Follow-up (2026-12-02, after delivery)

**User:** "Make the animation a bit slower, and with slightly longer pauses."

Frame durations, before -> after: A selected 100 -> 130 ms, marquee sweep 80 -> 110 ms, flash
120 -> 150 ms, result hold 110 -> 140 ms, and the pause on the last frame of each act 400 -> 800 ms.
Still 68 frames; the loop goes from 7.96 s to 11.08 s.
