// The layer strip never shows a tile without its thumbnail. Switching to a frame whose layer
// thumbnails are not cached yet used to rebuild the strip first and fetch the thumbnails after,
// so every tile was an empty checkerboard for a screen frame or two. The presenter now fetches
// them with the canvas image, and the strip changes in one piece.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('switching frames never shows a blank layer tile (${size.width.toInt()} wide)', (tester) async {
      const locale = Locale('en');
      final dir = await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);

      // Three frames of three layers each.
      for (var n = 0; n < 2; n++) {
        await tester.tap(find.byTooltip(l.editorAddLayer));
        await settleReal(tester, rounds: 3);
      }
      for (var n = 0; n < 2; n++) {
        await tester.tap(find.byTooltip(l.cmdDuplicateFrame));
        await settleReal(tester, rounds: 3);
      }
      // Start the editor again on the same drawing: the thumbnail cache is empty, so each frame
      // switched to below is one whose layer thumbnails have never been fetched.
      await settleReal(tester, rounds: 6);
      await closeEditor(tester);
      await pumpEditor(tester, locale, size: size, reopen: dir);
      // The drawing is on disk already, so pumpEditor does not wait for the restore: do it here.
      for (var i = 0; i < 50 && find.text('3').evaluate().isEmpty; i++) {
        await settleReal(tester, rounds: 1);
      }
      await settleReal(tester, rounds: 6);

      // Every layer tile carries one eye icon; a tile whose thumbnail is there has a RawImage.
      final eyes = find.byIcon(Icons.visibility);
      int tiles() => eyes.evaluate().length;
      int thumbs() {
        final strip = find.ancestor(of: eyes.first, matching: find.byType(ListView)).first;
        return find.descendant(of: strip, matching: find.byType(RawImage)).evaluate().length;
      }

      expect(find.text('3'), findsOneWidget, reason: 'the drawing came back with its three frames');
      expect(tiles(), 3);
      expect(thumbs(), 3, reason: 'the strip is complete once the editor has settled');

      // Whichever frame the editor reopened on, at least two of these taps change the frame.
      for (final frame in const ['1', '2', '3']) {
        await tester.tap(find.text(frame));
        // Frame by frame, with real time in between for the decodes: no frame in which a tile
        // is on screen without its thumbnail.
        for (var step = 0; step < 16; step++) {
          await tester.pump(const Duration(milliseconds: 8));
          expect(thumbs(), tiles(), reason: 'frame $frame, screen frame $step after the tap');
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        }
        expect(tiles(), 3);
      }
      await closeEditor(tester);
    });
  }
}
