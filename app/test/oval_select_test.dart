// The Select tool's Oval Draft preview (editor/oval_select.dart): a twin of the engine's
// `raster::ellipse_insets`, so the cyan ants trace the pixels Commit will select. No engine
// binary here: the pins below were taken from the engine itself on 2026-12-28, by drawing a
// filled Ellipse of every box from 1 x 1 to 31 x 31 with the `mkpx` harness and reading each
// row back (the Shape tool's fill and Select Oval are the same `ellipse_filled`).
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/oval_select.dart';

void main() {
  group('ellipseInsets', () {
    test('rows the engine draws, read from it', () {
      expect(ellipseInsets(8, 8), [2, 1, 0, 0, 0, 0, 1, 2]);
      expect(ellipseInsets(9, 9), [3, 2, 1, 0, 0, 0, 1, 2, 3]);
      expect(ellipseInsets(12, 12), [4, 2, 1, 1, 0, 0, 0, 0, 1, 1, 2, 4]);
      expect(ellipseInsets(14, 14), [5, 3, 2, 1, 1, 0, 0, 0, 0, 1, 1, 2, 3, 5]);
      expect(ellipseInsets(13, 6), [3, 1, 0, 0, 1, 3]);
      expect(ellipseInsets(6, 13), [2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2]);
      expect(ellipseInsets(2, 2), [0, 0]);
      expect(ellipseInsets(1, 5), [0, 0, 0, 0, 0]);
      expect(ellipseInsets(31, 7), [8, 3, 1, 0, 1, 3, 8]);
    });

    test('every box from 1 x 1 to 31 x 31 is the engine\'s', () {
      // FNV-1a (32-bit) over every inset of the 961 boxes, widths outermost.
      var hash = 0x811c9dc5, count = 0;
      for (var w = 1; w <= 31; w++) {
        for (var h = 1; h <= 31; h++) {
          for (final v in ellipseInsets(w, h)) {
            hash = ((hash ^ (v & 0xff)) * 0x01000193) & 0xffffffff;
            count++;
          }
        }
      }
      expect(count, 15376);
      expect(hash, 0xc0850c6d, reason: 'the twin left the engine (raster::ellipse_insets)');
    });

    test('an oval is its own mirror image and reaches all four sides of its box', () {
      for (var w = 1; w <= 80; w += 3) {
        for (var h = 1; h <= 80; h += 7) {
          final ins = ellipseInsets(w, h);
          expect(ins.length, h);
          expect(ins, ins.reversed.toList(), reason: '$w x $h top to bottom');
          expect(ins.every((v) => v >= 0 && 2 * v < w), isTrue, reason: '$w x $h: no empty row');
          expect(ins[h ~/ 2], 0, reason: '$w x $h: the middle row spans the box');
        }
      }
    });

    test('a box of three canvases a side is traced without overflow', () {
      final ins = ellipseInsets(12288, 12288);
      expect(ins[6144], 0);
      expect(ins.first, ins.last);
      expect(ins.first, greaterThan(5000)); // the top row of a big circle is a short run
    });
  });

  group('ovalSelectCells', () {
    test('a circle fills the box it is dragged in, corners in either order', () {
      const w = 16, h = 16;
      final cells = ovalSelectCells(2, 3, 9, 10, w, h);
      expect(cells.length, 52, reason: 'an 8 px circle; the rule before ADR 0102 gave 32');
      expect(ovalSelectCells(9, 10, 2, 3, w, h), cells);
      expect(ovalSelectCells(9, 3, 2, 10, w, h), cells);
      final xs = cells.map((c) => c % w), ys = cells.map((c) => c ~/ w);
      expect([xs.reduce((a, b) => a < b ? a : b), xs.reduce((a, b) => a > b ? a : b)], [2, 9]);
      expect([ys.reduce((a, b) => a < b ? a : b), ys.reduce((a, b) => a > b ? a : b)], [3, 10]);
      expect(cells.contains(3 * w + 4), isTrue); // top row: columns 4..7
      expect(cells.contains(3 * w + 3), isFalse);
    });

    test('a 2 x 2 oval selects its four pixels (the old rule showed nothing)', () {
      expect(ovalSelectCells(5, 5, 6, 6, 16, 16), {5 * 16 + 5, 5 * 16 + 6, 6 * 16 + 5, 6 * 16 + 6});
    });

    test('an oval past the canvas is clipped, and curves as the whole box does', () {
      const w = 16, h = 16;
      final whole = ovalSelectCells(20, 20, 31, 27, 64, 64); // a 12 x 8 oval, all on a big canvas
      final cut = ovalSelectCells(-6, -4, 5, 3, w, h); // the same oval, hanging off the top-left
      expect(cut, {
        for (final c in whole)
          if (c % 64 - 26 >= 0 && c ~/ 64 - 24 >= 0) (c ~/ 64 - 24) * w + (c % 64 - 26),
      });
      expect(cut, isNotEmpty);
      expect(ovalSelectCells(-9, -9, -2, -2, w, h), isEmpty);
      expect(ovalSelectCells(16, 0, 30, 9, w, h), isEmpty);
    });
  });
}
