// The shell's read model of Live layers and Effects (ADR 0064): what `frame_detail` says a
// layer holds, the Effect spec as editable fields, the default spec of a new Effect, and the
// settings a Text or Emoji layer carries for the shell. Pure Dart, tested without the engine;
// every range here mirrors `crates/engine/src/fx.rs` and `crates/engine/src/live.rs`.
// l10n-ignore-file: engine spec tokens, never shown as they are

import 'dart:convert';
import 'dart:math' as math;

/// Effects a layer may carry (`fx::MAX_EFFECTS`).
const int kMaxEffects = 16;

/// The Effect kinds in the order the Add list shows them.
const List<String> kFxKinds = [
  'outline',
  'shadow',
  'color',
  'gradient',
  'transform',
  'hsv',
  'bc',
  'levels',
  'invert',
  'palettize',
];

/// One Effect of a layer: its switch and its spec (`kind,arg,arg…`).
class FxItem {
  const FxItem(this.on, this.spec);
  final bool on;
  final String spec;

  List<String> get tokens => spec.split(',');
  String get kind => spec.split(',').first;
}

/// What a Live layer is: `shape`, `line`, `text`, `emoji`, `gradient` or `curve`, and its spec.
class LiveInfo {
  const LiveInfo(this.kind, this.spec, {this.center2});
  final String kind;
  final String spec;

  /// The point the layer turns and scales about, in half pixels; null where the engine names
  /// none (a Text or Emoji layer).
  final (int, int)? center2;

  bool get isFigure => kind == 'shape' || kind == 'line';

  bool get isGradient => kind == 'gradient';

  bool get isCurve => kind == 'curve';

  /// Whether the engine draws the layer from its settings: the shell never redraws it, and
  /// Rotate and Resize change those settings instead of pixels (ADR 0072, 0074, 0095).
  bool get engineDrawn => isFigure || isGradient || isCurve;
}

/// The Effects of a `frame_detail` layer entry, in list order. Tolerant of anything malformed.
List<FxItem> layerFx(Object? layer) {
  if (layer is! Map) return const [];
  final raw = layer['fx'];
  if (raw is! List) return const [];
  return [
    for (final e in raw)
      if (e is Map && e['spec'] is String) FxItem(e['on'] != false, e['spec'] as String),
  ];
}

/// The Live entry of a `frame_detail` layer, or null for a Pixel layer.
LiveInfo? layerLive(Object? layer) {
  if (layer is! Map) return null;
  final raw = layer['live'];
  if (raw is! Map || raw['kind'] is! String || raw['spec'] is! String) return null;
  final c = raw['c2'];
  return LiveInfo(raw['kind'] as String, raw['spec'] as String,
      center2: c is List && c.length == 2 && c[0] is int && c[1] is int ? (c[0] as int, c[1] as int) : null);
}

/// [spec] with token [i] replaced by [value].
String fxSet(String spec, int i, Object value) {
  final t = spec.split(',');
  if (i < 0 || i >= t.length) return spec;
  t[i] = '$value';
  return t.join(',');
}

/// Token [i] of [spec] as a whole number (0 when absent or not a number).
int fxInt(String spec, int i) {
  final t = spec.split(',');
  return i < t.length ? (int.tryParse(t[i]) ?? 0) : 0;
}

/// Token [i] of [spec] (empty when absent).
String fxTok(String spec, int i) {
  final t = spec.split(',');
  return i < t.length ? t[i] : '';
}

/// What the Gradient tool is set to, for a new Gradient overlay.
class GradientSeed {
  const GradientSeed({required this.kind, required this.smooth, required this.dither, required this.stops});
  final String kind;
  final bool smooth;
  final String dither;

  /// `#RRGGBBAA` colors, evenly spaced.
  final List<String> stops;

  /// The trailing spec tokens `#C@T,…` with positions in thousandths.
  String get stopTokens {
    final n = stops.length;
    return [for (var i = 0; i < n; i++) '${stops[i]}@${n < 2 ? 0 : (i * 1000 / (n - 1)).round()}'].join(',');
  }
}

/// The spec a new Effect of [kind] starts with. [color] is `#RRGGBBAA`; [w] × [h] is the
/// canvas; [palette] the active palette's index; [pivot2] where a Transform turns about, in
/// half pixels (the canvas center when null).
String fxDefault(String kind,
    {required String color, required int w, required int h, required GradientSeed gradient, int palette = 0, (int, int)? pivot2}) {
  switch (kind) {
    case 'outline':
      return 'outline,$color,outside,square,1';
    case 'shadow':
      return 'shadow,#000000FF,1,1';
    case 'color':
      return 'color,$color,Normal';
    case 'gradient':
      return 'gradient,${gradient.kind},0,0,${w - 1},0,255,Normal,${gradient.smooth ? 'smooth' : 'linear'},${gradient.dither},${gradient.stopTokens}';
    case 'transform':
      // The pivot is in half pixels: the canvas center, unless the caller knows better.
      return 'transform,${pivot2?.$1 ?? w},${pivot2?.$2 ?? h},0,0,1000,1000,0,0,0,none,plain,1000';
    case 'hsv':
      return 'hsv,0,0,0';
    case 'bc':
      return 'bc,0,1000';
    case 'levels':
      return 'levels,0,1000,255';
    case 'invert':
      return 'invert';
    case 'palettize':
      return 'palettize,$palette,plain';
  }
  return kind;
}

/// Whether a Shape or Line layer can take the Transform [spec] into its own settings and be
/// drawn afresh (ADR 0072): no skew, and one scale for both axes. The engine resamples the
/// figure's pixels for any other.
bool fxTransformFitsFigure(String spec) => fxInt(spec, 5) == fxInt(spec, 6) && fxInt(spec, 8) == 0 && fxInt(spec, 9) == 0;

/// A Transform Effect's spec taken apart, as geometry (ADR 0076): where the layer's content is
/// shown, given where it is. The shell draws a Draft's handles through it and reads a drag
/// back through it, so the handles sit on the picture and the picture follows the finger.
///
/// Positions are in continuous canvas pixels: pixel `i` spans `i` to `i + 1`, its center is
/// `i + 0.5`. Mirrors `fx::Transform` in `crates/engine/src/fx.rs`:
/// `shown = pivot + offset + R(rot) · K(skew) · S(scale, flips) · (made − pivot)`.
class FxTransform {
  const FxTransform({
    required this.px2,
    required this.py2,
    required this.ox,
    required this.oy,
    required this.sx,
    required this.sy,
    required this.rot,
    required this.kx,
    required this.ky,
    required this.flipH,
    required this.flipV,
  });

  /// The pivot in half pixels; the offset in pixels; scale and skew in thousandths; the
  /// rotation in milliradians, clockwise.
  final int px2, py2, ox, oy, sx, sy, rot, kx, ky;
  final bool flipH, flipV;

  static FxTransform? parse(String spec) {
    final t = spec.split(',');
    if (t.length < 11 || t[0] != 'transform') return null;
    final v = [for (var i = 1; i <= 9; i++) int.tryParse(t[i])];
    if (v.contains(null)) return null;
    return FxTransform(
      px2: v[0]!,
      py2: v[1]!,
      ox: v[2]!,
      oy: v[3]!,
      sx: v[4]!,
      sy: v[5]!,
      rot: v[6]!,
      kx: v[7]!,
      ky: v[8]!,
      flipH: t[10] == 'h' || t[10] == 'both',
      flipV: t[10] == 'v' || t[10] == 'both',
    );
  }

  bool get isIdentity => ox == 0 && oy == 0 && sx == 1000 && sy == 1000 && rot == 0 && kx == 0 && ky == 0 && !flipH && !flipV;

  /// Whether a Shape or Line layer takes this into its own settings (ADR 0072).
  bool get fitsFigure => kx == 0 && ky == 0 && sx == sy;

  /// The linear part, row-major. Quarter turns are exact, as the engine's are.
  List<double> get matrix {
    final angle = rot / 1000.0;
    const halfPi = 1.5707963267948966;
    final quarter = (angle / halfPi).roundToDouble();
    double sn, cs;
    if ((angle - quarter * halfPi).abs() < 2e-3) {
      (sn, cs) = const [(0.0, 1.0), (1.0, 0.0), (0.0, -1.0), (-1.0, 0.0)][quarter.toInt() % 4];
    } else {
      (sn, cs) = (math.sin(angle), math.cos(angle));
    }
    final fx = sx / 1000.0 * (flipH ? -1.0 : 1.0), fy = sy / 1000.0 * (flipV ? -1.0 : 1.0);
    final skx = kx / 1000.0, sky = ky / 1000.0;
    final k11 = fx, k12 = skx * fy, k21 = sky * fx, k22 = fy;
    return [cs * k11 - sn * k21, cs * k12 - sn * k22, sn * k11 + cs * k21, sn * k12 + cs * k22];
  }

  double get det {
    final m = matrix;
    return m[0] * m[3] - m[1] * m[2];
  }

  /// Whether what is shown is a mirror image of what is there.
  bool get mirrors => det < 0;

  /// How many shown pixels one pixel of the content spans (the mean of both axes).
  double get zoom => math.sqrt(det.abs());

  /// A vector of the content as it is shown.
  (double, double) applyVec(double x, double y) {
    final m = matrix;
    return (m[0] * x + m[1] * y, m[2] * x + m[3] * y);
  }

  /// The vector of the content that is shown as ([x], [y]).
  (double, double) unapplyVec(double x, double y) {
    final m = matrix;
    final d = m[0] * m[3] - m[1] * m[2];
    if (d == 0) return (x, y);
    return ((m[3] * x - m[1] * y) / d, (-m[2] * x + m[0] * y) / d);
  }

  /// Where the content's point ([x], [y]) is shown.
  (double, double) apply(double x, double y) {
    final (vx, vy) = applyVec(x - px2 / 2, y - py2 / 2);
    return (px2 / 2 + ox + vx, py2 / 2 + oy + vy);
  }

  /// The content's point that is shown at ([x], [y]).
  (double, double) unapply(double x, double y) {
    final (vx, vy) = unapplyVec(x - px2 / 2 - ox, y - py2 / 2 - oy);
    return (px2 / 2 + vx, py2 / 2 + vy);
  }

  // The translation of pixel indices: whole under a quarter turn or a flip, where the engine
  // keeps whole pixels whole.
  (double, double) get _cellShift {
    final m = matrix;
    final cx = px2 / 2 - 0.5, cy = py2 / 2 - 0.5;
    final x = cx + ox - (m[0] * cx + m[1] * cy), y = cy + oy - (m[2] * cx + m[3] * cy);
    if (m.any((v) => v != 0 && v.abs() != 1)) return (x, y);
    return ((x + 0.5).floorToDouble(), (y + 0.5).floorToDouble());
  }

  /// Where the curve's point ([x], [y]) is shown, both as pixel indices (a whole number is a
  /// pixel's center): a port of the engine's `CurveLive::transformed` (ADR 0095).
  (double, double) applyCell(double x, double y) {
    final (vx, vy) = applyVec(x, y);
    final (sx, sy) = _cellShift;
    return (vx + sx, vy + sy);
  }

  /// The inverse of [applyCell].
  (double, double) unapplyCell(double x, double y) {
    final (sx, sy) = _cellShift;
    return unapplyVec(x - sx, y - sy);
  }

  /// The angle (radians, clockwise) a figure whose own angle is [rot] is shown at: what the
  /// engine adds up when the Transform goes into the figure's settings
  /// (`ShapeSpec::transformed`). A flip mirrors the figure's own turn, and a top-to-bottom
  /// flip is the left-to-right one turned half way round. For a Transform a figure cannot
  /// take, the direction its own axis is shown in.
  double shownRot(double rot) {
    if (!fitsFigure) {
      final (x, y) = applyVec(math.cos(rot), math.sin(rot));
      return math.atan2(y, x);
    }
    return _wrapAngle(this.rot / 1000.0 + (flipH == flipV ? rot : -rot) + (flipV ? math.pi : 0.0));
  }

  /// The figure's own angle that is shown as [theta]: the inverse of [shownRot].
  double madeRot(double theta) {
    if (!fitsFigure) {
      final (x, y) = unapplyVec(math.cos(theta), math.sin(theta));
      return math.atan2(y, x);
    }
    final own = theta - rot / 1000.0 - (flipV ? math.pi : 0.0);
    return _wrapAngle(flipH == flipV ? own : -own);
  }

  /// [a] as the same angle in (-π, π], the range a dragged handle reports.
  static double _wrapAngle(double a) {
    var r = a % (2 * math.pi); // non-negative in Dart
    if (r > math.pi) r -= 2 * math.pi;
    return r;
  }

  /// The angle a turn of the content by [a] is seen as: the other way round in a mirror.
  double shownTurn(double a) => mirrors ? -a : a;

  /// Where the two corners (or ends) `a` and `b` of a figure are shown: a port of the
  /// engine's `ShapeSpec::transformed`, so the handles frame the very pixels it draws.
  /// [points] is for a Line or a gradient, whose two ends are each sent on their own; a
  /// Shape's center moves and its corner-to-corner vector turns and scales about it, the
  /// cover scaling and not the distance between the corner pixels. [rotMrad] is the figure's
  /// own angle. Pixel indices in, pixel indices out.
  ({double ax, double ay, double bx, double by}) foldEnds(int ax, int ay, int bx, int by,
      {required bool points, int rotMrad = 0}) {
    double halfUp(double v) => (v + 0.5).floorToDouble();
    final m = matrix;
    final px = px2 / 2, py = py2 / 2;
    if (points || !fitsFigure) {
      (double, double) map(int x, int y) {
        final dx = x + 0.5 - px, dy = y + 0.5 - py;
        return (halfUp(px + ox + m[0] * dx + m[1] * dy - 0.5), halfUp(py + oy + m[2] * dx + m[3] * dy - 0.5));
      }

      final (nax, nay) = map(ax, ay);
      final (nbx, nby) = map(bx, by);
      return (ax: nax, ay: nay, bx: nbx, by: nby);
    }
    final dx = (ax + bx + 1) / 2 - px, dy = (ay + by + 1) / 2 - py;
    final c2x = halfUp(2 * (px + ox + m[0] * dx + m[1] * dy) - 1);
    final c2y = halfUp(2 * (py + oy + m[2] * dx + m[3] * dy) - 1);
    var vx = (bx - ax).toDouble(), vy = (by - ay).toDouble();
    if (sx != 1000) {
      final s = sx / 1000.0;
      double grow(double l) {
        final g = s * (l.abs() + 1) - 1;
        return (g < 0 ? 0.0 : g) * (l < 0 ? -1 : 1);
      }

      if (rotMrad == 0) {
        (vx, vy) = (grow(vx) / s, grow(vy) / s);
      } else {
        final sn = math.sin(rotMrad / 1000.0), cs = math.cos(rotMrad / 1000.0);
        final lx = grow(cs * vx + sn * vy), ly = grow(-sn * vx + cs * vy);
        (vx, vy) = ((cs * lx - sn * ly) / s, (sn * lx + cs * ly) / s);
      }
    }
    final nbx = halfUp((c2x + m[0] * vx + m[1] * vy) / 2);
    final nby = halfUp((c2y + m[2] * vx + m[3] * vy) / 2);
    return (ax: c2x - nbx, ay: c2y - nby, bx: nbx, by: nby);
  }
}


/// The settings of a Transform Effect while the Transform box edits it (ADR 0086): the whole
/// spec as numbers, and one method per handle of the box. Every method gives back new
/// settings, in the ranges `fx::Transform::clamped` keeps, and changes one thing: a corner
/// the scale, the knob the angle, the dot the pivot, a drag of the body the offset. So the
/// numbers stay the artist's own; nothing is worked back out of a matrix.
///
/// Positions are continuous canvas pixels, as in [FxTransform].
class TfEdit {
  const TfEdit({
    required this.px2,
    required this.py2,
    required this.ox,
    required this.oy,
    required this.sx,
    required this.sy,
    required this.rot,
    required this.kx,
    required this.ky,
    required this.flipH,
    required this.flipV,
    required this.clean,
    required this.cleanWidth,
  });

  /// As [FxTransform]; [clean] and [cleanWidth] (thousandths) are the cleanEdge resampling.
  final int px2, py2, ox, oy, sx, sy, rot, kx, ky, cleanWidth;
  final bool flipH, flipV, clean;

  static const int minScale = 100, maxScale = 16000, maxCoord = 8192;

  static TfEdit? parse(String spec) {
    final g = FxTransform.parse(spec);
    if (g == null) return null;
    final t = spec.split(',');
    return TfEdit(
      px2: g.px2,
      py2: g.py2,
      ox: g.ox,
      oy: g.oy,
      sx: g.sx,
      sy: g.sy,
      rot: g.rot,
      kx: g.kx,
      ky: g.ky,
      flipH: g.flipH,
      flipV: g.flipV,
      clean: t.length > 11 && t[11] == 'clean',
      cleanWidth: t.length > 12 ? (int.tryParse(t[12]) ?? 1000) : 1000,
    );
  }

  String get spec {
    final flip = flipH && flipV ? 'both' : (flipH ? 'h' : (flipV ? 'v' : 'none'));
    return 'transform,$px2,$py2,$ox,$oy,$sx,$sy,$rot,$kx,$ky,$flip,${clean ? 'clean' : 'plain'},$cleanWidth';
  }

  FxTransform get geo => FxTransform(
      px2: px2, py2: py2, ox: ox, oy: oy, sx: sx, sy: sy, rot: rot, kx: kx, ky: ky, flipH: flipH, flipV: flipV);

  TfEdit copyWith({
    int? px2,
    int? py2,
    int? ox,
    int? oy,
    int? sx,
    int? sy,
    int? rot,
    bool? flipH,
    bool? flipV,
    bool? clean,
    int? cleanWidth,
  }) =>
      TfEdit(
        px2: (px2 ?? this.px2).clamp(-2 * maxCoord, 2 * maxCoord),
        py2: (py2 ?? this.py2).clamp(-2 * maxCoord, 2 * maxCoord),
        ox: (ox ?? this.ox).clamp(-maxCoord, maxCoord),
        oy: (oy ?? this.oy).clamp(-maxCoord, maxCoord),
        sx: (sx ?? this.sx).clamp(minScale, maxScale),
        sy: (sy ?? this.sy).clamp(minScale, maxScale),
        rot: (rot ?? this.rot) % 6283, // non-negative in Dart
        kx: kx,
        ky: ky,
        flipH: flipH ?? this.flipH,
        flipV: flipV ?? this.flipV,
        clean: clean ?? this.clean,
        cleanWidth: (cleanWidth ?? this.cleanWidth).clamp(0, 2000),
      );

  /// Where the pivot is shown: the point the content turns and scales about.
  (double, double) get pivotShown => (px2 / 2 + ox, py2 / 2 + oy);

  /// The angle in radians, clockwise, in (-π, π].
  double get angle {
    var a = rot / 1000.0;
    if (a > math.pi) a -= 2 * math.pi;
    return a;
  }

  /// Turned to [rad] (clockwise). A dragged angle lands on whole degrees, so the quarter
  /// turns, which the engine resamples exactly, can be reached by hand; a typed one
  /// ([whole] false) keeps its decimal.
  TfEdit turnedTo(double rad, {bool whole = true}) {
    final r = whole ? (rad * 180 / math.pi).roundToDouble() * math.pi / 180 : rad;
    return copyWith(rot: (r * 1000).round());
  }

  /// Scaled so that the content's point ([hx], [hy]) (a corner of the box, or the middle of
  /// a side) is shown under the finger at ([qx], [qy]). Call it on the settings the drag began
  /// with. With [lock] both scales change by one factor; otherwise each axis the handle is
  /// off the pivot on ([onX], [onY]: a side handle moves one) takes its own. The finger past
  /// the pivot gives the smallest scale, not a mirror image: the flips do that.
  TfEdit scaledBy(double hx, double hy, double qx, double qy, {required bool lock, bool onX = true, bool onY = true}) {
    final dx = hx - px2 / 2, dy = hy - py2 / 2;
    final (mx, my) = geo.unapply(qx, qy);
    final vx = mx - px2 / 2, vy = my - py2 / 2;
    const near = 0.25; // a handle this close to the pivot on an axis cannot scale that axis
    if (lock) {
      final ux = onX ? dx : 0.0, uy = onY ? dy : 0.0;
      final d2 = ux * ux + uy * uy;
      if (d2 < near * near) return this;
      var f = (vx * ux + vy * uy) / d2;
      final lo = math.max(minScale / sx, minScale / sy), hi = math.min(maxScale / sx, maxScale / sy);
      f = f.isFinite ? f.clamp(lo, hi).toDouble() : lo;
      return copyWith(sx: (sx * f).round(), sy: (sy * f).round());
    }
    int axis(int s, double d, double v) {
      if (d.abs() < near) return s;
      final f = v / d;
      return (f.isFinite && f > 0 ? s * f : minScale.toDouble()).round();
    }

    return copyWith(sx: onX ? axis(sx, dx, vx) : sx, sy: onY ? axis(sy, dy, vy) : sy);
  }

  /// The pivot put where ([qx], [qy]) is shown, with the picture left where it is: the offset
  /// takes up the difference. The pivot sits on half pixels and the offset on whole ones, so
  /// under a turn or a scale the picture can shift by up to half a pixel.
  TfEdit pivotAt(double qx, double qy) {
    final g = geo;
    final (mx, my) = g.unapply(qx, qy);
    final nx2 = (mx * 2).round().clamp(-2 * maxCoord, 2 * maxCoord);
    final ny2 = (my * 2).round().clamp(-2 * maxCoord, 2 * maxCoord);
    final (sx_, sy_) = g.apply(nx2 / 2, ny2 / 2);
    return copyWith(px2: nx2, py2: ny2, ox: (sx_ - nx2 / 2).round(), oy: (sy_ - ny2 / 2).round());
  }

  /// Moved by whole pixels: the picture and the pivot shown go with it.
  TfEdit movedBy(int dx, int dy) => copyWith(ox: ox + dx, oy: oy + dy);
}

/// The handles of the Transform box (ADR 0086), for the content box [box] under [t]: where
/// each is shown, in continuous canvas pixels. Shared by the painter and the hit test.
class TfHandles {
  TfHandles(TfEdit t, this.box) {
    final g = t.geo;
    (double, double) at(double x, double y) => g.apply(x, y);
    final l = box.$1, tp = box.$2, r = box.$3, b = box.$4;
    corners = [at(l, tp), at(r, tp), at(r, b), at(l, b)];
    sides = [at((l + r) / 2, tp), at(r, (tp + b) / 2), at((l + r) / 2, b), at(l, (tp + b) / 2)];
    pivot = t.pivotShown;
  }

  /// The content box: left, top, right, bottom.
  final (double, double, double, double) box;

  /// Top-left, top-right, bottom-right, bottom-left of the content, as shown.
  late final List<(double, double)> corners;

  /// The middles of the top, right, bottom and left sides of the content, as shown.
  late final List<(double, double)> sides;
  late final (double, double) pivot;

  /// The content's own point behind corner [i].
  (double, double) cornerMade(int i) =>
      (i == 0 || i == 3 ? box.$1 : box.$3, i < 2 ? box.$2 : box.$4);

  /// The content's own point behind side [i].
  (double, double) sideMade(int i) => switch (i) {
        0 => ((box.$1 + box.$3) / 2, box.$2),
        1 => (box.$3, (box.$2 + box.$4) / 2),
        2 => ((box.$1 + box.$3) / 2, box.$4),
        _ => (box.$1, (box.$2 + box.$4) / 2),
      };
}

/// A Palettize [spec] aimed at palette [index] (the engine fills the colors in).
String fxPalettizeAim(String spec, int index) => 'palettize,$index,${fxTok(spec, 2) == 'dither' ? 'dither' : 'plain'}';

// ---- Text and Emoji layers: the shell's own settings ------------------------------------

String hexOfBytes(List<int> bytes) {
  final b = StringBuffer();
  for (final v in bytes) {
    b.write(v.toRadixString(16).padLeft(2, '0'));
  }
  return b.toString();
}

List<int>? bytesOfHex(String hex) {
  if (hex.length.isOdd) return null;
  final out = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    final v = int.tryParse(hex.substring(i, i + 2), radix: 16);
    if (v == null) return null;
    out.add(v);
  }
  return out;
}

/// A `text,X,Y,DATA` or `emoji,X,Y,DATA` spec taken apart.
class HeldSpec {
  const HeldSpec(this.x, this.y, this.data);
  final int x, y;
  final Map<String, dynamic> data;

  static HeldSpec? parse(String spec) {
    final t = spec.split(',');
    if (t.length != 4) return null;
    final x = int.tryParse(t[1]), y = int.tryParse(t[2]);
    final bytes = bytesOfHex(t[3]);
    if (x == null || y == null || bytes == null) return null;
    try {
      final m = json.decode(utf8.decode(bytes));
      return m is Map<String, dynamic> ? HeldSpec(x, y, m) : null;
    } catch (_) {
      return null;
    }
  }
}

/// What a Text layer remembers: enough to lay the words out again exactly.
class HeldText {
  const HeldText({
    required this.words,
    required this.font,
    required this.align,
    required this.letter,
    required this.line,
    required this.wrap,
    required this.color,
    required this.dx,
    required this.dy,
    this.size = 1,
  });

  final String words;
  final String font;
  final int align;

  /// Letter and line spacing in Native-size pixels: they grow with [size].
  final int letter, line;

  /// The Wrap width in canvas pixels.
  final int? wrap;

  /// The Text tool's Size (ADR 0080): a whole multiple of the Font's Native size. A layer kept
  /// before the Size existed has none and reads as 1.
  final int size;

  /// `#RRGGBBAA`.
  final String color;

  /// Where the mask sits inside the layout box (so the box can be placed again).
  final int dx, dy;

  String get dataHex => hexOfBytes(utf8.encode(json.encode({
        'v': 1,
        't': words,
        'f': font,
        'a': align,
        'ls': letter,
        'lh': line,
        if (wrap != null) 'w': wrap,
        'c': color,
        'dx': dx,
        'dy': dy,
        if (size != 1) 'z': size,
      })));

  static HeldText? of(Map<String, dynamic> m) {
    final t = m['t'], f = m['f'], c = m['c'];
    if (t is! String || f is! String || c is! String) return null;
    int n(String k) => (m[k] as num?)?.toInt() ?? 0;
    return HeldText(
      words: t,
      font: f,
      align: n('a').clamp(0, 2),
      letter: n('ls'),
      line: n('lh'),
      wrap: (m['w'] as num?)?.toInt(),
      color: c,
      dx: n('dx'),
      dy: n('dy'),
      size: ((m['z'] as num?)?.toInt() ?? 1).clamp(1, 8), // kTextSizeMin..kTextSizeMax
    );
  }

  /// The first words, for the layer's name on screen: at most [max] characters, cut at a
  /// space when there is one.
  String title({int max = 18}) {
    final flat = words.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= max) return flat;
    final cut = flat.substring(0, max);
    final sp = cut.lastIndexOf(' ');
    return '${sp > max ~/ 2 ? cut.substring(0, sp) : cut}…';
  }
}

/// What an Emoji layer remembers.
class HeldEmoji {
  const HeldEmoji(this.id, this.scale);
  final String id;
  final int scale;

  String get dataHex => hexOfBytes(utf8.encode(json.encode({'v': 1, 'e': id, 's': scale})));

  static HeldEmoji? of(Map<String, dynamic> m) {
    final e = m['e'];
    if (e is! String) return null;
    return HeldEmoji(e, ((m['s'] as num?)?.toInt() ?? 1).clamp(1, 8));
  }
}

/// The tool settings every layer drawn by the engine from one color carries: what its tool
/// takes over while the layer is under edit. Mirror and Wrap are the shell's mode indexes: 0
/// off, 1 h, 2 v, 3 both.
class LiveLook {
  const LiveLook(this.color, this.lineWidth, this.aa, this.symMode, this.symAx, this.symAy, this.wrapMode);

  /// `#RRGGBBAA`.
  final String color;
  final int lineWidth;
  final bool aa;
  final int symMode, wrapMode;
  final int? symAx, symAy;

  static const _modes = ['off', 'h', 'v', 'both'];

  /// From the spec's tokens: `#color`, the line width, `aa|crisp`, `sym,ax,ay`, `wrap`.
  static LiveLook? read(String color, String width, String aa, List<String> sym, String wrap) {
    final lw = int.tryParse(width);
    final mode = _modes.indexOf(sym[0]), w = _modes.indexOf(wrap);
    if (lw == null || mode < 0 || w < 0) return null;
    return LiveLook(color, lw, aa == 'aa', mode, int.tryParse(sym[1]), int.tryParse(sym[2]), w);
  }
}

/// A Curve layer's spec taken apart (ADR 0095):
/// `curve,nodes,#color,lw,aa|crisp,sym,ax,ay,wrap,x,y,…`.
class LiveCurve {
  const LiveCurve(this.look, this.nodes, this.chain);
  final LiveLook look;

  /// One digit per point: how the curve passes through it (`CurveShape.nodeDigits`).
  final String nodes;

  /// The flat coordinate list, as the curve verbs take it.
  final List<int> chain;

  static LiveCurve? parse(String spec) {
    final t = spec.split(',');
    if (t.length < 11 || t[0] != 'curve') return null;
    final look = LiveLook.read(t[2], t[3], t[4], t.sublist(5, 8), t[8]);
    final v = [for (final s in t.skip(9)) int.tryParse(s)];
    if (look == null || v.contains(null) || v.length % 6 != 2) return null;
    final segments = v.length ~/ 6;
    if (t[1].length != segments + 1 && (segments == 0 || t[1].length != segments)) return null;
    return LiveCurve(look, t[1], v.cast<int>());
  }
}

/// A Shape or Line layer's spec taken apart
/// (`shape,Kind,ax,ay,bx,by,rot,tip,#color,fill|hollow,lw,aa|crisp,sym,ax,ay,wrap`).
class LiveShape {
  const LiveShape({
    required this.kind,
    required this.ax,
    required this.ay,
    required this.bx,
    required this.by,
    required this.rotMrad,
    required this.tipMilli,
    required this.fill,
    required this.look,
  });

  final String kind;
  final int ax, ay, bx, by, rotMrad, tipMilli;
  final bool fill;
  final LiveLook look;

  static LiveShape? parse(String spec) {
    final t = spec.split(',');
    if (t.length != 16 || t[0] != 'shape') return null;
    int? n(int i) => int.tryParse(t[i]);
    final v = [for (var i = 2; i <= 7; i++) n(i)];
    final look = LiveLook.read(t[8], t[10], t[11], t.sublist(12, 15), t[15]);
    if (v.contains(null) || look == null) return null;
    return LiveShape(
      kind: t[1],
      ax: v[0]!,
      ay: v[1]!,
      bx: v[2]!,
      by: v[3]!,
      rotMrad: v[4]!,
      tipMilli: v[5]!,
      fill: t[9] == 'fill',
      look: look,
    );
  }
}

/// A Gradient layer's spec taken apart (ADR 0074):
/// `gradient,Kind,x0,y0,x1,y1,linear|smooth,dither,#C@T,…` with positions in millionths. The
/// Gradient tool spaces its colors evenly, so the positions are not kept: only the colors.
class LiveGradient {
  const LiveGradient({
    required this.kind,
    required this.ax,
    required this.ay,
    required this.bx,
    required this.by,
    required this.smooth,
    required this.dither,
    required this.colors,
  });

  final String kind;
  final int ax, ay, bx, by;
  final bool smooth;

  /// The dither's token, as `SetGradientDither` takes it.
  final String dither;

  /// `#RRGGBBAA`, first stop to last.
  final List<String> colors;

  static LiveGradient? parse(String spec) => _read(spec, 6);

  /// The same settings of a Gradient overlay Effect, whose spec carries an opacity and a blend
  /// mode before the curve (`gradient,Kind,x0,y0,x1,y1,opacity,blend,linear|smooth,dither,#C@T,…`):
  /// what the Gradient tool edits of it (ADR 0075).
  static LiveGradient? ofOverlay(String spec) => _read(spec, 8);

  /// [curve] is the token that holds `linear` or `smooth`; the dither and the stops follow it.
  static LiveGradient? _read(String spec, int curve) {
    final t = spec.split(',');
    if (t.length < curve + 4 || t[0] != 'gradient') return null;
    final v = [for (var i = 2; i <= 5; i++) int.tryParse(t[i])];
    if (v.contains(null)) return null;
    final colors = <String>[];
    for (final stop in t.skip(curve + 2)) {
      final at = stop.indexOf('@');
      if (at <= 0 || argbOfHex(stop.substring(0, at)) == null) return null;
      colors.add(stop.substring(0, at));
    }
    return LiveGradient(
      kind: t[1],
      ax: v[0]!,
      ay: v[1]!,
      bx: v[2]!,
      by: v[3]!,
      smooth: t[curve] == 'smooth',
      dither: t[curve + 1],
      colors: colors,
    );
  }
}

/// `#RRGGBBAA` as 0xAARRGGBB, or null.
int? argbOfHex(String hex) {
  if (hex.length != 9 || !hex.startsWith('#')) return null;
  final v = int.tryParse(hex.substring(1), radix: 16);
  if (v == null) return null;
  return ((v & 0xFF) << 24) | (v >> 8);
}
