// A document that is loaded (here: the drawing restored when the editor starts again) opens on
// the frame and the layer it was saved with. Both strips start at their beginning, so each has
// to scroll its active tile into view; otherwise the artist cannot tell which frame is active
// without scrolling through the whole animation.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a restored drawing shows its active frame and layer in the strips (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      final dir = await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);

      // 30 frames, then 20 layers on the last one: the active frame and the active layer both
      // end up far past the first screenful of their strips.
      for (var n = 2; n <= 30; n++) {
        await tester.tap(find.byTooltip(l.editorAddFrame));
        await tester.pump();
        await settleReal(tester, rounds: 3);
      }
      for (var n = 2; n <= 20; n++) {
        await tester.tap(find.byTooltip(l.editorAddLayer));
        await tester.pump();
        await settleReal(tester, rounds: 3);
      }
      await settleReal(tester, rounds: 6);
      await closeEditor(tester);

      await pumpEditor(tester, locale, size: size, reopen: dir);

      // The harness returns as soon as a drawing file exists, which on a reopen is at once:
      // wait for the restore itself, seen as the frame strip growing past one screenful.
      final film = tester
          .widget<ListView>(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first)
          .controller!;
      for (var i = 0; i < 100 && film.position.maxScrollExtent == 0; i++) {
        await settleReal(tester, rounds: 1);
      }
      expect(film.position.maxScrollExtent, greaterThan(0), reason: 'fixture: the 30 frames were restored');
      await settleReal(tester, rounds: 6);

      final label = find.text('30');
      expect(label, findsOneWidget, reason: 'the active frame (30) is built, so the strip scrolled to it');
      final list = find.ancestor(of: label, matching: find.byType(ListView)).first;
      final viewport = tester.getRect(list);
      final tile = tester.getRect(find.ancestor(of: label, matching: find.byType(GestureDetector)).first);
      expect(tile.left, greaterThanOrEqualTo(viewport.left - 0.5));
      expect(tile.top, greaterThanOrEqualTo(viewport.top - 0.5));
      expect(tile.right, lessThanOrEqualTo(viewport.right + 0.5));
      expect(tile.bottom, lessThanOrEqualTo(viewport.bottom + 0.5));

      // The layer strip: 20 tiles do not fit, and the active layer is the last one added, at
      // the far end, so a strip that revealed it has left its start.
      final layerList = tester.widget<ListView>(
        find.ancestor(of: find.byIcon(Icons.visibility).first, matching: find.byType(ListView)).first,
      );
      final pos = layerList.controller!.position;
      expect(pos.maxScrollExtent, greaterThan(0), reason: 'fixture: the layers overflow the strip');
      expect(pos.pixels, greaterThan(0), reason: 'the layer strip scrolled to the active layer');

      await closeEditor(tester);
    });
  }
}
