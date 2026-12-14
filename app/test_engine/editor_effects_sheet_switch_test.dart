// The Effects sheet moves to another layer or frame without closing, on the REAL editor
// (2026-12-11): a mini-stack of the frame's layers at its top retargets the sheet (the active
// layer stays), and the frame strip shows through a window in the sheet's barrier, so a tap on a
// frame tile changes the frame and the sheet shows the layer at the same place in its stack.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/live/live_flag.dart';

import 'editor_harness.dart';

List<String> _calls(Directory dir, String verb) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+') && l.contains('$verb(')),
    ];

void main() {
  setUp(() => liveLayersOn = true);
  tearDown(() => liveLayersOn = false);

  testWidgets('the Effects sheet changes layer by its mini-stack and frame by the frame strip', (tester) async {
    const locale = Locale('en');
    final dir = await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    await settleReal(tester, rounds: 10);
    final sheet = find.byType(BottomSheet);
    final strip = find.byKey(const ValueKey('fx-layer-strip'));
    final row0 = find.byKey(const ValueKey('fx-row-0'));

    Future<void> tapIn(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await settleReal(tester, rounds: 9);
    }

    // Frame 1 with two layers, then frame 2 with one; back to frame 1.
    await tester.tap(find.byTooltip(l.editorAddLayer));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    final ctrl =
        tester.widget<ListView>(find.ancestor(of: find.text('2'), matching: find.byType(ListView)).first).controller!;
    final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
    Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));
    await tester.tapAt(tester.getCenter(frame(1)));
    await tester.pump();
    await settleReal(tester, rounds: 6);

    // The Effects sheet of the bottom layer (the first tile), reached through its layer sheet.
    final tile = find.ancestor(of: find.byIcon(Icons.visibility).at(0), matching: find.byType(GestureDetector)).at(1);
    await tester.longPressAt(tester.getCenter(tile));
    await settleReal(tester, rounds: 9);
    await tapIn(find.byKey(const ValueKey('layer-effects')));
    expect(sheet, findsOneWidget);
    expect(strip, findsOneWidget, reason: 'two layers: the mini-stack shows');
    expect(find.text(l.fxEmpty), findsOneWidget);

    // An Effect on the bottom layer.
    await tapIn(find.byKey(const ValueKey('fx-add')));
    await tapIn(find.text(l.toolInvert).last);
    expect(row0, findsOneWidget);

    // The mini-stack's second tile: the sheet shows the top layer, which has no Effects.
    Offset miniTile(int i) => tester.getRect(strip).centerLeft + Offset(44.0 * i + 22, 0);
    await tester.tapAt(miniTile(1));
    await settleReal(tester, rounds: 6);
    expect(sheet, findsOneWidget, reason: 'a mini-stack tap does not close the sheet');
    expect(row0, findsNothing);
    expect(find.text(l.fxEmpty), findsOneWidget);
    // And back.
    await tester.tapAt(miniTile(0));
    await settleReal(tester, rounds: 6);
    expect(row0, findsOneWidget);

    // A tap on frame 2 under the sheet: its lone layer, no Effects, no mini-stack.
    await tester.tapAt(tester.getCenter(frame(2)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    expect(sheet, findsOneWidget, reason: 'a frame tap does not close the sheet');
    expect(row0, findsNothing);
    expect(find.text(l.fxEmpty), findsOneWidget);
    expect(strip, findsNothing);

    // Paste is not offered yet; back on frame 1 the sheet is on the bottom layer again.
    await tester.tapAt(tester.getCenter(frame(1)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    expect(sheet, findsOneWidget);
    expect(row0, findsOneWidget);
    expect(strip, findsOneWidget);

    // Copy here, paste on frame 2's layer without leaving the sheet.
    await tapIn(find.byKey(const ValueKey('fx-copy')));
    await tester.tapAt(tester.getCenter(frame(2)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    await tapIn(find.byKey(const ValueKey('fx-paste')));
    expect(row0, findsOneWidget, reason: 'the Effect was pasted onto frame 2');

    // A hold on a frame tile opens nothing.
    await tester.longPressAt(tester.getCenter(frame(1)));
    await settleReal(tester, rounds: 9);
    expect(sheet, findsOneWidget);
    expect(row0, findsOneWidget);

    Navigator.of(tester.element(sheet)).pop();
    await settleReal(tester, rounds: 12);
    // The strip is the plain strip again: a hold opens the frame sheet.
    await tester.longPressAt(tester.getCenter(frame(1)));
    await settleReal(tester, rounds: 9);
    expect(find.descendant(of: sheet, matching: find.text(l.frameOfCount(1, 2))), findsOneWidget);
    Navigator.of(tester.element(sheet)).pop();
    await settleReal(tester, rounds: 12);

    await closeEditor(tester);
    expect(_calls(dir, 'SetActiveLayer'), isEmpty, reason: 'the mini-stack moves the sheet only');
    expect(_calls(dir, 'AddEffect').single, contains('(0,'));
    expect(_calls(dir, 'PasteEffects').single, contains('(0)'));
  });
  // 2026-12-14 (asked for by Monster): a frame change keeps the open Effect's settings open when
  // the layer the sheet lands on has the same Effect at the same place, as a duplicated frame's
  // always does.
  testWidgets('the open Effect stays open across Duplicate frame, and closes on a frame without it', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    await settleReal(tester, rounds: 10);
    final sheet = find.byType(BottomSheet);
    final row0 = find.byKey(const ValueKey('fx-row-0'));
    final settings = find.byKey(const ValueKey('fx-remove-0')); // shows only with the settings open

    Future<void> tapIn(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await settleReal(tester, rounds: 9);
    }

    // Two frames; the Effect goes on frame 1.
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    final ctrl =
        tester.widget<ListView>(find.ancestor(of: find.text('2'), matching: find.byType(ListView)).first).controller!;
    final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
    Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));
    await tester.tapAt(tester.getCenter(frame(1)));
    await tester.pump();
    await settleReal(tester, rounds: 6);

    final tile = find.ancestor(of: find.byIcon(Icons.visibility).at(0), matching: find.byType(GestureDetector)).at(1);
    await tester.longPressAt(tester.getCenter(tile));
    await settleReal(tester, rounds: 9);
    await tapIn(find.byKey(const ValueKey('layer-effects')));
    await tapIn(find.byKey(const ValueKey('fx-add')));
    await tapIn(find.text(l.toolInvert).last);
    expect(settings, findsOneWidget, reason: 'a new Effect opens with its settings showing');

    // Duplicate frame, under the sheet: the copy (frame 2) has the same Effect, still open.
    await tester.tapAt(tester.getCenter(find.byTooltip(l.cmdDuplicateFrame)));
    await tester.pump();
    await settleReal(tester, rounds: 9);
    expect(frame(3), findsOneWidget, reason: 'the frame was duplicated');
    expect(sheet, findsOneWidget);
    expect(row0, findsOneWidget);
    expect(settings, findsOneWidget, reason: 'the settings stay open on the duplicate');

    // Back to frame 1, which has it too: still open.
    await tester.tapAt(tester.getCenter(frame(1)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    expect(settings, findsOneWidget);

    // Frame 3 (the blank one) has no Effect: nothing to keep open; and coming back to a frame
    // that has one does not reopen it.
    await tester.tapAt(tester.getCenter(frame(3)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    expect(sheet, findsOneWidget);
    expect(row0, findsNothing);
    await tester.tapAt(tester.getCenter(frame(1)));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    expect(row0, findsOneWidget);
    expect(settings, findsNothing);

    Navigator.of(tester.element(sheet)).pop();
    await settleReal(tester, rounds: 12);
    await closeEditor(tester);
  });
}
