// Leaving the REAL editor with a drawing too large to encode on the UI thread (ADR 0092): going to the
// background and unmounting both save it in the background, and the next mount finds all of it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_harness.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  await settleReal(tester, rounds: 3);
}

Finder _inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);

void main() {
  testWidgets('a large drawing survives the background and an unmount', (tester) async {
    final l = l10nFor(const Locale('en'));
    final dir = await pumpEditor(tester, const Locale('en'));
    await tester.tap(find.byIcon(Icons.menu).first);
    await _settle(tester);
    await tester.tap(find.text(l.menuFile).last);
    await _settle(tester);
    await tester.tap(find.text(l.fileNew).last);
    await _settle(tester);
    await tester.enterText(_inDialog(find.byType(TextField)).at(1), '2048');
    await tester.enterText(_inDialog(find.byType(TextField)).at(2), '2048');
    await tester.pump();
    await tester.tap(_inDialog(find.byType(FilledButton)));
    await _settle(tester);
    // Fill it edge to edge: 16 MiB of pixels.
    await tester.tap(find.text(l.toolFillShort).first);
    await _settle(tester);
    final canvas = tester.getCenter(find.byType(Scaffold).first) - const Offset(0, 150);
    await tester.tapAt(canvas);
    await _settle(tester);

    int largest() => dir
        .listSync(recursive: true)
        .where((f) => f.path.endsWith('.mkpx') && !f.path.contains('chapter'))
        .map((f) => f.statSync().size)
        .fold(0, (a, b) => a > b ? a : b);
    final before = largest();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    for (var i = 0; i < 60 && largest() == before; i++) {
      await settleReal(tester, rounds: 1);
    }
    expect(largest(), isNot(before), reason: 'saved on the way to the background');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // One more edit, then the editor goes away at once.
    await tester.tapAt(canvas);
    await tester.tap(find.byIcon(Icons.add_box).first);
    await tester.pump();
    await closeEditor(tester);
    await settleReal(tester, rounds: 20);

    await pumpEditor(tester, const Locale('en'), reopen: dir);
    // The new mount waits for the old one's save before it reads the folder.
    await settleReal(tester, rounds: 30);
    await tester.tap(find.byIcon(Icons.menu).first);
    await _settle(tester);
    expect(find.text(l.editorDocInfo(2048, 2048, 2)), findsOneWidget);
    await tester.tapAt(const Offset(400, 900));
    await _settle(tester);
    await closeEditor(tester);
  });
}
