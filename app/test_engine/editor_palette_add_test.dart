// Adding the current color to the palette from the editor's palette row, on the REAL editor
// (user report 2026-12-06: with a full strip there was no empty area left to long-press).
// A pinned Add button sits beside the Palettes button, off while the palette already holds
// the primary color; a long-press on the primary swatch opens the same "Add current color"
// sheet as the empty area does.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';

import 'editor_harness.dart';

final _add = find.byKey(const ValueKey('palette-add-current'));
final _primary = find.byKey(const ValueKey('palette-primary-swatch'));

/// The palette swatches of the row: those inside its scrolling strip.
Finder _swatches() => find.descendant(
    of: find.byKey(const ValueKey('palette-strip')), matching: find.byType(AlphaSwatch), skipOffstage: false);

/// Lets a sheet's or dialog's open or close animation run out.
Future<void> _settleRoute(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('the Add button and the primary swatch add the current color', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_add, findsOneWidget);

    // The palette arrives with the restored drawing, a moment after the first frame.
    for (var i = 0; i < 40 && _swatches().evaluate().length < 2; i++) {
      await settleReal(tester, rounds: 1);
    }
    final n = _swatches().evaluate().length;
    expect(n, greaterThan(1));

    // Take the second palette color as the primary (a new drawing starts on the first): the
    // palette holds it, so Add is off. The editor takes no input until its drawing is
    // restored, so the tap is retried.
    final second = tester.widget<AlphaSwatch>(_swatches().at(1)).color.toARGB32();
    int primary() =>
        tester.widget<AlphaSwatch>(find.descendant(of: _primary, matching: find.byType(AlphaSwatch))).color.toARGB32();
    for (var i = 0; i < 40 && primary() != second; i++) {
      await tester.tap(_swatches().at(1));
      await settleReal(tester, rounds: 2);
    }
    expect(primary(), second);
    expect(tester.widget<InkResponse>(_add).onTap, isNull);

    // Remove that swatch: the primary is now a color the palette lacks, so Add is on.
    await tester.longPress(_swatches().at(1));
    await _settleRoute(tester);
    await tester.ensureVisible(find.text('Remove'));
    await tester.pump();
    await tester.tap(find.text('Remove'));
    await _settleRoute(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await _settleRoute(tester);
    expect(_swatches().evaluate().length, n - 1);
    expect(tester.widget<InkResponse>(_add).onTap, isNotNull);

    // One tap puts it back, and Add goes off again.
    await tester.tap(_add);
    await _settleRoute(tester);
    expect(_swatches().evaluate().length, n);
    expect(tester.widget<InkResponse>(_add).onTap, isNull);

    // A long-press on the primary swatch opens the sheet, which adds a duplicate on purpose.
    await tester.longPress(_primary);
    await _settleRoute(tester);
    expect(find.text('Add current color'), findsOneWidget);
    await tester.tap(find.text('Add current color'));
    await _settleRoute(tester);
    expect(_swatches().evaluate().length, n + 1);

    await closeEditor(tester);
  });
}
