// The Frames page's animation preview (frames/frame_preview.dart, 2026-12-08): folded by
// default, steps and plays the page's frames without touching the host, and tells the grid
// which frame it shows.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/frames/frame_tile.dart';

import 'frames_test_support.dart';

void main() {
  const toggle = ValueKey('frames-preview-toggle');
  const play = ValueKey('frames-preview-play');
  const next = ValueKey('frames-preview-next');
  const prev = ValueKey('frames-preview-prev');
  String label(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('frames-preview-label'))).data!;
  int playheads(WidgetTester t) => t.widgetList<FrameTile>(find.byType(FrameTile)).where((x) => x.playhead).length;

  testWidgets('folded by default: no controls, no playhead on the grid', (t) async {
    final host = FakeFramesHost(fakeFrames(4), active: 1);
    await pumpFramesPage(t, host);
    expect(find.byKey(toggle), findsOneWidget);
    expect(find.byKey(play), findsNothing);
    expect(playheads(t), 0);
  });

  testWidgets('unfolded: starts on the active frame, steps both ways and wraps', (t) async {
    final host = FakeFramesHost(fakeFrames(4), active: 1);
    await pumpFramesPage(t, host);
    await t.tap(find.byKey(toggle));
    await t.pump();
    await t.pump();
    expect(label(t), contains('2'));
    expect(playheads(t), 1);
    await t.tap(find.byKey(next));
    await t.pump();
    await t.tap(find.byKey(next));
    await t.pump();
    await t.tap(find.byKey(next));
    await t.pump();
    expect(label(t), contains('1')); // 2 -> 3 -> 4 -> 1
    await t.tap(find.byKey(prev));
    await t.pump();
    expect(t.widgetList<FrameTile>(find.byType(FrameTile)).toList()[3].playhead, isTrue);
    expect(host.scripts, isEmpty, reason: 'the preview is a look: nothing reaches the engine');
    expect(host.active, 1);
  });

  testWidgets('Play walks the frames by their durations; Pause stops', (t) async {
    final host = FakeFramesHost(fakeFrames(3));
    await pumpFramesPage(t, host);
    await t.tap(find.byKey(toggle));
    await t.pump();
    await t.pump();
    await t.tap(find.byKey(play));
    await t.pump(); // the ticker's first tick
    await t.pump(const Duration(milliseconds: 120)); // 100 ms frames: past the first
    expect(t.widgetList<FrameTile>(find.byType(FrameTile)).toList()[1].playhead, isTrue);
    await t.pump(const Duration(milliseconds: 100));
    expect(t.widgetList<FrameTile>(find.byType(FrameTile)).toList()[2].playhead, isTrue);
    await t.tap(find.byKey(play)); // pause
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.widgetList<FrameTile>(find.byType(FrameTile)).toList()[2].playhead, isTrue);
    await t.tap(find.byKey(toggle)); // fold: the grid's mark goes
    await t.pump();
    await t.pump();
    expect(playheads(t), 0);
  });
}
