// A held row-1 nudge arrow on the REAL editor is one undo step (2026-12-10): a precision tool
// with Hold on paints one pen segment for the whole run, and Move in Selection mode opens one
// selection-drag session. Taps keep one step each.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/dialogs/crop_dialog.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _right = find.byIcon(Icons.keyboard_arrow_right);

List<String> _journal(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

int _count(List<String> lines, String verb) => lines.where((l) => l.contains('$verb(')).length;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settleReal(tester, rounds: 2);
}

/// Holds the right arrow through the long-press delay and [repeats] more steps, then lifts.
Future<void> _hold(WidgetTester tester, {int repeats = 4}) async {
  await tester.ensureVisible(_right.first);
  await tester.pump();
  final g = await tester.startGesture(tester.getCenter(_right.first));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
  for (var i = 0; i < repeats; i++) {
    await tester.pump(NudgeArrows.repeatInterval);
  }
  await g.up();
  await settleReal(tester, rounds: 2);
}

void main() {
  testWidgets('precision Pencil with Hold on: a held arrow paints one stroke', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await _tap(tester, _tile('Pencil'));
    await _tap(tester, find.byIcon(Icons.gps_fixed));
    await _tap(tester, find.text(l10n.optHold));

    await _hold(tester, repeats: 4);
    await _tap(tester, _right); // a tap is still its own stroke
    expect(tester.takeException(), isNull);
    await closeEditor(tester); // drains the journal

    final j = _journal(dir);
    final begins = [for (var i = 0; i < j.length; i++) if (j[i].contains('CursorStrokeBegin(')) i];
    final ends = [for (var i = 0; i < j.length; i++) if (j[i].contains('CursorStrokeEnd(')) i];
    expect(begins.length, 2, reason: j.join('\n'));
    expect(ends.length, 2);
    // The hold: its first step plus 4 repeats inside ONE pen segment, hence one undo step.
    expect(_count(j.sublist(begins[0], ends[0]), 'MoveCursor'), 5);
    expect(_count(j.sublist(begins[1], ends[1]), 'MoveCursor'), 1);
    expect(_count(j, 'MoveCursor'), 6);
  });

  testWidgets('Move in Selection mode: a held arrow is one selection-drag session', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await _tap(tester, _tile('Move'));
    await _tap(tester, find.text(l10n.optSelection));

    await _hold(tester, repeats: 3);
    expect(tester.takeException(), isNull);
    await closeEditor(tester); // drains the journal

    final j = _journal(dir);
    expect(_count(j, 'MoveSelectionBegin'), 1, reason: j.join('\n'));
    expect(_count(j, 'MoveSelectionCommit'), 1);
    expect(_count(j, 'MoveSelection'), 4);
    final begin = j.indexWhere((l) => l.contains('MoveSelectionBegin('));
    final commit = j.indexWhere((l) => l.contains('MoveSelectionCommit('));
    expect(commit - begin, 5, reason: 'the four steps sit inside the one session');
  });
}
