// The canvas limits of ADR 0092 in the REAL editor's New, Resize and Scale dialogs: up to 4096 on a
// side and 4 megapixels in all. Over the area a dialog says what would fit, keeps the numbers as
// typed, and holds its button; past 512 it says how much room is left.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

/// Lets a dialog's or menu's animation run out (the harness settles in real time only).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 2);
}

Future<void> _openFromMenu(WidgetTester tester, String menu, String item) async {
  await tester.tap(find.byIcon(Icons.menu).first);
  await _settle(tester);
  await tester.tap(find.text(menu).last);
  await _settle(tester);
  await tester.tap(find.text(item).last);
  await _settle(tester);
}

Finder _inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
bool _confirmEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_inDialog(find.byType(FilledButton))).onPressed != null;

/// Types [value] through the number beside the [side]th slider.
Future<void> _typeSide(WidgetTester tester, int side, int value, String ok) async {
  await tester.tap(_inDialog(find.byType(FittedBox)).at(side));
  await _settle(tester);
  await tester.enterText(find.byType(TextField).last, '$value');
  await tester.tap(find.text(ok).last);
  await _settle(tester);
}

void main() {
  testWidgets('New, Resize and Scale keep to the limits and say why', (tester) async {
    final l = l10nFor(const Locale('en'));
    await pumpEditor(tester, const Locale('en'));

    await _openFromMenu(tester, l.menuFile, l.fileNew);
    final fields = _inDialog(find.byType(TextField)); // name, width, height
    await tester.enterText(fields.at(1), '4096');
    await tester.enterText(fields.at(2), '1025');
    await tester.pump();
    expect(find.text(l.canvasOverArea(1024)), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, '1025', reason: 'kept as typed');
    await tester.enterText(fields.at(2), '1024');
    await tester.pump();
    expect(find.text(l.canvasLayerRoom(19)), findsOneWidget);
    expect(_confirmEnabled(tester), isTrue);
    await tester.enterText(fields.at(1), '600');
    await tester.enterText(fields.at(2), '300');
    await tester.pump();
    await tester.tap(_inDialog(find.byType(FilledButton)));
    await _settle(tester);

    await _openFromMenu(tester, l.menuCanvas, l.canvasResize);
    expect(_inDialog(find.text('600')), findsOneWidget);
    await _typeSide(tester, 0, 2048, l.commonOk);
    await _typeSide(tester, 1, 3000, l.commonOk);
    expect(find.text(l.canvasOverArea(2048)), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
    await tester.tap(_inDialog(find.text(l.commonCancel)));
    await _settle(tester);

    await _openFromMenu(tester, l.menuCanvas, l.canvasScale);
    await _typeSide(tester, 0, 4000, l.commonOk);
    expect(_inDialog(find.text('2000')), findsOneWidget, reason: 'the proportions are locked');
    expect(find.text(l.canvasOverAreaLocked(2896, 1448)), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
    await tester.tap(_inDialog(find.text(l.commonCancel)));
    await _settle(tester);
    await closeEditor(tester);
  });

  for (final locale in allLocales) {
    testWidgets('the messages fit a small phone — $locale', (tester) async {
      final l = l10nFor(locale);
      await pumpEditor(tester, locale, size: const Size(320, 568));
      await _openFromMenu(tester, l.menuCanvas, l.canvasResize);
      await _typeSide(tester, 0, 4096, l.commonOk);
      await _typeSide(tester, 1, 1024, l.commonOk);
      expect(find.text(l.canvasLayerRoom(19)), findsOneWidget);
      await _typeSide(tester, 1, 4096, l.commonOk);
      expect(find.text(l.canvasOverArea(1024)), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(_inDialog(find.text(l.commonCancel)));
      await _settle(tester);
      await closeEditor(tester);
    });
  }
}
