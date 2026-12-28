// Select tool, Oval mode, on the REAL editor: the Draft's cyan ants trace the very pixels that
// Commit selects. The Draft is the shell's (nothing reaches the engine before Commit), so its
// oval is a twin of the engine's (oval_select.dart). From ADR 0102 (2026-12-26) until 2026-12-28
// the twin kept the engine's older rule, and the preview was a pixel smaller all round than the
// selection it promised.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _draftAnts =>
    find.byWidgetPredicate((w) => w is CustomPaint && w.painter is SelectionDraftPainter);
Finder get _ants => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is OutlinePainter);
final _commit = find.byIcon(Icons.check);

Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 4; i++) {
    await g.moveTo(from + by * (i / 4));
    await tester.pump();
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

/// The outline as a set of unit edges, whatever order they were listed in.
Set<String> _edges(List<List<int>> edges) => {for (final e in edges) '${e[0]},${e[1]} ${e[2]},${e[3]}'};

void main() {
  testWidgets('Select Oval: the Draft ants trace the selection Commit makes', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      'editor.toolSettings_v1': jsonEncode({'selShapeKind': 'Ellipse'}),
    });
    await tester.ensureVisible(_tile('SelectShape').first);
    await tester.pump();
    await tester.tap(_tile('SelectShape').first);
    await settleReal(tester, rounds: 2);

    final c = tester.getCenter(_canvas);
    // Round and long, wide and tall, small: boxes of even and odd sides among them.
    const drags = [Offset(80, 60), Offset(37, 37), Offset(91, 23), Offset(20, 70), Offset(13, 13), Offset(48, 49)];
    final sizes = <int>{};
    for (final (i, by) in drags.indexed) {
      final from = c - by / 2;
      if (i == 0) {
        // No canvas input is taken until the drawing is restored (ADR 0014): retry the first drag.
        for (var n = 0; n < 40 && _commit.evaluate().isEmpty; n++) {
          await _drag(tester, from, by);
        }
      } else {
        await _drag(tester, from, by);
      }
      expect(_commit, findsOneWidget, reason: 'drag $by opens a Draft');
      final draft = _edges((tester.widget<CustomPaint>(_draftAnts.first).painter! as SelectionDraftPainter).edges);
      expect(draft, isNotEmpty);
      sizes.add(draft.length);

      await tester.tap(_commit);
      await settleReal(tester, rounds: 2);
      final selected = _edges((tester.widget<CustomPaint>(_ants.first).painter! as OutlinePainter).edges);
      expect(selected, draft, reason: 'drag $by: the preview is the selection');
    }
    expect(sizes.length, greaterThan(3), reason: 'the drags made ovals of several sizes');
    await closeEditor(tester);
  });
}
