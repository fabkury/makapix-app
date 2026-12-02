// The Club's scaling rule for pixel art (avatars, artworks, badge icons): enlarged with nearest
// neighbor, bilinear only when drawn smaller than the file; the profile picture viewer shows the picture as big as the viewport allows.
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
  test('nearest neighbor at or above the image size, bilinear only below 0.95x', () {
    expect(pixelArtFilterFor(8), FilterQuality.none);
    expect(pixelArtFilterFor(1), FilterQuality.none);
    // A hair under 1:1 is not "shrunk": it keeps hard pixels.
    expect(pixelArtFilterFor(0.99), FilterQuality.none);
    expect(pixelArtFilterFor(0.95), FilterQuality.none);
    // Low, never medium or high: no mipmaps, so no extra texture memory.
    expect(pixelArtFilterFor(0.94), FilterQuality.low);
    expect(pixelArtFilterFor(0.1), FilterQuality.low);
  });

  test('the scale counts device pixels per image pixel, by fit', () {
    const art = Size(200, 100), box = Size(100, 100);
    expect(pixelArtScale(art, box, BoxFit.contain, 1), 0.5);
    expect(pixelArtScale(art, box, BoxFit.cover, 1), 1);
    expect(pixelArtScale(art, box, BoxFit.contain, 3), 1.5);
    expect(pixelArtScale(art, box, BoxFit.fitHeight, 2), 2);
    expect(pixelArtScale(art, box, BoxFit.none, 2), 2);
    expect(pixelArtScale(const Size(10, 10), box, BoxFit.scaleDown, 2), 2);
    // Unknown or unbounded sizes read as 1:1 (nearest neighbor).
    expect(pixelArtScale(Size.zero, box, BoxFit.contain, 2), 1);
    expect(pixelArtScale(art, Size.infinite, BoxFit.contain, 2), 1);
  });

  test('an unsized image is judged at the size its constraints give it', () {
    const art = Size(512, 512);
    // A feed tile: tight 120 dp at 2x = 240 px for 512 px.
    expect(pixelArtFilterForLayout(art, BoxConstraints.tight(const Size(120, 120)), BoxFit.cover, 2),
        FilterQuality.low);
    // The detail stage on a phone: 400 dp at 3x = 1200 px.
    expect(pixelArtFilterForLayout(art, BoxConstraints.tight(const Size(400, 400)), BoxFit.contain, 3),
        FilterQuality.none);
    // Loose constraints shrink it to fit: 300 dp at 1x for 512 px.
    expect(pixelArtFilterForLayout(art, const BoxConstraints(maxWidth: 300, maxHeight: 300), BoxFit.contain, 1),
        FilterQuality.low);
    // Unbounded: drawn at its own size.
    expect(pixelArtFilterForLayout(art, const BoxConstraints(), BoxFit.contain, 1), FilterQuality.none);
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

    testWidgets('with expand off it is sized like a plain image, and still follows the rule',
        (tester) async {
      final image = await _png(tester, 512, 512);
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: SizedBox(
                  width: 60,
                  height: 60,
                  child: PixelScaledImage(image: image, fit: BoxFit.contain, expand: false)))));
      await _settleImage(tester, image);
      // 60 dp at 3x = 180 px for a 512 px artwork.
      expect(_image(tester).filterQuality, FilterQuality.low);
      expect(_image(tester).width, isNull);
      expect(tester.getSize(find.byType(Image)), const Size(60, 60));
    });

    testWidgets('an avatar drawn smaller than its file is smoothed', (tester) async {
      final image = await _png(tester, 256, 256);
      await tester.pumpWidget(host(image, 32));
      await _settleImage(tester, image);
      // The test device has 3 device pixels per logical pixel: 96 px for a 256 px image.
      expect(_image(tester).filterQuality, FilterQuality.low);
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
