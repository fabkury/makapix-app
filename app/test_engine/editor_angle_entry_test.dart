// Typed angle entry on the REAL editor (user request 2026-12-01): the degree chip on the rotate
// handle (the Shape tool's Draft, the Rotate tool's Angle draft) is a button. A tap on it asks
// for an angle in degrees, one decimal at most; a drag that starts on it is the drag it always
// was. No new verb: the journal sees the ordinary SetShapeRotation / RotateDraftSetAngle.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _handle =>
    find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ShapeRotateHandlePainter);
final _commit = find.byIcon(Icons.check);
final _field = find.byKey(const ValueKey('angle-entry'));

ShapeRotateHandlePainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_handle).painter! as ShapeRotateHandlePainter;

/// The degree chip / the reticle, in global coordinates.
Offset _chip(WidgetTester tester) => tester.getTopLeft(_handle) + _painter(tester).chipCenter;
Offset _reticle(WidgetTester tester) => tester.getTopLeft(_handle) + _painter(tester).reticle;

String _readout(WidgetTester tester) {
  final p = _painter(tester);
  return angleReadout(p.rotation, typedDeg: p.typedDeg);
}

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 4; i++) {
    await g.moveTo(from + by * (i / 4));
    await tester.pump();
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

/// The editor accepts no canvas input until its drawing is restored (ADR 0014): retry the
/// first drag until its Draft opens (the Commit pill shows).
Future<void> _firstDraft(WidgetTester tester, Offset from, Offset by) async {
  for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
    await _drag(tester, from, by);
  }
  expect(_commit, findsOneWidget, reason: 'the drag opens a Draft');
}

Future<void> _tapChip(WidgetTester tester) async {
  await tester.tapAt(_chip(tester));
  await settleReal(tester, rounds: 2);
}

/// Type [text] into the open angle entry and confirm with OK.
Future<void> _enter(WidgetTester tester, String text) async {
  expect(_field, findsOneWidget, reason: 'a tap on the chip opens the entry');
  await tester.enterText(_field, text);
  await tester.tap(find.text('OK'));
  await settleReal(tester); // the dialog's exit animation too
  expect(_field, findsNothing);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

/// The integer arguments of every `verb(...)` call in the journal, in order.
List<List<int>> _calls(Directory dir, String verb) => [
      for (final l in _journalActions(dir))
        for (final m in RegExp('$verb[(]([^)]*)[)]').allMatches(l))
          [for (final a in m.group(1)!.split(',')) int.parse(a.trim())],
    ];

int _mrad(double deg) => (deg * math.pi / 180 * 1000).round();

void main() {
  testWidgets('Shape: a tap on the degree chip types the angle, to one decimal', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 30), const Offset(80, 60));
    expect(_readout(tester), '0', reason: 'a fresh shape starts unrotated');

    await _tapChip(tester);
    expect(tester.widget<TextField>(_field).controller!.text, '0',
        reason: 'the field starts on the readout');
    await _enter(tester, '22.5');
    expect(_readout(tester), '22.5');
    expect(_painter(tester).rotation, closeTo(22.5 * math.pi / 180, 1e-9));

    // A whole number shows no decimal; an angle past 180 folds into the signed range.
    await _tapChip(tester);
    expect(tester.widget<TextField>(_field).controller!.text, '22.5');
    await _enter(tester, '270');
    expect(_readout(tester), '-90');

    // The field refuses a second decimal as it is typed.
    await _tapChip(tester);
    await tester.enterText(_field, '12.34');
    expect(tester.widget<TextField>(_field).controller!.text, isNot('12.34'));
    await tester.tap(find.text('Cancel'));
    await settleReal(tester);
    expect(_readout(tester), '-90', reason: 'Cancel changes nothing');

    // More than a full turn is the same angle under another number.
    await _tapChip(tester);
    await _enter(tester, '400');
    expect(_readout(tester), '40');

    // Dragging the reticle takes over again: a whole degree, no decimal.
    await _tapChip(tester);
    await _enter(tester, '10.5');
    expect(_readout(tester), '10.5');
    await _drag(tester, _reticle(tester), const Offset(0, 40));
    expect(_readout(tester), isNot(contains('.')));
    expect(_readout(tester), isNot('10'));
    await closeEditor(tester);

    final rots = _calls(dir, 'SetShapeRotation').map((r) => r[0]).toList();
    expect(rots, containsAllInOrder([_mrad(22.5), _mrad(-90), _mrad(10.5)]));
    expect(rots, isNot(contains(_mrad(400))));
  });

  testWidgets('Shape: a drag that starts on the chip still moves the Draft', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 30), const Offset(80, 60));
    final before = _painter(tester).center;
    await _drag(tester, _chip(tester), const Offset(30, 30));
    expect(_field, findsNothing, reason: 'a drag is not a tap');
    final after = _painter(tester).center;
    expect(after.dx, greaterThan(before.dx), reason: 'the Draft went with the drag');
    expect(after.dy, greaterThan(before.dy));
    await closeEditor(tester);

    final sets = _calls(dir, 'ShapeSet');
    final first = sets.firstWhere((s) => s[0] != s[2] && s[1] != s[3]), last = sets.last;
    expect(last, isNot(first));
    expect(_calls(dir, 'SetShapeRotation').every((r) => r[0] == 0), isTrue,
        reason: 'moved, not rotated');
  });

  // ADR 0102: a circle turned is the same circle. The engine is sent its unturned box and no
  // angle, so it draws the exact circle; the Draft keeps the angle the artist gave it.
  testWidgets('Shape: a turned circle is sent as the circle it is', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: {
      'editor.toolSettings_v1': jsonEncode({'shapeKind': 'Ellipse', 'lockRatio': true, 'ratio': 1.0}),
    });
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 40), const Offset(80, 60));
    await _tapChip(tester);
    await _enter(tester, '30');
    expect(_readout(tester), '30', reason: 'the Draft keeps its angle');
    await _tapChip(tester);
    await _enter(tester, '77.5');
    await _drag(tester, _reticle(tester), const Offset(0, 40));
    expect(_readout(tester), isNot('0'));
    await closeEditor(tester);

    final sets = _calls(dir, 'ShapeSet');
    final box = sets.last;
    expect(box[2] - box[0], box[3] - box[1], reason: 'Lock ratio 1:1 draws a square box');
    expect(box[2] - box[0], greaterThan(4));
    // Every box sent once the circle had its size is that same box, whatever the angle.
    final from = sets.lastIndexWhere((s) => s[2] - s[0] != box[2] - box[0]) + 1;
    expect(sets.length - from, greaterThan(3), reason: 'the turns were sent');
    expect(sets.skip(from), everyElement(box));
    expect(_calls(dir, 'SetShapeRotation'), everyElement([0]), reason: 'a circle has no angle');
  });

  // Lock ratio is the ratio of the figure's own box (user report 2026-12-28): a circle turned 20
  // degrees jumped to a turned oval when a corner was touched, and the corner left the finger,
  // because the lock measured along the canvas axes. The corner now travels the circle's own
  // diagonal, and the circle stays the exact circle of ADR 0102.
  testWidgets('Shape: a turned circle dragged by a corner stays a circle under the finger', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: {
      'editor.toolSettings_v1': jsonEncode({'shapeKind': 'Ellipse', 'lockRatio': true, 'ratio': 1.0}),
    });
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 40), const Offset(80, 60));
    await _tapChip(tester);
    await _enter(tester, '20');

    final ends = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is HandlePainter);
    HandlePainter hp() => tester.widget<CustomPaint>(ends).painter! as HandlePainter;
    Offset screenOf(Offset cell) =>
        tester.getTopLeft(ends) + hp().off + Offset(cell.dx + 0.5, cell.dy + 0.5) * hp().scale;
    // The figure's own half-extents: center to corner, turned back by the angle.
    (double, double) ownHalf() {
      final a = hp().points[0], b = hp().points[1], rot = _painter(tester).rotation;
      final v = (b - a) / 2;
      return ((math.cos(rot) * v.dx + math.sin(rot) * v.dy).abs(), (-math.sin(rot) * v.dx + math.cos(rot) * v.dy).abs());
    }

    final a0 = hp().points[0], b0 = hp().points[1], s = hp().scale;
    final (hw0, hh0) = ownHalf();
    expect(hw0, closeTo(hh0, 1e-6), reason: 'drawn as a circle');

    // Drag the first corner (the one away from the rotate handle) outward along the diagonal.
    final from = screenOf(a0);
    final by = (a0 - b0) / (a0 - b0).distance * (6 * s);
    await _drag(tester, from, by);

    final a1 = hp().points[0], b1 = hp().points[1];
    final (hw1, hh1) = ownHalf();
    expect(hw1, closeTo(hh1, 1e-6), reason: 'still a circle');
    expect(hw1, greaterThan(hw0 + 1), reason: 'and a larger one');
    expect((b1 - b0).distance, lessThan(0.71), reason: 'the other corner stays put, to the pixel');
    expect((screenOf(a1) - (from + by)).distance, lessThan(2 * s), reason: 'the corner went with the finger');
    expect(_readout(tester), '20', reason: 'the Draft keeps its angle');
    await closeEditor(tester);

    final box = _calls(dir, 'ShapeSet').last;
    expect(box[2] - box[0], box[3] - box[1], reason: 'sent as the unturned box of a circle');
    expect((box[2] - box[0]).abs(), (2 * hw1).round());
    expect(_calls(dir, 'SetShapeRotation'), everyElement([0]), reason: 'a circle has no angle');
  });

  // An oval is not a circle: its angle is sent, as ever.
  testWidgets('Shape: a turned oval keeps its angle', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: {
      'editor.toolSettings_v1': jsonEncode({'shapeKind': 'Ellipse'}),
    });
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 30), const Offset(80, 60));
    await _tapChip(tester);
    await _enter(tester, '30');
    await closeEditor(tester);
    expect(_calls(dir, 'SetShapeRotation').last, [_mrad(30)]);
  });

  testWidgets('Rotate: the Angle draft takes a typed angle', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    // Something to rotate: a committed rectangle.
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(40, 30), const Offset(80, 60));
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);

    await _select(tester, 'Rotate');
    await tester.tap(find.text('Angle'));
    await settleReal(tester, rounds: 2);
    expect(_handle, findsOneWidget, reason: 'the Angle draft shows its handle');
    expect(_readout(tester), '0');

    await _tapChip(tester);
    await _enter(tester, '33,3'); // a decimal comma counts too
    expect(_readout(tester), '33.3');
    await _tapChip(tester);
    await _enter(tester, '-90');
    expect(_readout(tester), '-90');

    // Dragging the reticle takes over again.
    await _drag(tester, _reticle(tester), const Offset(25, 5));
    expect(_readout(tester), isNot('-90'));
    await closeEditor(tester);

    final angles = _calls(dir, 'RotateDraftSetAngle').map((r) => r[0]).toList();
    expect(angles, containsAllInOrder([_mrad(33.3), _mrad(-90)]));
  });

  // ADR 0070: with no selection the handle sits on what is drawn, not on the canvas center.
  testWidgets('Rotate: the Angle handle centers on the drawing', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    // A rectangle well away from the middle of the canvas.
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(90, 80), const Offset(40, 30));
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);

    await _select(tester, 'Rotate');
    await tester.tap(find.text('Angle'));
    await settleReal(tester, rounds: 2);
    final center = _painter(tester).center; // cell-index space: a cell's center is its index
    await closeEditor(tester);

    final box = _calls(dir, 'ShapeSet').last; // x0, y0, x1, y1 of the committed rectangle
    final want = Offset((box[0] + box[2]) / 2, (box[1] + box[3]) / 2);
    expect((center - want).distance, lessThan(1.01), reason: 'handle at $center, drawing at $want');
  });

  // ADR 0070, the Resize tool's twin: the Scale outline hugs the drawing.
  testWidgets('Resize: the Scale outline centers on the drawing', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Shape');
    final c = tester.getCenter(_canvas);
    await _firstDraft(tester, c - const Offset(90, 80), const Offset(40, 30));
    await tester.tap(_commit);
    await settleReal(tester, rounds: 2);

    await _select(tester, 'Resize');
    await tester.tap(find.text('Scale'));
    await settleReal(tester, rounds: 2);
    final knob = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ResizeHandlePainter);
    expect(knob, findsOneWidget, reason: 'the Scale draft shows its outline');
    final p = tester.widget<CustomPaint>(knob).painter! as ResizeHandlePainter;
    await closeEditor(tester);

    final box = _calls(dir, 'ShapeSet').last; // x0, y0, x1, y1 of the committed rectangle
    final want = Offset((box[0] + box[2]) / 2, (box[1] + box[3]) / 2);
    expect((p.center - want).distance, lessThan(1.01), reason: 'outline at ${p.center}, drawing at $want');
    expect(p.rect.width, closeTo((box[2] - box[0]).abs() + 1, 2.01), reason: 'the outline is the drawing\'s box');
    expect(p.rect.height, closeTo((box[3] - box[1]).abs() + 1, 2.01));
  });
}
