// The Size / Width ranges on the REAL editor (user request 2026-11-28): the brush Size slider
// spans 1–64 and the figure Width slider 1–32, both geared 9× and both typing up to 255; a typed
// value above the slider pins the thumb at its right end; the Outline stepper walks 1–8 and its
// number types up to 64.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Slider _slider(WidgetTester tester) => tester.widget<Slider>(find.byType(Slider).first);

/// The number shown by the row-1 label that starts with [name] ("Size 12" → 12).
int _labelValue(WidgetTester tester, String name) {
  final label = tester.widget<Text>(find.textContaining(RegExp('^$name \\d+\$')).first);
  return int.parse(label.data!.split(' ').last);
}

/// Taps the label that starts with [name], types [value] and confirms.
Future<void> _typeValue(WidgetTester tester, Finder label, String value, {required String range}) async {
  await tester.ensureVisible(label);
  await tester.pump();
  await tester.tap(label);
  await settleReal(tester, rounds: 2);
  expect(find.text(range), findsOneWidget, reason: 'the dialog names the typed range');
  await tester.enterText(find.byType(TextField), value);
  await tester.tap(find.text('OK'));
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('Size drags 1 to 64 at 9x and types up to 255', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Brush');

    expect(_slider(tester).min, 1);
    expect(_slider(tester).max, 64);
    expect(_labelValue(tester, 'Size'), 1);

    // 90 px of finger travel, less the 18 px of touch slop, over a 72 px track geared 9x:
    // 72 / 9 / 72 × 63 = 7 steps (the old 6x gearing over the same range would give 10.5).
    await tester.drag(find.byType(Slider).first, const Offset(90, 0), warnIfMissed: false);
    await settleReal(tester, rounds: 2);
    expect(_labelValue(tester, 'Size'), closeTo(8, 1));

    // A far drag stops at the slider's own maximum.
    await tester.drag(find.byType(Slider).first, const Offset(900, 0), warnIfMissed: false);
    await settleReal(tester, rounds: 2);
    expect(_labelValue(tester, 'Size'), 64);

    // The typed path reaches 255, and clamps there.
    await _typeValue(tester, find.text('Size 64'), '200', range: 'Value (1 – 255)');
    expect(_labelValue(tester, 'Size'), 200);
    expect(_slider(tester).value, 64, reason: 'the thumb pins at the right end');

    // Pushing further right leaves the typed value alone...
    await tester.drag(find.byType(Slider).first, const Offset(60, 0), warnIfMissed: false);
    await settleReal(tester, rounds: 2);
    expect(_labelValue(tester, 'Size'), 200);
    // ...and a drag to the left resumes from the slider's maximum.
    await tester.drag(find.byType(Slider).first, const Offset(-90, 0), warnIfMissed: false);
    await settleReal(tester, rounds: 2);
    expect(_labelValue(tester, 'Size'), closeTo(57, 1));

    await _typeValue(tester, find.textContaining(RegExp(r'^Size \d+$')), '999', range: 'Value (1 – 255)');
    expect(_labelValue(tester, 'Size'), 255);

    await closeEditor(tester);
  });

  testWidgets('Width drags 1 to 32 and types up to 255', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _select(tester, 'Line');

    expect(_slider(tester).min, 1);
    expect(_slider(tester).max, 32);

    await tester.drag(find.byType(Slider).first, const Offset(900, 0), warnIfMissed: false);
    await settleReal(tester, rounds: 2);
    expect(_labelValue(tester, 'Width'), 32);

    await _typeValue(tester, find.text('Width 32'), '120', range: 'Value (1 – 255)');
    expect(_labelValue(tester, 'Width'), 120);
    expect(_slider(tester).value, 32);

    await closeEditor(tester);
  });

  testWidgets('the Outline stepper walks 1 to 8 and its number types up to 64', (tester) async {
    // Outline is hidden by default; an explicit (non-empty) hidden list shows it.
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>['SelectLayer'],
    });
    await _select(tester, 'Outline');

    final value = find.byKey(const ValueKey('outline-width-value'));
    final plus = find.widgetWithText(ElevatedButton, '+');
    final minus = find.widgetWithText(ElevatedButton, '−');
    String shown() => tester.widget<Text>(find.descendant(of: value, matching: find.byType(Text))).data!;
    bool enabled(Finder f) => tester.widget<ElevatedButton>(f).onPressed != null;

    expect(shown(), '1 px');
    expect(enabled(minus), isFalse);
    await tester.ensureVisible(plus);
    for (var i = 0; i < 7; i++) {
      await tester.tap(plus);
      await tester.pump();
    }
    expect(shown(), '8 px');
    expect(enabled(plus), isFalse, reason: 'the stepper stops at 8');

    await _typeValue(tester, value, '20', range: 'Value (1 – 64)');
    expect(shown(), '20 px');
    expect(enabled(plus), isFalse);
    await tester.ensureVisible(minus);
    await tester.tap(minus);
    await tester.pump();
    expect(shown(), '19 px', reason: 'the minus button steps down from a typed value');

    await _typeValue(tester, value, '500', range: 'Value (1 – 64)');
    expect(shown(), '64 px');

    await closeEditor(tester);
  });

  testWidgets('the Outline All layers chip changes the label and the verb Apply sends', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>['SelectLayer'],
    });
    await _select(tester, 'Outline');

    final chip = find.byKey(const ValueKey('outline-all-layers'));
    final apply = find.text('Apply');
    Future<void> tapApply() async {
      await tester.ensureVisible(apply);
      await tester.pump();
      await tester.tap(apply);
      await settleReal(tester, rounds: 2);
    }

    List<String> outlines() => [
          for (final f in dir.listSync(recursive: true))
            if (f is File && f.path.endsWith('journal.mkpxj'))
              ...f.readAsLinesSync().where((l) => l.startsWith('+') && l.contains('Outline(')),
        ];

    expect(tester.widget<FilterChip>(chip).selected, isFalse, reason: 'Layer is the default');
    expect(find.text('Outline layer'), findsOneWidget);
    await tapApply();

    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    expect(tester.widget<FilterChip>(chip).selected, isTrue);
    expect(find.text('Outline all layers'), findsOneWidget);
    expect(find.text('Outline layer'), findsNothing);

    await tapApply();
    // The journal reaches disk when the editor closes.
    await closeEditor(tester);
    final sent = outlines();
    expect(sent, hasLength(2), reason: '$sent');
    expect(sent[0], endsWith(',1)'), reason: 'the Layer source keeps the four-argument verb');
    expect(sent[1], endsWith(',1,all_layers)'));
  });
}
