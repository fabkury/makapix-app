// Hidden frames (ADR 0082) on the REAL editor, against the release engine: the frame sheet's
// Hide frame / Show frame button, the crossed eye on the strip tile, the refusal to hide the
// last frame that plays, and Undo. Also the proof that the two FFI getters the shell asks for
// resolve in the built library.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

void main() {
  testWidgets('frame sheet: hide, show, the strip badge, the last frame that plays, Undo', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);

    // Three frames.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip(l.editorAddFrame));
      await settleReal(tester, rounds: 3);
    }
    expect(find.text('3'), findsOneWidget);

    // The strip's own crossed eyes: the small ones beside a frame number. (The layer strip
    // shows an open eye for a visible layer, so a crossed eye here is a hidden frame.)
    int hiddenTiles() => find.byIcon(Icons.visibility_off).evaluate().length;
    expect(hiddenTiles(), 0);

    Future<void> openSheet(int frame) async {
      await tester.longPress(find.text('$frame'));
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsOneWidget);
    }

    Future<void> closeSheet() async {
      // The barrier just above the sheet. (Not the top of the screen: the frame strip is
      // live there, through the barrier's window.)
      final sheetTop = tester.getTopLeft(find.byType(BottomSheet)).dy;
      await tester.tapAt(Offset(200, sheetTop - 8));
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsNothing);
    }

    Finder inSheet(String text) => find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

    // Hide frame 2. The sheet stays open and its button turns into Show frame.
    await openSheet(2);
    expect(inSheet(l.frameHide), findsOneWidget);
    await tester.ensureVisible(inSheet(l.frameHide));
    await tester.tap(inSheet(l.frameHide));
    await settleReal(tester, rounds: 6);
    expect(inSheet(l.frameShow), findsOneWidget);
    expect(inSheet(l.frameHide), findsNothing);
    await closeSheet();
    expect(hiddenTiles(), 1, reason: 'the strip tile of frame 2 wears the crossed eye');
    expect(find.text('2'), findsOneWidget, reason: 'a hidden frame keeps its number');

    // Hide frame 1 too: frame 3 is now the only one that plays.
    await openSheet(1);
    await tester.tap(inSheet(l.frameHide));
    await settleReal(tester, rounds: 6);
    await closeSheet();
    expect(hiddenTiles(), 2);

    // The last frame that plays cannot be hidden: the engine refuses, and the reason shows.
    await openSheet(3);
    await tester.tap(inSheet(l.frameHide));
    await settleReal(tester, rounds: 6);
    expect(inSheet(l.frameHide), findsOneWidget, reason: 'still not hidden');
    expect(find.text(l.refuseHideAllFrames), findsOneWidget);
    await closeSheet();
    expect(hiddenTiles(), 2);

    // Show frame 2 again from its sheet.
    await openSheet(2);
    await tester.tap(inSheet(l.frameShow));
    await settleReal(tester, rounds: 6);
    expect(inSheet(l.frameHide), findsOneWidget);
    await closeSheet();
    expect(hiddenTiles(), 1);

    // Hiding is an undo step: Undo brings frame 2 back to hidden, a second one shows frame 1.
    final undo = find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == 'Undo').first;
    await tester.tap(undo);
    await settleReal(tester, rounds: 4);
    expect(hiddenTiles(), 2);
    await tester.tap(undo);
    await settleReal(tester, rounds: 4);
    expect(hiddenTiles(), 1);

    await closeEditor(tester);
  });
}
