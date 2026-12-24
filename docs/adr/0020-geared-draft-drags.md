# Geared draft drags are an input-space transform, never a verb

**Decided 2026-09-02.** Shell only: `app/lib/editor/drag_gear.dart` (`kDraftGearRatio`,
`kDraftGearCapPx`, `draftGearDivisor`, `TotalDragTracker`), the `_beginTotalDrag` /
`_totalDragDelta` pair in `editor_page.canvas.dart`, the shared `_slowChip` on the Move and
CopyPaste row-1 in `editor_page.controls.dart`, the `_slowDrafts` flag. Pinned by
`app/test/drag_gear_test.dart`. No engine change.

Users reported that positioning a Move draft to an exact pixel is cumbersome: at fit zoom on a
big canvas one canvas pixel is a few screen pixels, so a fingertip overshoots. The nudge arrows
already give 1-px steps, and zooming in is the intended precision path, but neither is what a
finger mid-drag wants.

**A "Slow" toggle at the end of row-1 gears the drag down.** With Slow ON, the Move draft, the
Move-selection mask drag and the Paste draft drag move less than the finger travels: 4 screen
px of finger per draft pixel's worth of canvas (`kDraftGearRatio`, deliberately below the 6× of
the row-1 sliders because a canvas drag covers far more distance). One flag serves both tools.
Default OFF, session-only (like Protect/Wrap — it is not persisted), and it takes effect on the
next drag: the divisor is captured at drag begin, and a second finger ends the drag, so the view
scale can never change under a geared drag.

**The gearing is capped by zoom.** A fixed 4× is right only for the coarse view; at 32 screen
px per canvas px it would cost 128 px of travel per pixel and read as broken. So the effective
finger cost of one canvas pixel is `min(4 × scale, max(scale, 32))`: full 4× below 8 px/px, a
flat 32 screen px per pixel between 8 and 32 px/px, and plain 1:1 past the cap. Gearing fades
out exactly where zoom has already made the pixel a fingertip wide.

**Why an input-space transform and not a verb.** These three drags are incremental: the engine
takes integer deltas (`MoveDraftMove`, `MoveSelection`, `PasteMove`) and never sees a pointer
position. The shell already tracks each drag's origin and the integer total it has sent, and
sends corrective deltas toward the intended total (that is how a held Shift axis-locks a drag
without off-axis drift). Gearing divides that total before rounding, so the fractional
remainder carries across events (four 1-px finger moves at 4× are exactly one draft pixel),
Shift composes for free (scaling is linear), and the Journal records the same deltas whether
Slow was on or off. Replays are faithful by construction. Making Slow a DSL verb would buy
nothing and add a retired-verb obligation forever (journals replay) — the same doctrine that
keeps Shift-constrain and the Ruler out of the engine, and the FZ-4 rule of recording content,
never input-space proxies.

**The two coordinate paths must not be mixed.** The 1:1 drag keeps its historical floored
canvas coordinates (a move starts when the finger crosses a whole-pixel boundary; hash pins and
feel unchanged). A geared drag reads sub-pixel positions for both its origin and every step: a
floored origin under a raw position would bias the geared total by up to a pixel. A divisor of
exactly 1 (Slow ON but zoomed past the cap) takes the floored path, so it is indistinguishable
from Slow OFF.

**Consequences.** Long moves at fit zoom take several swipes; the draft survives a lift, so the
user re-drags from wherever they land, or turns Slow off, or finishes with the nudge arrows. A
forgotten-ON Slow makes the next drag feel sluggish; the green `Slow ✔` chip and the session
reset bound that. On desktop the mouse cursor visibly separates from the draft, as it already
does on the geared row-1 sliders. No offset readout was added (declined).

**Amended 2026-12-19:** the Slow chip is also on Line, Shape, Gradient, and the Select tool in
its Rect and Oval modes (user decisions). It gears the end and corner handles, the Triangle
tip, and the whole-Draft move. The rotate handle and the drag that draws a new figure stay
1:1: a geared angle would pull the reticle off the finger along an arc, and a figure should
end where the finger lifts (both declined). The chip is the last of each row: after AA on Line
and Shape, after the Dither swatch on the Gradient, after Lock Ratio on Select. It is not
shown in the Lasso and Poly modes, which have no drag it gears (an always-shown chip and
gearing Poly corners were declined; Curve was left out).

These Drafts read pointer positions, not deltas, so `TotalDragTracker` does not fit. The gear
is a `PointerGear` (`drag_gear.dart`): the pointer is replaced by a virtual one that leaves
the press point and travels 1/divisor as far, in screen space, and everything downstream (the
grab offset, Lock Ratio, the Constrain pill, a Live layer's Transform) reads it as a real
pointer. Both the press and every step go through the same flooring, so the rule above about
not mixing the two coordinate paths holds. Still shell-only, still the one shared switch, and
the Journal holds the same `ShapeSet` coordinates either way. Pinned by
`app/test/drag_gear_test.dart` and `app/test_engine/editor_slow_figure_test.dart`.

**Amended 2026-12-24:** the Slow chip is also on the Curve tool and on the Select tool's Poly
mode (user decisions; both had been left out five days earlier). It is the last chip of the
Curve row, after AA, and Lasso is now the only Select mode without it.

- **Curve.** Every drag of a curve that is there is geared: a point, an arm, a pull on a
  stretch, the whole curve. An arm is a handle with a position, unlike the Shape tool's rotate
  handle, so it is geared. The drag that places a new curve's second point stays 1:1, like the
  drag that draws a new Line.
- **Poly.** The drag of a corner that is there is geared. A new corner, carried by the press
  that adds it, stays 1:1 and lands where the finger lifts.
- **Taps are untouched.** The tap slop is measured on the finger, never on the geared travel:
  geared, a 6 px slop would take 24 px of finger, and a short drag on a curve would add a point.
- **The reach in which a dragged end joins the other end shrinks with the gear** (20 screen px
  divided by the divisor). Crossing it costs the finger the same 20 px as without Slow, and an
  end can be put down close to the other one, which a reach of 80 px of finger travel would
  forbid at a coarse zoom. Past the reach of one cell the two ends join only on the same cell.

The Curve drags are measured from the press as a travel, so the Curve divides that travel by
the divisor, which it reads once when the touch lands (`_CurveDrag.gear`); Poly uses the
`PointerGear`. Still shell-only: the Journal holds the same `CurveStamp` and `SelectPoly` path
either way. Tests: `app/test_engine/editor_curve_tool_test.dart`,
`app/test_engine/editor_poly_select_test.dart`.
