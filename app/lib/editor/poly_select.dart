// The Select tool's Poly mode: the pixels a polygon Draft would select.
//
// The Draft lives in the shell (corners are placed and adjusted before anything reaches the
// engine), so its preview has to trace the pixels the engine will select at Commit. This is a
// line-for-line twin of the engine's `raster::polygon_filled` (even-odd scanline fill sampled at
// pixel centers), including its single-precision arithmetic: every intermediate is rounded to
// f32 exactly where the Rust code holds an f32, and the corners carry the storage origin the
// engine adds (`Session::clamp_pointer`), because that offset changes how the sums round.
import 'dart:typed_data';

final Float32List _f32 = Float32List(1);

double _f(double v) {
  _f32[0] = v;
  return _f32[0];
}

/// The canvas cells (`y * w + x`) inside the polygon whose corners are [pts] (canvas pixel
/// coordinates, in order; the outline closes from the last corner back to the first), clipped to
/// the `w`×`h` canvas. Fewer than three corners select nothing, as in the engine.
Set<int> polygonSelectCells(List<(int, int)> pts, int w, int h) {
  final cells = <int>{};
  if (pts.length < 3 || w <= 0 || h <= 0) return cells;
  // Storage coordinates: the engine clamps a pointer to one canvas of margin, then adds the
  // gutter origin (one canvas per side).
  final xs = [for (final p in pts) p.$1.clamp(-w, 2 * w) + w];
  final ys = [for (final p in pts) p.$2.clamp(-h, 2 * h) + h];
  var minY = ys[0], maxY = ys[0];
  for (final y in ys) {
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }
  // Only the rows the canvas shows (storage rows h .. 2h-1).
  final y0 = minY < h ? h : minY, y1 = maxY > 2 * h - 1 ? 2 * h - 1 : maxY;
  final hits = <double>[];
  for (var y = y0; y <= y1; y++) {
    final yf = y + 0.5;
    hits.clear();
    for (var i = 0; i < xs.length; i++) {
      final j = (i + 1) % xs.length;
      final ya = ys[i].toDouble(), yb = ys[j].toDouble();
      if ((ya <= yf && yb > yf) || (yb <= yf && ya > yf)) {
        final t = _f((yf - ya) / (yb - ya));
        hits.add(_f(xs[i] + _f(t * (xs[j] - xs[i]))));
      }
    }
    hits.sort();
    for (var i = 0; i + 1 < hits.length; i += 2) {
      var xa = hits[i].ceil() - w, xb = hits[i + 1].floor() - w;
      if (xa < 0) xa = 0;
      if (xb > w - 1) xb = w - 1;
      final row = (y - h) * w;
      for (var x = xa; x <= xb; x++) {
        cells.add(row + x);
      }
    }
  }
  return cells;
}
