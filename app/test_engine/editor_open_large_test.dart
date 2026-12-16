// File → Open of a picture that cannot be a drawing at its own size, on the REAL editor (ADR 0093):
// the smaller-copy dialog, the copy it makes, and Cancel leaving the drawing as it was.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/widgets/geared_slider.dart';

import 'editor_harness.dart';

/// Picks [path], whatever is asked for.
class _Picks extends FilePickerPlatform {
  final String path;
  _Picks(this.path);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async =>
      FilePickerResult([PlatformFile(path: path, name: path.split(RegExp(r'[\\/]')).last, size: 1)]);
}

/// A 16x8 JPEG, red then blue, whose EXIF says to turn it 90 degrees clockwise, as phones store photos.
final _turnedJpeg = base64Decode(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDAAgGBgcGBQgHBwcJCQgK'
    'DBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIy'
    'MjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAAIABADASIAAhEBAxEB/8QAHwAAAQUBAQEB'
    'AQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAk'
    'M2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKj'
    'pKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAA'
    'AAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl'
    '8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmq'
    'srO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDi65CiivpfDv8A5if+3P8A'
    '24+v48/5h/8At/8A9tP/2Q==',
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 3);
}

Future<void> _open(WidgetTester tester, File file) async {
  final l = l10nFor(const Locale('en'));
  FilePickerPlatform.instance = _Picks(file.path);
  await tester.tap(find.byIcon(Icons.menu).first);
  await _settle(tester);
  await tester.tap(find.text(l.menuFile).last);
  await _settle(tester);
  await tester.tap(find.text(l.fileOpen).last);
  await _settle(tester);
}

Future<void> _until(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
    await settleReal(tester, rounds: 1);
  }
  expect(f, findsOneWidget);
}

/// The canvas size, read off the Resize dialog.
Future<(String, String)> _canvasSize(WidgetTester tester) async {
  final l = l10nFor(const Locale('en'));
  await tester.tap(find.byIcon(Icons.menu).first);
  await _settle(tester);
  await tester.tap(find.text(l.menuCanvas).last);
  await _settle(tester);
  await tester.tap(find.text(l.canvasResize).last);
  await _settle(tester);
  final sides = find.descendant(of: find.byType(AlertDialog), matching: find.byType(FittedBox));
  String at(int i) => tester.widget<Text>(find.descendant(of: sides.at(i), matching: find.byType(Text))).data!;
  final size = (at(0), at(1));
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(l.commonCancel)));
  await _settle(tester);
  return size;
}

void main() {
  final l = l10nFor(const Locale('en'));
  Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);

  testWidgets('a picture over the canvas limit opens as a smaller copy, or not at all', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final file = File('${dir.path}/photo.png');
    await tester.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 3000, 2000), Paint()..color = const Color(0xFF336699));
      final image = await rec.endRecording().toImage(3000, 2000);
      file.writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });

    await _open(tester, file);
    await _until(tester, find.text(l.smallerCopyTitle));
    expect(find.text(l.smallerCopyTooLarge(3000, 2000)), findsOneWidget);
    expect(find.text('2508'), findsOneWidget, reason: 'the largest 3:2 size within 4 megapixels');
    expect(find.text('1672'), findsOneWidget);
    expect(find.text(l.smallerCopyOpen), findsOneWidget);
    await tester.tap(find.text(l.commonCancel));
    await _settle(tester);
    expect(await _canvasSize(tester), ('64', '64'), reason: 'canceled: nothing changed');

    await _open(tester, file);
    await _until(tester, find.text(l.smallerCopyTitle));
    await tester.drag(inDialog(find.byType(GearedSlider)).first, const Offset(-200, 0));
    await _settle(tester);
    expect(find.text('2508'), findsNothing);
    await tester.tap(inDialog(find.byType(FittedBox)).last); // the height
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, '200');
    await tester.tap(find.text(l.commonOk).last);
    await _settle(tester);
    expect(find.text('300'), findsOneWidget, reason: 'the proportions are locked');
    await tester.tap(find.text(l.smallerCopySharp));
    await _settle(tester);
    expect(find.text(l.smallerCopySharpHint), findsOneWidget);
    await tester.tap(find.text(l.smallerCopyOpen));
    await _until(tester, find.text(l.openedFrames('photo.png', 1)));
    expect(await _canvasSize(tester), ('300', '200'));
    await closeEditor(tester);
  });

  testWidgets('a photo stored turned opens upright, and one that fits opens without a question', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final file = File('${dir.path}/phone.jpg')..writeAsBytesSync(_turnedJpeg);
    await _open(tester, file);
    await _until(tester, find.text(l.openedFrames('phone.jpg', 1)));
    expect(find.text(l.smallerCopyTitle), findsNothing);
    expect(await _canvasSize(tester), ('8', '16'));
    await closeEditor(tester);
  });
}
