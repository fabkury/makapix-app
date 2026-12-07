# A Shape or Line layer is rotated, resized and transformed by its settings, not its pixels

**Decided and implemented 2026-12-07** (user request, after a pros/cons review and one question
round the same day). Engine: `ShapeSpec::transformed`, `turned`, `resized` in
`crates/engine/src/live.rs`; `Layer::folded`, `build_look`, `rasterize` in `document.rs`;
`fx::apply_but`; `LiveDraft` on `RotateDraft` and `ScaleDraft` (`session.rs`) and
`live_draft_target` / `live_draft_show` / `live_draft_commit` in `session/canvas.rs`. Shell:
`_canKeepLive`, `_fxEditor` and the Effects sheet's Add in `app/lib/editor/editor_page.live.dart`;
`fxDefault(pivot2:)` and `fxTransformFitsFigure` in `live/effect_model.dart`. Journal epoch 9. No
new verb, no `.mkpx` change. Amends ADR 0064. Live layers are still behind the build switch.

**Why.** A Shape layer holds a figure's settings and the engine draws its pixels from them. Two
things ignored that. A Transform effect resampled the drawn pixels by nearest neighbor, which
breaks a 1-pixel line into runs and gaps (the user's report: a triangle turned by a Transform
came out jagged and discontinuous). And the Rotate and Resize tools were refused on a Live
layer, because their Drafts repaint pixels.

**What.**

- **A Transform effect on a Shape or Line layer goes into the figure's settings when the layer
  is drawn.** The center moves, the corners turn and scale about the pivot, the angle is added,
  and the figure is drawn afresh from the result: as crisp as one made at that place and
  angle. The Effect stays in the list and the layer's own settings are untouched, so switching
  the Transform off or removing it gives the figure back as made.
- **The Rotate tool on a Shape layer changes the figure's own angle.** The Angle Draft opens on
  the angle the figure already has (a triangle made at 20° opens at 20°), turns it about the
  figure's center, and Commit writes the settings back as one undo step. The 90° and 180°
  buttons add to the angle. A Line has no angle of its own: its Draft opens at 0 and its two
  ends turn about their midpoint.
- **The Resize tool on a Shape layer changes the figure's corners** about its center. Its X and
  Y factors stretch the figure's own width and height, so a turned rectangle stays a rectangle.
- Both tools are still refused on a locked layer, and with a selection (a selection on a Live
  layer is pixels). Text and Emoji layers are unchanged: they are bitmaps, there is nothing
  to draw afresh, and both tools are refused there as before.

**User decisions (2026-12-07).**

- **The line width stays as set** when a Transform or the Resize tool scales a figure. A
  1-pixel outline is 1 pixel at any scale; the width is changed in the Shape tool. Declined:
  scaling the width with the figure, which is what resampled pixels did.
- **A figure made with Mirror or Wrap is mirrored again after it turns.** The original turns
  and its copies are redrawn from it, so they turn the opposite way, exactly as if the angle
  had been changed in the Shape tool with Mirror on. Declined: falling back to resampled
  pixels for those figures, so that the whole picture turns as one.
- **Skew and uneven scale are not offered on a Shape or Line layer.** The Effects sheet shows
  one Scale, the angle and the flips there.
- **The Transform has no Offset X and Offset Y sliders, on any layer** (a second request the
  same day). Moving the layer shows the same thing and carries the pivot along, so where a
  layer sits has one answer: the Move tool. The offset stays in the Effect: a rotate or
  resize Draft that was dragged and then kept live puts its move there, and so does a second
  Keep live whose pivot differs. Accepted: such an offset can no longer be typed or set to 0
  in the sheet; moving the layer back does it.
- **The Resize tool is included**, not only Rotate.

**What follows.**

- **A Transform a figure cannot take is resampled as before, whole.** A skew, or different
  scales on X and Y, cannot be drawn by the Shape tool (a skewed rectangle is not a
  rectangle). One can still arrive by Paste effects, Repeat, or a drawing saved by an earlier
  beta. The sheet then shows every setting, so the skew can be taken out. I told the user the
  foldable part of such a Transform would stay crisp; it does not, because splitting one
  matrix into a drawn part and a resampled part still resamples the figure.
- **The other Effects are laid on the figure as drawn.** An Outline listed before the
  Transform used to be rotated with the pixels; now it is drawn around the turned figure. A
  Gradient overlay listed before it no longer turns with the figure. Place in the list still
  orders the other Effects among themselves.
- **Rasterize spends the Transform.** The pixels become the figure as shown and the Transform
  leaves the list, since resampling those pixels by it would show something else. Apply
  effects and the merges bake the same look. One undo step, as before.
- **Corners are whole pixels**, as the Shape tool's are. A figure turned about a pivot that is
  not its center can sit up to half a pixel from where resampled pixels would, and its size
  can change by a pixel as it turns. Repeated turns with the Rotate tool round each time.
- **A figure's cover scales, not the distance between its corner pixels**: a box 4 wide
  doubled is 8 wide, and halves back to the same pixels.
- **A Rectangle or Ellipse that ends on a quarter turn is stored with angle 0** and its
  corners swapped. The picture is the same, and the axis-aligned rasterizers are exact where
  the rotated one, given an angle rounded to a milliradian, drops edge pixels. Reopened, such
  a figure reads 0°, not 90°.
- **Keep live on a Rotate or Resize Draft of a Shape layer is its Commit**: the button is not
  shown, and the verb commits. No Transform is added.
- **A new Transform on a Shape or Line layer pivots on the figure's center**, not the canvas
  center, so a turn in the sheet matches a turn with the tool.
- **Repeat** of a rotation or a resize on a Shape layer turns or resizes the figure again by
  the same amount.
- **Frame scope and the batch verbs still skip Live layers** and say how many (ADR 0064).

**Journal.** `RotateDraftBegin`, `RotateLayer`, `ScaleDraftBegin`, `ScaleLayer` and their
`Repeat()` on a Shape or Line layer were refused and now act, and a Transform there draws
differently. Only builds with Live layers switched on ever recorded such a journal. Per ADR
0015 the engine keeps one behavior and the header moves to `#mkpxj 9`.

**Not done.**

- The rotate handle and the resize outline sit on the figure as made. On a layer that also
  has a Transform they are not where the figure is shown (the same gap ADR 0070 left).
  Closed the same day by ADR 0076: the handles sit on the layer as shown.
- The resize outline is the upright box around the figure's two corners; for a turned figure
  it is only a guide, since the factors stretch the figure's own sides.
- A Transform's angle in the sheet is whole degrees, 0 to 359, as before.

**Not verified.** On a device (the build installed 2026-12-07 is for that); figures made
with Mirror or Wrap under the Rotate tool; anti-aliased figures; a tablet or landscape.
