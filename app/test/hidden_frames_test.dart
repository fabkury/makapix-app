// Hidden frames (ADR 0082), the shell half that needs no engine: the read model, the Frames
// page's Hide / Show actions and how a hidden tile looks, and the keyboard Command.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/frames/frame_model.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';
import 'package:makapix_club/editor/keyboard/commands.dart';
import 'package:makapix_club/editor/keyboard/default_bindings.dart';
import 'package:makapix_club/editor/widgets/painters.dart';

import 'frames_test_support.dart';
import 'keyboard_test_support.dart';

Finder tile(int number) => find.ancestor(of: find.text('$number'), matching: find.byType(FrameTile));

/// Five frames, the second and fourth hidden.
List<FrameInfo> roll() => [
      for (var i = 0; i < 5; i++)
        FrameInfo(id: 100 + i, hidden: i == 1 || i == 3, layers: const [LayerInfo(name: 'Layer 1', presentTiles: 1)]),
    ];

/// Models the engine's `SetFramesHidden` on a fake host: flips the flag on the named frames.
String? Function(String) hiding(FakeFramesHost host) => (dsl) {
      final m = RegExp(r'^SetFramesHidden\(([^,]+), ([01])\)$').firstMatch(dsl);
      if (m == null) return null;
      final hide = m[2] == '1';
      final members = <int>{};
      for (final tok in m[1]!.split(' ')) {
        final ends = tok.split('-').map(int.parse).toList();
        for (var i = ends.first; i <= ends.last; i++) {
          members.add(i);
        }
      }
      host.frames = [
        for (var i = 0; i < host.frames.length; i++)
          FrameInfo(
            id: host.frames[i].id,
            durationUs: host.frames[i].durationUs,
            layers: host.frames[i].layers,
            hidden: members.contains(i) ? hide : host.frames[i].hidden,
          ),
      ];
      return null;
    };

void main() {
  group('read model', () {
    test('frame_detail marks a hidden frame, and only says so when it is one', () {
      final frames = parseFrameDetail([
        {'i': 0, 'id': 7, 'duration_us': 50000, 'layers': []},
        {'i': 1, 'id': 8, 'duration_us': 50000, 'hidden': true, 'layers': []},
        'garbage',
      ]);
      expect([for (final f in frames) f.hidden], [false, true, false]);
      expect(hiddenFlags([
        {'id': 1},
        {'id': 2, 'hidden': true},
        null,
      ]), [false, true, false]);
      expect(hiddenFlags(null), isEmpty);
      expect(shownIndices([false, true, false, true, false]), [0, 2, 4]);
    });

    test('hiding every frame that plays is known before the engine is asked', () {
      final frames = roll(); // shown: 0, 2, 4
      expect(hidesEveryFrame(frames, [0, 2]), isFalse);
      expect(hidesEveryFrame(frames, [0, 2, 4]), isTrue);
      expect(hidesEveryFrame(frames, [0, 1, 2, 3, 4]), isTrue);
      expect(hidesEveryFrame(frames, [1, 3]), isFalse, reason: 'already hidden: nothing is lost');
    });
  });

  group('Frames page', () {
    testWidgets('a hidden tile is washed and wears the crossed eye', (tester) async {
      final host = FakeFramesHost(roll());
      await pumpFramesPage(tester, host);
      Finder eye(int n) => find.descendant(of: tile(n), matching: find.byIcon(Icons.visibility_off));
      Finder wash(int n) => find.descendant(
          of: tile(n), matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is HiddenFrameWash));
      expect(eye(2), findsOneWidget);
      expect(wash(2), findsOneWidget);
      expect(eye(4), findsOneWidget);
      expect(eye(1), findsNothing);
      expect(wash(1), findsNothing);
      expect(find.text('2'), findsOneWidget, reason: 'a hidden frame keeps its number');
    });

    testWidgets('More → Hide frames and Show frames send one verb and report what changed', (tester) async {
      final host = FakeFramesHost(roll());
      host.onRun = hiding(host);
      await pumpFramesPage(tester, host);
      Future<void> more(String row) async {
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(row));
        await tester.pumpAndSettle();
        await tester.tap(find.text(row));
        await tester.pumpAndSettle();
      }

      // Frames 1 to 3: frame 2 is hidden already, so two frames change.
      await tester.tap(tile(1));
      await tester.tap(tile(2));
      await tester.tap(tile(3));
      await tester.pump();
      await more('Hide frames');
      expect(host.scripts, ['SetFramesHidden(0-2, 1)']);
      expect(find.text('2 frames hidden'), findsOneWidget);
      expect(find.descendant(of: tile(1), matching: find.byIcon(Icons.visibility_off)), findsOneWidget);

      await more('Show frames');
      expect(host.scripts.last, 'SetFramesHidden(0-2, 0)');
      expect(find.text('3 frames shown'), findsOneWidget);
      expect(find.descendant(of: tile(2), matching: find.byIcon(Icons.visibility_off)), findsNothing);
    });

    testWidgets('Hide frames is off when it would leave nothing to play, and says why', (tester) async {
      final host = FakeFramesHost(roll());
      await pumpFramesPage(tester, host);
      // 1, 3 and 5 are the frames that play.
      await tester.tap(tile(1));
      await tester.tap(tile(3));
      await tester.tap(tile(5));
      await tester.pump();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Hide frames'));
      await tester.pumpAndSettle();
      expect(find.text('An animation keeps at least one frame that is not hidden.'), findsOneWidget);
      expect(find.text('No selected frame is hidden'), findsOneWidget);
      await tester.tap(find.text('Hide frames'));
      await tester.pumpAndSettle();
      expect(host.scripts, isEmpty);
    });

    testWidgets('the engine\'s refusal to delete the last frame that plays lands on the status line',
        (tester) async {
      final host = FakeFramesHost(roll());
      await pumpFramesPage(tester, host);
      await tester.tap(tile(1));
      await tester.tap(tile(3));
      await tester.tap(tile(5));
      await tester.pump();
      host.refusal = 'This is the only frame that is not hidden. Show another frame first.';
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.tap(find.text('Tap again'));
      await tester.pumpAndSettle();
      expect(host.scripts, ['RemoveFrames(0 2 4)']);
      expect(find.text('This is the only frame that is not hidden. Show another frame first.'), findsOneWidget);
    });
  });

  group('keyboard', () {
    final commands = {for (final c in buildCommands()) c.id: c};

    test('Hide or show frame is a Command with no key of its own', () {
      final cmd = commands['frame.toggleHidden']!;
      expect(defaultBindings()['frame.toggleHidden'], isEmpty);
      expect(kUnboundByDefault, contains('frame.toggleHidden'));
      final a = FakeEditorAccess();
      expect(cmd.enabled(a), isTrue);
      cmd.invoke(a);
      expect(a.calls, ['toggleFrameHidden']);
    });

    test('Play needs two frames that play, not two frames', () {
      final cmd = commands['playback.toggle']!;
      final a = FakeEditorAccess()..frameCountV = 4;
      expect(cmd.enabled(a), isTrue);
      a.shownFrameCountV = 1; // three of the four are hidden
      expect(cmd.enabled(a), isFalse);
    });
  });
}
