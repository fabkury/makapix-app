// What the shell draws for the Text tool on top of the canvas (ADR 0039). The glyph pixels
// themselves are NOT here: the engine previews them inside the composite, exactly as a commit
// would write them. These painters add the things that are never pixels — the Text Draft's
// box, its Wrap-width handle, and the Missing-glyph markers — plus the mask sample the font
// picker shows.
// l10n-ignore-file: no display text.
import 'package:flutter/material.dart';

import 'text_layout.dart';

/// The Text Draft's chrome, in SCREEN space: an outline around the layout box, a round handle
/// on its right edge (drag it to set the Wrap width), and a hollow amber box wherever the Font
/// cannot draw a character. Positions are canvas pixels; [scale]/[off] are the view transform.
class TextDraftPainter extends CustomPainter {
  const TextDraftPainter({
    required this.box,
    required this.markers,
    required this.wrapped,
    required this.handleDy,
    required this.scale,
    required this.off,
  });

  /// The layout box in canvas pixels.
  final Rect box;

  /// The Missing-glyph markers in canvas pixels.
  final List<Rect> markers;

  /// Whether the box has a Wrap width (a solid edge) or follows the text (a dashed one).
  final bool wrapped;

  /// How far below the box's top the handle sits, in canvas pixels: the middle of the FIRST
  /// line, so a tall wrapped text keeps its handle where the artist started, on screen.
  final double handleDy;
  final double scale;
  final Offset off;

  /// The radius of the Wrap-width handle, and the screen-space slop a finger gets around it.
  static const double handleRadius = 7, handleSlop = 22;

  /// The outline is drawn this many screen pixels outside the box, so it never covers ink that
  /// touches the box's edge.
  static const double outlineGap = 2;

  /// The handle's center in screen space — shared with the drag hit-test.
  static Offset handleCenter(Rect box, double handleDy, double scale, Offset off) =>
      Offset(off.dx + box.right * scale + outlineGap, off.dy + (box.top + handleDy) * scale);

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    final r = Rect.fromLTRB(
            off.dx + box.left * scale, off.dy + box.top * scale, off.dx + box.right * scale, off.dy + box.bottom * scale)
        .inflate(outlineGap);
    final halo = Paint()
      ..color = Colors.black54
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final line = Paint()
      ..color = const Color(0xFF4DA3FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (wrapped) {
      canvas.drawRect(r, halo);
      canvas.drawRect(r, line);
    } else {
      _dashedRect(canvas, r, halo);
      _dashedRect(canvas, r, line);
    }
    final amberHalo = Paint()
      ..color = Colors.black87
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final amber = Paint()
      ..color = const Color(0xFFFFB300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in markers) {
      final mr = Rect.fromLTRB(
              off.dx + m.left * scale, off.dy + m.top * scale, off.dx + m.right * scale, off.dy + m.bottom * scale)
          .deflate(0.75);
      canvas.drawRect(mr, amberHalo);
      canvas.drawRect(mr, amber);
    }
    final c = handleCenter(box, handleDy, scale, off);
    canvas.drawCircle(c, handleRadius, Paint()..color = Colors.black);
    canvas.drawCircle(c, handleRadius - 1.5, Paint()..color = const Color(0xFF4DA3FF));
    canvas.drawCircle(c, 2, Paint()..color = Colors.white);
  }

  static void _dashedRect(Canvas canvas, Rect r, Paint p) {
    const dash = 5.0, gap = 4.0;
    void seg(Offset a, Offset b) {
      final len = (b - a).distance;
      if (len <= 0) return;
      final dir = (b - a) / len;
      for (var t = 0.0; t < len; t += dash + gap) {
        final e = t + dash < len ? t + dash : len;
        canvas.drawLine(a + dir * t, a + dir * e, p);
      }
    }

    seg(r.topLeft, r.topRight);
    seg(r.topRight, r.bottomRight);
    seg(r.bottomRight, r.bottomLeft);
    seg(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(TextDraftPainter old) =>
      old.box != box ||
      old.markers != markers ||
      old.wrapped != wrapped ||
      old.handleDy != handleDy ||
      old.scale != scale ||
      old.off != off;
}

/// The rectangle a drag is sweeping out before any Text Draft exists (a drag starts a Text
/// Draft with a Wrap width). Screen-space corners.
class TextBoxDragPainter extends CustomPainter {
  const TextBoxDragPainter(this.a, this.b);
  final Offset a, b;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromPoints(a, b);
    canvas.drawRect(
        r,
        Paint()
          ..color = Colors.black54
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
    canvas.drawRect(
        r,
        Paint()
          ..color = const Color(0xFF4DA3FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(TextBoxDragPainter old) => old.a != a || old.b != b;
}

/// A laid-out text drawn at [scale] logical pixels per font pixel, hard-edged: the font
/// picker's row sample. Sized by [sizeFor], which covers the layout box and everything that
/// sticks out of it: a Font's ink may reach past the line box its metrics declare (a descender
/// below it), and a Missing-glyph marker is as tall as the Font's nominal size, which can be
/// more than its ascent. Nothing is cut. Characters the Font lacks show the Text Draft's amber
/// Missing-glyph marker, so a row never hides a gap.
class TextSamplePainter extends CustomPainter {
  const TextSamplePainter(this.layout, {required this.scale, required this.color});
  final TextLayout layout;
  final double scale;
  final Color color;

  /// What the sample draws, in font pixels relative to the layout box's top-left: the box, the
  /// ink and the Missing-glyph markers together.
  static (int left, int top, int right, int bottom) extentOf(TextLayout layout) {
    var l = 0, t = 0, r = layout.boxWidth, b = layout.boxHeight;
    void add(int x, int y, int w, int h) {
      if (x < l) l = x;
      if (y < t) t = y;
      if (x + w > r) r = x + w;
      if (y + h > b) b = y + h;
    }

    final m = layout.mask;
    if (m != null) add(layout.maskX, layout.maskY, m.width, m.height);
    for (final k in layout.missing) {
      add(k.x, k.y, k.w, k.h);
    }
    return (l, t, r, b);
  }

  static Size sizeFor(TextLayout layout, double scale) {
    final (l, t, r, b) = extentOf(layout);
    return Size((r - l) * scale, (b - t) * scale);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final (left, top, _, _) = extentOf(layout);
    canvas.translate(-left * scale, -top * scale);
    _paintMarkers(canvas);
    final m = layout.mask;
    if (m == null) return;
    final paint = Paint()
      ..color = color
      ..isAntiAlias = false;
    for (var y = 0; y < m.height; y++) {
      var x = 0;
      while (x < m.width) {
        if (!m.get(x, y)) {
          x++;
          continue;
        }
        final start = x;
        while (x < m.width && m.get(x, y)) {
          x++;
        }
        canvas.drawRect(
            Rect.fromLTWH((layout.maskX + start) * scale, (layout.maskY + y) * scale, (x - start) * scale, scale), paint);
      }
    }
  }

  /// The same amber hollow box, dark halo underneath, that [TextDraftPainter] draws.
  void _paintMarkers(Canvas canvas) {
    if (layout.missing.isEmpty) return;
    final halo = Paint()
      ..color = Colors.black87
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final amber = Paint()
      ..color = const Color(0xFFFFB300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final r in layout.missing) {
      final mr = Rect.fromLTWH(r.x * scale, r.y * scale, r.w * scale, r.h * scale).deflate(0.75);
      canvas.drawRect(mr, halo);
      canvas.drawRect(mr, amber);
    }
  }

  @override
  bool shouldRepaint(TextSamplePainter old) => old.layout != layout || old.scale != scale || old.color != color;
}
