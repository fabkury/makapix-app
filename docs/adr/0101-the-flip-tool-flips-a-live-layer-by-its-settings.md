# The Flip tool flips a Live layer by its settings

**Decided and implemented 2026-12-24** (user request, after a pros, costs and risks review the same
day; three answers to its four questions). Engine: `Live::flipped`, `ShapeSpec::flipped`,
`GradientLive::flipped`, `CurveLive::flipped`, `mirrored_axis` in `crates/engine/src/live.rs`;
`flip_layer` and `flip_frame` in `session/canvas.rs`. Shell: nothing but the journal epoch. Journal
epoch 15. No new verb, no `.mkpx` change. Amends ADR 0064, 0072, 0074 and 0095. Live layers are
still behind the build switch.

**Why.** Move, the Rotate tool and the Resize tool work on a Live layer's settings, so the layer
stays Live (ADR 0072, 0074, 0095). The Flip tool did not: `FlipH` and `FlipV` were refused there as
paint is, and a Frame-scope flip mirrored the Pixel layers and left the Live ones where they were.
The user's rule: a flip of a Live layer mirrors its control points, and two flips of the same kind
give back the state it had, as follows from what a flip and a Live layer are.

**What.**

- **Flip H and Flip V on a Shape, Line, Gradient or Curve layer mirror its points**, and the layer
  is drawn afresh from them. One undo step. Repeat and Echo flip again; the History row reads Flip.
- **Two flips of the same kind give back the same settings, digit for digit**, and so the same
  pixels. Points stay whole pixels (a curve's stay where they were between pixels, mirrored).

## User decisions

- **Layer scope flips about the layer's own center**, not the canvas center. A figure's corners, a
  line's ends and a gradient's endpoints change sides; the layer stays where it is. Declined: the
  canvas center, which is what the Flip tool does to a Pixel layer with nothing selected.
- **Text and Emoji layers are refused**, with the message that names the kind. They hold a bitmap the
  shell made and have no points. Declined for now: a flip kept in a Transform effect.
- **Layer scope and Frame scope**, no further. The batch flips of the Layers and Frames pages still
  skip Live layers and say how many; Flip canvas still rasterizes them and says so (ADR 0064).

## Mine, to confirm

- **Frame scope flips a Live layer across the canvas**, as it does the pixels of the other layers,
  so the frame stays one picture. About its own center the layer would be left out of place.
- **Under Frame scope the Mirror axis a figure or curve was made with goes across too.** A flip
  sends an upright axis to an upright axis, so the copies land where a mirror image has them. Under
  Layer scope the axis stays and the copies are made again from the flipped original: each of them
  flips where it is. (A turn cannot move an axis; there the user chose to redraw the copies, ADR
  0072.)
- **Effects stay as they are**, as they do when a Pixel layer is flipped: a Shadow keeps its
  direction, a Transform its pivot and angle.
- **A curve's own center** is the middle of the box around it as drawn, taken to the nearest pixel
  center or pixel edge. A middle exactly between two goes toward the side the curve starts on; that
  side flips with the curve, so the next flip finds the same axis. A curve whose every point is on
  the axis does not change.
- **A selection, a lock or a hidden layer refuse** as they do for Rotate and Resize (a selection on
  a Live layer is pixels).
- **A Text or Emoji layer in a Frame-scope flip is left as it is**, and counted in the message, as
  before.

## What follows

- **The redrawn layer is not always the mirror image, pixel for pixel.** Measured on 33 cases:
  exact for upright rectangles, most ellipses, lines and curves of width 1 or 3, linear and radial
  gradients. Off by a pixel for lines and curves of an even width (a stamp of even width leans
  toward +x and +y, ADR 0036, and the redrawn line leans the same way), for triangles and some
  ellipses whose rasterizer is not symmetric. A **Conical gradient keeps sweeping the same way
  round** (ADR 0074). Each of these still flips back exactly. Making them true mirrors needs a
  stored flag, which is a file-format change; not done.
- **A Rectangle or Ellipse only changes the sign of its angle.** It is its own mirror image turned
  the other way. `ShapeSpec::transformed` rewrites a quarter turn to angle 0, which would not flip
  back, so the flip does not go through that rule: a rectangle at 90° reads 270° after one flip
  and 90° after two.
- **A Triangle flipped top to bottom is stored turned half way round with its apex mirrored**, as a
  Transform's flip stores it; the Rotate handle reads 180°.
- **Settings past the range a spec holds are left alone** instead of clamped, so no flip can fail to
  flip back.
- A flip of a figure that is its own mirror image (an upright rectangle) still records a step,
  because its corners changed sides.

**Journal.** `FlipH`, `FlipV` and their `Repeat()` on such a layer were refused and now act;
`FlipFrameH` and `FlipFrameV` left it in place and now take it along. Only builds with Live layers
switched on ever recorded such a journal. Per ADR 0015 the engine keeps one behavior and the header
moves to `#mkpxj 15`.

**Not verified.** On a device, at the time of writing. The full Dart suite and `test_engine` were
skipped at the user's request; the engine suite ran.

**Tests.** `live.rs` (`two_flips_give_back_the_same_settings`,
`a_flip_across_the_canvas_takes_the_mirror_axis_along`); `session/live.rs` (the four
`flip` tests at the end).
