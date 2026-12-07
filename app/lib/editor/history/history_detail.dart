// What a History step says under its name (ADR 0069): the engine's detail parts turned into
// words. A part is `kind:value` (`history::Record::detail` lists the kinds); the engine never
// shows one and the shell never shows one raw. A kind or a keyword this build does not know
// (an engine newer than the shell) is left out, so a row can say less but never says nonsense.
// l10n-ignore-file: the strings here are engine detail kinds and keywords, and unit signs
// (°, %, ×, →) that read the same in every language.
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../blend_l10n.dart';
import '../live/live_l10n.dart';

/// One piece of a detail line: words, or a color to draw as a swatch.
class HistoryDetailPiece {
  const HistoryDetailPiece.text(String this.text) : color = null;
  const HistoryDetailPiece.swatch(Color this.color) : text = null;

  final String? text;
  final Color? color;
}

const _sep = ' · ';

typedef _Msg = String Function(AppLocalizations l);

// The keywords, each the name the control that does it already has.
final Map<String, _Msg> _keywords = {
  'h': (l) => l.helpNameMirrorH,
  'v': (l) => l.helpNameMirrorV,
  'frame': (l) => l.optFrame,
  'all_frames': (l) => l.optAllFrames,
  'all': (l) => l.selectAll,
  'none': (l) => l.selectNone,
  'invert': (l) => l.selectInvert,
  'expand': (l) => l.optExpand,
  'contract': (l) => l.optContract,
  'rect': (l) => l.optRectangle,
  'oval': (l) => l.optOval,
  'lasso': (l) => l.optLasso,
  'poly': (l) => l.optPoly,
  'by_color': (l) => l.toolSelectByColor,
  'layer_px': (l) => l.toolSelectLayer,
  'move': (l) => l.optMoveSelection,
  'show': (l) => l.layersShow,
  'hide': (l) => l.commonHide,
  'lock': (l) => l.optLock,
  'unlock': (l) => l.layersUnlock,
  'opacity': (l) => l.layerOpacity,
  'rename': (l) => l.commonRename,
  'reset': (l) => l.layersReset,
  'down': (l) => l.sheetMergeDown,
  'visible': (l) => l.framesMergeVisible,
  'flatten': (l) => l.framesFlatten,
  'add': (l) => l.fxAdd,
  'remove': (l) => l.commonRemove,
  'paste': (l) => l.optPaste,
  'clear': (l) => l.optClear,
  'reverse': (l) => l.batchReverse,
  'square': (l) => l.optSquare,
  'fill': (l) => l.optFilled,
  'all_layers': (l) => l.optAllLayers,
  'not_contiguous': (l) => l.historyNotContiguous,
  'linear': (l) => l.optLinear,
  'reflected': (l) => l.optReflected,
  'radial': (l) => l.optRadial,
  'diamond': (l) => l.optDiamond,
  'conical': (l) => l.optConical,
};

// The named numbers (`kv:intensity,120`), each the label of its slider.
final Map<String, _Msg> _named = {
  'intensity': (l) => l.optIntensity,
  'threshold': (l) => l.optThreshold,
};

/// Every named number the shell has a label for.
Iterable<String> get historyDetailNamed => _named.keys;

/// The operations whose run is summed up parameter by parameter ([historyRowPieces]): the
/// strokes, figures and fills, which differ from one another in small ways all the time.
const Set<String> kHistoryPaintOps = {
  'pencil', 'brush', 'airbrush', 'eraser', 'bucket', 'gradient', 'dodge', 'burn', 'blur',
  'line', 'rectangle', 'ellipse', 'triangle',
};

/// The most swatches a run's summary shows.
const int kHistoryMaxSwatches = 6;

/// Every keyword the shell has words for (history_detail_test.dart checks each language).
Iterable<String> get historyDetailKeywords => _keywords.keys;

// A number as the engine prints it, without a pointless ".0".
String _num(String s) {
  final v = double.tryParse(s);
  if (v == null) return s;
  return v == v.roundToDouble() ? v.round().toString() : s;
}

// A signed number: +4, −2 (a real minus sign), 0.
String _signed(num v, {int decimals = 0}) {
  final t = v.abs().toStringAsFixed(decimals);
  if (double.parse(t) == 0) return t;
  return '${v < 0 ? '−' : '+'}$t';
}

Color? _color(String hex) {
  final h = hex.startsWith('#') ? hex.substring(1) : hex;
  if (h.length != 8) return null;
  final v = int.tryParse(h, radix: 16);
  if (v == null) return null;
  return Color(((v & 0xFF) << 24) | (v >> 8)); // #RRGGBBAA to ARGB
}

List<double>? _nums(String value, int n) {
  final parts = value.split(',');
  if (parts.length != n) return null;
  final out = [for (final p in parts) double.tryParse(p)];
  return out.contains(null) ? null : out.cast<double>();
}

/// The pieces of one detail part, or nothing when the part is not understood.
List<HistoryDetailPiece> _part(AppLocalizations l, String part) {
  final cut = part.indexOf(':');
  if (cut <= 0) return const [];
  final kind = part.substring(0, cut), value = part.substring(cut + 1);
  List<HistoryDetailPiece> text(String? s) => (s == null || s.isEmpty) ? const [] : [HistoryDetailPiece.text(s)];
  switch (kind) {
    case 'k':
      return text(_keywords[value]?.call(l));
    case 'text':
      return text(value.trim());
    case 'n':
      return text(_num(value));
    case 'deg':
      return text('${_num(value)}°');
    case 'pct':
      return text('${_num(value)}%');
    case 'ms':
      return text('${_num(value)} ms');
    case 'px':
      return text('${_num(value)} px');
    case 'frames':
      final n = int.tryParse(value);
      return text(n == null ? null : l.historyFrames(n));
    case 'layers':
      final n = int.tryParse(value);
      return text(n == null ? null : l.historyLayers(n));
    case 'blend':
      return text(blendName(l, value));
    case 'fx':
      return text(fxName(l, value));
    case 'xy':
      final v = _nums(value, 2);
      return text(v == null ? null : '${_signed(v[0])}, ${_signed(v[1])}');
    case 'scale': // thousandths
      final v = _nums(value, 2);
      if (v == null) return const [];
      String pct(double t) => '${_num((t / 10).toStringAsFixed(1))}%';
      return text(v[0] == v[1] ? pct(v[0]) : '${pct(v[0])} × ${pct(v[1])}');
    case 'size2':
      final sizes = value.split(',');
      if (sizes.length != 2) return const [];
      String size(String s) => s.replaceFirst('x', '×');
      return text('${size(sizes[0])} → ${size(sizes[1])}');
    case 'hsv': // hue in degrees, saturation and value in -1..1, as the tool's sliders show them
      final v = _nums(value, 3);
      if (v == null) return const [];
      return text([
        if (v[0] != 0) 'H ${_signed(v[0])}',
        if (v[1] != 0) 'S ${_signed(v[1], decimals: 2)}',
        if (v[2] != 0) 'V ${_signed(v[2], decimals: 2)}',
      ].join(_sep));
    case 'bc': // brightness delta, contrast factor around 1; the sliders show -255..255 and -100..100
      final v = _nums(value, 2);
      if (v == null) return const [];
      final contrast = ((v[1] - 1) * 100).round();
      return text([
        if (v[0] != 0) '${l.optBrightnessLetter} ${_signed(v[0])}',
        if (contrast != 0) '${l.optContrastLetter} ${_signed(contrast)}',
      ].join(_sep));
    case 'levels': // low input, gamma in thousandths, high input
      final v = _nums(value, 3);
      if (v == null) return const [];
      return text('${v[0].round()} / ${(v[1] / 1000).toStringAsFixed(2)} / ${v[2].round()}');
    case 'kv':
      final at = value.indexOf(',');
      final label = at <= 0 ? null : _named[value.substring(0, at)]?.call(l);
      return text(label == null ? null : '$label ${_num(value.substring(at + 1))}');
    case 'c':
      final c = _color(value);
      return c == null ? const [] : [HistoryDetailPiece.swatch(c)];
    case 'cs':
      final colors = [for (final h in value.split(',')) _color(h)];
      if (colors.contains(null)) return const [];
      return [for (final c in colors) HistoryDetailPiece.swatch(c!)];
    case 'c2':
      final hexes = value.split(',');
      if (hexes.length != 2) return const [];
      final a = _color(hexes[0]), b = _color(hexes[1]);
      if (a == null || b == null) return const [];
      return [HistoryDetailPiece.swatch(a), const HistoryDetailPiece.text(' → '), HistoryDetailPiece.swatch(b)];
  }
  return const [];
}

/// The pieces of one step's detail: its parts in order, a middle dot between them.
List<HistoryDetailPiece> _detail(AppLocalizations l, List<String> parts) {
  final out = <HistoryDetailPiece>[];
  for (final p in parts) {
    final pieces = _part(l, p);
    if (pieces.isEmpty) continue;
    if (out.isNotEmpty) out.add(const HistoryDetailPiece.text(_sep));
    out.addAll(pieces);
  }
  return out;
}

/// The detail line of a row: each of [details] (a row's distinct details, newest first) in
/// words, a comma between them. Empty when there is nothing this build can say.
List<HistoryDetailPiece> historyDetailPieces(AppLocalizations l, List<List<String>> details) {
  final out = <HistoryDetailPiece>[];
  for (final d in details) {
    final pieces = _detail(l, d);
    if (pieces.isEmpty) continue;
    if (out.isNotEmpty) out.add(const HistoryDetailPiece.text(', '));
    out.addAll(pieces);
  }
  return out;
}

/// A run's details summed up parameter by parameter, for the operations whose steps differ
/// in small ways (a run of strokes in five colors and two sizes): the distinct colors as
/// swatches, newest first; each number as its range ("3–5 px", "Intensity 80–120"); then
/// every keyword any step had. Parts of other kinds are left to the steps themselves.
List<HistoryDetailPiece> _merged(AppLocalizations l, List<List<String>> details) {
  final colors = <Color>[];
  final ranges = <String, (double, double)>{}; // `px`, or `kv:<key>`, in first-seen order
  final keywords = <String>[];
  for (final parts in details) {
    for (final part in parts) {
      final cut = part.indexOf(':');
      if (cut <= 0) continue;
      final kind = part.substring(0, cut), value = part.substring(cut + 1);
      void number(String key, String s) {
        final v = double.tryParse(s);
        if (v == null) return;
        final r = ranges[key];
        ranges[key] = r == null ? (v, v) : (v < r.$1 ? v : r.$1, v > r.$2 ? v : r.$2);
      }

      switch (kind) {
        case 'c' || 'cs':
          for (final h in value.split(',')) {
            final c = _color(h);
            if (c != null && !colors.contains(c)) colors.add(c);
          }
        case 'px':
          number('px', value);
        case 'kv':
          final at = value.indexOf(',');
          if (at > 0) number('kv:${value.substring(0, at)}', value.substring(at + 1));
        case 'k':
          if (!keywords.contains(value)) keywords.add(value);
      }
    }
  }
  final groups = <List<HistoryDetailPiece>>[];
  if (colors.isNotEmpty) {
    groups.add([
      for (final c in colors.take(kHistoryMaxSwatches)) HistoryDetailPiece.swatch(c),
      if (colors.length > kHistoryMaxSwatches) const HistoryDetailPiece.text('…'),
    ]);
  }
  for (final e in ranges.entries) {
    final (lo, hi) = e.value;
    String n(double v) => _num(v.toString());
    final span = lo == hi ? n(lo) : '${n(lo)}–${n(hi)}';
    final label = e.key == 'px' ? null : _named[e.key.substring(3)]?.call(l);
    if (e.key == 'px') {
      groups.add([HistoryDetailPiece.text('$span px')]);
    } else if (label != null) {
      groups.add([HistoryDetailPiece.text('$label $span')]);
    }
  }
  for (final k in keywords) {
    final word = _keywords[k]?.call(l);
    if (word != null) groups.add([HistoryDetailPiece.text(word)]);
  }
  final out = <HistoryDetailPiece>[];
  for (final g in groups) {
    if (out.isNotEmpty) out.add(const HistoryDetailPiece.text(_sep));
    out.addAll(g);
  }
  return out;
}

/// The detail line of the row of operation [code]: [historyDetailPieces], except that a run
/// of strokes, figures or fills whose steps differ is summed up parameter by parameter.
List<HistoryDetailPiece> historyRowPieces(AppLocalizations l, String code, List<List<String>> details) =>
    details.length > 1 && kHistoryPaintOps.contains(code) ? _merged(l, details) : historyDetailPieces(l, details);

/// [historyDetailPieces] as plain text, a swatch written as its `■` stand-in (tests, and the
/// row's semantics label).
String historyDetailText(AppLocalizations l, List<List<String>> details, {String code = ''}) =>
    [for (final p in historyRowPieces(l, code, details)) p.text ?? '■'].join();
