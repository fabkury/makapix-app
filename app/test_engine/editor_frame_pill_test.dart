// The Frame pill on the REAL editor (ADR 0084, asked for by Monster 2026-12-08): a chip of the
// Play tool puts Previous, Play and Next over the canvas under every tool. The pill steps aside
// while a Draft is open, is remembered with its position, and turns off when the Play tool's
// tile is hidden. The widget's own gestures are in test/frame_pill_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/editor/widgets/frame_pill.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

const _pref = 'editor.toolSettings_v1';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
final _pill = find.byKey(const ValueKey('frame-pill'));
final _chip = find.byKey(const ValueKey('frame-pill-chip'));
Finder _button(int i) => find.byKey(ValueKey('frame-pill-button-$i'));
final _commit = find.byIcon(Icons.check);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

/// Turn the pill on (or off) from the Play tool's row.
Future<void> _tapChip(WidgetTester tester) async {
  await _select(tester, 'PlayPause');
  await tester.ensureVisible(_chip);
  await tester.pump();
  await tester.tap(_chip);
  await settleReal(tester, rounds: 2);
}

Future<void> _tapButton(WidgetTester tester, int i) async {
  await tester.tap(_button(i));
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

List<String> _journal(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

Future<Map> _stored() async =>
    jsonDecode((await SharedPreferences.getInstance()).getString(_pref)!) as Map;

void main() {
  testWidgets('the Play tool chip puts the pill over the canvas, and it stays under other tools', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_pill, findsNothing, reason: 'off on a fresh install');

    await _select(tester, 'PlayPause');
    expect(_chip, findsOneWidget);
    expect(find.descendant(of: _chip, matching: find.byType(FramePillSymbol)), findsOneWidget);
    expect(find.descendant(of: _chip, matching: find.byType(Text)), findsNothing,
        reason: 'the chip shows the pill, not a word');
    await _tapChip(tester);
    expect(_pill, findsOneWidget);
    expect(find.textContaining('Frame controls'), findsWidgets, reason: 'the control tip names it');

    // Bottom center of the canvas area.
    final area = tester.getRect(find.byType(FramePill));
    final pill = tester.getRect(_pill);
    expect(pill.center.dx, closeTo(area.center.dx, 0.5));
    expect(area.bottom - pill.bottom, closeTo(FramePill.margin, 0.5));

    // One frame: nothing to step through, so the pill recedes.
    expect(tester.widget<Opacity>(find.byKey(const ValueKey('frame-pill-opacity'))).opacity, 0.6);

    for (final tool in const ['Brush', 'Eraser', 'Move', 'Pencil']) {
      await _select(tester, tool);
      expect(_pill, findsOneWidget, reason: 'the pill stays under $tool');
    }

    await _tapChip(tester);
    expect(_pill, findsNothing);
    await closeEditor(tester);
  });

  testWidgets('Previous and Next step and wrap; Play plays under a paint tool', (tester) async {
    const locale = Locale('en');
    final dir = await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    await _tapChip(tester);
    await _select(tester, 'Brush');

    // Three frames; the new one is active each time, so the third is.
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await settleReal(tester, rounds: 3);
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await settleReal(tester, rounds: 3);
    expect(tester.widget<Opacity>(find.byKey(const ValueKey('frame-pill-opacity'))).opacity, 1.0);

    await _tapButton(tester, 2); // Next from the last frame wraps to the first
    await _tapButton(tester, 2);
    await _tapButton(tester, 0);
    await _tapButton(tester, 0); // Previous from the first frame wraps to the last

    // Play from the Brush: the tool stays selected, the middle button turns into Pause.
    Finder icon(IconData i) => find.descendant(of: _button(1), matching: find.byIcon(i));
    expect(icon(Icons.play_arrow), findsOneWidget);
    await _tapButton(tester, 1);
    expect(icon(Icons.pause), findsOneWidget);
    expect(tester.widget<ToolTile>(_tile('Brush').first).selected, isTrue);
    await _tapButton(tester, 1);
    expect(icon(Icons.play_arrow), findsOneWidget);

    // A step while playing pauses first (the Play tool's contract).
    await _tapButton(tester, 1);
    expect(icon(Icons.pause), findsOneWidget);
    await _tapButton(tester, 2);
    expect(icon(Icons.play_arrow), findsOneWidget);
    await closeEditor(tester);

    // The Journal is written behind the editor: read it once the editor has closed.
    final frames = [
      for (final l in _journal(dir))
        for (final m in RegExp(r'SetActiveFrame\((\d+)\)').allMatches(l)) int.parse(m.group(1)!),
    ];
    expect(frames.length, greaterThanOrEqualTo(5), reason: '$frames');
    expect(frames.sublist(frames.length - 5), [0, 1, 0, 2, 0], reason: 'every step, wraps included');
  });

  testWidgets('the pill steps aside while a Draft is open', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _tapChip(tester);
    await _select(tester, 'Line');
    expect(_pill, findsOneWidget);

    // The editor accepts no canvas input until its drawing is restored (ADR 0014): retry.
    final c = tester.getCenter(_canvas);
    for (var i = 0; i < 40 && _commit.evaluate().isEmpty; i++) {
      await _drag(tester, c - const Offset(60, 60), const Offset(120, 30));
    }
    expect(_commit, findsOneWidget, reason: 'the drag opens a Line Draft');
    expect(_pill, findsNothing, reason: 'a frame step would cancel the Draft');

    await tester.tap(find.byIcon(Icons.close));
    await settleReal(tester, rounds: 2);
    expect(_commit, findsNothing);
    expect(_pill, findsOneWidget, reason: 'back as soon as the Draft is resolved');
    await closeEditor(tester);
  });

  testWidgets('the pill and where it was dragged come back after a relaunch', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _tapChip(tester);
    await _select(tester, 'Brush');
    final start = tester.getRect(_pill);
    await _drag(tester, tester.getCenter(_button(1)), const Offset(-70, -220));
    final moved = tester.getRect(_pill);
    expect(moved.topLeft, start.topLeft + const Offset(-70, -220));
    await closeEditor(tester);

    final stored = await _stored();
    expect(stored['framePill'], isTrue);
    expect(stored['framePillX'], inInclusiveRange(0.0, 1.0));
    expect(stored['framePillY'], lessThan(1.0));

    await pumpEditor(tester, const Locale('en'), reopen: dir);
    expect(_pill, findsOneWidget, reason: 'the pill was on when the editor closed');
    final back = tester.getRect(_pill);
    expect(back.left, closeTo(moved.left, 0.5));
    expect(back.top, closeTo(moved.top, 0.5));
    await closeEditor(tester);
  });

  testWidgets('stored position: applied, and a bad value falls back', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({'framePill': true, 'framePillX': 0, 'framePillY': 'top'}),
    });
    final area = tester.getRect(find.byType(FramePill));
    final pill = tester.getRect(_pill);
    expect(pill.left - area.left, closeTo(FramePill.margin, 0.5));
    expect(area.bottom - pill.bottom, closeTo(FramePill.margin, 0.5), reason: 'the default row');
    await closeEditor(tester);
  });

  testWidgets('a hidden Play tool turns the pill off', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({'framePill': true}),
      'tool_hidden_v1': <String>['PlayPause'],
    });
    expect(_tile('PlayPause'), findsNothing, reason: 'the Play tool is hidden');
    expect(_pill, findsNothing, reason: 'no pill without a visible way to turn it off');
    await _select(tester, 'Brush'); // any setState books the save
    await closeEditor(tester);
    expect((await _stored())['framePill'], isFalse, reason: 'off for good, not only out of sight');
  });
}
