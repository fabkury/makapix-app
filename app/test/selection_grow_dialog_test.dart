// The Select tool's Expand / Contract dialog (user request 2026-12-03): a thickness field, a
// Round / Square / Diamond choice, and Cancel for an accidental tap. It opens on the values used
// last and clamps what it returns to 1..kSelectionGrowMax.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/dialogs/selection_grow_dialog.dart';

import 'l10n/l10n_test_support.dart';

/// Pumps a page with one button that opens the dialog and stores what it returned.
Future<List<SelectionGrow?>> _open(WidgetTester tester, Locale locale,
    {bool expand = true, int thickness = 1, String shape = 'Round'}) async {
  final results = <SelectionGrow?>[];
  await pumpLocalized(
    tester,
    locale,
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open'),
          onPressed: () async =>
              results.add(await showSelectionGrowDialog(context, expand: expand, thickness: thickness, shape: shape)),
          child: const SizedBox(width: 40, height: 40),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open')));
  await tester.pumpAndSettle();
  return results;
}

final _field = find.byKey(const ValueKey('sel-grow-thickness'));

void main() {
  testWidgets('Cancel returns nothing', (tester) async {
    final results = await _open(tester, const Locale('en'));
    expect(find.text('Expand selection'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(results, [null]);
    expect(find.text('Expand selection'), findsNothing);
  });

  testWidgets('opens on the last values and returns the typed thickness and tapped shape', (tester) async {
    final results = await _open(tester, const Locale('en'), expand: false, thickness: 5, shape: 'Square');
    expect(find.text('Contract selection'), findsOneWidget);
    expect(tester.widget<TextField>(_field).controller!.text, '5');
    expect(tester.widget<ToggleButtons>(find.byType(ToggleButtons)).isSelected, [false, true, false]);

    await tester.enterText(_field, '12');
    await tester.tap(find.text('Diamond'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Contract'));
    await tester.pumpAndSettle();
    expect(results, [(thickness: 12, shape: 'Diamond')]);
  });

  testWidgets('the thickness clamps to 1..64 and an unknown shape opens as Round', (tester) async {
    var results = await _open(tester, const Locale('en'), shape: 'Star');
    expect(tester.widget<ToggleButtons>(find.byType(ToggleButtons)).isSelected, [true, false, false]);
    await tester.enterText(_field, '999');
    await tester.tap(find.widgetWithText(FilledButton, 'Expand'));
    await tester.pumpAndSettle();
    expect(results, [(thickness: kSelectionGrowMax, shape: 'Round')]);

    results = await _open(tester, const Locale('en'));
    await tester.enterText(_field, '');
    await tester.testTextInput.receiveAction(TextInputAction.done); // the keyboard's Done confirms too
    await tester.pumpAndSettle();
    expect(results, [(thickness: 1, shape: 'Round')]);

    results = await _open(tester, const Locale('en'));
    await tester.enterText(_field, '0');
    await tester.tap(find.widgetWithText(FilledButton, 'Expand'));
    await tester.pumpAndSettle();
    expect(results, [(thickness: 1, shape: 'Round')]);
  });

  testWidgets('fits a small phone in every language', (tester) async {
    for (final locale in allLocales) {
      for (final expand in [true, false]) {
        await _open(tester, locale, expand: expand, thickness: 64);
        expect(tester.takeException(), isNull, reason: '$locale expand=$expand');
        expect(find.byType(ToggleButtons), findsOneWidget);
        await tester.tap(find.byType(TextButton).last); // Cancel
        await tester.pumpAndSettle();
      }
    }
  });
}
