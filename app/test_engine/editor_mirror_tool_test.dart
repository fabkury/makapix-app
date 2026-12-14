// The Mirror tool on the REAL editor (ADR 0054, user request 2026-12-02): the one home of
// mirror drawing. Its row-1 picks the mode for every mirroring tool, its canvas drag moves the
// axis, and its row-3 tile wears a border in the mode's color while mirroring is on. No other
// tool carries a Mirror chip any more. It ships hidden on fresh installs, and mirroring turns
// off when the tool leaves row-3.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _mode = find.byKey(const ValueKey('mirror-mode'));
final _recenter = find.byKey(const ValueKey('mirror-recenter'));
final _readout = find.byKey(const ValueKey('mirror-axis-readout'));
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);
Finder get _axisLines => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is SymmetryAxisPainter);

/// Every tool shown: the install has been through hide-on-arrival already.
final _shown = <String, Object>{
  'tool_hidden_v1': <String>[],
  'tool_hidden_arrived_v1': kHiddenOnArrivalTools.toList(),
};

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

/// Taps a segment of the Mirror tool's mode toggle by its label.
Future<void> _pick(WidgetTester tester, String label) async {
  final seg = find.descendant(of: _mode, matching: find.text(label));
  await tester.ensureVisible(seg);
  await tester.pump();
  await tester.tap(seg);
  await settleReal(tester, rounds: 2);
}

ToolTile _mirrorTile(WidgetTester tester) => tester.widget<ToolTile>(_tile('Mirror').first);

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

/// ☰ → View → Show/hide tools…, then a tap on the Mirror row; the sheet is left open.
Future<void> _toggleMirrorInSheet(WidgetTester tester, {bool open = true}) async {
  if (open) {
    await tester.tap(find.byIcon(Icons.menu));
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.visibility_outlined).last);
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.checklist));
    await settleReal(tester, rounds: 9);
  }
  final row = find.widgetWithText(ListTile, 'Mirror');
  await tester.ensureVisible(row);
  await tester.pump();
  await tester.tap(row);
  await settleReal(tester, rounds: 4);
}

void main() {
  testWidgets('Mirror is hidden on a fresh install, and no tool carries a Mirror chip', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_tile('Brush'), findsWidgets);
    expect(_tile('Mirror'), findsNothing);
    for (final dsl in ['Pencil', 'Brush', 'Line']) {
      await _select(tester, dsl);
      expect(find.text('Mirror'), findsNothing, reason: '$dsl has no Mirror chip');
    }
    await closeEditor(tester);
  });

  testWidgets('an install with a saved hidden set gets the Mirror tool in the grid', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    expect(_tile('Mirror'), findsWidgets);
    expect(_mirrorTile(tester).active, isFalse);
    await closeEditor(tester);
  });

  testWidgets('the mode is set in the Mirror tool and its tile wears the mode color', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Mirror');
    expect(_mode, findsOneWidget);
    expect(_readout, findsNothing, reason: 'no axis while mirroring is off');

    for (final (label, mode) in const [('H', 1), ('V', 2), ('Both', 3)]) {
      await _pick(tester, label);
      final t = _mirrorTile(tester);
      expect(t.active, isTrue);
      expect(t.activeColor, kMirrorModeColors[mode], reason: 'mode $label');
    }
    expect({for (final c in kMirrorModeColors) c}.length, 4, reason: 'one color per mode');

    // The mode holds while another tool draws: the tile stays lit and the axis lines show.
    await _pick(tester, 'H');
    await _select(tester, 'Pencil');
    expect(_mirrorTile(tester).active, isTrue);
    expect(_mirrorTile(tester).activeColor, kMirrorModeColors[1]);
    expect(_mirrorTile(tester).selected, isFalse);
    expect(_axisLines, findsOneWidget);

    // Off clears the border.
    await _select(tester, 'Mirror');
    await _pick(tester, 'Off');
    expect(_mirrorTile(tester).active, isFalse);
    expect(_axisLines, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir).join('\n');
    expect(actions, contains('SetSymmetry(h,c,c)'));
    expect(actions, contains('SetSymmetry(both,c,c)'));
    expect(actions, isNot(contains('SelectTool(Mirror)')), reason: 'a shell-only tool');
  });

  testWidgets('a canvas drag in the Mirror tool moves the axis; Recenter puts it back', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Mirror');
    final center = tester.getCenter(_canvas);

    // With mirroring off the canvas does nothing at all.
    await tester.dragFrom(center, const Offset(60, 0));
    await settleReal(tester, rounds: 2);

    await _pick(tester, 'H');
    String readout() => tester.widget<Text>(_readout).data!;
    final centered = readout();
    expect(centered, startsWith('x '));
    expect(tester.widget<ElevatedButton>(find.descendant(of: _recenter, matching: find.byType(ElevatedButton))).onPressed,
        isNull, reason: 'nothing to recenter yet');

    await tester.dragFrom(center, const Offset(60, 0));
    await settleReal(tester, rounds: 2);
    expect(readout(), isNot(centered));

    await tester.tap(_recenter);
    await settleReal(tester, rounds: 2);
    expect(readout(), centered);

    await closeEditor(tester);
    final actions = _journalActions(dir).join('\n');
    expect(actions, isNot(contains('PointerDown')), reason: 'the Mirror tool never draws');
    expect(RegExp(r'SetSymmetry\(h,\d+,c\)').hasMatch(actions), isTrue, reason: 'the moved axis was sent');
  });

  testWidgets('the eye chip hides the axis line from the drawing tools; mirroring stays on', (tester) async {
    // ADR 0089 (a request from the user Monster, 2026-12-14).
    final chip = find.byKey(const ValueKey('mirror-line-chip'));
    SymmetryAxisPainter painter() => tester.widget<CustomPaint>(_axisLines).painter! as SymmetryAxisPainter;

    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Mirror');
    await _pick(tester, 'H');
    expect(tester.widget<FilterChip>(chip).selected, isTrue, reason: 'the line shows by default');
    expect(painter().faint, isFalse);

    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await settleReal(tester, rounds: 2);
    expect(tester.widget<FilterChip>(chip).selected, isFalse);
    expect(find.textContaining('Axis line', findRichText: true), findsWidgets, reason: 'its control tip');
    // The Mirror tool keeps a faint line: it is what the canvas drag moves.
    expect(_axisLines, findsOneWidget);
    expect(painter().faint, isTrue);
    expect(painter().moving, isTrue);

    // A drawing tool: no line, and the tile still says mirroring is on.
    await _select(tester, 'Pencil');
    expect(_axisLines, findsNothing);
    expect(_mirrorTile(tester).active, isTrue);
    expect(_mirrorTile(tester).activeColor, kMirrorModeColors[1]);

    // The chip back on brings the line back.
    await _select(tester, 'Mirror');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await settleReal(tester, rounds: 2);
    await _select(tester, 'Pencil');
    expect(_axisLines, findsOneWidget);
    expect(painter().faint, isFalse);

    await closeEditor(tester);
    final sym = _journalActions(dir).where((l) => l.contains('SetSymmetry(')).toList();
    expect(sym.last, contains('SetSymmetry(h,'), reason: 'the chip never touched the mode');
  });

  testWidgets('hiding the Mirror tool turns mirroring off and leaves the tool', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Mirror');
    await _pick(tester, 'V');
    expect(_mirrorTile(tester).active, isTrue);

    await _toggleMirrorInSheet(tester); // hide
    await _toggleMirrorInSheet(tester, open: false); // and show again: it comes back Off
    await tester.tapAt(const Offset(4, 4));
    await settleReal(tester, rounds: 9);

    expect(_tile('Mirror'), findsWidgets);
    expect(_mirrorTile(tester).active, isFalse, reason: 'hiding switched mirroring off');
    expect(_mirrorTile(tester).selected, isFalse, reason: 'hiding left the Mirror tool');
    expect(_mode, findsNothing);
    expect(_axisLines, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    final last = actions.lastWhere((l) => l.contains('SetSymmetry('));
    expect(last, contains('SetSymmetry(off,'));
  });

  testWidgets('J cycles the mode only while the Mirror tool is on row-3', (tester) async {
    // Shown: J cycles from any tool, and the tile shows it.
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Pencil');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settleReal(tester, rounds: 2);
    expect(_mirrorTile(tester).activeColor, kMirrorModeColors[1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settleReal(tester, rounds: 2);
    expect(_mirrorTile(tester).activeColor, kMirrorModeColors[2]);
    await tester.pump(const Duration(seconds: 5)); // the toasts
    await closeEditor(tester);

    // Hidden (the fresh-install default): J does nothing.
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Pencil');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settleReal(tester, rounds: 2);
    expect(_axisLines, findsNothing);
    await closeEditor(tester);
    expect(_journalActions(dir).join('\n'), isNot(contains('SetSymmetry(h')));
  });
}
