import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/palette_io.dart';

void main() {
  group('parsePaletteFile', () {
    test('a label after the color becomes its name; a hex column and Untitled do not', () {
      const gpl = 'GIMP Palette\n'
          '#Palette Name: Beads\n'
          '250\t244\t200\tFAF4C8\tA1\n' // Lospec hex column, then a label
          '255 255 213 FFFFD5\n' // hex column only
          '0 0 0 Jet black\n' // classic GIMP label, with a space
          '1 2 3 Untitled\n' // GIMP's placeholder
          '4 5 6 #040506FF\n'; // this app's own export
      final p = parsePaletteFile(gpl, fallbackName: 'x');
      expect(p.colors.length, 5);
      expect(p.names, ['A1', null, 'Jet black', null, null]);
    });

    test('a file with no labels has no names list', () {
      final p = parsePaletteFile('GIMP Palette\n1 2 3 010203\n4 5 6\n', fallbackName: 'x');
      expect(p.names, isEmpty);
    });

    test('classic GIMP .gpl with Name: header (tabs and spaces)', () {
      const gpl = 'GIMP Palette\n'
          'Name: Warm Trio\n'
          'Columns: 0\n'
          '#\n'
          '255\t0\t0\tred\n'
          '0 255 0  green\n'
          '  0   0 255\n';
      final p = parsePaletteFile(gpl, fallbackName: 'file-stem');
      expect(p.name, 'Warm Trio');
      expect(p.colors, [
        const Color(0xFFFF0000),
        const Color(0xFF00FF00),
        const Color(0xFF0000FF),
      ]);
    });

    test('Lospec export with #Palette Name: comment header (PICO-8 snippet)', () {
      const gpl = 'GIMP Palette\n'
          '#Palette Name: PICO-8\n'
          '#Description: The PICO-8 is a virtual video game console.\n'
          '#Colors: 3\n'
          '0\t0\t0\t000000\n'
          '29\t43\t83\t1D2B53\n'
          '126\t37\t83\t7E2553\n';
      final p = parsePaletteFile(gpl, fallbackName: 'pico-8');
      expect(p.name, 'PICO-8');
      expect(p.colors, [
        const Color(0xFF000000),
        const Color(0xFF1D2B53),
        const Color(0xFF7E2553),
      ]);
    });

    test('JSON array of hex strings, 6- and 8-digit forms', () {
      final p = parsePaletteFile('["#FF0000", "#00FF0080"]', fallbackName: 'mine');
      expect(p.name, 'mine');
      expect(p.colors, [const Color(0xFFFF0000), const Color(0x8000FF00)]);
    });

    test('malformed rows and comments are skipped, out-of-range channels clamp', () {
      const gpl = 'GIMP Palette\n'
          '# just a comment\n'
          'not a row\n'
          '12 34\n'
          '999 -1 128\n';
      final p = parsePaletteFile(gpl, fallbackName: 'f');
      expect(p.colors, [const Color(0xFFFF0080)]);
    });

    test('encodeGpl roundtrips through parsePaletteFile (name + RGB)', () {
      final colors = [const Color(0xFF102030), const Color(0xFFFFEE00)];
      final p = parsePaletteFile(encodeGpl('Round Trip', colors), fallbackName: 'x');
      expect(p.name, 'Round Trip');
      expect(p.colors, colors);
    });
  });

  group('sanitizePaletteName', () {
    test('strips DSL statement separators and JSON hazards', () {
      expect(sanitizePaletteName('a;b\nc\rd'), 'a b c d');
      expect(sanitizePaletteName('say "hi"'), "say 'hi'");
      expect(sanitizePaletteName(r'back\slash'), 'backslash');
    });
    test('collapses whitespace, trims, clamps, falls back when empty', () {
      expect(sanitizePaletteName('  a   b  '), 'a b');
      expect(sanitizePaletteName(';;;'), 'Palette');
      expect(sanitizePaletteName('', fallback: 'F'), 'F');
      expect(sanitizePaletteName('x' * 100).length, 64);
    });
    test('keeps commas and parens (safe in the DSL)', () {
      expect(sanitizePaletteName('Warm, cosy (tones)'), 'Warm, cosy (tones)');
    });
  });

  group('swatch grid math', () {
    test('swatchColumns floors to fitting count and never drops below 1', () {
      // 5 swatches of 24 + 4 gaps of 4 = 136.
      expect(swatchColumns(136), 5);
      expect(swatchColumns(135), 4);
      expect(swatchColumns(0), 1);
    });
    test('swatchLayout: fits in 3 rows → static; one over → scrolls, with room for a peek', () {
      // 136 px fits 5 columns exactly, so 15 swatches fill the three rows.
      expect(swatchLayout(15, 136), (columns: 5, scrolls: false));
      expect(swatchLayout(0, 136), (columns: 5, scrolls: false));
      // One more scrolls; the 12 px peek costs the flush-fitting width its fifth column.
      expect(swatchLayout(16, 136), (columns: 4, scrolls: true));
      // With slack to spare, the peek comes out of the slack instead.
      expect(swatchLayout(16, 148), (columns: 5, scrolls: true));
      expect(swatchLayout(1000, 0), (columns: 1, scrolls: true));
    });
  });

  group('state and DSL helpers', () {
    test('palettesFromState reads the palettes key, tolerates absence', () {
      final state = {
        'palettes': [
          {
            'name': 'Default',
            'colors': ['#FF0000FF', '#00FF00FF'],
          },
          {'name': 'Empty', 'colors': []},
        ],
      };
      final ps = palettesFromState(state);
      expect(ps.length, 2);
      expect(ps[0].name, 'Default');
      expect(ps[0].colors, [const Color(0xFFFF0000), const Color(0xFF00FF00)]);
      expect(ps[1].colors, isEmpty);
      expect(palettesFromState({}), isEmpty);
    });

    test('palettesFromState reads per-entry color names, "" meaning unnamed', () {
      final state = {
        'palettes': [
          {
            'name': 'Named',
            'colors': ['#FF0000FF', '#00FF00FF', '#0000FFFF'],
            'names': ['Fire', '', 'Sea, deep'],
          },
          {
            'name': 'Legacy',
            'colors': ['#112233FF'], // pre-names state JSON: no "names" key at all
          },
        ],
      };
      final ps = palettesFromState(state);
      expect(ps[0].nameOf(0), 'Fire');
      expect(ps[0].nameOf(1), isNull);
      expect(ps[0].nameOf(2), 'Sea, deep');
      expect(ps[1].nameOf(0), isNull);
      expect(ps[0].nameOf(99), isNull, reason: 'out of range is just unnamed');
    });

    test('paletteMoveTargets maps arrows to the strip orientation', () {
      // Portrait (horizontal strip): ±2 is left/right, the lane swap (±1) is up/down.
      var t = paletteMoveTargets(4, 8, vertical: false);
      expect((t.left, t.right, t.up, t.down), (2, 6, null, 5)); // even index = first lane → down
      t = paletteMoveTargets(5, 8, vertical: false);
      expect((t.left, t.right, t.up, t.down), (3, 7, 4, null)); // odd index = second lane → up
      // Landscape (vertical strip): the grid transposes — ±2 becomes up/down, ±1 left/right.
      t = paletteMoveTargets(4, 8, vertical: true);
      expect((t.left, t.right, t.up, t.down), (null, 5, 2, 6));
      t = paletteMoveTargets(5, 8, vertical: true);
      expect((t.left, t.right, t.up, t.down), (4, null, 3, 7));
      // Edges: first and last entries lose their outward arrows in both orientations.
      t = paletteMoveTargets(0, 3, vertical: false);
      expect((t.left, t.right, t.up, t.down), (null, 2, null, 1));
      t = paletteMoveTargets(2, 3, vertical: false); // last, even, no pair partner below
      expect((t.left, t.right, t.up, t.down), (0, null, null, null));
    });

    test('paletteMoveTargets with the lanes of the Swatches sheet', () {
      // Three lanes, column by column: 0 1 2 | 3 4 5 | 6 7.
      var t = paletteMoveTargets(4, 8, vertical: false, lanes: 3);
      expect((t.left, t.right, t.up, t.down), (1, 7, 3, 5));
      t = paletteMoveTargets(5, 8, vertical: false, lanes: 3); // bottom lane; column 3 has no third slot
      expect((t.left, t.right, t.up, t.down), (2, null, 4, null));
      t = paletteMoveTargets(7, 8, vertical: false, lanes: 3); // the last swatch, middle lane
      expect((t.left, t.right, t.up, t.down), (4, null, 6, null));
      // One lane: nothing above or below.
      t = paletteMoveTargets(2, 5, vertical: false, lanes: 1);
      expect((t.left, t.right, t.up, t.down), (1, 3, null, null));
    });

    test('swatchSheetLanes uses as few lanes as fit, three at most', () {
      expect(swatchSheetLanes(5, 360, 45), 1); // 8 fit in a lane
      expect(swatchSheetLanes(8, 360, 45), 1);
      expect(swatchSheetLanes(9, 360, 45), 2);
      expect(swatchSheetLanes(24, 360, 45), 3);
      expect(swatchSheetLanes(200, 360, 45), 3); // more than fit: three lanes, scrolling
      expect(swatchSheetLanes(4, 10, 45), 3); // a strip narrower than one swatch
    });

    test('buildImportScript batches NewPalette + AddPaletteColor with sanitised name', () {
      final script = buildImportScript('bad;name', [const Color(0xFFFF0000)]);
      expect(script, 'NewPalette(bad name)\nAddPaletteColor(#FF0000FF)');
    });

    test('hexRgba/parseHexColor roundtrip including alpha', () {
      const c = Color(0x80102030);
      expect(hexRgba(c), '#10203080');
      expect(parseHexColor(hexRgba(c)), c);
    });
  });
}
