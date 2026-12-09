# The Frame pill: previous, play and next over the canvas

**Decided and implemented 2026-12-08** (a request from the user Monster: "frame navigation
controls everywhere"; the user chose a floating pill over a side slider). Shell only:
`app/lib/editor/widgets/frame_pill.dart` (the widget, no editor state), `_framePillLayer` in
`editor_page.canvas.dart`, the chip in the Play tool's row (`editor_page.controls.dart`). The
engine is untouched.

**What.** A fourth canvas pill with three buttons: Previous frame, Play / Pause, Next frame. It
shows under every tool, so the artist can step and play without leaving the brush in hand.
Until now, playing on a touch screen meant selecting the Play tool.

**The switch is a chip of the Play tool**, default off. The chip shows the pill itself as a
one-color line drawing (`FramePillSymbol`), like the Draft chip, and has a control tip (ADR
0056). The name the app shows is "Frame controls"; "Frame pill" is the name in the code and in
these documents (CONTEXT.md).

**The buttons are the Play tool's own** (`_stepFrame`, `_togglePlay`), so they keep its
contract and add no verb:

- A step wraps at both ends and pauses a running animation first.
- Pausing returns to the Active frame (ADR 0012).
- Holding Previous or Next repeats the step, after 400 ms, every 120 ms.
- Selecting a tool, or starting a stroke, still pauses the animation.

**The artist places it.** It starts at the bottom center of the canvas area and is dragged
from any part of it. One pointer is exactly one of three things: a tap (it lifts without
moving), a hold that repeats (it rests on Previous or Next), or a drag (it moves 10 px before
either). A hold that is already repeating does not turn into a drag. The position is stored as
a fraction of the room the pill can travel in, so it keeps its relative place in portrait,
landscape and a resized window, and can never land outside the canvas area.

**Remembered** (ADR 0068): on/off and the position, under `framePill`, `framePillX` and
`framePillY`. Reset tool settings turns it off and puts it back at the bottom center.

**When it steps aside.**

- **A Draft is open: hidden.** A frame change cancels every Draft (ADR 0011). That must stay a
  deliberate reach for the film strip, not a slip beside the work. It returns when the Draft is
  committed or canceled. This also means the Frame pill and the Commit pill never meet.
- **One frame: dimmed to 60% and dead, still draggable** (user decision; hiding it was the
  alternative). With several frames of which only one is shown (ADR 0082), only the middle
  button is dead: there is something to step to and nothing to play.
- **The Play tool's tile is hidden: turned off**, not only hidden, as mirroring is with the
  Mirror tile (ADR 0054). The chip is the only switch, and nobody should be left with a pill
  they cannot turn off. Showing the tile again does not turn it back on.

**Under the fixed pills.** The Selection and Constrain pills keep their corners. The Frame pill
is drawn below them, so dropped onto a corner it never covers the pill that belongs there, and
that pill takes the taps.

**Symbols only**, like every canvas pill. So there is no frame counter on it: the film strip
shows the Active frame, and Follow marks the frame on screen while playing.

**Considered and not done.** A slider to scrub through the frames (what Monster first
suggested): the hold-to-repeat covers most of it at a third of the width. A grip to drag by
(wider, and the whole pill is small enough to grab). Keeping the pill out of the fixed pills'
corners (more code, unreachable spots). A switch outside the Play tool.

**Tests.** `app/test/frame_pill_test.dart` (the widget: tap, hold, drag, bounds, the dimmed
state) and `app/test_engine/editor_frame_pill_test.dart` (the real editor: the chip, the steps
in the Journal, playing under a paint tool, the Draft, the relaunch, the hidden Play tool).
Nothing was checked on a device; the control tip in seven languages is an unreviewed draft.
