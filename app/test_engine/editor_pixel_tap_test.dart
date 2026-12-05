// Pixel tap on the REAL editor (ADR 0067, user request 2026-12-05): a symbol chip near the end
// of the tool-options row of Pencil, Brush, Eraser, Dodge, Burn and Blur, off by default. While
// it is on, a tap on the canvas is a size-1 stroke and a drag is the plain stroke it always was.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _chip = find.byKey(const ValueKey('pixel-tap-chip'));
final _draftChip = find.byKey(const ValueKey('stroke-draft-chip'));

/// A point well inside the canvas area of the 412 × 915 portrait layout.
const _onCanvas = Offset(206, 300);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _tapCanvas(WidgetTester tester, Offset at) async {
  final g = await tester.startGesture(at);
  await tester.pump(const Duration(milliseconds: 30));
  await g.moveBy(const Offset(3, 2)); // a fingertip rolls a little; still a tap
  await tester.pump(const Duration(milliseconds: 30));
  await g.up();
  await settleReal(tester, rounds: 3);
}

Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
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
  testWidgets('the chip is on the six sized stamp tools, off by default, before Draft', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>[],
      'tool_hidden_arrived_v1': <String>['Blur'],
    });
    for (final tool in ['Pencil', 'Brush', 'Eraser', 'Dodge', 'Burn', 'Blur']) {
      await _select(tester, tool);
      expect(_chip, findsOneWidget, reason: tool);
      expect(tester.widget<FilterChip>(_chip).selected, isFalse, reason: '$tool: off by default');
      if (tool != 'Pencil') {
        expect(tester.getTopRight(_chip).dx, lessThanOrEqualTo(tester.getTopLeft(_draftChip).dx), reason: tool);
      }
    }
    for (final tool in ['Airbrush', 'Bucket', 'Line']) {
      await _select(tester, tool);
      expect(_chip, findsNothing, reason: tool);
    }
    await closeEditor(tester);
  });

  testWidgets('a tap is a size-1 stroke, a drag is the plain stroke', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Brush');
    // The editor accepts no canvas input until its drawing is restored (ADR 0014): draw
    // until a stroke lands. Chip off: these are plain strokes.
    for (var i = 0; i < 40 && !_enabled(tester, 'Undo'); i++) {
      await _drag(tester, _onCanvas, const Offset(40, 10));
    }
    expect(_enabled(tester, 'Undo'), isTrue);
    // The Brush opens at Size 1, where the chip changes nothing; the Eraser opens at 6.
    await _select(tester, 'Eraser');

    await tester.ensureVisible(_chip);
    await tester.pump();
    await tester.tap(_chip);
    await settleReal(tester, rounds: 2);
    expect(tester.widget<FilterChip>(_chip).selected, isTrue);

    await _tapCanvas(tester, _onCanvas + const Offset(0, 80));
    await _drag(tester, _onCanvas + const Offset(0, 120), const Offset(60, 20));
    await closeEditor(tester);

    final actions = _journalActions(dir);
    bool tapSize(String l) => l.contains('SetBrushSize(1)') && !l.contains('SetBrushShape');
    final afterChip = actions.sublist(actions.lastIndexWhere(tapSize));
    // The tap: size 1, down, up, size back. No move in between.
    expect(afterChip[0], contains('SetBrushSize(1)'));
    expect(afterChip[1], contains('PointerDown('));
    expect(afterChip[2], contains('PointerUp()'));
    expect(afterChip[3], contains('SetBrushSize('));
    expect(afterChip[3], isNot(contains('SetBrushSize(1)')));
    // The drag: the provisional pixel never reached the Journal.
    expect(afterChip[4], contains('PointerDown('));
    expect(afterChip[5], contains('PointerMove('));
    expect(actions.where(tapSize), hasLength(1));
    expect(actions.where((l) => l.contains('CancelStroke()')), isEmpty);
  });

  testWidgets('the chip is remembered across editor opens', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {'editor.pixelTap_v1': true});
    await _select(tester, 'Brush');
    expect(tester.widget<FilterChip>(_chip).selected, isTrue);
    await closeEditor(tester);
  });
}
