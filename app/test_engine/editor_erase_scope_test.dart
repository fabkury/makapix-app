// The Eraser's Frame · Layer scope toggle on the REAL editor (ADR 0043, user request
// 2026-11-28): it leads the tool-options row, opens on Layer, belongs to the Eraser alone, and
// keeps its choice for the session.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _scope = find.byKey(const ValueKey('erase-scope-toggle'));
final _buttons = find.descendant(of: _scope, matching: find.byType(ToggleButtons));

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

List<bool> _state(WidgetTester tester) => tester.widget<ToggleButtons>(_buttons).isSelected;

void main() {
  testWidgets('the Eraser offers Frame and Layer, Layer by default, first in its row', (tester) async {
    await pumpEditor(tester, const Locale('en'));

    await _select(tester, 'Brush');
    expect(_scope, findsNothing, reason: 'the scope belongs to the Eraser alone');

    await _select(tester, 'Eraser');
    expect(_scope, findsOneWidget);
    expect(find.descendant(of: _scope, matching: find.text('Frame')), findsOneWidget);
    expect(find.descendant(of: _scope, matching: find.text('Layer')), findsOneWidget);
    expect(_state(tester), [false, true], reason: 'Layer is the default');
    // It leads the row: left of the Size slider.
    final size = find.byType(Slider).first;
    expect(tester.getTopLeft(_scope).dx, lessThan(tester.getTopLeft(size).dx));

    await tester.tap(find.descendant(of: _scope, matching: find.text('Frame')));
    await settleReal(tester, rounds: 2);
    expect(_state(tester), [true, false]);

    // Session-only state: another tool and back keeps the choice.
    await _select(tester, 'Brush');
    await _select(tester, 'Eraser');
    expect(_state(tester), [true, false]);

    await closeEditor(tester);
  });

  testWidgets('the Eraser has an Intensity slider that opens on 255, the hard eraser', (tester) async {
    // ADR 0051 (user request 2026-12-01): a second slider on the Eraser's row, after Size.
    await pumpEditor(tester, const Locale('en'));

    await _select(tester, 'Eraser');
    expect(find.text('Intensity 255'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2), reason: 'Size and Intensity');
    final slider = find.byType(Slider).last;
    expect(tester.widget<Slider>(slider).value, 255);
    expect(tester.getTopLeft(find.byType(Slider).first).dx, lessThan(tester.getTopLeft(slider).dx));

    // It is the Eraser's own value: the Brush row has no Intensity at all.
    await _select(tester, 'Brush');
    expect(find.textContaining('Intensity'), findsNothing);

    await closeEditor(tester);
  });
}
