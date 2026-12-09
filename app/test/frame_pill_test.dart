// The Frame pill's widget on its own (ADR 0084): one pointer is a tap, a hold that repeats, or
// a drag of the pill, and never two of them. No engine: the editor's side is in
// test_engine/editor_frame_pill_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/frame_pill.dart';

const _area = Size(400, 500);
final _pill = find.byKey(const ValueKey('frame-pill'));
Finder _button(int i) => find.byKey(ValueKey('frame-pill-button-$i'));

class _Log {
  final steps = <int>[];
  int plays = 0;
  final moves = <Offset>[];
  int canvasTaps = 0;
}

/// The pill over a stand-in canvas that counts the touches reaching it.
Future<_Log> _pump(
  WidgetTester tester, {
  Offset position = kFramePillDefaultPosition,
  bool playing = false,
  bool canStep = true,
  bool canPlay = true,
}) async {
  final log = _Log();
  var at = position;
  await tester.pumpWidget(MaterialApp(
    home: Center(
      child: SizedBox.fromSize(
        size: _area,
        child: StatefulBuilder(builder: (context, setState) {
          return Stack(fit: StackFit.expand, children: [
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => log.canvasTaps++,
              child: const SizedBox.expand(),
            ),
            Positioned.fill(
              child: FramePill(
                position: at,
                playing: playing,
                canStep: canStep,
                canPlay: canPlay,
                onStep: log.steps.add,
                onPlayPause: () => log.plays++,
                onMoved: (p) => setState(() {
                  at = p;
                  log.moves.add(p);
                }),
                previousTooltip: 'Previous frame',
                playTooltip: 'Play',
                pauseTooltip: 'Pause',
                nextTooltip: 'Next frame',
              ),
            ),
          ]);
        }),
      ),
    ),
  ));
  return log;
}

void main() {
  testWidgets('starts at the bottom center, three symbols and no text', (tester) async {
    await _pump(tester);
    final area = tester.getRect(find.byType(FramePill));
    final pill = tester.getRect(_pill);
    expect(pill.center.dx, closeTo(area.center.dx, 0.5));
    expect(area.bottom - pill.bottom, closeTo(FramePill.margin, 0.5));
    expect(pill.size, const Size(FramePill.width, FramePill.height));
    expect(find.descendant(of: _pill, matching: find.byType(Text)), findsNothing);
    expect(find.descendant(of: _pill, matching: find.byType(Icon)), findsNWidgets(3));
  });

  testWidgets('a tap fires the button under the finger, and nothing reaches the canvas', (tester) async {
    final log = await _pump(tester);
    await tester.tap(_button(0));
    await tester.tap(_button(2));
    await tester.tap(_button(2));
    await tester.tap(_button(1));
    await tester.pump();
    expect(log.steps, [-1, 1, 1]);
    expect(log.plays, 1);
    expect(log.moves, isEmpty);
    expect(log.canvasTaps, 0);

    // Beside the pill the canvas is as live as ever.
    await tester.tapAt(tester.getRect(_pill).topLeft - const Offset(20, 20));
    expect(log.canvasTaps, 1);
  });

  testWidgets('the middle button shows what a tap will do', (tester) async {
    await _pump(tester);
    expect(find.descendant(of: _button(1), matching: find.byIcon(Icons.play_arrow)), findsOneWidget);
    await _pump(tester, playing: true);
    expect(find.descendant(of: _button(1), matching: find.byIcon(Icons.pause)), findsOneWidget);
  });

  testWidgets('holding Next repeats the step until the finger lifts', (tester) async {
    final log = await _pump(tester);
    final g = await tester.startGesture(tester.getCenter(_button(2)));
    await tester.pump(FramePill.holdDelay - const Duration(milliseconds: 10));
    expect(log.steps, isEmpty, reason: 'not a hold yet');
    await tester.pump(const Duration(milliseconds: 20));
    expect(log.steps, [1], reason: 'the hold steps once at once');
    await tester.pump(FramePill.repeatInterval * 3);
    expect(log.steps.length, 4);
    // A resting finger drifts: once the hold repeats, movement does not turn it into a drag.
    await g.moveBy(const Offset(14, 0));
    await tester.pump(FramePill.repeatInterval);
    expect(log.steps.length, 5);
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(log.steps.length, 5, reason: 'the lift ends the repeat and is not one more tap');
    expect(log.steps.every((s) => s == 1), isTrue);
    expect(log.moves, isEmpty);
  });

  testWidgets('holding Play does not repeat: the lift is one tap', (tester) async {
    final log = await _pump(tester);
    final g = await tester.startGesture(tester.getCenter(_button(1)));
    await tester.pump(const Duration(seconds: 2));
    expect(log.plays, 0);
    await g.up();
    await tester.pump();
    expect(log.plays, 1);
  });

  testWidgets('a drag from a button moves the pill and fires nothing', (tester) async {
    final log = await _pump(tester);
    final before = tester.getRect(_pill);
    final g = await tester.startGesture(tester.getCenter(_button(0)));
    await g.moveBy(const Offset(-30, -40));
    await tester.pump();
    await g.moveBy(const Offset(-30, -60));
    await tester.pump();
    expect(tester.getRect(_pill).topLeft, before.topLeft + const Offset(-60, -100),
        reason: 'the pill follows the finger');
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(log.steps, isEmpty);
    expect(log.plays, 0);
    expect(log.moves.length, 1, reason: 'reported once, on the drop');
    expect(tester.getRect(_pill).topLeft, before.topLeft + const Offset(-60, -100),
        reason: 'the reported position puts the pill where it was dropped');
    expect(log.canvasTaps, 0);
  });

  testWidgets('a move within the slop is still a tap', (tester) async {
    final log = await _pump(tester);
    final g = await tester.startGesture(tester.getCenter(_button(2)));
    await g.moveBy(const Offset(4, 3));
    await g.up();
    await tester.pump();
    expect(log.steps, [1]);
    expect(log.moves, isEmpty);
  });

  testWidgets('the pill cannot be dragged out of the canvas area', (tester) async {
    final log = await _pump(tester);
    final area = tester.getRect(find.byType(FramePill));
    await tester.dragFrom(tester.getCenter(_button(1)), const Offset(900, 900));
    await tester.pump();
    final pill = tester.getRect(_pill);
    expect(area.right - pill.right, closeTo(FramePill.margin, 0.5));
    expect(area.bottom - pill.bottom, closeTo(FramePill.margin, 0.5));
    expect(log.moves.single, const Offset(1, 1));

    await tester.dragFrom(tester.getCenter(_button(1)), const Offset(-900, -900));
    await tester.pump();
    expect(tester.getRect(_pill).topLeft, area.topLeft + const Offset(FramePill.margin, FramePill.margin));
    expect(log.moves.last, Offset.zero);
  });

  testWidgets('the position is a fraction: the pill keeps its place in an area of another shape', (tester) async {
    expect(FramePill.topLeft(const Size(400, 500), const Offset(1, 0)),
        const Offset(400 - FramePill.width - FramePill.margin, FramePill.margin));
    expect(FramePill.topLeft(const Size(900, 300), const Offset(1, 0)),
        const Offset(900 - FramePill.width - FramePill.margin, FramePill.margin));
    const size = Size(640, 360);
    for (final p in const [Offset(0, 0), Offset(0.25, 0.75), Offset(1, 1)]) {
      final back = FramePill.positionOf(size, FramePill.topLeft(size, p));
      expect(back.dx, closeTo(p.dx, 1e-9));
      expect(back.dy, closeTo(p.dy, 1e-9));
    }
    // An area smaller than the pill: no division by zero, the pill is pinned to the margin.
    expect(FramePill.topLeft(const Size(50, 20), const Offset(0.5, 0.5)),
        const Offset(FramePill.margin, FramePill.margin));
    expect(FramePill.positionOf(const Size(50, 20), const Offset(0, 0)), const Offset(0.5, 0.5));
  });

  testWidgets('with one frame the pill is dimmed and dead, and can still be moved', (tester) async {
    final log = await _pump(tester, canStep: false, canPlay: false);
    expect(tester.widget<Opacity>(find.byKey(const ValueKey('frame-pill-opacity'))).opacity, 0.6);
    await tester.tap(_button(0));
    await tester.tap(_button(1));
    await tester.tap(_button(2));
    final g = await tester.startGesture(tester.getCenter(_button(2)));
    await tester.pump(const Duration(seconds: 2));
    await g.up();
    await tester.pump();
    expect(log.steps, isEmpty);
    expect(log.plays, 0);
    expect(log.canvasTaps, 0, reason: 'a dead pill still covers the canvas under it');

    await tester.dragFrom(tester.getCenter(_button(1)), const Offset(0, -80));
    await tester.pump();
    expect(log.moves.length, 1);
  });

  testWidgets('frames that step but do not play: only the middle button is dead', (tester) async {
    final log = await _pump(tester, canPlay: false);
    expect(tester.widget<Opacity>(find.byKey(const ValueKey('frame-pill-opacity'))).opacity, 1.0);
    await tester.tap(_button(1));
    await tester.tap(_button(2));
    await tester.pump();
    expect(log.plays, 0);
    expect(log.steps, [1]);
  });

  testWidgets('the chip symbol is the pill in one color', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(child: FramePillSymbol(color: Colors.red))));
    final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
    expect([for (final i in icons) i.icon], [Icons.skip_previous, Icons.play_arrow, Icons.skip_next]);
    expect(icons.every((i) => i.color == Colors.red), isTrue);
  });
}
