// The Select tool's Poly mode on the REAL editor (ADR 0078, user request 2026-12-07): corners
// are tapped or dragged into place, any corner can be dragged again, Undo takes back the last
// corner, and the Commit pill or a tap on the first corner sends the outline to the engine as
// one pointer path on SelectPoly.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/drag_gear.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _draft => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is PolyDraftPainter);
final _row = find.byKey(const ValueKey('editor-options-row'));
final _commit = find.byIcon(Icons.check);

List<Offset> _corners(WidgetTester tester) =>
    _draft.evaluate().isEmpty ? const [] : (tester.widget<CustomPaint>(_draft).painter! as PolyDraftPainter).points;

Future<void> _tapRow(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settleReal(tester, rounds: 2);
}

Future<void> _tapAt(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await settleReal(tester, rounds: 2);
}

Future<void> _drag(WidgetTester tester, Offset from, Offset to) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 4; i++) {
    await g.moveTo(Offset.lerp(from, to, i / 4)!);
    await tester.pump();
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('corners are placed, dragged, undone, and a tap on the first corner commits', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    await _tapRow(tester, _tile('SelectShape'));
    await _tapRow(tester, find.descendant(of: _row, matching: find.text('Poly')));

    final c = tester.getCenter(_canvas);
    final a = c + const Offset(-60, -60), b = c + const Offset(60, -60);
    final d = c + const Offset(60, 60), e = c + const Offset(-60, 60);

    // The editor accepts no canvas input until its drawing is restored (ADR 0014): retry the
    // first tap until its corner lands (the Commit pill shows).
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _tapAt(tester, a);
    }
    expect(_corners(tester), hasLength(1), reason: 'a tap drops the first corner');

    await _tapAt(tester, b);
    expect(_corners(tester), hasLength(2));

    // A press-and-drag carries the new corner and lands it where the finger lifts.
    await _drag(tester, c, d);
    expect(_corners(tester), hasLength(3));
    final landed = _corners(tester)[2];
    await _tapAt(tester, d);
    expect(_corners(tester), hasLength(3), reason: 'a tap on a corner adds nothing');
    expect(_corners(tester)[2], landed);

    // Undo takes back the last corner, and Redo is off inside the Draft.
    await _tapRow(tester, _tile('Undo'));
    expect(_corners(tester), hasLength(2));
    await _tapAt(tester, d);
    expect(_corners(tester), hasLength(3));
    expect(_corners(tester)[2], landed);

    // Commit with the pill is covered by the tap below; first, drag a corner somewhere else.
    await _drag(tester, d, e);
    expect(_corners(tester), hasLength(3), reason: 'a drag from a corner moves it');
    expect(_corners(tester)[2].dx, lessThan(landed.dx));
    expect(_corners(tester)[2].dy, landed.dy);

    // Nothing has reached the engine yet.
    expect(_commit, findsOneWidget);

    // A tap on the first corner closes the outline and commits.
    final pts = _corners(tester);
    await _tapAt(tester, a);
    expect(_draft, findsNothing);
    expect(_commit, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir).join('\n');
    String xy(Offset p) => '${p.dx.round()},${p.dy.round()}';
    expect(actions, contains('SelectTool(SelectPoly)'));
    expect(RegExp(r'PointerDown\(').allMatches(actions).length, 1, reason: 'one path, sent at Commit');
    expect(actions, contains('PointerDown(${xy(pts[0])})'));
    expect(actions, contains('PointerMove(${xy(pts[1])})'));
    expect(actions, contains('PointerMove(${xy(pts[2])})'));
    expect(RegExp(r'PointerMove\(').allMatches(actions).length, 2);
  });

  testWidgets('Slow gears the drag of a corner that is there, not the placing of a new one', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    await _tapRow(tester, _tile('SelectShape'));
    await _tapRow(tester, find.descendant(of: _row, matching: find.text('Poly')));
    final c = tester.getCenter(_canvas);
    final a = c + const Offset(-60, -60), b = c + const Offset(60, -60), d = c + const Offset(60, 60);
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _tapAt(tester, a);
    }
    await _tapAt(tester, b);
    await _tapAt(tester, d);
    final placed = _corners(tester);
    expect(placed, hasLength(3));
    final scale = 120 / (placed[1].dx - placed[0].dx);
    final divisor = draftGearDivisor(scale);
    expect(divisor, greaterThan(1.0), reason: 'the test view must be coarse enough to gear');

    await _tapRow(tester, find.byKey(const ValueKey('slow-chip')));

    // A corner that is there travels 1/divisor as far as the finger.
    await _drag(tester, d, d + const Offset(-100, 0));
    expect(_corners(tester), hasLength(3));
    expect(placed[2].dx - _corners(tester)[2].dx, closeTo(100 / scale / divisor, 1.01));
    expect(_corners(tester)[2].dy, placed[2].dy);

    // A new corner is carried 1:1 and lands where the finger lifts.
    final e = c + const Offset(-60, 100);
    await _drag(tester, e + const Offset(120, 0), e);
    expect(_corners(tester), hasLength(4));
    expect(_corners(tester)[3].dx, closeTo(placed[0].dx, 1.01), reason: 'under the finger, in the column of a');

    await closeEditor(tester);
    expect(_journalActions(dir).where((l) => l.contains('Slow')), isEmpty, reason: 'never a verb');
  });

  testWidgets('Cancel discards the Draft and leaving the mode drops it', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: const {'tool_hidden_v1': <String>[]});
    await _tapRow(tester, _tile('SelectShape'));
    await _tapRow(tester, find.descendant(of: _row, matching: find.text('Poly')));
    final c = tester.getCenter(_canvas);
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _tapAt(tester, c + const Offset(-50, -50));
    }
    await _tapAt(tester, c + const Offset(50, -50));
    await _tapAt(tester, c + const Offset(0, 50));
    expect(_corners(tester), hasLength(3));

    await tester.tap(find.byIcon(Icons.close).last);
    await settleReal(tester, rounds: 2);
    expect(_draft, findsNothing);

    await _tapAt(tester, c);
    expect(_corners(tester), hasLength(1));
    await _tapRow(tester, find.descendant(of: _row, matching: find.text('Lasso')));
    expect(_draft, findsNothing);
    expect(_commit, findsNothing);

    await closeEditor(tester);
    expect(_journalActions(dir).any((l) => l.contains('PointerDown(')), isFalse);
  });
}
