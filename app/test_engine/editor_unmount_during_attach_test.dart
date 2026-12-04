// Leaving the editor while its Journal is still attaching must not reach the engine again.
//
// The attach awaits file writes (a chapter base, the journal's first lines) and then sends the
// engine its baseline. dispose() frees the engine, so an attach that finishes after the editor
// has unmounted used to send that baseline to a freed session: an engine panic, which ends the
// process. These tests unmount inside that window, on both attach paths.
// ignore_for_file: invalid_use_of_visible_for_testing_member
// (the analyzer only treats app/test/ as test code; this suite lives beside it)
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/editor_page.dart';
import 'package:makapix_club/editor/emoji/emoji_library.dart';
import 'package:makapix_club/editor/text/pixel_font.dart';
import 'package:makapix_club/engine_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/l10n/club_fixtures.dart';
import 'editor_harness.dart';

const _en = Locale('en');

/// Mounts the editor without waiting for its drawing: the tests step the startup themselves.
Future<void> _mount(WidgetTester tester) async {
  PixelFontLibrary.debugResetShared();
  EmojiLibrary.debugResetShared();
  await pumpLocalized(
    tester,
    _en,
    const EditorPage(),
    size: const Size(412, 915),
    overrides: clubOverrides(signedIn: false),
  );
}

/// One step of real time: at most one pending file operation completes and its continuation
/// runs, so a chain of awaited writes advances one link per call.
Future<void> _step(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  await tester.pump();
}

/// Runs [body] with everything the app prints captured in the returned list.
Future<List<String>> _capturingPrints(Future<void> Function() body) async {
  final lines = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) => lines.add(message ?? '');
  try {
    await body();
  } finally {
    debugPrint = previous; // the binding checks this before the test ends
  }
  return lines;
}

/// What a send to a freed engine, or an attach that tripped over one, leaves in the log.
Iterable<String> _engineComplaints(List<String> printed) =>
    printed.where((l) => l.contains('DSL error') || l.contains('journal attach failed'));

File? _journalIn(Directory dir) => dir
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('journal.mkpxj'))
    .firstOrNull;

void main() {
  testWidgets('unmounting while a re-anchor chapter is being cut', (tester) async {
    // A library drawing with no Journal: the editor loads it, then cuts a "reanchor" chapter.
    final dir = fakeAppDirs(tester);
    const id = 'dwg_unmount_reanchor';
    final folder = Directory('${dir.path}/drawings/$id')..createSync(recursive: true);
    final seed = Engine(32, 32);
    try {
      File('${folder.path}/doc.mkpx').writeAsBytesSync(seed.save());
    } finally {
      seed.dispose();
    }
    final now = DateTime.utc(2026, 12, 1, 12).toIso8601String();
    File('${folder.path}/meta.json').writeAsStringSync(jsonEncode({
      'schema': 1,
      'id': id,
      'title': 'Unmount',
      'createdAt': now,
      'updatedAt': now,
      'width': 32,
      'height': 32,
      'frameCount': 1,
    }));
    SharedPreferences.setMockInitialValues({'editor.currentDrawingId': id});

    final journal = File('${folder.path}/journal.mkpxj');
    bool chapterStarted() => folder.listSync().any((f) => f.path.contains('chapter-'));
    bool chapterLanded() => journal.existsSync() && journal.readAsStringSync().contains('reason=reanchor');

    final printed = await _capturingPrints(() async {
      await _mount(tester);
      for (var i = 0; i < 400 && !chapterStarted(); i++) {
        await _step(tester);
      }
      expect(chapterStarted(), isTrue, reason: 'the editor never began cutting the chapter');
      expect(chapterLanded(), isFalse, reason: 'too late: the chapter write had already finished');

      // Inside the window: the chapter's base file is on disk, its journal line is not.
      await closeEditor(tester);
      for (var i = 0; i < 200 && !chapterLanded(); i++) {
        await settleReal(tester, rounds: 1);
      }
      await settleReal(tester, rounds: 8);
      expect(chapterLanded(), isTrue, reason: 'the chapter cut finishes even after the unmount');

      // The next open resumes that Journal: the interrupted attach left it reconcilable.
      await pumpEditor(tester, _en, reopen: dir);
      await closeEditor(tester);
    });

    expect(_engineComplaints(printed), isEmpty);
    expect('reason=reanchor'.allMatches(journal.readAsStringSync()), hasLength(1),
        reason: 'the reopen re-anchored a second time');
  });

  testWidgets('unmounting while a new drawing gets its Journal', (tester) async {
    // No drawing to restore: the editor creates one and attaches a from-empty Journal to it.
    SharedPreferences.setMockInitialValues({});
    final dir = fakeAppDirs(tester);

    final printed = await _capturingPrints(() async {
      await _mount(tester);
      for (var i = 0; i < 400 && _journalIn(dir) == null; i++) {
        await _step(tester);
      }
      final journal = _journalIn(dir);
      expect(journal, isNotNull, reason: 'the editor never began writing the Journal');
      expect(journal!.lengthSync(), 0, reason: 'too late: the first lines were already written');

      // Inside the window: the journal file was just created and holds nothing yet.
      // Reopen at once, while the teardown is still saving the drawing: the new editor has to
      // wait for that save and restore the same drawing, not start another one beside it.
      await tester.pumpWidget(const SizedBox.shrink());
      final doc = File('${journal.parent.path}/doc.mkpx');
      expect(doc.existsSync(), isFalse, reason: 'too late: the teardown save had already landed');
      await pumpEditor(tester, _en, reopen: dir);
      expect(doc.existsSync(), isTrue, reason: 'the teardown never saved the new drawing');
      expect(Directory('${dir.path}/drawings').listSync().whereType<Directory>(), hasLength(1),
          reason: 'the reopen did not find the drawing and created a second one');
      expect(journal.readAsStringSync(), isNot(contains('NewDocument')),
          reason: 'an origin line was recorded for an engine that was already freed');

      // It finds that Journal without an origin and anchors it on the saved document.
      for (var i = 0; i < 200 && !journal.readAsStringSync().contains('reason=reanchor'); i++) {
        await settleReal(tester, rounds: 1);
      }
      await closeEditor(tester);
      expect(journal.readAsStringSync(), contains('reason=reanchor'));
    });

    expect(_engineComplaints(printed), isEmpty);
  });
}
