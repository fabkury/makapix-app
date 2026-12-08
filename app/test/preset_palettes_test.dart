// Every bundled preset palette must exist on disk and parse to a named, non-empty palette:
// loadPresetPalettes swallows a missing or corrupt asset, so a typo in the list would
// otherwise only show as a preset quietly absent from the palette page.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/palette_io.dart';
import 'package:makapix_club/editor/palette_page.dart';

void main() {
  test('each bundled preset is a file that parses with its own name', () {
    final names = <String>{};
    for (final path in kPresetPaletteAssets) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: path);
      final p = parsePaletteFile(file.readAsStringSync(), fallbackName: '');
      expect(p.name, isNotEmpty, reason: path);
      expect(p.colors, isNotEmpty, reason: path);
      expect(p.colors.length, lessThanOrEqualTo(kMaxPaletteColors), reason: path);
      expect(names.add(p.name), isTrue, reason: 'duplicate name in $path');
    }
  });

  test('every bundled preset has a credit, and no credit names a missing preset', () {
    expect(kPresetPaletteCredits.keys.toSet(), kPresetPaletteAssets.toSet());
    for (final c in kPresetPaletteCredits.values) {
      expect(c.trim(), isNotEmpty);
    }
  });

  test('every .gpl in assets/palettes is listed', () {
    final onDisk = Directory('assets/palettes')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.gpl'))
        .map((f) => 'assets/palettes/${f.uri.pathSegments.last}')
        .toSet();
    expect(onDisk, kPresetPaletteAssets.toSet());
  });
}
