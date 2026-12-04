// Real-UI screenshots of the Makapix Editor for the marketing wall (docs/marketing/wall/).
//
// Every picture is the REAL EditorPage driving the real engine, scripted like a widget test:
//
//     cargo build -p makapix-ffi --release                       # from the repo root, once
//     flutter test tool/marketing_shots/wall_shots_test.dart     # from app/
//
// The PNGs land in docs/marketing/wall/shots/ at 3x (1236 x 2745 for the 412 x 915 phone).
// WALL_LOCALE picks the app language (en when unset); another language's shots land in
// shots/<language>/, so every store language shows its own screens.
// Nothing here asserts on the app; a shot that cannot reach its state fails alone, and the
// other shots are still written.
//
// Artwork: only the four cleared pieces under docs/marketing/art/club/ (see [_art]). Each is
// turned into a .mkpx in process (the engine's own importer) and placed in the drawing store
// as the current drawing, so the editor opens on it as an ordinary drawing of the artist's.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/emoji/emoji_library.dart';
import 'package:makapix_club/editor/frames/frame_tile.dart';
import 'package:makapix_club/editor/layers/layers_page.dart';
import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';
import 'package:makapix_club/engine_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_engine/editor_harness.dart';

final _lang = Platform.environment['WALL_LOCALE'] ?? 'en';
final _en = Locale(_lang); // the language of this run (the name is from the English-only days)
final _outDir = _lang == 'en' ? '../docs/marketing/wall/shots' : '../docs/marketing/wall/shots/$_lang';
const _artDir = '../docs/marketing/art/club';

/// The cleared artwork: file stem -> (canvas side, title shown by the editor).
const _art = <String, (int, String)>{
  'cozy_blizzard': (128, 'Cozy Blizzard'),
  'daydream': (256, 'Daydream'),
  'brave_bear': (128, 'Brave Bear'),
  'senna_fixed': (154, 'Senna'),
};

/// Every tool on the grid: nothing hidden, and the hide-on-arrival set already applied.
Map<String, Object> get _allToolsPrefs => {
      'tool_hidden_v1': <String>[],
      'tool_hidden_arrived_v1': kHiddenOnArrivalTools.toList(),
    };

final _l = l10nFor(_en);

// ---- the 412 x 915 portrait layout, in logical pixels ----

/// The canvas fills the width from y = 121 to y = 532; one 128-pixel artwork pixel is 3.2 wide.
const _canvasCenter = Offset(206, 326);

/// The center of the film roll's tile for frame [n] (1-based), with the roll unscrolled.
Offset _frameTile(int n) => Offset(81 + 56.0 * (n - 1), 35);

/// The first tile of the layer strip.
const _layerTile = Offset(78, 611);

/// Palette swatches of the default palette (two rows of nine).
const _yellow = Offset(347, 707);
const _white = Offset(67, 740);
const _orange = Offset(242, 740);
const _red = Offset(207, 707);
const _cyan = Offset(312, 740);

// ---- finders ----

final _boundary = find.byWidgetPredicate(
    (w) => w is RepaintBoundary && w.key is GlobalKey && '${w.key}'.contains('l10n screenshot'));
final _optionsRow = find.byKey(const ValueKey('editor-options-row'));
final _commit = find.byIcon(Icons.check);
final _emojiPick = find.byKey(const ValueKey('emoji-pick-button'));
final _emojiOutline = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EmojiDraftPainter);
final _fontButton = find.byKey(const ValueKey('text-font-button'));
final _textField = find.byKey(const ValueKey('editor-text-field'));
final _sheet = find.byType(BottomSheet);

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
Finder _inRow(Finder f) => find.descendant(of: _optionsRow, matching: f);
Finder _tipStarting(String prefix) =>
    find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith(prefix));

// ---- capture ----

/// Writes the whole screen as `<name>.png` at 3x.
Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(_boundary.first);
  await _writePng(tester, boundary, '$_outDir/$name.png', 3);
}

Future<void> _writePng(WidgetTester tester, RenderRepaintBoundary boundary, String path, double ratio) async {
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// One shot (or a small group that shares a setup). Shadows are painted as the app paints
/// them; the test binding wants its default back before the body returns.
void _shot(String description, Future<void> Function(WidgetTester tester) body) {
  testWidgets(description, (tester) async {
    debugDisableShadows = false;
    try {
      await body(tester);
    } finally {
      debugDisableShadows = true;
    }
  });
}

// ---- setup ----

int _opened = 0;

/// Opens the editor on [art] as its current drawing, with [prefs] as the stored preferences.
Future<void> _openArt(
  WidgetTester tester,
  String art, {
  Map<String, Object> prefs = const {},
  Size size = const Size(412, 915),
}) async {
  final (side, title) = _art[art]!;
  final dir = fakeAppDirs(tester);
  final engine = Engine(side, side);
  late final List<int> doc;
  late final int frames;
  try {
    final ok = engine.importImage(File('$_artDir/$art.webp').readAsBytesSync(), mode: 1, asLayer: false);
    if (!ok) fail('the engine could not import $art.webp');
    frames = engine.frameCount;
    doc = engine.save();
  } finally {
    engine.dispose();
  }
  // A new id per test: the editor waits on the previous owner of a drawing's folder, and a
  // future left by an earlier test's zone never completes.
  final id = 'dwg_wall_${art}_${_opened++}';
  final folder = Directory('${dir.path}/drawings/$id')..createSync(recursive: true);
  File('${folder.path}/doc.mkpx').writeAsBytesSync(doc);
  final now = DateTime.utc(2026, 12, 1, 12).toIso8601String();
  File('${folder.path}/meta.json').writeAsStringSync(jsonEncode({
    'schema': 1,
    'id': id,
    'title': title,
    'createdAt': now,
    'updatedAt': now,
    'width': side,
    'height': side,
    'frameCount': frames,
  }));
  SharedPreferences.setMockInitialValues({...prefs, 'editor.currentDrawingId': id});
  await pumpEditor(tester, _en, size: size, reopen: dir);
  // Restored once the film roll shows a second frame; the canvas takes input from then on.
  for (var i = 0; i < 100 && frames > 1 && find.text('2').evaluate().isEmpty; i++) {
    await settleReal(tester, rounds: 1);
  }
  // The seeded folder has no Journal, so the editor cuts a fresh chapter for it and then sends
  // the engine its tool settings. Unmounting inside that window frees the engine under the
  // send (a panic in the engine, which ends the test process), so wait for the chapter to be
  // on disk. A file operation advances one step per round under the test clock.
  final journal = File('${folder.path}/journal.mkpxj');
  bool anchored() => journal.existsSync() && journal.readAsStringSync().contains('reason=reanchor');
  for (var i = 0; i < 200 && !anchored(); i++) {
    await settleReal(tester, rounds: 1);
  }
  if (!anchored()) fail('the Journal of $id never anchored');
  await settleReal(tester, rounds: 8);
}

Future<void> _selectTool(WidgetTester tester, String dsl) async {
  // The grid starts right of the pinned Undo / Redo column.
  await _reveal(tester, _tile(dsl).first, left: 64);
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 3);
}

/// Scrolls [f] into view only when it is not wholly on screen, and then to the middle of its
/// scroller, so a row that already shows its target is photographed as it was.
Future<void> _reveal(WidgetTester tester, Finder f, {double left = 0}) async {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  final r = tester.getRect(f);
  if (r.left >= left && r.right <= screen.width && r.top >= 0 && r.bottom <= screen.height) return;
  await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _tap(WidgetTester tester, Finder f, {int rounds = 3}) async {
  await _reveal(tester, f.first);
  await tester.tap(f.first);
  await settleReal(tester, rounds: rounds);
}

Future<void> _tapAt(WidgetTester tester, Offset at, {int rounds = 2}) async {
  await tester.tapAt(at);
  await settleReal(tester, rounds: rounds);
}

/// A finger drag with several move events, as the canvas sees a real one.
Future<void> _drag(WidgetTester tester, Offset from, Offset by, {int steps = 8}) async {
  final g = await tester.startGesture(from);
  for (var i = 0; i < steps; i++) {
    await g.moveBy(by / steps.toDouble());
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await settleReal(tester, rounds: 3);
}

/// Repeats [gesture] until [done]: the editor takes no canvas input until its drawing is
/// restored and journaled (ADR 0014), silently.
Future<void> _until(WidgetTester tester, bool Function() done, Future<void> Function() gesture, String what) async {
  for (var i = 0; i < 40 && !done(); i++) {
    await gesture();
    await settleReal(tester, rounds: 3);
  }
  if (!done()) fail(what);
}

ScrollPosition _rowPosition(WidgetTester tester) =>
    tester.widget<SingleChildScrollView>(_inRow(find.byType(SingleChildScrollView)).first).controller!.position;

/// Scrolls the tool options row to its start or its end.
Future<void> _scrollRow(WidgetTester tester, {required bool toEnd}) async {
  final p = _rowPosition(tester);
  p.jumpTo(toEnd ? p.maxScrollExtent : 0);
  await settleReal(tester, rounds: 3);
}

Future<void> _pop(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await settleReal(tester, rounds: 6);
}

/// The Frames page draws its thumbnails four per frame, the newest request first, so the
/// top row is the last to arrive: wait until every tile on screen has its picture.
Future<void> _waitFrameThumbs(WidgetTester tester) async {
  bool done() {
    final tiles = tester.widgetList<FrameTile>(find.byType(FrameTile));
    return tiles.isNotEmpty && tiles.every((t) => t.image != null);
  }

  for (var i = 0; i < 600 && !done(); i++) {
    await settleReal(tester, rounds: 1);
  }
  if (!done()) fail('some Frames page thumbnails never arrived');
  await settleReal(tester, rounds: 4);
}

Future<void> _waitFonts(WidgetTester tester) async {
  bool loaded() => find.descendant(of: _fontButton, matching: find.textContaining(' px')).evaluate().isNotEmpty;
  for (var i = 0; i < 80 && !loaded(); i++) {
    await settleReal(tester, rounds: 1);
  }
  if (!loaded()) fail('the bundled fonts never loaded');
}

Future<void> _waitEmoji(WidgetTester tester) async {
  bool loaded() => tester.widget<ElevatedButton>(_emojiPick).onPressed != null;
  for (var i = 0; i < 80 && !loaded(); i++) {
    await settleReal(tester, rounds: 1);
  }
  if (!loaded()) fail('the emoji never loaded');
}

void main() {
  // ---------------------------------------------------------------- P1

  _shot('editor_hero', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _shoot(tester, 'editor_hero');
    await closeEditor(tester);
  });

  _shot('editor_tools_all', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: {..._allToolsPrefs, 'toolbar_3row_v1': true});
    await _shoot(tester, 'editor_tools_all');
    // The grid is wider than a phone: its far end is a second picture.
    await tester.ensureVisible(_tile('Onion').first);
    await settleReal(tester, rounds: 3);
    await _shoot(tester, 'editor_tools_all_b');
    await closeEditor(tester);
  });

  _shot('editor_tools_all_wide', (tester) async {
    // A tablet in portrait, where the three rows hold every tool at once.
    await _openArt(tester, 'cozy_blizzard',
        prefs: {..._allToolsPrefs, 'toolbar_3row_v1': true}, size: const Size(900, 1280));
    await _shoot(tester, 'editor_tools_all_wide');
    await closeEditor(tester);
  });

  _shot('tool_icons', (tester) async {
    await tester.runAsync(loadAppFonts);
    final key = GlobalKey();
    final seen = <String>{};
    final listing = <Map<String, String>>[];
    for (final t in tools) {
      if (!seen.add(t.dsl)) continue;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(width: 96, height: 96, child: Center(child: t.iconWidget(size: 96, color: Colors.white))),
          ),
        ),
      ));
      await tester.pump();
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await _writePng(tester, boundary, '$_outDir/tool_icons/${t.dsl}.png', 2);
      listing.add({'dsl': t.dsl, 'name': t.name(_l), 'short': t.shortLabel(_l)});
    }
    File('$_outDir/tool_icons/tools.json')
        .writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(listing)}\n');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  _shot('row_brush', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: {'editor.aa_v1': true});
    await _selectTool(tester, 'Brush');
    if (_rowPosition(tester).maxScrollExtent <= 0) {
      await _shoot(tester, 'row_brush');
    } else {
      // Size, AA, and Draft do not fit one phone width: the row's start, then its end.
      await _shoot(tester, 'row_brush_a');
      await _scrollRow(tester, toEnd: true);
      await _shoot(tester, 'row_brush_b');
    }
    await closeEditor(tester);
  });

  _shot('row_gradient', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: {'editor.gradientCount_v1': 8});
    await _selectTool(tester, 'Gradient');
    await _shoot(tester, 'row_gradient');
    await _scrollRow(tester, toEnd: true);
    await _shoot(tester, 'row_gradient_b');
    await closeEditor(tester);
  });

  _shot('patterns_page', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'Brush');
    await _tap(tester, _inRow(_tipStarting(_l.optPattern)), rounds: 12);
    await _shoot(tester, 'patterns_page');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('dither_page', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'Gradient');
    await _tap(tester, _inRow(_tipStarting(_l.optDither)), rounds: 12);
    await _shoot(tester, 'dither_page');
    await tester.dragFrom(const Offset(206, 760), const Offset(0, -620));
    await settleReal(tester, rounds: 8);
    await _shoot(tester, 'dither_page_2');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('font_picker', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'Text');
    await _waitFonts(tester);
    await _tap(tester, _fontButton, rounds: 25);
    await _shoot(tester, 'font_picker');
    // Further down the Latin list, where the display fonts are.
    for (var i = 0; i < 5; i++) {
      await tester.dragFrom(const Offset(206, 760), const Offset(0, -560));
      await settleReal(tester, rounds: 2);
    }
    await settleReal(tester, rounds: 10);
    await _shoot(tester, 'font_picker_2');
    // Back to the top, where the script filter is; then the CJK fonts.
    for (var i = 0; i < 8; i++) {
      await tester.dragFrom(const Offset(206, 240), const Offset(0, 560));
      await settleReal(tester, rounds: 1);
    }
    await _tap(tester, find.byKey(const ValueKey('font-filter-cjk')), rounds: 20);
    await _shoot(tester, 'font_picker_cjk');
    for (var i = 0; i < 3; i++) {
      await tester.dragFrom(const Offset(206, 760), const Offset(0, -560));
      await settleReal(tester, rounds: 2);
    }
    await settleReal(tester, rounds: 10);
    await _shoot(tester, 'font_picker_cjk_2');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('emoji_picker', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'Emoji');
    await _waitEmoji(tester);
    await _tap(tester, _emojiPick, rounds: 10);
    await _tap(tester, find.byKey(const ValueKey('emoji-tab-2')), rounds: 20); // Animals & Nature
    await _shoot(tester, 'emoji_picker');
    await _tap(tester, find.byKey(const ValueKey('emoji-tab-3')), rounds: 20); // Food & Drink
    await _shoot(tester, 'emoji_picker_food');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('frames_page', (tester) async {
    await _openArt(tester, 'daydream', prefs: {'editor.framesColumns_v1': 6});
    await tester.longPressAt(_frameTile(1));
    await settleReal(tester, rounds: 6);
    await _tap(tester, find.descendant(of: _sheet, matching: find.text(_l.menuFrames)), rounds: 10);
    await _waitFrameThumbs(tester);
    for (var i = 8; i <= 16; i++) {
      await tester.tap(find.byType(FrameTile).at(i));
      await tester.pump(const Duration(milliseconds: 400));
    }
    await _waitFrameThumbs(tester);
    await _shoot(tester, 'frames_page');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('timeline_anim', (tester) async {
    await _openArt(tester, 'brave_bear');
    await tester.dragFrom(const Offset(300, 35), const Offset(-420, 0));
    await settleReal(tester, rounds: 6);
    await _tapAt(tester, const Offset(206, 35), rounds: 12);
    await _shoot(tester, 'timeline_anim');
    await closeEditor(tester);
  });

  _shot('precision', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _tapAt(tester, _yellow);
    // A wider pencil, so the reticle's outline reads at phone size.
    // (typed: the label of a row slider opens a dialog for the exact value)
    await _tap(tester, _inRow(find.textContaining(_l.optSize)));
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '9');
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text(_l.commonOk)));
    await _tap(tester, _inRow(find.byIcon(Icons.gps_fixed)));
    // The reticle parks at the canvas center; the drag carries it up onto the moon.
    await _drag(tester, const Offset(230, 420), const Offset(-12, -128));
    await _shoot(tester, 'precision');
    await closeEditor(tester);
  });

  _shot('select_ops', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'SelectShape');
    await _until(tester, () => _commit.evaluate().isNotEmpty,
        () => _drag(tester, const Offset(96, 214), const Offset(214, 196)), 'no selection Draft opened');
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 6);
    await _shoot(tester, 'select_ops');
    await _scrollRow(tester, toEnd: true);
    await _shoot(tester, 'select_ops_b');
    await closeEditor(tester);
  });

  // ---------------------------------------------------------------- P2

  _shot('text_draft', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: {'editor.textFont_v1': 'vexed.extra_thick'});
    await _tapAt(tester, _yellow);
    await _selectTool(tester, 'Text');
    await _waitFonts(tester);
    await _until(tester, () => _textField.evaluate().isNotEmpty, () => tester.tapAt(const Offset(64, 250)),
        'no Text Draft opened');
    await tester.enterText(_textField, 'HELLO');
    await settleReal(tester, rounds: 8);
    await _shoot(tester, 'text_draft');
    await closeEditor(tester);
  });

  _shot('emoji_draft', (tester) async {
    await _openArt(tester, 'cozy_blizzard',
        prefs: {'editor.emojiId_v1': '1F355', 'editor.emojiScale_v1': 3});
    await _selectTool(tester, 'Emoji');
    await _waitEmoji(tester);
    await _until(tester, () => _emojiOutline.evaluate().isNotEmpty, () => tester.tapAt(_canvasCenter),
        'no Emoji Draft opened');
    await settleReal(tester, rounds: 6);
    await _shoot(tester, 'emoji_draft');
    await closeEditor(tester);
  });

  _shot('constrain_iso', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _tapAt(tester, _yellow);
    await _selectTool(tester, 'Line');
    final iso = find.byKey(const ValueKey('constrain-pill-isometric'));
    for (var i = 0; i < 4 && iso.evaluate().isEmpty; i++) {
      await tester.tap(find.byKey(const ValueKey('constrain-pill')));
      await settleReal(tester, rounds: 2);
    }
    if (iso.evaluate().isEmpty) fail('the Constrain pill never reached Isometric');
    await _until(tester, () => _commit.evaluate().isNotEmpty,
        () => _drag(tester, const Offset(70, 440), const Offset(250, -118)), 'no line Draft opened');
    await _shoot(tester, 'constrain_iso');
    await closeEditor(tester);
  });

  _shot('layers_page and blend_picker', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: {'editor.emojiScale_v1': 3});
    await _selectTool(tester, 'Emoji');
    await _waitEmoji(tester);
    // Five more layers, each with one emoji stamped on it.
    const stamps = [
      ('pizza', Offset(90, 200)),
      ('cat', Offset(300, 210)),
      ('star', Offset(200, 160)),
      ('heart', Offset(120, 420)),
      ('tree', Offset(310, 430)),
    ];
    for (final (query, at) in stamps) {
      await _tap(tester, find.byTooltip(_l.editorAddLayer));
      await _tap(tester, _emojiPick, rounds: 6);
      await tester.enterText(find.byKey(const ValueKey('emoji-search')), query);
      await settleReal(tester, rounds: 6);
      final hit = find.descendant(
          of: find.byKey(const ValueKey('emoji-grid-search')), matching: find.byType(InkWell));
      await tester.tap(hit.first);
      await settleReal(tester, rounds: 6);
      await _until(tester, () => _emojiOutline.evaluate().isNotEmpty, () => tester.tapAt(at),
          'no Emoji Draft opened for $query');
      await tester.tap(_commit.last);
      await settleReal(tester, rounds: 4);
    }

    // The layer sheet, then its Blend picker.
    await tester.longPressAt(_layerTile + const Offset(98, 0));
    await settleReal(tester, rounds: 12);
    await _shoot(tester, 'layer_sheet');
    await _tap(tester, find.descendant(of: _sheet, matching: find.byIcon(Icons.chevron_right)), rounds: 8);
    await _shoot(tester, 'blend_picker');
    await _pop(tester);
    await _pop(tester);

    // The Layers page, with three rows selected.
    await tester.longPressAt(_layerTile);
    await settleReal(tester, rounds: 8);
    await _tap(tester, find.descendant(of: _sheet, matching: find.text(_l.menuLayers)), rounds: 20);
    final rows = find.descendant(
        of: find.byType(LayersPage),
        matching: find.byWidgetPredicate((w) => w is GestureDetector && w.onLongPress != null));
    for (final i in const [1, 2, 3]) {
      await tester.tap(rows.at(i));
      await tester.pump(const Duration(milliseconds: 400));
    }
    await settleReal(tester, rounds: 12);
    await _shoot(tester, 'layers_page');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('palette_page', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _tap(tester, find.byTooltip(_l.optPalettes), rounds: 15);
    await _shoot(tester, 'palette_page');
    await _pop(tester);
    await closeEditor(tester);
  });

  _shot('row_eraser and row_airbrush', (tester) async {
    await _openArt(tester, 'cozy_blizzard');
    await _selectTool(tester, 'Eraser');
    await _shoot(tester, 'row_eraser');
    await _selectTool(tester, 'Airbrush');
    await _shoot(tester, 'row_airbrush');
    await closeEditor(tester);
  });

  _shot('row_echo', (tester) async {
    await _openArt(tester, 'cozy_blizzard', prefs: _allToolsPrefs);
    // A flip each way and a half turn bring the picture back upright; then one fill.
    await _selectTool(tester, 'Flip');
    await _tap(tester, _inRow(find.text(_l.optFlipH)), rounds: 4);
    await _tap(tester, _inRow(find.text(_l.optFlipV)), rounds: 4);
    await _selectTool(tester, 'Rotate');
    await _tap(tester, _inRow(find.text('180°')), rounds: 4);
    await _tapAt(tester, _orange);
    await _selectTool(tester, 'Bucket');
    await _tapAt(tester, const Offset(355, 341), rounds: 4);
    await _selectTool(tester, 'Echo');
    await _scrollRow(tester, toEnd: false);
    await _shoot(tester, 'row_echo');
    await _scrollRow(tester, toEnd: true);
    await _shoot(tester, 'row_echo_b');
    await closeEditor(tester);
  });

  _shot('replay_page', (tester) async {
    await pumpEditor(tester, _en);
    await settleReal(tester, rounds: 12);
    await _selectTool(tester, 'Brush');
    // A few strokes on the blank 64 x 64 drawing; the first is retried until Undo lights up.
    await _tapAt(tester, _red);
    await _until(tester, () => tester.widget<ToolTile>(_tile('Undo').first).enabled,
        () => _drag(tester, const Offset(90, 420), const Offset(230, -200)), 'the first stroke never landed');
    const strokes = [
      (_yellow, Offset(90, 220), Offset(230, 200)),
      (_cyan, Offset(60, 326), Offset(290, 0)),
      (_white, Offset(206, 180), Offset(0, 290)),
      (_orange, Offset(120, 200), Offset(170, 60)),
    ];
    for (final (color, from, by) in strokes) {
      await _tapAt(tester, color);
      await _drag(tester, from, by);
    }
    await _tap(tester, find.byTooltip(_l.editorMenu), rounds: 6);
    await _tap(tester, find.text(_l.menuWatchReplay), rounds: 40);
    final bar = tester.getRect(find.byType(Slider).last);
    await _tapAt(tester, bar.centerLeft + Offset(bar.width * 0.8, 0), rounds: 12);
    await _shoot(tester, 'replay_page');
    await _pop(tester);
    await closeEditor(tester);
  });
}
