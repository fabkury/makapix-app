import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/palette_io.dart';
import 'package:makapix_club/editor/palette_library.dart';
import 'package:makapix_club/editor/palette_page.dart';

class FakePaletteHost implements PaletteHost {
  FakePaletteHost(this.palettes,
      {this.active = 0, this.usedColors = '{"colors":[]}', this.pendingDraft = false, this.extract});
  List<PaletteInfo> palettes;
  int active;
  String usedColors;
  bool pendingDraft;
  final List<String> scripts = [];
  final List<Color> primaries = [];

  /// Overrides the extraction future (e.g. a never-completing one to hold the spinner).
  Future<String> Function()? extract;

  @override
  bool get hasPendingDraft => pendingDraft;

  @override
  ({List<PaletteInfo> palettes, int active}) readPalettes() => (palettes: palettes, active: active);

  @override
  String? run(String dsl) {
    scripts.add(dsl);
    return null;
  }

  @override
  Future<String> extractArtworkColors() => extract != null ? extract!() : Future.value(usedColors);

  @override
  void setPrimary(Color c) => primaries.add(c);
}

const _red = Color(0xFFFF0000);
const _green = Color(0xFF00FF00);

/// Pushes the page over a base route so load-and-return pops are real.
Future<void> pumpPalettePage(
  WidgetTester t,
  FakePaletteHost host, {
  List<PaletteInfo> presets = const [],
  PaletteLibraryStore? library,
}) async {
  final store = library ?? MemoryPaletteLibraryStore();
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    home: Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute(
            builder: (_) => PalettePage(host: host, presetLoader: () async => presets, library: store),
          )),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('renders a card per palette: name, count, active check, empty placeholder',
      (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('Warm', [_red, _green]),
      const PaletteInfo('Blank', []),
    ]);
    await pumpPalettePage(t, host);
    expect(find.text('Warm'), findsOneWidget);
    expect(find.text('Blank'), findsOneWidget);
    expect(find.text('2 colors'), findsOneWidget);
    expect(find.text('0 colors'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget); // only the active card
    expect(find.text('empty'), findsOneWidget);
  });

  testWidgets('a palette too big for 3 rows keeps its height and scrolls sideways', (t) async {
    Color at(int i) => Color(0xFF000000 + i);
    Finder swatch(int i) => find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == at(i));
    final host = FakePaletteHost([
      PaletteInfo('Big', [for (var i = 0; i < 200; i++) at(i)]),
      const PaletteInfo('Small', [_red, _green]),
    ]);
    await pumpPalettePage(t, host);
    expect(find.text('200 colors'), findsOneWidget);
    expect(find.text('…'), findsNothing);

    // Only the big palette scrolls, and its preview is exactly three swatch rows tall.
    final strip = find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal);
    expect(strip, findsOneWidget);
    expect(t.getSize(strip).height, 80);
    expect(swatch(0), findsOneWidget);
    expect(swatch(199), findsNothing); // far to the right, not built yet

    // Dragging right-to-left brings the rest in, down to the last color.
    for (var k = 0; k < 20 && swatch(199).evaluate().isEmpty; k++) {
      await t.drag(strip, const Offset(-300, 0));
      await t.pumpAndSettle();
    }
    expect(swatch(199), findsOneWidget);
    expect(swatch(0), findsNothing);
    expect(host.scripts, isEmpty); // a drag is not a tap: nothing was loaded

    // A tap on the strip still loads the palette, like a tap anywhere else on the card.
    await t.tap(strip);
    await t.pumpAndSettle();
    expect(host.scripts, ['SetActivePalette(0)']);
    expect(find.byType(PalettePage), findsNothing);
  });

  testWidgets('tapping a palette loads it and returns to the editor', (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('A', [_red]),
      const PaletteInfo('B', [_green]),
    ]);
    await pumpPalettePage(t, host);
    await t.tap(find.text('B'));
    await t.pumpAndSettle();
    expect(host.scripts, ['SetActivePalette(1)']);
    expect(find.byType(PalettePage), findsNothing); // popped back
  });

  testWidgets('delete always reconfirms; cancel sends nothing, confirm sends DeletePalette',
      (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('Keep', [_red]),
      const PaletteInfo('Doomed', [_green]),
    ]);
    await pumpPalettePage(t, host);

    await t.longPress(find.text('Doomed'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.widgetWithText(ListTile, 'Delete')); // last tile, below the sheet fold
    await t.tap(find.widgetWithText(ListTile, 'Delete'));
    await t.pumpAndSettle();
    expect(find.text('Delete "Doomed"?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await t.pumpAndSettle();
    expect(host.scripts, isEmpty);

    await t.longPress(find.text('Doomed'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.widgetWithText(ListTile, 'Delete'));
    await t.tap(find.widgetWithText(ListTile, 'Delete'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await t.pumpAndSettle();
    expect(host.scripts, ['DeletePalette(1)']);
  });

  testWidgets('the last palette cannot be deleted (tile disabled)', (t) async {
    final host = FakePaletteHost([const PaletteInfo('Only', [_red])]);
    await pumpPalettePage(t, host);
    await t.longPress(find.text('Only'));
    await t.pumpAndSettle();
    final tile = t.widget<ListTile>(find.widgetWithText(ListTile, 'Delete'));
    expect(tile.enabled, isFalse);
  });

  testWidgets('clear reconfirms on a non-empty palette and is disabled on an empty one',
      (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('Full', [_red, _green]),
      const PaletteInfo('Blank', []),
    ]);
    await pumpPalettePage(t, host);

    await t.longPress(find.text('Blank'));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'Clear')).enabled, isFalse);
    await t.tapAt(const Offset(400, 50)); // dismiss the sheet
    await t.pumpAndSettle();

    await t.longPress(find.text('Full'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.widgetWithText(ListTile, 'Clear')); // below the sheet fold
    await t.tap(find.widgetWithText(ListTile, 'Clear'));
    await t.pumpAndSettle();
    expect(find.text('Clear "Full"?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Clear'));
    await t.pumpAndSettle();
    expect(host.scripts, ['ClearPaletteAt(0)']);
  });

  testWidgets('rename sends a sanitised single-line RenamePaletteAt', (t) async {
    final host = FakePaletteHost([const PaletteInfo('Warm', [_red])]);
    await pumpPalettePage(t, host);
    await t.longPress(find.text('Warm'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, 'Rename'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'a;b "q"');
    await t.tap(find.widgetWithText(FilledButton, 'Rename'));
    await t.pumpAndSettle();
    expect(host.scripts, ["RenamePaletteAt(0, a b 'q')"]);
  });

  testWidgets('tapping a preset imports it as one batched script and returns', (t) async {
    final host = FakePaletteHost([const PaletteInfo('Mine', [_red])]);
    await pumpPalettePage(t, host, presets: [
      const PaletteInfo('Fake Preset', [_red, _green], names: [null, 'B7']),
    ]);
    expect(find.text('Presets'), findsOneWidget);
    await t.tap(find.text('Fake Preset'));
    await t.pumpAndSettle();
    expect(host.scripts, [
      'NewPalette(Fake Preset)\nAddPaletteColor(#FF0000FF)\nAddPaletteColor(#00FF00FF)\n'
          'NamePaletteColor(1, B7)',
    ]);
    expect(find.byType(PalettePage), findsNothing); // popped back
  });

  testWidgets('a preset card credits its author; the NES one names the hardware', (t) async {
    final host = FakePaletteHost([const PaletteInfo('Mine', [_red])]);
    await pumpPalettePage(t, host, presets: const [
      PaletteInfo('Sweetie 16', [_red, _green], credit: 'GrafxKid'),
      PaletteInfo('Nintendo Entertainment System', [_red], credit: kPresetCreditNesHardware),
      PaletteInfo('Uncredited', [_green]),
    ]);
    expect(find.text('by GrafxKid'), findsOneWidget);
    expect(find.text('NES hardware'), findsOneWidget);
    expect(find.textContaining('by '), findsOneWidget, reason: 'a palette with no credit has no line');
    expect(find.textContaining(kPresetCreditNesHardware), findsNothing);
  });

  // The Artwork colors page's own behavior is covered in artwork_colors_page_test.dart; these
  // two pin the palette page's side of the flow: it opens the page, sends nothing itself, and
  // toasts the count only when the page pops one (Accept).
  testWidgets('from-artwork over the color limit: the page says so and nothing is sent', (t) async {
    final host = FakePaletteHost(
      [const PaletteInfo('Mine', [_red])],
      usedColors: '{"over_limit":true}',
    );
    await pumpPalettePage(t, host);
    await t.tap(find.byTooltip('Add palette'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, 'From artwork colors'));
    await t.pumpAndSettle();
    expect(host.scripts, isEmpty);
    expect(find.textContaining('more than 256 colors'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Close'));
    await t.pumpAndSettle();
    expect(find.text('Palettes'), findsOneWidget); // back on the palette page
    expect(host.scripts, isEmpty);
  });

  testWidgets('from-artwork with colors: Accept creates the Artwork colors palette (already sorted) and toasts',
      (t) async {
    final host = FakePaletteHost(
      [const PaletteInfo('Mine', [_red])],
      usedColors: '{"colors":["#FF0000FF","#00FF00FF"]}',
    );
    await pumpPalettePage(t, host);
    await t.tap(find.byTooltip('Add palette'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, 'From artwork colors'));
    await t.pumpAndSettle();
    expect(host.scripts, isEmpty, reason: 'inspecting commits nothing');
    await t.tap(find.widgetWithText(FilledButton, 'Accept'));
    await t.pumpAndSettle();
    expect(host.scripts, ['NewPalette(Artwork colors)\nAddPaletteColor(#FF0000FF)\nAddPaletteColor(#00FF00FF)']);
    expect(find.text('Created "Artwork colors" (2 colors)'), findsOneWidget);
  });

  testWidgets('sort reconfirms; cancel sends nothing, confirm sends SortPaletteAt; single-color disabled',
      (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('One', [_red]),
      const PaletteInfo('Messy', [_red, _green]),
    ]);
    await pumpPalettePage(t, host);

    await t.longPress(find.text('One'));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'Sort')).enabled, isFalse);
    await t.tapAt(const Offset(400, 50)); // dismiss the sheet
    await t.pumpAndSettle();

    await t.longPress(find.text('Messy'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.widgetWithText(ListTile, 'Sort')); // below the sheet fold
    await t.tap(find.widgetWithText(ListTile, 'Sort'));
    await t.pumpAndSettle();
    expect(find.text('Sort "Messy"?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await t.pumpAndSettle();
    expect(host.scripts, isEmpty);

    await t.longPress(find.text('Messy'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.widgetWithText(ListTile, 'Sort')); // below the sheet fold
    await t.tap(find.widgetWithText(ListTile, 'Sort'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Sort'));
    await t.pumpAndSettle();
    expect(host.scripts, ['SortPaletteAt(1)']);
  });

  // ---- My palettes, the starting palette, Apply to artwork ----

  testWidgets('Save to my palettes stores a copy, shows it, and reconfirms before replacing', (t) async {
    final store = MemoryPaletteLibraryStore();
    final host = FakePaletteHost([
      const PaletteInfo('Warm', [_red, _green], names: ['fire', null]),
    ]);
    await pumpPalettePage(t, host, library: store);
    expect(find.textContaining('Nothing saved yet'), findsOneWidget);

    await t.longPress(find.text('Warm'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('pal-save-to-mine')));
    await t.tap(find.byKey(const ValueKey('pal-save-to-mine')));
    await t.pumpAndSettle();
    expect(store.library.single.name, 'Warm');
    expect(store.library.single.colors, [_red, _green]);
    expect(store.library.single.names, ['fire', null]);
    expect(find.text('Saved "Warm" to My palettes'), findsOneWidget);
    expect(find.byKey(const ValueKey('lib-0')), findsOneWidget);
    expect(find.textContaining('Nothing saved yet'), findsNothing);
    expect(host.scripts, isEmpty, reason: 'the drawing is not touched');

    // Saving the same name again asks first; Cancel keeps one entry.
    await t.tap(find.byTooltip('Palette actions').first);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('pal-save-to-mine')));
    await t.tap(find.byKey(const ValueKey('pal-save-to-mine')));
    await t.pumpAndSettle();
    expect(find.text('Replace "Warm"?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await t.pumpAndSettle();
    expect(store.library.length, 1);
  });

  testWidgets('a tap on one of My palettes copies it into the drawing, names included, and returns', (t) async {
    final store = MemoryPaletteLibraryStore(library: [
      const PaletteInfo('Kit', [_red, _green], names: [null, 'leaf']),
    ]);
    final host = FakePaletteHost([const PaletteInfo('Mine', [_red])]);
    await pumpPalettePage(t, host, library: store);
    await t.tap(find.text('Kit'));
    await t.pumpAndSettle();
    expect(host.scripts, [
      'NewPalette(Kit)\nAddPaletteColor(#FF0000FF)\nAddPaletteColor(#00FF00FF)\nNamePaletteColor(1, leaf)',
    ]);
    expect(find.text('Palettes'), findsNothing, reason: 'load-and-return');
  });

  testWidgets('deleting one of My palettes reconfirms', (t) async {
    final store = MemoryPaletteLibraryStore(library: [const PaletteInfo('Kit', [_red])]);
    final host = FakePaletteHost([const PaletteInfo('Mine', [_red])]);
    await pumpPalettePage(t, host, library: store);
    await t.longPress(find.text('Kit'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, 'Delete'));
    await t.pumpAndSettle();
    expect(find.text('Delete "Kit"?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await t.pumpAndSettle();
    expect(store.library, isEmpty);
    expect(find.text('Kit'), findsNothing);
  });

  testWidgets('Use for new drawings sets the starting palette from a preset; Reset clears it', (t) async {
    final store = MemoryPaletteLibraryStore();
    final host = FakePaletteHost([const PaletteInfo('Mine', [_red])]);
    await pumpPalettePage(t, host, library: store, presets: const [
      PaletteInfo('PICO-8', [_red, _green]),
    ]);
    expect(find.text('New drawings start with "Default"'), findsOneWidget);
    expect(find.byKey(const ValueKey('pal-start-reset')), findsNothing);

    await t.ensureVisible(find.text('PICO-8'));
    await t.longPress(find.text('PICO-8'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pal-use-for-new')));
    await t.pumpAndSettle();
    expect(store.start!.name, 'PICO-8');
    expect(store.start!.colors, [_red, _green]);
    expect(find.byKey(const ValueKey('pal-start-line')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('pal-start-line'))).data, 'New drawings start with "PICO-8"');
    expect(find.byIcon(Icons.flag), findsNWidgets(2), reason: 'the line and the badge on the card');
    expect(host.scripts, isEmpty, reason: 'the open drawing is not touched');

    await t.tap(find.byKey(const ValueKey('pal-start-reset')));
    await t.pumpAndSettle();
    expect(store.start, isNull);
    expect(t.widget<Text>(find.byKey(const ValueKey('pal-start-line'))).data, 'New drawings start with "Default"');
  });

  testWidgets('Apply to artwork sends Palettize with the chosen scope and dither, then returns', (t) async {
    final host = FakePaletteHost([
      const PaletteInfo('Blank', []),
      const PaletteInfo('Warm', [_red, _green]),
    ], pendingDraft: true);
    await pumpPalettePage(t, host);

    await t.longPress(find.text('Blank'));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.byKey(const ValueKey('pal-apply'))).enabled, isFalse);
    await t.tapAt(const Offset(400, 50)); // dismiss the sheet
    await t.pumpAndSettle();

    await t.longPress(find.text('Warm'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('pal-apply')));
    await t.tap(find.byKey(const ValueKey('pal-apply')));
    await t.pumpAndSettle();
    expect(find.text('Apply "Warm" to the artwork'), findsOneWidget);
    expect(find.textContaining('pending edit is not included'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await t.pumpAndSettle();
    expect(host.scripts, isEmpty);

    await t.longPress(find.text('Warm'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('pal-apply')));
    await t.tap(find.byKey(const ValueKey('pal-apply')));
    await t.pumpAndSettle();
    await t.tap(find.text('All frames'));
    await t.tap(find.byKey(const ValueKey('pal-apply-dither')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Apply'));
    await t.pumpAndSettle();
    expect(host.scripts, ['Palettize(1,all,true)']);
    expect(find.text('Palettes'), findsNothing, reason: 'back on the canvas');
  });
}
