# The Select tool has a Poly mode

**Decided and implemented 2026-12-07** (user request, with a design interview). Shell: the Poly
draft in `editor_page.canvas.dart` / `editor_page.engine.dart`, its preview rasterizer
`app/lib/editor/poly_select.dart`, its painter `PolyDraftPainter` (`widgets/painters.dart`).
Engine: no new verb; the mode commits through the `SelectPoly` tool the engine already had.

**What.** The Select tool's row-1 toggle is now **Rect · Oval · Lasso · Poly**. In Poly mode the
selection is a polygon whose corners are placed one at a time:

- **A tap drops a corner. A press-and-drag carries the new corner under the finger**, with its
  two edges following, and the corner lands where the finger lifts.
- **Every corner is a handle**: a press on one grabs it and a drag moves it. A press away from
  all corners adds the next one.
- **The polygon is a Draft**, like Rect and Oval: nothing reaches the engine until Commit. The
  Commit pill (or Enter) commits and Cancel discards. Once there are three corners, **a tap on
  the first corner also commits**; that corner is drawn larger and green. A drag from it still
  moves it.
- **Undo takes back the last corner** while the Draft is open (the Draft ends with its first
  corner). There is no Redo or Repeat inside the Draft and the History list does not open.
- The edge that would close the outline, from the last corner back to the first, is dashed.
- Cyan marching ants trace the exact pixels Commit will select, as for Rect and Oval.

Commit combines the polygon into the selection under the live Replace · Add · Subtract ·
Intersect mode, as one undo step. Commit with fewer than three corners does nothing.

**Decisions.**

- **Tap or drag to place.** Declined: tap only (the edge cannot be seen before it lands); taps
  for straight edges mixed with freehand drags (no rubber band, corners not adjustable).
- **Draft plus Commit pill, and a tap on the first corner commits.** Declined: pill only;
  a tap on the first corner that closes the outline but leaves the Draft open.
- **Corners can be dragged, and Undo peels the last one.** Offered and not picked: a 45° snap
  chip; inserting a corner by pressing on an edge. Don't add them unprompted.
- **Named "Poly"** on the toggle. Declined: Polygon, Points, Corners.

**Mine, not asked.**

- **No engine change beyond a history name.** Commit replays the corners as one pointer path
  on `SelectPoly` (`PointerDown` at the first corner, one `PointerMove` per further corner,
  `PointerUp`); the engine closes it and fills it even-odd (`raster::polygon_filled`), so a
  self-crossing outline leaves its doubly-enclosed part unselected. Old apps replay such a
  journal unchanged, and there is no epoch bump. The History list names the step "Poly"
  (`k:poly`; `SelectFree` keeps `k:lasso`).
- **The preview is a twin of the engine's fill.** `polygonSelectCells` repeats
  `polygon_filled` in the engine's single precision, including the storage origin the engine
  adds to pointer coordinates. `app/test/poly_select_test.dart` pins it against grids the
  engine produced. A change to `polygon_filled` must change both.
- **Corner markers are smaller than figure handles** (`polyCornerRadius`, 11 to 16 screen px,
  grab radius 8 px more), because a polygon has many corners and a press that misses them all
  must stay free to add the next. The first corner takes the full `handleRadius` once it is
  the close target. The nearest corner in reach wins a grab.
- **Corners are whole cells**, bounded to one canvas of margin outside the canvas like every
  pointer coordinate, so the polygon can run past an edge and is clipped there.
- **A second finger (pan or zoom) mid-gesture** takes back the corner that press added, or
  returns a grabbed corner to where it was.
- **The Draft dies** on a tool change or a mode change, like the Rect and Oval draft.
- Lock Ratio and the Constrain pill stay with Rect and Oval; Poly has neither. No shortcut,
  no control tip. The mode is remembered with the tool (ADR 0068).
- The Select tip names the mode in all eight languages; the seven non-English strings were
  reviewed by one agent per language on 2026-12-07: German kept, the tip reworded in the
  other six, and the Russian label changed from "Многоуг." to "Полигон".

**Amended 2026-12-24 (user decision):** the Slow chip is shown in Poly mode and gears the drag of
a corner that is there; a new corner is still carried 1:1. See ADR 0020.
