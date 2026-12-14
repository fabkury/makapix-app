// The Onion tool on the REAL editor (ADR 0087): onion skin is a tool with an options row, not
// a bare toggle. Its row-1 switches onion skin on for every tool and sets how the neighbor
// frames are ghosted (how many before and after, the opacity, Frame or Layer, Behind or In
// front, Tint), plus the Peek button that shows the frame before while it is held. Its canvas
// is inert, its tile is lit while onion skin is on, the settings are remembered and on/off is
// not, and none of it reaches the Journal. (What the ghosts look like is the engine's test:
// crates/engine/src/session/onion.rs.)
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/editor/help_topics.dart';
import 'package:makapix_club/editor/tool_settings_store.dart';
import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _on = find.byKey(const ValueKey('onion-on'));
final _scope = find.byKey(const ValueKey('onion-scope'));
final _placement = find.byKey(const ValueKey('onion-placement'));
final _tint = find.byKey(const ValueKey('onion-tint-chip'));
final _peek = find.byKey(const ValueKey('onion-peek'));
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

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settleReal(tester, rounds: 2);
}

Future<void> _pick(WidgetTester tester, Finder toggle, String label) =>
    _tap(tester, find.descendant(of: toggle, matching: find.text(label)));

ToolTile _onionTile(WidgetTester tester) => tester.widget<ToolTile>(_tile('Onion').first);

/// The number a stepper shows, read from between its minus and plus buttons.
int _stepper(WidgetTester tester, String prefix) {
  final row = tester.widget<Row>(find.ancestor(of: find.byKey(ValueKey('$prefix-minus')), matching: find.byType(Row)).first);
  final i = row.children.indexWhere((w) => w is SizedBox && w.child?.key == ValueKey('$prefix-minus'));
  return int.parse(((row.children[i + 1] as SizedBox).child as Text).data!);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

Future<Map<String, dynamic>> _storedSettings() async {
  final prefs = await SharedPreferences.getInstance();
  return jsonDecode(prefs.getString(kToolSettingsPref) ?? '{}') as Map<String, dynamic>;
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key, {bool alt = false}) async {
  if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(key);
  if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('the Onion tile selects a tool with an options row, and its tip shows', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(_onionTile(tester).active, isFalse);

    await _select(tester, 'Onion');
    expect(_onionTile(tester).selected, isTrue, reason: 'a tap selects the tool');
    expect(_onionTile(tester).active, isFalse, reason: 'and does not switch onion skin on by itself');
    expect(find.text(l.tipOnion), findsOneWidget);
    for (final f in [_on, _scope, _placement, _tint, _peek]) {
      expect(f, findsOneWidget);
    }

    await _pick(tester, _on, 'On');
    expect(_onionTile(tester).active, isTrue);

    // The canvas of the Onion tool is inert.
    await tester.dragFrom(tester.getCenter(_canvas), const Offset(60, 0));
    await settleReal(tester, rounds: 2);

    // Onion skin holds while another tool draws: the tile stays lit.
    await _select(tester, 'Pencil');
    expect(_onionTile(tester).active, isTrue);
    expect(_onionTile(tester).selected, isFalse);
    expect(_on, findsNothing);

    await _select(tester, 'Onion');
    await _pick(tester, _on, 'Off');
    expect(_onionTile(tester).active, isFalse);
    await closeEditor(tester);
  });

  testWidgets('every option has its control, and each shows its control tip', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    final l = lookupAppLocalizations(const Locale('en'));
    void band(HelpTopic t) =>
        expect(find.textContaining(helpTopicTip(l, t), findRichText: true), findsWidgets, reason: '$t');
    await _select(tester, 'Onion');
    await _pick(tester, _on, 'On');

    // Before and After: 0 to 3 each, and never both 0.
    expect(_stepper(tester, 'onion-prev'), 1);
    expect(_stepper(tester, 'onion-next'), 1);
    await _tap(tester, find.byKey(const ValueKey('onion-prev-plus')));
    await _tap(tester, find.byKey(const ValueKey('onion-prev-plus')));
    expect(_stepper(tester, 'onion-prev'), 3);
    band(HelpTopic.onionBefore);
    expect(tester.widget<TextButton>(find.byKey(const ValueKey('onion-prev-plus'))).onPressed, isNull, reason: '3 is the most');
    await _tap(tester, find.byKey(const ValueKey('onion-next-minus')));
    expect(_stepper(tester, 'onion-next'), 0);
    band(HelpTopic.onionAfter);
    for (var i = 0; i < 3; i++) {
      await _tap(tester, find.byKey(const ValueKey('onion-prev-minus')));
    }
    expect(_stepper(tester, 'onion-prev'), 0);
    expect(_stepper(tester, 'onion-next'), 1, reason: 'the other side comes back: on always shows a frame');

    await _pick(tester, _scope, 'Frame');
    band(HelpTopic.onionFrame);
    await _pick(tester, _scope, 'Layer');
    band(HelpTopic.onionLayer);
    await _pick(tester, _placement, 'In front');
    band(HelpTopic.onionFront);
    await _pick(tester, _placement, 'Behind');
    band(HelpTopic.onionBehind);
    expect(tester.widget<FilterChip>(_tint).selected, isTrue);
    await _tap(tester, _tint);
    expect(tester.widget<FilterChip>(_tint).selected, isFalse);
    band(HelpTopic.onionTint);
    await closeEditor(tester);
  });

  testWidgets('Peek shows the frame before while held, and is dimmed with one frame', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    final l = lookupAppLocalizations(const Locale('en'));
    await _select(tester, 'Onion');
    await tester.ensureVisible(_peek);
    await tester.pump();
    Color fill() => ((tester.widget<Container>(_peek).decoration! as BoxDecoration).color)!;
    final idle = fill();

    // One frame: nothing to look back at.
    var g = await tester.startGesture(tester.getCenter(_peek));
    await settleReal(tester, rounds: 2);
    expect(fill(), idle, reason: 'dimmed with a single frame');
    await g.up();
    await settleReal(tester, rounds: 1);

    // A second frame (the film strip's add button), then hold.
    await tester.tap(find.byTooltip(l.editorAddFrame));
    await settleReal(tester, rounds: 4);
    await tester.ensureVisible(_peek);
    await tester.pump();
    g = await tester.startGesture(tester.getCenter(_peek));
    await settleReal(tester, rounds: 2);
    expect(fill(), isNot(idle), reason: 'held');
    expect(find.textContaining(helpTopicTip(l, HelpTopic.onionPeek), findRichText: true), findsWidgets);
    await g.up();
    await settleReal(tester, rounds: 2);
    expect(fill(), idle, reason: 'let go');
    await closeEditor(tester);
  });

  testWidgets('the settings are remembered, on/off is not, and no Journal line is written', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Onion');
    await _pick(tester, _on, 'On');
    await _tap(tester, find.byKey(const ValueKey('onion-prev-plus')));
    await _pick(tester, _scope, 'Frame');
    await _pick(tester, _placement, 'In front');
    await _tap(tester, _tint);
    await _select(tester, 'Pencil');
    await tester.pump(const Duration(seconds: 2)); // the settings save
    await closeEditor(tester);

    final stored = await _storedSettings();
    expect(stored['onionPrev'], 2);
    expect(stored['onionNext'], 1);
    expect(stored['onionLayer'], isFalse);
    expect(stored['onionFront'], isTrue);
    expect(stored['onionTint'], isFalse);
    expect(stored.keys.where((k) => k.startsWith('onion')).toSet(),
        {'onionPrev', 'onionNext', 'onionOpacity', 'onionLayer', 'onionFront', 'onionTint'},
        reason: 'on/off is a view toggle and is not stored');
    expect(_journalActions(dir).where((a) => a.toLowerCase().contains('onion')), isEmpty,
        reason: 'onion skin is view state: not a verb, never journaled');

    await pumpEditor(tester, const Locale('en'), reopen: dir);
    expect(_onionTile(tester).active, isFalse, reason: 'the editor reopens with onion skin off');
    await _select(tester, 'Onion');
    expect(_stepper(tester, 'onion-prev'), 2);
    expect(tester.widget<FilterChip>(_tint).selected, isFalse);
    expect(tester.widget<ToggleButtons>(find.descendant(of: _scope, matching: find.byType(ToggleButtons))).isSelected,
        [true, false]);
    expect(tester.widget<ToggleButtons>(find.descendant(of: _placement, matching: find.byType(ToggleButtons))).isSelected,
        [false, true]);
    await closeEditor(tester);
  });

  testWidgets('N switches onion skin with any tool, Alt+N selects the tool', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Pencil');
    await _key(tester, LogicalKeyboardKey.keyN);
    expect(_onionTile(tester).active, isTrue);
    expect(_onionTile(tester).selected, isFalse, reason: 'the Pencil is still the tool');
    await _key(tester, LogicalKeyboardKey.keyN);
    expect(_onionTile(tester).active, isFalse);
    await _key(tester, LogicalKeyboardKey.keyN, alt: true);
    expect(_onionTile(tester).selected, isTrue);
    expect(_on, findsOneWidget);
    await closeEditor(tester);
  });

  testWidgets('hiding the Onion tool turns onion skin off and leaves the tool', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Onion');
    await _pick(tester, _on, 'On');

    await tester.tap(find.byIcon(Icons.menu));
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.visibility_outlined).last);
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.checklist));
    await settleReal(tester, rounds: 9);
    final row = find.widgetWithText(ListTile, 'Onion skin');
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(row); // hide, then show again: it comes back off
      await tester.pump();
      await tester.tap(row);
      await settleReal(tester, rounds: 4);
    }
    await tester.tapAt(const Offset(4, 4));
    await settleReal(tester, rounds: 9);

    expect(_onionTile(tester).active, isFalse, reason: 'hiding switched onion skin off');
    expect(_onionTile(tester).selected, isFalse, reason: 'hiding left the Onion tool');
    expect(_on, findsNothing);
    await closeEditor(tester);
  });
}
