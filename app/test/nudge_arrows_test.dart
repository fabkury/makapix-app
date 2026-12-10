// NudgeArrows: the four ±1 px arrows of the Crop and Place pages and of the editor's tool
// options row. A tap nudges once; a held arrow repeats, speeds up after two seconds, and is
// bracketed by onHoldStart/onHoldEnd so the owner can make the run one undo step (2026-12-10).
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/dialogs/crop_dialog.dart';

import 'l10n/l10n_test_support.dart';

void main() {
  final log = <String>[];
  Widget arrows({bool brackets = true}) => Scaffold(
        body: Center(
          child: NudgeArrows(
            large: true,
            onNudge: (dx, dy) => log.add('$dx,$dy'),
            onHoldStart: brackets ? () => log.add('start') : null,
            onHoldEnd: brackets ? () => log.add('end') : null,
          ),
        ),
      );
  final right = find.byIcon(Icons.keyboard_arrow_right);

  setUp(log.clear);

  testWidgets('a tap nudges once, with no hold brackets', (tester) async {
    await pumpLocalized(tester, const Locale('en'), arrows());
    await tester.tap(right);
    await tester.pump();
    expect(log, ['1,0']);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump();
    expect(log, ['1,0', '0,-1']);
  });

  testWidgets('a held arrow repeats inside one start/end pair and shows no tooltip', (tester) async {
    await pumpLocalized(tester, const Locale('en'), arrows());
    final g = await tester.startGesture(tester.getCenter(right));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
    expect(log, ['start', '1,0']);
    for (var i = 0; i < 3; i++) {
      await tester.pump(NudgeArrows.repeatInterval);
    }
    expect(log, ['start', '1,0', '1,0', '1,0', '1,0']);
    // The tooltip is hover-only: its own long-press recognizer used to win the arena on touch,
    // so a held arrow showed the tooltip and never repeated.
    expect(find.text('Right 1 px (hold to repeat)'), findsNothing);
    await g.up();
    await tester.pump();
    expect(log.last, 'end');
    expect(log.where((e) => e == 'start' || e == 'end'), ['start', 'end']);
    // Lifting stops the repeat and does not also fire the tap.
    final n = log.length;
    await tester.pump(const Duration(seconds: 1));
    expect(log.length, n);
  });

  testWidgets('the repeat speeds up after two seconds of holding', (tester) async {
    await pumpLocalized(tester, const Locale('en'), arrows(brackets: false));
    final g = await tester.startGesture(tester.getCenter(right));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
    Future<int> stepsIn(Duration d) async {
      final before = log.length;
      // One pump per millisecond tick of the fast interval, so every chained timer fires.
      for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 11)) {
        await tester.pump(const Duration(milliseconds: 11));
      }
      return log.length - before;
    }

    final slow = await stepsIn(const Duration(milliseconds: 660)); // ~10 at 66 ms
    expect(slow, inInclusiveRange(9, 11));
    await stepsIn(const Duration(milliseconds: 1500)); // past NudgeArrows.fastAfter
    final fast = await stepsIn(const Duration(milliseconds: 660)); // ~20 at 33 ms
    expect(fast, inInclusiveRange(18, 21));
    await g.up();
    await tester.pump();
  });

  testWidgets('arrows that leave the tree mid-hold still end the hold, once', (tester) async {
    await pumpLocalized(tester, const Locale('en'), arrows());
    final g = await tester.startGesture(tester.getCenter(right));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
    expect(log, ['start', '1,0']);
    await pumpLocalized(tester, const Locale('en'), const SizedBox());
    await tester.pump();
    expect(log.where((e) => e == 'end').length, 1);
    final n = log.length;
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(log.length, n);
  });
}
