# Rotate and Resize pivot on what is drawn, not on the canvas center

**Decided and implemented 2026-12-06** (user request, after a pros/cons review the same day;
the Resize tool followed in a second request that day: see "Resize"). Engine: `content_pivot`,
`rotate_draft_begin`, `rotate_draft_begin_frame`, `rotate_draft_pivot2` and their `scale_draft_*`
twins in `crates/engine/src/session/canvas.rs`; the `handle` box on `RotateDraft` and
`ScaleDraft` (`session.rs`); `px2` / `py2` in the state JSON's `rotate_draft` and `scale_draft`.
Shell: `_rotDraftPivot` / `_rotDraftCenter` and `_resizeDraftPivot` / `_resizeDraftCenter` in
`app/lib/editor/editor_page.dart`, the state read in `editor_page.engine.dart`, `_rotDraftArm`
in `editor_page.canvas.dart`. Journal epoch 8. No new verb, no `.mkpx` change.

**What.** With no selection, the Rotate tool turned the layer or the frame about the center of
the canvas. A small drawing in a corner swung through a wide arc, often off the canvas, and the
Angle handle sat in the middle of an empty canvas. Now the pivot is the center of the box around
the non-transparent pixels of what is being rotated: the active layer in Layer scope, every
lifted layer of the frame in Frame scope. The handle sits there, and the drawing turns where it
stands. A selection already turned about the center of its own bounds; that is unchanged.

**User decisions.**

- The pivot is the box of the **opaque pixels, where alpha 1 counts** as opaque.
- It applies to **the Angle draft, the instant 90° buttons and Repeat together**: all three go
  through the same draft, so a button and a draft set to 90° can never disagree.
- **The batch verbs keep the canvas center** (`RotateFrames` on the Frames page, `RotateLayers`
  on the Layers page). A batch turns its members about the one point they all share, so an
  animation or a stack of layers stays in register.

**The geometric center, not a center pixel** (my call, accepted with the recommendation). The
request said "the center pixel of that box". A box of even width or height has no center pixel,
and choosing one moves the pivot half a pixel: a drawing that fills a 64×64 canvas would then
lose a column off the canvas on a quarter turn. The center of the box itself, `x + w/2`, is what
a selection uses, and it makes art that spans the canvas turn about the canvas center exactly as
before.

**What follows.**

- **Empty layer or frame:** the canvas center, as before. (Superseded 2026-12-07 by ADR 0079:
  no draft opens there at all.)
- **Frame scope** takes the box around every lifted layer, hidden ones included (they turn too).
  Live layers are not lifted (ADR 0064) and do not count.
- **Pixels parked off the canvas count.** The box is taken over the storage, since those pixels
  turn with the rest. The pivot can therefore sit off-center of what is visible, or off the
  canvas.
- **A box of odd × even size** has its center between two pixels on one axis only, so a quarter
  turn lands half a pixel to one side. It stays lossless and four quarter turns are the
  identity. A selection of that shape always behaved this way.
- **Keep live** (ADR 0064) folds the draft's pivot into the layer's Transform. The pivot is a
  whole number of half pixels, which is the unit the Transform stores, so nothing is rounded.
- **The handle's arm** is half the box's width, with a minimum raised from 28 to 56 screen
  pixels (the Shape handle's minimum). On a small drawing the old minimum gave a coarse aim and
  put the knob's grab circle over the middle of the draft, where drag-to-move starts. This
  also applies to small selections.
- **The single verbs and the batch verbs no longer agree byte for byte** on a frame whose
  content does not span the canvas. ADRs 0031 and 0033 pinned that identity; the tests now pin
  it for content that spans the canvas, and pin the canvas center for the batch otherwise.

**Resize.** The Resize tool's Scale draft is the Rotate draft's twin and had the same default,
so after the Rotate change the two tools disagreed. The user asked for Resize to follow, and
chose:

- **The anchor is the center of the drawing**, the same point Rotate uses. "Bottom center" (a
  character keeps its feet on the ground) and "top-left" were offered and declined.
- It applies to **the Scale draft, the ½× and 2× buttons and Repeat together**.

Everything under "What follows" holds for it, with these differences. There is no batch Scale
verb, so nothing keeps the canvas center except an empty target. The dashed outline and the
knob are drawn from the content's box, so they hug the drawing; that box is not clamped to the
canvas (the rotate handle reads only an arm length from its box, the outline is drawn from all
four edges). The knob stays on the outline's corner with no minimum distance: on a very small
drawing its grab circle covers the drawing, and a drag-to-move starts anywhere else on the
canvas. Doubling and then halving a drawing brings it back to the same pixels.

**Journal.** Old journals hold `RotateDraftBegin`, `RotateDraftBeginFrame`, `RotateLayer`,
`RotateFrame` and `Repeat()` lines, and the `Scale*` ones of the Resize tool, and a replay runs
them through today's engine. A rotation or a scale of off-center art with no selection now
replays to a different place. Both changes ride one epoch: 8 had not shipped when Resize
followed. Per ADR 0015 the engine keeps
one behavior and the journal header moves to `#mkpxj 8`; a replay of an older journal carries
the usual badge. Keeping the old pivot for old lines behind a new verb or argument was
considered and not done, for ADR 0015's reason: two code paths forever, to stay faithful to the
behavior being replaced.

**Costs accepted.**

- **"Rotate around the canvas" needs Select all first.** Drawing one corner ornament and turning
  it 90° to get the next corner no longer works on a bare layer.
- **Repeat recomputes the pivot from each target.** The same angle repeated on the frames of a
  walk cycle, or on a body layer and an arm layer, uses each one's own center. A
  "Pivot: Content | Canvas" option would cover this and the point above; it was offered and not
  asked for.
- **A stray pixel moves the pivot**, including one too faint to see.

**Not done.**

- **A layer that already has a Transform effect** shows its content somewhere other than where
  its pixels are. The handle sits on the pixels' center, not on where the content is shown.
  Before this change it sat on the canvas center, which was no closer.

**Not verified.** On a device; a tablet or landscape; a layer with effects; a drawing whose box
reaches off the canvas, under the Scale outline.
