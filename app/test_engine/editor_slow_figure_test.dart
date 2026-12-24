// Slow on the figure Drafts and the Select Draft, on the REAL editor (ADR 0020, amended
// 2026-12-19 and 2026-12-24): the Slow chip is the last chip of the Line, Curve, Shape,
// Gradient and Select (Rect/Oval/Poly) rows, and with it on a handle or a whole-Draft drag
// moves less than the finger. The first drag that draws a figure stays 1:1. Input-space only:
// the journal holds ordinary ShapeSet coordinates and no Slow verb. The Curve and Poly drags
// are in editor_curve_tool_test.dart and editor_poly_select_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/drag_gear.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

const _en = Locale('en');
final _l = l10nFor(_en);
final _row = find.byKey(const ValueKey('editor-options-row'));
final _slow = find.byKey(const ValueKey('slow-chip'));
final _commit = find.byIcon(Icons.check);
Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder _inRow(Finder f) => find.descendant(of: _row, matching: f);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settleReal(tester, rounds: 1);
}

/// One finger from [from] by [by], in small steps, then up.
Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 8; i++) {
    await g.moveTo(from + by * (i / 8));
    await tester.pump();
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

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

/// The journal is written out when the editor closes, so the test marks the end of each drag
/// with a tap on the AA chip (its own journal line, `SetAA`) and reads everything afterwards:
/// the last `ShapeSet(x0, y0, x1, y1)` before each mark, then the last one of all.
List<List<int>> _shapeAtEachMark(Directory dir) {
  final out = <List<int>>[];
  List<int>? last;
  for (final l in _journalActions(dir)) {
    for (final m in RegExp(r'ShapeSet\(([^)]*)\)|SetAA\(').allMatches(l)) {
      if (m.group(1) == null) {
        if (last != null) out.add(last); // selecting a tool sends SetAA too, before any figure
      } else {
        last = [for (final a in m.group(1)!.split(',')) int.parse(a.trim())];
      }
    }
  }
  out.add(last!);
  return out;
}

void main() {
  testWidgets('the Slow chip is the last chip on the Line, Curve, Shape and Gradient rows', (tester) async {
    await pumpEditor(tester, _en, size: const Size(412, 915));
    for (final tool in ['Line', 'Curve', 'Shape', 'Gradient']) {
      await _select(tester, tool);
      expect(_inRow(_slow), findsOneWidget, reason: tool);
      await tester.ensureVisible(_slow);
      await tester.pump();
      final slowX = tester.getTopLeft(_slow).dx;
      for (final chip in _inRow(find.byType(FilterChip)).evaluate()) {
        if (chip.widget.key == const ValueKey('slow-chip')) continue;
        final box = chip.renderObject! as RenderBox;
        expect(box.localToGlobal(Offset.zero).dx, lessThan(slowX), reason: '$tool: Slow comes after every other chip');
      }
    }
    await closeEditor(tester);
  });

  testWidgets('on Select the Slow chip shows in Rect, Oval and Poly, not in Lasso', (tester) async {
    await pumpEditor(tester, _en, size: const Size(412, 915));
    await _select(tester, 'SelectShape');
    await _tap(tester, _inRow(find.text(_l.optRect)));
    expect(_inRow(_slow), findsOneWidget);
    await _tap(tester, _inRow(find.text(_l.optOval)));
    expect(_inRow(_slow), findsOneWidget);
    await _tap(tester, _inRow(find.text(_l.optLasso)));
    expect(_inRow(_slow), findsNothing);
    await _tap(tester, _inRow(find.text(_l.optPoly)));
    expect(_inRow(_slow), findsOneWidget);
    await closeEditor(tester);
  });

  testWidgets('Slow gears a Line Draft moved by its body and by a handle, not a new Line', (tester) async {
    final dir = await pumpEditor(tester, _en, size: const Size(412, 915));
    await _select(tester, 'Line');
    final aa = _inRow(find.widgetWithText(FilterChip, 'AA'));
    final c = tester.getCenter(_canvas);
    final from = c - const Offset(60, 40);
    await _firstLine(tester, from, const Offset(120, 0));
    await _tap(tester, aa); // mark 0: drawn

    // Slow off: the body follows the finger.
    await _drag(tester, c + const Offset(0, 30), const Offset(0, 60));
    await _tap(tester, aa); // mark 1: moved

    await _tap(tester, _slow);

    // Slow on: the same finger travel on the body.
    await _drag(tester, c + const Offset(0, 90), const Offset(0, 60));
    await _tap(tester, aa); // mark 2: moved slowly

    // Slow on: the right end handle, wherever the two moves left it (the Line is level, so
    // a press on its row at the end's column is on the handle), pulled left.
    final endX = from.dx + 120;
    for (final y in [c.dy + 20, c.dy + 30, c.dy + 40, c.dy + 50]) {
      await _drag(tester, Offset(endX, y), const Offset(-60, 0));
    }
    await _tap(tester, aa); // mark 3: resized (and moved by the presses that missed the handle)

    // Slow on: a new Line is still drawn 1:1.
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);
    await _drag(tester, from, const Offset(120, 0));
    await closeEditor(tester);

    final marks = _shapeAtEachMark(dir);
    expect(marks.length, 5, reason: '$marks');
    final drawn = marks[0], moved = marks[1], slowMoved = marks[2], resized = marks[3], fresh = marks[4];
    final cells = drawn[2] - drawn[0]; // 120 screen px of finger, 1:1
    expect(cells, greaterThan(0));
    final scale = 120 / cells;
    final divisor = draftGearDivisor(scale);
    expect(divisor, greaterThan(1.0), reason: 'the test view must be coarse enough to gear');

    final plain = moved[1] - drawn[1];
    expect(plain, greaterThan(1), reason: '$drawn -> $moved');
    expect(moved[2] - moved[0], cells, reason: 'rigid');

    final geared = slowMoved[1] - moved[1];
    expect(geared, closeTo(plain / divisor, 1.0), reason: '$moved -> $slowMoved at 1/$divisor');
    expect(geared, lessThan(plain));
    expect(slowMoved[2] - slowMoved[0], cells, reason: 'rigid');

    // Of the four pulls one grabbed the handle (the others moved the body, rigidly): the
    // Line got shorter by a geared 60 px, not by a 1:1 one.
    final shorter = cells - (resized[2] - resized[0]);
    expect(shorter, greaterThan(0), reason: '$slowMoved -> $resized');
    expect(shorter, lessThan(60 / scale - 1), reason: 'less than the finger: $slowMoved -> $resized');

    expect(fresh[2] - fresh[0], cells, reason: 'the drawing drag is not geared ($fresh)');
    expect(_journalActions(dir).where((l) => l.contains('Slow')), isEmpty, reason: 'never a verb');
  });
}
