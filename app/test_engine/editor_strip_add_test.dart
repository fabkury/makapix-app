// The add buttons of the frame strip and the layer strip on the REAL editor. The frame strip
// ends in two one-tap buttons, New frame and Duplicate frame, with no hold action; the layer
// strip's + adds on a tap and offers Add / Duplicate in a sheet on a hold. A frame made by
// either frame button is scrolled fully into the strip's viewport.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  testWidgets('frame strip: New and Duplicate are one tap each; layer + keeps its hold sheet', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    final addFrame = find.byTooltip(l.editorAddFrame);
    final dupFrame = find.byTooltip(l.cmdDuplicateFrame);
    final addLayer = find.byTooltip(l.editorAddLayer);
    expect(addFrame, findsOneWidget);
    expect(dupFrame, findsOneWidget);
    expect(addLayer, findsOneWidget);
    // Duplicate sits right below New, in the same column.
    final a = tester.getRect(addFrame), d = tester.getRect(dupFrame);
    expect(d.top, greaterThanOrEqualTo(a.bottom - 0.5));
    expect(d.center.dx, closeTo(a.center.dx, 0.5));

    // Every layer tile of the active frame carries one eye icon; frame tiles carry their number.
    int layers() => find.byIcon(Icons.visibility).evaluate().length;
    bool hasFrame(int n) => find.text('$n').evaluate().isNotEmpty;

    Future<void> hold(Finder button, String row) async {
      await tester.longPress(button);
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsOneWidget, reason: 'holding + opens the sheet');
      await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text(row)));
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsNothing, reason: 'choosing a row closes the sheet');
    }

    expect(layers(), 1);
    expect(hasFrame(2), isFalse);

    // Layers: a tap adds, and so does the sheet's first row; the second row duplicates.
    await tester.tap(addLayer);
    await settleReal(tester, rounds: 3);
    expect(layers(), 2, reason: 'a tap on the layer + still adds a layer');
    await hold(addLayer, l.editorAddLayer);
    expect(layers(), 3);
    await hold(addLayer, l.editorDuplicateLayer);
    expect(layers(), 4);

    // Frames. Duplicate frame copies the whole frame, its four layers included; New frame makes
    // a blank one-layer frame, which is how the two buttons are told apart here.
    await tester.tap(dupFrame);
    await settleReal(tester, rounds: 3);
    expect(hasFrame(2), isTrue);
    expect(layers(), 4, reason: 'the copy has the layers of the frame it was made from');
    await tester.tap(addFrame);
    await settleReal(tester, rounds: 3);
    expect(hasFrame(3), isTrue);
    expect(layers(), 1, reason: 'New frame makes a blank frame');

    // No hold action is left on the frame strip: not on its buttons, not on its empty area.
    final strip = tester.getRect(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first);
    for (final at in [a.center, d.center, strip.centerRight - const Offset(12, 0)]) {
      await tester.longPressAt(at);
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsNothing);
    }
    expect(hasFrame(4), isFalse, reason: 'a hold neither adds nor duplicates');

    await closeEditor(tester);
  });

  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a new or duplicated frame is fully visible in the strip (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final buttons = [find.byTooltip(l.editorAddFrame), find.byTooltip(l.cmdDuplicateFrame)];

      // Well past the strip's length, alternating the two buttons. After each tap the new
      // (active) frame's tile, found by its number, must lie wholly inside the strip's viewport:
      // clear of the button pair and of the menu button at the other end.
      for (var n = 2; n <= 24; n++) {
        await tester.tap(buttons[n % 2]);
        // A frame right away, as on a device (the tap's ink ripple asks for one): it runs before
        // the canvas decode that follows every command has finished.
        await tester.pump();
        await settleReal(tester, rounds: 6);
        final label = find.text('$n');
        expect(label, findsOneWidget, reason: 'frame $n was built');
        final list = find.ancestor(of: label, matching: find.byType(ListView)).first;
        final viewport = tester.getRect(list);
        final tile = tester.getRect(
          find.ancestor(of: label, matching: find.byType(GestureDetector)).first,
        );
        expect(tile.left, greaterThanOrEqualTo(viewport.left - 0.5), reason: 'frame $n, leading edge');
        expect(tile.top, greaterThanOrEqualTo(viewport.top - 0.5), reason: 'frame $n, leading edge');
        expect(tile.right, lessThanOrEqualTo(viewport.right + 0.5), reason: 'frame $n, trailing edge');
        expect(tile.bottom, lessThanOrEqualTo(viewport.bottom + 0.5), reason: 'frame $n, trailing edge');
      }
      await closeEditor(tester);
    });
  }
}
