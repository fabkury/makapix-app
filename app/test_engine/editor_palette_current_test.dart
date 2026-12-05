// The palette row marks the swatch that holds the primary color (user request, 2026-12-05):
// a dot on the swatch, matched by color, that follows the primary from swatch to swatch.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/widgets/painters.dart';

import 'editor_harness.dart';

final _dot = find.byType(CurrentColorDot);

/// The palette-row swatch of [color]: the swatch that shares a Stack with the dot's slot.
Finder _swatch(Color color) => find.byWidgetPredicate(
      (w) => w is AlphaSwatch && w.borderRadius == 3 && w.color.toARGB32() == color.toARGB32(),
    );

/// The color of the swatch the dot sits on.
Color _marked(WidgetTester tester) => tester
    .widget<AlphaSwatch>(find.descendant(
      of: find.ancestor(of: _dot, matching: find.byType(Stack)).first,
      matching: find.byType(AlphaSwatch),
    ))
    .color;

void main() {
  testWidgets('the dot sits on the primary color and follows it', (tester) async {
    await pumpEditor(tester, const Locale('en'));

    // The palette arrives with the restored drawing, a moment after the first frame.
    for (var i = 0; i < 40 && _swatch(const Color(0xFF000000)).evaluate().isEmpty; i++) {
      await settleReal(tester, rounds: 1);
    }

    // A new drawing starts on black, the first color of the default palette.
    expect(_dot, findsOneWidget);
    expect(_marked(tester).toARGB32(), 0xFF000000);

    // The editor takes no input until its drawing is restored, so the tap is retried.
    const white = Color(0xFFFFFFFF);
    for (var i = 0; i < 40 && _marked(tester).toARGB32() != white.toARGB32(); i++) {
      await tester.tap(_swatch(white).first);
      await settleReal(tester, rounds: 2);
    }
    expect(_dot, findsOneWidget, reason: 'the dot moves; it is not added');
    expect(_marked(tester).toARGB32(), white.toARGB32());

    await closeEditor(tester);
  });
}
