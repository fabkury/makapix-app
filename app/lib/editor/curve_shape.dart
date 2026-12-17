// The Curve tool's shape (ADR 0094): points joined by cubic Bézier stretches, open or closed.
//
// Pure Dart, no widgets and no engine: the shell edits a [CurveShape] while the Draft is open
// and hands the engine the finished chain ([CurveShape.dslArgs]). Every edit returns a new
// shape, so the Draft's own Undo is a list of earlier ones.
//
// Positions are canvas cells: a whole number is that pixel's center. Points sit on whole
// cells; arms (the Bézier control points, stored relative to their point) do not.
import 'dart:math' as math;
import 'dart:ui';

/// How the curve passes through a point.
enum CurveJoin {
  /// Smooth, with both arms worked out from the neighbors. What every new point is.
  flow,

  /// Smooth, with arms the artist has set by pulling a stretch or dragging an arm.
  smooth,

  /// Not smooth: each arm stands alone.
  corner,
}

/// One point of a curve. [into] and [out] are its arms toward the previous and the next point,
/// relative to [p]; null = worked out from the neighbors.
class CurveNode {
  const CurveNode(this.p, {this.join = CurveJoin.flow, this.into, this.out});
  final Offset p;
  final CurveJoin join;
  final Offset? into, out;

  CurveNode at(Offset q) => CurveNode(q, join: join, into: into, out: out);
}

/// Steps per pixel on the wire (the engine's `raster::CURVE_UNIT`).
const int kCurveUnit = 16;

/// The most points a curve may have; the engine refuses more than 256 stretches.
const int kCurveMaxPoints = 200;

/// How far from the canvas a Curve layer's points and arms may lie, in pixels (the engine's
/// `MAX_LIVE_CURVE_COORD`).
const double kCurveKeptMax = 32768;

Offset? _unit(Offset v) {
  final l = v.distance;
  return l < 1e-6 ? null : v / l;
}

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

/// [v] turned and scaled by the same amount that takes [from] to [to].
Offset _likewise(Offset v, Offset from, Offset to) {
  final l = from.distanceSquared;
  if (l == 0) return v;
  final c = _dot(from, to) / l, s = (from.dx * to.dy - from.dy * to.dx) / l;
  return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
}

class CurveShape {
  const CurveShape(this.nodes, {this.closed = false});
  final List<CurveNode> nodes;
  final bool closed;

  int get length => nodes.length;

  /// How many stretches join the points.
  int get stretches => closed ? length : length - 1;

  /// Whether point [i] is a free end: the first or last point of an open curve.
  bool isEnd(int i) => !closed && (i == 0 || i == length - 1);

  int? _neighbor(int i, int side) {
    final j = i + side;
    if (closed && length > 1) return (j + length) % length;
    return j >= 0 && j < length ? j : null;
  }

  // The arm along [dir] whose length makes evenly spaced points come out as a circle; a third
  // of the way on a straight run.
  static Offset _reach(Offset dir, Offset chord) {
    final d = chord.distance;
    final c = d == 0 ? 1.0 : _dot(dir, chord) / d;
    return dir * (2 * d / (3 * math.max(0.6, 1 + c)));
  }

  /// The arm of point [i] toward the previous ([side] -1) or next ([side] 1) point, relative to
  /// the point. Null where the curve ends.
  Offset? arm(int i, int side) {
    final j = _neighbor(i, side);
    if (j == null) return null;
    final a = nodes[i];
    final chord = nodes[j].p - a.p;
    if (a.join != CurveJoin.flow) {
      final own = side < 0 ? a.into : a.out;
      if (own != null) return own;
      final other = side < 0 ? a.out : a.into;
      final u = other == null ? null : _unit(other);
      return a.join == CurveJoin.smooth && u != null ? _reach(-u, chord) : chord / 3;
    }
    final k = _neighbor(i, -side);
    if (k == null) {
      // A free end leans the way its neighbor's arm does, mirrored: three points make an arc.
      final b = nodes[j];
      if (b.join == CurveJoin.flow && _neighbor(j, side) == null) return chord / 3;
      final h = arm(j, -side);
      final c = _unit(chord), u = h == null ? null : _unit(h);
      if (c == null || u == null) return chord / 3;
      return _reach(u - c * (2 * _dot(u, c)), chord);
    }
    // Between two neighbors the curve leaves along the line that halves the turn.
    final f = _unit(chord), g = _unit(a.p - nodes[k].p);
    if (f == null || g == null) return chord / 3;
    return _reach(_unit(f + g) ?? Offset(-f.dy * side, f.dx * side), chord);
  }

  /// Stretch [i], from point i to the next, as its four Bézier points.
  List<Offset> stretch(int i) {
    final j = (i + 1) % length;
    final a = nodes[i].p, b = nodes[j].p;
    return [a, a + arm(i, 1)!, b + arm(j, -1)!, b];
  }

  /// Where stretch [i] is at [t] (0 to 1).
  Offset pointAt(int i, double t) => bezierAt(stretch(i), t);

  static Offset bezierAt(List<Offset> b, double t) {
    final u = 1 - t;
    return b[0] * (u * u * u) + b[1] * (3 * u * u * t) + b[2] * (3 * u * t * t) + b[3] * (t * t * t);
  }

  CurveShape _with(Map<int, CurveNode> changed) =>
      CurveShape([for (var i = 0; i < length; i++) changed[i] ?? nodes[i]], closed: closed);

  // Point [i] with both arms pinned where they are now.
  CurveNode _pinned(int i) {
    final a = nodes[i];
    return CurveNode(a.p, join: a.join == CurveJoin.flow ? CurveJoin.smooth : a.join, into: arm(i, -1), out: arm(i, 1));
  }

  // [a] with its arm on [side] set to [v]; at a smooth point the other arm turns with it.
  static CurveNode _armed(CurveNode a, int side, Offset v) {
    var other = side < 0 ? a.out : a.into;
    final u = _unit(v);
    if (a.join == CurveJoin.smooth && other != null && u != null) other = -u * other.distance;
    return side < 0 ? CurveNode(a.p, join: a.join, into: v, out: other) : CurveNode(a.p, join: a.join, into: other, out: v);
  }

  // ---- edits -------------------------------------------------------------------------------

  /// The whole curve moved by [d].
  CurveShape moved(Offset d) => CurveShape([for (final a in nodes) a.at(a.p + d)], closed: closed);

  /// Point [i] moved to [q]. The end of a single curve turns and stretches the bend with it.
  CurveShape withPoint(int i, Offset q) {
    if (length == 2 && !closed) {
      final anchor = nodes[1 - i].p;
      final from = nodes[i].p - anchor, to = q - anchor;
      Offset? f(Offset? v) => v == null ? null : _likewise(v, from, to);
      return CurveShape([
        for (var k = 0; k < 2; k++)
          CurveNode(k == i ? q : nodes[k].p, join: nodes[k].join, into: f(nodes[k].into), out: f(nodes[k].out)),
      ]);
    }
    return _with({i: nodes[i].at(q)});
  }

  /// Stretch [i] pulled by [d] at [t], which it keeps under the finger. The nearer arm gives
  /// most, so a pull near one end bends that side.
  CurveShape pulled(int i, double t, Offset d) {
    final u = 1 - t;
    double cube(double x) => x * x * x;
    final w = t <= 1 / 6
        ? 0.0
        : t <= 0.5
            ? cube((6 * t - 1) / 2) / 2
            : t <= 5 / 6
                ? (1 - cube((6 * u - 1) / 2)) / 2 + 0.5
                : 1.0;
    final j = (i + 1) % length;
    final a = arm(i, 1)! + d * ((1 - w) / (3 * t * u * u));
    final b = arm(j, -1)! + d * (w / (3 * t * t * u));
    return _with({i: _armed(_pinned(i), 1, a), j: _armed(_pinned(j), -1, b)});
  }

  /// Point [i]'s arm on [side] set to [v], relative to the point.
  CurveShape withArm(int i, int side, Offset v) => _with({i: _armed(_pinned(i), side, v)});

  /// A point added past the last one.
  CurveShape grown(Offset p) => CurveShape([...nodes, CurveNode(p)], closed: closed);

  /// A point added on stretch [i] at [t]; it becomes point i + 1. Where arms were set the curve
  /// keeps its course, but for the rounding of the new point to a whole cell.
  CurveShape split(int i, double t) {
    final j = (i + 1) % length;
    final b = stretch(i);
    final q = bezierAt(b, t);
    final cell = Offset(q.dx.roundToDouble(), q.dy.roundToDouble());
    var at = [...nodes];
    var node = CurveNode(cell);
    if (nodes[i].join != CurveJoin.flow || nodes[j].join != CurveJoin.flow) {
      Offset mid(Offset x, Offset y) => Offset.lerp(x, y, t)!;
      final p = mid(b[0], b[1]), r = mid(b[1], b[2]), s = mid(b[2], b[3]);
      final a = _pinned(i), z = _pinned(j);
      at[i] = CurveNode(a.p, join: a.join, into: a.into, out: p - b[0]);
      at[j] = CurveNode(z.p, join: z.join, into: s - b[3], out: z.out);
      node = CurveNode(cell, join: CurveJoin.smooth, into: mid(p, r) - q, out: mid(r, s) - q);
    }
    return CurveShape(at..insert(i + 1, node), closed: closed);
  }

  CurveShape without(int i) => CurveShape([...nodes]..removeAt(i), closed: closed);

  /// Point [i] made a corner, or smooth again. Either way its arms start over.
  CurveShape cornerToggled(int i) => _with({
        i: CurveNode(nodes[i].p, join: nodes[i].join == CurveJoin.corner ? CurveJoin.flow : CurveJoin.corner),
      });

  CurveShape withClosed(bool v) => CurveShape(nodes, closed: v);

  /// One free end ([gone]) dropped on the other: the two become one point of a closed loop.
  CurveShape endsJoined(int gone) {
    final keep = gone == 0 ? length - 1 : 0;
    final side = gone == 0 ? 1 : -1; // the arm the point that goes brings along
    var node = nodes[keep];
    final v = arm(gone, side);
    if (v != null && (node.join != CurveJoin.flow || nodes[gone].join != CurveJoin.flow)) {
      node = _pinned(keep);
      final mine = side < 0 ? node.out : node.into;
      final u = mine == null ? null : _unit(mine);
      // The point that stays keeps its direction; the arriving arm lines up with it.
      final w = node.join == CurveJoin.smooth && u != null ? -u * v.distance : v;
      node = side < 0
          ? CurveNode(node.p, join: node.join, into: w, out: node.out)
          : CurveNode(node.p, join: node.join, into: node.into, out: w);
    }
    final list = [...nodes]..[keep] = node;
    return CurveShape(list..removeAt(gone), closed: true);
  }

  /// Every arm the artist set kept inside [box] (canvas cells), the limit the engine holds it to.
  CurveShape armsWithin(Rect box) {
    Offset? f(Offset p, Offset? v) => v == null
        ? null
        : Offset((p.dx + v.dx).clamp(box.left, box.right) - p.dx, (p.dy + v.dy).clamp(box.top, box.bottom) - p.dy);
    return CurveShape(
        [for (final a in nodes) CurveNode(a.p, join: a.join, into: f(a.p, a.into), out: f(a.p, a.out))],
        closed: closed);
  }

  /// The two opposite corners of the box around the points (not the arms).
  (Offset, Offset) get corners {
    var lo = nodes[0].p, hi = nodes[0].p;
    for (final a in nodes) {
      lo = Offset(math.min(lo.dx, a.p.dx), math.min(lo.dy, a.p.dy));
      hi = Offset(math.max(hi.dx, a.p.dx), math.max(hi.dy, a.p.dy));
    }
    return (lo, hi);
  }

  /// The same curve with every point and arm sent through [f], a map that keeps straight lines
  /// straight (a Transform): a Bézier curve goes with its control points, so this is where the
  /// curve is shown. Every arm is set in the result.
  CurveShape mapped(Offset Function(Offset) f) {
    CurveNode at(int i) {
      final p = nodes[i].p, q = f(p);
      Offset? v(int side) {
        final a = arm(i, side);
        return a == null ? null : f(p + a) - q;
      }

      return CurveNode(q, join: nodes[i].join == CurveJoin.flow ? CurveJoin.smooth : nodes[i].join, into: v(-1), out: v(1));
    }

    return CurveShape([for (var i = 0; i < length; i++) at(i)], closed: closed);
  }

  // ---- kept live (ADR 0095) ------------------------------------------------------------------

  /// One digit per point, the part of the curve its [dslArgs] do not say (the engine's
  /// `CurveLive::nodes`): 0 for arms worked out from the neighbors, else 1 for a set arm toward
  /// the previous point, 2 toward the next, and 4 more at a corner.
  String get nodeDigits => [
        for (final a in nodes)
          a.join == CurveJoin.flow
              ? 0
              : (a.into != null ? 1 : 0) + (a.out != null ? 2 : 0) + (a.join == CurveJoin.corner ? 4 : 0),
      ].join();

  /// The curve a Curve layer holds, from its [digits] and its flat [chain] of coordinates
  /// ([dslArgs] as numbers).
  factory CurveShape.kept(String digits, List<int> chain) {
    final pts = [
      for (var i = 0; i + 1 < chain.length; i += 2) Offset(chain[i] / kCurveUnit, chain[i + 1] / kCurveUnit),
    ];
    final n = digits.length, closed = n > 1 && n == (pts.length - 1) ~/ 3;
    return CurveShape([
      for (var i = 0; i < n; i++)
        () {
          final p = pts[i * 3], d = digits.codeUnitAt(i) - 0x30;
          final before = i > 0 ? i * 3 - 1 : (closed ? pts.length - 2 : -1), after = i * 3 + 1;
          return CurveNode(
            p,
            join: d == 0 ? CurveJoin.flow : (d & 4 != 0 ? CurveJoin.corner : CurveJoin.smooth),
            into: d & 1 != 0 && before > 0 ? pts[before] - p : null,
            out: d & 2 != 0 && after < pts.length ? pts[after] - p : null,
          );
        }(),
    ], closed: closed);
  }

  /// The arguments of `CurveDraft` / `CurveStamp`: the first point, then each stretch's two
  /// control points and its end, in sixteenths of a pixel.
  String get dslArgs {
    final pts = [nodes[0].p];
    for (var i = 0; i < stretches; i++) {
      pts.addAll(stretch(i).skip(1));
    }
    return [for (final p in pts) '${(p.dx * kCurveUnit).round()},${(p.dy * kCurveUnit).round()}'].join(',');
  }
}
