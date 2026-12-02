// Shift-constrain geometry rows (keyboard/constrain.dart): the pure math the canvas drag
// pathways apply under a held Shift. The drag handlers live inside _EditorPageState (engine-
// bound), so the math is pinned here — the levels_math_test.dart precedent.
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/keyboard/constrain.dart';

void main() {
  const o = Offset.zero;

  group('snapToOctant', () {
    test('near-horizontal flattens to the x axis', () {
      final s = snapToOctant(o, const Offset(40, 3));
      expect(s.dy, closeTo(0, 1e-9));
      expect(s.dx, closeTo(40, 3.5)); // projection keeps the reach along the axis
    });

    test('near-vertical flattens to the y axis', () {
      final s = snapToOctant(o, const Offset(-2, -30));
      expect(s.dx, closeTo(0, 1e-9));
      expect(s.dy, closeTo(-30, 2.5));
    });

    test('near-diagonal equalizes the components', () {
      final s = snapToOctant(o, const Offset(10, 12));
      expect(s.dx, closeTo(s.dy, 1e-9));
      expect(s.dx, closeTo(11, 1e-9)); // projection onto the 45° line: (10+12)/2
    });

    test('every octant is reachable and sign-correct', () {
      for (final (v, expected) in [
        (const Offset(10, 1), const Offset(10, 0)),
        (const Offset(8, 7), const Offset(7.5, 7.5)),
        (const Offset(1, 10), const Offset(0, 10)),
        (const Offset(-7, 8), const Offset(-7.5, 7.5)),
        (const Offset(-10, 1), const Offset(-10, 0)),
        (const Offset(-8, -7), const Offset(-7.5, -7.5)),
        (const Offset(-1, -10), const Offset(0, -10)),
        (const Offset(7, -8), const Offset(7.5, -7.5)),
      ]) {
        final s = snapToOctant(o, v);
        expect(s.dx, closeTo(expected.dx, 1e-9), reason: '$v');
        expect(s.dy, closeTo(expected.dy, 1e-9), reason: '$v');
      }
    });

    test('a non-zero anchor translates, never skews', () {
      const anchor = Offset(5, 9);
      final s = snapToOctant(anchor, anchor + const Offset(20, 1));
      expect(s.dy, closeTo(9, 1e-9));
    });

    test('the zero vector is left untouched', () {
      expect(snapToOctant(const Offset(3, 4), const Offset(3, 4)), const Offset(3, 4));
    });
  });

  group('axisLockTotal', () {
    test('dominant x wins', () {
      expect(axisLockTotal(const Offset(9, -4)), const Offset(9, 0));
    });
    test('dominant y wins', () {
      expect(axisLockTotal(const Offset(3, -14)), const Offset(0, -14));
    });
    test('ties go horizontal', () {
      expect(axisLockTotal(const Offset(5, 5)), const Offset(5, 0));
    });
    test('zero stays zero', () {
      expect(axisLockTotal(Offset.zero), Offset.zero);
    });
  });
  group('ConstrainMode (ADR 0050)', () {
    test('the pill cycles Free, Straight, Diagonal, Isometric and back', () {
      expect(ConstrainMode.free.next, ConstrainMode.straight);
      expect(ConstrainMode.straight.next, ConstrainMode.diagonal);
      expect(ConstrainMode.diagonal.next, ConstrainMode.isometric);
      expect(ConstrainMode.isometric.next, ConstrainMode.free);
    });
  });

  group('snapToIsometric (ADR 0055)', () {
    test('a drag near a 2:1 slope lands exactly on it, in all four quadrants', () {
      expect(snapToIsometric(const Offset(20, 10)), const Offset(20, 10));
      expect(snapToIsometric(const Offset(21, 8)), const Offset(20, 10));
      expect(snapToIsometric(const Offset(-21, 8)), const Offset(-20, 10));
      expect(snapToIsometric(const Offset(21, -8)), const Offset(20, -10));
      expect(snapToIsometric(const Offset(-21, -8)), const Offset(-20, -10));
    });
    test('every slope result is a whole multiple of (2, 1)', () {
      for (var x = -30; x <= 30; x++) {
        for (var y = -30; y <= 30; y++) {
          // Sub-pixel input too: geared drags and raw endpoints are not whole pixels.
          final s = snapToIsometric(Offset(x + 0.37, y - 0.21));
          if (s.dx == 0) continue; // vertical, or too short to leave the origin
          expect(s.dy, s.dy.roundToDouble(), reason: '$x,$y');
          expect(s.dx.abs(), 2 * s.dy.abs(), reason: '$x,$y');
        }
      }
    });
    test('a steep drag is vertical and keeps its reach', () {
      expect(snapToIsometric(const Offset(3, -40)), const Offset(0, -40));
      expect(snapToIsometric(const Offset(-2.5, 17.25)), const Offset(0, 17.25));
    });
    test('the slope gives way to the vertical at their bisector (tan = the golden ratio)', () {
      expect(snapToIsometric(const Offset(10, 16)).dx, isNot(0)); // 16/10 < 1.618
      expect(snapToIsometric(const Offset(10, 17)).dx, 0); // 17/10 > 1.618
    });
    test('there is no horizontal: a level drag takes the downward slope', () {
      expect(snapToIsometric(const Offset(10, 0)), const Offset(8, 4));
      expect(snapToIsometric(const Offset(10, -1)), const Offset(8, -4));
    });
    test('zero stays zero', () {
      expect(snapToIsometric(Offset.zero), Offset.zero);
      expect(snapToIsometric(Offset.zero, pixelSpan: true), Offset.zero);
    });

    // The engine's line (crates/engine/src/raster.rs `line`), ported: the rows it plots.
    List<int> rowRuns(int x1, int y1) {
      var x0 = 0, y0 = 0;
      final dx = x1.abs(), dy = -y1.abs();
      final sx = x1 > 0 ? 1 : -1, sy = y1 > 0 ? 1 : -1;
      var err = dx + dy;
      final runs = <int, int>{};
      while (true) {
        runs[y0] = (runs[y0] ?? 0) + 1;
        if (x0 == x1 && y0 == y1) break;
        final e2 = 2 * err;
        if (e2 >= dy) {
          err += dy;
          x0 += sx;
        }
        if (e2 <= dx) {
          err += dx;
          y0 += sy;
        }
      }
      return runs.values.toList();
    }

    test('pixelSpan: a Line endpoint draws even two-pixel steps, whatever the drag', () {
      for (var x = -40; x <= 40; x++) {
        for (var y = -24; y <= 24; y++) {
          final s = snapToIsometric(Offset(x + 0.5, y + 0.5), pixelSpan: true);
          if (s.dx == 0) continue; // vertical
          expect(s.dx.abs(), 2 * s.dy.abs() + 1, reason: '$x,$y -> $s');
          expect(rowRuns(s.dx.toInt(), s.dy.toInt()), everyElement(2), reason: '$x,$y -> $s');
        }
      }
    });
    test('pixelSpan: the plain (2k, k) delta would not (which is why Lines differ)', () {
      expect(rowRuns(8, 4), [1, 2, 2, 2, 2]);
      expect(snapToIsometric(const Offset(8, 4), pixelSpan: true), const Offset(9, 4));
    });
    test('pixelSpan: the shortest slope Line is one two-pixel step', () {
      expect(snapToIsometric(const Offset(1, 0), pixelSpan: true), const Offset(1, 0));
      expect(snapToIsometric(const Offset(-1.2, 0.3), pixelSpan: true), const Offset(-1, 0));
    });
  });

  group('constrainTotal', () {
    test('Free leaves the total alone', () {
      expect(constrainTotal(const Offset(9, -4), ConstrainMode.free), const Offset(9, -4));
    });
    test('Straight is the axis lock', () {
      expect(constrainTotal(const Offset(9, -4), ConstrainMode.straight), const Offset(9, 0));
      expect(constrainTotal(const Offset(3, -14), ConstrainMode.straight), const Offset(0, -14));
    });
    test('Straight never lands on a diagonal, however close the drag is to one', () {
      expect(constrainTotal(const Offset(10, 10), ConstrainMode.straight), const Offset(10, 0));
      expect(constrainTotal(const Offset(-10, 11), ConstrainMode.straight), const Offset(0, 11));
    });
    test('Diagonal keeps an axis drag on its axis', () {
      final s = constrainTotal(const Offset(40, 3), ConstrainMode.diagonal);
      expect(s.dy, closeTo(0, 1e-9));
      expect(s.dx, closeTo(40, 1e-9));
    });
    test('Diagonal gives a 45° drag equal components, which round to the same pixel count', () {
      for (final v in const [Offset(10, 13), Offset(-10, 13), Offset(10, -13), Offset(-10, -13)]) {
        final s = constrainTotal(v, ConstrainMode.diagonal);
        expect(s.dx.abs(), closeTo(s.dy.abs(), 1e-9), reason: '$v');
        expect(s.dx.round().abs(), s.dy.round().abs(), reason: '$v');
        expect(s.dx.sign, v.dx.sign, reason: '$v');
        expect(s.dy.sign, v.dy.sign, reason: '$v');
      }
    });
    test('zero stays zero in every mode', () {
      for (final m in ConstrainMode.values) {
        expect(constrainTotal(Offset.zero, m), Offset.zero, reason: '$m');
      }
    });
  });

  group('constrainEndpoint', () {
    const anchor = Offset(5, 9);
    test('Free returns the endpoint as dragged', () {
      expect(constrainEndpoint(anchor, const Offset(25, 12), ConstrainMode.free), const Offset(25, 12));
    });
    test('Straight levels the endpoint with its anchor', () {
      expect(constrainEndpoint(anchor, const Offset(25, 12), ConstrainMode.straight), const Offset(25, 9));
      expect(constrainEndpoint(anchor, const Offset(7, -20), ConstrainMode.straight), const Offset(5, -20));
    });
    test('Diagonal is the octant snap around the anchor', () {
      final s = constrainEndpoint(anchor, const Offset(15, 21), ConstrainMode.diagonal);
      final o = snapToOctant(anchor, const Offset(15, 21));
      expect(s.dx, closeTo(o.dx, 1e-9));
      expect(s.dy, closeTo(o.dy, 1e-9));
      expect(s.dx - anchor.dx, closeTo(s.dy - anchor.dy, 1e-9));
    });
    test('Isometric puts the endpoint on a 2:1 slope from the anchor', () {
      expect(constrainEndpoint(anchor, const Offset(25, 20), ConstrainMode.isometric), const Offset(25, 19));
      expect(constrainEndpoint(anchor, const Offset(6, -30), ConstrainMode.isometric), const Offset(5, -30));
    });
    test('Isometric with pixelSpan (a Line) reaches one pixel further across', () {
      expect(constrainEndpoint(anchor, const Offset(25, 20), ConstrainMode.isometric, pixelSpan: true),
          const Offset(26, 19));
    });
  });
}
