// Stills the engine cannot take (ADR 0100, prepared_picture.dart): which pictures are prepared,
// to what size, and the preparation itself with the test host's decoder. No engine, no network.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/prepared_picture.dart';
import 'package:makapix_club/ui/picked_file.dart';

/// A [w]×[h] PNG: red, with the left half half-transparent.
Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w / 2, h.toDouble()), ui.Paint()..color = const ui.Color(0x80FF0000));
  canvas.drawRect(ui.Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()), ui.Paint()..color = const ui.Color(0xFFFF0000));
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  return image;
}

void main() {
  group('engineReadsImage', () {
    test('knows the engine\'s formats by their first bytes', () {
      expect(engineReadsImage([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), isTrue, reason: 'PNG');
      expect(engineReadsImage('GIF89a'.codeUnits), isTrue);
      expect(engineReadsImage([0xFF, 0xD8, 0xFF, 0xE0]), isTrue, reason: 'JPEG');
      expect(engineReadsImage('BM\x00\x00'.codeUnits), isTrue);
      expect(engineReadsImage('RIFF\x10\x00\x00\x00WEBPVP8L'.codeUnits), isTrue);
    });

    test('does not know HEIC, AVIF, a bare RIFF, or nothing', () {
      expect(engineReadsImage([0, 0, 0, 0x18, ...'ftypheic'.codeUnits]), isFalse);
      expect(engineReadsImage([0, 0, 0, 0x1C, ...'ftypavif'.codeUnits]), isFalse);
      expect(engineReadsImage('RIFF\x10\x00\x00\x00WAVEfmt '.codeUnits), isFalse);
      expect(engineReadsImage(const []), isFalse);
      expect(engineReadsImage([0xFF]), isFalse);
    });
  });

  group('pictureFit', () {
    PictureFit fit(int w, int h, {int frames = 1, bool reads = true}) =>
        pictureFit(w: w, h: h, frames: frames, engineReads: reads, maxDim: 4096);

    test('leaves alone everything the engine takes, so nothing that worked changes', () {
      expect(fit(64, 64), PictureFit.asIs);
      expect(fit(4096, 4096), PictureFit.asIs);
      expect(fit(4032, 3024), PictureFit.asIs, reason: 'a 12-megapixel photo');
      expect(fit(4096, 4096, frames: 1024), PictureFit.asIs);
    });

    test('prepares a still that is too big or in a format the engine does not read', () {
      expect(fit(5712, 4284), PictureFit.prepare, reason: 'the default photo of a recent iPhone');
      expect(fit(4097, 1), PictureFit.prepare);
      expect(fit(64, 64, reads: false), PictureFit.prepare, reason: 'a small HEIC');
      expect(fit(8064, 6048, reads: false), PictureFit.prepare);
    });

    test('refuses an animation the engine cannot take, and says which way', () {
      expect(fit(5000, 100, frames: 2), PictureFit.refuseTooLarge);
      expect(fit(5000, 100, frames: 2, reads: false), PictureFit.refuseTooLarge);
      expect(fit(64, 64, frames: 2, reads: false), PictureFit.refuseUnreadable);
    });
  });

  group('reducedSize', () {
    test('keeps a size already within the limit', () {
      expect(reducedSize(2048, 100, 2048), (w: 2048, h: 100));
      expect(reducedSize(1, 1, 2048), (w: 1, h: 1));
    });

    test('brings the longest side to the limit and keeps the proportions', () {
      expect(reducedSize(5712, 4284, 2048), (w: 2048, h: 1536));
      expect(reducedSize(4284, 5712, 2048), (w: 1536, h: 2048));
      expect(reducedSize(8064, 6048, 4096), (w: 4096, h: 3072));
    });

    test('never gives a side of zero', () {
      expect(reducedSize(20000, 2, 2048), (w: 2048, h: 1));
    });
  });

  group('prepareStill', () {
    testWidgets('reduces a too-large still and hands over a PNG the engine reads', (tester) async {
      await tester.runAsync(() async {
        final big = await _png(600, 300);
        final prepared = await prepareStill(big, maxSide: 200);
        expect(prepared, isNotNull);
        expect((prepared!.w, prepared.h), (200, 100));
        expect(engineReadsImage(prepared.bytes), isTrue);
        final image = await _decode(prepared.bytes);
        expect((image.width, image.height), (200, 100));
        // Transparency survives: the left half is still half-transparent red.
        final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
        final left = (50 * 200 + 20) * 4, right = (50 * 200 + 180) * 4;
        expect(rgba.getUint8(left + 3), inInclusiveRange(120, 136));
        expect(rgba.getUint8(left), greaterThan(240));
        expect(rgba.getUint8(right + 3), 255);
        image.dispose();
      });
    });

    testWidgets('keeps the size of a still that is within the limit', (tester) async {
      await tester.runAsync(() async {
        final prepared = await prepareStill(await _png(40, 30), maxSide: 2048);
        expect((prepared!.w, prepared.h), (40, 30));
      });
    });

    testWidgets('gives null for bytes this device does not read', (tester) async {
      await tester.runAsync(() async {
        expect(await prepareStill(Uint8List.fromList(List.filled(64, 7)), maxSide: 2048), isNull);
      });
    });
  });

  test('a photo with a made-up name is called by the label, and keeps its extension', () {
    expect(photoNameFor('image_5F1C_1766300000.JPG', 'Photo'), 'Photo.jpg');
    expect(photoNameFor('image_5F1C_1766300000.gif', 'Foto'), 'Foto.gif');
    expect(photoNameFor('noextension', 'Photo'), 'Photo');
    expect(photoNameFor('trailing.', 'Photo'), 'Photo');
  });

  test('a bare number is a made-up name; a camera file name is not', () {
    expect(isMadeUpPhotoName('169291.jpg'), isTrue);
    expect(isMadeUpPhotoName('1000012345'), isTrue);
    expect(isMadeUpPhotoName('IMG_20261221_112000.jpg'), isFalse);
    expect(isMadeUpPhotoName('PXL 2026.jpg'), isFalse);
    expect(isMadeUpPhotoName('.jpg'), isFalse);
  });

  test('only the picker\'s own copy of a photo is recognized for deletion', () {
    expect(isPickedPhotoCopy('/var/mobile/Containers/Data/Application/X/Documents/picked_images/image_1.jpg'), isTrue);
    expect(isPickedPhotoCopy('/storage/emulated/0/DCIM/Camera/IMG_1.jpg'), isFalse);
    expect(isPickedPhotoCopy(r'C:\Users\me\Pictures\a.png'), isFalse);
  });
}
