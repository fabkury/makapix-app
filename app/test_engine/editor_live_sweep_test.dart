// T4-E for Live layers and Effects (ADR 0064; docs/i18n/TESTING.md): the REAL editor in every
// language, walked through everything the feature puts on screen: the Commit pill with Keep
// live, a Live layer's sheet (Effects, Edit, Rasterize armed), the Effects sheet empty, its
// Add list, the settings of every Effect kind, and Apply armed. At every stop: nothing
// overflows, no text is cut off, nothing is left untranslated.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/live/effect_model.dart';
import 'package:makapix_club/editor/live/live_flag.dart';
import 'package:makapix_club/editor/live/live_l10n.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

const _sizes = <String, Size>{
  'phone-small': Size(320, 568),
  'phone': Size(360, 740),
  'tablet-landscape': Size(1280, 800),
};

void main() {
  setUp(() => liveLayersOn = true);
  tearDown(() => liveLayersOn = false);

  for (final locale in allLocales) {
    for (final size in _sizes.entries) {
      testWidgets('Live layers and Effects — $locale @ ${size.key}', (tester) async {
        await pumpEditor(tester, locale, size: size.value);
        final l = l10nFor(locale);
        final lang = locale.languageCode;
        final problems = <String>[];
        final sheet = find.byType(BottomSheet);

        Future<void> check(String where) async {
          await settleReal(tester, rounds: 2);
          final err = tester.takeException();
          if (err != null) problems.add('$where: ${describeException(err)}');
          for (final t in truncatedTexts(tester)
              .where((t) => kSweepTextScale == 1.0 || !(t.ellipsized || t.brokenWord))) {
            // The help band behind the sheets is the tool sweep's business.
            if (sheet.evaluate().isEmpty) continue;
            if (find.descendant(of: sheet, matching: find.text(t.text)).evaluate().isEmpty) continue;
            // "Choose…" in the layer sheet's copy row is too narrow in Portuguese and Russian
            // on the smallest phone. It predates this feature and is the chrome sweep's finding.
            if (t.text == l.layerCopyChoose) continue;
            problems.add('$where: cut off: $t');
          }
          for (final t in clippedTexts(tester)) {
            if (sheet.evaluate().isNotEmpty && find.descendant(of: sheet, matching: find.text(t)).evaluate().isEmpty) continue;
            problems.add('$where: cut by its container: "$t"');
          }
          final left = switch (lang) {
            // "fx" and the axis letters are the same in every language.
            'ru' || 'ja' || 'zh' => leftoverLatin(tester, allow: const ['fx', 'X', 'Y', 'cleanEdge']),
            'en' => const <String>[],
            _ => leftoverEnglish(tester, lang),
          };
          for (final t in left) {
            problems.add('$where: not translated: "$t"');
          }
          if (size.key == 'phone') {
            final slug = where.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
            await screenshot(tester, 'editor-live-${slug}_$lang');
          }
        }

        Future<void> tap(Finder f) async {
          await tapVisible(tester, f);
          await settleReal(tester, rounds: 9);
        }

        // A Shape Draft, kept live.
        final shapeTile = find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == 'Shape');
        await tap(shapeTile);
        final keep = find.byKey(const ValueKey('keep-live'));
        final canvas = Offset(size.value.width / 2, size.value.height * 0.3);
        for (var i = 0; i < 40 && keep.evaluate().isEmpty; i++) {
          final g = await tester.startGesture(canvas - const Offset(30, 30));
          await tester.pump(const Duration(milliseconds: 30));
          await g.moveBy(const Offset(30, 20));
          await tester.pump(const Duration(milliseconds: 30));
          await g.moveBy(const Offset(20, 30));
          await tester.pump(const Duration(milliseconds: 30));
          await g.up();
          await settleReal(tester, rounds: 3);
        }
        if (keep.evaluate().isEmpty) fail('no Keep live button for a shape Draft');
        expect(find.byTooltip(l.liveKeepLive), findsOneWidget);
        await check('commit pill with keep live');
        await tester.tap(keep);
        await settleReal(tester, rounds: 6);

        // The Shape layer's sheet.
        final badge = find.byKey(const ValueKey('layer-badge-1'));
        if (badge.evaluate().isEmpty) fail('the Shape layer has no badge');
        Future<void> openSheet() async {
          await tester.ensureVisible(badge);
          await tester.pump();
          await tester.longPressAt(tester.getCenter(find.ancestor(of: badge, matching: find.byType(GestureDetector)).first));
          await settleReal(tester, rounds: 9);
        }

        await openSheet();
        await check('layer sheet, live layer');
        await tap(find.byKey(const ValueKey('layer-rasterize')));
        await check('layer sheet, rasterize armed');

        // The Effects sheet: empty, the Add list, then every kind's settings.
        await tap(find.byKey(const ValueKey('layer-effects')));
        await check('effects sheet, empty');
        var first = true;
        for (final kind in kFxKinds) {
          await tap(find.byKey(const ValueKey('fx-add')));
          if (first) {
            await check('effects sheet, add list');
            first = false;
          }
          await tap(find.text(fxName(l, kind)).last);
          if (kind == 'gradient') {
            // A new Gradient overlay opens on the canvas to be placed (ADR 0075): the sheet is
            // gone until Commit brings it back on that Effect.
            await check('gradient overlay on the canvas');
            await tester.tap(find.byIcon(Icons.check).last);
            await settleReal(tester, rounds: 9);
          }
          if (kind == 'transform') {
            // A new Transform opens on the canvas as the Transform box (ADR 0086), with its
            // own tool row and control tip; Commit brings the sheet back on that Effect.
            await check('transform box on the canvas');
            await tester.tap(find.byIcon(Icons.check).last);
            await settleReal(tester, rounds: 9);
          }
          await check('effects sheet, $kind');
        }
        await tap(find.byKey(const ValueKey('fx-apply')));
        await check('effects sheet, apply armed');

        await closeEditor(tester);
        expect(problems, isEmpty, reason: problems.join('\n'));
      });
    }
  }
}
