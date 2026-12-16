import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../curve_shape.dart';
import '../keyboard/constrain.dart' show ConstrainMode;
import '../levels_math.dart';
import '../live/effect_model.dart' show FxTransform, TfHandles;

class CanvasPainter extends CustomPainter {
  final ui.Image? image;
  final double scale; // screen px per canvas px (view transform)
  final Offset off; // canvas top-left in screen px
  final double devicePixelRatio;
  CanvasPainter(this.image, this.scale, this.off, {this.devicePixelRatio = 1});

  /// Crisp pixels, until a canvas pixel is smaller than a screen pixel: picking one of several
  /// then drops whole lines of the art and shimmers as the view moves, so they are averaged
  /// instead (ADR 0092).
  static FilterQuality qualityFor(double scale, double devicePixelRatio) =>
      scale * devicePixelRatio < 1 ? FilterQuality.medium : FilterQuality.none;

  /// Checkerboard cell size in SCREEN (logical) pixels. Deliberately independent of [scale]:
  /// pixels the user paints grow and shrink with the zoom while true transparency always shows
  /// the same-sized checker — that contrast is what lets a painted gray checker pattern be told
  /// apart from actual transparent pixels.
  static const double checkerCell = 8;

  // One 2×2-cell tile, tiled by an ImageShader. Same two grays the engine used when it baked
  // the checker into the display buffer, for visual continuity. The shader is anchored to the
  // VIEWPORT (identity matrix), not the image: zooming moves the image origin on screen, so an
  // origin-anchored pattern darts around during a pinch — a perfectly still backdrop is what
  // reads as "not part of the drawing".
  /// Public so the Crop canvas page draws the very same checker under the document preview.
  static final Paint checkerPaint = _buildCheckerPaint();

  static Paint _buildCheckerPaint() {
    const c = checkerCell;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawRect(const Rect.fromLTWH(0, 0, c * 2, c * 2), Paint()..color = const Color(0xFFC8C8C8));
    final dark = Paint()..color = const Color(0xFFA0A0A0);
    canvas.drawRect(const Rect.fromLTWH(c, 0, c, c), dark);
    canvas.drawRect(const Rect.fromLTWH(0, c, c, c), dark);
    final tile = rec.endRecording().toImageSync((c * 2).toInt(), (c * 2).toInt());
    // Non-antialiased, like the artwork drawn over it: the image rect usually ends partway
    // through a device pixel, and an antialiased checker would tint that boundary pixel while
    // the artwork skips it — a thin band of checker along the edge of a fully opaque canvas.
    // Whoever draws artwork over this paint must draw it non-antialiased too.
    return Paint()
      ..isAntiAlias = false
      ..shader = ui.ImageShader(tile, TileMode.repeated, TileMode.repeated,
          Matrix4.identity().storage,
          filterQuality: FilterQuality.none);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (image == null) return;
    final iw = image!.width.toDouble(), ih = image!.height.toDouble();
    final dst = Rect.fromLTWH(off.dx, off.dy, iw * scale, ih * scale);
    // The transparency checker, under the artwork: fixed to the screen, clipped to the image.
    canvas.drawRect(dst, checkerPaint);
    final paint = Paint()
      ..filterQuality = qualityFor(scale, devicePixelRatio)
      ..isAntiAlias = false;
    canvas.drawImageRect(image!, Rect.fromLTWH(0, 0, iw, ih), dst, paint);
  }

  @override
  bool shouldRepaint(CanvasPainter old) =>
      old.image != image || old.scale != scale || old.off != off || old.devicePixelRatio != devicePixelRatio;
}

// Thin, animated marching-ants selection outline drawn in SCREEN space (so it stays a
// hairline regardless of how large the canvas pixels are scaled).
//
// The three ants painters take the editor's shared phase notifier (0..3, bumped ~5.7×/s by
// a Timer) as `repaint:` — NOT an Animation. A vsync-driven Animation forced a repaint per
// display frame for a 4-state effect; the notifier repaints only when the phase actually
// changes. [battery F2]
class OutlinePainter extends CustomPainter {
  final List<List<int>> edges; // [x1,y1,x2,y2,t] in canvas-corner coords
  final double scale; // screen px per canvas px (view transform)
  final Offset off; // canvas top-left in screen px
  final ValueListenable<int> phaseVN; // marching phase, 0..3
  OutlinePainter(this.edges, this.scale, this.off, this.phaseVN) : super(repaint: phaseVN);

  @override
  void paint(Canvas canvas, Size size) {
    if (edges.isEmpty || scale <= 0) return;
    final ox = off.dx, oy = off.dy;
    final phase = phaseVN.value; // 4-unit marching period
    final dark = <Offset>[];
    final light = <Offset>[];
    for (final e in edges) {
      final p1 = Offset(ox + e[0] * scale, oy + e[1] * scale);
      final p2 = Offset(ox + e[2] * scale, oy + e[3] * scale);
      if (((e[4] + phase) % 4) < 2) {
        dark..add(p1)..add(p2);
      } else {
        light..add(p1)..add(p2);
      }
    }
    final black = Paint()
      ..color = Colors.black
      ..strokeWidth = 1.4
      ..isAntiAlias = false;
    final white = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.4
      ..isAntiAlias = false;
    canvas.drawPoints(ui.PointMode.lines, dark, black);
    canvas.drawPoints(ui.PointMode.lines, light, white);
  }

  @override
  bool shouldRepaint(OutlinePainter old) =>
      old.edges != edges || old.scale != scale || old.off != off; // phase repaints via the notifier
}

/// The PRECISION-mode reticle footprint outline — deliberately distinct from the selection's
/// black/white marching ants ([OutlinePainter]) so an off-finger draw target is never mistaken for
/// a pixel selection. A continuous dark backing with amber dashes marching along it.
class CursorOutlinePainter extends CustomPainter {
  final List<List<int>> edges; // [x1,y1,x2,y2,t] in canvas-corner coords
  /// The mirrored ghost outlines (ADR 0026): the same footprint at every image of the reticle
  /// under the symmetry axis, drawn dimmer so the primary stays the eye's anchor. Empty when off.
  final List<List<int>> ghost;
  final double scale;
  final Offset off;
  final ValueListenable<int> phaseVN; // marching phase, 0..3 (see OutlinePainter)
  CursorOutlinePainter(this.edges, this.scale, this.off, this.phaseVN, {this.ghost = const []})
      : super(repaint: phaseVN);

  static const _amber = Color(0xFFFFC400);
  static const _ghostAmber = Color(0x88FFC400);

  @override
  void paint(Canvas canvas, Size size) {
    if ((edges.isEmpty && ghost.isEmpty) || scale <= 0) return;
    final ox = off.dx, oy = off.dy;
    final phase = phaseVN.value; // 4-unit marching period
    void draw(List<List<int>> es, Color dashColor, double backWidth) {
      if (es.isEmpty) return;
      final back = <Offset>[]; // full dark backing (continuous outline, for contrast)
      final dash = <Offset>[]; // amber dashes (the marching "on" segments)
      for (final e in es) {
        final p1 = Offset(ox + e[0] * scale, oy + e[1] * scale);
        final p2 = Offset(ox + e[2] * scale, oy + e[3] * scale);
        back..add(p1)..add(p2);
        if (((e[4] + phase) % 4) < 2) dash..add(p1)..add(p2);
      }
      canvas.drawPoints(
          ui.PointMode.lines, back, Paint()..color = Colors.black54..strokeWidth = backWidth..isAntiAlias = false);
      canvas.drawPoints(
          ui.PointMode.lines, dash, Paint()..color = dashColor..strokeWidth = 1.6..isAntiAlias = false);
    }
    draw(ghost, _ghostAmber, 1.6);
    draw(edges, _amber, 2.5);
  }

  @override
  bool shouldRepaint(CursorOutlinePainter old) =>
      old.edges != edges || old.ghost != ghost || old.scale != scale || old.off != off; // phase repaints via the notifier
}

/// The symmetry axis overlay (ADR 0026): a dashed line per active axis, in a hue no other
/// overlay uses (magenta — the ruler is cyan, the cursor amber, the draft ants cyan-on-dark,
/// the grid black). `hAxis` / `vAxis` are the resolved half-pixel sums `A` (`x' = A − x`), so the
/// line sits at `(A + 1) / 2` canvas units: through the middle of a pixel column when `A` is
/// even, on the boundary between two columns when `A` is odd. In Move-axis mode a fingertip
/// handle (ADR 0011's ring) marks the drag anchor: the axis midpoint, or the intersection.
class SymmetryAxisPainter extends CustomPainter {
  final int cols, rows; // canvas size in pixels
  final int? hAxis, vAxis; // half-pixel sums; null = that direction is not mirrored
  final double scale;
  final Offset off;
  final bool moving; // Move-axis mode: draw the handle
  final bool faint; // the line is hidden from the drawing tools (ADR 0089): dim dashes, no backing
  const SymmetryAxisPainter(this.cols, this.rows, this.hAxis, this.vAxis, this.scale, this.off,
      {this.moving = false, this.faint = false});

  static const magenta = Color(0xFFFF4FD8);
  static const handleRadius = 14.0;

  /// Screen x of the H axis line (null when H is off).
  static double? lineX(int? hAxis, double scale, Offset off) =>
      hAxis == null ? null : off.dx + (hAxis + 1) / 2 * scale;
  static double? lineY(int? vAxis, double scale, Offset off) =>
      vAxis == null ? null : off.dy + (vAxis + 1) / 2 * scale;

  /// Where the handle sits on screen (the intersection, or the midpoint of the single axis).
  static Offset? handleCenter(int cols, int rows, int? hAxis, int? vAxis, double scale, Offset off) {
    final x = lineX(hAxis, scale, off);
    final y = lineY(vAxis, scale, off);
    if (x == null && y == null) return null;
    return Offset(x ?? off.dx + cols * scale / 2, y ?? off.dy + rows * scale / 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || cols <= 0 || rows <= 0) return;
    final x0 = off.dx, y0 = off.dy;
    final right = x0 + cols * scale, bottom = y0 + rows * scale;
    final line = Paint()
      ..color = faint ? magenta.withValues(alpha: 0.4) : magenta
      ..strokeWidth = 1
      ..isAntiAlias = false;
    final back = Paint()
      ..color = Colors.black45
      ..strokeWidth = 3
      ..isAntiAlias = false;
    void dashed(Offset a, Offset b) {
      // 6-on / 4-off dashes along the segment, over a soft dark backing for contrast.
      final len = (b - a).distance;
      if (len <= 0) return;
      final dir = (b - a) / len;
      if (!faint) canvas.drawLine(a, b, back);
      var t = 0.0;
      while (t < len) {
        final e = math.min(t + 6, len);
        canvas.drawLine(a + dir * t, a + dir * e, line);
        t += 10;
      }
    }
    final lx = lineX(hAxis, scale, off);
    if (lx != null) dashed(Offset(lx, y0), Offset(lx, bottom));
    final ly = lineY(vAxis, scale, off);
    if (ly != null) dashed(Offset(x0, ly), Offset(right, ly));
    if (moving) {
      final c = handleCenter(cols, rows, hAxis, vAxis, scale, off);
      if (c != null) {
        canvas.drawCircle(c, handleRadius, Paint()..color = Colors.black45..style = PaintingStyle.fill);
        canvas.drawCircle(
            c,
            handleRadius,
            Paint()
              ..color = magenta
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
        canvas.drawCircle(c, 2.5, Paint()..color = magenta);
      }
    }
  }

  @override
  bool shouldRepaint(SymmetryAxisPainter o) =>
      o.cols != cols ||
      o.rows != rows ||
      o.hAxis != hAxis ||
      o.vAxis != vAxis ||
      o.scale != scale ||
      o.off != off ||
      o.moving != moving ||
      o.faint != faint;
}

/// Marching ants for an UNCOMMITTED selection draft (the Select Shape tool's draw → adjust → commit
/// flow). Deliberately a distinct cyan-on-dark identity from the committed selection's black/white
/// ants ([OutlinePainter]) — the two can show at once (existing selection + the draft about to be
/// combined into it), so the draft must never read as a live selection. The segments trace the exact
/// pixels the draft would select, so the preview matches what Commit produces (only the color differs).
class SelectionDraftPainter extends CustomPainter {
  final List<List<int>> edges; // [x1,y1,x2,y2,t] in canvas-corner coords
  final double scale;
  final Offset off;
  final ValueListenable<int> phaseVN; // marching phase, 0..3 (see OutlinePainter)
  SelectionDraftPainter(this.edges, this.scale, this.off, this.phaseVN)
      : super(repaint: phaseVN);

  static const _cyan = Color(0xFF00E5FF);

  @override
  void paint(Canvas canvas, Size size) {
    if (edges.isEmpty || scale <= 0) return;
    final ox = off.dx, oy = off.dy;
    final phase = phaseVN.value; // 4-unit marching period (matches the selection ants)
    final back = <Offset>[]; // continuous dark backing for contrast against any pixels
    final dash = <Offset>[]; // cyan dashes (the marching "on" segments)
    for (final e in edges) {
      final p1 = Offset(ox + e[0] * scale, oy + e[1] * scale);
      final p2 = Offset(ox + e[2] * scale, oy + e[3] * scale);
      back..add(p1)..add(p2);
      if (((e[4] + phase) % 4) < 2) dash..add(p1)..add(p2);
    }
    canvas.drawPoints(
        ui.PointMode.lines, back, Paint()..color = const Color(0xCC04323B)..strokeWidth = 2.5..isAntiAlias = false);
    canvas.drawPoints(
        ui.PointMode.lines, dash, Paint()..color = _cyan..strokeWidth = 1.6..isAntiAlias = false);
  }

  @override
  bool shouldRepaint(SelectionDraftPainter old) =>
      old.edges != edges || old.scale != scale || old.off != off; // phase repaints via the notifier
}

/// Screen-px radius of a figure/marquee endpoint handle's ring at the given zoom. Sized for a
/// fingertip, not a cursor (2026-08-30 — was 11–22 px and too easy to miss on a phone); the
/// lower clamp is the working size at pixel-scale zooms, the upper one stops it swallowing small
/// figures when zoomed far in.
double handleRadius(double scale) => (scale * 1.4).clamp(20.0, 32.0);

/// Grab radius for the same handle: the ring plus a little slack, so what the artist sees is
/// what they can grab. Used by every handle hit-test, so the ring and the hit zone never drift.
double handleGrabRadius(double scale) => handleRadius(scale) + 8.0;

/// Draggable endpoint markers for an uncommitted figure (Line/Rect/Ellipse/Gradient) or Select
/// marquee. Drawn in SCREEN space as a ringed target at each endpoint so it stays a constant
/// on-screen size and frames the pixel without hiding it.
class HandlePainter extends CustomPainter {
  final List<Offset> points; // endpoint positions in canvas-pixel coords (cell top-left)
  final double scale; // screen px per canvas px
  final Offset off; // canvas top-left in screen px
  const HandlePainter(this.points, this.scale, this.off);

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    final r = handleRadius(scale);
    final halo = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5
      ..isAntiAlias = true;
    final ring = Paint()
      ..color = const Color(0xFF4DA3FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..isAntiAlias = true;
    final dot = Paint()..color = Colors.white;
    for (final p in points) {
      final c = Offset(off.dx + (p.dx + 0.5) * scale, off.dy + (p.dy + 0.5) * scale);
      canvas.drawCircle(c, r, halo);
      canvas.drawCircle(c, r, ring);
      canvas.drawCircle(c, 2.5, dot);
    }
  }

  @override
  bool shouldRepaint(HandlePainter old) =>
      old.points != points || old.scale != scale || old.off != off;
}

/// Screen-px radius of a Poly draft corner marker. Smaller than [handleRadius]: a polygon has
/// many corners, often close together, and a press that misses them all must stay free to add
/// the next one. The first corner grows to the full handle once the outline can close
/// ([first]), because a tap on it commits.
double polyCornerRadius(double scale, {bool first = false}) =>
    first ? handleRadius(scale) : (scale * 0.8).clamp(11.0, 16.0);

/// Grab radius of a Poly draft corner: the marker plus a little slack.
double polyCornerGrabRadius(double scale, {bool first = false}) => polyCornerRadius(scale, first: first) + 8.0;

/// The Select tool's Poly draft: the outline through the corners placed so far (the closing edge
/// back to the first corner is dashed) and a ring on each corner. Drawn in SCREEN space over the
/// draft's cyan ants; corner positions are canvas cells and the outline runs through their centers.
class PolyDraftPainter extends CustomPainter {
  final List<Offset> points;
  final double scale;
  final Offset off;
  final int active; // index of the corner being dragged, or -1
  const PolyDraftPainter(this.points, this.scale, this.off, {this.active = -1});

  static const _cyan = Color(0xFF00E5FF);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || scale <= 0) return;
    final pts = [
      for (final p in points) Offset(off.dx + (p.dx + 0.5) * scale, off.dy + (p.dy + 0.5) * scale)
    ];
    final back = Paint()
      ..color = const Color(0xCC04323B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..isAntiAlias = true;
    final line = Paint()
      ..color = _cyan
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..isAntiAlias = true;
    if (pts.length >= 2) {
      final path = Path()..moveTo(pts[0].dx, pts[0].dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, back);
      canvas.drawPath(path, line);
    }
    if (pts.length >= 3) {
      // The edge that closes the outline: dashed, because no corner has been placed for it.
      final a = pts.last, b = pts.first;
      final len = (b - a).distance;
      if (len > 0) {
        final dir = (b - a) / len;
        const on = 5.0, gap = 4.0;
        final dashes = <Offset>[];
        for (var d = 0.0; d < len; d += on + gap) {
          dashes..add(a + dir * d)..add(a + dir * math.min(d + on, len));
        }
        canvas.drawPoints(ui.PointMode.lines, dashes, back);
        canvas.drawPoints(ui.PointMode.lines, dashes, line);
      }
    }
    final halo = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..isAntiAlias = true;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..isAntiAlias = true;
    final dot = Paint()..color = Colors.white;
    for (var i = 0; i < pts.length; i++) {
      final first = i == 0 && pts.length >= 3;
      final r = polyCornerRadius(scale, first: first);
      // The first corner wears the commit green once a tap on it closes the outline.
      ring.color = first
          ? const Color(0xFF30A050)
          : (i == active ? Colors.white : const Color(0xFF4DA3FF));
      canvas.drawCircle(pts[i], r, halo);
      canvas.drawCircle(pts[i], r, ring);
      canvas.drawCircle(pts[i], 2.5, dot);
    }
  }

  @override
  bool shouldRepaint(PolyDraftPainter old) =>
      old.points != points || old.scale != scale || old.off != off || old.active != active;
}

/// Screen-px radius of the knob at the end of a curve's arm.
const double kCurveArmRadius = 11.0;

/// The Curve tool's Draft (ADR 0094), over the engine's preview of the line itself: a ring on
/// every point, an amber grip on every stretch with room for one, and the arms of the points in
/// [armed]. A free end wears the figure handles' large ring, the end that grows a plus, and the
/// start turns green once a tap on it closes the loop. Drawn in SCREEN space.
class CurveDraftPainter extends CustomPainter {
  final CurveShape curve;
  final double scale;
  final Offset off;
  final List<int> armed;
  final int? selected;
  final bool grows; // whether the last point shows its plus (not while a point is dragged)
  final bool joining; // one end is held over the other: both light up green
  const CurveDraftPainter(this.curve, this.scale, this.off,
      {this.armed = const [], this.selected, this.grows = true, this.joining = false});

  static const _blue = Color(0xFF4DA3FF);
  static const _green = Color(0xFF30A050);
  static const _amber = Color(0xFFFFB02E);

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    Offset at(Offset p) => Offset(off.dx + (p.dx + 0.5) * scale, off.dy + (p.dy + 0.5) * scale);
    double radius(int i) => curve.isEnd(i) ? handleRadius(scale) : polyCornerRadius(scale);
    Paint line(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..isAntiAlias = true;
    void ring(Offset c, double r, Color color, {bool filled = false}) {
      if (filled) canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: 0.4));
      canvas.drawCircle(c, r, line(Colors.black, 4.5));
      canvas.drawCircle(c, r, line(color, 3));
    }

    for (final i in armed) {
      for (final side in const [-1, 1]) {
        final v = curve.arm(i, side);
        if (v == null) continue;
        final a = at(curve.nodes[i].p), b = at(curve.nodes[i].p + v);
        canvas.drawLine(a, b, line(const Color(0xAA000000), 4.5));
        canvas.drawLine(a, b, line(_amber, 2));
        ring(b, kCurveArmRadius, _amber);
        canvas.drawCircle(b, 2.5, Paint()..color = Colors.white);
      }
    }
    final single = curve.length == 2;
    final grip = single ? 9.0 : 6.5, room = single ? 9.0 : 14.0;
    for (var i = 0; i < curve.stretches; i++) {
      final g = at(curve.pointAt(i, 0.5)), j = (i + 1) % curve.length;
      if ((g - at(curve.nodes[i].p)).distance < radius(i) + room) continue;
      if ((g - at(curve.nodes[j].p)).distance < radius(j) + room) continue;
      canvas.drawCircle(g, grip, Paint()..color = _amber);
      canvas.drawCircle(g, grip, line(Colors.black, 2));
    }
    for (var i = 0; i < curve.length; i++) {
      final end = curve.isEnd(i);
      final c = at(curve.nodes[i].p);
      final closes = i == 0 && !curve.closed && curve.length > 2;
      ring(c, radius(i), closes || (joining && end) ? _green : _blue, filled: i == selected);
      if (grows && end && i == curve.length - 1) {
        for (final (w, color) in const [(5.0, Colors.black), (2.5, Colors.white)]) {
          canvas.drawLine(c - const Offset(6, 0), c + const Offset(6, 0), line(color, w));
          canvas.drawLine(c - const Offset(0, 6), c + const Offset(0, 6), line(color, w));
        }
      } else if (curve.nodes[i].join == CurveJoin.corner) {
        final r = Rect.fromCenter(center: c, width: 8, height: 8);
        canvas.drawRect(r, Paint()..color = Colors.white);
        canvas.drawRect(r, line(Colors.black, 1.5));
      } else {
        canvas.drawCircle(c, 3, Paint()..color = Colors.white);
        canvas.drawCircle(c, 3, line(Colors.black, 1));
      }
    }
  }

  @override
  bool shouldRepaint(CurveDraftPainter old) =>
      !identical(old.curve, curve) ||
      old.scale != scale ||
      old.off != off ||
      old.selected != selected ||
      old.grows != grows ||
      old.joining != joining ||
      !listEquals(old.armed, armed);
}

/// The Shape tool's rotate handle: a line from the box center out to a draggable reticle, drawn in
/// SCREEN space. By default the arm reaches just beyond the box corner so it never sits under the
/// shape; an explicit [arm] (screen px) overrides that — the Rotate tool's draft uses it to pin the
/// reticle to the bbox's right border when un-rotated.
///
/// The degree readout riding the arm is a button: a tap on it opens typed angle entry (the
/// shell hit-tests it with [rotateChipCenter] / [kRotateChipTapRadius]).
class ShapeRotateHandlePainter extends CustomPainter {
  final Offset center, corner; // canvas-pixel coords
  final double rotation; // radians
  final double scale;
  final Offset off;
  final double? arm; // screen-px arm length; null = just beyond the corner (min 56)
  final double? typedDeg; // the angle as last typed (degrees); see [angleReadout]
  const ShapeRotateHandlePainter(this.center, this.corner, this.rotation, this.scale, this.off,
      {this.arm, this.typedDeg});

  // The arm in screen px: from the box center out to the reticle.
  (Offset, Offset) _armEnds() {
    Offset sc(Offset c) => Offset(off.dx + (c.dx + 0.5) * scale, off.dy + (c.dy + 0.5) * scale);
    final cs = sc(center), bs = sc(corner);
    final auto = (bs - cs).distance + 24.0;
    return (cs, cs + Offset(math.cos(rotation), math.sin(rotation)) * (arm ?? (auto < 56.0 ? 56.0 : auto)));
  }

  /// Where the degree chip is drawn, in this painter's own (screen) space.
  Offset get chipCenter {
    final (cs, ret) = _armEnds();
    return rotateChipCenter(cs, ret);
  }

  /// Where the draggable reticle is drawn, in this painter's own (screen) space.
  Offset get reticle => _armEnds().$2;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    final (cs, ret) = _armEnds();
    canvas.drawLine(cs, ret, Paint()..color = Colors.black..strokeWidth = 4..isAntiAlias = true);
    canvas.drawLine(cs, ret, Paint()..color = const Color(0xFF4DA3FF)..strokeWidth = 2..isAntiAlias = true);
    canvas.drawCircle(ret, 11, Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4..isAntiAlias = true);
    canvas.drawCircle(ret, 11, Paint()..color = const Color(0xFF4DA3FF)..style = PaintingStyle.stroke..strokeWidth = 2.5..isAntiAlias = true);
    canvas.drawCircle(ret, 2.5, Paint()..color = Colors.white);
    // The live degree readout, centered just above the connecting arm. It is a button (tap to
    // type an angle), so it wears a pill with the handle's blue outline.
    _degChip(canvas, '${angleReadout(rotation, typedDeg: typedDeg)}°', rotateChipCenter(cs, ret));
  }

  void _degChip(Canvas canvas, String text, Offset at) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pill = RRect.fromRectAndRadius(
        Rect.fromCenter(center: at, width: tp.width + 14, height: tp.height + 6), const Radius.circular(10));
    canvas.drawRRect(pill, Paint()..color = const Color(0xE6000000));
    canvas.drawRRect(
        pill, Paint()..color = const Color(0xFF4DA3FF)..style = PaintingStyle.stroke..strokeWidth = 1.2..isAntiAlias = true);
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(ShapeRotateHandlePainter o) =>
      o.center != center || o.corner != corner || o.rotation != rotation || o.scale != scale || o.off != off ||
      o.arm != arm || o.typedDeg != typedDeg;
}

/// Screen-px center of the rotate handle's degree chip, for an arm from [cs] (the box center)
/// to [ret] (the reticle): the arm's midpoint, lifted to the upper side of the line. Shared by
/// the painter and the shell's tap hit-test, so the chip and its hit zone never drift.
Offset rotateChipCenter(Offset cs, Offset ret) {
  final mid = Offset((cs.dx + ret.dx) / 2, (cs.dy + ret.dy) / 2);
  var perp = Offset(-(ret.dy - cs.dy), ret.dx - cs.dx);
  if (perp.distance > 0) perp = perp / perp.distance;
  if (perp.dy > 0) perp = -perp; // keep the chip on the upper side of the line
  return mid + perp * 17;
}

/// How far from [rotateChipCenter] a tap still counts as a tap on the degree chip (screen px):
/// the chip is about 40×22, a fingertip is not.
const double kRotateChipTapRadius = 26.0;

/// [deg] folded into the readout's signed range (-180, 180], clockwise positive.
double normalizeAngleDeg(double deg) {
  var d = deg % 360; // Dart's % is non-negative for a positive divisor
  if (d > 180) d -= 360;
  return d;
}

/// What typed angle entry applies for the text [s]: any number (a decimal comma counts too),
/// rounded to one decimal and folded by [normalizeAngleDeg], so 450 is 90 and -630 is 90: the
/// same angle under another number (user decision 2026-12-07). Null when [s] is not a number.
double? parseAngleEntry(String s) {
  final v = double.tryParse(s.trim().replaceAll(',', '.'));
  if (v == null || !v.isFinite) return null;
  return normalizeAngleDeg((v * 10).roundToDouble() / 10);
}

/// The degree readout's digits (no ° sign) for the angle [rad]. A dragged angle reads as a
/// signed whole degree. A typed one ([typedDeg], still in force only while [rad] is the angle
/// it produced) keeps its decimal when it has one: "22.5", but "45" for a typed 45.
String angleReadout(double rad, {double? typedDeg}) {
  if (typedDeg != null) {
    // The engine takes whole milliradians, so the angle in force may sit up to half a
    // milliradian off the typed one; compare around the circle (180 and -180 are one angle).
    var diff = (rad - typedDeg * math.pi / 180) % (2 * math.pi);
    if (diff > math.pi) diff -= 2 * math.pi;
    if (diff.abs() < 0.0006) {
      final tenths = (typedDeg * 10).round();
      return tenths % 10 == 0 ? '${tenths ~/ 10}' : fmtFixed(tenths / 10, 1);
    }
  }
  final d = normalizeAngleDeg(rad * 180 / math.pi).round();
  return '$d'; // an int, so a rounded -0.4 prints "0", never "-0"
}

/// The Resize tool's scale handle: a dashed outline of the SCALED rect (center ± half-extents ×
/// factors), a knob circle at its bottom-right corner (the drag target — must match the shell's
/// `_resizeReticle` hit-test), and a live "2.00×" readout ("2.00× · 1.50×" when the factors
/// differ). Drawn in SCREEN space; knob styling matches [ShapeRotateHandlePainter] so the
/// transform handles read as one family.
class ResizeHandlePainter extends CustomPainter {
  final Offset center; // canvas cell-index coords (the −0.5 convention; sc() adds +0.5)
  final double sx, sy; // current scale factors
  final Rect rect; // pre-scale bbox, canvas pixels
  final double scale;
  final Offset off;

  /// The Transform the layer is shown through (ADR 0076): the outline and the knob are drawn
  /// where it puts them, so the box can be turned, mirrored, or a parallelogram.
  final FxTransform? via;
  const ResizeHandlePainter(this.center, this.sx, this.sy, this.rect, this.scale, this.off, {this.via});

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    // The scaled box's corners in continuous canvas pixels, then where they are shown.
    final cx = center.dx + 0.5, cy = center.dy + 0.5;
    final hw = rect.width * sx / 2, hh = rect.height * sy / 2;
    Offset at(double x, double y) {
      final (qx, qy) = via?.apply(x, y) ?? (x, y);
      return Offset(off.dx + qx * scale, off.dy + qy * scale);
    }

    final quad = [at(cx - hw, cy - hh), at(cx + hw, cy - hh), at(cx + hw, cy + hh), at(cx - hw, cy + hh)];
    _dashedQuad(canvas, quad, Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4..isAntiAlias = true);
    _dashedQuad(canvas, quad, Paint()..color = const Color(0xFF4DA3FF)..style = PaintingStyle.stroke..strokeWidth = 2..isAntiAlias = true);
    final knob = quad[2];
    canvas.drawCircle(knob, 11, Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4..isAntiAlias = true);
    canvas.drawCircle(knob, 11, Paint()..color = const Color(0xFF4DA3FF)..style = PaintingStyle.stroke..strokeWidth = 2.5..isAntiAlias = true);
    canvas.drawCircle(knob, 2.5, Paint()..color = Colors.white);
    final label = sx == sy
        ? '${fmtFixed(sx, 2)}×'
        : '${fmtFixed(sx, 2)}× · ${fmtFixed(sy, 2)}×';
    final tp = TextPainter(
      text: TextSpan(
        text: ' $label ',
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white, backgroundColor: Color(0xCC000000)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, knob + Offset(-tp.width / 2, -11 - 6 - tp.height));
  }

  // Dash each edge with a fixed 6/4 px pattern (screen space, so density is zoom-stable).
  void _dashedQuad(Canvas canvas, List<Offset> q, Paint p) {
    void dashLine(Offset a, Offset b) {
      final v = b - a;
      final len = v.distance;
      if (len <= 0) return;
      final dir = v / len;
      var t = 0.0;
      while (t < len) {
        final e = math.min(t + 6.0, len);
        canvas.drawLine(a + dir * t, a + dir * e, p);
        t = e + 4.0;
      }
    }

    for (var i = 0; i < 4; i++) {
      dashLine(q[i], q[(i + 1) % 4]);
    }
  }

  @override
  bool shouldRepaint(ResizeHandlePainter o) =>
      o.center != center || o.sx != sx || o.sy != sy || o.rect != rect || o.scale != scale || o.off != off ||
      !identical(o.via, via);
}

/// The Transform box (ADR 0086): the outline of a layer's content where its Transform effect
/// shows it (turned, mirrored, or a parallelogram under a skew), a square handle on each
/// corner and, with [showSides], on the middle of each side, the pivot as a crosshair, and
/// the scale as a readout by the bottom-right corner. The rotate knob and its degree chip are
/// [ShapeRotateHandlePainter]'s, drawn from the pivot. Drawn in SCREEN space; the shell's hit
/// test reads the same [TfHandles], so a handle is where it is touched.
class TransformBoxPainter extends CustomPainter {
  final TfHandles handles;
  final double scale;
  final Offset off;
  final bool showSides;

  /// The scale readout, e.g. "2.00×".
  final String label;
  const TransformBoxPainter(this.handles, this.scale, this.off, {required this.showSides, required this.label});

  static const _blue = Color(0xFF4DA3FF);
  static const _amber = Color(0xFFFFB300);

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    Offset sc((double, double) p) => Offset(off.dx + p.$1 * scale, off.dy + p.$2 * scale);
    final quad = [for (final c in handles.corners) sc(c)];
    final back = Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4..isAntiAlias = true;
    final line = Paint()..color = _blue..style = PaintingStyle.stroke..strokeWidth = 2..isAntiAlias = true;
    final path = Path()..addPolygon(quad, true);
    canvas.drawPath(path, back);
    canvas.drawPath(path, line);
    void knob(Offset at, double r) {
      final rect = Rect.fromCenter(center: at, width: 2 * r, height: 2 * r);
      canvas.drawRect(rect.inflate(1.5), Paint()..color = Colors.black);
      canvas.drawRect(rect, Paint()..color = Colors.white);
      canvas.drawRect(rect, Paint()..color = _blue..style = PaintingStyle.stroke..strokeWidth = 2);
    }

    if (showSides) {
      for (final s in handles.sides) {
        knob(sc(s), 4.5);
      }
    }
    for (final c in quad) {
      knob(c, 6);
    }
    // The pivot: an amber crosshair in a ring, so it never reads as a size handle.
    final p = sc(handles.pivot);
    for (final (w, color) in [(4.5, Colors.black), (2.0, _amber)]) {
      final pen = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = w..isAntiAlias = true;
      canvas.drawCircle(p, 8, pen);
      canvas.drawLine(p - const Offset(13, 0), p + const Offset(13, 0), pen);
      canvas.drawLine(p - const Offset(0, 13), p + const Offset(0, 13), pen);
    }
    if (label.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: ' $label ',
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white, backgroundColor: Color(0xCC000000)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Under the lowest corner, so it never sits on the content.
    final low = quad.reduce((a, b) => a.dy >= b.dy ? a : b);
    tp.paint(canvas, low + Offset(-tp.width / 2, 12));
  }

  @override
  bool shouldRepaint(TransformBoxPainter o) =>
      !identical(o.handles, handles) || o.scale != scale || o.off != off || o.showSides != showSides || o.label != label;
}

/// The Triangle's apex-skew handle: a faint rail along the (rotated) top edge with a diamond reticle
/// at the apex. Dragging the diamond slides the tip horizontally between the two base corners. Drawn
/// in SCREEN space. A distinct amber color so it never reads as a size or rotate handle.
class TriangleTipHandlePainter extends CustomPainter {
  final Offset apex, railA, railB; // canvas-pixel coords (cell top-left)
  final double scale;
  final Offset off;
  const TriangleTipHandlePainter(this.apex, this.railA, this.railB, this.scale, this.off);

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    Offset sc(Offset c) => Offset(off.dx + (c.dx + 0.5) * scale, off.dy + (c.dy + 0.5) * scale);
    final a = sc(railA), b = sc(railB), ap = sc(apex);
    // The travel rail: the tip can only slide along here (parallel to the base).
    canvas.drawLine(a, b, Paint()..color = const Color(0x66000000)..strokeWidth = 4..isAntiAlias = true);
    canvas.drawLine(a, b, Paint()..color = const Color(0x99FFB300)..strokeWidth = 2..isAntiAlias = true);
    // A diamond reticle at the apex.
    const r = 9.0;
    final dia = Path()
      ..moveTo(ap.dx, ap.dy - r)
      ..lineTo(ap.dx + r, ap.dy)
      ..lineTo(ap.dx, ap.dy + r)
      ..lineTo(ap.dx - r, ap.dy)
      ..close();
    canvas.drawPath(dia, Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4..isAntiAlias = true);
    canvas.drawPath(dia, Paint()..color = const Color(0xFFFFB300)..isAntiAlias = true);
    canvas.drawCircle(ap, 2.0, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(TriangleTipHandlePainter o) =>
      o.apex != apex || o.railA != railA || o.railB != railB || o.scale != scale || o.off != off;
}

/// Screen-space radius of the Ruler's endpoint reticles. Also the grab radius for dragging an end
/// (shared with the gesture code), so "tap within the reticle to move that coordinate".
const double kRulerReticleRadius = 52.0;

/// Screen-space radius of the Angle-mode arc at the vertex — inside the reticle ring, outside its
/// crosshair gap, so arc and vertex reticle read as one instrument.
const double kRulerAngleArcRadius = 28.0;

/// The Angle-mode arc color: deliberately far from the ruler's yellow (0xFFFFC400) so the
/// measured angle reads at a glance as "not another arm".
const Color kRulerAngleArcColor = Color(0xFF00E5FF);

/// Interior (undirected) angle at vertex [a] between arms a→b and a→c, in degrees 0..180.
/// Null when either arm has zero length (the angle is undefined).
double? rulerAngleDeg(Offset a, Offset b, Offset c) {
  final u = b - a, v = c - a;
  final lu = u.distance, lv = v.distance;
  if (lu == 0 || lv == 0) return null;
  final cosT = ((u.dx * v.dx + u.dy * v.dy) / (lu * lv)).clamp(-1.0, 1.0);
  return math.acos(cosT) * 180 / math.pi;
}

/// Default third point when Angle mode has no C yet: A→B rotated 30° about A, same length,
/// screen-CCW (−30° with y growing down, so C sits above a left-to-right baseline), then
/// ROUNDED to a whole cell — A and B are always whole cells (the gesture code floors the
/// finger to a cell), and a fractional C would be permanent: the grab-offset drag preserves
/// the fraction forever, so a visually snapped right angle would read 90.3° instead of 90.0°.
/// Degenerate A==B falls back to a short horizontal arm so C stays grabbable.
Offset defaultRulerC(Offset a, Offset b) {
  var v = b - a;
  if (v.distance == 0) v = const Offset(8, 0);
  const t = -math.pi / 6;
  final ct = math.cos(t), st = math.sin(t);
  final c = a + Offset(v.dx * ct - v.dy * st, v.dx * st + v.dy * ct);
  return Offset(c.dx.roundToDouble(), c.dy.roundToDouble());
}

/// Where the Angle-mode degree chip centers, in SCREEN px. Sits on the interior-angle bisector
/// just past the arc; when the wedge is too narrow for the chip to clear both arms, flips to the
/// reverse bisector (the reflex side, which always has ≥180° of open space).
Offset angleLabelAnchor(Offset pa, Offset pb, Offset pc, double arcRadius) {
  const clearance = 18.0; // half chip height plus a gap
  const minWedgeClear = 16.0; // required perpendicular distance from chip center to each arm
  final d = arcRadius + clearance;
  final lu = (pb - pa).distance, lv = (pc - pa).distance;
  if (lu == 0 || lv == 0) return pa + Offset(0, -d);
  final u = (pb - pa) / lu, v = (pc - pa) / lv;
  var bis = u + v;
  // Arms opposite (≈180°): the bisector vanishes; either perpendicular side of the line is clear.
  bis = bis.distance < 1e-6 ? Offset(-u.dy, u.dx) : bis / bis.distance;
  // Chip center at distance d along the bisector clears each arm by d·sin(θ/2).
  final cosT = (u.dx * v.dx + u.dy * v.dy).clamp(-1.0, 1.0);
  final sinHalf = math.sqrt((1 - cosT) / 2);
  final dir = d * sinHalf < minWedgeClear ? -bis : bis;
  return pa + dir * d;
}

/// The Ruler tool's overlay: a measurement line between two canvas points, a large draggable
/// reticle targeting each end, each end's X,Y, and the straight-line length in pixels — plus the
/// axis-aligned legs of the right triangle under the diagonal (the horizontal and vertical
/// distances), drawn semitransparent so the main measurement stays dominant. When [c] is set
/// (Angle mode) a second arm a→c joins in, the faint legs are dropped (main lines only), and an
/// arc in a distinctive color shows the interior angle in degrees at the shared vertex [a].
/// Drawn in SCREEN space; never touches the pixel buffer.
class RulerPainter extends CustomPainter {
  final Offset a, b; // endpoints in canvas-pixel coords (cell top-left)
  final Offset? c; // Angle-mode second-arm endpoint; null = Length mode
  final double scale; // screen px per canvas px
  final Offset off; // canvas top-left in screen px
  const RulerPainter(this.a, this.b, this.scale, this.off, {this.c});

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    Offset sc(Offset c) => Offset(off.dx + (c.dx + 0.5) * scale, off.dy + (c.dy + 0.5) * scale);
    final pa = sc(a), pb = sc(b);
    final pc = c == null ? null : sc(c!);
    _drawArm(canvas, a, b, pa, pb);
    if (pc != null) _drawArm(canvas, a, c!, pa, pc);
    final deg = pc == null ? null : rulerAngleDeg(a, b, c!);
    if (pc != null && deg != null) _drawArc(canvas, pa, pb, pc);
    _reticle(canvas, pa);
    _reticle(canvas, pb);
    if (pc != null) _reticle(canvas, pc);
    const lbl = kRulerReticleRadius * 0.72;
    Offset? dir; // degree-chip direction from the vertex (steers A's coord chip away from it)
    if (pc != null && deg != null) {
      final anchor = angleLabelAnchor(pa, pb, pc, kRulerAngleArcRadius);
      final d = anchor - pa;
      dir = d.distance == 0 ? const Offset(0, -1) : d / d.distance;
    }
    if (dir == null) {
      _label(canvas, '${a.dx.toInt()}, ${a.dy.toInt()}', pa + const Offset(lbl, lbl));
    } else {
      // Angle mode: A's coord chip sits diametrically opposite the degree chip, so the two
      // vertex chips can never collide.
      _label(canvas, '${a.dx.toInt()}, ${a.dy.toInt()}', pa - dir * (lbl + 8),
          centerX: true, centerY: true);
    }
    _label(canvas, '${b.dx.toInt()}, ${b.dy.toInt()}', pb + const Offset(lbl, lbl));
    if (pc != null) _label(canvas, '${c!.dx.toInt()}, ${c!.dy.toInt()}', pc + const Offset(lbl, lbl));
    // The headline degree chip goes LAST, on top of everything at the vertex — in the arc's cyan,
    // so an angle number can never be mistaken for a pixel count (which stays white).
    if (dir != null && deg != null) {
      _label(canvas, '${fmtFixed(deg, 1)}°', pa + dir * (kRulerAngleArcRadius + 18.0),
          centerX: true, centerY: true, color: kRulerAngleArcColor);
    }
  }

  /// One measurement arm: faint dx/dy right-triangle legs with labels (Length mode only), the
  /// halo+yellow main line, and the length label at the midpoint. Canvas coords for the pixel
  /// math, screen coords for drawing.
  void _drawArm(Canvas canvas, Offset ca, Offset cb, Offset pa, Offset pb) {
    // The axis-aligned legs of the measurement triangle (drawn first, so the main diagonal and
    // the reticles stay on top). Skipped when the diagonal is itself axis-aligned (the triangle
    // collapses onto the main line and the legs would just restate its length) — and in Angle
    // mode, where two overlapping leg triangles would just be noise around the vertex.
    final dxPx = (cb.dx - ca.dx).abs(), dyPx = (cb.dy - ca.dy).abs();
    if (c == null && dxPx >= 1 && dyPx >= 1) {
      final corner = Offset(pb.dx, pa.dy); // horizontal leg from A, vertical leg into B
      final haloF = Paint()..color = const Color(0x59000000)..strokeWidth = 3..isAntiAlias = true;
      final lineF = Paint()..color = const Color(0x59FFC400)..strokeWidth = 1.5..isAntiAlias = true;
      canvas.drawLine(pa, corner, haloF);
      canvas.drawLine(pa, corner, lineF);
      canvas.drawLine(corner, pb, haloF);
      canvas.drawLine(corner, pb, lineF);
      // Leg labels sit at each leg's midpoint, nudged to the OUTSIDE of the triangle so they
      // never collide with the diagonal's length label.
      final hMid = Offset((pa.dx + corner.dx) / 2, pa.dy + (pb.dy > pa.dy ? -18 : 8));
      final legRight = pb.dx >= pa.dx; // triangle interior is left of the vertical leg
      final vMid = Offset(corner.dx + (legRight ? 6 : -6), (corner.dy + pb.dy) / 2 - 7);
      _label(canvas, '${dxPx.round()} px', hMid, faint: true, centerX: true); // l10n-ignore: unit
      _label(canvas, '${dyPx.round()} px', vMid, faint: true, alignRight: !legRight); // l10n-ignore: unit
    }
    canvas.drawLine(pa, pb, Paint()..color = Colors.black..strokeWidth = 3..isAntiAlias = true);
    canvas.drawLine(pa, pb, Paint()..color = const Color(0xFFFFC400)..strokeWidth = 1.5..isAntiAlias = true);
    final len = (cb - ca).distance;
    _label(canvas, '${len.toStringAsFixed(1)} px', Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2)); // l10n-ignore: unit
  }

  /// The Angle-mode arc at the vertex, spanning exactly the measured interior angle. Skipped
  /// when the arms are too short on screen for the arc to read.
  void _drawArc(Canvas canvas, Offset pa, Offset pb, Offset pc) {
    final lu = (pb - pa).distance, lv = (pc - pa).distance;
    if (lu == 0 || lv == 0) return;
    final arcR = math.min(kRulerAngleArcRadius, 0.8 * math.min(lu, lv));
    if (arcR < 6) return;
    final u = (pb - pa) / lu, v = (pc - pa) / lv;
    final start = math.atan2(u.dy, u.dx);
    final sweep = math.atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy);
    final rect = Rect.fromCircle(center: pa, radius: arcR);
    canvas.drawArc(rect, start, sweep, false,
        Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 3..isAntiAlias = true);
    canvas.drawArc(rect, start, sweep, false,
        Paint()..color = kRulerAngleArcColor..style = PaintingStyle.stroke..strokeWidth = 1.5..isAntiAlias = true);
  }

  // A gun-sight reticle: a ring with crosshair arms and a clear center (so the target pixel shows).
  void _reticle(Canvas canvas, Offset c) {
    const r = kRulerReticleRadius;
    const gap = 6.0;
    final halo = Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 3.5..isAntiAlias = true;
    final ring = Paint()..color = const Color(0xFFFFC400)..style = PaintingStyle.stroke..strokeWidth = 1.5..isAntiAlias = true;
    canvas.drawCircle(c, r, halo);
    canvas.drawCircle(c, r, ring);
    for (final d in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) {
      final p1 = c + d * gap, p2 = c + d * r;
      canvas.drawLine(p1, p2, halo);
      canvas.drawLine(p1, p2, ring);
    }
    canvas.drawCircle(c, 1.8, Paint()..color = const Color(0xFFFFC400));
  }

  /// `faint` renders the semitransparent style of the triangle legs; `centerX`/`centerY` center
  /// the text on `at`; `alignRight` puts the text's right edge at `at` (for labels that must
  /// grow away from the vertical leg); `color` overrides the text color (the degree chip's cyan —
  /// pixel numbers stay on the white default).
  void _label(Canvas canvas, String text, Offset at,
      {bool faint = false,
      bool centerX = false,
      bool centerY = false,
      bool alignRight = false,
      Color? color}) {
    final tp = TextPainter(
      text: TextSpan(
        text: ' $text ',
        style: faint
            ? TextStyle(
                fontSize: 11, color: color ?? Colors.white70, backgroundColor: const Color(0x66000000))
            : TextStyle(
                fontSize: 11, color: color ?? Colors.white, backgroundColor: const Color(0xCC000000)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    var p = at;
    if (centerX) p = p.translate(-tp.width / 2, 0);
    if (centerY) p = p.translate(0, -tp.height / 2);
    if (alignRight) p = p.translate(-tp.width, 0);
    tp.paint(canvas, p);
  }

  @override
  bool shouldRepaint(RulerPainter old) =>
      old.a != a || old.b != b || old.c != c || old.scale != scale || old.off != off;
}

/// The pinned Ruler: a passive, simplified echo of the measurement shown while ANOTHER tool is
/// active — only the main arm lines (A→B, plus A→C in Angle mode), always semitransparent. No
/// reticles, labels, legs, or arc, and never any hit-testing: it's purely a visual aid. Reuses
/// the faint halo/yellow style of RulerPainter's triangle legs so the two reads match.
class PinnedRulerPainter extends CustomPainter {
  final Offset a, b; // endpoints in canvas-pixel coords (cell top-left)
  final Offset? c; // Angle-mode second-arm endpoint; null = Length mode
  final double scale; // screen px per canvas px
  final Offset off; // canvas top-left in screen px
  const PinnedRulerPainter(this.a, this.b, this.scale, this.off, {this.c});

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    Offset sc(Offset p) => Offset(off.dx + (p.dx + 0.5) * scale, off.dy + (p.dy + 0.5) * scale);
    final halo = Paint()..color = const Color(0x59000000)..strokeWidth = 3..isAntiAlias = true;
    final line = Paint()..color = const Color(0x59FFC400)..strokeWidth = 1.5..isAntiAlias = true;
    final pa = sc(a);
    for (final end in [b, ?c]) {
      final pe = sc(end);
      canvas.drawLine(pa, pe, halo);
      canvas.drawLine(pa, pe, line);
    }
  }

  @override
  bool shouldRepaint(PinnedRulerPainter old) =>
      old.a != a || old.b != b || old.c != c || old.scale != scale || old.off != off;
}

/// The pixel grid: thin hairlines on every canvas-pixel boundary, drawn in SCREEN space so each
/// line stays 1 device pixel regardless of how large the canvas pixels are upscaled (unlike baking
/// it into the canvas, which produced thick, upscaled gridlines). Hidden when cells get too small
/// to be useful, so a zoomed-out large canvas doesn't turn into a gray wash.
class GridPainter extends CustomPainter {
  final int cols, rows; // canvas size in pixels
  final double scale; // screen px per canvas px
  final Offset off; // canvas top-left in screen px
  const GridPainter(this.cols, this.rows, this.scale, this.off);

  // Below this on-screen cell size the per-pixel grid is suppressed (too dense to read).
  static const double minCellPx = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale < minCellPx || cols <= 0 || rows <= 0) return;
    final paint = Paint()
      ..color = const Color(0x55000000)
      ..strokeWidth = 0 // hairline: as thin as the device allows (1 device pixel)
      ..isAntiAlias = false;
    final x0 = off.dx, y0 = off.dy;
    final right = x0 + cols * scale, bottom = y0 + rows * scale;
    final lines = <Offset>[];
    for (var c = 0; c <= cols; c++) {
      final x = x0 + c * scale;
      lines..add(Offset(x, y0))..add(Offset(x, bottom));
    }
    for (var r = 0; r <= rows; r++) {
      final y = y0 + r * scale;
      lines..add(Offset(x0, y))..add(Offset(right, y));
    }
    canvas.drawPoints(ui.PointMode.lines, lines, paint);
  }

  @override
  bool shouldRepaint(GridPainter o) =>
      o.cols != cols || o.rows != rows || o.scale != scale || o.off != off;
}

/// The choices of the View menu's Divisions picker: none, or the canvas cut into this many equal
/// parts each way.
const List<int> kGridDivisionChoices = [0, 2, 4, 8, 16];

/// Where the lines that cut [extent] pixels into [divisions] equal parts fall, as
/// `(pixel boundary, level)` pairs, edges left out. Level 1 is the half, 2 the quarters, 3 the
/// eighths, 4 the sixteenths: the coarser the cut, the heavier its line. A boundary is a whole
/// pixel (the nearest one when the extent does not divide evenly), and a canvas too small for
/// the count keeps one line per boundary, the coarsest that lands there.
List<(int, int)> gridDivisionLines(int extent, int divisions) {
  if (divisions < 2 || extent < 2) return const [];
  final byPos = <int, int>{};
  for (var k = 1; k < divisions; k++) {
    final pos = (k * extent / divisions).round();
    if (pos <= 0 || pos >= extent) continue;
    // k / divisions in lowest terms has a power-of-two denominator; its exponent is the level.
    var level = 0;
    for (var d = divisions, n = k; d > 1; d ~/= 2) {
      if (n.isOdd) {
        for (var e = d; e > 1; e ~/= 2) {
          level++;
        }
        break;
      }
      n ~/= 2;
    }
    final had = byPos[pos];
    if (had == null || level < had) byPos[pos] = level;
  }
  final out = [for (final e in byPos.entries) (e.key, e.value)]..sort((a, b) => a.$1.compareTo(b.$1));
  return out;
}

/// The division lines (2026-12-08): the canvas cut into halves, quarters, eighths or sixteenths,
/// drawn in SCREEN space like the pixel grid but at every zoom, since they are few. They are the
/// pixel grid's own translucent black, only bolder (2026-12-09; they were light blue over a dark
/// edge, which was too loud): the weight of a line says how coarse its cut is, and no color does.
class DivisionGridPainter extends CustomPainter {
  final int cols, rows; // canvas size in pixels
  final double scale; // screen px per canvas px
  final Offset off; // canvas top-left in screen px
  final int divisions;
  const DivisionGridPainter(this.cols, this.rows, this.scale, this.off, this.divisions);

  // Line width in logical px for levels 1..4. The finest is still wider than the pixel grid's
  // 1-device-pixel hairline, so a division reads as an emboldened grid line.
  static const List<double> widths = [2.0, 1.5, 1.0, 0.75];

  // The pixel grid's color (GridPainter), so the two grids read as one.
  static const Color color = Color(0x55000000);

  @override
  void paint(Canvas canvas, Size size) {
    if (divisions < 2 || cols <= 0 || rows <= 0) return;
    final x0 = off.dx, y0 = off.dy;
    final right = x0 + cols * scale, bottom = y0 + rows * scale;
    final xs = gridDivisionLines(cols, divisions), ys = gridDivisionLines(rows, divisions);
    // The lines are drawn opaque into one layer that is then laid down at the grid's opacity:
    // drawn translucent one by one, every crossing would show as a darker square.
    final pad = widths[0];
    canvas.saveLayer(Rect.fromLTRB(x0 - pad, y0 - pad, right + pad, bottom + pad), Paint()..color = color);
    for (var level = 4; level >= 1; level--) {
      final lines = <Offset>[];
      for (final (x, l) in xs) {
        if (l == level) lines..add(Offset(x0 + x * scale, y0))..add(Offset(x0 + x * scale, bottom));
      }
      for (final (y, l) in ys) {
        if (l == level) lines..add(Offset(x0, y0 + y * scale))..add(Offset(right, y0 + y * scale));
      }
      if (lines.isEmpty) continue;
      canvas.drawPoints(
          ui.PointMode.lines,
          lines,
          Paint()
            ..color = const Color(0xFF000000)
            ..strokeWidth = widths[level - 1]
            ..isAntiAlias = false);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(DivisionGridPainter o) =>
      o.cols != cols || o.rows != rows || o.scale != scale || o.off != off || o.divisions != divisions;
}

/// The wash over the thumbnail of a hidden frame (ADR 0082): the artwork stays readable but
/// reads as set aside. A flat fill, so no layer is saved for it.
class HiddenFrameWash extends CustomPainter {
  const HiddenFrameWash();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0x9E101214));

  @override
  bool shouldRepaint(HiddenFrameWash oldDelegate) => false;
}

/// A small two-tone checkerboard, used behind layer and frame thumbnails so transparent areas read as
/// transparent (the layer and frame film-strips show their thumbnails against a transparent background).
class CheckerPainter extends CustomPainter {
  const CheckerPainter();
  static const double cell = 5;

  @override
  void paint(Canvas canvas, Size size) {
    // The cell grid is ceil'd past the bounds; without this clip the overflow cells paint
    // over whatever surrounds the CustomPaint (e.g. a layer tile's selection border).
    canvas.clipRect(Offset.zero & size);
    final light = Paint()..color = const Color(0xFF3A3D42);
    final dark = Paint()..color = const Color(0xFF26282C);
    canvas.drawRect(Offset.zero & size, light);
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        if ((r + c).isEven) continue;
        canvas.drawRect(Rect.fromLTWH(c * cell, r * cell, cell, cell), dark);
      }
    }
  }

  @override
  bool shouldRepaint(CheckerPainter old) => false;
}

/// A color swatch that reads alpha truthfully: the color is composited over the same
/// light-gray checker the canvas shows under transparent pixels (6-px cells — slightly finer
/// than the canvas's 8 so small swatches still show a clean grid). [diagonal] adds a dual
/// indicator so hue and transparency read at a glance: opaque colors paint as a plain fill,
/// but a translucent color splits along the anti-diagonal — top-left triangle forced opaque,
/// bottom-right triangle real alpha over the checker. The cut runs corner to corner, so it
/// adapts to the swatch's aspect (tall or wide) on its own.
class AlphaSwatch extends StatelessWidget {
  final Color color;
  final double width, height;
  final bool diagonal;
  final double borderRadius;
  final Color borderColor;
  final double borderWidth;
  const AlphaSwatch({
    super.key,
    required this.color,
    required this.width,
    required this.height,
    this.diagonal = false,
    this.borderRadius = 0,
    this.borderColor = Colors.white24,
    this.borderWidth = 1,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(color: borderColor, width: borderWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(painter: _AlphaSwatchPainter(color, diagonal)),
      );
}

class _AlphaSwatchPainter extends CustomPainter {
  final Color color;
  final bool diagonal;
  const _AlphaSwatchPainter(this.color, this.diagonal);

  static const double _cell = 6;
  // Same two grays as CanvasPainter's transparency checker, for visual continuity. All fills
  // are non-antialiased: the checker and the color drawn over it share edge geometry, and
  // with AA each boundary pixel is a partial-coverage blend of BOTH — a faint gray halo
  // around opaque swatches. Binary coverage makes them coincide exactly; the host
  // Container's own antialiased clip still smooths the rounded corners.
  static final Paint _light = Paint()
    ..isAntiAlias = false
    ..color = const Color(0xFFC8C8C8);
  static final Paint _dark = Paint()
    ..isAntiAlias = false
    ..color = const Color(0xFFA0A0A0);

  @override
  void paint(Canvas canvas, Size size) {
    // Same overflow guard as CheckerPainter: the ceil'd cell grid extends past the bounds,
    // and the host Container's clip stops at its OUTER edge — a border insets this painter,
    // so unclipped overflow cells would paint dashes over the border ring.
    canvas.clipRect(Offset.zero & size, doAntiAlias: false);
    // The checker only exists to show through translucent color — skip it where an opaque
    // fill would cover it entirely.
    final opaque = color.a >= 1;
    if (!opaque) {
      canvas.drawRect(Offset.zero & size, _light);
      final cols = (size.width / _cell).ceil(), rows = (size.height / _cell).ceil();
      for (var r = 0; r < rows; r++) {
        for (var c = r.isEven ? 1 : 0; c < cols; c += 2) {
          canvas.drawRect(Rect.fromLTWH(c * _cell, r * _cell, _cell, _cell), _dark);
        }
      }
    }
    final fill = Paint()
      ..isAntiAlias = false
      ..color = color;
    canvas.drawRect(Offset.zero & size, fill);
    if (diagonal && !opaque) {
      // Dual indicator for translucent colors: opaque top-left triangle over the composited
      // full-rect fill just drawn. The triangle edge is a genuine color-over-color boundary
      // (composited fill beneath, not bare checker), so AA here can't produce the gray halo
      // the rect fills guard against — and it keeps the diagonal smooth at ~30-px sizes.
      final tri = Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(tri, Paint()..color = color.withValues(alpha: 1));
    }
  }

  @override
  bool shouldRepaint(_AlphaSwatchPainter o) => o.color != color || o.diagonal != diagonal;
}

/// Glyph for the Shape tool's kind toggle: a circle/triangle/square drawn filled or
/// hollow to mirror the current Fill/Outline mode. Reads color and size from the
/// ambient [IconTheme], so ToggleButtons' selected/unselected tinting applies to it
/// the same way it would to an [Icon].
class ShapeGlyph extends StatelessWidget {
  final String kind; // 'Ellipse' | 'Triangle' | 'Rectangle'
  final bool filled;
  const ShapeGlyph({super.key, required this.kind, required this.filled});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return CustomPaint(
      // 0.9× the ambient icon size: full size read as slightly oversized next to the
      // other row-1 controls (visual check 2026-07-28).
      size: Size.square((theme.size ?? 16) * 0.9),
      painter: _ShapeGlyphPainter(kind, filled, theme.color ?? const Color(0xFFFFFFFF)),
    );
  }
}

class _ShapeGlyphPainter extends CustomPainter {
  final String kind;
  final bool filled;
  final Color color;
  const _ShapeGlyphPainter(this.kind, this.filled, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.6;
    final paint = Paint()
      ..color = color
      ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = stroke;
    // Inset so a stroked outline sits fully inside the box (strokes straddle the path).
    final r = (Offset.zero & size).deflate(filled ? 1 : 1 + stroke / 2);
    switch (kind) {
      case 'Ellipse':
        canvas.drawOval(r, paint);
      case 'Triangle':
        canvas.drawPath(
          Path()
            ..moveTo(r.center.dx, r.top)
            ..lineTo(r.right, r.bottom)
            ..lineTo(r.left, r.bottom)
            ..close(),
          paint,
        );
      case 'Rectangle':
        canvas.drawRect(r, paint);
    }
  }

  @override
  bool shouldRepaint(_ShapeGlyphPainter o) => o.kind != kind || o.filled != filled || o.color != color;
}

/// The Levels tool's row-1 control: one black→white track with three triangular thumbs —
/// low input (black), gamma (gray, riding between the outer two at the GIMP mid-gray
/// fraction 0.5^γ), and high input (white). Dragging low/high preserves gamma, so the mid
/// thumb slides along with its span; dragging the mid thumb recomputes gamma from its span
/// fraction. Only a drag starting inside a thumb's ±[hitHalfZone] grab band (full widget
/// height) moves that thumb — the bare gradient is inert — and the drag is anchored to the
/// thumb's own position, never the finger's, so grabbing off-center can't jump the value.
/// Pointer travel is geared down by [gearRatio] (the row-1 house gearing) so exact values
/// are easy to land; a plain tap never jumps a thumb (the house slider rule). All value
/// math lives in levels_math.dart, unit-tested without this widget; the engine wire values
/// are integers only.
class LevelsSlider extends StatefulWidget {
  final int low; // 0..254
  final int gammaTh; // gamma in thousandths, 100..10000
  final int high; // low+1..255
  final void Function(int low, int gammaTh, int high) onChanged;
  final VoidCallback? onChangeEnd;
  final double width, height;
  /// Pointer px per thumb px — keep in step with kSliderGearRatio (6.0).
  final double gearRatio;
  /// Half-width of each thumb's grab band, in logical px.
  final double hitHalfZone;
  const LevelsSlider({
    super.key,
    required this.low,
    required this.gammaTh,
    required this.high,
    required this.onChanged,
    this.onChangeEnd,
    this.width = 240,
    this.height = 40,
    this.gearRatio = 6.0,
    this.hitHalfZone = 22,
  });

  /// Horizontal inset of the track: keeps the outer thumbs' triangles inside the box.
  static const double pad = 8;

  @override
  State<LevelsSlider> createState() => _LevelsSliderState();
}

class _LevelsSliderState extends State<LevelsSlider> {
  int _thumb = -1; // 0 = low, 1 = mid (gamma), 2 = high; -1 = idle
  double _accX = 0; // unrounded track-x accumulator for the active thumb across one drag
  bool _moved = false; // any onChanged fired this drag (a lone pan recognizer "starts" on taps)

  double get _trackW => widget.width - 2 * LevelsSlider.pad;

  void _panStart(DragStartDetails d) {
    final x = d.localPosition.dx - LevelsSlider.pad;
    final xLow = levelsThumbX(widget.low, _trackW);
    final xHigh = levelsThumbX(widget.high, _trackW);
    final xMid = xLow + (xHigh - xLow) * levelsMidFromGamma(widget.gammaTh / 1000);
    _thumb = levelsHitThumb(x, xLow, xMid, xHigh, widget.hitHalfZone);
    if (_thumb < 0) return; // the bare gradient is inert
    // Anchor the accumulator to the THUMB's position, not the finger's — the grab offset is
    // preserved for the whole drag, so a fat off-center grab can't jump the value.
    _accX = switch (_thumb) { 0 => xLow, 2 => xHigh, _ => xMid };
    _moved = false;
  }

  void _panUpdate(DragUpdateDetails d) {
    if (_thumb < 0) return;
    _accX += d.delta.dx / widget.gearRatio;
    // Clamp the accumulator to the thumb's own valid range (the GearedSlider rule), so
    // reversing after overshooting an end — or the neighboring thumb — responds immediately.
    final lowX = levelsThumbX(widget.low, _trackW);
    final highX = levelsThumbX(widget.high, _trackW);
    _accX = switch (_thumb) {
      0 => _accX.clamp(0.0, levelsThumbX(widget.high - 1, _trackW)),
      2 => _accX.clamp(levelsThumbX(widget.low + 1, _trackW), _trackW),
      _ => _accX.clamp(lowX, highX),
    };
    switch (_thumb) {
      case 0:
        final low = levelsClampLow(levelsValueFromX(_accX, _trackW), widget.high);
        if (low != widget.low) {
          _moved = true;
          widget.onChanged(low, widget.gammaTh, widget.high);
        }
      case 2:
        final high = levelsClampHigh(levelsValueFromX(_accX, _trackW), widget.low);
        if (high != widget.high) {
          _moved = true;
          widget.onChanged(widget.low, widget.gammaTh, high);
        }
      default:
        final f = (_accX - lowX) / (highX - lowX);
        final gammaTh = levelsGammaThFromMid(f);
        if (gammaTh != widget.gammaTh) {
          _moved = true;
          widget.onChanged(widget.low, gammaTh, widget.high);
        }
    }
  }

  void _panEnd() {
    if (_thumb < 0) return;
    _thumb = -1;
    final moved = _moved;
    _moved = false;
    if (moved) widget.onChangeEnd?.call();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        // HORIZONTAL drag, not pan, on purpose: row-1 is a horizontal SingleChildScrollView,
        // and in the gesture arena a pan recognizer (kPanSlop ≈ 2× kTouchSlop) always loses to
        // the scrollable's horizontal-drag recognizer once the row overflows — the thumbs would
        // go dead and drags would scroll the row instead. Matching recognizers tie at the same
        // slop and the innermost wins (the GearedSlider precedent).
        //
        // DragStartBehavior.down, also on purpose: while the arena is contested, acceptance
        // happens only after ~kTouchSlop of travel, and the default .start would report THAT
        // position to the grab-band hit test — the finger would already be past the ±22 px zone
        // it pressed on. .down anchors the hit test to the touch-down point (and replays the
        // pre-acceptance travel as the first update, so no movement is lost).
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: _panStart,
        onHorizontalDragUpdate: _panUpdate,
        onHorizontalDragEnd: (_) => _panEnd(),
        onHorizontalDragCancel: _panEnd,
        child: CustomPaint(
          size: Size(widget.width, widget.height),
          painter: _LevelsSliderPainter(widget.low, widget.gammaTh, widget.high),
        ),
      );
}

class _LevelsSliderPainter extends CustomPainter {
  final int low, gammaTh, high;
  const _LevelsSliderPainter(this.low, this.gammaTh, this.high);

  @override
  void paint(Canvas canvas, Size size) {
    final trackW = size.width - 2 * LevelsSlider.pad;
    final bar = Rect.fromLTWH(LevelsSlider.pad, 8, trackW, 12);
    // The tone ramp the thumbs cut into, plus a hairline so the black end reads on the
    // dark row-1 background.
    canvas.drawRect(
      bar,
      Paint()
        ..shader = const LinearGradient(colors: [Colors.black, Colors.white]).createShader(bar),
    );
    canvas.drawRect(
      bar,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white24,
    );
    final xLow = LevelsSlider.pad + levelsThumbX(low, trackW);
    final xHigh = LevelsSlider.pad + levelsThumbX(high, trackW);
    final xMid = xLow + (xHigh - xLow) * levelsMidFromGamma(gammaTh / 1000);
    _thumbAt(canvas, xMid, bar.bottom, const Color(0xFF808080));
    _thumbAt(canvas, xLow, bar.bottom, Colors.black);
    _thumbAt(canvas, xHigh, bar.bottom, Colors.white);
  }

  /// A GIMP-style upward triangle whose tip touches the bar at [x].
  void _thumbAt(Canvas canvas, double x, double barBottom, Color fill) {
    const w = 16.0, h = 12.0;
    final tri = Path()
      ..moveTo(x, barBottom + 1)
      ..lineTo(x + w / 2, barBottom + 1 + h)
      ..lineTo(x - w / 2, barBottom + 1 + h)
      ..close();
    canvas.drawPath(tri, Paint()..color = fill);
    canvas.drawPath(
      tri,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white38,
    );
  }

  @override
  bool shouldRepaint(_LevelsSliderPainter o) =>
      o.low != low || o.gammaTh != gammaTh || o.high != high;
}

/// The Constrain pill's symbol (ADR 0050): the directions a positioning drag may take, drawn
/// as rays from a center. Free is a ring (any direction), Straight a plus (horizontal or
/// vertical), Diagonal an eight-pointed star (those and the two 45° diagonals), Isometric the
/// three iso axes (a vertical and the two 2:1 slopes, ADR 0055). One symbol at a time and no
/// text: the pill has to cover as little of the canvas as possible.
class ConstrainGlyphPainter extends CustomPainter {
  const ConstrainGlyphPainter(this.mode, this.color);

  final ConstrainMode mode;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.27; // ray length; ~9 px in the 34 px button
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    if (mode == ConstrainMode.free) {
      canvas.drawCircle(c, r * 0.8, stroke);
      canvas.drawCircle(c, 1.5, Paint()..color = color);
      return;
    }
    if (mode == ConstrainMode.isometric) {
      // The three iso axes (ADR 0055). A 2:1 slope's unit vector is (2, 1)/√5; the slopes run
      // a little longer than the vertical so the flat X reads at this size.
      final sx = r * 1.15 * 0.894, sy = r * 1.15 * 0.447;
      canvas.drawLine(c - Offset(0, r), c + Offset(0, r), stroke);
      canvas.drawLine(c - Offset(sx, sy), c + Offset(sx, sy), stroke);
      canvas.drawLine(c - Offset(sx, -sy), c + Offset(sx, -sy), stroke);
      return;
    }
    canvas.drawLine(c - Offset(r, 0), c + Offset(r, 0), stroke);
    canvas.drawLine(c - Offset(0, r), c + Offset(0, r), stroke);
    if (mode == ConstrainMode.diagonal) {
      final d = r * 0.62; // per-axis reach of a diagonal ray: a little shorter than the axes
      canvas.drawLine(c - Offset(d, d), c + Offset(d, d), stroke);
      canvas.drawLine(c - Offset(d, -d), c + Offset(d, -d), stroke);
    }
  }

  @override
  bool shouldRepaint(ConstrainGlyphPainter old) => old.mode != mode || old.color != color;
}

/// The mark on a palette swatch that holds the current color: a black dot in a white rim, so it
/// reads on any swatch color, the transparency checker included.
class CurrentColorDot extends StatelessWidget {
  final double size;
  const CurrentColorDot({super.key, required this.size});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.black,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: size * 0.2),
          ),
        ),
      );
}
