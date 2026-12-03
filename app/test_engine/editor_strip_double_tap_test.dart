// Double-tapping a tile of the frame strip opens the Frames page; double-tapping a tile of the
// layer strip opens the Layers page (the reverse of those pages' own double-tap, which comes
// back to the editor on the tapped frame / layer). On the REAL editor.
//
// The double-tap is timed against the wall clock, so "two slow taps" waits in real time
// (settleReal) and "a double-tap" is two taps with a single pump between them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/frames/frames_page.dart';
import 'package:makapix_club/editor/layers/layers_page.dart';

import 'editor_harness.dart';

void main() {
  // Longer than the double-tap window, in real time.
  Future<void> outlastWindow(WidgetTester tester) => settleReal(tester, rounds: 10);

  // A pushed page's route takes about half a second of frames to finish either way.
  Future<void> settleRoute(WidgetTester tester) async {
    await settleReal(tester, rounds: 12);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await settleRoute(tester);
  }

  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('double-tapping a frame tile opens the Frames page (${size.width.toInt()} wide)', (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final addFrame = find.byTooltip(l.editorAddFrame);
      final ctrl = tester
          .widget<ListView>(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first)
          .controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));
      // The active frame's tile is the one with the 2 px (blue) border.
      int activeFrame() {
        for (var n = 1; n <= 3; n++) {
          final tile = tester.widget<Container>(
            find.ancestor(of: frame(n), matching: find.byWidgetPredicate((w) => w is Container && w.decoration != null)).first,
          );
          if (((tile.decoration! as BoxDecoration).border! as Border).top.width == 2) return n;
        }
        return 0;
      }

      for (var n = 2; n <= 3; n++) {
        await tester.tap(addFrame);
        await tester.pump();
        await settleReal(tester, rounds: 6);
      }
      expect(activeFrame(), 3);
      await outlastWindow(tester);

      // One tap only switches frames.
      await tester.tap(frame(1));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsNothing, reason: 'a single tap never opens the page');
      expect(activeFrame(), 1);

      // Two slow taps on the same tile are two single taps.
      await tester.tap(frame(1));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsNothing, reason: 'two taps outside the window are not a double-tap');

      // Two quick taps on DIFFERENT tiles are two frame switches.
      await tester.tap(frame(2));
      await tester.pump();
      await tester.tap(frame(3));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsNothing, reason: 'quick taps on two tiles are not a double-tap');
      expect(activeFrame(), 3);
      await outlastWindow(tester);

      // A double-tap on a tile that was not active: the first tap activates it at once, the
      // second opens the page.
      // (The strip repaints after the canvas decode that follows every command, hence the one
      // short real wait, well inside the window.)
      await tester.tap(frame(2));
      await settleReal(tester, rounds: 1);
      expect(activeFrame(), 2, reason: 'the first tap is not held back');
      await tester.tap(frame(2));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsOneWidget, reason: 'a double-tap opens the Frames page');

      await back(tester);
      expect(find.byType(FramesPage), findsNothing);
      expect(activeFrame(), 2, reason: 'the frame that was double-tapped stays active');

      // A third quick tap starts a new pair: three taps open the page once, and the tap after
      // coming back is a single tap again.
      await tester.tap(frame(2));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsNothing);

      // On the already active frame too.
      await outlastWindow(tester);
      await tester.tap(frame(2));
      await tester.pump();
      await tester.tap(frame(2));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(FramesPage), findsOneWidget);
      await back(tester);

      await closeEditor(tester);
    });

    testWidgets('double-tapping a layer tile opens the Layers page (${size.width.toInt()} wide)', (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final addLayer = find.byTooltip(l.editorAddLayer);
      final ctrl = tester
          .widget<ListView>(find.ancestor(of: find.byIcon(Icons.visibility), matching: find.byType(ListView)).first)
          .controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      // Layer tiles in strip order: the bordered containers directly under the strip.
      final tiles = find.descendant(
        of: list,
        matching: find.byWidgetPredicate((w) {
          final d = w is Container ? w.decoration : null;
          return d is BoxDecoration && d.border is Border;
        }),
      );
      bool isActive(int i) =>
          ((tester.widget<Container>(tiles.at(i)).decoration! as BoxDecoration).border! as Border).top.width == 2;
      // The middle of a tile, clear of the eye in its top-left corner.
      Offset tile(int i) => tester.getCenter(tiles.at(i));

      await tester.tap(addLayer);
      await tester.pump();
      await settleReal(tester, rounds: 6);
      expect(tiles, findsNWidgets(2));
      expect(isActive(1), isTrue);
      await outlastWindow(tester);

      // One tap only switches layers; two slow taps are two single taps.
      await tester.tapAt(tile(0));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(LayersPage), findsNothing, reason: 'a single tap never opens the page');
      expect(isActive(0), isTrue);
      await tester.tapAt(tile(0));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(LayersPage), findsNothing, reason: 'two taps outside the window are not a double-tap');

      // Two quick taps on different tiles.
      await tester.tapAt(tile(1));
      await tester.pump();
      await tester.tapAt(tile(0));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(LayersPage), findsNothing, reason: 'quick taps on two tiles are not a double-tap');
      expect(isActive(0), isTrue);
      await outlastWindow(tester);

      // The eye is its own control: toggling it twice quickly hides and shows the layer, and a
      // tile tap followed at once by an eye tap is not a double-tap either.
      final eye = tester.getCenter(find.descendant(of: tiles.at(1), matching: find.byIcon(Icons.visibility)));
      await tester.tapAt(eye);
      await tester.pump();
      await settleReal(tester, rounds: 1);
      expect(find.byIcon(Icons.visibility_off), findsOneWidget);
      await tester.tapAt(eye);
      await tester.pump();
      await settleRoute(tester);
      expect(find.byIcon(Icons.visibility_off), findsNothing);
      expect(find.byType(LayersPage), findsNothing, reason: 'two taps on the eye never open the page');
      await tester.tapAt(tile(1));
      await tester.pump();
      await tester.tapAt(eye);
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(LayersPage), findsNothing, reason: 'tile then eye is not a double-tap');
      await tester.tapAt(eye); // visible again
      await tester.pump();
      await settleReal(tester, rounds: 3);
      await outlastWindow(tester);

      // A double-tap on a tile that was not active: activated by the first tap, page on the second.
      expect(isActive(1), isTrue);
      await tester.tapAt(tile(0));
      await tester.pump();
      expect(isActive(0), isTrue, reason: 'the first tap is not held back');
      await tester.tapAt(tile(0));
      await tester.pump();
      await settleRoute(tester);
      expect(find.byType(LayersPage), findsOneWidget, reason: 'a double-tap opens the Layers page');

      await back(tester);
      expect(find.byType(LayersPage), findsNothing);
      expect(isActive(0), isTrue, reason: 'the layer that was double-tapped stays active');

      await closeEditor(tester);
    });
  }
}
