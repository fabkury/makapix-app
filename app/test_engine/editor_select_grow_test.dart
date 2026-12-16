// The Select tool's Expand / Contract buttons on the REAL editor (user request 2026-12-03):
// two row-1 buttons, grayed out until a selection exists; each opens a small dialog for the
// thickness and shape, with Cancel for an accidental tap. The dialog remembers its last values
// for the session, shared by both buttons.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _row = find.byKey(const ValueKey('editor-options-row'));
Finder _inRow(Finder f) => find.descendant(of: _row, matching: f);
Finder _btn(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(ElevatedButton));
final _field = find.byKey(const ValueKey('sel-grow-thickness'));

Future<void> _tapInRow(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settleReal(tester, rounds: 2);
}

/// Lets a dialog's open or close animation run out (the harness settles in real time only).
Future<void> _settleDialog(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 2);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('Expand and Contract open a dialog and grow or shrink the selection', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    await _tapInRow(tester, _tile('SelectShape'));

    // No selection yet: both buttons are there, grayed out.
    expect(_btn('sel-expand'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(_btn('sel-expand')).onPressed, isNull);
    expect(tester.widget<ElevatedButton>(_btn('sel-contract')).onPressed, isNull);

    await _tapInRow(tester, _inRow(find.widgetWithText(ElevatedButton, 'All')));
    expect(tester.widget<ElevatedButton>(_btn('sel-expand')).onPressed, isNotNull);
    expect(tester.widget<ElevatedButton>(_btn('sel-contract')).onPressed, isNotNull);

    // An accidental tap: Cancel leaves everything as it was.
    await _tapInRow(tester, _btn('sel-expand'));
    await _settleDialog(tester);
    expect(find.text('Expand selection'), findsOneWidget);
    expect(tester.widget<TextField>(_field).controller!.text, '1');
    await tester.tap(find.text('Cancel'));
    await _settleDialog(tester);
    expect(find.text('Expand selection'), findsNothing);

    await _tapInRow(tester, _btn('sel-expand'));
    await _settleDialog(tester);
    await tester.enterText(_field, '3');
    await tester.tap(find.text('Square'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Expand'));
    await _settleDialog(tester);
    expect(find.text('Expand selection'), findsNothing);

    // Contract opens on what Expand used last.
    await _tapInRow(tester, _btn('sel-contract'));
    await _settleDialog(tester);
    expect(find.text('Contract selection'), findsOneWidget);
    expect(tester.widget<TextField>(_field).controller!.text, '3');
    expect(tester.widget<ToggleButtons>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(ToggleButtons))).isSelected,
        [false, true, false]);
    await tester.enterText(_field, '2');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Round')));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Contract'));
    await _settleDialog(tester);

    await closeEditor(tester);
    // The last lines follow the final save, a few steps after the editor is gone.
    for (var i = 0; i < 25 && !_journalActions(dir).any((l) => l.contains('ContractSelection(')); i++) {
      await settleReal(tester, rounds: 1);
    }
    final actions = _journalActions(dir);
    expect(actions.where((l) => l.contains('ExpandSelection(')).length, 1, reason: 'the cancelled dialog sent nothing');
    expect(actions.any((l) => l.contains('ExpandSelection(3, Square)')), isTrue);
    expect(actions.any((l) => l.contains('ContractSelection(2, Round)')), isTrue);
  });

  testWidgets('the other select tools do not carry the buttons', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    for (final dsl in ['SelectByColor']) {
      await _tapInRow(tester, _tile(dsl));
      expect(find.byKey(const ValueKey('sel-expand')), findsNothing, reason: dsl);
      expect(find.byKey(const ValueKey('sel-contract')), findsNothing, reason: dsl);
    }
    await closeEditor(tester);
  });
}
