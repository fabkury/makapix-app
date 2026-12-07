// Typed angle entry (user request 2026-12-01): the rotate handle's degree chip is a button, and
// a tap on it types the angle. These are its pure parts: what a typed text applies, what the
// readout then shows, and where the chip sits on the arm.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';

void main() {
  test('normalizeAngleDeg folds into the signed range the readout uses', () {
    expect(normalizeAngleDeg(0), 0);
    expect(normalizeAngleDeg(180), 180);
    expect(normalizeAngleDeg(-180), 180, reason: '180 and -180 are one angle; it reads 180');
    expect(normalizeAngleDeg(270), -90);
    expect(normalizeAngleDeg(-270), 90);
    expect(normalizeAngleDeg(360), 0);
    expect(normalizeAngleDeg(-360), 0);
    expect(normalizeAngleDeg(22.5), 22.5);
  });

  test('parseAngleEntry accepts any number, folded to the same angle, with at most one decimal', () {
    expect(parseAngleEntry('45'), 45);
    expect(parseAngleEntry(' 22.5 '), 22.5);
    expect(parseAngleEntry('22,5'), 22.5, reason: 'a decimal comma counts too');
    expect(parseAngleEntry('-90'), -90);
    expect(parseAngleEntry('270'), -90, reason: 'folded into the readout range');
    expect(parseAngleEntry('360'), 0);
    expect(parseAngleEntry('12.34'), 12.3, reason: 'rounded to one decimal');
    expect(parseAngleEntry('-0.04'), 0);
    expect(parseAngleEntry('-0.04')!.isNegative, isFalse, reason: 'never a negative zero');
    expect(parseAngleEntry('361'), 1);
    expect(parseAngleEntry('450'), 90);
    expect(parseAngleEntry('-630'), 90);
    expect(parseAngleEntry('1440'), 0);
    expect(parseAngleEntry('100000'), -80);
    expect(parseAngleEntry('-360.5'), -0.5);
    expect(parseAngleEntry(''), isNull);
    expect(parseAngleEntry('-'), isNull);
    expect(parseAngleEntry('abc'), isNull);
  });

  test('a dragged angle reads as a whole degree', () {
    expect(angleReadout(0), '0');
    expect(angleReadout(37.4 * math.pi / 180), '37');
    expect(angleReadout(-0.4 * math.pi / 180), '0', reason: 'never "-0"');
    expect(angleReadout(-math.pi / 2), '-90');
    expect(angleReadout(3 * math.pi / 2), '-90');
    expect(angleReadout(math.pi), '180');
  });

  test('a typed angle keeps its decimal only when it has one', () {
    double rad(double deg) => deg * math.pi / 180;
    expect(angleReadout(rad(22.5), typedDeg: 22.5), '22.5');
    expect(angleReadout(rad(45), typedDeg: 45), '45');
    expect(angleReadout(rad(-0.5), typedDeg: -0.5), '-0.5');
    // The engine keeps whole milliradians: the angle in force is a hair off the typed one.
    expect(angleReadout((rad(22.5) * 1000).round() / 1000, typedDeg: 22.5), '22.5');
    expect(angleReadout((rad(180) * 1000).round() / 1000, typedDeg: 180), '180');
    expect(angleReadout(-(rad(180) * 1000).round() / 1000, typedDeg: 180), '180');
  });

  test('a typed angle stops showing once the angle moves on', () {
    expect(angleReadout(37.4 * math.pi / 180, typedDeg: 22.5), '37');
    expect(angleReadout(0, typedDeg: 22.5), '0', reason: 'a fresh draft starts unrotated');
  });

  test('the chip sits above the middle of the arm, whichever way the arm points', () {
    const cs = Offset(100, 100);
    for (var deg = 0; deg < 360; deg += 15) {
      final a = deg * math.pi / 180;
      final ret = cs + Offset(math.cos(a), math.sin(a)) * 80;
      final chip = rotateChipCenter(cs, ret);
      final mid = (cs + ret) / 2;
      expect((chip - mid).distance, closeTo(17, 1e-6));
      expect(chip.dy, lessThanOrEqualTo(mid.dy + 1e-6), reason: 'upper side at $deg°');
    }
  });

  test('the painter reports the chip and the reticle it draws', () {
    // Scale 10, no offset: the box center (5,5) lands at screen (55,55); arm pinned to 40.
    const p = ShapeRotateHandlePainter(Offset(5, 5), Offset(8, 8), 0, 10, Offset.zero, arm: 40);
    expect(p.reticle, const Offset(95, 55));
    expect(p.chipCenter, const Offset(75, 38));
    const q = ShapeRotateHandlePainter(Offset(5, 5), Offset(8, 8), 0, 10, Offset.zero, arm: 40, typedDeg: 1.5);
    expect(q.shouldRepaint(p), isTrue, reason: 'a typed angle changes the readout');
  });
}
