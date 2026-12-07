# Live layers and Effects: a Draft that is allowed to stay

**Decided 2026-12-04, not yet implemented** (every choice below is the user's, from a brainstorm
and a design interview of 42 questions; engineering assumptions are marked as such). Vocabulary:
`CONTEXT.md` (Live layer, Pixel layer, Effect, Rasterize, Apply effects, Keep live). Slice plan
and per-Effect settings: `docs/live-layers/DESIGN.md`. File format: ADR 0065.

**Why.** Everything the editor draws becomes pixels the moment it is committed. A shape cannot be
resized afterward, typed words cannot be corrected, and an outline or a shadow is redrawn by hand
whenever the art under it changes. Desktop editors solve this with editable layer kinds plus
attached effects (Photoshop shape and type layers with layer styles, GIMP 3 layer effects,
Pixelorama layer effects); no phone pixel-art editor does. The editor already has the parametric
half: a Draft is a live object that dies on commit. This decision lets some Drafts stay.

**What.** Two things, on two axes:

- A **Live layer** holds one re-editable thing instead of painted pixels. Kinds: **Shape, Line,
  Text, Emoji**. Every other layer is a **Pixel layer**.
- An **Effect** is a look attached to any layer, Live or Pixel, redrawn from the layer's content
  as it changes: **Outline, Drop shadow, Color overlay, Gradient overlay, Transform** (move,
  scale, rotate, flip, skew), **HSV, Levels, Brightness/Contrast, Invert, Palettize**.

**Decisions, and why:**

- **Effects attach to any layer**, not only to Live layers (the first idea). A live outline around
  hand-drawn pixels is where pixel art gets most of the value.
- **Keep live is a third choice on the Commit pill**, beside cancel and commit (the user's own
  design, over a row-1 chip, an Add-layer menu, and always-Live). On a shape, line, text, or emoji
  Draft it makes a Live layer just above the active layer. On a rotate, scale, HSV, Levels,
  Brightness/Contrast, or gradient Draft it adds an Effect to the active layer (a gradient Draft
  becomes a Gradient overlay). Plain commit is unchanged, so ADR 0039's "text becomes pixels on
  commit" still holds for it; this ADR amends 0039 and 0059 only by adding the second outcome.
- **The Active target does not move after Keep live** (ADR 0013), so the artist can keep making
  shapes, each on its own Live layer. *Changed 2026-12-07 by ADR 0073: the new layer becomes
  the active one, and a Draft drawn fresh over a Live layer makes a new layer instead of
  editing it.*
- **No Keep live while a selection exists, on the Effect-making Drafts.** Those Drafts act inside
  the selection; an Effect covers the whole layer; the button is absent so the result never
  differs from what the Draft showed.
- **A Live layer is reopened by its own tool.** With a Live layer active, picking the matching
  tool shows it as a Draft with its handles and the Commit pill saves back to the same layer; the
  layer sheet's Edit button picks the tool. Auto-switching the tool on activation was declined.
- **Operations that would paint on a Live layer are refused with a message**, never silently
  (the best-known confusion in Photoshop). The same now holds for a locked layer, whose strokes
  and figure commits were silent until this decision.
- **Move works on a Live layer**, alone or in a Move group: nothing is lost by shifting it.
- **A lock freezes the look**: a locked layer's Effects and a locked Live layer's settings cannot
  change.
- **Merge down, Merge visible, and Flatten merge everything into pixels**, look unchanged, no
  message (the ADR 0038 rule that the result is what the frame shows).
- **Sets skip Live layers and say how many**: the Eraser in Frame scope (ADR 0043) and the Layers
  page content batches (flip, rotate, invert, clear) act on the Pixel members only.
- **Rasterize and Apply effects use the tap-again confirm** (ADR 0022) and are one undo step.
  Merge stays unguarded; the user accepted the asymmetry.
- **The Effect list is free**: ordered by the artist, the same Effect may repeat (a dark inner
  outline plus a white outer one), each can be switched off, **16 per layer**. Fixed slots were
  declined.
- **One Transform per layer.** A later Keep live on a rotate or scale Draft folds into the
  existing Transform, so content is resampled once. Its place in the list still decides whether
  an Outline is drawn before or after it.
- **Effects update during the stroke**, not on release.
- **Palettize follows a palette chosen in the Effect**, including later edits to that palette
  (the palette swap). This reverses the deferred recolor-on-edit of ADR 0061 for layers that
  carry the Effect, and only for them. The active palette is not followed.
- **Overlays tint only the layer's own pixels**, in proportion to their opacity, on Live and
  Pixel layers alike.
- **A Shape or Line layer remembers the Mirror and Wrap settings it was made with.**
- **Everything that produces a picture matches the canvas**: exports, the Club picture, replay.
  There is no "include effects" switch.
- **Reuse across frames is by copying**, since a layer belongs to one frame: Copy and Paste
  effects, paste and clear over a Layers page selection, and Duplicate layer, Duplicate frame,
  and Copy to other frames carry Effects along.
- **Keep live joins Repeat and the Echo strip**, for both outcomes. Per the Repeat doctrine each
  addition gets its own ADR and a journal epoch when the slice lands.
- **Badges**: a kind symbol on a Live layer and an "fx" mark on a layer with Effects, on the layer
  strip and the Layers page. New Live layers are named by kind; a Text layer takes its first
  words until renamed.
- **Effects are managed in a sheet over the live canvas**, opened from the layer sheet.

**Engineering assumptions (mine, not asked).** Effect results are cached per layer and billed
against the document budget; the Android allocator wall (`docs/memlab/REPORT.md`) applies. An
Effect reaching past the canvas edge is clipped there. A settings drag is one undo step. Every
new verb is named in `history_op`, visible in replay, and added to the fuzz alphabet. Rotation
and skew go through `util::det_*`.

**Declined, or left out of this job.** Solid fill and Gradient layers (a Gradient overlay Effect
covers the second; reversed for the Gradient layer on 2026-12-07, ADR 0074: an overlay shows
nothing on an empty layer, and a gradient Draft kept live is now a Gradient layer). Adjustment layers that change everything beneath them. Clone and Placed
image layers. Masking, clipping, and alpha lock (ADR 0033 stands). Perspective. A Live layer that
spans frames. Blur-based effects (soft shadow, glow, bevel): not pixel art. Styles on Live layers
only. Same-name-across-frames paste. Effects frozen at stroke end. Editable Effects on a locked
layer.

**Delivery.** Slices land on `main` hidden behind a build switch, Effects first, and launch as
one release. UI strings ship in all eight languages, each independently reviewed.
