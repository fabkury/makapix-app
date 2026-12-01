// The Blur tool on the REAL editor (ADR 0047, user request 2026-11-29): a single-coat brush
// that softens existing pixels. It ships hidden from the row-3 grid, on fresh installs and on
// installs that already saved their own hidden set; once shown, its options row carries Size,
// Shape, Intensity, the AA chip, Mirror and the Draft chip, led by the whole-layer button.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _row = find.byKey(const ValueKey('editor-options-row'));
final _draftChip = find.byKey(const ValueKey('stroke-draft-chip'));
final _blurLayer = find.byKey(const ValueKey('blur-layer-button'));
final _commit = find.byTooltip('Commit');
Finder _inRow(Finder f) => find.descendant(of: _row, matching: f);

/// Blur shown in the grid: the install has been through its hide-on-arrival already.
const _shown = <String, Object>{
  'tool_hidden_v1': <String>[],
  'tool_hidden_arrived_v1': <String>['Blur'],
};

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

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('Blur is hidden from the grid on a fresh install', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_tile('Brush'), findsWidgets);
    expect(_tile('Blur'), findsNothing);
    await closeEditor(tester);
  });

  testWidgets('Blur arrives hidden on an install with its own saved hidden set, once', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>['SelectLayer'],
    });
    expect(_tile('Outline'), findsWidgets, reason: 'the saved set is otherwise respected');
    expect(_tile('Blur'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('tool_hidden_v1'), unorderedEquals(['SelectLayer', 'Blur', 'Hand', 'Echo']));
    expect(prefs.getStringList('tool_hidden_arrived_v1'), unorderedEquals(['Blur', 'Hand', 'Echo']));
    await closeEditor(tester);

    // The user showed it afterwards: the next launch leaves that choice alone.
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>['SelectLayer'],
      'tool_hidden_arrived_v1': <String>['Blur'],
    });
    expect(_tile('Blur'), findsWidgets);
    await closeEditor(tester);
  });

  testWidgets('the Blur row has Size, Shape, Intensity, AA and Draft; strokes join a Draft', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Blur');

    expect(_inRow(find.textContaining('Size')), findsWidgets);
    expect(_inRow(find.textContaining('Intensity')), findsWidgets);
    expect(_inRow(find.widgetWithText(FilterChip, 'AA')), findsOneWidget);
    expect(_draftChip, findsOneWidget);
    // The whole-layer button leads the row.
    expect(_blurLayer, findsOneWidget);
    expect(find.byTooltip('Blur the whole layer'), findsOneWidget);
    expect(tester.getTopLeft(_blurLayer).dx,
        lessThan(tester.getTopLeft(_inRow(find.textContaining('Size')).first).dx));

    // AA belongs to the round brush: the chip leaves with Square, as on Brush and Eraser.
    await tester.tap(_inRow(find.byIcon(Icons.square)).first);
    await settleReal(tester, rounds: 2);
    expect(_inRow(find.widgetWithText(FilterChip, 'AA')), findsNothing);
    await tester.tap(_inRow(find.byIcon(Icons.circle)).first);
    await settleReal(tester, rounds: 2);
    expect(_inRow(find.widgetWithText(FilterChip, 'AA')), findsOneWidget);

    await tester.ensureVisible(_draftChip);
    await tester.pump();
    await tester.tap(_draftChip);
    await settleReal(tester, rounds: 2);
    // The editor accepts no canvas input until its drawing is restored (ADR 0014).
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _stroke(tester, _onCanvas, const Offset(40, 10));
    }
    expect(_commit, findsOneWidget, reason: 'a Blur stroke opens a Stroke Draft');
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing);

    // The whole-layer button joins a Draft like a stroke; with Draft off it applies at once.
    await tester.ensureVisible(_blurLayer);
    await tester.pump();
    await tester.tap(_blurLayer);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsOneWidget, reason: 'with Draft on, the whole-layer blur opens a Draft');
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);
    await tester.ensureVisible(_draftChip);
    await tester.pump();
    await tester.tap(_draftChip);
    await settleReal(tester, rounds: 2);
    await tester.ensureVisible(_blurLayer);
    await tester.pump();
    await tester.tap(_blurLayer);
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing, reason: 'with Draft off there is nothing to commit');

    await closeEditor(tester);
    final actions = _journalActions(dir).join('\n');
    expect(actions, contains('SelectTool(Blur)'));
    expect(actions, contains('StrokeDraftCommit()'));
    expect('BlurLayer()'.allMatches(actions).length, 2);
  });
}
