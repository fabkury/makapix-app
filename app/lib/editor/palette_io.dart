// Pure palette I/O and layout logic for the palette page: .gpl/.json parsing, GPL export,
// DSL-safe name sanitising, state-JSON extraction, and swatch-grid math. No engine, no widgets —
// unit-testable without the native binary (the same split as tools.dart's restoreHiddenTool).

import 'dart:convert';
import 'dart:ui' show Color;

import 'package:makapix_club/l10n/l10n.dart';

/// One palette as shown on the palette page: a name plus its swatch colors, with optional
/// per-entry display names ([names] is aligned with [colors] when non-empty; null = unnamed).
/// The [PaletteInfo.credit] of the preset that is a console's colors, not someone's palette:
/// its card reads "NES hardware" in the current language, where the others read "by" and the author's name.
const String kPresetCreditNesHardware = '@nes-hardware'; // l10n-ignore: marker, never shown

class PaletteInfo {
  const PaletteInfo(this.name, this.colors, {this.names = const [], this.credit});
  final String name;
  final List<Color> colors;
  final List<String?> names;

  /// Who made a bundled preset: an author's name, or [kPresetCreditNesHardware]. Null for every
  /// other palette; it is shown on the preset's card only and does not travel with a copy.
  final String? credit;

  /// The name to show. Every new drawing starts with a palette the engine names "Default",
  /// in English, inside the document; that one reads in the current language. A name the
  /// artist typed is shown as typed.
  String get shownName => name == kEnginePaletteName ? appL10n.paletteBuiltinName : name;

  /// The display name of entry [i], or null when it has none.
  String? nameOf(int i) => (i >= 0 && i < names.length) ? names[i] : null;
}

/// What the engine names the palette a new drawing starts with (`document.rs`).
const String kEnginePaletteName = 'Default'; // l10n-ignore: stored in the document

/// '#RRGGBBAA' — the hex form the DSL and the engine state JSON use.
String hexRgba(Color c) {
  String two(int x) => x.toRadixString(16).padLeft(2, '0');
  final v = c.toARGB32(); // 8-bit ARGB, reordered to #RRGGBBAA
  return '#${two((v >> 16) & 0xFF)}${two((v >> 8) & 0xFF)}${two(v & 0xFF)}${two((v >> 24) & 0xFF)}'.toUpperCase();
}

/// Parses '#RRGGBB' or '#RRGGBBAA' (leading '#' optional).
Color parseHexColor(String h) {
  h = h.replaceAll('#', '');
  if (h.length == 6) h = '${h}FF'; // l10n-ignore: hex digits
  final v = int.parse(h, radix: 16);
  return Color.fromARGB(v & 0xFF, (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF);
}

/// Makes a free-text palette name safe to embed in a DSL statement and in the engine's
/// hand-built state JSON: the engine splits scripts on newlines and ';', maps '"' to "'"
/// when emitting JSON, and does not escape backslashes at all.
String sanitizePaletteName(String raw, {String? fallback}) {
  var s = raw
      .replaceAll(RegExp(r'[;\r\n]'), ' ')
      .replaceAll('"', "'")
      .replaceAll(r'\', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (s.length > 64) s = s.substring(0, 64).trim();
  return s.isEmpty ? (fallback ?? appL10n.paletteDefaultName) : s;
}

/// Parses a palette file: a JSON array of hex strings, or a GIMP/Lospec .gpl. The name comes
/// from a 'Name:' or '#Palette Name:' header when present, else [fallbackName] (the caller
/// usually passes the filename stem). GPL rows are "R G B [hex] [label]"; alpha stays 255.
/// A label becomes the color's name (a bead code, a GIMP color name); the hex column Lospec
/// and this app's own export write is not a label, nor is GIMP's placeholder "Untitled".
PaletteInfo parsePaletteFile(String text, {required String fallbackName}) {
  final t = text.trim();
  if (t.startsWith('[')) {
    try {
      final colors = [for (final h in json.decode(t) as List) parseHexColor(h.toString())];
      return PaletteInfo(fallbackName, colors);
    } catch (_) {} // not a usable JSON array — fall through to the line parser
  }
  var name = fallbackName;
  final lospecName = RegExp(r'^#\s*Palette\s+Name:\s*(.+)$', caseSensitive: false);
  final out = <Color>[];
  final names = <String?>[];
  final hexColumn = RegExp(r'^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');
  for (final line in text.split('\n')) {
    final l = line.trim();
    if (l.isEmpty) continue;
    if (l.startsWith('Name:')) {
      final n = l.substring('Name:'.length).trim(); // l10n-ignore: .gpl file format
      if (n.isNotEmpty) name = n;
      continue;
    }
    final m = lospecName.firstMatch(l);
    if (m != null) {
      final n = m.group(1)!.trim();
      if (n.isNotEmpty) name = n;
      continue;
    }
    if (l.startsWith('#') || l.startsWith('GIMP') || l.startsWith('Columns:')) continue;
    final parts = l.split(RegExp(r'\s+'));
    if (parts.length >= 3) {
      final r = int.tryParse(parts[0]), g = int.tryParse(parts[1]), b = int.tryParse(parts[2]);
      if (r != null && g != null && b != null) {
        out.add(Color.fromARGB(255, r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255)));
        final rest = parts.sublist(parts.length > 3 && hexColumn.hasMatch(parts[3]) ? 4 : 3).join(' ');
        names.add(rest.isEmpty || rest == 'Untitled' ? null : rest); // l10n-ignore: .gpl file format
      }
    }
  }
  return PaletteInfo(name, out, names: names.any((n) => n != null) ? names : const []);
}

/// GIMP .gpl text for [colors] (alpha is kept in a 4th hex column, ignored on re-import).
String encodeGpl(String name, List<Color> colors) {
  final sb = StringBuffer('GIMP Palette\nName: $name\nColumns: 0\n#\n'); // l10n-ignore: .gpl file format
  for (final c in colors) {
    sb.writeln('${(c.r * 255).round()}\t${(c.g * 255).round()}\t${(c.b * 255).round()}\t${hexRgba(c)}');
  }
  return sb.toString();
}

/// All palettes (name + colors) from the engine state JSON's 'palettes' key.
List<PaletteInfo> palettesFromState(Map<String, dynamic> state) {
  final raw = state['palettes'];
  if (raw is! List) return const [];
  return [
    for (final p in raw)
      if (p is Map)
        PaletteInfo(
          (p['name'] ?? appL10n.paletteDefaultName).toString(),
          [for (final h in (p['colors'] as List? ?? const [])) parseHexColor(h.toString())],
          names: [
            for (final n in (p['names'] as List? ?? const [])) n.toString().isEmpty ? null : n.toString(),
          ],
        ),
  ];
}

/// Swap partners for moving swatch [cur] of [n] around the row-2 strip, expressed in the four
/// on-screen directions. The strip is two lanes of pairs (even index = first lane, odd = second)
/// scrolling along its main axis — a horizontal strip in portrait, a vertical one in landscape
/// ([vertical] = true). Portrait: prev/next pair (±2) is left/right and the lane swap (±1) is
/// up/down; landscape transposes the grid, so ±2 becomes up/down and the lane swap becomes
/// left/right. `null` = no neighbor that way (button disabled).
///
/// [lanes] is 2 for the row-2 strip. The Swatches sheet (ADR 0090) runs 1 to 3 lanes: the same
/// rule, with ±[lanes] along the strip and ±1 across it inside one column.
({int? left, int? right, int? up, int? down}) paletteMoveTargets(int cur, int n,
    {required bool vertical, int lanes = 2}) {
  final prevPair = cur - lanes >= 0 ? cur - lanes : null; // toward the strip's start
  final nextPair = cur + lanes < n ? cur + lanes : null; // toward its end
  final firstLane = cur % lanes > 0 ? cur - 1 : null; // not in the first lane → the slot before
  final secondLane = (cur % lanes < lanes - 1 && cur + 1 < n) ? cur + 1 : null; // → the slot after
  return vertical
      ? (left: firstLane, right: secondLane, up: prevPair, down: nextPair)
      : (left: prevPair, right: nextPair, up: firstLane, down: secondLane);
}

/// How many lanes the Swatches sheet (ADR 0090) uses for [n] swatches of [laneWidth] in a strip
/// [width] wide: as few as hold them all without scrolling, and never more than [maxLanes]
/// (past that the strip scrolls sideways).
int swatchSheetLanes(int n, double width, double laneWidth, {int maxLanes = 3}) {
  final perLane = (width / laneWidth).floor().clamp(1, 1 << 20);
  return ((n + perLane - 1) ~/ perLane).clamp(1, maxLanes);
}

/// How many swatches fit in one row of [rowWidth] (never less than 1).
int swatchColumns(double rowWidth, {double swatch = 24, double spacing = 4}) {
  final n = ((rowWidth + spacing) / (swatch + spacing)).floor();
  return n < 1 ? 1 : n;
}

/// How a preview of [count] swatches lays out in [rowWidth] under the [maxRows] height cap.
/// When everything fits, it is one static grid of `columns` per row. When it does not, the
/// preview `scrolls` sideways through blocks of `columns` × [maxRows] swatches, and the
/// columns are narrowed so at least [peek] px of the next block shows at the right edge:
/// the clipped swatch is the cue that there is more to drag in.
({int columns, bool scrolls}) swatchLayout(int count, double rowWidth, {int maxRows = 3, double peek = 12}) {
  final fit = swatchColumns(rowWidth);
  if (count <= fit * maxRows) return (columns: fit, scrolls: false);
  return (columns: swatchColumns(rowWidth - peek), scrolls: true);
}

/// The batched DSL that creates a new palette and fills it — one engine.run call, so the
/// row-2 strip never observes a half-imported palette. [names], when given, is aligned with
/// [colors] (null = unnamed): `NewPalette` activates the new palette, so each
/// `NamePaletteColor` that follows names a slot of it.
String buildImportScript(String name, List<Color> colors, {List<String?> names = const []}) {
  final sb = StringBuffer('NewPalette(${sanitizePaletteName(name)})');
  for (final c in colors) {
    sb.write('\nAddPaletteColor(${hexRgba(c)})');
  }
  for (var i = 0; i < names.length && i < colors.length; i++) {
    final n = names[i] == null ? '' : sanitizePaletteName(names[i]!, fallback: '');
    if (n.isNotEmpty) sb.write('\nNamePaletteColor($i, $n)');
  }
  return sb.toString();
}
