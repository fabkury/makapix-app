# A circle is symmetric at every size

**Decided and implemented 2026-12-26** (a report from the Club artist ThePixelXb, relayed by the
user; a pros, costs and risks review, then a sheet of every circle from 2 to 32 px, today's beside
the proposed, and a second review of the anti-aliased and turned ellipses). Engine:
`ellipse_insets`, `ellipse_filled`, `ellipse_outline`, `is_quarter_turn` and the ellipse branch of
`rotated_shape` in `crates/engine/src/raster.rs`; `ShapeSpec::transformed` in `live.rs`. Shell:
`_turnedCircleBox` in `editor_page.canvas.dart`, and the journal epoch. Journal epoch 16. No new
verb, no `.mkpx` change.

**Why.** The report: with Lock ratio at 1:1 the Shape tool "makes a perfect circle only when the
width and height are the same odd number". Measured on circles of 2 to 64 px:

- The **1 px outline** was lopsided at 44 of the 63 sizes. 12 and 14 px were visibly off-center;
  past 16 px odd sizes broke too. It was traced by sampling angles in floating point, rounding each
  point, and walking the loop one way round, so nothing made the two halves agree.
- A **filled** or **thick** circle of an even size came out **2 px smaller** than the box it was
  dragged in (8 x 8 gave 6 x 6; 2 x 2 drew nothing), and one of an odd size had a lone pixel at each
  pole. It tested pixel centers against a radius measured to the corner pixels' centers, which no
  pixel of an even box's edge rows reaches.
- **Select Oval** used the same fill.

**What.**

- **The hard-edged ellipse along the canvas axes is the midpoint ellipse of its pixel box**, in
  whole numbers (after A. Zingl, 2012). It is worked out once as a list: how far each row starts
  from the left side of the box. The fill is those rows. The 1 px outline is the rim of the fill,
  the pixels with a side on the outside, which is the midpoint curve itself: one pixel wide, joined
  corner to corner, no doubled corner pixels on a circle. A thick outline is the fill less the
  ellipse of the box shrunk by the width on every side, never less than the 1 px outline.
- **So an ellipse is its own mirror image**, left to right and top to bottom, at even sizes as at
  odd ones, and a circle across its diagonals too (a box taller than wide is traced on its side).
  It reaches all four sides of its box, and outline and fill cannot disagree about the shape.
- **A circle turned is the same circle.** A Draft that is a circle (an Ellipse whose own box is
  square) is sent to the engine as its unturned box with no angle, whatever angle the rotate handle
  shows; the Draft keeps its angle and its handles. A Shape layer that holds a circle keeps angle 0
  and a square box when the Rotate tool or a Transform turns it.
- **An ellipse on a quarter turn is the unturned ellipse of its corners**, hard-edged and
  anti-aliased alike. An angle travels in whole milliradians, which cannot say 90 degrees.
- **A turned ellipse's fill and thick outline reach the edge of their corners' pixels**, as the
  anti-aliased ellipse always did. They stopped half a pixel short on every side.

## User decisions

- **Do it**, for the Shape tool's Ellipse and for Select Oval, after seeing the sheet of circles.
- **The anti-aliased ellipse is left as it is.** Measured from 2 to 32 px, filled and outlined, it
  was already exactly the size of its box and symmetric in all three ways.
- **The turned ellipse gets the cheap fixes only** (the three points above that mention a turn).
  Declined for now: storing a turned figure as its unturned box plus an angle, with a new
  rasterizer that guarantees symmetry through the center. The reasons: a turned oval is jagged by
  nature and has no agreed "perfect" form, nobody asked for it, and it would touch the verb, the
  Draft handles, the Live Shape layer and every old journal with a turned figure.

## Mine, not asked

- The algorithm. Two rules of the kind "a pixel is in when its center is within the radius" were
  tried first and dropped: both left doubled corner pixels at some sizes.
- A thick outline as "less the smaller ellipse" (the anti-aliased ellipse's rule, and exact for a
  circle), with the 1 px outline always kept so the ring of a long thin oval does not break at its
  tips.
- What counts as a quarter turn: within 0.6 mrad, which is every quarter turn the wire can say and
  nothing an artist could tell from one.
- A turned circle is recognized in the shell, where the Draft's corners are still exact. Once sent
  they are whole pixels, each rounded on its own, and a turned square box is then a pixel off
  square at most angles: the engine cannot tell a circle from a near-circle there.
- The rectangle's turned rasterizer has the same half-pixel shortfall and was left alone: the
  report and the decision are about ovals.

## What it costs

- **Old journals replay differently** (epoch 16, ADR 0015): a hard-edged circle or oval a few
  pixels different at its rim, a filled even-sized one 2 px larger. Accepted, as for the brush
  sizes (ADR 0036) and the round Line (ADR 0094).
- **A Live Shape layer holding an ellipse is drawn from its settings**, so it takes the new pixels
  whenever it is drawn afresh. The `.mkpx` format is unchanged. Only builds with Live layers
  switched on have such a layer.
- Four AA-off pins changed on purpose (`ellipse_fill`, `ellipse_outline_w2`, `ellipse_rot_fill`,
  `ellipse_rot_outline_w2`) and three were added.

## Amendment, 2026-12-28: Lock ratio is the ratio of the figure's own box

**Why.** The user's report: a circle drawn with Lock ratio at 1.00 and turned 20 degrees jumped to
a turned oval the moment one of its corners was touched, and the corner jumped out from under the
finger. The lock (`_ratioed`) measured width and height along the canvas axes and ignored the
angle. A Draft's corners are where they are shown, so on a 21 px circle turned 20 degrees the
lock threw the dragged corner about 14 px sideways, onto the canvas's own diagonal, and the engine
read the result back through the angle as an oval of about 33 x 15 px. Any locked ratio on any
turned Shape did it, and so did a held Shift, the Lock ratio chip and the Ratio slider.

**What** (shell only: `ratioedTurnedEnds` in `app/lib/editor/shape_ratio.dart`, `_ratioedEnds` in
`editor_page.canvas.dart`; no verb, no engine change, no journal epoch).

- **A turned Shape takes its locked ratio in its own frame.** The dragged corner is turned back by
  the angle around the fixed corner, takes the ratio there, and is turned forward again. The own
  box is a whole number of pixels each way, as an unturned one is. A corner that is touched stays
  where it is, and a dragged one travels the figure's own diagonal.
- **A locked circle is resized as a circle.** When the own box of an Ellipse comes out square, its
  unturned box is put on whole pixels, as near as can be to leaving the fixed corner where it is.
  So `_turnedCircleBox` still recognizes it, and the engine draws the exact circle.

### User decisions

- Both points, chosen from four proposals. Not chosen: keeping the Draft in the shell as its own
  box plus an angle (the shell half of the revamp declined above), and dropping the angle when a
  corner of a turned circle is grabbed.

### Mine, not asked

- The fixed corner of a turned circle may move by up to half a pixel each way while the other is
  dragged. Every move of one drag is measured from the corner as it was when the drag began
  (`_shapeDragAnchor`), so it does not creep.
- A circle is told by its box coming out square after rounding, not by the Ratio slider reading
  exactly 1.
- Past the off-canvas margin a turned circle falls back to the plain rule, and the corner is
  clamped as any corner is.
- The Triangle and the Rectangle take the first point too. A turned square is not put on whole
  pixels: the request was about circles.

### What it does not do

- A turned figure that is not a circle is still sent as whole-pixel corners, truncated, so the
  engine's figure can be a pixel off the locked ratio.
- Not tried on a phone by me.

## Amendment, 2026-12-28: the Select Oval Draft shows the oval it will select

**Why.** Select Oval's selection is the engine's `ellipse_filled`, so it became the new ellipse
with this ADR. Its Draft is the shell's, though, and the cyan ants were traced by the shell's own
copy of the rule the engine had before (`_computeSelDraftCells`: a pixel is in when its center
is within the radius). That copy was not changed with the engine. From 2026-12-26 the preview
was a pixel smaller all round than the selection Commit made: at 30 of the 32 circle sizes from
1 to 32 px, an 8 x 8 Draft showed 32 pixels where 52 were selected, and a 2 x 2 one showed
nothing. Found while answering the user's question whether Select Oval had been updated.

**What.** `app/lib/editor/oval_select.dart` is a line-for-line twin of `ellipse_insets`
(`ellipseInsets`, `ovalSelectCells`), as `poly_select.dart` twins `polygon_filled`. **Change both
together.** `oval_select_test.dart` pins it to the engine's own rows for every box from 1 x 1 to
31 x 31 (drawn with the `mkpx` harness and read back), and
`test_engine/editor_select_oval_preview_test.dart` checks on the real editor that the Draft's
ants are the committed selection's. Shell only.

**User decision.** Fix the preview. The twin holds the error terms in 64-bit integers where the
engine uses 128 (mine): a Draft's box is at most three canvases a side, and they stay under 2^45.

## Not done

- A turned oval at a free angle is traced as before.
- The shell sends a turned figure's corners truncated, not rounded (`toInt`). Left as it is: it
  moves a turned figure by up to a pixel and is not what the report was about.
- Not tried on a phone.
