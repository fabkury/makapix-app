// The Curve tool's geometry (ADR 0094): what each edit does to the points and their arms.
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/curve_shape.dart';

CurveShape _through(List<Offset> pts, {bool closed = false}) =>
    CurveShape([for (final p in pts) CurveNode(p)], closed: closed);

void _near(Offset a, Offset b, [double tol = 1e-6]) =>
    expect((a - b).distance, lessThan(tol), reason: '$a is not $b');

/// Whether the two arms of point [i] point opposite ways.
bool _straightThrough(CurveShape c, int i) {
  final a = c.arm(i, -1)!, b = c.arm(i, 1)!;
  return (a.dx * b.dy - a.dy * b.dx).abs() < 1e-6 * a.distance * b.distance + 1e-9 && a.dx * b.dx + a.dy * b.dy < 0;
}

void main() {
  test('two points make a straight line', () {
    final c = _through(const [Offset(0, 0), Offset(12, 6)]);
    _near(c.pointAt(0, 0.5), const Offset(6, 3));
    expect(c.dslArgs, '0,0,64,32,128,64,192,96');
    expect(_through(const [Offset(2, 3)]).dslArgs, '32,48');
  });

  test('four even points closed come out round', () {
    final c = _through(const [Offset(10, 0), Offset(0, 10), Offset(-10, 0), Offset(0, -10)], closed: true);
    for (var i = 0; i < 4; i++) {
      for (var k = 0; k <= 10; k++) {
        expect(c.pointAt(i, k / 10).distance, closeTo(10, 0.02));
      }
    }
  });

  test('three points make an arc, ends included', () {
    final c = _through(const [Offset(-10, 0), Offset(0, -10), Offset(10, 0)]);
    for (var k = 0; k <= 10; k++) {
      expect(c.pointAt(0, k / 10).distance, closeTo(10, 0.02));
    }
  });

  test('a pull keeps the curve under the finger, wherever it was grabbed', () {
    final c = _through(const [Offset(0, 0), Offset(30, 0)]);
    for (final t in [0.15, 0.3, 0.5, 0.7, 0.85]) {
      const d = Offset(2, 9);
      _near(c.pulled(0, t, d).pointAt(0, t), c.pointAt(0, t) + d, 1e-9);
    }
    // The middle bends both sides alike; a pull near an end bends mostly that end.
    final mid = c.pulled(0, 0.5, const Offset(0, 9));
    expect(mid.arm(0, 1)!.dy, closeTo(mid.arm(1, -1)!.dy, 1e-9));
    final near = c.pulled(0, 0.25, const Offset(0, 9));
    expect(near.arm(0, 1)!.dy, greaterThan(10 * near.arm(1, -1)!.dy));
  });

  test('pulling one stretch keeps the joins smooth', () {
    final c = _through(const [Offset(0, 0), Offset(10, 5), Offset(20, 0), Offset(30, 5)])
        .pulled(1, 0.5, const Offset(3, -12));
    expect(_straightThrough(c, 1), isTrue);
    expect(_straightThrough(c, 2), isTrue);
  });

  test('moving an end of a single curve turns and stretches the bend with it', () {
    final c = _through(const [Offset(0, 0), Offset(10, 0)]).pulled(0, 0.5, const Offset(0, 4));
    final turned = c.withPoint(1, const Offset(0, 20)); // a quarter turn, twice as long
    _near(turned.pointAt(0, 0.5), const Offset(-8, 10));
  });

  test('a corner breaks the smooth join, and going back restores it', () {
    final c = _through(const [Offset(0, 0), Offset(10, 10), Offset(20, 0)]);
    expect(_straightThrough(c, 1), isTrue);
    final corner = c.cornerToggled(1);
    expect(_straightThrough(corner, 1), isFalse);
    // At a corner an arm turns alone; at a smooth point it takes the other along.
    final other = corner.arm(1, 1)!;
    _near(corner.withArm(1, -1, const Offset(0, 5)).arm(1, 1)!, other);
    final smooth = c.withArm(1, -1, const Offset(0, 5));
    expect(_straightThrough(smooth, 1), isTrue);
    expect(_straightThrough(corner.cornerToggled(1), 1), isTrue);
  });

  test('a point added to a bent stretch keeps its course', () {
    final c = _through(const [Offset(0, 0), Offset(40, 0)]).pulled(0, 0.5, const Offset(0, 24));
    final s = c.split(0, 0.5);
    expect(s.length, 3);
    for (var k = 0; k <= 8; k++) {
      _near(s.pointAt(0, k / 8), c.pointAt(0, k / 16), 0.75); // the new point lands on a whole cell
    }
  });

  test('closing: a new stretch, or one end dropped on the other', () {
    final c = _through(const [Offset(0, 0), Offset(10, 0), Offset(10, 10), Offset(0, 1)]);
    expect(c.withClosed(true).stretches, 4);
    for (final gone in [0, 3]) {
      final j = c.endsJoined(gone);
      expect((j.closed, j.length, j.stretches), (true, 3, 3));
      expect(_straightThrough(j, 0), isTrue);
    }
    final pulled = c.pulled(0, 0.5, const Offset(0, -6)).pulled(2, 0.5, const Offset(-6, 0));
    for (final gone in [0, 3]) {
      final j = pulled.endsJoined(gone);
      expect(_straightThrough(j, gone == 0 ? 2 : 0), isTrue);
    }
    // The wire form of a loop ends where it began.
    final args = c.withClosed(true).dslArgs.split(',');
    expect(args.length, 2 + 6 * 4);
    expect(args.sublist(args.length - 2), args.sublist(0, 2));
  });

  test('a curve kept live opens as it was', () {
    List<int> chain(CurveShape c) => [for (final a in c.dslArgs.split(',')) int.parse(a)];
    final wave = _through(const [Offset(2, 20), Offset(10, 4), Offset(22, 18), Offset(30, 6)]);
    for (final c in [
      _through(const [Offset(3, 4)]),
      wave,
      wave.pulled(1, 0.5, const Offset(3, -7)),
      wave.cornerToggled(1),
      wave.cornerToggled(1).withArm(1, 1, const Offset(4, 4)),
      wave.withClosed(true),
      wave.withClosed(true).pulled(3, 0.4, const Offset(0, 9)),
      wave.withClosed(true).pulled(3, 0.4, const Offset(0, 9)).withClosed(false),
    ]) {
      final k = CurveShape.kept(c.nodeDigits, chain(c));
      expect((k.closed, k.length), (c.closed, c.length));
      // A free end leans on its neighbor's arm, which was kept to a sixteenth of a pixel.
      final was = chain(c), now = chain(k);
      for (var i = 0; i < was.length; i++) {
        expect((was[i] - now[i]).abs(), lessThan(3), reason: '${c.dslArgs} is not ${k.dslArgs}');
      }
      expect([for (final a in k.nodes) a.join], [for (final a in c.nodes) a.join]);
      // Arms nobody set are not set by the trip: they still follow their neighbors.
      for (var i = 0; i < c.length; i++) {
        for (final side in const [-1, 1]) {
          if (c.arm(i, side) == null) continue;
          final (own, back) = side < 0 ? (c.nodes[i].into, k.nodes[i].into) : (c.nodes[i].out, k.nodes[i].out);
          expect(back == null, own == null, reason: 'point $i side $side of ${c.nodeDigits}');
        }
      }
    }
    expect(wave.nodeDigits, '0000');
    expect(wave.pulled(1, 0.5, const Offset(3, -7)).nodeDigits, '0330');
    expect(wave.cornerToggled(1).nodeDigits, '0400');
  });

  test('a mapped curve runs where each of its points is sent', () {
    final c = _through(const [Offset(2, 20), Offset(10, 4), Offset(22, 18)]).cornerToggled(1);
    Offset f(Offset p) => Offset(2 * p.dx + 0.5 * p.dy - 3, 7 - p.dy); // a stretch, a skew, a flip
    final m = c.mapped(f);
    for (var i = 0; i < c.stretches; i++) {
      for (final t in const [0.0, 0.3, 0.5, 1.0]) {
        _near(m.pointAt(i, t), f(c.pointAt(i, t)));
      }
    }
    expect(m.nodes[1].join, CurveJoin.corner);
  });

  test('no sequence of edits breaks the numbers', () {
    final r = math.Random(7);
    Offset cell() => Offset(r.nextInt(65) - 1.0, r.nextInt(65) - 1.0);
    const box = Rect.fromLTRB(-128, -128, 192, 192);
    for (var n = 0; n < 300; n++) {
      var c = _through([cell()]);
      for (var k = 0; k < 30; k++) {
        final i = r.nextInt(c.length);
        switch (r.nextInt(8)) {
          case 0 || 1:
            if (!c.closed) c = c.grown(cell());
          case 2:
            c = c.withPoint(i, cell());
          case 3:
            if (c.stretches > 0) c = c.pulled(r.nextInt(c.stretches), 0.15 + 0.7 * r.nextDouble(), cell() - cell());
          case 4:
            if (c.stretches > 0) c = c.split(r.nextInt(c.stretches), 0.1 + 0.8 * r.nextDouble());
          case 5:
            if (c.length > 1) c = c.withClosed(!c.closed);
          case 6:
            c = c.cornerToggled(i);
          case 7:
            if (c.length > 2) c = c.closed ? c.without(i) : c.endsJoined(r.nextBool() ? 0 : c.length - 1);
        }
        c = c.armsWithin(box);
        for (final a in c.dslArgs.split(',')) {
          expect(int.parse(a).abs(), lessThan(10000));
        }
      }
    }
  });
}
