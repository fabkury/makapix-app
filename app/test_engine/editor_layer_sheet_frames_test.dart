// The frame strip stays live under an open layer sheet, on the REAL editor: the sheet's barrier
// has a window over the strip's tiles, so a tap on a frame tile moves the sheet to that frame's
// layers (same index, clamped) without closing it, and the strip still scrolls. Only a tap and a
// scroll get through: a hold opens nothing, and a tap anywhere else outside the sheet (the
// strip's own Add / Duplicate buttons included) closes the sheet as before.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/layers/layers_page.dart';

import 'editor_harness.dart';

void main() {
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a frame tap under the layer sheet switches its frame (${size.width.toInt()} wide)', (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final vertical = size.width > size.height;
      final addFrame = find.byTooltip(l.editorAddFrame);
      final addLayer = find.byTooltip(l.editorAddLayer);
      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));

      // Frame 1 gets three layers; eleven blank one-layer frames follow, enough to overflow the
      // strip. The last one made (12) is active and scrolled into view.
      for (var n = 0; n < 2; n++) {
        await tester.tap(addLayer);
        await tester.pump();
        await settleReal(tester, rounds: 6);
      }
      for (var n = 2; n <= 12; n++) {
        await tester.tap(addFrame);
        await tester.pump();
        await settleReal(tester, rounds: 6);
      }
      final ctrl = tester
          .widget<ListView>(find.ancestor(of: find.text('12'), matching: find.byType(ListView)).first)
          .controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));
      expect(ctrl.offset, greaterThan(0), reason: 'the strip overflows and sits at its end');
      expect(frame(1), findsNothing);

      // Hold the lone layer tile of frame 12 (its eye icon's second GestureDetector ancestor is
      // the tile; the first is the eye's own).
      final tile = find.ancestor(of: find.byIcon(Icons.visibility), matching: find.byType(GestureDetector)).at(1);
      await tester.longPressAt(tester.getCenter(tile));
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.layerOfCount(1, 1)), findsOneWidget);

      // The strip scrolls under the open sheet, and the sheet stays.
      final stripCenter = tester.getCenter(list);
      await tester.dragFrom(stripCenter, vertical ? const Offset(0, 900) : const Offset(900, 0));
      await settleReal(tester, rounds: 6);
      expect(ctrl.offset, 0, reason: 'the drag reached the strip through the barrier');
      expect(sheet, findsOneWidget, reason: 'scrolling the strip does not close the sheet');

      // A tap on frame 1: the sheet now shows frame 1's stack, same index.
      await tester.tapAt(tester.getCenter(frame(1)));
      await tester.pump();
      await settleReal(tester, rounds: 6);
      expect(sheet, findsOneWidget, reason: 'a frame tap does not close the sheet');
      expect(inSheet(l.layerOfCount(1, 3)), findsOneWidget);

      // Walk the sheet's layer to the top of frame 1's stack, then tap frame 2 (one layer):
      // the index clamps.
      for (var n = 0; n < 2; n++) {
        await tester.ensureVisible(inSheet(l.sheetUp).first);
        await tester.pump();
        await tester.tap(inSheet(l.sheetUp).first);
        await tester.pump();
        await settleReal(tester, rounds: 6);
      }
      expect(inSheet(l.layerOfCount(3, 3)), findsOneWidget);
      await tester.tapAt(tester.getCenter(frame(2)));
      await tester.pump();
      await settleReal(tester, rounds: 6);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.layerOfCount(1, 1)), findsOneWidget);

      // A hold on a frame tile opens nothing: still the one sheet, still the layer sheet.
      await tester.longPressAt(tester.getCenter(frame(1)));
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.layerOfCount(1, 1)), findsOneWidget);

      // The strip's Add frame button is outside the window: a tap there closes the sheet, like
      // any tap outside it, and adds nothing.
      await tester.tapAt(tester.getCenter(addFrame));
      await settleReal(tester, rounds: 12);
      expect(sheet, findsNothing, reason: 'a tap outside the window still closes the sheet');
      expect(frame(13), findsNothing);
      ctrl.jumpTo(ctrl.position.maxScrollExtent);
      await tester.pump();
      expect(frame(12), findsOneWidget);
      expect(frame(13), findsNothing, reason: 'the closing tap did not add a frame');

      // With the sheet gone the strip is the plain strip again: a hold opens the frame sheet.
      await tester.longPressAt(tester.getCenter(frame(12)));
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.frameOfCount(12, 12)), findsOneWidget);

      await closeEditor(tester);
    });
  }

  // The sheet changes frames in one piece: on a first visit to a frame, whose layer thumbnails
  // are not cached yet, no screen frame shows the header or a mini-stack tile without its image.
  testWidgets('a frame tap under the layer sheet never shows a blank thumbnail', (tester) async {
    const locale = Locale('en');
    final dir = await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    final sheet = find.byType(BottomSheet);

    // Three frames of three layers each.
    for (var n = 0; n < 2; n++) {
      await tester.tap(find.byTooltip(l.editorAddLayer));
      await settleReal(tester, rounds: 3);
    }
    for (var n = 0; n < 2; n++) {
      await tester.tap(find.byTooltip(l.cmdDuplicateFrame));
      await settleReal(tester, rounds: 3);
    }
    // Start the editor again on the same drawing, so the thumbnail cache is empty.
    await settleReal(tester, rounds: 6);
    await closeEditor(tester);
    await pumpEditor(tester, locale, reopen: dir);
    for (var i = 0; i < 50 && find.text('3').evaluate().isEmpty; i++) {
      await settleReal(tester, rounds: 1);
    }
    await settleReal(tester, rounds: 6);
    expect(find.text('3'), findsOneWidget, reason: 'the drawing came back with its three frames');

    final frameCenters = [for (final n in const ['1', '2', '3']) tester.getCenter(find.text(n))];
    final tile = find.ancestor(of: find.byIcon(Icons.visibility), matching: find.byType(GestureDetector)).at(1);
    await tester.longPressAt(tester.getCenter(tile));
    await settleReal(tester, rounds: 9);
    expect(sheet, findsOneWidget);
    // The header's thumbnail plus the three mini-stack tiles.
    int thumbs() => find.descendant(of: sheet, matching: find.byType(RawImage)).evaluate().length;
    expect(thumbs(), 4, reason: 'the sheet is complete once it has settled');

    // Whichever frame the editor reopened on, at least two of these taps change the frame.
    for (var f = 0; f < 3; f++) {
      await tester.tapAt(frameCenters[f]);
      for (var step = 0; step < 16; step++) {
        await tester.pump(const Duration(milliseconds: 8));
        expect(thumbs(), 4, reason: 'frame ${f + 1}, screen frame $step after the tap');
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
      expect(sheet, findsOneWidget);
    }
    await closeEditor(tester);
  });

  // Opened from the Layers page, the sheet covers that page and the strip is not on screen: its
  // barrier has no window, so a tap where the strip would be closes the sheet like any other.
  testWidgets('the layer sheet opened from the Layers page keeps a whole barrier', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    final sheet = find.byType(BottomSheet);
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await tester.pump();
    await settleReal(tester, rounds: 6);
    final strip = tester.getRect(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first);

    // Double-tap the layer tile: the Layers page.
    final tile = tester.getCenter(
        find.ancestor(of: find.byIcon(Icons.visibility), matching: find.byType(GestureDetector)).at(1));
    await tester.tapAt(tile);
    await tester.pump();
    await tester.tapAt(tile);
    await tester.pump();
    await settleReal(tester, rounds: 12);
    expect(find.byType(LayersPage), findsOneWidget);

    // Hold the row, then Layer options…: the layer sheet, over the page.
    final row = find.descendant(
      of: find.byType(LayersPage),
      matching: find.byWidgetPredicate((w) => w is GestureDetector && w.onLongPress != null),
    );
    await tester.longPressAt(tester.getCenter(row.first));
    await settleReal(tester, rounds: 9);
    await tester.tap(find.text(l.layersLayerOptions));
    await settleReal(tester, rounds: 12);
    expect(sheet, findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(l.layerOfCount(1, 1))), findsOneWidget);

    await tester.tapAt(strip.centerLeft + const Offset(30, 0)); // frame 1's tile, were it on screen
    await settleReal(tester, rounds: 12);
    expect(sheet, findsNothing, reason: 'no window over a strip that is not on screen');
    expect(find.byType(LayersPage), findsOneWidget, reason: 'the tap did not reach the page either');

    await tester.pageBack();
    await settleReal(tester, rounds: 12);
    await closeEditor(tester);
  });
}
