# Wrap is set in one place, the Wrap tool, and every tool that crosses an edge honors it

**Decided and implemented 2026-12-03** (user request after a report from a Club member, with a
two-round design interview). Engine: `EdgeWrap` (`crates/engine/src/geom.rs`), the verb
`SetWrapMode`, `tool::Clip`. Shell: the `Wrap` tile (`app/lib/editor/tools.dart`), its options row
(`_wrapToolRow` in `editor_page.controls.dart`), the tile color `kWrapOnColor`. Amends ADR 0042
(what a Move Repeat snapshots) and follows ADR 0054 (the Mirror tool) rule for rule.

**Why.** Wrap was a chip on the Move tool and only Move honored it. An artist building a seamless
tile moved a layer with Wrap on, then pasted, rotated or resized something across an edge: those
parked the overflow in the gutter instead, and the next wrapped Move folded it back in somewhere
unexpected. One setting should mean one behavior across the tools.

**What.** A new row-3 tool, **Wrap**. It is a shell-only tool: selecting it sends no
`SelectTool`. Its options row holds one **Off · H · V · Both** switch: which edges of the canvas
wrap. H is left and right, V is top and bottom. Its canvas is inert.

With Wrap on, what a tool writes past a wrapping edge re-enters at the opposite edge:

| Tools | What wraps |
|-------|-----------|
| Pencil (pixel-perfect included), Brush, Eraser, Airbrush, Dodge, Burn, Blur | the stroke |
| Line, Shape | the figure, preview and commit alike |
| Bucket | the flood crosses the seam (the two edges are neighbors) |
| Outline | the ring continues across the seam |
| Blur | the kernel also reads across the seam, so a tile stays seamless |
| Move | the moved pixels, per axis (was all-or-nothing) |
| Copy/Paste | the pasted pixels, preview and commit, and a repeated Paste |
| Rotate, Resize | the turned or scaled pixels and the selection that follows them |
| Text | the stamped text, preview and commit |

Not affected: the selection tools, Gradient, Replace color, Flip, Invert, HSV, Brightness and
Levels (they act on the canvas or on a selection, nothing crosses an edge), and the canvas-size
operations.

**The tile says Wrap is on.** While any mode is on, the Wrap tile wears a violet border
(`#A070FF`), whichever tool is active. One color for the three modes; the row says which.
Declined: three colors like Mirror's.

**Decisions.**

- **The Move chip is gone.** The Wrap tool is the only way to set the mode by touch.
- **Per axis.** The Move chip wrapped both axes or none. Declined: a plain on/off tool.
- **Inert canvas.** Declined: a drag that scrolls the artwork around.
- **Parked pixels still fold in.** A wrapped Move, Rotate or Resize lifts the whole layer, gutter
  included, so pixels parked earlier re-enter the canvas, as a wrapped Move always did.
  Declined: leaving parked pixels parked.
- **A write that laps itself composites once.** Strokes ride their coat, and folded figures and
  Text stamps go through the coverage map, so a translucent line longer than the canvas is one
  layer of paint. Folded Move, paste, Rotate and Resize pixels are placed in order, later over
  earlier.
- **Read live, except a repeated Move.** Like the mirror mode, every tool reads the mode in force
  when it runs, on Repeat and Echo too. A Move's Repeat record keeps the wrap it was committed
  with (ADR 0042), now per axis.
- **Hidden on fresh installs only.** `Wrap` is in `kDefaultHiddenTools` and not in
  `kHiddenOnArrivalTools`, so an install that already saved its hidden-tools set gets the tile
  and nobody who used the chip is stranded.
- **Wrap never outlives its tile.** When the Wrap tool leaves row-3 (hidden, or a hidden Wrap
  tool loses the pinned third slot) Wrap turns off, silently. If it was the active tool, the
  editor returns to the last paint tool.
- **Keys** (my call; every letter was taken): **Shift+Q** selects the Wrap tool, **Alt+Q**
  cycles the mode, only while the tile is on row-3, with a toast naming the new mode.
- **Session-only.** The mode resets on every editor open.
- **Icon:** Material `all_inclusive`.

**Journal and replay.** A new verb, `SetWrapMode(off|h|v|both)`. The chip's verb `SetWrap(bool)`
is retired from the shell but parses forever and keeps its meaning exactly: Move only, both
axes. `SetWrapMode` clears it. A journal recorded before this ADR therefore replays byte for
byte, and no epoch bump is needed. An older app replaying a newer journal skips the unknown
line and draws that session without Wrap. The Wrap tool itself never appears in a journal. The
state probe gains `"wrap"`.

**Tests.** `crates/engine/tests/wrap.rs`, `app/test_engine/editor_wrap_tool_test.dart`.

**Not checked.** The eight translations are mine and unreviewed.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Wrap mode is no longer session-only. It is remembered across restarts, and still turns off when the Wrap tile is hidden. ☰ → View → Reset tool settings is the way back to the default.
