// Constrain geometry (DESIGN.md §2.4, ADR 0050): pure functions the canvas drag pathways apply
// to POINTER COORDINATES before they become DSL cursor traffic — the engine and the Journal only
// ever see ordinary coordinates, so replays are faithful by construction. Two inputs choose the
// mode: the Constrain pill over the canvas (touch and mouse) and a held Shift (fixed gesture
// grammar, not a Binding; CONTEXT.md "Hold binding" avoids it too).
//
// Top-level and pure for testability (the levels_math.dart precedent): the drag pathways live
// inside _EditorPageState, but the math rows are pinned here.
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
  diagonal;

  /// The mode a tap on the Constrain pill moves to: Free → Straight → Diagonal → Free.
  ConstrainMode get next => ConstrainMode.values[(index + 1) % ConstrainMode.values.length];
}

/// Constrain a drag's TOTAL delta (from its origin) to the directions [mode] allows. Applied
/// to totals — never to incremental deltas, which would drift off the direction. Un-rounded;
/// a Diagonal result on a 45° line has equal-magnitude components, so rounding each one keeps
/// it on the line.
Offset constrainTotal(Offset total, ConstrainMode mode) => switch (mode) {
      ConstrainMode.free => total,
      ConstrainMode.straight => axisLockTotal(total),
      ConstrainMode.diagonal => snapToOctant(Offset.zero, total),
    };

/// Constrain a dragged endpoint to the directions [mode] allows around its [anchor] (the
/// opposite endpoint of a Line or Gradient, the pivot of a Ruler arm). Un-rounded, like
/// [snapToOctant].
Offset constrainEndpoint(Offset anchor, Offset moving, ConstrainMode mode) =>
    anchor + constrainTotal(moving - anchor, mode);
