// The smaller-copy dialog of File → Open (ADR 0093) without the engine: the sizes it offers, and that
// it fits a small phone in every language whatever brought it up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/dialogs/smaller_copy_dialog.dart';
import 'package:makapix_club/engine_ffi.dart' show ImportShrink;

import 'l10n/l10n_test_support.dart';

const _budget = 320 * 1024 * 1024;

void main() {
  test('it offers up to the canvas limit and opens on what is sure to fit', () {
    expect(smallerCopyMax(4000, 3000), (w: 2364, h: 1773));
    expect(smallerCopyStart(4000, 3000, 1, _budget), (w: 2364, h: 1773));
    // Allowed as a canvas, but 100 frames of it are estimated at 1.6 GB.
    expect(smallerCopyMax(2048, 2048), (w: 2048, h: 2048));
    final s = smallerCopyStart(2048, 2048, 100, _budget);
    expect(s.w * s.h * 4 * 100, lessThanOrEqualTo(_budget));
    expect((s.w + 8) * (s.h + 8) * 4 * 100, greaterThan(_budget * 0.98));
    // A long thin strip, and the most frames there can be.
    expect(smallerCopyStart(4096, 1, 1024, 1024 * 1024).h, 1);
  });

  for (final locale in allLocales) {
    testWidgets('it fits a small phone — $locale', (tester) async {
      final l = l10nFor(locale);
      await pumpLocalized(tester, locale, const SizedBox.expand(), size: const Size(320, 568));
      final context = tester.element(find.byType(SizedBox).first);
      for (final (w, h, frames, failed) in const [
        (4000, 3000, 1, null),
        (2048, 2048, 121, null),
        (2048, 2048, 121, SmallerCopy(2048, 2048, ImportShrink.smooth)),
      ]) {
        void Function(int)? set;
        final answer = showSmallerCopyDialog(context,
            srcW: w,
            srcH: h,
            frames: frames,
            memBudget: _budget,
            failed: failed,
            editNumber: (_, _, _, s) => set = s);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(l.smallerCopyOpen), findsOneWidget);
        if (failed != null) expect(find.text(l.smallerCopyFailed(2048, 2048)), findsOneWidget);
        if (frames > 1) {
          // Above the estimate it can still be tried.
          await tester.ensureVisible(find.byType(FittedBox).first);
          await tester.tap(find.byType(FittedBox).first);
          set!(2048);
          await tester.pumpAndSettle();
          expect(find.text(l.smallerCopyTry), findsOneWidget);
        }
        await tester.tap(find.text(frames > 1 ? l.smallerCopyTry : l.smallerCopyOpen));
        await tester.pumpAndSettle();
        final r = (await answer)!;
        expect((r.w, r.h, r.shrink), (frames > 1 ? 2048 : 2364, frames > 1 ? 2048 : 1773, ImportShrink.smooth));
      }
    });
  }
}
