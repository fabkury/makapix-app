# A Stroke Draft lets several strokes lay one coat

**Decided and implemented 2026-11-29** (user request, then two rounds of design questions).
Engine: `Session::coat_draft`, `begin_coat` / `end_coat`, and the `stroke_draft_*` methods in
`crates/engine/src/session.rs`; `StrokeCoat::restore` in `crates/engine/src/coat.rs`. Shell: the
Draft chip in `editor_page.controls.dart`, the commit pill and Undo dispatch. Extends ADR 0007
(single-coat strokes) and adds a Draft family under ADR 0011.

**What.** The single-coat tools end their tool-options row with a **Draft** chip, off by
default. While it is on, a stroke does not commit at lift. It opens a **Stroke Draft**, and the
strokes that follow join it: the artist can lift, stroke again elsewhere, cross earlier strokes,
and the whole thing is still one coat. The commit pill lands it once, as one undo step.

ADR 0007 made the stroke the coat unit, so a translucent Brush could not be lifted without the
next stroke deepening wherever it overlapped the last. A Stroke Draft moves the unit from "touch
to lift" to "open to commit" when the artist asks for it. With the chip off nothing changes.

**How.** The Draft is the stroke's own coat, kept open. A stroke begun with Draft on takes the
open coat (or opens one), paints into it through the unchanged ADR 0007 path, and hands it back
at lift instead of resolving it into the layer. Between strokes the compositor previews it
exactly as it previews a live stroke, so every pixel-reading surface shows the Draft and the
layer stays pristine. Commit resolves the coat through `StrokeCoat::resolve`, the path a single
stroke commits by, so the committed pixels are the previewed ones.

**Decisions (user, 2026-11-29).**

- **All five coat tools get the chip:** Brush, Airbrush (Dots, Soft, Mist), Dodge, Burn, and the
  Eraser. A hard Eraser gains nothing visually (erasing is idempotent), but its Draft is still
  cancelable and one undo step, and with AA on the rim no longer deepens across strokes.
  Declined: leaving the Eraser out; Brush and Airbrush only.
- **One switch, shared, session-only.** The chip is one flag for the five tools and resets to
  off on restart, so a stroke that does not commit never surprises anyone in a new session.
  Declined: persisting it like AA; a switch per tool.
- **The color belongs to the Draft, the size to the stroke.** A coat holds one coverage value
  per pixel and resolves with one color. While a Draft is open, the color, the Dodge/Burn
  strength, and the Eraser's Frame or Layer scope are read live and apply to the whole Draft,
  as a shape Draft takes the current color: changing the color recolors every stroke drawn so
  far. Size, Shape, AA, the Pattern gate, Symmetry, and the Airbrush Intensity shape coverage,
  so each stroke freezes them at its start (ADR 0007) and a change applies to the strokes
  after it. Declined: freezing everything at the first stroke (the controls would look dead);
  committing the Draft on a color change (several coats, several undo steps).
- **It dies like every Draft (ADR 0011).** A change of tool, frame, layer, or document cancels
  it, silently and for good, and the eyedropper pick is refused while it is open. A stroke
  Draft can hold many strokes, and that cost was named. Declined: committing on a tool switch;
  committing on every context change. Adding a blank layer cancels it too: the coat is pinned
  to the layer it was drawn on, so the ADR 0016 exception does not apply.
- **Turning the chip off commits the open Draft.** A toggle never loses work.
- **Undo takes back the latest stroke.** Each Undo removes one stroke from the Draft; undoing
  the first closes it. Redo and Repeat are not offered inside a Draft. Declined: Undo
  discarding the whole Draft (the Move Draft's rule); Undo stepping the document history
  underneath.
- **The Airbrush modes lock while a Draft is open.** Dots, Soft, and Mist read coverage
  differently, so one coat cannot mix them. The toggle greys out until the Draft is committed
  or canceled. Declined: canceling the Draft on a mode tap; committing it.
- **Precision mode joins.** The Hold dab, each drag segment, and the Spray dab add to the same
  coat, each as one stroke of the Draft for Undo.

**Engine rules.**

- `SetStrokeDraft(bool)`, `StrokeDraftCommit()`, `StrokeDraftCancel()`, `StrokeDraftUndo()`. All
  journaled; replay previews and commits a Draft exactly as the session did. The verbs are new,
  so the journal epoch does not move. An older app replaying such a journal skips the unknown
  lines and commits each stroke on its own.
- **The engine enforces the lifecycle.** After every verb, an idle Draft whose tool, frame, or
  layer is no longer the active one is dropped; the shell cannot forget a funnel. A change of
  storage geometry drops it with the transform Drafts (the coat is laid out over the old canvas
  rect).
- **One speckle field per Draft.** Dots and Mist draw their seed once, when the Draft opens.
  Every stroke of the Draft reveals the same field, so stroking a path twice adds nothing: the
  ADR 0007 single-coat property, now across strokes. One RNG draw per Draft, live and replay.
- **A canceled stroke leaves the others.** A second finger landing mid-stroke restores the coat
  to what it was before that stroke; if it was the Draft's first, the Draft closes.
- **Commit is an ordinary coat commit:** one pixel record (one frame record for a Frame-scope
  erase), gated on content, billed to the document memory budget, and an Eraser Draft arms
  Repeat with the whole Draft's shape (ADR 0044). A Draft whose layer was locked or hidden under
  it commits nothing.
- **An open Draft is not a checkpoint moment** (`is_quiescent`), like every other Draft.

**Memory.** The Draft is one coverage buffer, one byte per canvas pixel, the same buffer a live
stroke holds. For Undo it keeps the coverage as it stood before each stroke, in the packed
`CoatShape` form of ADR 0044 (a hard stroke is one bit per pixel before run packing). The window
is 128 strokes; past it the oldest snapshot is dropped, and Undo stops there while the Draft
keeps every stroke. Nothing of a Draft is saved: leaving the Editor discards it.

**Accepted limits.**

- Toggling Symmetry while a Dots or Mist Draft is open reshuffles the specks of earlier strokes:
  the field is hashed through the mirror in force.
- A stroke Draft shows in exports and thumbnails taken while it is open (it is a live coat),
  but is not part of the saved drawing until committed.
- The replay viewer counts each stroke of a Draft as a visible beat and the commit as none.

**Extended by ADR 0047 (2026-11-29):** the Blur tool is a sixth coat tool with the chip. In a
Blur Draft the Intensity (the blur radius) is read live for the whole Draft.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Draft chip is no longer session-only; it is remembered across restarts. ☰ → View → Reset tool settings is the way back to the default.
