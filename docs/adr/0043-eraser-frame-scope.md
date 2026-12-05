# The Eraser gets a Frame scope

**Decided and implemented 2026-11-28** (user decisions, from a short design interview).

**What.** The Eraser's row-1 options start with a two-segment toggle, **Frame · Layer**:

- **Layer** (the default) erases pixels from the active layer of the current frame. Unchanged.
- **Frame** erases pixels from the layers of the current frame, in one stroke and one undo step.

The engine side is one setting verb, `SetEraseScope(Frame|Layer)`. The Eraser still rides the
per-stroke coat (ADR 0007, ADR 0008): in Frame scope the coat freezes a list of layer ids at stroke
start instead of one layer id, the compositor previews the same coverage on each of those layers,
and the stroke end resolves it into each of them. Size, Shape, AA, the Pattern gate, Symmetry, the
selection clip and the precision pen all apply without their own code, because they shape the
coverage, not the layer it lands on.

**Decisions.**

- **Visible, unlocked layers only.** A Frame erase takes the layers you can see and may edit.
  Hidden layers are left alone: an erase is destructive, a hidden layer shows no preview, and the
  loss would go unnoticed until the layer is shown again. Locked layers stay put, because the lock
  guards pixels. Declined: every layer except locked ones (the Move tool's Frame policy, ADR 0041,
  where moving hidden layers keeps the frame aligned), and every layer with no exceptions.
- **The active layer never blocks a Frame erase.** A locked or hidden active layer does not stop
  the stroke; the stroke skips whichever layers the policy excludes and erases the rest, as the
  Move tool's Frame mode does. A frame with no visible, unlocked layer takes no stroke and records
  nothing. Declined: refusing the stroke, as Layer scope does over a locked or hidden active layer.
- **The toggle leads row 1, Layer by default, session-only.** It sits before Size, Shape and AA,
  like the Copy and Move toggles, with the bare "Frame" and "Layer" words those tools use (no new
  strings). The tool opens on Layer at every launch. Declined: remembering the choice across
  launches, and appending the toggle after Size/Shape/AA.

**Consequences.**

- The layer list is frozen at stroke start, like every paint setting: a layer hidden, locked or
  added mid-stroke by a journaled verb does not change what the stroke erases.
- A fractional AA rim scales the alpha of each layer by the same coverage, so the composite under
  the rim keeps a little more than a single-layer erase of a flattened copy would. Full coverage
  is exact on every layer.
- A Frame erase commits as one frame-content undo record (the Move-layer drag's record kind), not
  the single-layer pixel patch. The preview equals the commit by construction: both go through
  `StrokeCoat::resolve` per layer.
- An Eraser stroke is still not repeatable (ADR 0017: strokes are out of the Repeat set).
  Superseded the same day by ADR 0044: an Eraser step arms Repeat, and a repeat reads this
  toggle as it stands at Repeat time.
- No journal epoch bump: the verb is new, so an older build skips its line on replay and erases
  the active layer only. Journals recorded before this change carry no `SetEraseScope` and replay
  in Layer scope, as they were drawn.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Eraser scope is no longer session-only; it is remembered across restarts. ☰ → View → Reset tool settings is the way back to the default.
