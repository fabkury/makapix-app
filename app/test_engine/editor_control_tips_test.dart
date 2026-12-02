// Control tips on the REAL editor (ADR 0056): the help band explains the control that was
// tapped last. A tap on a control with a HelpTopic puts its name and tip in the band; a tap on
// a tool tile, the current tool's included, brings the tool's own tip back.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/help_topics.dart';
import 'package:makapix_club/editor/tool_l10n.dart';
import 'package:makapix_club/editor/widgets/help_band.dart';
import 'package:makapix_club/editor/widgets/slow_symbol.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

const _en = Locale('en');
final _l = l10nFor(_en);
final _band = find.byKey(const ValueKey('editor-help-band'));
final _row = find.byKey(const ValueKey('editor-options-row'));
final _pill = find.byKey(const ValueKey('constrain-pill'));
Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder _inRow(Finder f) => find.descendant(of: _row, matching: f);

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
  await settleReal(tester, rounds: 1);
}

/// What the band reads: a control tip's "Name · tip", or a tool's tip.
String _bandText(WidgetTester tester) {
  final rich = find.descendant(of: _band, matching: find.byType(RichText));
  // The last one: an Icon in front of the text is a RichText too.
  return (rich.evaluate().last.widget as RichText).text.toPlainText();
}

String _tipOf(HelpTopic t) => helpTopicTooltip(_l, t);

void main() {
  testWidgets('a tapped control explains itself in the band; a tool tap brings the tool back',
      (tester) async {
    await pumpEditor(tester, _en, size: const Size(412, 915));

    await _select(tester, 'Move');
    expect(_bandText(tester), toolTip(_l, 'Move'));

    // The mode toggle: one tip per segment.
    await _tap(tester, _inRow(find.text(_l.optFrame)));
    expect(_bandText(tester), _tipOf(HelpTopic.moveFrame));
    await _tap(tester, _inRow(find.text(_l.optSelection)));
    expect(_bandText(tester), _tipOf(HelpTopic.moveSelection));
    await _tap(tester, _inRow(find.text(_l.optLayer)));
    expect(_bandText(tester), _tipOf(HelpTopic.moveLayer));

    await _tap(tester, _inRow(find.widgetWithText(FilterChip, _l.optWrap)));
    expect(_bandText(tester), _tipOf(HelpTopic.wrap));

    // The Slow chip is a symbol; the band gives it its word back, led by the same symbol.
    await _tap(tester, find.byKey(const ValueKey('slow-chip')));
    expect(_bandText(tester), _tipOf(HelpTopic.slow));
    expect(_bandText(tester), startsWith(_l.optSlow));
    expect(find.descendant(of: _band, matching: find.byType(SlowSymbol)), findsOneWidget);
    // Off again: the same tip stays (the band explains the control, not its state).
    await _tap(tester, find.byKey(const ValueKey('slow-chip')));
    expect(_bandText(tester), _tipOf(HelpTopic.slow));

    // Re-tapping the current tool brings its tip back.
    await _select(tester, 'Move');
    expect(_bandText(tester), toolTip(_l, 'Move'));

    // The Constrain pill explains the mode just entered.
    await tester.tap(_pill);
    await settleReal(tester, rounds: 1);
    expect(_bandText(tester), _tipOf(HelpTopic.constrainStraight));
    await tester.tap(_pill);
    await settleReal(tester, rounds: 1);
    expect(_bandText(tester), _tipOf(HelpTopic.constrainDiagonal));

    // Another tool clears it; the stroke chips explain themselves there.
    await _select(tester, 'Brush');
    expect(_bandText(tester), toolTip(_l, 'Brush'));
    await _tap(tester, find.byKey(const ValueKey('stroke-draft-chip')));
    expect(_bandText(tester), _tipOf(HelpTopic.draft));
    await _tap(tester, _inRow(find.widgetWithText(FilterChip, 'AA')));
    expect(_bandText(tester), _tipOf(HelpTopic.aa));
    await _tap(tester, _inRow(find.widgetWithIcon(FilterChip, Icons.gps_fixed)));
    expect(_bandText(tester), _tipOf(HelpTopic.precision));
    await _tap(tester, _inRow(find.widgetWithText(FilterChip, _l.optHold)));
    expect(_bandText(tester), _tipOf(HelpTopic.hold));
    // Precision off hides the Hold chip: its tip is replaced by the tapped chip's.
    await _tap(tester, _inRow(find.widgetWithIcon(FilterChip, Icons.gps_fixed)));
    expect(_bandText(tester), _tipOf(HelpTopic.precision));

    await closeEditor(tester);
  });

  testWidgets('the band keeps its height and brightens, then settles, on a control tip',
      (tester) async {
    await pumpEditor(tester, _en, size: const Size(412, 915));
    await _select(tester, 'Move');
    final before = tester.getSize(_band);

    await tester.ensureVisible(find.byKey(const ValueKey('slow-chip')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('slow-chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    Color tipColor() {
      final t = tester.widget<Text>(find.byKey(const ValueKey('help-band-control-tip')));
      return t.textSpan!.style!.color!;
    }

    expect(tester.getSize(_band), before, reason: 'the band never reflows the screen');
    expect(tipColor(), isNot(HelpBand.restColor), reason: 'bright right after the tap');
    await tester.pump(HelpBand.pulseDuration + const Duration(milliseconds: 50));
    expect(tipColor(), HelpBand.restColor, reason: 'settled');

    await closeEditor(tester);
  });
}
