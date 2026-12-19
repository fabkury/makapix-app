// Import from file… of a `.mkpx`, on the REAL editor (ADR 0098): the frame picker, the Keep
// layers switch, the two destinations and top / bottom. The engine's own tests cover what lands
// where pixel by pixel; this checks the wiring from the menu to the document on disk.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';
import 'package:makapix_club/editor/frames/pick_frames_page.dart';
import 'package:makapix_club/engine_ffi.dart';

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

Future<void> _until(WidgetTester tester, Finder f, {bool gone = false}) async {
  for (var i = 0; i < 200 && f.evaluate().isEmpty != gone; i++) {
    await settleReal(tester, rounds: 1);
  }
  expect(f, gone ? findsNothing : findsWidgets);
}

Finder _tile(int number) => find.ancestor(of: find.text('$number'), matching: find.byType(FrameTile));

void main() {
  final l = l10nFor(const Locale('en'));
  Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);

  testWidgets('a drawing comes in with its layers: as new frames, then as layers under a frame', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));

    // The source: the editor's own canvas size, three frames. The first holds two painted
    // layers, the upper one named; the third is a hidden frame.
    final file = File('${dir.path}/walk.mkpx');
    final src = Engine(64, 64);
    expect(
        src.run('FillNoise(1)\nAddLayer()\nFillNoise(2)\nRenameLayer(1, Shading)\n'
            'AddFrame()\nFillNoise(3)\nAddFrame()\nFillNoise(4)\nSetFramesHidden(2, 1)'),
        isNull);
    expect(src.frameCount, 3);
    file.writeAsBytesSync(src.saveCompact());
    src.dispose();
    FilePickerPlatform.instance = _Picks(file.path);

    Future<void> startImport() async {
      await tester.tap(find.byIcon(Icons.menu).first);
      await _settle(tester);
      await tester.tap(find.text(l.menuImportExport).last);
      await _settle(tester);
      await tester.tap(find.text(l.ioImportFile).last);
      await _until(tester, find.byType(PickFramesPage));
      await _settle(tester);
    }

    Future<void> finishImport() async {
      await tester.tap(inDialog(find.widgetWithText(FilledButton, l.importAction)));
      // The frames are read on another isolate; the toast says they are in the drawing.
      final done = find.text(l.importedFrames('walk.mkpx', 2));
      await _until(tester, done);
      await _until(tester, done, gone: true);
      await _settle(tester);
    }

    // First: the picker opens on the two frames that are not hidden; both come as new frames,
    // layers kept, and take the place of the blank frame.
    await startImport();
    expect(tester.widget<FrameTile>(_tile(1)).selected, isTrue);
    expect(tester.widget<FrameTile>(_tile(2)).selected, isTrue);
    expect(tester.widget<FrameTile>(_tile(3)).selected, isFalse, reason: 'a hidden frame starts unselected');
    await tester.tap(find.byKey(const ValueKey('pick-frames-next')));
    await _until(tester, find.byType(AlertDialog));
    expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('import-keep-layers'))).value, isTrue);
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('import-dest-frames'))).selected, isTrue,
        reason: 'several frames propose New frames');
    expect(find.text(l.importReplacesBlank), findsOneWidget);
    expect(find.text(l.importLayersKeptNote), findsOneWidget);
    await finishImport();

    // Second: one frame only, which proposes New layers; under the stack this time.
    await tester.tap(find.text('1').first); // back to the first frame of the roll
    await _settle(tester);
    await startImport();
    await tester.tap(_tile(2));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pick-frames-next')));
    await _until(tester, find.byType(AlertDialog));
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('import-dest-layers'))).selected, isTrue,
        reason: 'one frame proposes New layers');
    expect(find.text(l.importStartFrame(1)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-layers-bottom')));
    await tester.pump();
    await finishImport();

    // The editor writes the drawing when it closes; read it once that write has finished.
    await closeEditor(tester);
    List<String> names(List frames, int i) => [for (final layer in (frames[i] as Map)['layers'] as List) (layer as Map)['name'] as String];
    var frames = const <dynamic>[];
    var bytes = Uint8List(0);
    for (var round = 0; round < 100; round++) {
      await settleReal(tester, rounds: 1);
      try {
        final docs = [
          for (final f in dir.listSync(recursive: true))
            if (f is File && f.path.endsWith('doc.mkpx')) f,
        ];
        if (docs.length != 1) continue;
        bytes = docs.single.readAsBytesSync();
        final doc = Engine(8, 8);
        final loaded = doc.load(bytes).loaded;
        if (loaded) frames = (json.decode(doc.stateJson()) as Map)['frame_detail'] as List;
        doc.dispose();
        if (loaded && frames.isNotEmpty && names(frames, 0).length == 4) break;
      } on FileSystemException {
        // still being written
      }
    }
    expect(frames.length, 2, reason: 'the blank frame is gone; the second import added no frame');
    expect(names(frames, 0), ['Layer 1', 'Shading', 'Layer 1', 'Shading'],
        reason: 'two kept layers under the two that were there');
    expect(names(frames, 1).length, 1);
    // A file came from outside: the drawing says so.
    expect(Engine.readMkpxMeta(bytes)?['club.importedFormats'], 'mkpx');
  });
}
