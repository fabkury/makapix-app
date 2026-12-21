// A still too large for the engine's decoder, on the REAL editor (ADR 0100): the phone's decoder
// reduces it, and the engine reads what it is handed. Open asks for the size of a smaller copy,
// showing the picture's real size; Import reduces to 2048 and says so. The test host has no photo
// library, so the picture comes through the file picker, which takes the same path.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 3);
}

Future<void> _until(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 400 && f.evaluate().isEmpty; i++) {
    await settleReal(tester, rounds: 1);
  }
  expect(f, findsOneWidget);
}

/// A 4200×4200 PNG, over the 4096 the engine's decoder takes on a side.
Future<File> _bigPicture(WidgetTester tester, Directory dir) async {
  final file = File('${dir.path}/big.png');
  await tester.runAsync(() async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 4200, 4200), Paint()..color = const Color(0xFF336699));
    final image = await rec.endRecording().toImage(4200, 4200);
    file.writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    image.dispose();
  });
  return file;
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

  testWidgets('Open offers a smaller copy of a still over the decoder limit, at its real size', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    FilePickerPlatform.instance = _Picks((await _bigPicture(tester, dir)).path);
    await tester.tap(find.byIcon(Icons.menu).first);
    await _settle(tester);
    await tester.tap(find.text(l.menuFile).last);
    await _settle(tester);
    expect(find.text(l.fileOpenPhotos), findsNothing, reason: 'the test host is a desktop: no photo library');
    await tester.tap(find.text(l.fileOpen).last);
    await _until(tester, find.text(l.smallerCopyTitle));
    expect(find.text(l.smallerCopyTooLarge(4200, 4200)), findsOneWidget, reason: 'the real size, not the reduced one');
    expect(find.text('2048'), findsNWidgets(2), reason: 'the largest square within 4 megapixels');
    await tester.tap(find.text(l.smallerCopyOpen));
    await _until(tester, find.text(l.openedFrames('big.png', 1)));
    expect(await _canvasSize(tester), ('2048', '2048'));
    await closeEditor(tester);
  });

  testWidgets('Import reduces a still over the decoder limit to 2048 and says so', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    FilePickerPlatform.instance = _Picks((await _bigPicture(tester, dir)).path);
    await tester.tap(find.byIcon(Icons.menu).first);
    await _settle(tester);
    await tester.tap(find.text(l.menuImportExport).last);
    await _settle(tester);
    expect(find.text(l.ioImportPhotos), findsNothing, reason: 'the test host is a desktop: no photo library');
    await tester.tap(find.text(l.ioImportFile).last);
    await _until(tester, find.text(l.importTitle('big.png', 2048, 2048)));
    expect(inDialog(find.byKey(const ValueKey('import-reduced-note'))), findsOneWidget);
    expect(find.text(l.importReducedNote(4200, 4200)), findsOneWidget);
    await tester.tap(inDialog(find.widgetWithText(FilledButton, l.importAction)));
    await _until(tester, find.text(l.importedFrames('big.png', 1)));
    expect(await _canvasSize(tester), ('64', '64'), reason: 'an import lands on the open drawing');
    await closeEditor(tester);
  });
}
