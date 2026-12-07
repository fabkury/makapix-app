// The shell's read model of Live layers and Effects (ADR 0064): what `frame_detail` says a
// layer holds, the Effect spec as editable fields, the default spec of a new Effect, and the
// settings a Text or Emoji layer carries for the shell. Pure Dart, tested without the engine;
// every range here mirrors `crates/engine/src/fx.rs` and `crates/engine/src/live.rs`.
// l10n-ignore-file: engine spec tokens, never shown as they are

import 'dart:convert';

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

/// What a Live layer is: `shape`, `line`, `text`, `emoji` or `gradient`, and its spec.
class LiveInfo {
  const LiveInfo(this.kind, this.spec);
  final String kind;
  final String spec;

  bool get isFigure => kind == 'shape' || kind == 'line';

  bool get isGradient => kind == 'gradient';

  /// Whether the engine draws the layer from its settings: the shell never redraws it, and
  /// Rotate and Resize change those settings instead of pixels (ADR 0072, 0074).
  bool get engineDrawn => isFigure || isGradient;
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
  return LiveInfo(raw['kind'] as String, raw['spec'] as String);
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
  });

  final String words;
  final String font;
  final int align;
  final int letter, line;
  final int? wrap;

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
    required this.color,
    required this.fill,
    required this.lineWidth,
    required this.aa,
    required this.symMode,
    required this.symAx,
    required this.symAy,
    required this.wrapMode,
  });

  final String kind;
  final int ax, ay, bx, by, rotMrad, tipMilli;
  final String color;
  final bool fill, aa;
  final int lineWidth;

  /// 0 off, 1 h, 2 v, 3 both (the shell's mode index).
  final int symMode, wrapMode;
  final int? symAx, symAy;

  static const _modes = ['off', 'h', 'v', 'both'];

  static LiveShape? parse(String spec) {
    final t = spec.split(',');
    if (t.length != 16 || t[0] != 'shape') return null;
    int? n(int i) => int.tryParse(t[i]);
    final v = [for (var i = 2; i <= 7; i++) n(i)];
    final lw = n(10);
    final sym = _modes.indexOf(t[12]), wrap = _modes.indexOf(t[15]);
    if (v.contains(null) || lw == null || sym < 0 || wrap < 0) return null;
    return LiveShape(
      kind: t[1],
      ax: v[0]!,
      ay: v[1]!,
      bx: v[2]!,
      by: v[3]!,
      rotMrad: v[4]!,
      tipMilli: v[5]!,
      color: t[8],
      fill: t[9] == 'fill',
      lineWidth: lw,
      aa: t[11] == 'aa',
      symMode: sym,
      symAx: n(13),
      symAy: n(14),
      wrapMode: wrap,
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
