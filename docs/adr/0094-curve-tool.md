# The Curve tool: a tap adds, a drag moves

**Decided and implemented 2026-12-16** (user request; two interactive mockups, each answered by the
user). Engine: `crates/engine/src/session/curve.rs`, the curve rasterizers in `raster.rs`, the verbs
`CurveStamp` / `CurveDraft` / `CurveDraftCancel`. Shell: `app/lib/editor/curve_shape.dart` (geometry),
`editor_page.curve.dart` (the Draft and its gestures), `CurveDraftPainter` in `widgets/painters.dart`.

**Why.** A Bézier curve is usually steered by control points that float away from it. On a phone those
land under the finger or off the screen. Here the artist grabs the curve itself.

**What.** The tool draws a curve through any number of points, open or closed, as a line of the current
Width. The curve is a Draft, with the Commit pill. One rule covers the canvas:

| Where | Tap | Drag |
|---|---|---|
| Empty canvas | adds the next point | moves the whole curve |
| The curve | adds a point there | pulls that stretch |
| A point | selects it: the Point pill | moves it |
| The green start | closes the loop | moves it; dropped on the other end, it closes the loop |

## User decisions

- **Pull leads.** A drag places both ends, as with the Line tool, then any part of the curve is
  pulled. Declined as the lead: control arms, tapped points alone, a freehand sketch.
- **Arms is a chip that starts off.** It shows the Bézier control points for exact directions.
- **Its own tile**, next to Line, not a mode of Line. **Visible** on a fresh install.
- **No single/multi switch.** A single curve grows by a tap. The cost, named and accepted: a stray tap
  adds a point. Undo removes it.
- **Points are added by a tap.** Declined: pressing and carrying the new point, as in Poly (a drag on
  empty canvas could then not move the curve); a + knob pulled out of the end.
- **A tap on the curve adds a point there.** Offered for Poly (ADR 0078) and not picked; picked here,
  because detail in the middle of a curve otherwise means starting over.
- **Corners from the start**, on the **Point pill** (top-right) with delete.
- **Three ways to close:** a tap on the green start (from three points), one end dropped on the other,
  and the **Loop** chip (from two points), which also opens the loop again.
- **Undo steps back inside the Draft**, one change at a time. The first one ends it. No Redo, Repeat or
  History list until the Draft ends, as in Poly.
- **Left out:** a sketched start, and a filled curve (the Fill tool does it).

## How it behaves

- A new point is smooth, with arms worked out from its neighbors: evenly spaced points come out as a
  circle. Pulling a stretch sets the arms at both its ends; the stretches beside it adjust to keep the
  joins smooth. A corner's two arms are independent.
- Moving an end of a single curve turns and stretches the bend with it. In a longer curve a moved point
  carries its arms along.
- With Arms on, a longer curve shows the arms of one point, the one touched last.
- Constrain holds a new or dragged end around the point it is joined to, and every other drag along its
  travel, pulls included: Straight, on the middle of a level line, makes an even arch.
- Color, Width and AA are read live while the Draft is open. Mirror, Wrap and the selection apply as to
  a Line, and so does the rest of ADR 0011: a change of tool, frame, layer or document drops the Draft.

## The engine

- **The shell owns the curve; the engine gets a finished chain.** `CurveStamp(x,y,…)` is the first point,
  then two control points and an end per stretch, in sixteenths of a pixel: one undo step, one Journal
  line, no Draft needed before it. The preview verbs are never journaled (the shape of ADR 0039, 0059).
  The verbs are new, so the Journal epoch does not move; an older app skips the line.
- **Each pixel is covered once**, so a translucent curve does not deepen where it crosses itself.
- **Width 1 stays one pixel thin:** a pixel that only turns a corner between two diagonal neighbors is
  left out. What remains still holds a fill, at every width.
- The line is the round stamp of the Width (ADR 0036) swept along the curve: a square one would make
  its thickness vary with its direction.
- **AA** is the distance to the curve, not the sixteen-by-sixteen sampling of ADR 0008, which would cost
  a full sweep of the pixels for every short piece. An even Width leans toward +x/+y either way.
- Plain f64 arithmetic in a fixed order, no libm: the same pixels on every platform.
- At most 256 stretches; the shell stops at 200 points. Points reach one canvas past an edge, arms two.

## The Line tool is round too

**User decision, 2026-12-16**, the same day: the Line tool swept a square brush, so a line was up to 1.4
times as thick on a diagonal as on the axes, and square-ended. It now sweeps the round stamp, like the
Curve (`raster::round_line`, `round_line_aa`).

- Width 1 without AA is the same line as before, pixel for pixel. Every other line changes.
- **Old Journals replay differently**, accepted by the user. The Journal epoch is 13 (ADR 0015).
- Shape outlines are not the Line tool and keep the square brush and their sharp corners.
- A Live Line layer takes the new look the next time it is redrawn from its settings.
- Each pixel is now painted once. The square sweep painted most pixels of a wide line several times, so
  a translucent one came out darker than its color.

## Mine, not asked

- **Repeat and Echo take a committed curve**, as they take a Line.
- **Shift+C** selects the tool. Shift+L, its neighbor, is Levels.
- On an install that has saved its toolbar order the new tile is last, the rule for every new tool.
- The help band says what the curve can do next: before the first point, while it is short, once it can
  close, and as a loop.
- Dropping the last point with the trash button is allowed down to two points.
- **Over a Live layer** a fresh curve goes on a new layer above (ADR 0073). Keeping a curve live came
  the next day: ADR 0095.
- The seven translations were not reviewed by a second reader.

**Amended 2026-12-24 (user decision):** the Slow chip is on the Curve row, last, and gears every
drag of a curve that is there. The rule of this ADR stands: a tap adds, a drag moves. See ADR 0020.

**Tests.** `session/curve.rs`, `app/test/curve_shape_test.dart`,
`app/test_engine/editor_curve_tool_test.dart`.
