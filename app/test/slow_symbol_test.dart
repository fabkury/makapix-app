// The slow-symbol (the snail on the row-1 Slow chip). Pure widget tests: no engine, no network.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/widgets/slow_symbol.dart';

/// Rasterizes the snail at [side] px and returns its RGBA bytes.
Future<Uint8List> _raster(int side) async {
  final recorder = ui.PictureRecorder();
  const SlowSymbolPainter(Colors.white).paint(Canvas(recorder), Size.square(side.toDouble()));
  final image = await recorder.endRecording().toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('shows one snail at the given size', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(child: SlowSymbol(size: 20))),
    ));
    final snail = find.byKey(const ValueKey('slow-symbol'));
    expect(snail, findsOneWidget);
    expect(tester.getSize(snail), const Size.square(20));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the snail draws ink that stays inside its box', (tester) async {
    await tester.runAsync(() async {
      const side = 96;
      final rgba = await _raster(side);
      var ink = 0;
      var onEdge = 0;
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          if (rgba[(y * side + x) * 4 + 3] == 0) continue;
          ink++;
          if (x == 0 || y == 0 || x == side - 1 || y == side - 1) onEdge++;
        }
      }
      expect(ink, greaterThan(side * side ~/ 20), reason: 'draws too little');
      expect(ink, lessThan(side * side ~/ 2), reason: 'is a blob');
      expect(onEdge, 0, reason: 'is clipped by its box');
    });
  });
}
