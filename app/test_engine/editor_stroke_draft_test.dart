// The Draft chip of the single-coat tools on the REAL editor (ADR 0046, user request
// 2026-11-29): it ends the tool-options row of Brush, Airbrush, Eraser, Dodge, Burn and Blur, is off
// by default, and while it is on, strokes collect in a Stroke Draft that the commit pill lands
// as one step. Undo takes back the Draft's latest stroke.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _chip = find.byKey(const ValueKey('stroke-draft-chip'));
final _commit = find.byTooltip('Commit');
final _cancel = find.byTooltip('Cancel');

/// A point well inside the canvas area of the 412 × 915 portrait layout.
const _onCanvas = Offset(206, 300);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _stroke(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  await tester.pump(const Duration(milliseconds: 30));
  await g.moveBy(by);
  await tester.pump(const Duration(milliseconds: 30));
  await g.up();
  await settleReal(tester, rounds: 3);
}

bool _enabled(WidgetTester tester, String dsl) => tester.widget<ToolTile>(_tile(dsl).first).enabled;

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('the Draft chip ends the row of the single-coat tools, off by default', (tester) async {
    // Blur ships hidden (ADR 0047); show every tool for this walk.
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>[],
      'tool_hidden_arrived_v1': <String>['Blur'],
    });

    for (final tool in ['Brush', 'Airbrush', 'Eraser', 'Dodge', 'Burn', 'Blur']) {
      await _select(tester, tool);
      expect(_chip, findsOneWidget, reason: tool);
      expect(tester.widget<FilterChip>(_chip).selected, isFalse, reason: '$tool: off by default');
      // Last in the row: nothing of the row sits to its right.
      final row = find.ancestor(of: _chip, matching: find.byType(Row)).first;
      final right = tester.getTopRight(_chip).dx;
      for (final other in find.descendant(of: row, matching: find.byType(FilterChip)).evaluate()) {
        expect(tester.getTopRight(find.byWidget(other.widget)).dx, lessThanOrEqualTo(right), reason: tool);
      }
    }
    await _select(tester, 'Pencil');
    expect(_chip, findsNothing, reason: 'the Pencil writes directly, it has no coat');

    await closeEditor(tester);
  });

  testWidgets('with Draft on, strokes wait for the commit pill and Undo takes one back', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Brush');
    await tester.ensureVisible(_chip);
    await tester.pump();
    await tester.tap(_chip);
    await settleReal(tester, rounds: 2);
    expect(tester.widget<FilterChip>(_chip).selected, isTrue);
    expect(_commit, findsNothing, reason: 'no Draft before the first stroke');

    // The editor accepts no canvas input until its drawing is restored (ADR 0014): retry the
    // first stroke until the Draft opens.
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _stroke(tester, _onCanvas, const Offset(40, 10));
    }
    expect(_commit, findsOneWidget, reason: 'the first stroke opens a Draft');
    expect(_cancel, findsOneWidget);
    expect(_enabled(tester, 'Undo'), isTrue, reason: 'Undo reaches into the Draft');
    expect(_enabled(tester, 'Redo'), isFalse, reason: 'no Redo inside a Draft');

    await _stroke(tester, _onCanvas + const Offset(0, 40), const Offset(40, -60));
    expect(_commit, findsOneWidget);

    // Undo peels one stroke; the Draft is still open. A second Undo closes it.
    await tester.tap(_tile('Undo').first);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsOneWidget, reason: 'one stroke left in the Draft');
    await tester.tap(_tile('Undo').first);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing, reason: 'the last stroke took the Draft with it');

    // Two more strokes, committed by the pill as one step.
    await _stroke(tester, _onCanvas, const Offset(40, 10));
    await _stroke(tester, _onCanvas + const Offset(0, 40), const Offset(40, -60));
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing);
    expect(_enabled(tester, 'Undo'), isTrue, reason: 'the committed Draft is an undo step');

    // A Draft dies with its tool (ADR 0011).
    await _stroke(tester, _onCanvas, const Offset(30, 30));
    expect(_commit, findsOneWidget);
    await _select(tester, 'Pencil');
    expect(_commit, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    expect(actions.where((l) => l.contains('StrokeDraftCommit()')), hasLength(1));
    expect(actions.where((l) => l.contains('StrokeDraftUndo()')), hasLength(2));
    expect(actions.where((l) => l.contains('StrokeDraftCancel()')), hasLength(1));
  });

  testWidgets('the Airbrush modes are locked while a Stroke Draft is open', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Airbrush');
    final modes = find.ancestor(of: find.text('Mist'), matching: find.byType(ToggleButtons));
    expect(tester.widget<ToggleButtons>(modes).onPressed, isNotNull);
    await tester.ensureVisible(_chip);
    await tester.pump();
    await tester.tap(_chip);
    await settleReal(tester, rounds: 2);
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _stroke(tester, _onCanvas, const Offset(40, 10));
    }
    expect(_commit, findsOneWidget);
    expect(tester.widget<ToggleButtons>(modes).onPressed, isNull, reason: 'one coat cannot mix modes');

    // Turning the chip off commits the open Draft and frees the modes.
    await tester.ensureVisible(_chip);
    await tester.pump();
    await tester.tap(_chip);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing);
    expect(tester.widget<ToggleButtons>(modes).onPressed, isNotNull);
    expect(_enabled(tester, 'Undo'), isTrue, reason: 'the Draft was committed, not dropped');

    await closeEditor(tester);
  });
}
