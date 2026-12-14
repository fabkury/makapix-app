# The mirror axis line can be hidden while mirroring stays on

**Decided and implemented 2026-12-14** (asked for by Monster: "a button that could hide the
dotted line once it's set. Active, yet hidden"). The user suggested a button on the Mirror
tool's options row; the other choices below are the implementer's and have not been reviewed.
Shell only: `_symLine` in `app/lib/editor/editor_page.dart`, the chip in `_mirrorToolRow`
(`editor_page.controls.dart`), the overlay condition in `editor_page.canvas.dart`.

**Why.** Since ADR 0026 the axis shows as a dashed magenta line whenever a mirroring tool is
active. Once the axis is placed, the line tells the artist nothing new and sits on top of the
pixels being drawn, most of all at the center of a small canvas, which is exactly where a
mirrored drawing has its detail.

**What changed.**

- The Mirror tool's options row gets a symbol-only **eye chip**, named "Axis line", after the
  axis readout and before Slow (Slow stays at the end of the row, ADR 0020). On by default.
- **Off:** the drawing tools show no axis line. Mirroring itself is untouched: no verb is
  sent, the engine never hears of it, the Journal never sees it.
- The **Mirror tool itself keeps the line**, drawn faint (dimmed dashes, no dark backing),
  with its drag handle at full strength. The line is what that tool's canvas drag moves, and a
  tap on the chip needs an effect the artist can see on the spot.
- What still says mirroring is on with the line hidden: the Mirror tile's border in the mode's
  color (ADR 0054), whichever tool is active, and the mirrored ghost reticle, which is part of
  the cursor and is not hidden.
- **Remembered** like every tool option (ADR 0068, key `symLine`), and put back on by Reset
  tool settings. Switching mirroring off and on again does not bring the line back: the chip
  is a setting, not a state of one mirroring session.
- The chip is live with mirroring off too, so the line can be hidden before a mode is picked.
- A control tip (ADR 0056): `HelpTopic.mirrorLine`, strings `optMirrorLine` and
  `helpMirrorLine` in eight languages. The seven translations are first drafts.

**Considered and not done.**

- A chip in the negative sense ("Hide line", off by default). A switch that is on when
  something is absent reads backward next to the row's other chips.
- Hiding the line in the Mirror tool as well. The artist would drag an axis they cannot see.
- A timed fade (the line shows on a mode change and goes away by itself). More to explain,
  and no way to keep the line for those who want it.
- No keyboard shortcut.
