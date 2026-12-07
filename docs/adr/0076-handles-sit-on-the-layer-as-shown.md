# A Draft's handles sit on the layer as its Transform shows it

**Decided and implemented 2026-12-07** (user report and one question round the same day; the
three rules under "User decisions" are the user's, the rest is mine). Shell only: `FxTransform`
(`app/lib/editor/live/effect_model.dart`); `_layerTransform`, `_shapeVia`, `_draftVia`,
`_shownShape`, `_madeRaw`, `_madeCell`, `_shownCell`, `_rotShownAngle`
(`app/lib/editor/editor_page.live.dart`); the figure, Angle and Scale gestures in
`editor_page.canvas.dart`; `ResizeHandlePainter(via:)` (`widgets/painters.dart`). No engine
change, no new verb, no `.mkpx` change, no journal epoch. Amends ADR 0072 and closes the gap it
and ADR 0070 left under "Not done". Live layers and Effects are still behind the build switch.

**Why.** A Shape layer with a Transform effect is drawn where the Transform puts the figure
(ADR 0072), but a Draft opened from the layer is kept in the figure's own settings, and its
handles were drawn there. The user's report: a triangle turned 90° by a Transform, reopened in
the Shape tool, showed its handles away from the triangle, and a drag to the right moved the
triangle down. The drag moved the figure right in its own terms, and the Transform turned
that move with everything else.

**User decisions.**

- **The handles follow the picture.** They are drawn where the Transform shows the figure, and
  a drag is read back through the Transform, so what is dragged is what moves. The Transform
  stays in the Effects list and the figure's own settings stay exact. Declined: showing the
  figure as made while it is under edit (the picture would jump on the way in and out), and
  spending the Transform into the settings on edit (the Effect would be gone).
- **The angle chip reads the angle as shown**: the figure's own angle plus the Transform's. A
  typed angle is the angle seen, and the figure's own is worked out from it.
- **The Rotate and Resize tools are included**: their handle and outline sit on the layer as
  shown too.

**What.**

- `FxTransform` is the Transform effect's spec as geometry: where a point of the layer is
  shown, the point shown at a place, the same for a vector and for an angle. It mirrors
  `fx::Transform` (quarter turns exact). `foldEnds` is a port of `ShapeSpec::transformed`, so
  the two corner handles frame the very pixels the engine draws, cover scaling included.
- **Shape, Line and Gradient tools, on a layer under edit.** The endpoint handles, the rotate
  handle, the degree chip and the Triangle's apex handle are drawn from the figure as shown.
  A touch is hit-tested against those, then read back to the figure's own coordinates, where
  the gesture code works as before. A whole-figure drag and its Constrain are taken as seen
  and the figure moves by the vector that shows as that. A Line's or gradient's Constrain
  directions are the ones seen.
- **Rotate tool.** The handle sits on the pivot as shown, its arm scales with the Transform,
  and drag-to-move is read back. On a Shape, Line or Gradient layer the Draft's angle is the
  figure's own (ADR 0072), so the handle and chip show it plus the Transform's. On any other
  layer the Draft's angle is a turn of the pixels: it is shown as is, the other way round
  under a Transform that mirrors, because that is the way the picture turns.
- **Resize tool.** The dashed outline is the scaled box as the Transform shows it (turned,
  mirrored, or a parallelogram under a skew), with the knob on its bottom-right corner as
  shown. The factors come from the finger's offset from the center in the layer's own pixels.
- **Scope.** The Transform used is the active layer's first one that is on, as the engine
  picks it; none when it changes nothing. A figure Draft is mapped only while it is the layer
  under edit (`LiveEdit()`): a Draft drawn fresh is not on the layer, and a Gradient overlay
  under edit (ADR 0075) is one of the layer's Effects. An Angle or Scale Draft is mapped in
  layer scope without a selection, on Pixel layers too.

**What follows.**

- A flip mirrors the figure's own turn, as the engine's fold does: under a left-to-right flip,
  dragging the rotate handle clockwise turns the figure's own angle the other way, and the
  picture follows the finger.
- Under a Transform that scales, one pixel of the figure is several on screen, so a handle
  moves in steps of that size.
- A Rectangle or Ellipse on a quarter turn is drawn by the engine with angle 0 and swapped
  corners; the handle and chip still show the angle that adds up (90° for a figure at 0° under
  a 90° Transform).
- The pivot of the Transform does not move when the figure is moved in the Shape tool (only
  the Move tool carries it, ADR 0072). The figure moves where it is dragged; a later change of
  the Transform's angle then turns it about the old center.

**Not done.**

- Frame scope and a selection: the Angle and Scale handles sit on the content as stored
  there, as before. A selection's marquee is not transformed either.
- A Gradient overlay under edit on a layer whose Transform comes after it in the list: its
  handles sit where the overlay is defined, not where the Transform shows it.
- Lock Ratio and a held Shift on a Shape corner work in the figure's own frame, which is the
  right one for a figure the engine redraws; under a skew the box seen is a parallelogram.
- The Rotate tool's 90° and 180° buttons and its Angle slider act on the Draft's own angle.

**Not verified.** On a device; a tablet or landscape; figures made with Mirror or Wrap; the
Rotate and Resize handles on a Pixel layer under a skew. The geometry is unit-tested
(`app/test/live_effect_model_test.dart`, with the engine's own fold cases); the gestures are
not, because they need the engine and the full suite was skipped at the user's request.
