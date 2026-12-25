// Remembered tool settings on the REAL editor (ADR 0068, user request 2026-12-05): no tool
// option is session-only. The selected tool and the options of every tool come back after the
// editor is closed and opened again; damaged stored text opens on the defaults; and
// ☰ → View → Reset tool settings puts everything back.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

const _pref = 'editor.toolSettings_v1';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

bool _selected(WidgetTester tester, String dsl) => tester.widget<ToolTile>(_tile(dsl).first).selected;

/// The number shown by the row-1 label that starts with [name] ("Size 12" → 12).
int _labelValue(WidgetTester tester, String name) {
  final label = tester.widget<Text>(find.textContaining(RegExp('^$name \\d+\$')).first);
  return int.parse(label.data!.split(' ').last);
}

Future<void> _typeSize(WidgetTester tester, String value) async {
  final label = find.textContaining(RegExp(r'^Size \d+$')).first;
  await tester.ensureVisible(label);
  await tester.pump();
  await tester.tap(label);
  await settleReal(tester, rounds: 2);
  await tester.enterText(find.byType(TextField), value);
  await tester.tap(find.text('OK'));
  await settleReal(tester, rounds: 2);
}

/// Every line of every journal under [dir].
List<String> _journalLines(Directory dir) => [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('journal.mkpxj')) ...f.readAsLinesSync(),
    ];

void main() {
  testWidgets('the tool and its options come back after a relaunch', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    expect(_selected(tester, 'Pencil'), isTrue, reason: 'a fresh install opens on the Pencil');

    await _select(tester, 'Brush');
    await _typeSize(tester, '12');
    await _select(tester, 'Eraser');
    expect(_labelValue(tester, 'Size'), 6, reason: 'the Eraser keeps its own size');
    await closeEditor(tester);

    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(_pref)!) as Map;
    expect(stored['tool'], 'Eraser');
    expect((stored['sizeByTool'] as Map)['Brush'], 12);

    await pumpEditor(tester, const Locale('en'), reopen: dir);
    expect(_selected(tester, 'Eraser'), isTrue, reason: 'the editor reopens on the tool it was left on');
    expect(_labelValue(tester, 'Size'), 6);
    await _select(tester, 'Brush');
    expect(_labelValue(tester, 'Size'), 12, reason: 'the Brush size was not remembered');
    await closeEditor(tester);

    // The Journal of the reopened session starts from the remembered tool, so a Replay draws
    // with what the artist drew with.
    expect(_journalLines(dir).any((l) => l.contains('SelectTool(Eraser)')), isTrue);
  });

  testWidgets('stored settings are applied, and bad values fall back', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({
        'tool': 'Brush',
        'sizeByTool': {'Brush': 9000, 'NoSuchTool': 4},
        'shapeKind': 'Hexagon',
        'eraseIntensity': 'strong',
      }),
    });
    expect(_selected(tester, 'Brush'), isTrue);
    expect(_labelValue(tester, 'Size'), 255, reason: 'an out-of-range size clamps');
    await closeEditor(tester);
  });

  testWidgets('damaged stored text opens on the defaults', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {_pref: '{"tool": "Bru'});
    expect(_selected(tester, 'Pencil'), isTrue);
    await closeEditor(tester);
  });

  testWidgets('the primary color and its swap partner come back', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({'primary': '#FF0000FF', 'previousPrimary': '#00FF0080'}),
    });
    await _select(tester, 'Brush'); // a change, so the settings are stored again on close
    await closeEditor(tester);

    // The editor reads the primary back from the engine at every refresh: a restored color
    // that never reached the engine would be stored as black here.
    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(_pref)!) as Map;
    expect(stored['primary'], '#FF0000FF');
    expect(stored['previousPrimary'], '#00FF0080');
    // The Journal starts from it, so a Replay draws in the color the artist drew in.
    expect(_journalLines(dir).any((l) => l.contains('SetPrimaryColor(#FF0000FF)')), isTrue);
  });

  testWidgets('a bad stored primary color keeps black', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({'tool': 'Brush', 'primary': 'red', 'previousPrimary': 7}),
    });
    await _select(tester, 'Eraser');
    await closeEditor(tester);
    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(_pref)!) as Map;
    expect(stored['primary'], '#000000FF');
    expect(stored['previousPrimary'], '#FFFFFFFF');
  });

  testWidgets('Reset tool settings goes back to the defaults', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      _pref: jsonEncode({
        'tool': 'Brush',
        'sizeByTool': {'Brush': 20},
        'primary': '#FF0000FF',
        'grid': true,
      }),
      'editor.aa_v1': true,
    });
    expect(_selected(tester, 'Brush'), isTrue);
    expect(_labelValue(tester, 'Size'), 20);

    await tester.tap(find.byIcon(Icons.menu));
    await settleReal(tester, rounds: 9);
    await tester.tap(find.byIcon(Icons.visibility_outlined).last);
    await settleReal(tester, rounds: 9);
    final row = find.byIcon(Icons.restart_alt);
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await settleReal(tester, rounds: 4);
    expect(find.text('Reset tool settings?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reset-tool-settings-confirm')));
    await settleReal(tester, rounds: 9);

    expect(_selected(tester, 'Pencil'), isTrue);
    await _select(tester, 'Brush');
    expect(_labelValue(tester, 'Size'), 1);
    await closeEditor(tester);

    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString(_pref)!) as Map;
    expect(stored['sizeByTool'], isEmpty);
    expect(stored['primary'], '#000000FF', reason: 'the reset goes back to black');
    expect(stored['grid'], isTrue, reason: 'the Grid is a view choice, not a tool setting');
    expect(prefs.getBool('editor.aa_v1'), isFalse);
  });
}
