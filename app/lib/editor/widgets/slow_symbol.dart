// The slow-symbol: the picture that stands in for the word "Slow" on the row-1 chip that gears
// the draft drags down (ADR 0020). Two candidates sit side by side for now, a snail and a
// turtle (user decision 2026-12-02); the less liked one is to be removed later.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Which animal a [SlowGlyphPainter] draws.
enum SlowGlyph { snail, turtle }

/// The slow-symbol: one-color line drawings of a snail and a turtle, both facing right.
class SlowSymbol extends StatelessWidget {
  const SlowSymbol({super.key, this.size = 20, this.color = Colors.white});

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

/// Paints one animal in a 24×24 design box scaled to the paint size, with 2-unit round strokes
/// (the proportions of the custom tool icons).
class SlowGlyphPainter extends CustomPainter {
  const SlowGlyphPainter(this.glyph, this.color);

  final SlowGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(glyph == SlowGlyph.snail ? _snail() : _turtle(), p);
    canvas.restore();
  }

  // A spiral shell sitting on a flat foot; the neck rises at the right into two antennae.
  static Path _snail() {
    final path = Path();
    // The shell: 1.5 turns of an Archimedean spiral that ends at its bottom, on the foot.
    const cx = 10.0, cy = 12.0, rMax = 6.5, turns = 1.5;
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final a = math.pi / 2 - (1 - t) * turns * 2 * math.pi;
      final r = rMax * (0.12 + 0.88 * t);
      final x = cx + r * math.cos(a), y = cy + r * math.sin(a);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    // The foot, from the tail to the neck, then up to the head.
    path
      ..moveTo(2.5, 19.5)
      ..lineTo(17, 19.5)
      ..cubicTo(19.6, 19.5, 20.5, 17.5, 20.5, 14.5)
      // The antennae.
      ..moveTo(20.5, 14.5)
      ..lineTo(18.8, 10.5)
      ..moveTo(20.5, 14.5)
      ..lineTo(22.6, 11);
    return path;
  }

  // A domed shell in side view, with a head at the right, two legs and a short tail.
  static Path _turtle() {
    return Path()
      // The shell.
      ..moveTo(3.5, 16)
      ..cubicTo(3.5, 6.5, 17.5, 6.5, 17.5, 16)
      ..close()
      // The neck and head.
      ..moveTo(17.5, 14.5)
      ..lineTo(19, 13.6)
      ..addOval(Rect.fromCircle(center: const Offset(20.6, 12.6), radius: 1.7))
      // The legs.
      ..moveTo(6.8, 16)
      ..lineTo(6.2, 20)
      ..moveTo(14.2, 16)
      ..lineTo(14.8, 20)
      // The tail.
      ..moveTo(3.5, 16)
      ..lineTo(1.6, 17.2);
  }

  @override
  bool shouldRepaint(SlowGlyphPainter old) => old.glyph != glyph || old.color != color;
}
