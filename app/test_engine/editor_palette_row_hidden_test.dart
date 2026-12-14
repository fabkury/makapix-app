// The palette row can be hidden (ADR 0090, asked for by Monster), on the REAL editor: row-2
// goes away, the primary swatch is pinned at the left of row-1, and a tap on it opens the
// Swatches sheet, which closes as soon as a color is taken.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';

import 'editor_harness.dart';

final _row = find.byKey(const ValueKey('palette-strip'));
final _rowPrimary = find.byKey(const ValueKey('palette-primary-swatch'));
final _pinned = find.byKey(const ValueKey('options-primary-swatch'));
final _sheet = find.byKey(const ValueKey('swatches-sheet-strip'));

Finder _sheetSwatches() =>
    find.descendant(of: _sheet, matching: find.byType(AlphaSwatch), skipOffstage: false);

int _primary(WidgetTester tester) =>
    tester.widget<AlphaSwatch>(find.descendant(of: _pinned, matching: find.byType(AlphaSwatch))).color.toARGB32();

/// Lets a sheet's or dialog's open or close animation run out.
Future<void> _settleRoute(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('shown by default: row-2 is there and row-1 has no swatch', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_row, findsOneWidget);
    expect(_rowPrimary, findsOneWidget);
    expect(_pinned, findsNothing);
    await closeEditor(tester);
  });

  testWidgets('hidden: the pinned swatch opens the Swatches sheet, a tap takes a color and closes it',
      (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {'editor_palette_row_hidden_v1': true});
    // The preference is read a moment after the first frame.
    for (var i = 0; i < 40 && _pinned.evaluate().isEmpty; i++) {
      await settleReal(tester, rounds: 1);
    }
    expect(_pinned, findsOneWidget);
    expect(_row, findsNothing);
    expect(_rowPrimary, findsNothing);

    // The pinned swatch is a square as tall as row-1, at the row's left edge.
    final row = tester.getRect(find.byKey(const ValueKey('editor-options-row')));
    final sw = tester.getRect(_pinned);
    expect(sw.height, row.height);
    expect(sw.width, sw.height);
    expect(sw.left, row.left);

    // The palette arrives with the restored drawing, and the editor takes no input before
    // that, so opening the sheet is retried.
    for (var i = 0; i < 40 && _sheetSwatches().evaluate().length < 2; i++) {
      // The sheet's header is there even while the palette is still empty.
      if (find.byKey(const ValueKey('swatches-edit-color')).evaluate().isEmpty) await tester.tap(_pinned);
      await _settleRoute(tester);
    }
    final n = _sheetSwatches().evaluate().length;
    expect(n, greaterThan(1));

    // A new drawing starts on the first color. Take the second: the sheet closes by itself.
    final second = tester.widget<AlphaSwatch>(_sheetSwatches().at(1)).color.toARGB32();
    expect(_primary(tester), isNot(second));
    await tester.tap(_sheetSwatches().at(1));
    await _settleRoute(tester);
    expect(_sheet, findsNothing);
    expect(_primary(tester), second);

    // The sheet stays open under a swatch's menu and follows a removal.
    await tester.tap(_pinned);
    await _settleRoute(tester);
    await tester.longPress(_sheetSwatches().at(1));
    await _settleRoute(tester);
    await tester.ensureVisible(find.text('Remove'));
    await tester.pump();
    await tester.tap(find.text('Remove'));
    await _settleRoute(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await _settleRoute(tester);
    expect(_sheet, findsOneWidget);
    expect(_sheetSwatches().evaluate().length, n - 1);

    // The primary is now a color the palette lacks: the sheet's Add puts it back, and the
    // sheet stays open for it.
    final add = find.byKey(const ValueKey('swatches-add-current'));
    expect(tester.widget<IconButton>(add).onPressed, isNotNull);
    await tester.tap(add);
    await _settleRoute(tester);
    expect(_sheet, findsOneWidget);
    expect(_sheetSwatches().evaluate().length, n);
    expect(tester.widget<IconButton>(add).onPressed, isNull);

    // "Edit color" leaves the sheet for the color picker page.
    await tester.tap(find.byKey(const ValueKey('swatches-edit-color')));
    await _settleRoute(tester);
    expect(_sheet, findsNothing);
    expect(find.byKey(const ValueKey('swatches-edit-color')), findsNothing);

    await closeEditor(tester);
  });
}
