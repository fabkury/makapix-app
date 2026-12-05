// The pixel-tap-symbol: the picture on the row-1 Pixel tap chip (ADR 0067), which has no word.
// A dashed circle (the brush, whatever its Size) around one solid square (the pixel a tap
// paints). User pick 2026-12-05, over a tapping hand, a pixel with tap rings, and "1px".
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The pixel-tap-symbol: a one-color drawing of a pixel inside a dashed brush outline.
class PixelTapSymbol extends StatelessWidget {
  const PixelTapSymbol({super.key, this.size = 20, this.color = Colors.white});

  /// The side of the symbol's square box, in logical px.
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        key: const ValueKey('pixel-tap-symbol'),
        size: Size.square(size),
        painter: PixelTapSymbolPainter(color),
      );
}

/// Paints the symbol in a 24×24 design box scaled to the paint size.
class PixelTapSymbolPainter extends CustomPainter {
  const PixelTapSymbolPainter(this.color);

  final Color color;

  static const _center = Offset(12, 12);
  static const _radius = 9.6;
  static const _dashes = 10;
  static const _pixel = 6.0; // the side of the solid square

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7;
    // Ten short arcs with equal gaps: reads as a dashed outline down to 13 px.
    const step = 2 * math.pi / _dashes;
    final ring = Rect.fromCircle(center: _center, radius: _radius);
    for (var i = 0; i < _dashes; i++) {
      canvas.drawArc(ring, i * step, step * 0.42, false, stroke);
    }
    canvas.drawRect(
      Rect.fromCenter(center: _center, width: _pixel, height: _pixel),
      Paint()..color = color,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PixelTapSymbolPainter old) => old.color != color;
}
