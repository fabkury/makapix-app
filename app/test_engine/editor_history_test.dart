// The History list on the REAL editor (ADR 0063): holding Undo or Redo opens it, its rows
// are the strokes just drawn, a tap undoes or redoes many steps at once while the sheet stays
// open, and the jump reaches the Journal as one verb.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder _row(int state, {bool child = false}) => find.byKey(ValueKey('history-row-${child ? 'c' : 'r'}-$state'));

/// A point well inside the canvas area of the 412 × 915 portrait layout.
const _onCanvas = Offset(206, 300);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

Future<void> _stroke(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  await tester.pump(const Duration(milliseconds: 30));
  await g.moveBy(by);
  await tester.pump(const Duration(milliseconds: 30));
  await g.up();
  await settleReal(tester, rounds: 3);
}

/// Start from a history the test knows: in this harness the first canvas gesture after
/// launch may or may not land as a step, so make one throwaway stroke and undo whatever it
/// left. The next real stroke then clears the redo side, and the counts below are exact.
Future<void> _emptyHistory(WidgetTester tester) async {
  await _select(tester, 'Pencil');
  await _stroke(tester, _onCanvas + const Offset(0, -80), const Offset(20, 0));
  for (var i = 0; i < 4 && _enabled(tester, 'Undo'); i++) {
    await tester.tap(_tile('Undo').first);
    await settleReal(tester, rounds: 2);
  }
  expect(_enabled(tester, 'Undo'), isFalse);
}

bool _enabled(WidgetTester tester, String dsl) => tester.widget<ToolTile>(_tile(dsl).first).enabled;

String _name(WidgetTester tester, int state) =>
    tester.widget<Text>(find.descendant(of: _row(state), matching: find.byType(Text)).first).textSpan!.toPlainText();

bool _isCurrent(WidgetTester tester, int state) =>
    find.descendant(of: _row(state), matching: find.byIcon(Icons.play_arrow)).evaluate().isNotEmpty;

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

Future<void> _openByHolding(WidgetTester tester, String dsl) async {
  await tester.longPress(_tile(dsl).first);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50)); // the sheet's opening animation
  }
}

void main() {
  testWidgets('holding Undo opens History; a tap jumps many steps and the sheet stays open', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _emptyHistory(tester);

    // Three Pencil strokes, then two Brush strokes: five steps, two runs.
    await _select(tester, 'Pencil');
    for (var i = 0; i < 3; i++) {
      await _stroke(tester, _onCanvas + Offset(0, 12.0 * i), const Offset(40, 0));
    }
    await _select(tester, 'Brush');
    for (var i = 0; i < 2; i++) {
      await _stroke(tester, _onCanvas + Offset(0, 60 + 12.0 * i), const Offset(40, 0));
    }
    expect(_enabled(tester, 'Undo'), isTrue);

    await _openByHolding(tester, 'Undo');
    expect(find.text('History'), findsOneWidget);
    expect(_name(tester, 5), 'Brush  ×2');
    expect(_name(tester, 3), 'Pencil  ×3');
    expect(_name(tester, 0), 'Start');
    expect(_isCurrent(tester, 5), isTrue);

    // Back over both Brush strokes in one tap.
    await tester.tap(_row(3));
    await settleReal(tester, rounds: 3);
    expect(find.text('History'), findsOneWidget, reason: 'the sheet stays open');
    expect(_isCurrent(tester, 3), isTrue);

    // All the way to the Start, then forward to the head again: nothing was lost.
    await tester.tap(_row(0));
    await settleReal(tester, rounds: 3);
    expect(_isCurrent(tester, 0), isTrue);
    await tester.tap(_row(5));
    await settleReal(tester, rounds: 3);
    expect(_isCurrent(tester, 5), isTrue);

    // Into the middle of the Pencil run, through its arrow.
    await tester.tap(find.descendant(of: _row(3), matching: find.byIcon(Icons.expand_more)));
    await tester.pump();
    await tester.tap(_row(2, child: true));
    await settleReal(tester, rounds: 3);

    // Close the sheet: the tiles reflect where the jump left the document.
    await tester.tapAt(const Offset(206, 40)); // above the sheet
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('History'), findsNothing);
    expect(_enabled(tester, 'Undo'), isTrue, reason: 'two Pencil strokes are still applied');
    expect(_enabled(tester, 'Redo'), isTrue, reason: 'three steps can be redone');

    await closeEditor(tester);
    // The Journal holds each jump as ONE verb, in order (it is written out as the editor closes).
    final jumps = [
      for (final line in _journalActions(dir))
        ...RegExp(r'(?:Undo|Redo)Steps\(\d+\)').allMatches(line).map((m) => m.group(0)!),
    ];
    expect(jumps, ['UndoSteps(2)', 'UndoSteps(3)', 'RedoSteps(5)', 'UndoSteps(3)']);
  });

  testWidgets('holding Redo opens the same list, and a fresh drawing has only the Start', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_enabled(tester, 'Undo'), isFalse);

    // The tile is disabled (nothing to redo) and still opens the list.
    await _openByHolding(tester, 'Redo');
    expect(find.text('History'), findsOneWidget);
    expect(_name(tester, 0), 'Start');
    expect(_isCurrent(tester, 0), isTrue);
    expect(find.text('No steps yet'), findsOneWidget);

    await closeEditor(tester);
  });

  testWidgets('the ☰ menu has a History entry', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _emptyHistory(tester);
    await _stroke(tester, _onCanvas, const Offset(40, 0));

    await tester.tap(find.byIcon(Icons.menu));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('History'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_name(tester, 1), 'Pencil');
    expect(_isCurrent(tester, 1), isTrue);

    await closeEditor(tester);
  });
}
