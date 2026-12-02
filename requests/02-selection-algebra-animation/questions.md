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
Still 68 frames; the loop goes from 7.96 s to 11.48 s.

## Follow-up 2 (2026-12-02)

**User:** "Make the background a little bit more interesting, and with a different color. Add some
kind of looping pattern that loops perfectly with the global animation (the frames will have to be
normalized to equal duration each)."

Decided without asking:

- Background: dark green (`#0F2A22`) instead of navy, with a lattice of small diamonds one shade
  lighter (`#17392E`) drifting upward. The lattice is selection algebra too: diagonal "/" bands
  combined with Add, then the gaps between "\" bands taken out with Subtract. The mode tiles
  moved to matching greens.
- Every frame is 120 ms. The end-of-act pause, which was one long frame, is now extra hold frames
  (the ants keep marching through it). One act = 3 + 5 + 1 + 15 = 24 frames; the document has
  96 frames, an 11.52 s loop (it was 11.48 s).
- The loop is exact: the lattice repeats every 16 px and drifts 1 px every 2 frames, so 96 frames
  move it 48 px = 3 periods; the ants cycle every 4 frames, 24 cycles. The generator asserts both.

## Follow-up 3 (2026-12-02)

**User:** "Add a "vertically wobbling" title with outline: "selection algebra"."

Decided without asking:

- The title sits centered above the stage in a hand-made lowercase pixel font (5 px x-height),
  cream (`#FFF4D6`) with a 1 px black outline.
- Each letter rides a vertical wave of 2 px amplitude that travels along the text; one wave
  cycle is 16 frames (1.92 s), so the 96-frame loop holds exactly 6 cycles (asserted).
- It is selection algebra as well: each letter is pixel runs selected with SelectRect and
  combined with Add; the outline is the same runs grown by 1 px, filled first.

## Follow-up 4 (2026-12-02)

**User:** "The wobbling is slightly jittery, please fix."

Cause: the wave was a rounded sine, which holds some heights for 2 frames and others for 3, and
each letter's phase was a fraction of a frame, so the letters stepped out of rhythm. Now it is a
whole-pixel triangle wave (0, 1, 2, 1, 0, -1, -2, -1): every letter moves exactly 1 px every
2 frames, and each letter runs 2 frames (1 px) behind the one before it. Same 2 px amplitude and
16-frame cycle, so the loop is unchanged.

## Follow-up 5 (2026-12-02)

**User:** "I opened the .mkpx and realized it has a single layer per frame. Why aren't the real
layers there?"

There was no good reason: the generator painted every element onto the one layer a new frame
starts with, to keep the script simple. Fixed. Every frame now carries the same seven named
layers, bottom to top: Background, Mode tiles, Ghosts, Selection, Ants, Marquee, Title. A layer a
frame does not use (no marquee outside the sweep, no ghosts before the combine) is empty. The
composite is pixel-identical to the flat version (frames 5, 36, 60 and 95 compared byte for byte).
