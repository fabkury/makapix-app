# The Echo tool re-applies any of the last eight operations, to the frame or the layer

**Decided and implemented 2026-12-01** (user request, with a two-round design interview). Engine:
the Echo strip, `Session::echo` and `Session::echo_pin` in `crates/engine/src/session.rs`, the
verbs `Echo` and `EchoPin`. Shell: the `Echo` tile and its options row
(`editor_page.controls.dart`). Extends ADR 0017 (Repeat).

**Why.** Repeat re-applies one operation, the last, with the scope it was made with. Animation
work wants more: the move made three operations ago, and the move made on one layer applied to the
whole frame of the next frame. The name is the user's choice among Ditto, Echo, Encore and Again:
Echo is close to one word in all eight languages.

**What.** A new row-3 tool, **Echo**, hidden by default. Its options row holds, left to right:

- a **Frame · Layer** switch, the target of every swatch (Layer by default, session-only);
- a **This frame · Other frames · All frames** switch, the frames a tap runs on (This frame by
  default, session-only);
- an **advance** chip (an icon): after each tap, step to the next frame, stopping at the last;
- the **Echo strip**: up to eight swatches, one per recorded operation, newest first.

A tap on a swatch re-applies that operation to the live target. A long-press (or right-click)
pins it. The canvas is inert, as under the transform tools.

**What is recorded.** Every operation of the Repeat set (ADR 0017, 0024, 0040, 0042, 0044: HSV,
Brightness/Contrast, Levels, Flip, Rotate, Scale, Paste, Fill, Replace color, Outline, the text
stamp, Move, the Eraser step), plus three this ADR adds to that set: **Invert**, the **Gradient**
commit, and the **figure** commits (Line, Rectangle, Ellipse, Triangle). A gradient records its
spec and endpoints, a figure its endpoints and every setting that shaped it, both in canvas
coordinates. There is **one list**: everything goes through the one funnel that arms Repeat and
pushes the strip, so whatever the Echo tool can re-apply, the Repeat tile can too.

**Decisions.**

- **The switch overrides the recorded scope, for every operation.** A layer move echoes onto the
  frame and a frame move onto the layer. An operation with a Frame mode of its own uses it (Move,
  Rotate, Scale, Flip, the adjustments, Invert, the Eraser, Replace color). One without (Fill,
  Paste, the text stamp, Outline, Gradient, the figures) runs once on each visible, unlocked layer
  of the frame. Declined: a third "as recorded" segment, and dimming the layer-only operations
  under Frame.
- **The strip stays put.** An Echo never reorders the strip and never changes the Repeat record,
  so "next frame, tap, next frame, tap" keeps the finger on one swatch, and the Repeat tile keeps
  meaning the newest repeatable operation. Only a new operation pushes the strip. An operation
  equal to the newest unpinned swatch is not pushed twice (the small parametric records compare;
  a paste, a stamp, or a fill is always a new swatch). Declined: the tapped swatch jumping to
  first.
- **A pinned swatch keeps its slot.** New operations flow through the unpinned slots around it,
  and the oldest unpinned one falls off a full strip. With eight pins nothing new is taken.
  Declined: pins gathering at the end of the strip.
- **The frames are a three-way switch of their own** (user decision, 2026-12-01, the day the tool
  shipped; it replaces the first build's All frames chip): **This frame**, **Other frames** (every
  frame except the current one), **All frames**. The engine verb is
  `Echo(slot, frame|layer[, all|others])`. Across frames, Layer is the layer at the active
  layer's index on each frame that has one, and Frame is everything. Other frames on a one-frame
  animation is a silent no-op with no undo step; the segment stays selectable. Declined: the
  labels "Frame · All except current · All frames" (Frame would name two different things on one
  row), and graying the segment out on one frame.
- **An Echo is one undo step, whatever it spans.** One frame-content record for a per-layer run,
  one document record for Other frames or All frames. Every run starts from the selection as it stood, so a move
  with a selection lifts the same region on every frame instead of chasing the moved marquee
  (the ADR 0042 limit applies to Repeat, not to a spanning Echo). The marquee ends where the
  active frame's run left it.
- **One list: Invert, Gradient, and the figures arm the Repeat tile too** (user decision,
  2026-12-01, after first use). They shipped strip-only for a few hours, to keep figures, which
  are close to strokes, from clobbering the Repeat record; the user found two sets of recordable
  operations a heavier load than the clobbering and may revisit it. The Repeat tile is now
  always the newest operation of the strip (the first unpinned swatch). Declined for now: Brush, Pencil and Airbrush strokes, and saving the
  strip with the drawing.
- **A swatch shows the tool's icon over one parameter**: a move's offset as arrows, a rotation's
  angle, a scale's factor, a flip's direction, or the colors of a fill, stamp, outline, figure,
  gradient or color replacement. Symbols and digits only, so nothing on a swatch is translated.
  Declined: icon only, and a thumbnail of the result.

**Consequences.**

- The strip follows the Repeat record's lifetime: it survives Undo and Redo, rides the replay
  checkpoints (a journaled `Echo` after a scrub sees the strip it saw live), and dies with the
  document.
- **Replay fork, accepted; the journal epoch is 7.** `Echo` and `EchoPin` are new verbs and fork
  nothing by themselves. But `Invert`, `ShapeCommit` and `Repeat()` all exist in shipped
  journals, so a journal holding a repeatable op, then an invert, a gradient or a figure, then
  `Repeat()` replays differently from today on (the ADR 0024 and 0042 case). Per ADR 0015
  nothing branches on the epoch and every past epoch stays readable. `EchoPin` is
  replay-invisible; `Echo` is an event tick.
- A Repeat of a gradient or a figure lands at the recorded canvas position on the live layer;
  a Repeat of an Invert keeps the scope it was made with.
- Under Frame scope the native Frame modes keep their own rules: the adjustments, Flip and Invert
  ignore the selection, Move skips locked layers, Rotate and Scale clear the selection.
- Symmetry and the selection are read live for a gradient or figure echo, as for the text stamp
  (ADR 0040).
- Undoing an Echo that spans frames returns to the frame it was made from, like every document record.
- The advance chip is off unless the switch says This frame: a tap that spans frames leaves no
  next frame to step to.
- Under Other frames the active frame does not run, so the marquee stays where it was.
