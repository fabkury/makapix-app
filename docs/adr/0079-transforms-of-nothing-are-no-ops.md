# Rotate, Resize and Flip of nothing are no-ops

**Decided and implemented 2026-12-07** (user request; the four choices below were put to the user
the same day). Engine: `rotate_draft_begin`, `rotate_draft_begin_frame`, `scale_draft_begin`,
`scale_draft_begin_frame`, `flip_layer`, `flip_frame` and `has_selection_bounds` in
`crates/engine/src/session/canvas.rs`. No shell change, no new verb, no `.mkpx` change. Journal
epoch 10.

**What.** The Move tool has always refused to drag a layer that holds no pixels: no Draft opens
and nothing is recorded. The Rotate and Resize tools did not: on an empty layer the Angle and
Scale buttons opened a Draft around the whole canvas, and a commit (or a 90° or 2× button)
pushed an undo step that changed nothing and became the operation Repeat and the Echo strip
would run next. Now, with no selection, a Rotate, Resize or Flip whose target holds no
non-transparent pixel does nothing at all, silently: no Draft, no undo step, no Repeat record,
no Echo swatch.

**User decisions.**

- **A selection still acts, as with Move.** When pixels are selected, Rotate, Resize and Flip
  transform the marquee even if every selected pixel is transparent, because the Move tool
  moves the marquee in that case. Only the no-selection case is refused.
- **Frame scope follows.** In Frame scope the test is over every layer the Draft would lift
  (Live layers are not lifted, ADR 0064, and do not count). A frame of empty layers is a no-op,
  as in the Move tool's Frame mode (ADR 0041). The selection, which a Frame-scope commit
  clears, is left as it is.
- **Flip is included.** A Flip of an empty layer already recorded no undo step, but it replaced
  the Repeat record and took an Echo slot; a Frame-scope Flip of an empty frame recorded a
  step. Both are no-ops now. A Frame-scope Flip with a selection still mirrors the marquee.
- **An ADR and a journal epoch.**

**What follows.**

- **One place.** The instant buttons, the Drafts and Repeat/Echo all go through the four
  `*_draft_begin*` functions, so the refusal there covers them all. `Repeat()` of a Rotate or
  Scale on an empty layer finds no Draft and commits nothing, and the record stays armed.
- **"Empty" is the Move tool's test:** no pixel with alpha above 0 anywhere in storage, the
  gutter included. A layer whose only pixels are parked off the canvas is not empty.
- **The shell needs nothing.** It reads the Draft from the state JSON after sending the begin
  verb; with none there, the row stays as it was. There is no message: the Move tool gives none.
- **The batch verbs** (`RotateFrames`, `RotateLayers`, `FlipLayers` and the like) already
  skipped an all-empty set.
- **Shape and Line layers** are turned and resized by their settings (ADR 0072) and are not
  affected.

**Journal epoch 10.** A journal recorded before this change can hold a transform of an empty
layer followed by `Undo()` or `Repeat()`; replayed now, that Undo pops the step before it and
that Repeat runs the operation before it. Per ADR 0015 the engine keeps one behavior and the
header moves to `#mkpxj 10`; every earlier epoch stays readable.

**Tests.** `transforms_of_an_empty_layer_or_frame_do_nothing`,
`transforms_of_an_empty_layer_leave_the_repeat_record_and_the_other_layers_alone` and
`a_selection_over_empty_pixels_still_transforms_its_marquee` in `crates/engine/src/session.rs`.
