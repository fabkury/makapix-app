// The frame strip stays live under an open frame sheet, on the REAL editor (2026-12-10, asked
// for by Monster), as it does under the layer sheet: the sheet's barrier has a window over the
// strip's tiles and its Add frame / Duplicate frame buttons. A button adds or duplicates at the
// active frame and the sheet follows the new frame; a tap on a tile makes that frame active and
// moves the sheet to it; a hold opens nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('the strip adds, duplicates and switches frames under the frame sheet (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final addFrame = find.byTooltip(l.editorAddFrame);
      final duplicateFrame = find.byTooltip(l.cmdDuplicateFrame);
      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));

      // Three frames; the last one made (3) is active.
      for (var n = 2; n <= 3; n++) {
        await tester.tap(addFrame);
        await tester.pump();
        await settleReal(tester, rounds: 6);
      }
      final ctrl =
          tester.widget<ListView>(find.ancestor(of: find.text('3'), matching: find.byType(ListView)).first).controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));

      // Hold frame 2, which is not the active one: its sheet.
      await tester.longPressAt(tester.getCenter(frame(2)));
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.frameOfCount(2, 3)), findsOneWidget);

      // The strip's Add frame button: a blank frame after the ACTIVE frame (3), and the sheet
      // stays open and moves to it.
      await tester.tapAt(tester.getCenter(addFrame));
      await tester.pump();
      await settleReal(tester, rounds: 12);
      expect(sheet, findsOneWidget, reason: 'the Add frame button works under the sheet');
      expect(inSheet(l.frameOfCount(4, 4)), findsOneWidget, reason: 'the sheet follows the new frame');

      // The strip's Duplicate frame button, twice in a row.
      for (var n = 5; n <= 6; n++) {
        await tester.tapAt(tester.getCenter(duplicateFrame));
        await tester.pump();
        await settleReal(tester, rounds: 12);
        expect(sheet, findsOneWidget, reason: 'the Duplicate frame button works under the sheet');
        expect(inSheet(l.frameOfCount(n, n)), findsOneWidget);
      }

      // A tap on frame 1's tile: it becomes the active frame and the sheet shows it.
      ctrl.jumpTo(0);
      await tester.pump();
      await tester.tapAt(tester.getCenter(frame(1)));
      await tester.pump();
      await settleReal(tester, rounds: 6);
      expect(sheet, findsOneWidget, reason: 'a frame tap does not close the sheet');
      expect(inSheet(l.frameOfCount(1, 6)), findsOneWidget);

      // The sheet's own Duplicate still chains, and the strip's button acts on the frame the
      // tap made active (1 -> its copy is 2 -> the strip adds 3).
      await tester.ensureVisible(inSheet(l.commonDuplicate)); // below the fold in landscape
      await tester.pump();
      await tester.tap(inSheet(l.commonDuplicate));
      await tester.pump();
      await settleReal(tester, rounds: 12);
      expect(inSheet(l.frameOfCount(2, 7)), findsOneWidget);
      await tester.tapAt(tester.getCenter(addFrame));
      await tester.pump();
      await settleReal(tester, rounds: 12);
      expect(inSheet(l.frameOfCount(3, 8)), findsOneWidget);

      // A hold on a frame tile opens nothing: still the one sheet, on the same frame.
      ctrl.jumpTo(0);
      await tester.pump();
      await tester.longPressAt(tester.getCenter(frame(1)));
      await settleReal(tester, rounds: 9);
      expect(sheet, findsOneWidget);
      expect(inSheet(l.frameOfCount(3, 8)), findsOneWidget);

      // Once the sheet is closed the strip is the plain strip again: a hold opens the sheet.
      Navigator.of(tester.element(sheet)).pop();
      await settleReal(tester, rounds: 12);
      expect(sheet, findsNothing);
      await tester.longPressAt(tester.getCenter(frame(1)));
      await settleReal(tester, rounds: 9);
      expect(inSheet(l.frameOfCount(1, 8)), findsOneWidget);
      Navigator.of(tester.element(sheet)).pop();
      await settleReal(tester, rounds: 12);

      await closeEditor(tester);
    });
  }
}
