// The Wrap tool on the REAL editor (ADR 0057, user request 2026-12-03): the one home of edge
// wrap. Its row-1 picks which edges of the canvas wrap for every tool that writes past an
// edge, its canvas is inert, and its row-3 tile wears a violet border while Wrap is on. The
// Move tool no longer carries a Wrap chip. It ships hidden on fresh installs, and Wrap turns
// off when the tool leaves row-3.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/help_topics.dart';
import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _mode = find.byKey(const ValueKey('wrap-mode'));
Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);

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

/// Taps a segment of the Wrap tool's mode toggle by its label.
Future<void> _pick(WidgetTester tester, String label) async {
  final seg = find.descendant(of: _mode, matching: find.text(label));
  await tester.ensureVisible(seg);
  await tester.pump();
  await tester.tap(seg);
  await settleReal(tester, rounds: 2);
}

ToolTile _wrapTile(WidgetTester tester) => tester.widget<ToolTile>(_tile('Wrap').first);

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

/// ☰ → View → Show/hide tools…, then a tap on the Wrap row; the sheet is left open.
Future<void> _toggleWrapInSheet(WidgetTester tester, {bool open = true}) async {
  if (open) {
    await tester.tap(find.byIcon(Icons.menu));
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.visibility_outlined).last);
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.checklist));
    await settleReal(tester, rounds: 9);
  }
  final row = find.widgetWithText(ListTile, 'Wrap');
  await tester.ensureVisible(row);
  await tester.pump();
  await tester.tap(row);
  await settleReal(tester, rounds: 4);
}

void main() {
  testWidgets('Wrap is hidden on a fresh install, and the Move tool carries no Wrap chip', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_tile('Brush'), findsWidgets);
    expect(_tile('Wrap'), findsNothing);
    await _select(tester, 'Move');
    expect(find.text('Wrap'), findsNothing, reason: 'the chip moved to the Wrap tool');
    await closeEditor(tester);
  });

  testWidgets('an install with a saved hidden set gets the Wrap tool in the grid', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    expect(_tile('Wrap'), findsWidgets);
    expect(_wrapTile(tester).active, isFalse);
    await closeEditor(tester);
  });

  testWidgets('the mode is set in the Wrap tool and its tile wears the violet border', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    final l = lookupAppLocalizations(const Locale('en'));
    await _select(tester, 'Wrap');
    expect(_mode, findsOneWidget);

    for (final (label, topic) in const [('H', HelpTopic.wrapH), ('V', HelpTopic.wrapV), ('Both', HelpTopic.wrapBoth)]) {
      await _pick(tester, label);
      final t = _wrapTile(tester);
      expect(t.active, isTrue, reason: 'mode $label');
      expect(t.activeColor, kWrapOnColor, reason: 'one color for every on-mode');
      expect(find.textContaining(helpTopicTip(l, topic), findRichText: true), findsWidgets,
          reason: 'the band explains mode $label');
    }
    expect(kMirrorModeColors, isNot(contains(kWrapOnColor)));

    // The canvas of the Wrap tool is inert.
    await tester.dragFrom(tester.getCenter(_canvas), const Offset(60, 0));
    await settleReal(tester, rounds: 2);

    // The mode holds while another tool draws: the tile stays lit.
    await _pick(tester, 'H');
    await _select(tester, 'Pencil');
    expect(_wrapTile(tester).active, isTrue);
    expect(_wrapTile(tester).selected, isFalse);
    await tester.dragFrom(tester.getCenter(_canvas), const Offset(40, 0));
    await settleReal(tester, rounds: 2);

    // Off clears the border.
    await _select(tester, 'Wrap');
    await _pick(tester, 'Off');
    expect(_wrapTile(tester).active, isFalse);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    final text = actions.join('\n');
    expect(text, contains('SetWrapMode(h)'));
    expect(text, contains('SetWrapMode(v)'));
    expect(text, contains('SetWrapMode(both)'));
    expect(text, isNot(contains('SelectTool(Wrap)')), reason: 'a shell-only tool');
    expect(text, isNot(contains('SetWrap(')), reason: 'the chip verb is retired');
    // The one stroke is the Pencil's, drawn under H.
    final down = actions.indexWhere((a) => a.contains('PointerDown'));
    expect(down, greaterThan(0));
    expect(actions.where((a) => a.contains('PointerDown')).length, 1, reason: 'the Wrap tool never draws');
    expect(actions.sublist(0, down).lastWhere((a) => a.contains('SetWrapMode(')), contains('SetWrapMode(h)'));
  });

  testWidgets('hiding the Wrap tool turns Wrap off and leaves the tool', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Wrap');
    await _pick(tester, 'Both');
    expect(_wrapTile(tester).active, isTrue);

    await _toggleWrapInSheet(tester); // hide
    await _toggleWrapInSheet(tester, open: false); // and show again: it comes back Off
    await tester.tapAt(const Offset(4, 4));
    await settleReal(tester, rounds: 9);

    expect(_tile('Wrap'), findsWidgets);
    expect(_wrapTile(tester).active, isFalse, reason: 'hiding switched Wrap off');
    expect(_wrapTile(tester).selected, isFalse, reason: 'hiding left the Wrap tool');
    expect(_mode, findsNothing);

    await closeEditor(tester);
    final last = _journalActions(dir).lastWhere((l) => l.contains('SetWrapMode('));
    expect(last, contains('SetWrapMode(off)'));
  });

  testWidgets('Alt+Q cycles the mode only while the Wrap tool is on row-3', (tester) async {
    Future<void> altQ() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settleReal(tester, rounds: 2);
    }

    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Pencil');
    expect(_wrapTile(tester).active, isFalse);
    await altQ();
    expect(_wrapTile(tester).active, isTrue);
    expect(find.text('Wrap H'), findsOneWidget, reason: 'a toast names the mode');
    await tester.pump(const Duration(seconds: 5)); // the toast
    await closeEditor(tester);

    // Hidden (the fresh-install default): the key does nothing.
    final dir = await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Pencil');
    await altQ();
    await closeEditor(tester);
    expect(_journalActions(dir).join('\n'), isNot(contains('SetWrapMode(h)')));
  });
}
