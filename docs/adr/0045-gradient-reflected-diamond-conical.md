# The Gradient gets Reflected, Diamond and Conical modes

**Decided and implemented 2026-11-28** (user decisions, from a short design interview).

**What.** The Gradient tool's mode toggle grows from two segments to five, in this order:
**Linear · Reflected · Radial · Diamond · Conical**. Every mode reads the same drag, from a start
point to an end point, and maps each pixel to a position `t` in 0..1 along the color ramp:

- **Linear** (unchanged): the first color at the start, the last at the end, in bands across the drag.
- **Reflected**: Linear mirrored across the start. The first color lies on the line through the
  start point, the last color one drag-length away on both sides.
- **Radial** (unchanged): the first color at the start, the last on the circle through the end.
- **Diamond**: concentric diamonds around the start, with the end point on a corner.
- **Conical**: one full turn around the start. The first color lies along the drag direction and
  the ramp sweeps clockwise on screen to the last color.

The engine side is three new `GradientKind` variants behind the existing verb:
`SetGradientType(Linear|Reflected|Radial|Diamond|Conical)`. Everything downstream of `t` is shared,
so color count, stop positions, alpha, Smoothstep, every Dither family, the selection clip,
source-over blending, the exact composited draft preview and the `assert.gradient` oracle apply to
the new modes without their own code.

**Decisions.**

- **Two extra modes, not one.** The request was Diamond plus one suggested mode. Conical was the
  recommendation; the user took Conical and Reflected. Declined: Square (concentric squares; it
  is Diamond under a 45 degree drag, see below) and Spiral (the only repeating mode, niche).
- **Diamond follows the drag.** The drag end is a corner of the diamond, so a horizontal or
  vertical drag draws an upright diamond and a 45 degree drag draws an axis-aligned square. With
  `along` and `across` the pixel's offsets along and perpendicular to the drag, both in
  drag-lengths, `t = |along| + |across|`. Declined: an always-upright diamond (Manhattan distance,
  the drag setting only center and size).
- **Conical has a hard seam, and sweeps clockwise.** `t` is the clockwise angle from the drag
  direction to the pixel, in turns. The seam, where the last color meets the first, lies on the
  drag line, where the user can aim it. Pixels exactly on the drag line take the first color;
  `t` approaches 1 from the counterclockwise side and never reaches it between stops. A seamless
  wheel is a ramp whose first and last colors match. Only the direction of the drag matters, not
  its length. Declined: a counterclockwise sweep, and a symmetric no-seam variant (0 to 180
  degrees on both sides), which cannot draw a full color wheel.
- **Order by family.** Line-based modes first (Linear, Reflected), then distance from a center
  (Radial, Diamond), then the angular one (Conical). Radial moves from the second segment to the
  third. Declined: appending the new modes after Radial.
- **Five text segments.** The existing toggle is extended; the options row already scrolls
  sideways. Declined: icon segments, and a single chip that opens a menu.
- **The mode stays session-only**, as before: the tool opens on Linear at every launch.

**The angle is deterministic.** Conical needs an arctangent, and libm's `atan2` is not correctly
rounded, so goldens would fork per platform. `util::det_atan2` computes it with IEEE-exact
operations only, in a fixed order (the `det_log2`/`det_sincos` doctrine): octant reduction to a
ratio in 0..1, the identity `atan a = pi/4 + atan((a-1)/(a+1))` above `tan(pi/8)`, then a Taylor
series truncated after `z^39` (remainder below 6e-18). The dot and cross products that feed it are
integer-valued `f64`, so they are exact; the axes and diagonals come out as exact multiples of the
pi/4 literal. A test holds it within 1e-14 of libm over the offsets a 512 canvas with overscan
can produce, and the bit patterns of the pi constants are pinned. Reflected and Diamond use only
`+ - * /` and `abs` on `f32`, like Linear.

**Consequences.**

- A zero-length drag paints the first color everywhere in every mode, as Linear and Radial did.
- No journal epoch bump. Journals written before this change hold only `Linear` and `Radial`,
  which mean what they always meant; the new tokens are new vocabulary, like a new verb (ADR 0040's
  rule). An older app cannot replay a journal that uses a new mode, as with any new verb.
- Six hash pins in `crates/engine/tests/patterns.rs` (plain and dithered, per new mode) fix the
  output. A moved pin is the bug.
- The fuzz target's `SetGradientType` now draws from all five tokens.
- Two labels read differently from the English in places: Portuguese and French name the shape
  ("Losango", "Losange") and German says "Raute", following the convention of other editors.
