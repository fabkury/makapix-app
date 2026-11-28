// The font picker's script filters (docs/text-tool/DESIGN.md "The font picker"): the chips mean
// "made for", the page opens on the chip that suits the text and the current Font, and "All"
// lists the Latin and CJK families apart. Real bundled fonts read from disk; no engine binary.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/text/font_picker_page.dart';
import 'package:makapix_club/editor/text/pixel_font.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

const _dir = 'assets/pixel_fonts';

PixelFontLibrary _library() => PixelFontLibrary.fromManifest(
    File('$_dir/fonts.json').readAsStringSync(), (f) async => File('$_dir/$f').readAsBytesSync());

Future<void> _pump(WidgetTester tester, {required String text, required String currentId}) async {
  final lib = _library();
  await tester.runAsync(lib.loadAll);
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: ThemeData.dark(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: FontPickerPage(library: lib, currentId: currentId, text: text, recents: const []),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

String _selectedChip(WidgetTester tester) {
  for (final id in ['all', 'latin', 'cyrillic', 'cjk']) {
    final chip = tester.widget<ChoiceChip>(find.byKey(ValueKey('font-filter-$id')));
    if (chip.selected) return id;
  }
  return '';
}

void main() {
  test('a chip lists the fonts made for a script, not the ones that contain it', () {
    final lib = _library();
    int count(String f) => lib.entries.where((e) => fontMatchesFilter(e, f)).length;
    expect(count('all'), lib.entries.length);
    expect(count('latin') + count('cjk'), lib.entries.length);
    expect(count('cjk'), lib.entries.where((e) => e.isCjk).length);
    expect(count('latin'), 59);
    expect(count('cyrillic'), 25);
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
}
