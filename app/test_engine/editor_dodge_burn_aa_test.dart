// AA on Dodge and Burn on the REAL editor (ADR 0096, user request 2026-12-17): the shared AA
// chip sits in their options row, and one tool's AA is every tool's AA.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _row = find.byKey(const ValueKey('editor-options-row'));
Finder _inRow(Finder f) => find.descendant(of: _row, matching: f);
final _aa = _inRow(find.widgetWithText(FilterChip, 'AA'));

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('Dodge and Burn carry the shared AA chip, round brush only', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    for (final tool in ['Dodge', 'Burn']) {
      await _select(tester, tool);
      expect(_aa, findsOneWidget, reason: tool);
      await tester.tap(_inRow(find.byIcon(Icons.square)).first);
      await settleReal(tester, rounds: 2);
      expect(_aa, findsNothing, reason: '$tool: a Square brush stays hard');
      await tester.tap(_inRow(find.byIcon(Icons.circle)).first);
      await settleReal(tester, rounds: 2);
      expect(_aa, findsOneWidget, reason: tool);
    }

    expect(tester.widget<FilterChip>(_aa).selected, isFalse);
    await tester.ensureVisible(_aa);
    await tester.pump();
    await tester.tap(_aa);
    await settleReal(tester, rounds: 2);
    for (final tool in ['Dodge', 'Brush', 'Burn']) {
      await _select(tester, tool);
      expect(tester.widget<FilterChip>(_aa).selected, isTrue, reason: '$tool shares the switch');
    }
    await closeEditor(tester);
  });
}
