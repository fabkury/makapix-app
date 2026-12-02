// The slow-symbol: the picture that stands in for the word "Slow" on the row-1 chip that gears
// the draft drags down (ADR 0020). It is a snail (user decision 2026-12-02; a turtle was tried
// beside it and dropped).
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The slow-symbol: a one-color line drawing of a snail facing right.
class SlowSymbol extends StatelessWidget {
  const SlowSymbol({super.key, this.size = 22, this.color = Colors.white});

  /// The side of the snail's square box, in logical px.
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        key: const ValueKey('slow-symbol'),
        size: Size.square(size),
        painter: SlowSymbolPainter(color),
      );
}

/// Paints the snail in a 24×24 design box scaled to the paint size: round-capped outlines,
/// thinner lines for the inner detail, and filled dots for the eyes.
class SlowSymbolPainter extends CustomPainter {
  const SlowSymbolPainter(this.color);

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
    canvas.drawPath(_outlinePath(), stroke..strokeWidth = _outline);
    canvas.drawPath(_detailPath(), stroke..strokeWidth = _detail);
    canvas.drawPath(_dotsPath(), Paint()..color = color);
    canvas.restore();
  }

  // The shell sits at (10, 11.2) on the back of the body.
  static const _shell = Offset(10, 11.2);
  static const _shellR = 6.6;

  // The body (a foot that tapers to a tail, a neck and a round head), the shell's rim and the
  // two eye stalks.
  static Path _outlinePath() {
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

  // The shell's whorl (a spiral from the center that runs out into the rim at the bottom) and
  // the mouth.
  static Path _detailPath() {
    final path = Path();
    const turns = 1.75, steps = 56;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final a = math.pi / 2 - (1 - t) * turns * 2 * math.pi;
      final r = _shellR * (0.1 + 0.9 * t);
      final x = _shell.dx + r * math.cos(a), y = _shell.dy + r * math.sin(a);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    path
      ..moveTo(20.6, 16.9)
      ..lineTo(21.7, 16.4);
    return path;
  }

  // The eyes, at the tips of the stalks.
  static Path _dotsPath() {
    return Path()
      ..addOval(Rect.fromCircle(center: const Offset(18.3, 8.0), radius: 1.0))
      ..addOval(Rect.fromCircle(center: const Offset(22.0, 8.4), radius: 1.0));
  }

  @override
  bool shouldRepaint(SlowSymbolPainter old) => old.color != color;
}
