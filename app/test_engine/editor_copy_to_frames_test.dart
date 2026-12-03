// "Copy to other frames" in the layer sheet, on the REAL editor: three buttons side by side
// (Before, All, After), each enabled only when there is a frame on its side, each asking top or
// bottom of the stack before it copies. The engine's own tests cover where the copies land;
// this checks the wiring: the right frames, the right placement word, Cancel leaves the sheet
// open and copies nothing, and an answer copies and closes the sheet.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

/// Every `CopyLayerToFrames(...)` call the journal recorded, in order.
List<String> _copies(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          for (final l in f.readAsLinesSync().where((l) => l.startsWith('+')))
            for (final m in RegExp(r'CopyLayerToFrames[(][^)]*[)]').allMatches(l)) m.group(0)!,
    ];

void main() {
  testWidgets('layer sheet: Before / All / After ask top or bottom, then copy', (tester) async {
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
      await tester.ensureVisible(button(l.layerCopyAllOthers));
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
    expect(enabled(l.layerCopyAllOthers), isFalse);
    expect(enabled(l.layerCopyAfter), isFalse);
    // The three share one row.
    final tops = [l.layerCopyBefore, l.layerCopyAllOthers, l.layerCopyAfter].map((s) => tester.getRect(button(s)).top);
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
    expect(enabled(l.layerCopyAllOthers), isTrue);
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

    // All, from frame 3: the title counts the two other frames. On the last frame there is
    // nothing after it.
    await openSheet();
    expect(enabled(l.layerCopyAfter), isFalse);
    await press(l.layerCopyAllOthers);
    expect(find.text(l.copyPlacementTitle(2)), findsOneWidget);
    await tester.tap(find.text(l.copyPlacementBottom));
    await settleReal(tester, rounds: 9);
    expect(layers(), 2, reason: 'the source frame is not a target');
    await goToFrame(1);
    expect(layers(), 3);
    await goToFrame(2);
    expect(layers(), 2);

    await closeEditor(tester);
    expect(_copies(dir), [
      'CopyLayerToFrames(2, bottom)',
      'CopyLayerToFrames(0, top)',
      'CopyLayerToFrames(0-1, bottom)',
    ]);
  });
}
