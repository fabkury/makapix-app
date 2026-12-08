# The Constrain pill holds positioning drags to fixed directions

**Decided and implemented 2026-12-01** (user request, with a short design interview). Amended by
ADR 0055 (2026-12-02), which adds a fourth mode, **Isometric**, after Diagonal, and by ADR 0083
(2026-12-08), which constrains freehand strokes too.

**Why.** Placing something exactly level, plumb, or on a clean diagonal is routine in pixel art,
and a finger cannot do it freehand. The editor already had the desktop answer, a held Shift
(keyboard DESIGN.md §2.4), but nothing on a touch screen, where most of the drawing happens.

**Vocabulary** (CONTEXT.md). The floating button groups over the canvas are **canvas pills**:
the Commit pill, the Selection pill, and now the Constrain pill. ("Chip" stays the word for the
row-1 toggles.) The feature is **Constrain**, the word the held Shift already had; its modes are
**Free**, **Straight**, and **Diagonal**. "Lock" was rejected: it already means layer lock and
Lock Ratio.

**What.** A third canvas pill, top-left over the canvas: one round button showing one symbol and
no text (user decision: compactness). A tap cycles the mode:

- **Free** (a ring): no constraint. The default.
- **Straight** (a plus): horizontal or vertical only.
- **Diagonal** (an eight-pointed star): horizontal, vertical, or one of the two 45° diagonals.

The button turns green while a constraint is on; on Free the whole pill is drawn at 60% opacity
(user decision), so it recedes until it is in use. The mode's name is its tooltip only.

**What it constrains.**

- **Moving drags**, held along their travel from where the drag started: the Move tool (pixels,
  layer, frame mode, move-selection), the floating paste, the Text Draft, and a figure, a
  selection-shape Draft, or a Ruler dragged by its body.
- **Endpoints**, held around the opposite endpoint: Line, Gradient, and the Ruler's arms.

Not constrained, by decision: Rectangle / Ellipse / Select Shape corners (row 1 already has Lock
Ratio for them) and freehand strokes (a straight-line stroke is a different feature with engine
and Replay consequences; it gets its own decision if it is ever wanted).

The direction is re-chosen from the drag's origin on every pointer event, so the artist can swing
from one allowed direction to another mid-drag. It is never latched.

**When the pill shows.** Exactly while the next canvas drag is one it constrains: always under
Move, Line, Gradient and Ruler (their first drag is already a positioning drag), and under Copy/
Paste, Text, Shape and Select Shape only while their Draft exists. It never shows where it would
do nothing. Move-axis mode (ADR 0026) hides it.

**How long the mode lasts.** One mode for every tool, for the session. It survives tool switches
and commits and is never persisted: the editor always opens on Free, so a forgotten constraint
cannot make Move feel broken days later.

**The Shift key.** The pill wins. On Free, a held Shift does exactly what it did before: Straight
for the moving drags, Diagonal for Line / Gradient / Ruler endpoints, a square for shape corners.
With the pill on Straight or Diagonal, that mode applies to the drags the pill constrains and
Shift adds nothing to them (it still squares corners). Whole-Draft body drags were never
constrained by Shift and still are not; only the pill reaches them.

**Input-space only.** Like the held Shift and the Slow chip (ADR 0020), the constraint is applied
to pointer coordinates before any DSL traffic. There is no engine verb, the Journal records
ordinary coordinates and deltas, and a Replay is faithful by construction.

**Exactness.** The incremental drags (Move, paste, Text) go through `TotalDragTracker`, which
constrains the drag's total and sends the corrective delta, so the Draft cannot drift off its
direction. The octant snap was rewritten without trigonometry: a diagonal result has components
of exactly equal magnitude, so rounding each one can no longer split them by a pixel at a half.

**Where it lives.** `app/lib/editor/keyboard/constrain.dart` (`ConstrainMode`, `constrainTotal`,
`constrainEndpoint`), `drag_gear.dart` (`TotalDragTracker.step`), `editor_page.canvas.dart`
(`_constrainPill`, the drag pathways), `widgets/painters.dart` (`ConstrainGlyphPainter`). Tests:
`test/keyboard_constrain_test.dart`, `test/drag_gear_test.dart`,
`test_engine/editor_constrain_pill_test.dart`.

**Not done.** No keyboard Command cycles the pill (Shift covers the keyboard). The Rotate tool's
knob does not snap to angles; that would be a different constraint.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Constrain mode is now remembered across restarts; the editor no longer always opens on Free. ☰ → View → Reset tool settings is the way back to the default.
