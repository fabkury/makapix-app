// Sanity tests for the generated custom icon set (makapix_icons.g.dart) and
// its ToolDef wiring. Pure widget/data tests — no engine or network.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/live/effect_model.dart';
import 'package:makapix_club/editor/live/live_l10n.dart';
import 'package:makapix_club/editor/makapix_icon.dart';
import 'package:makapix_club/editor/tools.dart';

void main() {
  test('generated icon op streams are well-formed', () {
    expect(MpxIcons.all.length, 16);
    const opLen = [3, 3, 7, 1]; // moveTo, lineTo, cubicTo, close
    for (final icon in MpxIcons.all) {
      expect(icon.segs, isNotEmpty);
      for (final seg in icon.segs) {
        final o = seg.ops;
        expect(o.first.toInt(), 0, reason: 'segment must start with moveTo');
        var i = 0;
        while (i < o.length) {
          final op = o[i].toInt();
          expect(op, inInclusiveRange(0, 3));
          i += opLen[op];
        }
        expect(i, o.length, reason: 'op stream must terminate exactly');
        for (final v in o) {
          expect(v.isFinite, isTrue);
        }
      }
    }
  });

  test('every tool has exactly one icon source (Material xor custom)', () {
    for (final t in [...tools, undoToolDef, redoToolDef]) {
      expect((t.icon == null) ^ (t.custom == null), isTrue, reason: t.dsl);
    }
  });

  testWidgets('all custom icons build and paint at row-3 size', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Wrap(children: [
          for (final icon in MpxIcons.all) MakapixIcon(icon, size: 18),
        ]),
      ),
    ));
    expect(find.byType(MakapixIcon), findsNWidgets(16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('iconWidget renders both custom and Material tools', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Wrap(children: [
          for (final t in tools) t.iconWidget(size: 18, color: Colors.white),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
  testWidgets('every Effect kind has a symbol of its own or its tool\'s', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Wrap(children: [
          for (final k in kFxKinds) fxKindIcon(k, size: 28, color: Colors.white),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
    // The four kinds with no matching tool are drawn; the other six wear a tool's icon, and
    // none falls back to the stand-in.
    expect(find.byType(MakapixIcon), findsNWidgets(4));
    expect(find.byType(Icon), findsNWidgets(6));
    expect(find.byIcon(Icons.auto_awesome), findsNothing);
  });
}
