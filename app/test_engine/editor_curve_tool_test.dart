// The Curve tool on the REAL editor (ADR 0094): a tap adds, a drag moves; the loop closes three
// ways; Undo steps back inside the Draft; and a commit leaves exactly ONE journal line, a
// self-contained `CurveStamp`.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/curve_shape.dart';
import 'package:makapix_club/editor/drag_gear.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _draft => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CurveDraftPainter);
final _commit = find.byIcon(Icons.check);
final _pill = find.byKey(const ValueKey('point-pill'));
final _corner = find.byKey(const ValueKey('point-corner'));
final _delete = find.byKey(const ValueKey('point-delete'));
final _arms = find.byKey(const ValueKey('curve-arms'));
final _loop = find.byKey(const ValueKey('curve-loop'));
final _slow = find.byKey(const ValueKey('slow-chip'));

CurveDraftPainter _painter(WidgetTester t) => t.widget<CustomPaint>(_draft).painter! as CurveDraftPainter;
CurveShape? _curve(WidgetTester t) => _draft.evaluate().isEmpty ? null : _painter(t).curve;

/// Where canvas cell [p] is on the screen, as the Draft's own painter has it.
Offset _screen(WidgetTester t, Offset p) {
  final d = _painter(t);
  return t.getTopLeft(_draft) + d.off + Offset((p.dx + 0.5) * d.scale, (p.dy + 0.5) * d.scale);
}

Offset _point(WidgetTester t, int i) => _screen(t, _curve(t)!.nodes[i].p);

Future<void> _press(WidgetTester tester, Finder f) async {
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

/// Selects the tool and drops the first point. The editor accepts no canvas input until its
/// drawing is restored (ADR 0014), silently, so the tap is retried until it lands.
Future<void> _start(WidgetTester tester, Offset at) async {
  await _press(tester, _tile('Curve'));
  for (var i = 0; i < 40 && _draft.evaluate().isEmpty; i++) {
    await _tapAt(tester, at);
  }
  expect(_curve(tester)!.length, 1);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('a drag places a curve, a pull bends it, and commit journals one CurveStamp', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en')); // a fresh install: the tile is there
    final c = tester.getCenter(_canvas);
    await _start(tester, c);
    await _press(tester, _tile('Undo'));
    expect(_draft, findsNothing, reason: 'undoing the first point ends the Draft');

    await _drag(tester, c + const Offset(-90, 0), c + const Offset(90, 0));
    expect(_curve(tester)!.length, 2);
    final level = _curve(tester)!;
    expect(level.pointAt(0, 0.5).dy, level.nodes[0].p.dy);

    await _drag(tester, c, c + const Offset(0, 70));
    expect(_curve(tester)!.length, 2);
    expect(_curve(tester)!.pointAt(0, 0.5).dy - level.pointAt(0, 0.5).dy, closeTo(70 / _painter(tester).scale, 0.01));

    // A drag on empty canvas moves it all; each Undo takes back one change.
    final bent = _curve(tester)!;
    await _drag(tester, c + const Offset(0, -80), c + const Offset(0, -50));
    expect(_curve(tester)!.nodes[0].p.dy, greaterThan(bent.nodes[0].p.dy));
    await _press(tester, _tile('Undo'));
    expect(_curve(tester)!.dslArgs, bent.dslArgs);
    await _press(tester, _tile('Undo'));
    expect(_curve(tester)!.dslArgs, level.dslArgs);

    // Arms start off; on, both ends of a single curve show theirs and can be dragged.
    expect(_painter(tester).armed, isEmpty);
    await _press(tester, _arms);
    expect(_painter(tester).armed, [0, 1]);
    final arm = _curve(tester)!.nodes[0].p + _curve(tester)!.arm(0, 1)!;
    await _drag(tester, _screen(tester, arm), _screen(tester, arm) + const Offset(0, -60));
    expect(_curve(tester)!.arm(0, 1)!.dy, lessThan(-5));

    await _press(tester, _commit.last);
    expect(_draft, findsNothing);

    // A second Draft dies with its tool (ADR 0011) without committing.
    await _tapAt(tester, c);
    expect(_draft, findsOneWidget);
    await _press(tester, _tile('Pencil'));
    expect(_draft, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    expect(actions.where((l) => l.contains('CurveStamp(')), hasLength(1), reason: 'one commit, one journal line');
    expect(actions.where((l) => l.contains('CurveDraft')), isEmpty, reason: 'the preview is never journaled');
    expect(actions.where((l) => l.contains('SelectTool(Curve)')), isEmpty, reason: 'Curve is a shell-only tool id');
  });

  testWidgets('Slow gears a pull, a point and the whole curve, not a new curve or the tap slop', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final c = tester.getCenter(_canvas);
    await _start(tester, c);
    await _press(tester, _tile('Undo'));
    await _drag(tester, c + const Offset(-90, 0), c + const Offset(90, 0));
    final level = _curve(tester)!;
    final scale = _painter(tester).scale;
    final divisor = draftGearDivisor(scale);
    expect(divisor, greaterThan(1.0), reason: 'the test view must be coarse enough to gear');
    double sag() => _curve(tester)!.pointAt(0, 0.5).dy - level.pointAt(0, 0.5).dy;

    await _drag(tester, c, c + const Offset(0, 70));
    expect(sag(), closeTo(70 / scale, 0.01), reason: 'Slow off: the curve stays under the finger');
    await _press(tester, _tile('Undo'));
    expect(_curve(tester)!.dslArgs, level.dslArgs);

    await _press(tester, _slow);

    // The same pull moves the curve 1/divisor as far.
    await _drag(tester, c, c + const Offset(0, 70));
    expect(sag(), closeTo(70 / scale / divisor, 0.01));
    await _press(tester, _tile('Undo'));

    // A short drag is still a drag: the slop is the finger's, so no point is added.
    await _drag(tester, c, c + const Offset(0, 12));
    expect(_curve(tester)!.length, 2, reason: 'a 12 px drag is not a tap');
    expect(sag(), closeTo(12 / scale / divisor, 0.01));
    await _press(tester, _tile('Undo'));
    expect(_curve(tester)!.dslArgs, level.dslArgs);

    // An end, by its point.
    await _drag(tester, _point(tester, 1), _point(tester, 1) + const Offset(0, 80));
    expect(_curve(tester)!.nodes[1].p.dy - level.nodes[1].p.dy, closeTo(80 / scale / divisor, 0.51));
    expect(_curve(tester)!.nodes[0].p, level.nodes[0].p);
    await _press(tester, _tile('Undo'));

    // The whole curve, from empty canvas.
    await _drag(tester, c + const Offset(0, -80), c + const Offset(0, 0));
    expect(_curve(tester)!.nodes[0].p.dy - level.nodes[0].p.dy, closeTo(80 / scale / divisor, 0.51));
    expect(_curve(tester)!.nodes[1].p - _curve(tester)!.nodes[0].p, level.nodes[1].p - level.nodes[0].p);

    // A new curve is still placed 1:1.
    await _press(tester, _commit.last);
    expect(_draft, findsNothing);
    await _drag(tester, c + const Offset(-90, 60), c + const Offset(90, 60));
    final fresh = _curve(tester)!;
    expect(fresh.length, 2);
    expect(fresh.nodes[1].p.dx - fresh.nodes[0].p.dx, closeTo(180 / scale, 1.01));

    await closeEditor(tester);
    expect(_journalActions(dir).where((l) => l.contains('Slow')), isEmpty, reason: 'never a verb');
  });

  testWidgets('taps grow the curve, close it, and edit its points', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    final c = tester.getCenter(_canvas);
    final a = c + const Offset(-80, -60);
    await _start(tester, a);
    expect(tester.widget<FilterChip>(_loop).onSelected, isNull, reason: 'nothing to close yet');
    await _tapAt(tester, c + const Offset(80, -60));
    await _tapAt(tester, c + const Offset(80, 80));
    await _tapAt(tester, c + const Offset(-80, 80));
    expect(_curve(tester)!.length, 4);
    expect(_pill, findsNothing);

    // The green start closes the loop.
    await _tapAt(tester, _point(tester, 0));
    expect(_curve(tester)!.closed, isTrue);
    expect(tester.widget<FilterChip>(_loop).selected, isTrue);
    // Closed, a tap on empty canvas adds nothing.
    await _tapAt(tester, c);
    expect(_curve(tester)!.length, 4);

    // A tap on a point shows the Point pill; its corner button and its trash act on it.
    await _tapAt(tester, _point(tester, 1));
    expect(_pill, findsOneWidget);
    await _press(tester, _corner);
    expect(_curve(tester)!.nodes[1].join, CurveJoin.corner);
    expect(_pill, findsOneWidget, reason: 'the point stays selected');
    await _press(tester, _delete);
    expect(_curve(tester)!.length, 3);
    expect(_pill, findsNothing);
    await _press(tester, _tile('Undo'));
    expect((_curve(tester)!.length, _curve(tester)!.nodes[1].join), (4, CurveJoin.corner));

    // A tap on the curve itself adds a point there, already selected.
    await _press(tester, _loop); // open it again
    expect(_curve(tester)!.closed, isFalse);
    await _tapAt(tester, _screen(tester, _curve(tester)!.pointAt(1, 0.5)));
    expect((_curve(tester)!.length, _painter(tester).selected), (5, 2));

    // One end dropped on the other joins them.
    await _drag(tester, _point(tester, 4), _point(tester, 0));
    expect((_curve(tester)!.closed, _curve(tester)!.length), (true, 4));

    // A second finger takes the touch over: nothing it did stays.
    final before = _curve(tester)!.dslArgs;
    final g1 = await tester.startGesture(_point(tester, 1), pointer: 11);
    await g1.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(_curve(tester)!.dslArgs, isNot(before));
    final g2 = await tester.startGesture(c + const Offset(0, 100), pointer: 12);
    await tester.pump();
    expect(_curve(tester)!.dslArgs, before);
    await g1.up();
    await g2.up();
    await settleReal(tester, rounds: 2);
    await closeEditor(tester);
  });
}
