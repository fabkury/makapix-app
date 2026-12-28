// The Select tool's Oval mode: the pixels an oval Draft would select.
//
// The Draft lives in the shell (its corners are dragged and adjusted before anything reaches the
// engine), so its preview has to trace the pixels the engine will select at Commit. This is a
// line-for-line twin of the engine's `raster::ellipse_insets` / `ellipse_filled` (ADR 0102: the
// midpoint ellipse of a pixel box, in whole numbers), the way poly_select.dart twins
// `polygon_filled`. Change both together. Until 2026-12-28 the preview kept the rule the engine
// had before ADR 0102 (a pixel is in when its center is within the radius), and showed an oval
// a pixel smaller all round than the one Commit selected. Pinned against the engine's own
// output in oval_select_test.dart.

/// The ellipse inscribed in a box of [w] x [h] whole pixels, as the left inset of each of its
/// [h] rows: row `i` covers the columns `inset[i] ..= w - 1 - inset[i]`.
///
/// The engine holds the error terms in 128 bits. Here they are Dart's 64-bit integers, which
/// hold them for any box a Draft can make: its sides are at most three canvases (12288 px), and
/// the terms then stay under 2^45.
List<int> ellipseInsets(int w, int h) {
  if (w < 1) w = 1;
  if (h < 1) h = 1;
  if (w >= h) return _insetsWide(w, h);
  // Traced on its side: `top[x]` is how far column `x` starts below the top of the box, and
  // it falls toward the middle column. A row starts at the first column that reaches it.
  final top = _insetsWide(h, w);
  final out = List<int>.filled(h, 0);
  var x = 0;
  while (top[x] > 0) {
    x++;
  }
  for (var i = 0; i < (h + 1) ~/ 2; i++) {
    while (x > 0 && top[x - 1] <= i) {
      x--;
    }
    out[i] = x;
    out[h - 1 - i] = x;
  }
  return out;
}

/// [ellipseInsets] for a box at least as wide as it is tall.
List<int> _insetsWide(int w, int h) {
  final inset = List<int>.filled(h, w);
  var a = w - 1;
  final b = h - 1;
  final odd = b & 1;
  var x0 = 0, x1 = w - 1;
  var dx = 4 * (1 - a) * b * b;
  var dy = 4 * (odd + 1) * a * a;
  var err = dx + dy + odd * a * a;
  var y0 = (b + 1) ~/ 2; // the lower of the two rows being stepped
  var y1 = y0 - odd; // the upper
  a *= 8 * a;
  final b8 = 8 * b * b;
  void put(int y, int x) {
    if (y >= 0 && y < h && x < inset[y]) inset[y] = x;
  }

  while (true) {
    put(y0, x0);
    put(y1, x0);
    final e2 = 2 * err;
    if (e2 <= dy) {
      y0++;
      y1--;
      dy += a;
      err += dy;
    }
    if (e2 >= dx || 2 * err > dy) {
      x0++;
      x1--;
      dx += b8;
      err += dx;
    }
    if (x0 > x1) break;
  }
  // A flat ellipse runs out of columns before it has reached its top and bottom rows.
  while (y0 - y1 < h - 1) {
    put(y0, x0 - 1);
    put(y1, x0 - 1);
    y0++;
    y1--;
  }
  return inset;
}

/// The canvas cells (`y * w + x`) of the oval inscribed in the pixel box of the two corners
/// ([ax], [ay]) and ([bx], [by]) (canvas pixel coordinates, either order), clipped to the
/// [w] x [h] canvas. The curve is that of the whole box, so a corner off the canvas still
/// curves as it will when selected.
Set<int> ovalSelectCells(int ax, int ay, int bx, int by, int w, int h) {
  final cells = <int>{};
  if (w <= 0 || h <= 0) return cells;
  final fx0 = ax < bx ? ax : bx, fx1 = ax < bx ? bx : ax;
  final fy0 = ay < by ? ay : by, fy1 = ay < by ? by : ay;
  final y0 = fy0 < 0 ? 0 : fy0, y1 = fy1 > h - 1 ? h - 1 : fy1;
  if (y1 < y0 || fx1 < 0 || fx0 > w - 1) return cells;
  final inset = ellipseInsets(fx1 - fx0 + 1, fy1 - fy0 + 1);
  for (var y = y0; y <= y1; y++) {
    final l = inset[y - fy0];
    final xa = fx0 + l < 0 ? 0 : fx0 + l, xb = fx1 - l > w - 1 ? w - 1 : fx1 - l;
    for (var x = xa; x <= xb; x++) {
      cells.add(y * w + x);
    }
  }
  return cells;
}
