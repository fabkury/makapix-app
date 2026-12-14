# A Transform effect is edited on the canvas, as a box around the content

**Decided and implemented 2026-12-14** (user request, after a review of three ways to do it the
same day). The user's decisions: edit the Transform on the canvas as one box, and drive it from
the shell. Every other rule below is *mine*, taken without a question round, and is listed under
"Mine, to confirm". Shell: `app/lib/editor/editor_page.tfbox.dart` (the box), `TfEdit` and
`TfHandles` in `live/effect_model.dart` (its geometry), `TransformBoxPainter` in
`widgets/painters.dart`, the Edit button and Add in `editor_page.live.dart`. Engine: one
read-only getter, `Session::layer_bounds` (`mkpx_layer_bounds`). No new verb, no `.mkpx` change,
no journal epoch. Amends ADR 0064 and ADR 0072. Effects are still behind the build switch.

**Why.** A Transform's scale, angle, skew and flips were set by sliders in the Effects sheet,
which covers the lower canvas while they move: the same blind placement the Gradient overlay
had before ADR 0075. Its pivot could not be set at all, and cleanEdge only by keeping a Rotate
or Resize Draft live. The user asked for the Gradient overlay's flow: leave the sheet, shape
the Effect by hand with the result in view, come back.

**Declined.**

- **Opening the Rotate and Resize Drafts from the sheet.** Two Drafts for one Effect, one
  setting per trip. A Draft composes with the Transform instead of editing its numbers, so
  under a skew or an uneven scale the settings are worked back out of a matrix. And on a Shape
  layer those Drafts change the figure, not the Effect (ADR 0072).
- **A Transform tool in the tool grid** (free transform for every layer, with the Effect's
  edit as a Draft of it). The best result and by far the largest cost; it overlaps Rotate and
  Resize. The box's geometry is written so such a tool could reuse it.

**What.**

- **Edit, in a Transform's settings, opens the box.** The sheet closes, the layer becomes the
  active one, and the layer's content is framed where the Transform shows it: turned, mirrored,
  or a parallelogram under a skew.
- **Each handle changes one setting.**
  - A **corner** (square) scales, about the pivot. With Lock on, both axes by one factor; with
    it off each axis follows the finger, and the middle of each **side** gets a handle that
    stretches one axis. A finger dragged past the pivot gives the smallest scale, not a mirror
    image: the flips do that.
  - The **knob** (round, on an arm from the pivot) turns. A dragged angle lands on whole
    degrees, so the quarter turns, which the engine resamples exactly, can be reached by hand.
    A tap on its degree chip types an angle, with one decimal.
  - The **cross** (amber) is the pivot. Dragging it moves the pivot and leaves the picture
    where it is: the offset takes up the difference.
  - A drag **anywhere else** moves the content, by whole pixels.
- **The tool row is the box's** while it is open: Flip H, Flip V, Lock, the scale as a number
  to tap and type, and cleanEdge. A Shape, Line or Gradient layer has no Lock and no cleanEdge:
  it takes one scale (ADR 0072) and is drawn afresh.
- **Commit writes the Effect** as one undo step (one `SetEffect`, named as an Effects change in
  the History list); nothing when nothing changed. **Cancel** leaves it as it was. Both go back
  to the Effects sheet, open on that Transform.
- **The sheet keeps its sliders**, for exact numbers and for the skew.
- **The help band** shows a control tip for the box (`helpTransformBox`, ADR 0056).

**How it is driven (the user's second decision).** The engine holds no Draft. While the box is
open the canvas shows the engine's Effect preview (`PreviewEffect`, display only, never
journaled), and Commit is the `SetEffect` the sheet's sliders send. A Replay sees one Effects
change. What a Draft gets from the engine, the shell does:

- The box counts as the open Draft (`_hasAnyDraft`): the Commit pill shows, the Frame pill
  hides, and a tool pick, a layer or frame change, Undo and Redo let go of it. Those do not
  reopen the sheet (the artist went somewhere else), as for a Gradient overlay under edit.
- The engine drops an Effect preview when any other verb runs (a color pick, a layer's eye).
  `_send` marks the box stale and `_present` shows the preview again before it reads the
  display.
- After every state refresh the box checks that its Effect is still the one it opened: same
  layer, still active and unlocked, same place in the list, same spec, switched on. If not, it
  goes away and writes nothing.
- A second finger's pinch ends the handle drag and keeps the settings. Esc mid-drag puts back
  what the drag began with.

**Mine, to confirm.**

- **A new Transform opens as the box as soon as it is added**, as a new Gradient overlay opens
  on the canvas (ADR 0075). It is added first, so canceling the box leaves it in the list,
  changing nothing.
- **A drag of the body writes the Transform's offset.** ADR 0072 says where a layer sits has
  one answer, the Move tool, and took the offset sliders away. But it also says a rotate or
  resize Draft that was dragged and then kept live puts its move in the offset; the box follows
  that. Moving the layer's pixels instead would be a second undo step that Cancel could not
  take back. The picture is the same either way; the difference shows only if the Transform is
  later removed or switched off.
- **The skew has no handle.** The box shows it; the sheet's sliders set it.
- **Lock is the Resize tool's own setting** (`_resizeLockRatio`, remembered with it): one
  chip, one meaning, no new stored setting.
- **The box frames the layer's stored pixels.** On a Shape or Line layer that is the figure as
  made, sent through the Transform as geometry; the corners can sit a pixel off the figure the
  engine draws afresh. An empty layer, and one that fills the canvas and the gutter (a Gradient
  layer), is framed by the canvas.
- **Edit is off while the Effect is switched off**: the preview would show nothing.

**The engine getter.** The review said the box needs no engine change. It needs one: the shell
had no way to know where a layer's content is. `mkpx_layer_bounds(frame, layer)` gives the box
of a layer's own pixels in canvas pixels, the gutter included. Read-only: no verb, no state.

**Consequences.**

- A Transform is shaped by hand with the result in view, in one place, in one undo step.
- The pivot and cleanEdge can be set for the first time.
- The numbers stay the artist's own: nothing is worked back out of a matrix.
- The pivot sits on half pixels and the offset on whole ones, so moving the pivot under a turn
  or a scale can shift the picture by up to half a pixel. The drag is worked out from where it
  began, so the shift does not add up.
- An offset can be made in the box that the sheet cannot show or reset (as ADR 0072 accepted
  for a kept Draft); dragging the content back does it, and so does the sheet's Reset.

**Not done.**

- No Constrain on the knob (whole degrees and typing instead), no keyboard nudge of the box.
- A Transform listed after other Effects: the box frames the content, not the Outline or the
  Drop shadow around it.
- Frame scope: one layer's Transform at a time.

**Not verified.** On a device before this was written; a tablet or landscape; handles on a
very small drawing (the nearest handle within reach takes the drag); figures made with Mirror
or Wrap. Tests: `app/test/live_effect_model_test.dart` (the geometry),
`app/test_engine/editor_live_layers_test.dart` (the real editor: open on Add, a body drag, a
flip, a typed scale, Commit, Cancel, a tool pick), `editor_live_sweep_test.dart` (the box's
row in eight languages), one engine test for the getter. The corner, side, knob and pivot
gestures are tested as geometry only, not as touches. The control tip's seven translations are
mine and were not reviewed by a second agent per language, which ADR 0056 asks for; they pass
the two-line fit test.
