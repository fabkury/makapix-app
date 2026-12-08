// The division lines of the View menu's Grid sheet (2026-12-08): where they fall and how heavy
// each one is. Pure math, pinned here; the painter only draws what this returns.
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';

void main() {
  test('no divisions, no lines', () {
    expect(gridDivisionLines(64, 0), isEmpty);
    expect(gridDivisionLines(1, 4), isEmpty);
  });

  test('halves: one line, the heaviest', () {
    expect(gridDivisionLines(64, 2), [(32, 1)]);
  });

  test('sixteenths carry every level, the half heaviest', () {
    final lines = gridDivisionLines(64, 16);
    expect(lines.length, 15);
    expect(lines.firstWhere((l) => l.$1 == 32).$2, 1);
    expect(lines.where((l) => l.$2 == 2).map((l) => l.$1), [16, 48]);
    expect(lines.where((l) => l.$2 == 3).map((l) => l.$1), [8, 24, 40, 56]);
    expect(lines.where((l) => l.$2 == 4).length, 8);
  });

  test('a canvas that does not divide evenly rounds to whole pixels', () {
    expect(gridDivisionLines(10, 4), [(3, 2), (5, 1), (8, 2)]);
  });

  test('a canvas smaller than the count keeps one line per boundary, the coarsest', () {
    final lines = gridDivisionLines(4, 16);
    expect(lines.map((l) => l.$1), [1, 2, 3]);
    expect(lines.firstWhere((l) => l.$1 == 2).$2, 1);
    expect(lines.firstWhere((l) => l.$1 == 1).$2, 2);
  });
}
