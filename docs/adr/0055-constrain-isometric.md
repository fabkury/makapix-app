# Constrain gets a fourth mode, Isometric

**Decided and implemented 2026-12-02** (user request, with a two-round design interview). Shell
only, like the rest of Constrain. Amends ADR 0050, which gave the Constrain pill three modes.

**Why.** The request began as a fourth mode holding drags to the 45° directions turned by 22.5°,
the midpoints between them. A true 22.5° line cannot be drawn as a regular pixel staircase (it
steps 2, 3, 2, 2, 3 pixels), and the nearest slope that can, two pixels across for each pixel up,
is the line isometric pixel art is built on. Offered the choice, the user dropped the 22.5°
angle and made the mode about isometric pixel art.

**What.** A tap on the Constrain pill now cycles **Free**, **Straight**, **Diagonal**,
**Isometric**. Isometric allows six directions, the three axes of an isometric drawing:

- straight up and down;
- the four **2:1 slopes**: two pixels across for each pixel up or down (26.57° off horizontal).

There is no horizontal and no 45° in this mode; they are one and two taps away. The steep mirror
of the slope (one across per two up) is out by decision: it sits close to the vertical, and the
two would be hard to tell apart under a finger.

The pill shows the three iso axes as rays from a center, in the family of the plus and the star:
a vertical bar crossed by a flat X. The button is green, as for the other two constraints.

**Which direction a drag takes.** The boundary between a slope and the vertical is their angle
bisector (its tangent is the golden ratio, so the test needs no trigonometry). Above and below
the horizontal the two slopes meet, so the sign of the vertical travel picks one, and an exactly
level drag goes down. As in ADR 0050 the direction is re-chosen on every pointer event and never
latched.

**Exactness: two lattices.** A slope result is snapped to whole pixels inside the constraint,
because rounding the two components of a projection separately would break the 2:1 ratio.

- **Moving drags, and Gradient and Ruler endpoints**, take a delta of `(±2k, ±k)`. What is moved
  travels exactly along the slope, and a Ruler arm reads 26.57°.
- **A Line endpoint** takes `(±(2n−1), ±(n−1))`. The engine's line includes both endpoints, so
  this is the delta whose line covers 2n by n pixels and rasterizes as n even steps of two
  pixels: the pixel-perfect isometric line. A `(2k, k)` delta would draw 1, 2, …, 2, 1.
  The shortest slope Line is one two-pixel step.

A vertical result keeps the pointer's reach and has an x of exactly zero.

**Unchanged.** Everything else in ADR 0050 holds for the fourth mode: what the pill constrains,
when it shows, that the mode lasts for the session and is never persisted, that the pill wins
over a held Shift, and that the constraint is input-space only (no engine verb, nothing in the
Journal). A held Shift still means Straight or Diagonal; no key reaches Isometric.

**Where it lives.** `app/lib/editor/keyboard/constrain.dart` (`ConstrainMode.isometric`,
`snapToIsometric`, the `pixelSpan` argument of `constrainTotal` / `constrainEndpoint`),
`editor_page.canvas.dart` (`_ratioed` passes `pixelSpan` for the Line tool),
`widgets/painters.dart` (`ConstrainGlyphPainter`). Tests: `test/keyboard_constrain_test.dart`
(with the engine's line ported, to pin the even steps), `test_engine/editor_constrain_pill_test.dart`.

**Not done.** Lines wider than one pixel are swept along the same staircase and were not tuned
separately. Shape corners stay unconstrained (ADR 0050), so there is no isometric rhombus or
cube helper; that would be a different feature.
