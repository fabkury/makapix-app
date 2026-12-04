import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/palette_io.dart';
import 'package:makapix_club/editor/palette_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _red = Color(0xFFFF0000);
const _half = Color(0x8000FF00);

void main() {
  test('a palette survives the JSON round trip, alpha and color names included', () {
    const p = PaletteInfo('Kit', [_red, _half], names: [null, 'leaf']);
    final back = paletteFromJson(json.decode(json.encode(paletteToJson(p))))!;
    expect(back.name, 'Kit');
    expect(back.colors, [_red, _half]);
    expect(back.names, [null, 'leaf']);
    // No names at all: the key is left out and the list comes back empty.
    final plain = paletteToJson(const PaletteInfo('P', [_red]));
    expect(plain.containsKey('names'), isFalse);
    expect(paletteFromJson(plain)!.names, isEmpty);
  });

  test('damaged entries are refused or trimmed, never thrown', () {
    expect(paletteFromJson('nope'), isNull);
    expect(paletteFromJson({'name': 3, 'colors': []}), isNull);
    expect(paletteFromJson({'name': 'x'}), isNull);
    final p = paletteFromJson({
      'name': 'x',
      'colors': ['#FF0000FF', 'zz', '#00FF0080'],
      'names': ['a', 'b', 'c'],
    })!;
    expect(p.colors, [_red, _half]);
    expect(p.names, ['a', 'c'], reason: 'a dropped color takes its name with it');
  });

  test('samePalette compares the name and the colors in order', () {
    const a = PaletteInfo('Kit', [_red, _half]);
    expect(samePalette(a, const PaletteInfo('Kit', [_red, _half], names: ['x', null])), isTrue);
    expect(samePalette(a, const PaletteInfo('Kit2', [_red, _half])), isFalse);
    expect(samePalette(a, const PaletteInfo('Kit', [_half, _red])), isFalse);
    expect(samePalette(a, const PaletteInfo('Kit', [_red])), isFalse);
  });

  test('the starting-palette script fills the new palette, then drops the built-in one', () {
    expect(
      buildStartPaletteScript(const PaletteInfo('Kit', [_red, _half], names: [null, 'leaf'])),
      'NewPalette(Kit)\nAddPaletteColor(#FF0000FF)\nAddPaletteColor(#00FF0080)\nNamePaletteColor(1, leaf)\nDeletePalette(0)',
    );
    expect(buildStartPaletteScript(const PaletteInfo('Empty', [])), isNull);
  });

  test('the preferences store keeps the library and the starting palette', () async {
    SharedPreferences.setMockInitialValues({});
    const store = PrefsPaletteLibraryStore();
    expect(await store.loadLibrary(), isEmpty);
    expect(await store.loadStart(), isNull);
    await store.saveLibrary(const [PaletteInfo('Kit', [_red]), PaletteInfo('Two', [_half])]);
    await store.saveStart(const PaletteInfo('Kit', [_red]));
    expect([for (final p in await store.loadLibrary()) p.name], ['Kit', 'Two']);
    expect((await store.loadStart())!.colors, [_red]);
    await store.saveStart(null);
    expect(await store.loadStart(), isNull);
    // A damaged preference reads as empty rather than throwing.
    SharedPreferences.setMockInitialValues({kPaletteLibraryPref: '{not json', kStartPalettePref: '[]'});
    expect(await store.loadLibrary(), isEmpty);
    expect(await store.loadStart(), isNull);
  });
}
