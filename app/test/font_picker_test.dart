// The font picker's script filters (docs/text-tool/DESIGN.md "The font picker"): the chips mean
// "made for", the page opens on the chip that suits the text and the current Font, and "All"
// lists the Latin and CJK families apart. Real bundled fonts read from disk; no engine binary.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/text/font_picker_page.dart';
import 'package:makapix_club/editor/text/pixel_font.dart';
import 'package:makapix_club/editor/text/text_draft_painter.dart';
import 'package:makapix_club/editor/text/text_layout.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

const _dir = 'assets/pixel_fonts';

PixelFontLibrary _library() => PixelFontLibrary.fromManifest(
    File('$_dir/fonts.json').readAsStringSync(), (f) async => File('$_dir/$f').readAsBytesSync());

Future<void> _pump(
  WidgetTester tester, {
  required String text,
  required String currentId,
  int previewScale = kFontPreviewScaleDefault,
  ValueChanged<int>? onPreviewScale,
}) async {
  final lib = _library();
  await tester.runAsync(lib.loadAll);
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: ThemeData.dark(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: FontPickerPage(
      library: lib,
      currentId: currentId,
      text: text,
      recents: const [],
      previewScale: previewScale,
      onPreviewScale: onPreviewScale,
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

String _previewValue(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('font-preview-value'))).data!;

bool _stepEnabled(WidgetTester tester, String id) =>
    tester.widget<IconButton>(find.byKey(ValueKey('font-preview-$id'))).onPressed != null;

Size _sampleSize(WidgetTester tester, String fontId) => tester.getSize(
    find.descendant(of: find.byKey(ValueKey('font-sample-$fontId')), matching: find.byType(CustomPaint)));

String _selectedChip(WidgetTester tester) {
  for (final id in ['all', 'latin', 'cyrillic', 'cjk']) {
    final chip = tester.widget<ChoiceChip>(find.byKey(ValueKey('font-filter-$id')));
    if (chip.selected) return id;
  }
  return '';
}

void main() {
  test('every Latin and Cyrillic library font draws Russian, accents, № and ™ after the trim', () async {
    // The trim (tools/fonts/build_fonts.py LATIN_KEEP) keeps Letterlike Symbols and IPA
    // Extensions on purpose: № is everyday Russian, and ə pairs with the kept capital Ə.
    final lib = _library();
    final ids = [for (final e in lib.entries) if (e.id.startsWith('latin.')) e.id];
    expect(ids, hasLength(14));
    // Minipixel and Pixellari never had № or ™, before or after the trim.
    const neverHadSigns = {'latin.minipixel', 'latin.pixellari'};
    for (final id in ids) {
      final font = (await lib.load(id))!;
      expect(font.missingIn('Съешь ещё этих булок · Größe ¿Qué? Ação'), 0, reason: id);
      expect(font.missingIn('№ 5 ™'), neverHadSigns.contains(id) ? 2 : 0, reason: id);
    }
  });

  test('a chip lists the fonts made for a script, not the ones that contain it', () {
    final lib = _library();
    int count(String f) => lib.entries.where((e) => fontMatchesFilter(e, f)).length;
    expect(count('all'), lib.entries.length);
    expect(count('latin') + count('cjk'), lib.entries.length);
    expect(count('cjk'), lib.entries.where((e) => e.isCjk).length);
    expect(count('latin'), 73); // 59 VEXED + 14 from the Latin and Cyrillic library
    expect(count('cyrillic'), 39); // 25 VEXED + all 14 of the library
    // Every CJK font carries Latin letters; none is a Latin or Cyrillic font.
    for (final e in lib.entries.where((e) => e.isCjk)) {
      expect(e.scripts, contains('latin'), reason: e.id);
      expect(fontMatchesFilter(e, 'latin'), isFalse, reason: e.id);
      expect(fontMatchesFilter(e, 'cyrillic'), isFalse, reason: e.id);
    }
  });

  test('the opening chip follows the current font when it can draw the text, else the text', () {
    final lib = _library();
    final latin = lib.entry('vexed.everyday_standard')!;
    final ja = lib.entry('fusion.12.ja')!;
    String f(String text, PixelFontEntry? cur, bool can) =>
        initialFontFilter(text: text, current: cur, currentCanDraw: can);
    expect(f('', latin, true), 'latin');
    expect(f('Hello', latin, true), 'latin');
    expect(f('Привет', latin, true), 'cyrillic');
    expect(f('Привет', latin, false), 'cyrillic');
    expect(f('こんにちは', latin, false), 'cjk');
    expect(f('한국어', latin, false), 'cjk');
    expect(f('Hello 世界', latin, false), 'cjk');
    // A CJK font picked on purpose for Latin words stays in view.
    expect(f('Hello', ja, true), 'cjk');
    expect(f('', ja, true), 'cjk');
    expect(f('Hello', null, false), 'latin');
  });

  testWidgets('Latin words open on the Latin fonts; All lists the Latin family first', (tester) async {
    await _pump(tester, text: 'Hello', currentId: 'vexed.everyday_standard');
    expect(_selectedChip(tester), 'latin');
    expect(find.byKey(const ValueKey('font-section-latin')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('font-filter-all')));
    await tester.pump();
    expect(find.byKey(const ValueKey('font-section-latin')), findsOneWidget);
    expect(find.byKey(const ValueKey('font-section-cjk')), findsNothing); // far below, not built yet
  });

  test('the missing count counts different characters, not occurrences', () async {
    final font = (await _library().load('vexed.everyday_standard'))!;
    expect(font.missingIn('あああ'), 3);
    expect(font.missingDistinctIn('あああ'), 1);
    expect(font.missingDistinctIn('あいう\nあ'), 3);
    expect(font.missingDistinctIn('Hello'), 0);
  });

  testWidgets('a font that cannot draw the text says how much it lacks, the closest first', (tester) async {
    // On the Latin chip, "Жあ" splits the fonts: Minipixel and Cozette draw both; the Fonts with
    // Cyrillic lack one character, the rest lack two.
    await _pump(tester, text: 'Жあ', currentId: 'latin.cozette');
    await tester.tap(find.byKey(const ValueKey('font-filter-latin')));
    await tester.pump();
    expect(find.byKey(const ValueKey('font-missing-latin.cozette')), findsNothing);
    final labels = [
      for (final t in tester.widgetList<Text>(find.byWidgetPredicate(
          (w) => w is Text && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('font-missing-'))))
        t.data!,
    ];
    expect(labels, isNotEmpty);
    expect(labels.first, '1 character missing');
    // Fewest first: no "1" label below a "2" label among the rows built so far.
    expect(labels.skipWhile((l) => l.startsWith('1 ')).every((l) => !l.startsWith('1 ')), isTrue);
  });

  testWidgets('Japanese text over a Latin font opens on the CJK fonts', (tester) async {
    await _pump(tester, text: 'こんにちは', currentId: 'vexed.everyday_standard');
    expect(_selectedChip(tester), 'cjk');
    expect(find.byKey(const ValueKey('font-row-vexed.everyday_standard')), findsNothing);
  });

  testWidgets('a CJK font picked for Latin words opens on CJK, and All leads with CJK', (tester) async {
    await _pump(tester, text: 'Hello', currentId: 'fusion.12.ja');
    expect(_selectedChip(tester), 'cjk');
    await tester.tap(find.byKey(const ValueKey('font-filter-all')));
    await tester.pump();
    expect(find.byKey(const ValueKey('font-section-cjk')), findsOneWidget);
    expect(find.byKey(const ValueKey('font-section-latin')), findsNothing);
  });

  testWidgets('the Preview size ticker rescales every sample in whole steps and reports each one',
      (tester) async {
    const id = 'vexed.everyday_tiny'; // the first row of the list
    final told = <int>[];
    await _pump(tester, text: 'Hi', currentId: id, onPreviewScale: told.add);
    expect(_previewValue(tester), '2x');
    final at2 = _sampleSize(tester, id);
    await tester.tap(find.byKey(const ValueKey('font-preview-plus')));
    await tester.pump();
    expect(_previewValue(tester), '3x');
    expect(_sampleSize(tester, id), at2 * 1.5);
    await tester.tap(find.byKey(const ValueKey('font-preview-minus')));
    await tester.tap(find.byKey(const ValueKey('font-preview-minus')));
    await tester.pump();
    expect(_previewValue(tester), '1x');
    expect(_sampleSize(tester, id), at2 * 0.5);
    expect(told, [3, 2, 1]);
    // The floor: the minus goes dead and a tap on it changes nothing.
    expect(_stepEnabled(tester, 'minus'), isFalse);
    await tester.tap(find.byKey(const ValueKey('font-preview-minus')), warnIfMissed: false);
    await tester.pump();
    expect(_previewValue(tester), '1x');
    expect(told, [3, 2, 1]);
  });

  testWidgets('the Preview size opens where it was left, stops at 6x, and stays pinned', (tester) async {
    await _pump(tester, text: 'Hello', currentId: 'vexed.everyday_standard', previewScale: 5);
    expect(_previewValue(tester), '5x');
    await tester.tap(find.byKey(const ValueKey('font-preview-plus')));
    await tester.pump();
    expect(_previewValue(tester), '6x');
    expect(_stepEnabled(tester, 'plus'), isFalse);
    // The list scrolls under the ticker.
    final before = tester.getTopLeft(find.byKey(const ValueKey('font-preview-value')));
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(const ValueKey('font-preview-value'))), before);
  });

  testWidgets('an out-of-range remembered Preview size is clamped', (tester) async {
    await _pump(tester, text: '', currentId: 'vexed.everyday_standard', previewScale: 99);
    expect(_previewValue(tester), '6x');
  });

  testWidgets('a sample wider than its row scrolls sideways',
      (tester) async {
    const id = 'vexed.everyday_tiny'; // the first row of the list
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester,
        text: 'The quick brown fox jumps over it', currentId: id, previewScale: 6); // cut to 32 characters
    final sample = find.byKey(const ValueKey('font-sample-$id'));
    final scroll = tester.widget<SingleChildScrollView>(sample);
    expect(scroll.scrollDirection, Axis.horizontal);
    expect(_sampleSize(tester, id).width, greaterThan(tester.getSize(sample).width));
    final position = tester.state<ScrollableState>(find.descendant(of: sample, matching: find.byType(Scrollable))).position;
    expect(position.pixels, 0);
    await tester.drag(sample, const Offset(-120, 0));
    await tester.pump();
    expect(position.pixels, greaterThan(0));
  });

  test('a sample makes room for ink and markers that stick out of the line box', () async {
    // Nothing a row draws may be cut: a descender below the box the Font's metrics declare
    // (the p of Company Contract), or a Missing-glyph marker taller than the ascent.
    final lib = _library();
    await lib.loadAll();
    var inkOut = 0, markerOut = 0;
    for (final e in lib.entries) {
      final font = lib.peek(e.id)!;
      for (final text in [e.name, 'Gyp \u{10FFFD}\u{10FFFD}']) {
        final layout = layoutText(fontSampleText(text, e), font);
        final (l, t, r, b) = TextSamplePainter.extentOf(layout);
        expect(l <= 0 && t <= 0 && r >= layout.boxWidth && b >= layout.boxHeight, isTrue, reason: e.id);
        final m = layout.mask;
        if (m != null) {
          expect(layout.maskX >= l && layout.maskY >= t, isTrue, reason: e.id);
          expect(layout.maskX + m.width <= r && layout.maskY + m.height <= b, isTrue, reason: e.id);
          if (layout.maskY < 0 || layout.maskY + m.height > layout.boxHeight) inkOut++;
        }
        for (final k in layout.missing) {
          expect(k.x >= l && k.y >= t && k.x + k.w <= r && k.y + k.h <= b, isTrue, reason: e.id);
          if (k.y < 0) markerOut++;
        }
        expect(TextSamplePainter.sizeFor(layout, 3), Size((r - l) * 3.0, (b - t) * 3.0), reason: e.id);
      }
    }
    // Both cases exist in the bundled fonts, so the room is really needed.
    expect(inkOut, greaterThan(0));
    expect(markerOut, greaterThan(0));
  });

  testWidgets('a tap on a sample still picks its font', (tester) async {
    const id = 'vexed.everyday_tiny';
    final lib = _library();
    await tester.runAsync(lib.loadAll);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: ThemeData.dark(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: const SizedBox(),
    ));
    String? picked;
    nav.currentState!
        .push<String>(MaterialPageRoute(
            builder: (_) => FontPickerPage(library: lib, currentId: null, text: 'Hi', recents: const [])))
        .then((v) => picked = v);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('font-sample-$id')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(picked, id);
  });
}
