// The Frame duration page (editor/frames/frame_duration_page.dart): milliseconds and fps are
// two views of one value, every edit is staged on the selected frames and reaches the caller
// only through Done, a tap toggles a frame in the strip, "All frames" needs a second tap, Back
// asks before dropping staged changes, and Play walks the staged durations. No engine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/frames/frame_duration_page.dart';
import 'package:makapix_club/editor/frames/frame_model.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

import 'frames_test_support.dart';

const _k = ValueKey.new;

/// Pushes the page over a base route; each pop lands in the returned list.
Future<List<List<int>?>> _open(
  WidgetTester t,
  FakeFramesHost host, {
  List<int> selection = const [1],
  Size size = const Size(400, 800),
}) async {
  final popped = <List<int>?>[];
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: ThemeData(brightness: Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          onPressed: () async {
            popped.add(await Navigator.of(ctx).push<List<int>>(
                MaterialPageRoute(builder: (_) => FrameDurationPage(host: host, initialSelection: selection))));
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await _settle(t);
  return popped;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 80));
  }
}

String _field(WidgetTester t, String id) => t.widget<TextField>(find.byKey(_k('duration-$id-field'))).controller!.text;

String _label(WidgetTester t, String key) => t.widget<Text>(find.byKey(_k(key))).data!;

void main() {
  group('the numbers', () {
    test('milliseconds and fps convert through whole microseconds, clamped to the engine range', () {
      expect(durationUsFromMs(120), 120000);
      expect(durationUsFromMs(5), kMinDurationUs);
      expect(durationUsFromMs(5000), kMaxDurationUs);
      expect(durationUsFromFps(30), 33333);
      expect(durationUsFromFps(8), 125000);
      expect(durationUsFromFps(240), kMinDurationUs);
      expect(durationUsFromFps(0.2), kMaxDurationUs);
      expect(kMaxDurationUs, 4000000, reason: 'the engine MAX_DURATION_US (ADR 0085)');
      expect(durationUsFromMs(2500), 2500000);
      expect(durationUsFromFps(0.25), 4000000);
      expect(durationUsFromFps(0.5), 2000000);
    });

    test('a typed rate below 1 fps that reads as a whole number of seconds lands on it', () {
      expect(durationUsFromFps(0.33), 3000000, reason: 'what the field shows for 3 s can be typed back');
      expect(durationUsFromFps(0.3), 3333333, reason: '0.3 is not how 3 s reads');
      expect(durationUsFromFps(0.8), 1250000);
      expect(durationUsFromFps(0.26), 3846154);
    });

    test('each field shows a whole number when the value is one, else one decimal', () {
      expect(durationMsText(100000), '100');
      expect(durationMsText(33333), '33.3');
      expect(durationFpsText(33333), '30', reason: '33 333 us is 30 fps on the microsecond grid');
      expect(durationFpsText(100000), '10');
      expect(durationFpsText(120000), '8.3');
      expect(durationFpsText(80000), '12.5');
      expect(durationFpsText(1000000), '1');
      expect(durationFpsText(2000000), '0.5');
      expect(durationFpsText(3000000), '0.33', reason: 'below 1 fps one decimal cannot tell 3 s from 4 s');
      expect(durationFpsText(4000000), '0.25');
      expect(durationFpsText(1250000), '0.8');
      expect(durationMsText(4000000), '4000');
    });

    test('the steppers move to the next whole millisecond or whole rate and stop at the range', () {
      expect(stepDurationMs(100000, 1), 101000);
      expect(stepDurationMs(100000, -1), 99000);
      expect(stepDurationMs(33333, 1), 34000);
      expect(stepDurationMs(33333, -1), 33000);
      expect(stepDurationMs(17000, -1), kMinDurationUs);
      expect(stepDurationMs(kMaxDurationUs, 1), kMaxDurationUs);
      expect(stepDurationFps(33333, 1), durationUsFromFps(31));
      expect(stepDurationFps(33333, -1), durationUsFromFps(29));
      expect(stepDurationFps(120000, 1), durationUsFromFps(9), reason: '8.3 fps steps up to 9');
      expect(stepDurationFps(120000, -1), durationUsFromFps(8));
      expect(stepDurationFps(kMaxDurationUs, -1), kMaxDurationUs, reason: '0.25 fps is the slowest');
      expect(stepDurationFps(kMinDurationUs, 1), kMinDurationUs, reason: '60 fps is the fastest');
    });

    test('below 1 fps the fps stepper moves by whole seconds', () {
      expect(stepDurationFps(1000000, -1), 2000000);
      expect(stepDurationFps(2000000, -1), 3000000);
      expect(stepDurationFps(3000000, -1), 4000000);
      expect(stepDurationFps(4000000, 1), 3000000);
      expect(stepDurationFps(2000000, 1), 1000000);
      expect(stepDurationFps(1000000, 1), 500000, reason: 'from 1 fps up it is whole rates again');
      expect(stepDurationFps(1500000, -1), 2000000);
      expect(stepDurationFps(1500000, 1), 1000000);
      expect(stepDurationFps(700000, -1), 1000000, reason: '1.4 fps steps down to 1 fps');
      expect(stepDurationFps(999000, -1), 1000000, reason: 'just under 1 s stops at 1 s first');
    });

    test('the verb names only the frames that change, each with its own duration', () {
      final frames = fakeFrames(4);
      expect(frameDurationsDsl(frames, [100000, 100000, 100000, 100000]), isNull);
      expect(frameDurationsDsl(frames, [100000, 80000, 100000, 100000]), 'SetFrameDurationsUs(1, 80000)');
      expect(frameDurationsDsl(frames, [50000, 100000, 33333, 125000]), 'SetFrameDurationsUs(0 2-3, 50000 33333 125000)');
      expect(frameDurationsDsl(frames, [1, 100000, 100000, 100000]), 'SetFrameDurationsUs(0, $kMinDurationUs)');
    });
  });

  testWidgets('a chip in either area rewrites both fields and stages the selected frame; Done returns the roll',
      (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    expect(find.text('Frame duration'), findsOneWidget);
    expect(find.text('Milliseconds'), findsOneWidget);
    expect(find.text('Frames per second'), findsOneWidget);
    expect(_field(tester, 'ms'), '100');
    expect(_field(tester, 'fps'), '10');
    expect(_label(tester, 'duration-frame-label'), 'Frame 2 of 3');
    for (final c in ['50 ms', '80 ms', '120 ms', '250 ms', '30 fps', '15 fps', '10 fps', '8 fps']) {
      expect(find.byKey(_k('duration-chip-$c')), findsOneWidget, reason: c);
    }
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.byKey(_k('duration-chip-80 ms')));
    await tester.pump();
    expect(_field(tester, 'ms'), '80');
    expect(_field(tester, 'fps'), '12.5');
    await tester.tap(find.byKey(_k('duration-chip-8 fps')));
    await tester.pump();
    expect(_field(tester, 'ms'), '125');
    expect(_field(tester, 'fps'), '8');
    expect(host.scripts, isEmpty, reason: 'staged: nothing reaches the editor before Done');

    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped, [
      [100000, 125000, 100000]
    ]);
    expect(host.scripts, isEmpty, reason: 'the page never runs a verb itself');
  });

  testWidgets('typing in one field updates the other and never rewrites the one being typed in', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    await tester.enterText(find.byKey(_k('duration-fps-field')), '30');
    await tester.pump();
    expect(_field(tester, 'ms'), '33.3');
    expect(_field(tester, 'fps'), '30');
    await tester.enterText(find.byKey(_k('duration-ms-field')), '5');
    await tester.pump();
    expect(_field(tester, 'ms'), '5', reason: 'a partial entry on the way to "50" survives');
    expect(_field(tester, 'fps'), '60', reason: 'clamped to the fastest rate');
    await tester.enterText(find.byKey(_k('duration-ms-field')), '50');
    await tester.pump();
    expect(_field(tester, 'fps'), '20');
    await tester.enterText(find.byKey(_k('duration-ms-field')), '12,5');
    await tester.pump();
    expect(_field(tester, 'fps'), '60', reason: 'a decimal comma parses; 12.5 ms clamps');
    await tester.enterText(find.byKey(_k('duration-ms-field')), '40');
    await tester.pump();
    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped.single, [100000, 40000, 100000]);
  });

  testWidgets('the steppers step the shared value', (tester) async {
    final host = FakeFramesHost(fakeFrames(2));
    await _open(tester, host, selection: [0]);
    await tester.tap(find.byKey(_k('duration-ms-plus')));
    await tester.pump();
    expect(_field(tester, 'ms'), '101');
    expect(_field(tester, 'fps'), '9.9');
    await tester.tap(find.byKey(_k('duration-fps-plus')));
    await tester.pump();
    expect(_field(tester, 'fps'), '10');
    await tester.tap(find.byKey(_k('duration-fps-minus')));
    await tester.pump();
    expect(_field(tester, 'fps'), '9');
    expect(_field(tester, 'ms'), '111.1');
  });

  testWidgets('a frame can be staged up to 4 seconds, from either field (ADR 0085)', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host, selection: [1]);
    await tester.enterText(find.byKey(_k('duration-ms-field')), '2500');
    await tester.pump();
    expect(_field(tester, 'fps'), '0.4');
    await tester.enterText(find.byKey(_k('duration-ms-field')), '9000');
    await tester.pump();
    expect(_field(tester, 'fps'), '0.25', reason: 'clamped to the slowest rate');
    await tester.tap(find.byKey(_k('duration-fps-plus')));
    await tester.pump();
    expect(_field(tester, 'ms'), '3000');
    expect(_field(tester, 'fps'), '0.33');
    await tester.tap(find.byKey(_k('duration-fps-minus')));
    await tester.pump();
    expect(_field(tester, 'ms'), '4000');
    await tester.tap(find.byKey(_k('duration-fps-minus')));
    await tester.pump();
    expect(_field(tester, 'ms'), '4000', reason: 'the stepper stops at the ceiling');
    await tester.enterText(find.byKey(_k('duration-fps-field')), '0.5');
    await tester.pump();
    expect(_field(tester, 'ms'), '2000');
    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped.single, [100000, 2000000, 100000]);
    expect(frameDurationsDsl(host.frames, popped.single!), 'SetFrameDurationsUs(1, 2000000)');
  });

  testWidgets('a tap toggles a frame, the last one cannot be dropped, and an edit lands on every selected frame',
      (tester) async {
    final frames = fakeFrames(4);
    frames[0] = const FrameInfo(id: 100, durationUs: 40000);
    final host = FakeFramesHost(frames);
    final popped = await _open(tester, host, size: const Size(560, 800)); // room for four tiles beside the readout
    expect(_label(tester, 'duration-selected-count'), '1 selected frame');
    await tester.tap(find.byKey(_k('duration-frame-1')));
    await tester.pump();
    expect(_label(tester, 'duration-selected-count'), '1 selected frame', reason: 'never empty');

    await tester.tap(find.byKey(_k('duration-frame-0')));
    await tester.tap(find.byKey(_k('duration-frame-3')));
    await tester.pump();
    expect(_label(tester, 'duration-selected-count'), '3 selected frames');
    expect(_label(tester, 'duration-frame-label'), 'Frame 1 of 4', reason: 'the viewport shows the first selected');
    expect(_field(tester, 'ms'), '40', reason: 'and the fields show its duration');

    await tester.tap(find.byKey(_k('duration-chip-250 ms')));
    await tester.pump();
    await tester.tap(find.byKey(_k('duration-frame-0'))); // out again: keeps what was staged
    await tester.pump();
    expect(_label(tester, 'duration-frame-label'), 'Frame 2 of 4');

    await tester.longPress(find.byKey(_k('duration-frame-2')));
    await tester.pump();
    expect(_label(tester, 'duration-selected-count'), '1 selected frame');
    expect(_label(tester, 'duration-frame-label'), 'Frame 3 of 4');
    expect(_field(tester, 'ms'), '100');

    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped.single, [250000, 250000, 100000, 250000]);
  });

  testWidgets('"All frames" needs a second tap inside the window', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    await tester.tap(find.byKey(_k('duration-chip-50 ms')));
    await tester.pump();
    final all = find.byKey(_k('duration-all-frames'));
    expect(find.descendant(of: all, matching: find.text('All frames')), findsOneWidget);

    await tester.tap(all);
    await tester.pump();
    expect(find.descendant(of: all, matching: find.text('Tap again to confirm')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.descendant(of: all, matching: find.text('All frames')), findsOneWidget, reason: 'the window ran out');

    await tester.tap(all);
    await tester.pump();
    await tester.tap(all);
    await tester.pump();
    expect(find.descendant(of: all, matching: find.text('All frames')), findsOneWidget);
    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped.single, [50000, 50000, 50000]);
  });

  testWidgets('a single tap on "All frames" stages nothing', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    await tester.tap(find.byKey(_k('duration-all-frames')));
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(_k('duration-done')));
    await _settle(tester);
    expect(popped.single, isNull, reason: 'nothing changed');
  });

  testWidgets('Back leaves at once when nothing changed, and asks when something did', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    await tester.pageBack();
    await _settle(tester);
    expect(popped, [null]);

    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.byKey(_k('duration-chip-120 ms')));
    await tester.pump();
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await _settle(tester);
    expect(find.text('Frame duration'), findsOneWidget);
    expect(_field(tester, 'ms'), '120');

    await tester.pageBack();
    await _settle(tester);
    await tester.tap(find.text('Discard'));
    await _settle(tester);
    expect(find.text('Frame duration'), findsNothing);
    expect(popped, [null, null]);
  });

  testWidgets('Cancel drops staged changes at once; Save and Cancel share the bottom bar', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    final popped = await _open(tester, host);
    final cancel = find.byKey(_k('duration-cancel'));
    final save = find.byKey(_k('duration-done'));
    expect(find.descendant(of: cancel, matching: find.text('Cancel')), findsOneWidget);
    expect(find.descendant(of: save, matching: find.text('Save')), findsOneWidget);
    expect(tester.getSize(cancel).width, tester.getSize(save).width);
    expect(tester.getCenter(cancel).dx, lessThan(tester.getCenter(save).dx));
    await tester.tap(find.byKey(_k('duration-chip-120\u00A0ms')));
    await tester.pump();
    await tester.tap(cancel);
    await _settle(tester);
    expect(find.text('Discard changes?'), findsNothing, reason: 'Cancel is already the deliberate act');
    expect(find.text('Frame duration'), findsNothing);
    expect(popped, [null]);
  });

  testWidgets('nothing overlaps the preview: the frame readout and Play sit right of the strip', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    await _open(tester, host);
    final strip = tester.getRect(find.byKey(_k('duration-strip')));
    final label = tester.getRect(find.byKey(_k('duration-frame-label')));
    final play = tester.getRect(find.byKey(_k('duration-play')));
    for (final r in [label, play]) {
      expect(r.left, greaterThanOrEqualTo(strip.right));
      expect(r.top, greaterThanOrEqualTo(strip.top));
      expect(r.bottom, lessThanOrEqualTo(strip.bottom));
    }
    // The entry areas are centered on the page.
    final field = tester.getRect(find.byKey(_k('duration-ms-field')));
    expect(field.center.dx, closeTo(200, 0.5));
  });

  testWidgets('Play walks the staged durations; Pause returns to the first selected frame', (tester) async {
    final host = FakeFramesHost(fakeFrames(3));
    await _open(tester, host);
    await tester.tap(find.byKey(_k('duration-chip-250 ms'))); // frame 2 now lasts 250 ms
    await tester.pump();
    await tester.tap(find.byKey(_k('duration-play')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(_label(tester, 'duration-frame-label'), 'Frame 2 of 3', reason: 'starts on the first selected frame');
    await tester.pump(const Duration(milliseconds: 200));
    expect(_label(tester, 'duration-frame-label'), 'Frame 2 of 3', reason: 'still inside its 250 ms');
    await tester.pump(const Duration(milliseconds: 100));
    expect(_label(tester, 'duration-frame-label'), 'Frame 3 of 3');
    await tester.pump(const Duration(milliseconds: 100));
    expect(_label(tester, 'duration-frame-label'), 'Frame 1 of 3', reason: 'loops');
    await tester.tap(find.byKey(_k('duration-play')));
    await tester.pump();
    expect(_label(tester, 'duration-frame-label'), 'Frame 2 of 3');
  });

  testWidgets('Play is disabled on a one-frame roll', (tester) async {
    final host = FakeFramesHost(fakeFrames(1));
    await _open(tester, host, selection: [0]);
    expect(tester.widget<IconButton>(find.byKey(_k('duration-play'))).onPressed, isNull);
  });

  testWidgets('fits a small phone, with and without the keyboard, and a landscape tablet', (tester) async {
    final host = FakeFramesHost(fakeFrames(40));
    await _open(tester, host, selection: [20], size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    expect(find.byKey(_k('duration-frame-20')), findsOneWidget, reason: 'the strip opens on the selection');
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.binding.setSurfaceSize(const Size(1100, 700));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(_k('duration-all-frames')), findsOneWidget);
  });
}
