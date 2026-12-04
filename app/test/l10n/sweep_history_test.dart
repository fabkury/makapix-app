// T4 sweep: the History sheet (ADR 0063) with every step name the engine can produce, in
// every language on every screen size. A name that does not fit its row fails here.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/history/history_l10n.dart';
import 'package:makapix_club/editor/history/history_model.dart';
import 'package:makapix_club/editor/history/history_sheet.dart';

import 'sweep.dart';

/// One step per operation, each on frame 2 so every row also carries its frame, then a run
/// of four (the row with the arrow), the position inside that run.
HistoryList _everyStep() {
  final codes = historyOpCodes.toList();
  final steps = [
    for (final c in codes) HistoryStep(c, 2),
    for (var i = 0; i < 4; i++) const HistoryStep('brightness_contrast', 12),
  ];
  return HistoryList(steps.length - 2, steps);
}

/// The sheet as tall as its content, so every row is laid out and checked (the real sheet
/// scrolls; a row's width is what a translation can break).
Widget _sheet() => Scaffold(
      body: SingleChildScrollView(
        child: MediaQuery(
          // Let the list take its full height: the sheet caps it at a share of the screen.
          data: const MediaQueryData(size: Size(400, 100000)),
          child: HistorySheet(read: _everyStep, onJump: (_) {}, frameCount: () => 12),
        ),
      ),
    );

void main() {
  sweepScreen('History sheet, every step', build: _sheet);

  sweepScreen(
    'History sheet, a run opened',
    build: _sheet,
    act: (tester) async {
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
    },
  );

  sweepScreen(
    'History sheet, empty',
    build: () => Scaffold(body: HistorySheet(read: () => HistoryList.empty, onJump: (_) {}, frameCount: () => 1)),
  );
}
