// The pixel-tap-symbol (the picture on the row-1 Pixel tap chip, ADR 0067). Pure widget
// tests: no engine, no network.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/widgets/pixel_tap_symbol.dart';

Future<Uint8List> _raster(int side) async {
  final recorder = ui.PictureRecorder();
  const PixelTapSymbolPainter(Colors.white).paint(Canvas(recorder), Size.square(side.toDouble()));
  final image = await recorder.endRecording().toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('shows one symbol at the given size', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(child: PixelTapSymbol(size: 20))),
    ));
    final symbol = find.byKey(const ValueKey('pixel-tap-symbol'));
    expect(symbol, findsOneWidget);
    expect(tester.getSize(symbol), const Size.square(20));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a solid pixel at the center, a clear gap, then the dashed outline', (tester) async {
    await tester.runAsync(() async {
      const side = 96;
      final rgba = await _raster(side);
      int alpha(int x, int y) => rgba[(y * side + x) * 4 + 3];
      expect(alpha(side ~/ 2, side ~/ 2), 255, reason: 'the pixel');
      // Between the pixel (half-side 12 px at this scale) and the ring (radius ~38 px).
      expect(alpha(side ~/ 2 + 24, side ~/ 2), 0, reason: 'the gap');
      var onEdge = 0, ringInk = 0;
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          if (alpha(x, y) == 0) continue;
          if (x == 0 || y == 0 || x == side - 1 || y == side - 1) onEdge++;
          final dx = x - side / 2, dy = y - side / 2;
          if (dx * dx + dy * dy > 30 * 30) ringInk++;
        }
      }
      expect(onEdge, 0, reason: 'nothing is clipped by the box');
      expect(ringInk, greaterThan(200), reason: 'the outline is drawn');
    });
  });
}
