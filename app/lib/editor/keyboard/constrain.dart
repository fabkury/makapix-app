// Constrain geometry (DESIGN.md §2.4, ADR 0050): pure functions the canvas drag pathways apply
// to POINTER COORDINATES before they become DSL cursor traffic — the engine and the Journal only
// ever see ordinary coordinates, so replays are faithful by construction. Two inputs choose the
// mode: the Constrain pill over the canvas (touch and mouse) and a held Shift (fixed gesture
// grammar, not a Binding; CONTEXT.md "Hold binding" avoids it too).
//
// Top-level and pure for testability (the levels_math.dart precedent): the drag pathways live
// inside _EditorPageState, but the math rows are pinned here.
import 'dart:math' as math;
import 'dart:ui';

/// Snap `moving` so the anchor→moving vector lies on the nearest of the eight 45° directions,
/// by projecting the vector onto that direction (the pointer's reach is preserved along the
/// snapped axis). Returns `moving` unchanged for a zero vector. Un-rounded — callers round
/// once at the end, so snapping raw (sub-pixel) input never jitters near the 22.5° boundaries.
/// Exact by construction: an axis result has a component that is exactly zero, and a diagonal
/// result has components of exactly equal magnitude, so rounding each one keeps the result on
/// its direction (a trigonometric projection could round the two apart at a half pixel).
Offset snapToOctant(Offset anchor, Offset moving) {
  final v = moving - anchor;
  if (v == Offset.zero) return moving;
  final ax = v.dx.abs(), ay = v.dy.abs();
  const t = 0.41421356237309503; // tan(22.5°): the boundary between an axis and a diagonal
  if (ay <= ax * t) return anchor + Offset(v.dx, 0);
  if (ax <= ay * t) return anchor + Offset(0, v.dy);
  final m = (ax + ay) / 2; // the projection onto the 45° line, per component
  return anchor + Offset(v.dx < 0 ? -m : m, v.dy < 0 ? -m : m);
}

/// Axis-lock a drag's TOTAL delta (from its origin) to the dominant axis; ties go horizontal.
/// Applied to totals — never to incremental deltas, which would drift off-axis.
Offset axisLockTotal(Offset total) =>
    total.dx.abs() >= total.dy.abs() ? Offset(total.dx, 0) : Offset(0, total.dy);

/// How a positioning drag is held to fixed directions (CONTEXT.md "Constrain", ADR 0050).
/// The Constrain pill cycles these in order; a held Shift picks one per drag kind.
enum ConstrainMode {
  /// No constraint: the drag goes wherever the pointer goes.
  free,

  /// Horizontal or vertical only.
  straight,

  /// Horizontal, vertical, or one of the two 45° diagonals.
  diagonal,

  /// The three axes of an isometric drawing (ADR 0055): vertical, or one of the two 2:1
  /// slopes (two pixels across for each pixel up or down). No horizontal and no 45°.
  isometric;

  /// The mode a tap on the Constrain pill moves to: Free → Straight → Diagonal → Isometric →
  /// Free.
  ConstrainMode get next => ConstrainMode.values[(index + 1) % ConstrainMode.values.length];
}

/// Snap a drag's TOTAL delta to the isometric directions (ADR 0055): vertical, or one of the
/// four 2:1 slopes. A zero vector stays zero.
///
/// A vertical result keeps the pointer's reach, un-rounded, with an x of exactly zero. A slope
/// result is already on the pixel lattice, because rounding the two components of a projection
/// separately would break the 2:1 ratio:
///
/// - `pixelSpan: false` (a moving drag, a Gradient or Ruler endpoint): `(±2k, ±k)`. Whatever
///   is moved travels exactly along the slope.
/// - `pixelSpan: true` (a Line endpoint): `(±(2n−1), ±(n−1))`, n ≥ 1. The engine's line is
///   inclusive of both endpoints, so this is the delta whose line covers 2n × n pixels and
///   rasterizes as n even steps of two pixels: the pixel-perfect isometric line. (A `(2k, k)`
///   delta would draw 1, 2, …, 2, 1.)
///
/// The boundary between a slope and the vertical is their angle bisector, whose tangent is the
/// golden ratio. Above and below the horizontal the slopes meet, so the sign of `dy` picks one;
/// a level drag goes down.
Offset snapToIsometric(Offset total, {bool pixelSpan = false}) {
  if (total == Offset.zero) return total;
  final ax = total.dx.abs(), ay = total.dy.abs();
  const phi = 1.618033988749895; // tan of the bisector of the 2:1 slope and the vertical
  if (ay > ax * phi) return Offset(0, total.dy);
  final sx = total.dx < 0 ? -1.0 : 1.0, sy = total.dy < 0 ? -1.0 : 1.0;
  if (pixelSpan) {
    // Project the covered box (ax+1 by ay+1 pixels) onto the 2:1 line; n is its height.
    final n = math.max(1, ((2 * (ax + 1) + (ay + 1)) / 5).round());
    return Offset(sx * (2 * n - 1), sy * (n - 1));
  }
  final k = ((2 * ax + ay) / 5).round(); // the projection onto (2, 1), in steps of that vector
  return Offset(sx * 2 * k, sy * k);
}

/// Constrain a drag's TOTAL delta (from its origin) to the directions [mode] allows. Applied
/// to totals — never to incremental deltas, which would drift off the direction. Un-rounded
/// (but see [snapToIsometric]); a Diagonal result on a 45° line has equal-magnitude components,
/// so rounding each one keeps it on the line. [pixelSpan] matters to Isometric only.
Offset constrainTotal(Offset total, ConstrainMode mode, {bool pixelSpan = false}) => switch (mode) {
      ConstrainMode.free => total,
      ConstrainMode.straight => axisLockTotal(total),
      ConstrainMode.diagonal => snapToOctant(Offset.zero, total),
      ConstrainMode.isometric => snapToIsometric(total, pixelSpan: pixelSpan),
    };

/// Constrain a dragged endpoint to the directions [mode] allows around its [anchor] (the
/// opposite endpoint of a Line or Gradient, the pivot of a Ruler arm). Un-rounded, like
/// [snapToOctant]. Pass `pixelSpan: true` for a Line, whose pixels include both endpoints
/// ([snapToIsometric]).
Offset constrainEndpoint(Offset anchor, Offset moving, ConstrainMode mode, {bool pixelSpan = false}) =>
    anchor + constrainTotal(moving - anchor, mode, pixelSpan: pixelSpan);

/// The direction a constrained freehand stroke is held to (ADR 0083), as a step on the pixel
/// lattice: `(±1, 0)` / `(0, ±1)`, a 45° `(±1, ±1)`, or an isometric `(±2, ±1)`. Null while
/// [total], the stroke's travel from where it began, is too short to tell, and under Free.
///
/// Unlike every other constrained drag, a stroke keeps the direction it started in: paint
/// cannot be taken back, so swinging to another direction mid-stroke would leave the first one
/// on the canvas. The caller asks once per stroke and latches the answer.
(int, int)? strokeDirection(Offset total, ConstrainMode mode) {
  if (mode == ConstrainMode.free) return null;
  if (math.max(total.dx.abs(), total.dy.abs()) < 2) return null;
  final r = constrainTotal(total, mode);
  int sign(double v) => v < 0 ? -1 : 1;
  if (r == Offset.zero) return null;
  if (r.dx == 0) return (0, sign(r.dy));
  if (r.dy == 0) return (sign(r.dx), 0);
  if (r.dx.abs() == r.dy.abs()) return (sign(r.dx), sign(r.dy));
  return (2 * sign(r.dx), sign(r.dy));
}

/// How far along [dir] the pointer has traveled, in cells of the stroke's line: the nearest
/// cell to [total]'s projection. Negative behind the origin. For an isometric direction a cell
/// is one pixel across (two of them per pixel up or down), see [strokeCell].
int strokeIndex((int, int) dir, Offset total) {
  final (a, b) = dir;
  final along = (total.dx * a + total.dy * b) / (a * a + b * b);
  return (a.abs() == 2 ? along * 2 : along).round();
}

/// Cell [n] of the stroke's line, as an offset from where the stroke began. Straight and
/// diagonal lines step one whole [dir] per cell. An isometric line steps one pixel across per
/// cell and one pixel up or down every second cell, so that consecutive cells always touch and
/// the line is drawn as even pairs of pixels (the pixel-perfect 2:1 line of ADR 0055).
Offset strokeCell((int, int) dir, int n) {
  final (a, b) = dir;
  if (a.abs() == 2) return Offset((a ~/ 2 * n).toDouble(), (b * (n >> 1)).toDouble());
  return Offset((a * n).toDouble(), (b * n).toDouble());
}
