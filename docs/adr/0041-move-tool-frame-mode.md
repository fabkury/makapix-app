# The Move tool gets a Frame mode

**Decided and implemented 2026-11-28** (user decisions, from a short design interview).

**What.** The Move tool's row-1 toggle has three segments, **Frame · Layer · Selection**:

- **Frame** moves the pixels of all layers of the current frame.
- **Layer** moves the pixels of the active layer (or the Move group, when one is badged). This is
  the former "Move layer/pixels" segment, unchanged.
- **Selection** moves the selection mask only. Unchanged.

The engine side is one new verb, `MoveDraftBeginFrame()`, which opens the same move draft as
`MoveDraftBegin()` with a different set of lifted layers. `MoveDraftMove`, `MoveDraftCommit`
and `MoveDraftCancel` serve both, so Wrap, Slow, the row-1 arrows, the cyan draft wash and the
one-undo-step commit all work in Frame mode without their own code.

**Decisions.**

- **A selection narrows a frame move.** With a selection, Frame moves the selected pixels on every
  layer it takes, and the marquee travels with them, exactly as Layer does for one layer. Without a
  selection the layers move whole. Declined: ignoring the selection and clearing it on commit (what
  Rotate and Scale do in Frame scope), and ignoring it while leaving it in place.
- **Every layer except locked ones.** Hidden layers move too, so the frame is still aligned when
  they are shown again. Locked layers stay put, because the lock guards pixels. A frame whose layers
  are all locked opens no draft. Declined: every layer with no exceptions (the Rotate frame policy),
  only visible unlocked layers (the Move group policy), and refusing the move while any layer is
  locked (the Merge and Flatten policy).
- **The Move group is kept as is.** Layer mode keeps dragging the badged group when one exists;
  Frame mode never consults it. Declined: making Layer mode strictly the active layer.
- **Short segment labels, Layer by default, session-only.** The segments reuse the bare "Frame" and
  "Layer" words other tools use, plus "Selection"; the label after the toggle reads Move frame, Move
  layer, Move pixels or Move selection. The tool opens on Layer, as before, and the mode is not
  persisted. Declined: full "Move frame · Move layer · Move selection" segment labels (too wide for
  a phone row) and remembering the mode across launches.

**Consequences.**

- Frame mode does not ask whether the active layer is editable: a locked or hidden active layer
  does not stop the other layers from moving.
- Hidden layers lifted by a frame draft get no draft wash, since nothing of theirs is on screen.
- A selection-clipped draft now carries one float per layer (it carried exactly one before), so
  `move_draft_paint` loops over the floats in both branches.
- No journal epoch bump: a build without the verb skips the unknown line on replay, and the
  following Move and Commit lines are then no-ops.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Move mode (Frame, Layer or Selection) is no longer session-only; it is remembered across restarts. ☰ → View → Reset tool settings is the way back to the default.

**Amended 2026-12-14:** the label after the toggle (Move frame, Move layer, Move pixels, Move selection) is removed, because it only repeated the toggle, and the row-1 arrows now come first in the row, before the toggle (asked for by Monster). Slow stays last.
