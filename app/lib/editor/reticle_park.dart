// Where the Precision reticle parks: the pure math behind turning Precision on and entering a
// tool that remembers it.
//
// The reticle used to park at the canvas center, which is off-screen whenever the view is zoomed
// into another part of the canvas. It now parks at the center of the VISIBLE canvas: the part of
// the canvas inside the canvas box under the current view transform. That equals the viewport
// center when the canvas covers the box, and the canvas center when the whole canvas is in view.
// Top-level and pure for testability (the drag_gear.dart precedent); pinned in
// reticle_park_test.dart.
import 'dart:ui';

/// The canvas-space span [lo, hi) of one axis that is on screen, clamped to the canvas.
/// [off] is the canvas origin in screen px, [scale] screen px per canvas px, [boxLen] the
/// canvas box length and [canvasLen] the canvas length in canvas px. When the canvas is
/// entirely off-screen on this axis both ends collapse onto the nearest canvas edge.
(double, double) _visibleSpan(double off, double scale, double boxLen, int canvasLen) {
  final lo = ((0 - off) / scale).clamp(0.0, canvasLen.toDouble());
  final hi = ((boxLen - off) / scale).clamp(0.0, canvasLen.toDouble());
  return (lo, hi);
}

/// The canvas cell at the center of the visible canvas. Always a valid cell; when no canvas is
/// on screen it is the cell nearest the canvas box.
(int, int) visibleCanvasCenter({
  required Size box,
  required double scale,
  required Offset canvasTopLeft,
  required int canvasW,
  required int canvasH,
}) {
  final (x0, x1) = _visibleSpan(canvasTopLeft.dx, scale, box.width, canvasW);
  final (y0, y1) = _visibleSpan(canvasTopLeft.dy, scale, box.height, canvasH);
  return (
    ((x0 + x1) / 2).floor().clamp(0, canvasW - 1),
    ((y0 + y1) / 2).floor().clamp(0, canvasH - 1),
  );
}

/// Whether the canvas cell ([x], [y]) is on screen, judged by the cell's center.
bool canvasCellVisible({
  required int x,
  required int y,
  required Size box,
  required double scale,
  required Offset canvasTopLeft,
}) {
  final sx = canvasTopLeft.dx + (x + 0.5) * scale;
  final sy = canvasTopLeft.dy + (y + 0.5) * scale;
  return sx >= 0 && sx <= box.width && sy >= 0 && sy <= box.height;
}
