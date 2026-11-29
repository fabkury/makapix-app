# An Eraser step joins the Repeat set

**Decided and implemented 2026-11-28** (user decisions, from a pros-and-cons review of making
strokes repeatable, then a short design interview). Engine: `RepeatOp::Erase` and
`Session::repeat_erase` in `crates/engine/src/session.rs`, `CoatShape` in
`crates/engine/src/coat.rs`. Shell: no change, the Redo tile's Repeat face already keys off the
state probe. Journal: `#mkpxj 6` (`app/lib/editor/replay/journal_format.dart`). Extends ADR 0017,
whose repeatable set is closed and grows one decision at a time (ADR 0024 the Bucket fill,
ADR 0040 the text commit, ADR 0042 the Move commit).

**What.** An Eraser step arms Repeat. Pressing Repeat erases the same shape on the live target:
erase a region on one frame, step to the next frame, press Repeat. There was no other way to do
this. A brush stroke can be copied and pasted and the paste repeated; an erase cannot.

**Only the Eraser.** The review covered Brush, Airbrush, and Eraser strokes. Brush and Airbrush
stay out, and so do Pencil and Dodge/Burn. Strokes are by far the most frequent operation, and
"Repeat is the last repeatable op, period" (ADR 0024) means every repeatable stroke replaces the
record. Admitting all strokes would make Repeat mean "the last stroke" nearly all the time and
erode the ops already in the set. The Eraser is the one stroke tool with a real gap and no
workaround, so it alone pays that cost.

**ADR 0017 said strokes would need input replay. They do not.** An Eraser stroke paints into a
per-stroke coverage buffer (the coat, ADR 0007 and ADR 0008) whose dabs combine by max. The
finished coverage therefore describes the whole stroke, whatever path drew it. The record is
that coverage, the model Paste (pixels) and the text commit (a mask) already use, and a repeat
resolves it through the same `StrokeCoat::resolve` path a live stroke commits by.

**What is snapshotted, and what is live:**

- **Snapshot at commit:** the coverage, as canvas pixels. Size, Shape, AA, the Pattern gate, and
  Symmetry shaped that coverage, so they are frozen with it, and so is the selection the stroke
  was drawn under. This follows the ADR 0017 rule that parameters never drift, and it differs
  from the text commit (ADR 0040), where symmetry and the pattern are read at Repeat time.
- **Live at Repeat time:** the active frame and layer, the layer locks and visibility, the
  selection, and the Eraser's Frame · Layer scope (ADR 0043).

**Decisions.**

- **The live selection clips the shape once more.** A repeat erases the shape as drawn, minus
  whatever lies outside the selection in force at Repeat time. Every Repeat op obeys the live
  selection; this one does too. The record itself is not narrowed, so clearing the selection
  and repeating again lands the whole shape. Declined: ignoring the live selection.
- **The scope is the toggle as it stands at Repeat time**, whatever tool is selected by then. A
  Layer erase can be repeated as a Frame erase and the reverse. This is the one parameter of
  the record that is not frozen, and it departs from the Move commit, whose Frame or Layer mode
  is frozen (ADR 0042). Declined: freezing the scope of the stroke.
- **Every committed Eraser step arms**, in the unit Undo uses: a finger stroke, a stroke
  force-committed by another verb, and the precision pen's Hold dab and each of its drag
  segments. A canceled stroke arms nothing. Declined: finger strokes only.
- **The record is the shape, not its diff.** An erase over empty pixels still arms (the Bucket
  rule, ADR 0024). A stroke that covered nothing, for example one drawn wholly outside the
  selection, has no shape and leaves the record alone.
- **Repeat stays "the last repeatable op", period.** The cost was named and accepted again:
  erasing is frequent, so "apply Levels, erase a stray pixel, step frame, Repeat" now erases
  instead of re-leveling.

**Memory.** The user asked for the record to be as small as feasible, and replay checkpoints
carry it. The coverage is cropped to its bounding box. A hard stroke holds only 0 and 255, so it
is stored as one bit per pixel with byte-aligned rows; an anti-aliased stroke is one byte per
pixel. Either form is then run-packed (literal and repeat tokens, at most 1/128 over the raw
size). A typical stroke costs a few dozen to a few hundred bytes. The worst cases at 512×512 are
about 33 KiB for a hard stroke (a pattern-gated erase of the whole canvas) and about 258 KiB
for an anti-aliased one whose every pixel differs from its neighbors, which a real stroke does
not produce: its interior is one run. The record sits behind an `Arc`, so checkpoints share it,
and each checkpoint that carries it is charged its full size against the 48 MiB checkpoint
budget. That over-counts shared records, which keeps eviction simple and errs under the budget.

**Consequences.**

- Repeat on a locked or hidden active layer (Layer scope), or on a frame with no visible,
  unlocked layer (Frame scope), is a silent no-op, the refusals an Eraser stroke already makes.
- On the same layer a repeated hard erase changes nothing and records nothing. A repeated
  anti-aliased erase thins the rim a little more, as a second stroke over the same path would.
- The shape is anchored to canvas pixels (the Bucket seed's rule). After a canvas resize a
  repeat erases the same canvas coordinates, and whatever no longer fits the canvas is dropped.
- Each repeat is its own undo step, one frame-content record under Frame scope. The record is
  left as it is, so a repeat clipped by a selection does not shrink later repeats.
- ADR 0043's note that an Eraser stroke is not repeatable no longer holds.
- **Replay fork, accepted** (the ADR 0024 case): `Repeat()` and Eraser strokes both exist in
  shipped journals, so a journal holding a repeatable op, then an Eraser step, then `Repeat()`
  replays differently from today on. Per ADR 0015 nothing branches on the epoch; the marker
  bumps to 6 and every past epoch stays readable.
