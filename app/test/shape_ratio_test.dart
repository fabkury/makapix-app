// Lock ratio on a turned figure Draft (editor/shape_ratio.dart): the pure math of a corner drag
// of a Shape the rotate handle has turned. No engine binary, no widget pumping (the
// drag_gear_test.dart precedent).
//
// The report it answers (user, 2026-12-28): a circle drawn with Lock ratio at 1.00 and turned 20
// degrees jumped to a turned oval the moment a corner was touched, and the corner jumped out
// from under the finger. The lock measured width and height along the canvas axes.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/shape_ratio.dart';

double _rad(double deg) => deg * math.pi / 180;

Offset _turn(Offset p, Offset c, double ang) {
  final d = p - c, cs = math.cos(ang), sn = math.sin(ang);
  return Offset(c.dx + d.dx * cs - d.dy * sn, c.dy + d.dx * sn + d.dy * cs);
}

/// The figure's own half-extents, read as the engine and `_turnedCircleBox` read them: the
/// vector from the center to a corner, turned back by the angle.
(double, double) _ownHalf(Offset a, Offset b, double rot) {
  final c = (a + b) / 2, v = b - c;
  final cs = math.cos(rot), sn = math.sin(rot);
  return ((cs * v.dx + sn * v.dy).abs(), (-sn * v.dx + cs * v.dy).abs());
}

bool _whole(double v) => (v - v.roundToDouble()).abs() < 1e-6;

/// Whether the shell would send this turned Draft as the circle it is (ADR 0102): a square own
/// box whose unturned corners are whole pixels.
bool _isExactCircle(Offset a, Offset b, double rot) {
  final (hw, hh) = _ownHalf(a, b, rot);
  final c = (a + b) / 2;
  return (hw - hh).abs() < 1e-6 && [c.dx - hw, c.dy - hw, c.dx + hw, c.dy + hw].every(_whole);
}

void main() {
  // A 21 px circle (corners 20 apart) drawn unturned, then turned about its center.
  const a0 = Offset(10, 10), b0 = Offset(30, 30);
  final center = (a0 + b0) / 2;

  group('a turned circle, Lock ratio 1.00', () {
    test('touching a corner changes nothing', () {
      for (final deg in [20.0, -33.0, 45.0, 90.0, 137.5, 180.0]) {
        final rot = _rad(deg);
        final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
        final (na, nb) = ratioedTurnedEnds(a, b, rot, 1.0, circle: true);
        expect((na - a).distance, lessThan(1e-6), reason: '$deg: the anchor stays');
        expect((nb - b).distance, lessThan(1e-6), reason: '$deg: the corner stays under the finger');
        expect(_isExactCircle(na, nb, rot), isTrue, reason: '$deg');
      }
    });

    test('the canvas-axis rule this replaces threw the corner about 14 px away', () {
      // What the lock did before: a square box along the canvas axes from the fixed corner.
      final rot = _rad(20);
      final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
      final d = b - a, reach = math.max(d.dx.abs(), d.dy.abs());
      final old = a + Offset(d.dx < 0 ? -reach : reach, d.dy < 0 ? -reach : reach);
      expect((old - b).distance, greaterThan(13));
      final (hw, hh) = _ownHalf(a, old, rot);
      expect(hw / hh, greaterThan(2), reason: 'and left an oval more than twice as wide as tall');
    });

    test('dragging a corner keeps a circle on whole pixels, the corner near the finger', () {
      final rot = _rad(20);
      final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
      final diag = (b - a) / (b - a).distance;
      for (var t = -12.0; t <= 40.0; t += 0.37) {
        // The finger slides along the circle's own diagonal, a little off it.
        final finger = b + diag * t + Offset(-diag.dy, diag.dx) * 0.3;
        final (na, nb) = ratioedTurnedEnds(a, finger, rot, 1.0, circle: true);
        expect(_isExactCircle(na, nb, rot), isTrue, reason: 't=$t');
        expect((na - a).distance, lessThan(0.71), reason: 't=$t: the fixed corner moves under a pixel');
        expect((nb - finger).distance, lessThan(1.6), reason: 't=$t: the corner follows the finger');
      }
    });

    test('the fixed corner does not creep over a long drag', () {
      final rot = _rad(20);
      final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
      final diag = (b - a) / (b - a).distance;
      // Every move is measured from the corner as it was when the drag began.
      var worst = 0.0;
      for (var i = 0; i < 400; i++) {
        final (na, _) = ratioedTurnedEnds(a, b + diag * (30 * math.sin(i * 0.1)), rot, 1.0, circle: true);
        worst = math.max(worst, (na - a).distance);
      }
      expect(worst, lessThan(0.71));
    });

    test('a drag through the fixed corner flips the circle to its other side', () {
      final rot = _rad(20);
      final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
      final (na, nb) = ratioedTurnedEnds(a, a - (b - a) * 0.5, rot, 1.0, circle: true);
      expect(_isExactCircle(na, nb, rot), isTrue);
      final (hw, _) = _ownHalf(na, nb, rot);
      expect(hw, closeTo(5.0, 1e-9));
      expect(((na + nb) / 2 - a).distance, greaterThan(6), reason: 'the circle left the far side');
    });
  });

  group('any other turned figure', () {
    test('the fixed corner is exactly kept and the own box holds the ratio in whole pixels', () {
      for (final (deg, ratio) in [(30.0, 2.0), (-70.0, 0.5), (20.0, 1.0), (200.0, 3.0)]) {
        final rot = _rad(deg);
        // An own box (12 x ratio) wide and 12 tall, turned; then a drag that would leave the ratio.
        final c = const Offset(50, 40);
        final a = _turn(c - Offset(6 * ratio, 6), c, rot), b = _turn(c + Offset(6 * ratio, 6), c, rot);
        final (na0, nb0) = ratioedTurnedEnds(a, b, rot, ratio);
        expect(na0, a);
        expect((nb0 - b).distance, lessThan(1e-6), reason: '$deg: a touch changes nothing');
        final (na, nb) = ratioedTurnedEnds(a, b + const Offset(7.3, -2.2), rot, ratio);
        expect(na, a, reason: 'the anchor is returned untouched');
        final (hw, hh) = _ownHalf(na, nb, rot);
        expect(_whole(2 * hw) && _whole(2 * hh), isTrue, reason: '$deg: own size ${2 * hw} x ${2 * hh}');
        // Each side is rounded on its own, as the unturned lock rounds its corner.
        expect((2 * hw - 2 * hh * ratio).abs(), lessThanOrEqualTo(0.5 + 0.5 * ratio + 1e-6), reason: '$deg: $ratio to 1');
      }
    });

    test('a square that is not a circle keeps its anchor (no whole-pixel nudge)', () {
      final rot = _rad(20);
      final a = _turn(a0, center, rot), b = _turn(b0, center, rot);
      final (na, _) = ratioedTurnedEnds(a, b + const Offset(5, 9), rot, 1.0);
      expect(na, a);
    });

    test('with no turn it is the unturned rule: a whole-pixel box from the fixed corner', () {
      final (na, nb) = ratioedTurnedEnds(a0, const Offset(33.4, 18), 0, 2.0);
      expect(na, a0);
      expect(nb, const Offset(33, 22)); // 23.4 wide reaches further than 8 tall: 23 x 12
      final (_, nc) = ratioedTurnedEnds(a0, const Offset(4, 29.6), 0, 1.0);
      expect(nc, const Offset(-10, 30)); // up-left quadrant keeps its signs
    });

    test('a ratio of zero or less counts as 1', () {
      final (_, nb) = ratioedTurnedEnds(a0, const Offset(20, 14), 0, 0);
      expect(nb, const Offset(20, 20));
    });
  });
}
