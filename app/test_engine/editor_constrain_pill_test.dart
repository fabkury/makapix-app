// The Constrain pill on the REAL editor (ADR 0050, user request 2026-12-01): the third canvas
// pill, top-left over the canvas. One button, one symbol, no text. A tap cycles Free, Straight,
// Diagonal, Isometric (ADR 0055); the mode holds positioning drags to fixed directions. It is input-space only: the
// engine and the journal see ordinary coordinates and no Constrain verb.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/keyboard/constrain.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
final _pill = find.byKey(const ValueKey('constrain-pill'));
Finder _mode(ConstrainMode m) => find.byKey(ValueKey('constrain-pill-${m.name}'));

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _tapPill(WidgetTester tester) async {
  await tester.tap(_pill);
  await tester.pump();
}

/// One finger from [from] by [by], in a few steps, then up.
Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 4; i++) {
    await g.moveTo(from + by * (i / 4));
    await tester.pump();
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

final _commit = find.byIcon(Icons.check);

/// The editor accepts no canvas input until its drawing is restored (ADR 0014): retry the
/// first Line drag until its Draft opens (the Commit pill shows).
Future<void> _firstLine(WidgetTester tester, Offset from, Offset by) async {
  for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
    await _drag(tester, from, by);
  }
  expect(_commit, findsOneWidget, reason: 'the drag opens a Line Draft');
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

/// The integer arguments of every `verb(...)` call in the journal, in order.
List<List<int>> _calls(Directory dir, String verb) => [
      for (final l in _journalActions(dir))
        for (final m in RegExp('$verb\\(([^)]*)\\)').allMatches(l))
          [for (final a in m.group(1)!.split(',')) int.parse(a.trim())],
    ];

void main() {
  testWidgets('the pill shows only while the next drag is one it constrains', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_pill, findsOneWidget, reason: 'a freehand stroke is held to a line too (ADR 0083)');
    await _select(tester, 'Bucket');
    expect(_pill, findsNothing, reason: 'a fill is a tap, not a drag');

    await _select(tester, 'Move');
    expect(_pill, findsOneWidget);
    // Top-left of the canvas area, clear of the Commit pill's bottom-left corner.
    final canvas = tester.getRect(_canvas);
    final pill = tester.getRect(_pill);
    expect(pill.left - canvas.left, closeTo(10, 0.5));
    expect(pill.top - canvas.top, closeTo(10, 0.5));
    // One button, a symbol and no text.
    expect(find.descendant(of: _pill, matching: find.byType(Text)), findsNothing);
    expect(find.descendant(of: _pill, matching: find.byType(InkWell)), findsOneWidget);

    await _select(tester, 'Line');
    expect(_pill, findsOneWidget, reason: 'the first drag of a Line is already a positioning drag');

    // Rectangle: corners are not constrained, so the pill waits for a Draft to move.
    await _select(tester, 'Shape');
    expect(_pill, findsNothing);
    final c = tester.getCenter(_canvas);
    await _drag(tester, c - const Offset(40, 40), const Offset(60, 50));
    expect(_pill, findsOneWidget);

    await _select(tester, 'Brush');
    expect(_pill, findsOneWidget, reason: 'the brushes are constrained since ADR 0083');
    await closeEditor(tester);
  });

  testWidgets('a tap cycles Free, Straight, Diagonal, Isometric; the mode is shared by the tools', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Move');
    double opacity() =>
        tester.widget<Opacity>(find.byKey(const ValueKey('constrain-pill-opacity'))).opacity;
    expect(_mode(ConstrainMode.free), findsOneWidget);
    expect(opacity(), 0.6, reason: 'on Free the pill recedes');
    await _tapPill(tester);
    expect(_mode(ConstrainMode.straight), findsOneWidget);
    expect(opacity(), 1.0);
    await _tapPill(tester);
    expect(_mode(ConstrainMode.diagonal), findsOneWidget);
    expect(opacity(), 1.0);

    await _select(tester, 'Line');
    expect(_mode(ConstrainMode.diagonal), findsOneWidget, reason: 'one mode for every tool');
    await _tapPill(tester);
    expect(_mode(ConstrainMode.isometric), findsOneWidget);
    expect(opacity(), 1.0);
    await _tapPill(tester);
    expect(_mode(ConstrainMode.free), findsOneWidget);
    await closeEditor(tester);

    // Session only: the editor always opens on Free.
    await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Move');
    expect(_mode(ConstrainMode.free), findsOneWidget);
    await closeEditor(tester);
  });

  testWidgets('Straight holds a Line endpoint level with the other one', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    await _tapPill(tester); // Straight
    await _firstLine(tester, c - const Offset(60, 20), const Offset(120, 35)); // mostly horizontal
    await closeEditor(tester);

    final last = _calls(dir, 'ShapeSet').last;
    expect(last[1], last[3], reason: 'a mostly horizontal Line is exactly horizontal ($last)');
    expect(last[0], isNot(last[2]));
    expect(_journalActions(dir).join(' '), isNot(contains('Constrain')),
        reason: 'input-space only: the journal never learns about the pill');
  });

  testWidgets('Diagonal holds a Line endpoint to a 45 degree diagonal', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    await _tapPill(tester);
    await _tapPill(tester); // Diagonal
    await _firstLine(tester, c - const Offset(50, 50), const Offset(90, 70)); // near the diagonal
    await closeEditor(tester);

    final last = _calls(dir, 'ShapeSet').last;
    expect((last[2] - last[0]).abs(), (last[3] - last[1]).abs(), reason: '$last');
    expect(last[2] - last[0], isNot(0));
  });

  testWidgets('Isometric holds a Line to even two-pixel steps (ADR 0055)', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    for (var i = 0; i < 3; i++) {
      await _tapPill(tester);
    }
    expect(_mode(ConstrainMode.isometric), findsOneWidget);
    await _firstLine(tester, c - const Offset(60, 30), const Offset(120, 50)); // near a 2:1 slope
    await closeEditor(tester);

    final last = _calls(dir, 'ShapeSet').last;
    final dx = (last[2] - last[0]).abs(), dy = (last[3] - last[1]).abs();
    expect(dy, greaterThan(0), reason: '$last');
    // Both endpoints are pixels of the line: 2n pixels across for n pixels down.
    expect(dx + 1, 2 * (dy + 1), reason: '$last');
  });

  testWidgets('Isometric holds a steep Line plumb', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    for (var i = 0; i < 3; i++) {
      await _tapPill(tester);
    }
    await _firstLine(tester, c - const Offset(10, 60), const Offset(20, 120));
    await closeEditor(tester);

    final last = _calls(dir, 'ShapeSet').last;
    expect(last[0], last[2], reason: '$last');
    expect(last[1], isNot(last[3]));
  });

  testWidgets('Free leaves a Line endpoint where the finger put it', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    await _firstLine(tester, c - const Offset(60, 20), const Offset(120, 35));
    await closeEditor(tester);

    final last = _calls(dir, 'ShapeSet').last;
    expect(last[1], isNot(last[3]));
    expect(last[0], isNot(last[2]));
  });

  // A committed Line across the canvas center: something for the Move tool to pick up.
  Future<Offset> lineToMove(WidgetTester tester) async {
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    await _firstLine(tester, c - const Offset(30, 0), const Offset(60, 0));
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);
    await _select(tester, 'Move');
    return c;
  }

  testWidgets('Straight: a Move drag never leaves its axis', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final c = await lineToMove(tester);
    await _tapPill(tester); // Straight
    await _drag(tester, c, const Offset(70, 25));
    await closeEditor(tester);

    final moves = _calls(dir, 'MoveDraftMove');
    expect(moves, isNotEmpty);
    expect(moves.fold<int>(0, (s, m) => s + m[0]), greaterThan(0));
    expect(moves.every((m) => m[1] == 0), isTrue, reason: '$moves');
  });

  testWidgets('Diagonal: a Move drag near 45 degrees moves as far down as right', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final c = await lineToMove(tester);
    await _tapPill(tester);
    await _tapPill(tester); // Diagonal
    await _drag(tester, c, const Offset(60, 50));
    await closeEditor(tester);

    final moves = _calls(dir, 'MoveDraftMove');
    final dx = moves.fold<int>(0, (s, m) => s + m[0]);
    final dy = moves.fold<int>(0, (s, m) => s + m[1]);
    expect(dx, greaterThan(0));
    expect(dx, dy, reason: '$moves');
  });

  testWidgets('Isometric: a Move drag travels two pixels across for each one down', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final c = await lineToMove(tester);
    for (var i = 0; i < 3; i++) {
      await _tapPill(tester);
    }
    await _drag(tester, c, const Offset(70, 25));
    await closeEditor(tester);

    final moves = _calls(dir, 'MoveDraftMove');
    final dx = moves.fold<int>(0, (s, m) => s + m[0]);
    final dy = moves.fold<int>(0, (s, m) => s + m[1]);
    expect(dy, greaterThan(0), reason: '$moves');
    expect(dx, 2 * dy, reason: '$moves');
  });

  testWidgets('the pill constrains a whole Line Draft dragged by its body', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');
    final c = tester.getCenter(_canvas);
    await _firstLine(tester, c - const Offset(60, 40), const Offset(120, 0));
    await _tapPill(tester); // Straight
    // Away from both handles: the whole Draft moves, mostly downward.
    await _drag(tester, c + const Offset(0, 30), const Offset(12, 50));
    await closeEditor(tester);

    final sets = _calls(dir, 'ShapeSet');
    final first = sets.first, last = sets.last;
    // Never mind where the first drag ended: the body drag kept every x and moved every y.
    final before = sets.lastWhere((s) => s[1] == first[1] && s[3] == s[1], orElse: () => first);
    expect(last[0], before[0], reason: 'Straight: a mostly vertical drag does not move x ($before -> $last)');
    expect(last[2], before[2]);
    expect(last[1], greaterThan(before[1]));
    expect(last[3] - last[1], before[3] - before[1], reason: 'rigid');
  });
}
