// A curve kept live on the REAL editor (ADR 0095): Keep live makes a Curve layer; picking the
// tool opens it again as the curve it was, corners and all; Commit writes it back; under a
// Transform the handles sit on the picture and a drag is read back through it; and the Rotate
// tool turns the points. What reached the engine is read from the Journal.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/curve_shape.dart';
import 'package:makapix_club/editor/live/live_flag.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _draft => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CurveDraftPainter);
final _commit = find.byIcon(Icons.check);
final _keep = find.byKey(const ValueKey('keep-live'));
final _sheet = find.byType(BottomSheet);
Finder _badge(int layer) => find.byKey(ValueKey('layer-badge-$layer'));

CurveDraftPainter _painter(WidgetTester t) => t.widget<CustomPaint>(_draft).painter! as CurveDraftPainter;

/// The curve as it is shown.
CurveShape _curve(WidgetTester t) => _painter(t).curve;

Offset _screen(WidgetTester t, Offset p) {
  final d = _painter(t);
  return t.getTopLeft(_draft) + d.off + Offset((p.dx + 0.5) * d.scale, (p.dy + 0.5) * d.scale);
}

Future<void> _press(WidgetTester tester, Finder f, {int rounds = 3}) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settleReal(tester, rounds: rounds);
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

/// Three points with a corner in the middle, as an open Draft. The editor takes no canvas
/// input until its drawing is restored (ADR 0014), so the first tap is repeated until it lands.
Future<void> _threePoints(WidgetTester tester) async {
  await _press(tester, _tile('Curve'));
  final c = tester.getCenter(_canvas);
  for (var i = 0; i < 40 && _draft.evaluate().isEmpty; i++) {
    await tester.tapAt(c + const Offset(-90, 40));
    await settleReal(tester, rounds: 2);
  }
  for (final o in const [Offset(0, -60), Offset(90, 40)]) {
    await tester.tapAt(c + o);
    await settleReal(tester, rounds: 2);
  }
  expect(_curve(tester).length, 3);
  await tester.tapAt(_screen(tester, _curve(tester).nodes[1].p));
  await settleReal(tester, rounds: 2);
  await _press(tester, find.byKey(const ValueKey('point-corner')));
  expect(_curve(tester).nodes[1].join, CurveJoin.corner);
}

List<String> _calls(Directory dir, String verb) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+') && l.contains('$verb(')),
    ];

/// The `nodes` digits and the numbers of a `CurveKeepLive` line.
(String, List<int>) _kept(String line) {
  final a = line.substring(line.indexOf('CurveKeepLive(') + 14, line.lastIndexOf(')')).split(',');
  return (a.first, [for (final v in a.skip(1)) int.parse(v)]);
}

void main() {
  setUp(() => liveLayersOn = true);
  tearDown(() => liveLayersOn = false);

  testWidgets('with the switch off a curve has no Keep live button', (tester) async {
    liveLayersOn = false;
    await pumpEditor(tester, const Locale('en'));
    await _threePoints(tester);
    expect(_commit, findsWidgets);
    expect(_keep, findsNothing);
  });

  testWidgets('a kept curve is reopened by its tool and edited in place', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await _threePoints(tester);
    final made = _curve(tester);
    await _press(tester, _keep);
    expect(_draft, findsNothing);
    expect(_badge(1), findsOneWidget, reason: 'a Curve layer, wearing its kind');

    // Picking the tool opens the layer as the curve it was.
    await _press(tester, _tile('Pencil'));
    await tester.tapAt(tester.getCenter(_canvas));
    await settleReal(tester, rounds: 3);
    expect(find.text(l.refuseLiveCurve), findsOneWidget);
    await _press(tester, _tile('Curve'));
    expect(_draft, findsOneWidget);
    expect(_curve(tester).dslArgs, made.dslArgs);
    expect([for (final n in _curve(tester).nodes) n.join], [CurveJoin.flow, CurveJoin.corner, CurveJoin.flow]);
    expect(_keep, findsNothing, reason: 'Commit is the edit');

    // A change, taken back, then a change that is committed.
    final end = _curve(tester).nodes[2].p;
    await _drag(tester, _screen(tester, end), _screen(tester, end) + const Offset(0, 40));
    expect(_curve(tester).nodes[2].p.dy, greaterThan(end.dy));
    await _press(tester, _tile('Undo'));
    expect(_curve(tester).dslArgs, made.dslArgs);
    await _drag(tester, _screen(tester, end), _screen(tester, end) + const Offset(0, 40));
    final moved = _curve(tester);
    await _press(tester, _commit.last);
    expect(_draft, findsNothing);
    expect(find.byIcon(Icons.visibility), findsNWidgets(2), reason: 'no layer was added');

    // Reopened by the layer sheet's Edit, then canceled by another tool: nothing changes.
    await _press(tester, _tile('Pencil'));
    await tester.longPressAt(tester.getCenter(find.ancestor(of: _badge(1), matching: find.byType(GestureDetector)).first));
    await settleReal(tester, rounds: 9);
    expect(find.descendant(of: _sheet, matching: find.text(l.toolCurve)), findsWidgets, reason: 'named by its kind');
    await _press(tester, find.byKey(const ValueKey('layer-live-edit')), rounds: 9);
    expect(_curve(tester).dslArgs, moved.dslArgs);
    await _press(tester, _tile('Pencil'));
    expect(_draft, findsNothing);

    await closeEditor(tester);
    final kept = _calls(dir, 'CurveKeepLive');
    expect(kept, hasLength(2));
    expect(_kept(kept[0]).$1, '040');
    expect(_kept(kept[1]).$2.join(','), moved.dslArgs);
    expect(_calls(dir, 'CurveStamp'), isEmpty);
  });

  testWidgets('a Transform and the Rotate tool act on the points of a kept curve', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _threePoints(tester);
    final made = _curve(tester);
    await _press(tester, _keep);
    await _press(tester, _tile('Pencil'));

    // The Rotate tool's quarter turn: the points go round, a whole pixel stays whole.
    await _press(tester, _tile('Rotate'));
    await _press(tester, find.byIcon(Icons.rotate_right));
    await _press(tester, _tile('Curve'));
    final turned = _curve(tester);
    expect([for (final n in turned.nodes) n.join], [for (final n in made.nodes) n.join], reason: 'still the same kind of curve');
    final a = made.nodes[2].p - made.nodes[0].p, b = turned.nodes[2].p - turned.nodes[0].p;
    expect((b.dx.abs(), b.dy.abs()), (a.dy.abs(), a.dx.abs()));
    for (final n in turned.nodes) {
      expect((n.p.dx % 1, n.p.dy % 1), (0.0, 0.0));
    }
    await _press(tester, _tile('Pencil'));

    // A Transform: the Effects sheet offers a curve the uneven scales and the skew as well.
    await tester.longPressAt(tester.getCenter(find.ancestor(of: _badge(1), matching: find.byType(GestureDetector)).first));
    await settleReal(tester, rounds: 9);
    await _press(tester, find.byKey(const ValueKey('layer-effects')), rounds: 9);
    await _press(tester, find.byKey(const ValueKey('fx-add')), rounds: 9);
    await _press(tester, find.byKey(const ValueKey('fx-kind-transform')), rounds: 9);
    expect(find.byKey(const ValueKey('tf-lock')), findsOneWidget);
    expect(find.byKey(const ValueKey('tf-clean')), findsNothing, reason: 'nothing is resampled');
    await _press(tester, find.byKey(const ValueKey('tf-flip-v')));
    await _press(tester, _commit.last, rounds: 9);
    Navigator.of(tester.element(_sheet.first)).pop();
    await settleReal(tester, rounds: 9);

    // Reopened, the handles sit on the flipped picture, and a drag down moves the point down
    // there while the layer's own point moves up.
    await _press(tester, _tile('Curve'));
    final seen = _curve(tester);
    expect(seen.nodes[2].p.dy - seen.nodes[0].p.dy, -b.dy);
    final end = seen.nodes[2].p;
    await _drag(tester, _screen(tester, end), _screen(tester, end) + const Offset(0, 30));
    final by = _curve(tester).nodes[2].p.dy - end.dy;
    expect(by, greaterThan(0));
    await _press(tester, _commit.last);

    await closeEditor(tester);
    expect(_calls(dir, 'CurveStamp'), isEmpty);
    final (_, v) = _kept(_calls(dir, 'CurveKeepLive').last);
    expect(v.last / kCurveUnit, turned.nodes[2].p.dy - by);
  });
}
