// The layer sheet's mini-stack stays at the sheet's top while the controls scroll under it, on
// the REAL editor (2026-12-14, asked for by Monster: Merge sits far down the sheet, and the
// stack it acts on had scrolled out of view). On a short sheet (a phone held sideways) the
// mini-stack scrolls with the rest, as before: pinned, it would leave too little of the controls.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  final sheet = find.byType(BottomSheet);
  final strip = find.byKey(const ValueKey('layer-sheet-strip'));
  final edge = find.byKey(const ValueKey('sheet-pinned-edge'));
  final body = find.descendant(of: sheet, matching: find.byType(SingleChildScrollView));

  // Three layers, then the layer sheet of the first tile.
  Future<void> openSheet(WidgetTester tester, Locale locale) async {
    final l = l10nFor(locale);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip(l.editorAddLayer));
      await tester.pump();
      await settleReal(tester, rounds: 6);
    }
    final tile = find.ancestor(of: find.byIcon(Icons.visibility).at(0), matching: find.byType(GestureDetector)).at(1);
    await tester.longPressAt(tester.getCenter(tile));
    await settleReal(tester, rounds: 9);
    expect(sheet, findsOneWidget);
    expect(strip, findsOneWidget, reason: 'three layers: the mini-stack shows');
  }

  testWidgets('the mini-stack stays in place while the layer sheet scrolls', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    await settleReal(tester, rounds: 10);
    await openSheet(tester, locale);
    expect(edge, findsOneWidget, reason: 'a line marks the pinned bar');

    final at = tester.getRect(strip);
    // Arrange has an Up of its own, above Merge's.
    final mergeUp = find.descendant(of: sheet, matching: find.text(l.sheetMergeUp)).last;
    final header = find.descendant(of: sheet, matching: find.text(l.layerOfCount(1, 3)));
    final headerTop = tester.getTopLeft(header).dy;

    await tester.drag(body, const Offset(0, -260));
    await settleReal(tester, rounds: 6);
    expect(tester.getTopLeft(header).dy, lessThan(headerTop - 100), reason: 'the controls scrolled');
    expect(tester.getRect(strip), at, reason: 'the mini-stack did not move');
    // Nothing of the controls shows above the line: they pass under the bar, not over it.
    expect(tester.getRect(body).top, greaterThanOrEqualTo(at.bottom));

    // Merge, with the stack in view: three tiles become two, and the sheet did not scroll back.
    final offset = tester.state<ScrollableState>(find.descendant(of: body, matching: find.byType(Scrollable)).first)
        .position
        .pixels;
    expect(offset, greaterThan(100));
    await tester.tap(mergeUp);
    await settleReal(tester, rounds: 9);
    expect(sheet, findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(l.layerOfCount(1, 2))), findsOneWidget);
    expect(tester.getRect(strip), at);
    // The last merge leaves one layer: the bar goes, and the scroll view keeps its place.
    await tester.tap(mergeUp);
    await settleReal(tester, rounds: 9);
    expect(sheet, findsOneWidget);
    expect(strip, findsNothing);
    expect(edge, findsNothing);
    expect(
        tester.state<ScrollableState>(find.descendant(of: body, matching: find.byType(Scrollable)).first)
            .position
            .pixels,
        greaterThan(0),
        reason: 'the scroll view was kept, not rebuilt at the top');

    Navigator.of(tester.element(sheet)).pop();
    await settleReal(tester, rounds: 12);
    await closeEditor(tester);
  });

  testWidgets('on a short sheet the mini-stack scrolls with the controls', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale, size: const Size(800, 360));
    await settleReal(tester, rounds: 10);
    await openSheet(tester, locale);
    expect(edge, findsNothing, reason: 'too short to pin');

    final top = tester.getRect(strip).top;
    await tester.drag(body, const Offset(0, -80));
    await settleReal(tester, rounds: 6);
    expect(tester.getRect(strip).top, lessThan(top - 10), reason: 'the mini-stack scrolled with the rest');

    Navigator.of(tester.element(sheet)).pop();
    await settleReal(tester, rounds: 12);
    await closeEditor(tester);
  });
}
