// "Copy to other frames" in the layer sheet, on the REAL editor: three buttons side by side
// (Before, Choose…, After). Before and After are enabled only when there is a frame on their
// side and ask top or bottom of the stack in a dialog before they copy; Choose… opens the page
// where the target frames are picked and the same question is answered on its bottom bar. The
// engine's own tests cover where the copies land; this checks the wiring: the right frames, the
// right placement word, Cancel / Back leave the sheet open and copy nothing, and an answer
// copies and closes the sheet.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/frames/copy_frames_page.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';

import 'editor_harness.dart';

/// Every `CopyLayerToFrames(...)` call the journal recorded, in order.
List<String> _copies(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          for (final l in f.readAsLinesSync().where((l) => l.startsWith('+')))
            for (final m in RegExp(r'CopyLayerToFrames[(][^)]*[)]').allMatches(l)) m.group(0)!,
    ];

void main() {
  testWidgets('layer sheet: Before / Choose… / After ask top or bottom, then copy', (tester) async {
    const locale = Locale('en');
    final dir = await pumpEditor(tester, locale);
    final l = l10nFor(locale);

    int layers() => find.byIcon(Icons.visibility).evaluate().length;
    final sheet = find.byType(BottomSheet);
    Finder button(String label) => find.descendant(of: sheet, matching: find.widgetWithText(FilledButton, label));
    bool enabled(String label) => tester.widget<FilledButton>(button(label)).onPressed != null;

    Future<void> openSheet() async {
      await tester.longPress(find.byIcon(Icons.visibility).first);
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      await tester.ensureVisible(button(l.layerCopyChoose));
      await tester.pump();
    }

    Future<void> press(String label) async {
      await tester.tap(button(label));
      await settleReal(tester, rounds: 6);
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'the button asks where the copy goes');
    }

    Future<void> goToFrame(int n) async {
      await tester.tap(find.text('$n').first);
      await settleReal(tester, rounds: 4);
    }

    // One frame: nowhere to copy to.
    await openSheet();
    expect(find.text(l.layerCopyToOtherFrames.toUpperCase()), findsOneWidget);
    expect(enabled(l.layerCopyBefore), isFalse);
    expect(enabled(l.layerCopyChoose), isFalse);
    expect(enabled(l.layerCopyAfter), isFalse);
    // The three share one row.
    final tops = [l.layerCopyBefore, l.layerCopyChoose, l.layerCopyAfter].map((s) => tester.getRect(button(s)).top);
    expect(tops.toSet().length, 1);
    await tester.tapAt(const Offset(4, 4));
    await settleReal(tester, rounds: 9);

    // Three one-layer frames, the middle one active: all three buttons have targets.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip(l.editorAddFrame));
      await settleReal(tester, rounds: 3);
    }
    await goToFrame(2);
    await openSheet();
    expect(enabled(l.layerCopyBefore), isTrue);
    expect(enabled(l.layerCopyChoose), isTrue);
    expect(enabled(l.layerCopyAfter), isTrue);

    // Cancel: nothing is copied and the sheet is still there.
    await press(l.layerCopyAfter);
    expect(find.text(l.copyPlacementTitle(1)), findsOneWidget);
    await tester.tap(find.text(l.commonCancel));
    await settleReal(tester, rounds: 6);
    expect(find.byType(AlertDialog), findsNothing);
    expect(sheet, findsOneWidget, reason: 'Cancel returns to the sheet');

    // After, at the bottom: one tap on the answer copies and closes the sheet.
    await press(l.layerCopyAfter);
    await tester.tap(find.text(l.copyPlacementBottom));
    await settleReal(tester, rounds: 9);
    expect(find.byType(AlertDialog), findsNothing);
    expect(sheet, findsNothing, reason: 'the copy closes the sheet');
    expect(layers(), 1, reason: 'the source frame is not a target');
    await goToFrame(3);
    expect(layers(), 2);
    await goToFrame(1);
    expect(layers(), 1, reason: 'After leaves the frames before alone');

    // Before, on top, from frame 2.
    await goToFrame(2);
    await openSheet();
    await press(l.layerCopyBefore);
    await tester.tap(find.text(l.copyPlacementTop));
    await settleReal(tester, rounds: 9);
    await goToFrame(1);
    expect(layers(), 2);
    await goToFrame(3);
    expect(layers(), 2, reason: 'Before leaves the frames after alone');

    // Choose…, from frame 3 (on the last frame there is nothing after it): the page opens with
    // nothing selected, Back returns to the sheet and copies nothing.
    final page = find.byType(CopyFramesPage);
    Finder pageTile(int n) => find.ancestor(
        of: find.descendant(of: page, matching: find.text('$n')), matching: find.byType(FrameTile));
    await openSheet();
    expect(enabled(l.layerCopyAfter), isFalse);
    await tester.tap(button(l.layerCopyChoose));
    await settleReal(tester, rounds: 9);
    expect(page, findsOneWidget);
    expect(find.text(l.copyChooseIdleHint), findsOneWidget);
    expect(tester.widget<FrameTile>(pageTile(3)).blocked, isTrue, reason: 'the source frame');
    await tester.pageBack();
    await settleReal(tester, rounds: 14); // a route's exit outlasts nine rounds
    expect(page, findsNothing);
    expect(sheet, findsOneWidget, reason: 'Back returns to the sheet');

    // Choose… again: frame 1 alone, at the bottom. The answer copies and closes page and sheet.
    await tester.tap(button(l.layerCopyChoose));
    await settleReal(tester, rounds: 9);
    await tester.tap(pageTile(3)); // the source: refused
    await settleReal(tester, rounds: 2);
    expect(find.text(l.copyChooseSourceFrame), findsOneWidget);
    await tester.tap(pageTile(1));
    await settleReal(tester, rounds: 2);
    await tester.tap(find.byKey(const ValueKey('copy-frames-bottom')));
    await settleReal(tester, rounds: 14);
    expect(page, findsNothing);
    expect(sheet, findsNothing, reason: 'the copy closes the sheet');
    expect(layers(), 2, reason: 'the source frame is not a target');
    await goToFrame(1);
    expect(layers(), 3);
    await goToFrame(2);
    expect(layers(), 1, reason: 'a frame that was not chosen is left alone');

    await closeEditor(tester);
    expect(_copies(dir), [
      'CopyLayerToFrames(2, bottom)',
      'CopyLayerToFrames(0, top)',
      'CopyLayerToFrames(0, bottom)',
    ]);
  });
}
