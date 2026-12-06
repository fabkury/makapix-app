// The History sheet (ADR 0063), against a fake timeline: what it lists, what a tap asks the
// editor for, that it stays open and re-reads, and how runs open and close. No engine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/history/history_model.dart';
import 'package:makapix_club/editor/history/history_sheet.dart';
import 'package:makapix_club/editor/makapix_icon.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// A stand-in for the engine: a list of steps and a position that jumps move.
class _Fake {
  _Fake(this.codes, this.pos, {List<int>? frames, this.details = const {}})
      : frames = frames ?? List.filled(codes.length, 1);
  final List<String> codes;
  final List<int> frames;

  /// The detail parts of the steps that have any, by step index.
  final Map<int, List<String>> details;
  int pos;
  final List<int> jumps = [];
  int frameCount = 1;

  HistoryList read() => HistoryList(pos, [for (var i = 0; i < codes.length; i++) HistoryStep(codes[i], frames[i], details[i] ?? const [])]);

  void jump(int state) {
    jumps.add(state);
    pos = state;
  }
}

Future<void> _pump(WidgetTester tester, _Fake fake) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: HistorySheet(read: fake.read, onJump: fake.jump, frameCount: () => fake.frameCount),
      ),
    ),
  ));
  await tester.pump();
}

Finder _rowAt(int state, {bool child = false}) => find.byKey(ValueKey('history-row-${child ? 'c' : 'r'}-$state'));

/// The visible text of the row for [state], spans joined.
String _text(WidgetTester tester, int state, {bool child = false}) {
  // The name is the row's first Text (the frame, when shown, is the second); the marker icon
  // is a RichText of its own, which is why this does not look for RichText.
  final name = tester.widget<Text>(
      find.descendant(of: _rowAt(state, child: child), matching: find.byType(Text)).first);
  return name.textSpan!.toPlainText();
}

/// The current row is the one with a background.
bool _isCurrent(WidgetTester tester, int state, {bool child = false}) =>
    tester.widget<Material>(_rowAt(state, child: child)).color != Colors.transparent;

/// The detail line of the row for [state], or null when the row is one line.
String? _detail(WidgetTester tester, int state, {bool child = false}) {
  final line = find.descendant(of: _rowAt(state, child: child), matching: find.byKey(const ValueKey('history-detail')));
  if (line.evaluate().isEmpty) return null;
  // A swatch is a widget inside the line; in plain text it is the object replacement character.
  return tester.widget<Text>(line).textSpan!.toPlainText().replaceAll('\uFFFC', '■');
}

void main() {
  testWidgets('lists the steps newest on top with the Start last', (tester) async {
    final fake = _Fake(['pencil', 'flip', 'add_layer'], 3);
    await _pump(tester, fake);
    expect(find.text('History'), findsOneWidget);
    final tops = [for (final s in [3, 2, 1, 0]) tester.getTopLeft(_rowAt(s)).dy];
    expect(tops, orderedEquals([...tops]..sort()), reason: 'state 3 on top, the Start at the bottom');
    expect(_text(tester, 3), 'Add layer');
    expect(_text(tester, 2), 'Flip');
    expect(_text(tester, 1), 'Pencil');
    expect(_text(tester, 0), 'Start');
    expect(_isCurrent(tester, 3), isTrue);
    expect(_isCurrent(tester, 0), isFalse);
  });

  testWidgets('a tap jumps there, the sheet stays open and follows', (tester) async {
    final fake = _Fake(['pencil', 'flip', 'add_layer'], 3);
    await _pump(tester, fake);
    await tester.tap(_rowAt(1));
    await tester.pump();
    expect(fake.jumps, [1]);
    expect(find.text('History'), findsOneWidget, reason: 'still open');
    expect(_isCurrent(tester, 1), isTrue);
    expect(_isCurrent(tester, 3), isFalse);
    // Forward again, onto an undone row: nothing was lost by going back.
    await tester.tap(_rowAt(3));
    await tester.pump();
    expect(fake.jumps, [1, 3]);
    expect(_isCurrent(tester, 3), isTrue);
  });

  testWidgets('a tap on the current row asks for nothing', (tester) async {
    final fake = _Fake(['pencil', 'flip'], 2);
    await _pump(tester, fake);
    await tester.tap(_rowAt(2));
    await tester.pump();
    expect(fake.jumps, isEmpty);
  });

  testWidgets('the Start undoes everything', (tester) async {
    final fake = _Fake(['pencil', 'flip', 'brush'], 3);
    await _pump(tester, fake);
    await tester.tap(_rowAt(0));
    await tester.pump();
    expect(fake.jumps, [0]);
    expect(_isCurrent(tester, 0), isTrue);
  });

  testWidgets('a run is one row with its size, and a tap takes the whole run', (tester) async {
    final fake = _Fake(['pencil', 'brush', 'brush', 'brush', 'flip'], 5);
    await _pump(tester, fake);
    expect(_text(tester, 4), 'Brush  ×3');
    expect(_rowAt(3), findsNothing, reason: 'collapsed');
    await tester.tap(_rowAt(1)); // back past the whole run
    await tester.pump();
    expect(fake.jumps, [1]);
    await tester.tap(_rowAt(4)); // and forward over it in one tap
    await tester.pump();
    expect(fake.jumps, [1, 4]);
  });

  testWidgets('the arrow opens a run to its steps and closes it again', (tester) async {
    final fake = _Fake(['pencil', 'brush', 'brush', 'brush', 'flip'], 5);
    await _pump(tester, fake);
    await tester.tap(find.byTooltip('Show steps'));
    await tester.pump();
    expect(fake.jumps, isEmpty, reason: 'opening a run is not a jump');
    for (final s in [4, 3, 2]) {
      expect(_rowAt(s, child: true), findsOneWidget);
    }
    expect(_text(tester, 3, child: true), 'Brush  2');
    await tester.tap(_rowAt(3, child: true)); // into the middle of the run
    await tester.pump();
    expect(fake.jumps, [3]);
    expect(_isCurrent(tester, 3, child: true), isTrue);
    expect(_isCurrent(tester, 4), isFalse, reason: 'an open run leaves the mark to its step');
    await tester.tap(find.byTooltip('Hide steps'));
    await tester.pump();
    expect(_rowAt(3, child: true), findsNothing);
    // Collapsed again with the position inside it: the header carries the mark and how far in.
    expect(_isCurrent(tester, 4), isTrue);
    expect(_text(tester, 4), 'Brush  2/3');
  });

  testWidgets('rows never move when the position changes', (tester) async {
    final fake = _Fake(['pencil', 'brush', 'brush', 'brush', 'flip'], 5);
    await _pump(tester, fake);
    Map<int, double> tops() => {for (final s in [5, 4, 1, 0]) s: tester.getTopLeft(_rowAt(s)).dy};
    final before = tops();
    for (final s in [1, 0, 4, 5]) {
      await tester.tap(_rowAt(s));
      await tester.pump();
      expect(tops(), before, reason: 'after a jump to $s');
    }
  });

  testWidgets('frames are named only in an animation', (tester) async {
    final fake = _Fake(['pencil', 'add_frame', 'brush'], 3, frames: [1, 0, 2]);
    await _pump(tester, fake);
    expect(find.textContaining('Frame '), findsNothing, reason: 'one frame: no frame column');
    fake.frameCount = 2;
    await _pump(tester, fake);
    expect(find.text('Frame 1'), findsOneWidget);
    expect(find.text('Frame 2'), findsOneWidget);
    expect(find.textContaining('Frame '), findsNWidgets(2), reason: 'a frame-collection step names none');
  });

  testWidgets('an empty history shows the Start and says so', (tester) async {
    final fake = _Fake([], 0);
    await _pump(tester, fake);
    expect(_text(tester, 0), 'Start');
    expect(_isCurrent(tester, 0), isTrue);
    expect(find.text('No steps yet'), findsOneWidget);
  });

  testWidgets('a long history opens with the current row in view', (tester) async {
    // 300 single steps (alternating names so nothing collapses), 250 of them undone: the
    // current row is far down the list.
    final codes = [for (var i = 0; i < 300; i++) i.isEven ? 'pencil' : 'flip'];
    final fake = _Fake(codes, 50);
    await _pump(tester, fake);
    expect(_rowAt(50), findsOneWidget, reason: 'scrolled to the current row at open');
    expect(_isCurrent(tester, 50), isTrue);
    expect(_rowAt(300), findsNothing, reason: 'the top of the list is off screen, and not built');
  });

  testWidgets('a step with a detail says it on a second line, and is taller for it', (tester) async {
    final fake = _Fake(['pencil', 'flip', 'rotate'], 3, details: {
      1: ['k:h', 'k:frame'],
      2: ['deg:90'],
    });
    await _pump(tester, fake);
    expect(_text(tester, 2), 'Flip', reason: 'the name line is as before');
    expect(_detail(tester, 2), 'Horizontal · Frame');
    expect(_detail(tester, 3), '90°');
    expect(_detail(tester, 1), isNull, reason: 'a stroke is one line');
    expect(tester.getSize(_rowAt(2)).height, kHistoryTallRowExtent);
    expect(tester.getSize(_rowAt(1)).height, kHistoryRowExtent);
  });

  testWidgets('a run says what its steps share, or lists what differs, newest first', (tester) async {
    final fake = _Fake(['flip', 'flip', 'flip', 'rotate', 'rotate'], 5, details: {
      0: ['k:h'],
      1: ['k:v'],
      2: ['k:h'],
      3: ['deg:90'],
      4: ['deg:90'],
    });
    await _pump(tester, fake);
    expect(_text(tester, 5), 'Rotate  ×2');
    expect(_detail(tester, 5), '90°', reason: 'shared by every step');
    expect(_detail(tester, 3), 'Horizontal, Vertical', reason: 'distinct, newest first');
    // Opening the run shows each step's own, and the header keeps its line (no row moves).
    final before = tester.getSize(_rowAt(3)).height;
    await tester.tap(find.byTooltip('Show steps').last);
    await tester.pump();
    expect(_detail(tester, 3, child: true), 'Horizontal');
    expect(_detail(tester, 2, child: true), 'Vertical');
    expect(tester.getSize(_rowAt(3)).height, before);
  });

  testWidgets('a color is a swatch, and typed words are shown as typed', (tester) async {
    final fake = _Fake(['replace_color', 'text', 'layer_settings'], 3, details: {
      0: ['c2:#FF0000FF,#00FF00FF'],
      1: ['text:HELLO'],
      2: ['k:rename', 'text:Sky'],
    });
    await _pump(tester, fake);
    expect(_detail(tester, 1), '■ → ■');
    expect(_detail(tester, 2), 'HELLO');
    expect(_detail(tester, 3), 'Rename · Sky');
  });

  testWidgets('a detail this build does not know leaves a one-line row', (tester) async {
    final fake = _Fake(['flip'], 1, details: {
      0: ['k:some_future_keyword', 'future_kind:1'],
    });
    await _pump(tester, fake);
    expect(_detail(tester, 1), isNull);
    expect(_text(tester, 1), 'Flip');
  });

  testWidgets('a step wears its tool icon; a command without a tile has none', (tester) async {
    final fake = _Fake(['pencil', 'add_layer'], 2);
    await _pump(tester, fake);
    expect(historyIconTool('pencil')?.dsl, 'Pencil');
    expect(historyIconTool('add_layer'), isNull);
    expect(find.descendant(of: _rowAt(1), matching: find.byType(MakapixIcon)), findsOneWidget);
    expect(find.descendant(of: _rowAt(2), matching: find.byType(MakapixIcon)), findsNothing);
    expect(find.descendant(of: _rowAt(2), matching: find.byType(Icon)), findsNothing);
  });

  testWidgets('a long history of mixed rows opens with the current row in view', (tester) async {
    // Every flip has a detail (a tall row), every pencil has none.
    final codes = [for (var i = 0; i < 300; i++) i.isEven ? 'pencil' : 'flip'];
    final fake = _Fake(codes, 50, details: {
      for (var i = 1; i < 300; i += 2) i: ['k:h'],
    });
    await _pump(tester, fake);
    expect(_rowAt(50), findsOneWidget);
    expect(_isCurrent(tester, 50), isTrue);
  });

  testWidgets('an unknown operation code reads as a plain edit', (tester) async {
    final fake = _Fake(['some_future_op'], 1);
    await _pump(tester, fake);
    expect(_text(tester, 1), 'Edit');
  });
}
