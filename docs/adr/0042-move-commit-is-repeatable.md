# A Move tool commit joins the Repeat set

**Decided and implemented 2026-11-28** (user decisions, from a pros-and-cons review). Engine:
`RepeatOp::Move` in `crates/engine/src/session.rs`, armed in `move_draft_commit`. Shell: no
change, the Redo tile's Repeat face already keys off the state probe. Journal: `#mkpxj 5`
(`app/lib/editor/replay/journal_format.dart`). Extends ADR 0017, whose repeatable set is closed
and grows one decision at a time (ADR 0024 added the Bucket fill, ADR 0040 the text commit).

**What.** Committing a Move draft arms Repeat. Pressing Repeat moves the live target by the same
(dX, dY): move a layer by (2, 0), step to the next frame, press Repeat. The use case is animation:
the same shift on each frame of a scroll or a walk, or re-aligning a run of frames in Frame mode.

**What is snapshotted, and what is live:**

- **Snapshot at commit:** the draft's total offset (a drag and any number of row-1 arrow taps sum
  into one record), the scope (Frame or Layer mode, ADR 0041), and **Wrap**. Wrap follows the
  ADR 0017 rule that parameters never drift. (Since ADR 0057 Wrap is per axis and set in the
  Wrap tool; the record keeps the axes it was committed with.)
- **Live at Repeat time:** the active frame and layer, the Move group (Layer scope), the layer
  locks (Frame scope), and the selection.

**Decisions.**

- **The selection is read where it is at Repeat time.** A selection move carries the marquee with
  the pixels, and the marquee belongs to the document, not to a frame. On the same frame a repeat
  therefore lifts the same pixels and moves them on. On another frame it lifts whatever sits under
  the *moved* marquee, not under the region the first move started from. This limit was named and
  accepted so that Move obeys the one targeting rule every Repeat op has. Declined: snapshotting
  the pre-move mask (right across frames, but on the same frame it would lift the vacated region),
  and arming only moves made without a selection.
- **A draft that was never moved arms nothing.** A commit at offset (0, 0) leaves the record
  alone, so a stray tap-and-commit cannot replace a useful record with a move by nothing. This is
  the one departure from "the record is the commit's parameters, not its diff" (a Bucket tap arms
  even when it changes no pixel). A non-zero offset arms even when the pixels end up unchanged.
- **Selection mode is out.** Moving the marquee alone (`MoveSelection*`) does not arm Repeat:
  every op in the set changes pixels, and a repeatable marquee move would replace records even
  more often. The retired immediate `NudgeMove` does not arm either.
- **Repeat stays "the last repeatable op", period** (ADR 0024). The cost was named and accepted
  again: moves are frequent, so "apply Levels, nudge something, step frame, Repeat" now moves
  instead of re-leveling.

**Consequences.**

- Repeat on an empty layer, a locked or hidden active layer (Layer scope), or a frame whose layers
  are all locked is a silent no-op, the same refusals `MoveDraftBegin` and `MoveDraftBeginFrame`
  already make.
- A repeat sets the recorded offset directly. The offset was clamped when it was dragged, so the
  retired Protect clamp (ADR 0025) is not applied a second time.
- Each repeat is its own undo step and re-records the identical op, so the record is stable.
- **Replay fork, accepted** (the ADR 0024 case, not the ADR 0040 one): `Repeat()` and
  `MoveDraftCommit` both exist in shipped journals, so a journal holding a repeatable op, then a
  move, then `Repeat()` replays differently from today on. Per ADR 0015 nothing branches on the
  epoch; the marker bumps to 5 and every past epoch stays readable.
