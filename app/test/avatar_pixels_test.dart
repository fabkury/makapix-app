// Avatars are pixel art: enlarged with nearest neighbor, smoothed only when drawn smaller than
// their file; the profile picture viewer shows the picture as big as the viewport allows.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/ui/profile_page.dart';
import 'package:makapix_club/club/ui/widgets/pixel_scaled_image.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

/// A [w] x [h] PNG, decoded and cached so the widget under test gets it on its first frames.
Future<MemoryImage> _png(WidgetTester tester, int w, int h) async {
  final provider = await tester.runAsync(() async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF3366CC));
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return MemoryImage(Uint8List.sublistView(data!));
  });
  return provider!;
}

Future<void> _settleImage(WidgetTester tester, ImageProvider image) async {
  await tester.runAsync(() => precacheImage(image, tester.element(find.byType(Image))));
  await tester.pump();
  await tester.pump();
}

Image _image(WidgetTester tester) => tester.widget<Image>(find.byType(Image));

void main() {
  test('nearest neighbor at or above the image size, smoothing only below it', () {
    expect(pixelArtFilterFor(8), FilterQuality.none);
    expect(pixelArtFilterFor(1), FilterQuality.none);
    expect(pixelArtFilterFor(0.99), FilterQuality.medium);
    expect(pixelArtFilterFor(0.1), FilterQuality.medium);
  });

  group('PixelScaledImage', () {
    Widget host(ImageProvider image, double side) => MaterialApp(
        home: Center(
            child: SizedBox(width: side, height: side, child: PixelScaledImage(image: image))));

    testWidgets('an enlarged avatar draws with nearest neighbor', (tester) async {
      final image = await _png(tester, 32, 32);
      await tester.pumpWidget(host(image, 96));
      await _settleImage(tester, image);
      expect(_image(tester).filterQuality, FilterQuality.none);
      expect(tester.getSize(find.byType(Image)), const Size(96, 96));
    });

    testWidgets('an avatar drawn smaller than its file is smoothed', (tester) async {
      final image = await _png(tester, 256, 256);
      await tester.pumpWidget(host(image, 32));
      await _settleImage(tester, image);
      // The test device has 3 device pixels per logical pixel: 96 px for a 256 px image.
      expect(_image(tester).filterQuality, FilterQuality.medium);
    });

    testWidgets('device pixels count: a 64 px file in a 32 dp circle at 3x is not shrunk',
        (tester) async {
      final image = await _png(tester, 64, 64);
      await tester.pumpWidget(host(image, 32));
      await _settleImage(tester, image);
      expect(_image(tester).filterQuality, FilterQuality.none);
    });

    testWidgets('the circle clips the image and keeps its diameter', (tester) async {
      final image = await _png(tester, 16, 16);
      await tester.pumpWidget(
          MaterialApp(home: Center(child: PixelCircleImage(image: image, radius: 24))));
      await _settleImage(tester, image);
      expect(tester.getSize(find.byType(PixelCircleImage)), const Size(48, 48));
      expect(find.byType(ClipOval), findsOneWidget);
      expect(_image(tester).filterQuality, FilterQuality.none);
    });
  });

  testWidgets('the profile picture viewer fills the viewport, nearest neighbor', (tester) async {
    final image = await _png(tester, 32, 32);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AvatarViewerPage(image: image, handle: 'PixelFab', heroTag: 'avatar'),
    ));
    await _settleImage(tester, image);
    // The image box is the whole viewport (800 x 600 in tests), not the file's 32 x 32;
    // BoxFit.contain then scales the picture up to the tighter side.
    expect(tester.getSize(find.byType(Image)), tester.getSize(find.byType(Scaffold)));
    expect(_image(tester).fit, BoxFit.contain);
    expect(_image(tester).filterQuality, FilterQuality.none);
  });
}
