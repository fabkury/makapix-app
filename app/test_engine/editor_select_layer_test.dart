// "Select layer pixels" on the REAL editor (ADR 0081): the former row-3 Select Layer tool is one
// compact button on Select by color's row-1. It selects the active layer's pixels more opaque
// than the row's Threshold, combined by the row's mode.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/help_topics.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _row = find.byKey(const ValueKey('editor-options-row'));
final _button = find.byKey(const ValueKey('select-layer-button'));

Future<void> _tapInRow(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settleReal(tester, rounds: 2);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('the row-1 button selects the layer pixels with the row Threshold and mode', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    expect(_tile('SelectLayer'), findsNothing, reason: 'the row-3 tile is gone');
    expect(_button, findsNothing, reason: 'only Select by color carries the button');

    await _tapInRow(tester, _tile('SelectByColor'));
    expect(find.descendant(of: _row, matching: _button), findsOneWidget);
    await _tapInRow(tester, _button);
    // Every tap shows the button's control tip in the help band (user decision 2026-12-08).
    final rich = find.descendant(of: find.byKey(const ValueKey('editor-help-band')), matching: find.byType(RichText));
    expect((rich.evaluate().last.widget as RichText).text.toPlainText(),
        helpTopicTooltip(l10nFor(const Locale('en')), HelpTopic.selectLayer));

    // The row's mode decides how it combines with the selection.
    await _tapInRow(tester, find.descendant(of: _row, matching: find.text('Add')));
    await _tapInRow(tester, _button);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    expect(actions.any((l) => l.contains('SetAlphaCutoff(0)')), isTrue);
    expect(actions.any((l) => l.contains('SelectByAlpha(Replace)')), isTrue);
    expect(actions.any((l) => l.contains('SelectByAlpha(Add)')), isTrue);
    expect(actions.any((l) => l.contains('SelectTool(SelectLayer)')), isFalse);
  });
}
