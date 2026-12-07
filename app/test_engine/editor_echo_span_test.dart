// The Echo tool's frame span on the REAL editor (ADR 0049): three on/off segments, This frame,
// Before and After, lit in any combination but never none. Before dims on the first frame and
// After on the last; a dimmed segment keeps its state and takes no taps. The engine's own tests
// cover which frames a span runs on; this checks the wiring: the span word each tap sends, and
// that a span holding no frame sends nothing.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);

/// Every `Echo(...)` call the journal recorded, in order.
List<String> _echoes(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          for (final l in f.readAsLinesSync().where((l) => l.startsWith('+')))
            for (final m in RegExp(r'Echo[(][^)]*[)]').allMatches(l)) m.group(0)!,
    ];

void main() {
  testWidgets('Echo: This frame, Before and After combine, dim at the ends, and never all go dark', (tester) async {
    const locale = Locale('en');
    final dir = await pumpEditor(tester, locale, prefs: {
      'tool_hidden_v1': <String>[],
      'tool_hidden_arrived_v1': kHiddenOnArrivalTools.toList(),
    });
    final l = l10nFor(locale);

    Future<void> select(String dsl) async {
      await tester.ensureVisible(_tile(dsl).first);
      await tester.pump();
      await tester.tap(_tile(dsl).first);
      await settleReal(tester, rounds: 2);
    }

    Future<void> goToFrame(int n) async {
      await tester.tap(find.text('$n').first);
      await settleReal(tester, rounds: 4);
    }

    final toggle = find.descendant(of: find.byKey(const ValueKey('echo-span')), matching: find.byType(ToggleButtons));
    List<bool> lit() => tester.widget<ToggleButtons>(toggle).isSelected;
    bool dim(int i) => tester.widget<Opacity>(find.byKey(ValueKey('echo-span-$i'))).opacity < 1;
    Future<void> seg(int i) async {
      await tester.ensureVisible(find.byKey(ValueKey('echo-span-$i')));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('echo-span-$i')));
      await settleReal(tester, rounds: 2);
    }

    Future<void> swatch() async {
      await tester.ensureVisible(find.byKey(const ValueKey('echo-swatch-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('echo-swatch-0')));
      await settleReal(tester, rounds: 3);
    }

    // Three frames, and one recorded operation to echo.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip(l.editorAddFrame));
      await settleReal(tester, rounds: 3);
    }
    // A Flip of an empty layer is a no-op that arms nothing (ADR 0079): draw a pixel first.
    await select('Pencil');
    await tester.tap(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter));
    await settleReal(tester, rounds: 3);
    await select('Flip');
    await tester.tap(find.text(l.optFlipH));
    await settleReal(tester, rounds: 3);
    await select('Echo');
    expect(find.text(l.optEchoBefore), findsOneWidget);
    expect(find.text(l.optEchoAfter), findsOneWidget);

    // The middle frame: nothing is dimmed, and This frame alone is lit.
    await goToFrame(2);
    expect(lit(), [true, false, false]);
    expect([dim(0), dim(1), dim(2)], [false, false, false]);
    await swatch(); // Echo(0, layer)

    // The only lit segment stays lit.
    await seg(0);
    expect(lit(), [true, false, false]);

    // Before joins This frame; then This frame leaves.
    await seg(1);
    expect(lit(), [true, true, false]);
    await swatch(); // before+this
    await seg(0);
    expect(lit(), [false, true, false]);
    await swatch(); // before
    await seg(1);
    expect(lit(), [false, true, false], reason: 'one always stays on');

    // The first frame: Before dims, keeps its state, takes no taps, and has nothing to run on.
    await goToFrame(1);
    expect([dim(0), dim(1), dim(2)], [false, true, false]);
    expect(lit(), [false, true, false]);
    await seg(1);
    expect(lit(), [false, true, false]);
    await swatch(); // nothing is sent
    await seg(2);
    expect(lit(), [false, true, true]);
    await swatch(); // after: the dimmed Before adds nothing

    // Back in the middle, Before + After is every other frame.
    await goToFrame(2);
    expect([dim(0), dim(1), dim(2)], [false, false, false]);
    await swatch(); // before+after

    // The last frame: After dims.
    await goToFrame(3);
    expect([dim(0), dim(1), dim(2)], [false, false, true]);
    await seg(0);
    expect(lit(), [true, true, true]);
    await swatch(); // before+this

    await closeEditor(tester);
    expect(_echoes(dir), [
      'Echo(0, layer)',
      'Echo(0, layer, before+this)',
      'Echo(0, layer, before)',
      'Echo(0, layer, after)',
      'Echo(0, layer, before+after)',
      'Echo(0, layer, before+this)',
    ]);
  });
}
