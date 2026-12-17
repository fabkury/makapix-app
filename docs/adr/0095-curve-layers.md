# Curve layers: a curve kept live holds its control points

**Decided and implemented 2026-12-17** (user request: the Live layer of the Curve tool, made with Keep
live on a Curve Draft; a Transform must act on the control points, never on the pixels). Engine:
`CurveLive` in `crates/engine/src/live.rs`, `CurveKeepLive` in `session/curve.rs`,
`raster::curve` / `curve_aa` with a window. Shell: `_openCurve`, `_commitCurve(live:)`, `_curveVia`
(`editor_page.curve.dart`, `editor_page.live.dart`), `CurveShape.kept` / `mapped`
(`curve_shape.dart`). A new layer kind in `.mkpx` v11. No journal epoch. Live layers are still
behind the build switch. Closes the "No Live layer" note of ADR 0094.

**What.**

- **Keep live** on a Curve Draft makes a **Curve layer** just above the active layer, which becomes
  the active one. It holds the points, their arms and corners, whether it is a loop, and the
  color, Width, AA, Mirror and Wrap it was drawn with.
- **Picking the Curve tool on it, or Edit on its sheet, opens it again** as the Draft it was, and
  Commit writes it back (ADR 0073). Arms that were worked out from the neighbors still are.
- **Move, the Rotate tool, the Resize tool and a Transform effect move the control points**, and
  the curve is drawn afresh at its Width.
- **The handles sit on the layer as shown** (ADR 0076): under a Transform the points are drawn and
  touched where the picture is, and a drag is read back through it.
- Paint on it is refused with its kind. Rasterize, Effects, Repeat and Echo work as on any Live layer.

## User decision

- **A Transform acts on the control points**, so that the curve stays as crisp as one drawn there.

## What follows from it

- **Every Transform is taken, skew and uneven scale included.** A cubic Bézier goes exactly where its
  control points go under any of them, so a curve is never resampled, unlike a figure (ADR 0072).
  The Effects sheet and the Transform box therefore offer a Curve layer the full set (two scales,
  Lock, both skews), without cleanEdge.
- **A stretch or a skew pins the arms.** Worked out afresh from the moved points they would come
  out different, and the curve would change shape. After a turn, a flip or an even scale they come
  out the same, so they stay automatic. This matters only to the Resize tool, which writes the layer;
  a Transform effect leaves the settings as made.

## Mine, to confirm

- **The Width stays as set** under a scale: the rule the user chose for figures (ADR 0072).
- **Mirrored and wrapped copies are made again from the turned curve**, as for figures.
- **The pivot is the middle of the curve as drawn**, control points left out, moved by up to half a
  pixel so that quarter turns keep whole pixels whole. Four of them give back the same curve, digit
  for digit. After a free turn the middle of an uneven curve can shift, as on a Pixel layer.
- **Points are kept to a sixteenth of a pixel**, so a turned curve's points can lie between pixels. A
  point that is then dragged lands on a whole one.
- **Undo right after opening a Curve layer closes it** unchanged, as the first Undo of a Curve Draft does.
- At the layer cap Keep live is refused and the Draft stays open.

## The engine

- The spec is `curve,NODES,#color,width,aa|crisp,sym,ax,ay,wrap,x,y,…`: the chain `CurveStamp` takes,
  with one digit per point for the shell (automatic, or which arms are set, and a corner). The
  picture does not depend on the digits.
- `CurveKeepLive(NODES, x, y, …)` makes the layer, or writes to the one under `LiveEdit()`. The
  preview is the `CurveDraft` of ADR 0094.
- A control point may lie 32768 px out. A curve far past the canvas draws only what is in view; under
  Wrap, where everything is, no spot is stamped twice. A hostile spec with 256 segments of the full
  length takes seconds, not minutes (the lesson of fuzz FZ-10).
- `frame_detail` gives every layer the engine draws its center (`c2`, half pixels), the pivot of a new
  Transform.

**Consequence.** An earlier beta refuses a file that holds a Curve layer, as with each new kind
(ADR 0065, accepted for the beta).

**Not verified.** On a device, at the time of writing. The seven translations of the one new message
were not reviewed by a second reader.

**Tests.** `live.rs`, `session/curve.rs`; `app/test/curve_shape_test.dart`,
`live_effect_model_test.dart`; `app/test_engine/editor_live_curve_test.dart`.
