// The Emoji tool's bundled set and its picker (ADR 0059). The real assets are read from disk;
// no engine binary and no network.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/emoji/emoji_library.dart';
import 'package:makapix_club/editor/emoji/emoji_picker_page.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

const _dir = 'assets/emoji';

EmojiLibrary _library() => EmojiLibrary.parse(File('$_dir/emoji.bin').readAsBytesSync(),
    File('$_dir/emoji.json').readAsStringSync(), (f) async => File('$_dir/$f').readAsBytesSync());

Future<String?> _pumpPicker(WidgetTester tester, {String lang = 'en', List<String> recents = const []}) async {
  final lib = _library();
  String? picked;
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: ThemeData.dark(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: Locale(lang),
    home: Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () async {
            picked = await Navigator.of(context).push<String>(MaterialPageRoute(
                builder: (_) => EmojiPickerPage(library: lib, recents: recents, languageCode: lang)));
            _result = picked;
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return picked;
}

String? _result;

void main() {
  test('the pack parses: every emoji has a sprite the engine accepts, and the groups cover it', () {
    final lib = _library();
    expect(lib.length, greaterThan(1500));
    expect(lib.groups.map((g) => g.id),
        ['smileys', 'people', 'nature', 'food', 'travel', 'activities', 'objects', 'symbols', 'flags']);
    expect(lib.groups.fold<int>(0, (n, g) => n + g.count), lib.length);
    expect(lib.ids.toSet().length, lib.length, reason: 'ids are unique');
    for (var i = 0; i < lib.length; i++) {
      final s = lib.sprite(i);
      expect(s.width >= 1 && s.width <= 64 && s.height >= 1 && s.height <= 64, isTrue, reason: lib.ids[i]);
      expect(s.rgba.length, s.width * s.height * 4);
      expect(s.rgba.any((b) => b != 0), isTrue, reason: '${lib.ids[i]} is blank');
    }
    expect(lib.ids.first, '1F600');
    expect(lib.indexOf('1F1E7 1F1F7'), isNotNull, reason: 'the flag of Brazil');
    expect(lib.ids.any((id) => id.split(' ').any((c) => int.parse(c, radix: 16) >= 0xF0000)), isFalse,
        reason: 'no private-use extras');
  });

  test('a sprite round-trips through the DSL arguments and the Echo report', () {
    final s = EmojiSprite(2, 1, Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 128]));
    expect(s.dslArgs, '2,1,ff0000ff0000ff80');
    final back = EmojiSprite.fromEcho(jsonDecode('[2,1,"ff0000ff0000ff80"]'));
    expect(back!.rgba, s.rgba);
    expect(EmojiSprite.fromEcho(jsonDecode('[2,1,"ff00"]')), isNull);
    expect(EmojiSprite.fromEcho(null), isNull);
  });

  test('every app language has a name for every emoji, and search finds by name and keyword', () async {
    final lib = _library();
    for (final lang in EmojiLibrary.languages) {
      final names = await lib.names(lang);
      expect(names.names.length, lib.length);
      expect(names.names.where((n) => n.isEmpty), isEmpty, reason: 'unnamed emoji in $lang');
    }
    final brazil = lib.indexOf('1F1E7 1F1F7')!;
    expect((await lib.names('pt')).search('bandeira brasil'), contains(brazil));
    expect((await lib.names('en')).search('BRAZIL'), contains(brazil));
    expect((await lib.names('de')).search('brasilien'), contains(brazil));
    expect((await lib.names('fr')).search('bresil'), contains(brazil), reason: 'accents fold');
    expect((await lib.names('ja')).search('ブラジル'), contains(brazil));
    expect((await lib.names('en')).search('zzzz'), isEmpty);
    expect((await lib.names('en')).search('  '), isEmpty);
    expect(identical(await lib.names('ko'), await lib.names('en')), isTrue, reason: 'unknown languages read English');
  });

  testWidgets('the picker shows a group, switches tabs, and pops with the tapped emoji', (tester) async {
    _result = null;
    await _pumpPicker(tester);
    expect(find.byKey(const ValueKey('emoji-1F600')), findsOneWidget, reason: 'opens on the first group');
    expect(find.byKey(const ValueKey('emoji-tab--1')), findsNothing, reason: 'no Recent tab without recents');
    await tester.tap(find.byKey(const ValueKey('emoji-tab-8')));
    await tester.pump();
    expect(find.byKey(const ValueKey('emoji-1F600')), findsNothing);
    final first = find.byWidgetPredicate((w) => w is InkWell && w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('emoji-1F'));
    await tester.tap(first.first);
    await tester.pumpAndSettle();
    expect(_result, isNotNull);
    expect(_library().indexOf(_result!), isNotNull);
  });

  testWidgets('a horizontal swipe moves between sections, follows on the tab strip, and stops at the ends',
      (tester) async {
    _result = null;
    await _pumpPicker(tester, recents: const ['1F355']);
    final pages = find.byKey(const ValueKey('emoji-pages'));
    bool on(int tab) => tester
        .widget<Semantics>(find.descendant(of: find.byKey(ValueKey('emoji-tab-$tab')), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.selected != null)))
        .properties
        .selected!;
    Future<void> swipe(double dx) async {
      await tester.fling(pages, Offset(dx, 0), 1200);
      await tester.pumpAndSettle();
    }

    expect(on(-1), isTrue, reason: 'opens on Recent');
    await swipe(300);
    expect(on(-1), isTrue, reason: 'Recent is the first end');
    await swipe(-300);
    expect(on(0), isTrue);
    expect(find.byKey(const ValueKey('emoji-1F600')), findsOneWidget, reason: 'the first group');
    await swipe(300);
    expect(on(-1), isTrue, reason: 'and back');

    // To the last section by tab (a jump), then a swipe past it stays put.
    await tester.dragUntilVisible(find.byKey(const ValueKey('emoji-tab-8')), find.byKey(const ValueKey('emoji-tab-0')),
        const Offset(-100, 0));
    await tester.tap(find.byKey(const ValueKey('emoji-tab-8')));
    await tester.pumpAndSettle();
    expect(on(8), isTrue);
    await swipe(-300);
    expect(on(8), isTrue, reason: 'Flags is the last end');
    await swipe(300);
    expect(on(7), isTrue);

    // Walking back by swipes brings each tab into view on the strip.
    for (var g = 6; g >= 0; g--) {
      await swipe(300);
      expect(on(g), isTrue);
      final r = tester.getRect(find.byKey(ValueKey('emoji-tab-$g')));
      expect(r.left >= 0 && r.right <= 800, isTrue, reason: 'tab $g is in view');
    }

    // A search turns swiping off, and clearing it returns to the section it left.
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'pizza');
    await tester.pump();
    expect(find.byKey(const ValueKey('emoji-1F600')), findsNothing);
    await tester.fling(find.byKey(const ValueKey('emoji-grid-search')), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('emoji-1F355')), findsOneWidget, reason: 'still the search results');
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), '');
    await tester.pumpAndSettle();
    expect(on(0), isTrue);
    expect(find.byKey(const ValueKey('emoji-1F600')), findsOneWidget);
  });

  testWidgets('search lists matches in the app language, and recents open first', (tester) async {
    _result = null;
    await _pumpPicker(tester, lang: 'pt', recents: const ['1F355', 'nonsense']);
    expect(find.byKey(const ValueKey('emoji-tab--1')), findsOneWidget);
    expect(find.byKey(const ValueKey('emoji-1F355')), findsOneWidget, reason: 'the recent pizza');
    expect(find.byKey(const ValueKey('emoji-1F600')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'bandeira brasil');
    await tester.pump();
    expect(find.byKey(const ValueKey('emoji-1F1E7 1F1F7')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'qqqqqq');
    await tester.pump();
    expect(find.text('Nenhum emoji encontrado'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'pizza');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('emoji-1F355')));
    await tester.pumpAndSettle();
    expect(_result, '1F355');
  });
}
