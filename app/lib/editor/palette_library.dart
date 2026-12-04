// My palettes: the artist's own palette library, kept with the app instead of inside one
// drawing, plus the palette new drawings start with. A drawing's palettes live in its .mkpx
// file; these live in the app's preferences, so a palette saved once is one tap away in every
// drawing. No engine and no widgets here: the Palettes page and the editor's New path read
// and write through [PaletteLibraryStore], which tests replace with [MemoryPaletteLibraryStore].

import 'dart:convert';
import 'dart:ui' show Color;

import 'package:shared_preferences/shared_preferences.dart';

import 'palette_io.dart';

/// Preference keys (JSON strings). The starting palette is a COPY, not a pointer into the
/// library: deleting or editing a library palette later never changes how new drawings start.
const String kPaletteLibraryPref = 'editor.paletteLibrary_v1';
const String kStartPalettePref = 'editor.startPalette_v1';

/// The most palettes My palettes holds.
const int kMaxLibraryPalettes = 256;

/// One palette as a JSON-ready map: its name, its colors as '#RRGGBBAA', and the per-color
/// display names (an empty string = unnamed), kept only when at least one color has a name.
Map<String, dynamic> paletteToJson(PaletteInfo p) => {
      'name': p.name,
      'colors': [for (final c in p.colors) hexRgba(c)],
      if (p.names.any((n) => n != null)) 'names': [for (var i = 0; i < p.colors.length; i++) p.nameOf(i) ?? ''],
    };

/// The inverse of [paletteToJson]; null when [raw] is not a palette (a damaged preference
/// must never take down the page). Unreadable colors are dropped along with their names.
PaletteInfo? paletteFromJson(Object? raw) {
  if (raw is! Map) return null;
  final name = raw['name'];
  final colors = raw['colors'];
  if (name is! String || colors is! List) return null;
  final rawNames = raw['names'];
  final outColors = <Color>[];
  final outNames = <String?>[];
  for (var i = 0; i < colors.length && outColors.length < 256; i++) {
    try {
      outColors.add(parseHexColor(colors[i].toString()));
    } catch (_) {
      continue;
    }
    final n = (rawNames is List && i < rawNames.length) ? rawNames[i].toString() : '';
    outNames.add(n.isEmpty ? null : n);
  }
  return PaletteInfo(name, outColors, names: outNames.any((n) => n != null) ? outNames : const []);
}

/// Whether two palettes are the same to the eye: the same name and the same colors in the
/// same order. How a card knows it is the palette new drawings start with.
bool samePalette(PaletteInfo a, PaletteInfo b) {
  if (a.name != b.name || a.colors.length != b.colors.length) return false;
  for (var i = 0; i < a.colors.length; i++) {
    if (a.colors[i].toARGB32() != b.colors[i].toARGB32()) return false;
  }
  return true;
}

/// The DSL a new drawing runs right after `NewDocument` to start on [p] alone: the palette is
/// created and filled (which activates it), then the engine's built-in one, at index 0, goes.
/// Null when [p] has no colors: a drawing never starts on an empty palette.
String? buildStartPaletteScript(PaletteInfo p) {
  if (p.colors.isEmpty) return null;
  return '${buildImportScript(p.name, p.colors, names: p.names)}\nDeletePalette(0)'; // l10n-ignore: DSL
}

/// Where My palettes and the starting palette are kept.
abstract class PaletteLibraryStore {
  Future<List<PaletteInfo>> loadLibrary();
  Future<void> saveLibrary(List<PaletteInfo> palettes);

  /// The palette new drawings start with, or null for the built-in one.
  Future<PaletteInfo?> loadStart();
  Future<void> saveStart(PaletteInfo? palette);
}

/// The real store: two JSON strings in the app's preferences.
class PrefsPaletteLibraryStore implements PaletteLibraryStore {
  const PrefsPaletteLibraryStore();

  @override
  Future<List<PaletteInfo>> loadLibrary() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(kPaletteLibraryPref);
      if (raw == null) return [];
      final list = json.decode(raw);
      if (list is! List) return [];
      return [for (final e in list) ?paletteFromJson(e)];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> saveLibrary(List<PaletteInfo> palettes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kPaletteLibraryPref, json.encode([for (final p in palettes) paletteToJson(p)]));
  }

  @override
  Future<PaletteInfo?> loadStart() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(kStartPalettePref);
      return raw == null ? null : paletteFromJson(json.decode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveStart(PaletteInfo? palette) async {
    final prefs = await SharedPreferences.getInstance();
    if (palette == null) {
      await prefs.remove(kStartPalettePref);
    } else {
      await prefs.setString(kStartPalettePref, json.encode(paletteToJson(palette)));
    }
  }
}

/// An in-memory store for widget tests.
class MemoryPaletteLibraryStore implements PaletteLibraryStore {
  MemoryPaletteLibraryStore({List<PaletteInfo>? library, this.start}) : library = library ?? [];
  List<PaletteInfo> library;
  PaletteInfo? start;

  @override
  Future<List<PaletteInfo>> loadLibrary() async => List.of(library);
  @override
  Future<void> saveLibrary(List<PaletteInfo> palettes) async => library = List.of(palettes);
  @override
  Future<PaletteInfo?> loadStart() async => start;
  @override
  Future<void> saveStart(PaletteInfo? palette) async => start = palette;
}
