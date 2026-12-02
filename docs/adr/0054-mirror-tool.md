# Mirror drawing is set in one place, the Mirror tool

**Decided and implemented 2026-12-02** (user request, with a two-round design interview). Shell
only: the `Mirror` tile (`app/lib/editor/tools.dart`), its options row (`_mirrorToolRow` in
`editor_page.controls.dart`), the tile's mode color (`kMirrorModeColors`, `ToolTile.activeColor`).
The engine is untouched: the one verb is still `SetSymmetry`. Amends ADR 0026 (Symmetry), which
put a Mirror chip on every mirroring tool.

**Why.** The Mirror chip sat at the end of row-1 on eleven tools, one shared setting shown eleven
times. The user asked for one home: go to the Mirror tool, switch mirroring on, go back to
drawing, with the tool's tile saying at a glance that mirroring is on and in which mode.

**What.** A new row-3 tool, **Mirror**. It is a shell-only tool: selecting it sends no
`SelectTool`. Its options row holds, left to right:

- an **Off · H · V · Both** switch (one tap picks any mode);
- a **Recenter axis** button, live while the axis is off center;
- the **axis readout** (`x 15.5  y 8`), shown while mirroring is on; a tap types the position;
- the **Slow** chip, which gears the axis drag (ADR 0020).

While the Mirror tool is selected and mirroring is on, **one finger on the canvas drags the
axis**, and a tap on the axis handle types its position. With mirroring off the canvas does
nothing.

The mode is global, as before: it applies to every mirroring tool (Pencil, Brush, Eraser,
Airbrush, Dodge, Burn, Blur, Bucket, Line, Shape, Text). Those tools keep the axis lines and the
ghost cursor; they no longer carry a chip.

**The tile says the mode.** While mirroring is on, the Mirror tile wears a colored border (and,
when it is not the selected tool, a colored icon and label), whichever tool is active:

| Mode | Color |
|------|-------|
| H | green `#3CC264` |
| V | orange `#FF7A1A` |
| Both | magenta `#FF4FD8`, the color of the axis lines |

Blue stays "the selected tool" and amber stays "Onion is on". Declined: cyan / yellow / magenta
(too close to blue and amber) and green / pink / white.

**Decisions.**

- **Every Mirror chip is gone.** The Mirror tool is the only way to set the mode by touch. The
  chip's long-press sheet (direct picks, Move axis, Recenter) went with it.
- **Move-axis mode is gone.** It was a transient mode entered from the sheet. The Mirror tool's
  canvas is that mode, always. Declined: an inert canvas with a "Move axis" button.
- **Hidden on fresh installs only.** `Mirror` is in `kDefaultHiddenTools` and not in
  `kHiddenOnArrivalTools`: an install that already saved its hidden-tools set gets the tile in
  its grid, so people who used the chip are not stranded. An install that never opened Show/hide
  tools has no saved set and takes the default, hidden. Declined: hidden everywhere.
- **Mirroring never outlives its tile.** When the Mirror tool leaves row-3 (hidden in Show/hide
  tools, or a hidden Mirror tool loses the pinned third slot) mirroring turns off, silently, as
  Onion does. If the Mirror tool was the active tool, the editor returns to the last paint tool.
  The pinned third slot counts as being on row-3. Declined: a "Mirror off" toast.
- **J cycles the mode only while the tile is on row-3.** With the tool hidden J does nothing. A
  toast names the new mode unless the Mirror tool's own row is showing. Declined: J selects the
  tool; no shortcut.
- **Shift+J selects the Mirror tool** (my call: every catalog tool has a Command and every
  Command a default Binding). It can reach a hidden Mirror tool; a mode set that way is switched
  off on leaving the tool, by the rule above.
- **Session-only, as before.** Mode and axis reset on every editor open; nothing is persisted.
- **Icon:** Material `flip` (the Flip tool has its own custom glyph). Declined: `compare`,
  `join_inner`.

**Journal and replay.** Nothing changes: `SetSymmetry` lines are the same, no epoch bump. The
Mirror tool itself never appears in a journal.

**Tests.** `app/test_engine/editor_mirror_tool_test.dart`.
