// The slow-symbol: the picture that stands in for the word "Slow" on the row-1 chip that gears
// the draft drags down (ADR 0020). Two candidates sit side by side for now, a snail and a
// turtle (user decision 2026-12-02); the less liked one is to be removed later.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Which animal a [SlowGlyphPainter] draws.
enum SlowGlyph { snail, turtle }

/// The slow-symbol: one-color line drawings of a snail and a turtle, both facing right.
class SlowSymbol extends StatelessWidget {
  const SlowSymbol({super.key, this.size = 22, this.color = Colors.white});

  /// The side of each animal's square box, in logical px.
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget glyph(SlowGlyph g) => CustomPaint(
          key: ValueKey('slow-symbol-${g.name}'),
          size: Size.square(size),
          painter: SlowGlyphPainter(g, color),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      glyph(SlowGlyph.snail),
      SizedBox(width: size * 0.2),
      glyph(SlowGlyph.turtle),
    ]);
  }
}

/// Paints one animal in a 24×24 design box scaled to the paint size: round-capped outlines,
/// thinner lines for the inner detail, and filled dots for the eyes.
class SlowGlyphPainter extends CustomPainter {
  const SlowGlyphPainter(this.glyph, this.color);

  final SlowGlyph glyph;
  final Color color;

  static const _outline = 1.6;
  static const _detail = 1.15;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    final snail = glyph == SlowGlyph.snail;
    canvas.drawPath(snail ? _snailOutline() : _turtleOutline(), stroke..strokeWidth = _outline);
    canvas.drawPath(snail ? _snailDetail() : _turtleDetail(), stroke..strokeWidth = _detail);
    canvas.drawPath(snail ? _snailDots() : _turtleDots(), fill);
    canvas.restore();
  }

  // The snail's shell sits at (10, 11.2) on the back of its body.
  static const _shell = Offset(10, 11.2);
  static const _shellR = 6.6;

  // The body (a foot that tapers to a tail, a neck and a round head), the shell's rim and the
  // two eye stalks.
  static Path _snailOutline() {
    return Path()
      ..moveTo(1.4, 20.6)
      ..lineTo(18.4, 20.6)
      ..cubicTo(20.9, 20.6, 22.2, 18.2, 22.2, 14.8)
      ..cubicTo(22.2, 12.9, 21.3, 11.9, 20.2, 11.9)
      ..cubicTo(19.0, 11.9, 18.3, 12.9, 18.3, 14.3)
      ..cubicTo(18.3, 16.4, 17.4, 17.8, 15.4, 17.8)
      ..lineTo(5.6, 17.8)
      ..cubicTo(3.8, 17.8, 2.4, 19.0, 1.4, 20.6)
      ..addOval(Rect.fromCircle(center: _shell, radius: _shellR))
      ..moveTo(19.5, 12.0)
      ..lineTo(18.3, 8.2)
      ..moveTo(21.0, 12.1)
      ..lineTo(22.0, 8.6);
  }

  // The shell's whorl: a spiral from the center that runs out into the rim at the bottom.
  static Path _snailDetail() {
    final path = Path();
    const turns = 1.75, steps = 56;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final a = math.pi / 2 - (1 - t) * turns * 2 * math.pi;
      final r = _shellR * (0.1 + 0.9 * t);
      final x = _shell.dx + r * math.cos(a), y = _shell.dy + r * math.sin(a);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    // The mouth.
    path
      ..moveTo(20.6, 16.9)
      ..lineTo(21.7, 16.4);
    return path;
  }

  // The eyes, at the tips of the stalks.
  static Path _snailDots() {
    return Path()
      ..addOval(Rect.fromCircle(center: const Offset(18.3, 8.0), radius: 1.0))
      ..addOval(Rect.fromCircle(center: const Offset(22.0, 8.4), radius: 1.0));
  }

  // The shell's dome and rim, the neck and head, two legs and the tail.
  static Path _turtleOutline() {
    return Path()
      ..moveTo(3.4, 15)
      ..cubicTo(3.4, 5.6, 17.6, 5.6, 17.6, 15)
      ..addRRect(RRect.fromLTRBR(2.6, 15, 18.4, 16.9, const Radius.circular(0.95)))
      // The neck and head.
      ..moveTo(17.3, 12.4)
      ..cubicTo(18.4, 11.6, 19.0, 9.9, 20.6, 9.9)
      ..cubicTo(21.9, 9.9, 22.6, 10.8, 22.6, 11.8)
      ..cubicTo(22.6, 12.9, 21.8, 13.6, 20.7, 13.7)
      ..cubicTo(19.7, 13.8, 19.2, 14.5, 18.4, 15.2)
      // The hind leg and the front leg.
      ..moveTo(4.9, 17.0)
      ..lineTo(4.5, 20.6)
      ..lineTo(7.3, 20.6)
      ..lineTo(7.7, 17.0)
      ..moveTo(13.0, 17.0)
      ..lineTo(13.4, 20.6)
      ..lineTo(16.2, 20.6)
      ..lineTo(15.8, 17.0)
      // The tail.
      ..moveTo(2.6, 16.0)
      ..lineTo(1.1, 17.3);
  }

  // The shell's plates.
  static Path _turtleDetail() {
    return Path()
      ..moveTo(8.2, 14.6)
      ..lineTo(7.6, 9.6)
      ..moveTo(12.8, 14.6)
      ..lineTo(13.4, 9.6)
      ..moveTo(7.9, 12.1)
      ..lineTo(13.1, 12.1)
      ..moveTo(3.9, 12.1)
      ..lineTo(7.9, 12.1)
      ..moveTo(13.1, 12.1)
      ..lineTo(17.1, 12.1);
  }

  // The eye.
  static Path _turtleDots() {
    return Path()..addOval(Rect.fromCircle(center: const Offset(20.7, 11.3), radius: 0.65));
  }

  @override
  bool shouldRepaint(SlowGlyphPainter old) => old.glyph != glyph || old.color != color;
}
