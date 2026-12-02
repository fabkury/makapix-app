// The slow-symbol (the snail and the turtle on the row-1 Slow chip). Pure widget tests: no
// engine, no network.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/widgets/slow_symbol.dart';

/// Rasterizes one animal at [side] px and returns its RGBA bytes.
Future<Uint8List> _raster(SlowGlyph glyph, int side) async {
  final recorder = ui.PictureRecorder();
  SlowGlyphPainter(glyph, Colors.white)
      .paint(Canvas(recorder), Size.square(side.toDouble()));
  final image = await recorder.endRecording().toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('shows the snail and the turtle side by side at the given size', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(child: SlowSymbol(size: 20))),
    ));
    final snail = find.byKey(const ValueKey('slow-symbol-snail'));
    final turtle = find.byKey(const ValueKey('slow-symbol-turtle'));
    expect(snail, findsOneWidget);
    expect(turtle, findsOneWidget);
    expect(tester.getSize(snail), const Size.square(20));
    expect(tester.getSize(turtle), const Size.square(20));
    expect(tester.getTopLeft(turtle).dx, greaterThan(tester.getTopRight(snail).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('each animal draws ink that stays inside its box', (tester) async {
    await tester.runAsync(() async {
      const side = 96;
      for (final glyph in SlowGlyph.values) {
        final rgba = await _raster(glyph, side);
        var ink = 0;
        var onEdge = 0;
        for (var y = 0; y < side; y++) {
          for (var x = 0; x < side; x++) {
            if (rgba[(y * side + x) * 4 + 3] == 0) continue;
            ink++;
            if (x == 0 || y == 0 || x == side - 1 || y == side - 1) onEdge++;
          }
        }
        expect(ink, greaterThan(side * side ~/ 20), reason: '${glyph.name} draws too little');
        expect(ink, lessThan(side * side ~/ 2), reason: '${glyph.name} is a blob');
        expect(onEdge, 0, reason: '${glyph.name} is clipped by its box');
      }
    });
  });

  testWidgets('the two animals are different drawings', (tester) async {
    await tester.runAsync(() async {
      final snail = await _raster(SlowGlyph.snail, 48);
      final turtle = await _raster(SlowGlyph.turtle, 48);
      expect(snail, isNot(equals(turtle)));
    });
  });

  // Not a check: with SLOW_SYMBOL_PNG set, writes a contact sheet to look at.
  testWidgets('contact sheet', (tester) async {
    final out = Platform.environment['SLOW_SYMBOL_PNG'];
    if (out == null) return;
    await tester.runAsync(() async {
      const side = 240;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(const Rect.fromLTWH(0, 0, side * 2.0, side * 1.0), Paint()..color = const Color(0xFF4A4F58));
      for (final glyph in SlowGlyph.values) {
        SlowGlyphPainter(glyph, Colors.white).paint(canvas, const Size.square(side * 1.0));
        canvas.translate(side * 1.0, 0);
      }
      final image = await recorder.endRecording().toImage(side * 2, side);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
