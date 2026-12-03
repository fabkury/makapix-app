// The add buttons of the frame strip and the layer strip on the REAL editor. The frame strip
// ends in two one-tap buttons, New frame and Duplicate frame, with no hold action; the layer
// strip's + adds on a tap and offers Add / Duplicate in a sheet on a hold. A frame made by
// either frame button is scrolled fully into the strip's viewport.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

void main() {
  testWidgets('frame strip: New and Duplicate are one tap each; layer + keeps its hold sheet', (tester) async {
    const locale = Locale('en');
    await pumpEditor(tester, locale);
    final l = l10nFor(locale);
    final addFrame = find.byTooltip(l.editorAddFrame);
    final dupFrame = find.byTooltip(l.cmdDuplicateFrame);
    final addLayer = find.byTooltip(l.editorAddLayer);
    expect(addFrame, findsOneWidget);
    expect(dupFrame, findsOneWidget);
    expect(addLayer, findsOneWidget);
    // Duplicate sits right below New, in the same column.
    final a = tester.getRect(addFrame), d = tester.getRect(dupFrame);
    expect(d.top, greaterThanOrEqualTo(a.bottom - 0.5));
    expect(d.center.dx, closeTo(a.center.dx, 0.5));

    // Every layer tile of the active frame carries one eye icon; frame tiles carry their number.
    int layers() => find.byIcon(Icons.visibility).evaluate().length;
    bool hasFrame(int n) => find.text('$n').evaluate().isNotEmpty;

    Future<void> hold(Finder button, String row) async {
      await tester.longPress(button);
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsOneWidget, reason: 'holding + opens the sheet');
      await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text(row)));
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsNothing, reason: 'choosing a row closes the sheet');
    }

    expect(layers(), 1);
    expect(hasFrame(2), isFalse);

    // Layers: a tap adds, and so does the sheet's first row; the second row duplicates.
    await tester.tap(addLayer);
    await settleReal(tester, rounds: 3);
    expect(layers(), 2, reason: 'a tap on the layer + still adds a layer');
    await hold(addLayer, l.editorAddLayer);
    expect(layers(), 3);
    await hold(addLayer, l.editorDuplicateLayer);
    expect(layers(), 4);

    // Frames. Duplicate frame copies the whole frame, its four layers included; New frame makes
    // a blank one-layer frame, which is how the two buttons are told apart here.
    await tester.tap(dupFrame);
    await settleReal(tester, rounds: 3);
    expect(hasFrame(2), isTrue);
    expect(layers(), 4, reason: 'the copy has the layers of the frame it was made from');
    await tester.tap(addFrame);
    await settleReal(tester, rounds: 3);
    expect(hasFrame(3), isTrue);
    expect(layers(), 1, reason: 'New frame makes a blank frame');

    // No hold action is left on the frame strip: not on its buttons, not on its empty area.
    final strip = tester.getRect(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first);
    for (final at in [a.center, d.center, strip.centerRight - const Offset(12, 0)]) {
      await tester.longPressAt(at);
      await settleReal(tester, rounds: 9);
      expect(find.byType(BottomSheet), findsNothing);
    }
    expect(hasFrame(4), isFalse, reason: 'a hold neither adds nor duplicates');

    await closeEditor(tester);
  });

  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a new or duplicated frame is fully visible in the strip (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final buttons = [find.byTooltip(l.editorAddFrame), find.byTooltip(l.cmdDuplicateFrame)];

      // Well past the strip's length, alternating the two buttons. After each tap the new
      // (active) frame's tile, found by its number, must lie wholly inside the strip's viewport:
      // clear of the button pair and of the menu button at the other end.
      for (var n = 2; n <= 24; n++) {
        await tester.tap(buttons[n % 2]);
        // A frame right away, as on a device (the tap's ink ripple asks for one): it runs before
        // the canvas decode that follows every command has finished.
        await tester.pump();
        await settleReal(tester, rounds: 6);
        final label = find.text('$n');
        expect(label, findsOneWidget, reason: 'frame $n was built');
        final list = find.ancestor(of: label, matching: find.byType(ListView)).first;
        final viewport = tester.getRect(list);
        final tile = tester.getRect(
          find.ancestor(of: label, matching: find.byType(GestureDetector)).first,
        );
        expect(tile.left, greaterThanOrEqualTo(viewport.left - 0.5), reason: 'frame $n, leading edge');
        expect(tile.top, greaterThanOrEqualTo(viewport.top - 0.5), reason: 'frame $n, leading edge');
        expect(tile.right, lessThanOrEqualTo(viewport.right + 0.5), reason: 'frame $n, trailing edge');
        expect(tile.bottom, lessThanOrEqualTo(viewport.bottom + 0.5), reason: 'frame $n, trailing edge');
      }
      await closeEditor(tester);
    });
  }

  // The active frame may itself be scrolled out of the strip when the button is tapped (the
  // strip scrolls freely, and a thumbnail tap never scrolls it). The frame the tap makes is the
  // new active one, and it must still come fully into view, from either side and from any
  // distance.
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a frame made while the active one is scrolled away is fully visible (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final buttons = [find.byTooltip(l.editorAddFrame), find.byTooltip(l.cmdDuplicateFrame)];
      // Found by its controller: the strip's tiles come and go as it scrolls.
      final ctrl = tester
          .widget<ListView>(find.ancestor(of: find.text('1'), matching: find.byType(ListView)).first)
          .controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      Finder frame(int n) => find.descendant(of: list, matching: find.text('$n'));

      var count = 1;
      Future<void> make(int button) async {
        await tester.tap(buttons[button]);
        await tester.pump();
        await settleReal(tester, rounds: 6);
        count++;
      }

      void expectVisible(int n, String why) {
        expect(frame(n), findsOneWidget, reason: 'frame $n was built ($why)');
        final viewport = tester.getRect(list);
        final tile = tester.getRect(find.ancestor(of: frame(n), matching: find.byType(GestureDetector)).first);
        expect(tile.left, greaterThanOrEqualTo(viewport.left - 0.5), reason: 'frame $n, leading edge ($why)');
        expect(tile.top, greaterThanOrEqualTo(viewport.top - 0.5), reason: 'frame $n, leading edge ($why)');
        expect(tile.right, lessThanOrEqualTo(viewport.right + 0.5), reason: 'frame $n, trailing edge ($why)');
        expect(tile.bottom, lessThanOrEqualTo(viewport.bottom + 0.5), reason: 'frame $n, trailing edge ($why)');
      }

      while (count < 40) {
        await make(count % 2);
      }
      // Active frame 40 at the end; scroll the strip away from it by various distances, then
      // make a frame: the new one (count + 1 at the end) must be revealed.
      for (final back in [1.0, 0.6, 0.3, 0.1, 2.5]) {
        final view = ctrl.position.viewportDimension;
        for (var button = 0; button < 2; button++) {
          ctrl.jumpTo((ctrl.position.maxScrollExtent - back * view).clamp(0.0, double.infinity));
          await tester.pump();
          await make(button);
          expectVisible(count, 'active past the trailing edge, strip $back viewports back, button $button');
        }
      }
      ctrl.jumpTo(0);
      await tester.pump();
      await make(1);
      expectVisible(count, 'strip at its start, active at the far end');

      // Active frame near the start, strip scrolled forward past it.
      ctrl.jumpTo(0);
      await tester.pump();
      await tester.tap(frame(2));
      await settleReal(tester, rounds: 3);
      var act = 2;
      for (final fwd in [0.5, 1.0, 3.0, 1000.0]) {
        for (var button = 0; button < 2; button++) {
          ctrl.jumpTo((fwd * ctrl.position.viewportDimension).clamp(0.0, ctrl.position.maxScrollExtent));
          await tester.pump();
          await make(button);
          // The new frame sits right after the one that was active: 3, then 4, ...
          expectVisible(++act, 'active before the leading edge, strip $fwd viewports forward, button $button');
        }
      }
      await closeEditor(tester);
    });
  }

  // The layer strip does the same for a layer added or duplicated: the new (active) layer, the
  // one tile with the blue active border, comes fully into view wherever the strip was scrolled.
  for (final size in const [Size(412, 915), Size(915, 412)]) {
    testWidgets('a new or duplicated layer is fully visible in the layer strip (${size.width.toInt()} wide)',
        (tester) async {
      const locale = Locale('en');
      await pumpEditor(tester, locale, size: size);
      final l = l10nFor(locale);
      final addLayer = find.byTooltip(l.editorAddLayer);
      final ctrl = tester
          .widget<ListView>(find.ancestor(of: find.byIcon(Icons.visibility), matching: find.byType(ListView)).first)
          .controller!;
      final list = find.byWidgetPredicate((w) => w is ListView && w.controller == ctrl);
      final activeTile = find.descendant(
        of: list,
        matching: find.byWidgetPredicate((w) {
          final d = w is Container ? w.decoration : null;
          return d is BoxDecoration && d.border is Border && (d.border! as Border).top.width == 2;
        }),
      );

      Future<void> make({required bool duplicate}) async {
        if (duplicate) {
          await tester.longPress(addLayer);
          await settleReal(tester, rounds: 9);
          await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text(l.editorDuplicateLayer)));
          await tester.pump();
          await settleReal(tester, rounds: 9);
        } else {
          await tester.tap(addLayer);
          await tester.pump();
          await settleReal(tester, rounds: 6);
        }
      }

      void expectVisible(String why) {
        expect(activeTile, findsOneWidget, reason: 'the active layer tile was built ($why)');
        final viewport = tester.getRect(list);
        final tile = tester.getRect(activeTile);
        expect(tile.left, greaterThanOrEqualTo(viewport.left - 0.5), reason: 'leading edge ($why)');
        expect(tile.top, greaterThanOrEqualTo(viewport.top - 0.5), reason: 'leading edge ($why)');
        expect(tile.right, lessThanOrEqualTo(viewport.right + 0.5), reason: 'trailing edge ($why)');
        expect(tile.bottom, lessThanOrEqualTo(viewport.bottom + 0.5), reason: 'trailing edge ($why)');
      }

      // Past the strip's length: each new layer lands above the active one, at the end.
      for (var n = 2; n <= 30; n++) {
        await make(duplicate: false);
        expectVisible('layer $n added at the end');
      }
      // Active layer at the end, strip scrolled away from it by various distances.
      for (final back in [1.0, 0.4, 2.5, 1000.0]) {
        for (final duplicate in [false, true]) {
          final pos = ctrl.position;
          ctrl.jumpTo((pos.maxScrollExtent - back * pos.viewportDimension).clamp(0.0, double.infinity));
          await tester.pump();
          await make(duplicate: duplicate);
          expectVisible('strip $back viewports back, duplicate: $duplicate');
        }
      }
      await closeEditor(tester);
    });
  }
}
