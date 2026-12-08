# The Constrain pill holds freehand strokes to a line

**Decided and implemented 2026-12-08** (a request from the user Monster, who asked for the
pill under the Eraser; the user chose "all freehand brushes"). Shell only:
`strokeDirection` / `strokeIndex` / `strokeCell` in `app/lib/editor/keyboard/constrain.dart`,
`_constrainStroke` in `editor_page.canvas.dart`. The engine is untouched. Amends ADR 0050,
which left freehand strokes out "until it gets its own decision": this is that decision.

**What.** Under Pencil, Brush, Airbrush, Eraser, Dodge, Burn and Blur the Constrain pill now
shows, and a stroke drawn with the finger is held to one line through the point where it began:

- **Straight**: horizontal or vertical.
- **Diagonal**: those, or one of the two 45° diagonals.
- **Isometric**: vertical, or a 2:1 slope drawn as even pairs of pixels (ADR 0055's line).

**The direction latches.** Every other constrained drag picks its direction again on each
pointer event, so the artist can swing between directions. A stroke cannot: paint already laid
in the first direction would stay on the canvas. So the stroke paints nothing until it has
traveled two pixels from its origin, takes the direction that travel points to, and keeps it
until the finger lifts. It can then go both ways along the line, behind the origin too. A press
that never travels two pixels leaves the single stamp of its landing, as a tap does.

**Shift.** As for the moving drags: the pill wins, and on Free a held Shift means Straight. A
constraint that comes on after unconstrained paint has already left the origin does nothing for
that stroke (there is no line to hold it to).

**Not constrained.** A stroke made with the off-finger reticle (Precision): its arrows already
place it exactly, and the pill hides while Precision is on for the tool. The Fill, the Color
picker and Select by color are taps, not strokes.

**Input-space only**, like ADR 0050. The shell sends ordinary `PointerMove` cells, every one on
the line; there is no verb, the Journal records plain coordinates, and a Replay is faithful by
construction. An isometric stroke is sent cell by cell, because the engine joins two distant
cells with a plain line, which is not the even two-pixel step. Pixel tap (ADR 0067), Stroke
Draft, Mirror, Wrap and the Pattern see a normal stroke and behave as before.

**Considered and not done.** Re-choosing the direction mid-stroke (see above). A straight-line
engine verb (nothing needs it). Constraining the reticle.

**Tests.** `app/test/keyboard_constrain_test.dart` pins the three functions. The drag pathway
itself has no test yet, and nothing was checked on a device.
