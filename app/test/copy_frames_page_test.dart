// The page behind "Choose…" in the layer sheet's "Copy to other frames" section
// (frames/copy_frames_page.dart) over a scripted host: what it opens with, which frames it
// refuses, the Select menu, the sweep, and what its two answers pop. No engine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/frames/copy_frames_page.dart';
import 'package:makapix_club/editor/frames/frame_model.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

import 'frames_test_support.dart';

Finder tile(int number) => find.ancestor(of: find.text('$number'), matching: find.byType(FrameTile));

FilledButton button(WidgetTester t, String key) => t.widget<FilledButton>(find.byKey(ValueKey(key)));

/// Pushes the page over a base route; what it pops lands in the returned list.
Future<List<CopyFramesChoice?>> pumpPage(WidgetTester t, FakeFramesHost host, {Size size = const Size(400, 800)}) async {
  final popped = <CopyFramesChoice?>[];
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          onPressed: () async {
            popped.add(await Navigator.of(ctx)
                .push<CopyFramesChoice>(MaterialPageRoute(builder: (_) => CopyFramesPage(host: host))));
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

void main() {
  testWidgets('opens with nothing selected and both answers disabled; the source frame is marked and blocked',
      (tester) async {
    final host = FakeFramesHost(fakeFrames(6), active: 2);
    await pumpPage(tester, host);
    expect(find.text('Copy to other frames'), findsOneWidget);
    expect(find.text('Tap or slide to select the frames that get a copy'), findsOneWidget);
    expect(button(tester, 'copy-frames-top').onPressed, isNull);
    expect(button(tester, 'copy-frames-bottom').onPressed, isNull);
    final source = tester.widget<FrameTile>(tile(3));
    expect(source.active, isTrue);
    expect(source.blocked, isTrue);
    expect(tester.widget<FrameTile>(tile(1)).blocked, isFalse);
  });

  testWidgets('tapping the source frame or a full frame selects nothing and says why', (tester) async {
    final frames = fakeFrames(4);
    frames[3] = FrameInfo(id: 103, layers: [for (var i = 0; i < kMaxLayers; i++) LayerInfo(name: 'L$i')]);
    final host = FakeFramesHost(frames, active: 0);
    await pumpPage(tester, host);
    expect(tester.widget<FrameTile>(tile(4)).blocked, isTrue);

    await tester.tap(tile(1));
    await tester.pump();
    expect(find.text('The layer is already in this frame'), findsOneWidget);
    expect(tester.widget<FrameTile>(tile(1)).selected, isFalse);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(tile(4));
    await tester.pump();
    expect(find.text('This frame is full (128 layers)'), findsOneWidget);
    expect(tester.widget<FrameTile>(tile(4)).selected, isFalse);
    expect(button(tester, 'copy-frames-top').onPressed, isNull);

    // Choosing a frame clears the reason.
    await tester.tap(tile(2));
    await tester.pump();
    expect(find.text('1 selected · 2'), findsOneWidget);
  });

  testWidgets('tapped frames pop in order with the answer; "On top" is not bottom', (tester) async {
    final host = FakeFramesHost(fakeFrames(6), active: 2);
    final popped = await pumpPage(tester, host);
    await tester.tap(tile(5));
    await tester.pump();
    await tester.tap(tile(1));
    await tester.pump();
    expect(find.text('2 selected · 1, 5'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('copy-frames-top')));
    await tester.pumpAndSettle();
    expect(popped, hasLength(1));
    expect(popped.single!.targets, [0, 4]);
    expect(popped.single!.bottom, isFalse);
    expect(host.scripts, isEmpty); // the page itself runs nothing
  });

  testWidgets('Select all skips the blocked frames; Invert stays inside the choosable ones; "At the bottom" pops bottom',
      (tester) async {
    final host = FakeFramesHost(fakeFrames(5), active: 1);
    final popped = await pumpPage(tester, host);
    await tester.tap(find.byKey(const ValueKey('copy-frames-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('4 selected · 1, 3–5'), findsOneWidget);
    expect(tester.widget<FrameTile>(tile(2)).selected, isFalse);

    await tester.tap(tile(4)); // deselect one
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('copy-frames-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invert selection'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected · 4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('copy-frames-bottom')));
    await tester.pumpAndSettle();
    expect(popped.single!.targets, [3]);
    expect(popped.single!.bottom, isTrue);
  });

  testWidgets('a quick second tap on the same tile flips it back (no Go-to here)', (tester) async {
    final host = FakeFramesHost(fakeFrames(4), active: 0);
    final popped = await pumpPage(tester, host);
    await tester.tap(tile(3));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<FrameTile>(tile(3)).selected, isTrue);
    await tester.tap(tile(3));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<FrameTile>(tile(3)).selected, isFalse);
    expect(popped, isEmpty);
  });

  testWidgets('a sideways slide across the source frame selects the others it crosses', (tester) async {
    final host = FakeFramesHost(fakeFrames(8), active: 1);
    await pumpPage(tester, host);
    final g = await tester.startGesture(tester.getCenter(tile(1)));
    await g.moveBy(const Offset(30, 0));
    await tester.pump();
    await g.moveTo(tester.getCenter(tile(4)));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(tester.widget<FrameTile>(tile(1)).selected, isTrue);
    expect(tester.widget<FrameTile>(tile(2)).selected, isFalse);
    expect(tester.widget<FrameTile>(tile(3)).selected, isTrue);
    expect(tester.widget<FrameTile>(tile(4)).selected, isTrue);
  });

  testWidgets('Back pops nothing', (tester) async {
    final host = FakeFramesHost(fakeFrames(3), active: 0);
    final popped = await pumpPage(tester, host);
    await tester.tap(tile(2));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(popped, [null]);
  });

  testWidgets('the answers stack on a 320 px phone and nothing overflows', (tester) async {
    final host = FakeFramesHost(fakeFrames(12), active: 0);
    await pumpPage(tester, host, size: const Size(320, 568));
    final top = tester.getRect(find.byKey(const ValueKey('copy-frames-top')));
    final bottom = tester.getRect(find.byKey(const ValueKey('copy-frames-bottom')));
    expect(bottom.top, greaterThanOrEqualTo(top.bottom));
    expect(tester.takeException(), isNull);
  });
}
