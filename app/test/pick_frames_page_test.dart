// The frame picker of an import (frames/pick_frames_page.dart, ADR 0098): what it opens with,
// the Select menu, and what Next pops. No engine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/frames/frame_model.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';
import 'package:makapix_club/editor/frames/pick_frames_page.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

Finder tile(int number) => find.ancestor(of: find.text('$number'), matching: find.byType(FrameTile));

FilledButton nextButton(WidgetTester t) => t.widget<FilledButton>(find.byKey(const ValueKey('pick-frames-next')));

/// Pushes the page over a base route; what it pops lands in the returned list.
Future<List<List<int>?>> pumpPage(WidgetTester t, List<FrameInfo> frames) async {
  final popped = <List<int>?>[];
  await t.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          onPressed: () async {
            popped.add(await Navigator.of(ctx).push<List<int>>(MaterialPageRoute(
                builder: (_) => PickFramesPage(frames: frames, width: 16, height: 16, makeThumb: (_) async => null))));
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return popped;
}

List<FrameInfo> source(int n, {Set<int> hidden = const {}}) =>
    [for (var i = 0; i < n; i++) FrameInfo(id: i, hidden: hidden.contains(i))];

void main() {
  testWidgets('opens with every frame selected except the hidden ones; Next pops them', (tester) async {
    final popped = await pumpPage(tester, source(5, hidden: {1, 3}));
    expect(find.text('Frames to import'), findsOneWidget);
    expect(tester.widget<FrameTile>(tile(1)).selected, isTrue);
    expect(tester.widget<FrameTile>(tile(2)).selected, isFalse, reason: 'a hidden frame starts unselected');
    expect(tester.widget<FrameTile>(tile(4)).selected, isFalse);
    expect(tester.widget<FrameTile>(tile(5)).selected, isTrue);

    // A hidden frame can be added with a tap.
    await tester.tap(tile(2));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pick-frames-next')));
    await tester.pumpAndSettle();
    expect(popped, [
      [0, 1, 2, 4]
    ]);
  });

  testWidgets('the Select menu: None disables Next, All takes hidden frames too, Invert flips', (tester) async {
    final popped = await pumpPage(tester, source(4, hidden: {3}));
    Future<void> select(String item) async {
      await tester.tap(find.byKey(const ValueKey('pick-frames-select')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    await select('Select none');
    expect(nextButton(tester).onPressed, isNull);
    expect(find.text('Tap or slide to select the frames to import'), findsOneWidget);

    await select('Select all');
    expect(tester.widget<FrameTile>(tile(4)).selected, isTrue);

    await tester.tap(tile(1));
    await tester.pump();
    await select('Invert selection');
    await tester.tap(find.byKey(const ValueKey('pick-frames-next')));
    await tester.pumpAndSettle();
    expect(popped, [
      [0]
    ]);
  });

  testWidgets('Back pops nothing', (tester) async {
    final popped = await pumpPage(tester, source(3));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(popped, [null]);
  });
}
