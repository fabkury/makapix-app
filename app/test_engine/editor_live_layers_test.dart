// Live layers and Effects on the REAL editor (ADR 0064): the Commit pill's Keep live button,
// reopening a Live layer with its tool, the redraw of a Text layer after a relaunch, and the
// Effects sheet. What reached the engine is read from the Journal.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/emoji/emoji_library.dart';
import 'package:makapix_club/editor/live/live_flag.dart';
import 'package:makapix_club/editor/widgets/geared_slider.dart';
import 'package:makapix_club/editor/widgets/painters.dart' show CanvasPainter;
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _keep = find.byKey(const ValueKey('keep-live'));
final _commit = find.byIcon(Icons.check);
final _field = find.byKey(const ValueKey('editor-text-field'));
final _textCommit = find.byKey(const ValueKey('editor-text-commit'));
final _textKeep = find.byKey(const ValueKey('editor-text-keep-live'));
final _emojiOutline = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EmojiDraftPainter);
final _sheet = find.byType(BottomSheet);
Finder _badge(int layer) => find.byKey(ValueKey('layer-badge-$layer'));
const _onCanvas = Offset(206, 300);

Future<void> _selectTool(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 3);
}

List<String> _journal(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj')) ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

/// Journal lines that call [verb].
List<String> _calls(Directory dir, String verb) => _journal(dir).where((l) => l.contains('$verb(')).toList();

/// The editor takes no canvas input until its drawing is restored (ADR 0014): repeat [gesture]
/// until [opened] shows.
Future<void> _until(WidgetTester tester, Finder opened, Future<void> Function() gesture) async {
  for (var i = 0; i < 40 && opened.evaluate().isEmpty; i++) {
    await gesture();
    await settleReal(tester, rounds: 3);
  }
  expect(opened, findsWidgets);
}

Future<void> _dragFigure(WidgetTester tester) async {
  final g = await tester.startGesture(_onCanvas - const Offset(50, 40));
  await tester.pump(const Duration(milliseconds: 30));
  await g.moveBy(const Offset(60, 30));
  await tester.pump(const Duration(milliseconds: 30));
  await g.moveBy(const Offset(40, 40));
  await tester.pump(const Duration(milliseconds: 30));
  await g.up();
}

/// Opens the layer sheet of the [n]th layer tile (0 = the first tile in the strip).
Future<void> _openLayerSheet(WidgetTester tester, int n) async {
  final tile = find.ancestor(of: find.byIcon(Icons.visibility).at(n), matching: find.byType(GestureDetector)).at(1);
  await tester.longPressAt(tester.getCenter(tile));
  await settleReal(tester, rounds: 9);
  expect(_sheet, findsOneWidget);
}

Future<void> _tapIn(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settleReal(tester, rounds: 9); // a sheet that closes takes its exit animation
}

void main() {
  setUp(() => liveLayersOn = true);
  tearDown(() => liveLayersOn = false);

  testWidgets('with the switch off there is no Keep live button', (tester) async {
    liveLayersOn = false;
    await pumpEditor(tester, const Locale('en'));
    await _selectTool(tester, 'Shape');
    await _until(tester, _commit, () => _dragFigure(tester));
    expect(_keep, findsNothing);
  });

  testWidgets('a shape Draft kept live becomes a Shape layer, which its tool reopens and edits in place', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await _selectTool(tester, 'Shape');
    await _until(tester, _keep, () => _dragFigure(tester));
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing, reason: 'the Draft is gone');
    expect(_badge(1), findsOneWidget, reason: 'the new layer wears its kind');
    expect(_badge(0), findsNothing);
    expect(find.byIcon(Icons.visibility), findsNWidgets(2), reason: 'a layer was added');

    // The new Shape layer is the active one. A figure drawn fresh over it is a new figure,
    // not an edit (ADR 0073): Keep live is offered, and Commit stamps it on a Pixel layer above.
    await _until(tester, _commit, () => _dragFigure(tester));
    expect(_keep, findsOneWidget, reason: 'a fresh Draft over a Shape layer can be kept live');
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing);
    expect(find.byIcon(Icons.visibility), findsNWidgets(3), reason: 'the figure went on a new layer');
    expect(_badge(1), findsOneWidget, reason: 'the Shape layer is as it was');
    expect(_badge(2), findsNothing, reason: 'Commit makes a Pixel layer');

    // The Shape layer's sheet has Effects, Edit and Rasterize.
    final shapeTile = find.ancestor(of: _badge(1), matching: find.byType(GestureDetector)).first;
    await tester.longPressAt(tester.getCenter(shapeTile));
    await settleReal(tester, rounds: 9);
    expect(find.descendant(of: _sheet, matching: find.text(l.toolShape)), findsWidgets, reason: 'named by its kind');
    await _tapIn(tester, find.byKey(const ValueKey('layer-live-edit')));
    expect(_sheet, findsNothing);
    expect(_commit, findsOneWidget, reason: 'Edit opens the layer as a Draft of its tool');
    expect(_keep, findsNothing, reason: 'opened from its layer, Commit is the edit');

    // Commit writes the layer back: no new layer, nothing stamped.
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing);
    expect(_badge(1), findsOneWidget);
    expect(find.byIcon(Icons.visibility), findsNWidgets(3), reason: 'no layer was added');

    // Painting on it is refused with its kind.
    await _selectTool(tester, 'Pencil');
    await tester.tapAt(_onCanvas);
    await settleReal(tester, rounds: 4);
    expect(find.text(l.refuseLiveShape), findsOneWidget);

    // Rasterize takes two taps and leaves a Pixel layer.
    await tester.longPressAt(tester.getCenter(shapeTile));
    await settleReal(tester, rounds: 9);
    final rasterize = find.byKey(const ValueKey('layer-rasterize'));
    await _tapIn(tester, rasterize);
    expect(find.byKey(const ValueKey('layer-live-edit')), findsOneWidget, reason: 'the first tap only arms');
    await _tapIn(tester, rasterize);
    expect(find.byKey(const ValueKey('layer-live-edit')), findsNothing);
    await tester.tapAt(const Offset(206, 40));
    await settleReal(tester, rounds: 4);
    expect(_badge(1), findsNothing);

    await closeEditor(tester);
    expect(_calls(dir, 'ShapeKeepLive'), hasLength(1));
    expect(_calls(dir, 'ShapeCommit'), hasLength(2), reason: 'the fresh figure and the in-place edit');
    expect(_calls(dir, 'LiveEdit'), hasLength(1), reason: 'only the Edit button opened the layer');
    expect(_calls(dir, 'RasterizeLayer'), hasLength(1));
  });

  // The Gradient tool's color count: 32 with the switch on (what a Gradient layer holds), 8
  // without it, as shipped. A hold on + repeats the step.
  for (final on in [true, false]) {
    testWidgets('the Gradient tool offers ${on ? 32 : 8} colors with the switch ${on ? 'on' : 'off'}', (tester) async {
      liveLayersOn = on;
      final dir = await pumpEditor(tester, const Locale('en'));
      await _selectTool(tester, 'Gradient');
      final plus = find.widgetWithText(ElevatedButton, '+');
      await tester.ensureVisible(plus);
      await tester.pump();
      expect(tester.widget<ElevatedButton>(plus).onPressed, isNotNull);
      final g = await tester.startGesture(tester.getCenter(plus));
      await tester.pump(const Duration(milliseconds: 700)); // the hold begins
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 90));
      }
      await g.up();
      await settleReal(tester, rounds: 4);
      expect(tester.widget<ElevatedButton>(plus).onPressed, isNull, reason: 'the count is at its cap');
      await closeEditor(tester);
      expect('@'.allMatches(_calls(dir, 'SetGradientStops').last), hasLength(on ? 32 : 8));
    });
  }

  testWidgets('a gradient Draft kept live becomes a Gradient layer, which its tool reopens and edits in place (ADR 0074)',
      (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await _selectTool(tester, 'Gradient');
    await _until(tester, _keep, () => _dragFigure(tester));
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing, reason: 'the Draft is gone');
    expect(_badge(1), findsOneWidget, reason: 'a new layer, wearing its kind');
    expect(_badge(0), findsNothing, reason: 'the empty layer below got no Effect');
    expect(find.byIcon(Icons.visibility), findsNWidgets(2));

    // A gradient drawn fresh over it is a new one: Keep live is offered, and Commit paints it
    // on a Pixel layer above instead of being refused.
    await _until(tester, _commit, () => _dragFigure(tester));
    expect(_keep, findsOneWidget);
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing);
    expect(find.byIcon(Icons.visibility), findsNWidgets(3), reason: 'the gradient went on a new layer');
    expect(_badge(2), findsNothing, reason: 'Commit makes a Pixel layer');

    // Edit opens the Gradient layer as a Draft of the Gradient tool; Commit writes it back.
    final tile = find.ancestor(of: _badge(1), matching: find.byType(GestureDetector)).first;
    await tester.longPressAt(tester.getCenter(tile));
    await settleReal(tester, rounds: 9);
    expect(find.descendant(of: _sheet, matching: find.text(l.toolGradient)), findsWidgets, reason: 'named by its kind');
    await _tapIn(tester, find.byKey(const ValueKey('layer-live-edit')));
    expect(_sheet, findsNothing);
    expect(_commit, findsOneWidget);
    expect(_keep, findsNothing, reason: 'opened from its layer, Commit is the edit');
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing);
    expect(find.byIcon(Icons.visibility), findsNWidgets(3), reason: 'no layer was added');
    expect(_badge(1), findsOneWidget);

    // Painting on it is refused with its kind.
    await _selectTool(tester, 'Pencil');
    await tester.tapAt(_onCanvas);
    await settleReal(tester, rounds: 4);
    expect(find.text(l.refuseLiveGradient), findsOneWidget);

    await closeEditor(tester);
    expect(_calls(dir, 'ShapeKeepLive'), hasLength(1));
    expect(_calls(dir, 'GradientKeepLive'), isEmpty, reason: 'the overlay verb is no longer sent');
    expect(_calls(dir, 'ShapeCommit'), hasLength(2), reason: 'the fresh gradient and the in-place edit');
    expect(_calls(dir, 'LiveEdit'), hasLength(1));
  });

  testWidgets('an emoji and a text kept live become layers; the text is redrawn after a relaunch and reopens with its words',
      (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _selectTool(tester, 'Emoji');
    final pick = find.byKey(const ValueKey('emoji-pick-button'));
    for (var i = 0; i < 50 && tester.widget<ElevatedButton>(pick).onPressed == null; i++) {
      await settleReal(tester, rounds: 1);
    }
    await _until(tester, _emojiOutline, () => tester.tapAt(_onCanvas));
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    expect(_emojiOutline, findsNothing);
    if (_badge(1).evaluate().isEmpty) {
      await closeEditor(tester);
      fail('no emoji layer; journal tail: ${_journal(dir).skip(25).map((l) => l.length > 120 ? l.substring(0, 120) : l).join(" | ")}');
    }

    await _selectTool(tester, 'Text');
    await _until(tester, _field, () => tester.tapAt(_onCanvas + const Offset(0, 90)));
    await tester.enterText(_field, 'Hi there');
    await settleReal(tester, rounds: 2);
    await tester.tap(_textKeep);
    await settleReal(tester, rounds: 4);
    expect(_field, findsNothing);
    expect(_badge(1), findsWidgets, reason: 'the Emoji layer, which was the active one');
    if (_badge(2).evaluate().isEmpty) {
      await closeEditor(tester);
      fail('no text layer; journal tail: ${_journal(dir).skip(25).map((l) => l.length > 150 ? l.substring(0, 150) : l).join(" | ")}');
    }

    // Relaunch on the same drawing: the layers are still Live (the file kept them).
    await closeEditor(tester);
    expect(_calls(dir, 'SpriteKeepLive'), hasLength(1));
    expect(_calls(dir, 'SpriteStamp'), isEmpty);
    expect(_calls(dir, 'MaskKeepLive'), hasLength(1));
    expect(_calls(dir, 'MaskStamp'), isEmpty);
    await pumpEditor(tester, const Locale('en'), reopen: dir);
    await settleReal(tester, rounds: 8);
    // The harness returns as soon as a drawing file exists, which on a reopen is at once:
    // wait for the restore itself.
    for (var i = 0; i < 40 && _badge(2).evaluate().isEmpty; i++) {
      await settleReal(tester, rounds: 2);
    }
    expect(_badge(2), findsWidgets);
    expect(_badge(1), findsWidgets);

    // The Text layer went above the Emoji layer, which Keep live had made active (ADR 0073).
    final textTile = find.ancestor(of: _badge(2), matching: find.byType(GestureDetector)).first;
    await tester.longPressAt(tester.getCenter(textTile));
    await settleReal(tester, rounds: 9);
    expect(find.descendant(of: _sheet, matching: find.text('Hi there')), findsWidgets, reason: 'titled by its words');
    await _tapIn(tester, find.byKey(const ValueKey('layer-live-edit')));
    for (var i = 0; i < 20 && _field.evaluate().isEmpty; i++) {
      await settleReal(tester, rounds: 2);
    }
    expect(tester.widget<TextField>(_field).controller!.text, 'Hi there');
    await tester.enterText(_field, 'Hi again');
    await settleReal(tester, rounds: 2);
    expect(_textKeep, findsNothing);
    await tester.tap(_textCommit);
    await settleReal(tester, rounds: 4);
    await closeEditor(tester);
    expect(_calls(dir, 'MaskKeepLive'), hasLength(2), reason: 'the commit wrote the layer back');
    expect(_calls(dir, 'MaskStamp'), isEmpty);
    expect(_calls(dir, 'LiveRedrawMask'), isEmpty, reason: 'the redraw after a load is not journaled');
  });

  testWidgets('Rotate, Resize and a Transform work on a Shape layer by its settings (ADR 0072)', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await _selectTool(tester, 'Shape');
    await _until(tester, _keep, () => _dragFigure(tester));
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    // Edit makes the Shape layer the active one; leave the Draft as it is.
    final shapeTile = find.ancestor(of: _badge(1), matching: find.byType(GestureDetector)).first;
    await tester.longPressAt(tester.getCenter(shapeTile));
    await settleReal(tester, rounds: 9);
    await _tapIn(tester, find.byKey(const ValueKey('layer-live-edit')));
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);

    // The Rotate tool is no longer refused there: a quarter turn, then the Angle Draft, whose
    // Commit keeps the layer live, so there is no third button.
    await _selectTool(tester, 'Rotate');
    await _tapIn(tester, find.byTooltip(l.optRotateCw));
    expect(find.text(l.refuseLiveShape), findsNothing);
    await _tapIn(tester, find.text(l.optAngle).first);
    expect(_commit, findsOneWidget, reason: 'a rotate Draft is open on the Shape layer');
    expect(_keep, findsNothing);
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(_badge(1), findsOneWidget, reason: 'still a Shape layer');

    // Resize likewise.
    await _selectTool(tester, 'Resize');
    await _tapIn(tester, find.text('2×').first);
    expect(find.text(l.refuseLiveShape), findsNothing);
    expect(_badge(1), findsOneWidget);

    // Its Transform offers what a figure can take: one Scale, no skew.
    await tester.longPressAt(tester.getCenter(shapeTile));
    await settleReal(tester, rounds: 9);
    await _tapIn(tester, find.byKey(const ValueKey('layer-effects')));
    await _tapIn(tester, find.byKey(const ValueKey('fx-add')));
    await _tapIn(tester, find.text(l.fxNameTransform).last);
    // It opens on the canvas as the Transform box (ADR 0086), where a figure has no Lock
    // chip (one scale, always) and no cleanEdge (it is drawn afresh). Cancel: back to the sheet.
    expect(_sheet, findsNothing);
    expect(find.byKey(const ValueKey('tf-box')), findsOneWidget);
    expect(find.byKey(const ValueKey('tf-scale')), findsOneWidget);
    expect(find.byKey(const ValueKey('tf-lock')), findsNothing);
    expect(find.byKey(const ValueKey('tf-clean')), findsNothing);
    await tester.tap(find.byIcon(Icons.close).last);
    await settleReal(tester, rounds: 9);
    expect(_sheet, findsOneWidget);
    expect(find.byKey(const ValueKey('fx-slider-s')), findsOneWidget);
    expect(find.byKey(const ValueKey('fx-slider-rot')), findsOneWidget);
    expect(find.byKey(const ValueKey('fx-slider-sx')), findsNothing);
    expect(find.byKey(const ValueKey('fx-slider-kx')), findsNothing);
    expect(find.byKey(const ValueKey('fx-slider-ox')), findsNothing, reason: 'the Move tool moves a layer');

    await closeEditor(tester);
    expect(_calls(dir, 'RotateLayer'), hasLength(1));
    expect(_calls(dir, 'RotateDraftBegin'), hasLength(1));
    expect(_calls(dir, 'RotateDraftKeepLive'), isEmpty);
    expect(_calls(dir, 'ScaleLayer'), hasLength(1));
    expect(_calls(dir, 'AddEffect'), hasLength(1));
    expect(_calls(dir, 'RasterizeLayer'), isEmpty);
  });

  testWidgets('an adjustment Draft and a rotate Draft kept live become Effects on the layer', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await settleReal(tester, rounds: 10);
    // Something to turn: an empty layer opens no rotate Draft (ADR 0079).
    await _selectTool(tester, 'Pencil');
    await tester.tap(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter));
    await settleReal(tester, rounds: 3);
    await _selectTool(tester, 'HsvShift');
    final slider = find.byType(GearedSlider).first;
    for (var i = 0; i < 20 && _keep.evaluate().isEmpty; i++) {
      await tester.drag(slider, const Offset(25, 0));
      await settleReal(tester, rounds: 3);
    }
    expect(_keep, findsOneWidget, reason: 'a pending HSV adjustment can be kept live');
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing, reason: 'the adjustment was consumed');
    expect(_badge(0), findsOneWidget, reason: 'the layer wears "fx"');

    await _selectTool(tester, 'Rotate');
    await _tapIn(tester, find.text(l.optAngle).first);
    expect(_commit, findsOneWidget, reason: 'a rotate Draft is open');
    expect(_keep, findsOneWidget);
    await tester.tap(_keep);
    await settleReal(tester, rounds: 4);
    expect(_commit, findsNothing);

    await closeEditor(tester);
    expect(_calls(dir, 'HsvKeepLive'), hasLength(1));
    expect(_calls(dir, 'ApplyHsvShift'), isEmpty);
    expect(_calls(dir, 'RotateDraftKeepLive'), hasLength(1));
    expect(_calls(dir, 'RotateDraftCommit'), isEmpty);
  });

  testWidgets('the Effects sheet adds, tunes, switches, reorders, copies and applies', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await settleReal(tester, rounds: 10);
    await _openLayerSheet(tester, 0);
    await _tapIn(tester, find.byKey(const ValueKey('layer-effects')));
    expect(find.text(l.fxEmpty), findsOneWidget);
    Finder row(int i) => find.byKey(ValueKey('fx-row-$i'));

    Future<void> add(String name) async {
      await _tapIn(tester, find.byKey(const ValueKey('fx-add')));
      await _tapIn(tester, find.text(name).last);
    }

    await add(l.fxNameShadow);
    expect(find.text(l.fxEmpty), findsNothing);
    expect(row(0), findsOneWidget);
    expect(find.byKey(const ValueKey('fx-slider-dx')), findsOneWidget, reason: 'a new Effect opens its settings');

    // A slider drag previews (no Journal line) and lands as ONE SetEffect.
    await tester.drag(find.byKey(const ValueKey('fx-slider-dx')), const Offset(40, 0));
    await settleReal(tester, rounds: 3);

    await add(l.toolInvert);
    await add(l.fxNameTransform);
    // A new Transform opens on the canvas as the Transform box (ADR 0086); its Cancel leaves
    // the Effect as added and brings the sheet back on it.
    expect(_sheet, findsNothing);
    await tester.tap(find.byIcon(Icons.close).last);
    await settleReal(tester, rounds: 9);
    expect(_sheet, findsOneWidget);
    expect(row(2), findsOneWidget);
    // One Transform per layer: the Add list no longer offers it.
    await _tapIn(tester, find.byKey(const ValueKey('fx-add')));
    expect(find.text(l.fxNameTransform), findsOneWidget, reason: 'only the row in the sheet below, not in the Add list');
    // The Add sheet is a grid of cards, one per kind still on offer.
    expect(find.byKey(const ValueKey('fx-kind-shadow')), findsOneWidget);
    expect(find.byKey(const ValueKey('fx-kind-transform')), findsNothing);
    await tester.tapAt(const Offset(206, 40));
    await settleReal(tester, rounds: 3);

    // Switch the first one off; open it and move it down; open the last and remove it.
    await _tapIn(tester, find.descendant(of: row(0), matching: find.byType(Switch)));
    expect(tester.widget<Switch>(find.descendant(of: row(0), matching: find.byType(Switch))).value, isFalse);
    await _tapIn(tester, find.descendant(of: row(0), matching: find.text(l.fxNameShadow)));
    await _tapIn(tester, find.byTooltip(l.sheetDown));
    expect(tester.widget<Switch>(find.descendant(of: row(1), matching: find.byType(Switch))).value, isFalse, reason: 'it moved');
    await _tapIn(tester, find.descendant(of: row(2), matching: find.text(l.fxNameTransform)));
    await _tapIn(tester, find.byKey(const ValueKey('fx-remove-2')));
    expect(row(2), findsNothing);

    // Copy, then Paste is offered; Apply takes two taps and closes the sheet.
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('fx-paste'))).onPressed, isNull);
    await _tapIn(tester, find.byKey(const ValueKey('fx-copy')));
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('fx-paste'))).onPressed, isNotNull);
    final apply = find.byKey(const ValueKey('fx-apply'));
    await _tapIn(tester, apply);
    expect(_sheet, findsOneWidget, reason: 'the first tap only arms');
    await _tapIn(tester, apply);
    if (_sheet.evaluate().isNotEmpty) {
      await closeEditor(tester);
      fail('sheet still open; journal tail: ${_journal(dir).skip(25).join(" | ")}');
    }

    await closeEditor(tester);
    // The Transform box makes this test long enough for an autosave to be in flight when the
    // editor closes; the Journal's last line then lands a moment after the teardown.
    await settleReal(tester, rounds: 12);
    expect(_calls(dir, 'AddEffect'), hasLength(3));
    expect(_calls(dir, 'AddEffect').first, contains('shadow,#000000FF,1,1'));
    expect(_calls(dir, 'PreviewEffect'), isEmpty);
    expect(_calls(dir, 'SetEffect'), hasLength(1));
    expect(_calls(dir, 'SetEffectOn').single, contains('(0,0,false)'));
    expect(_calls(dir, 'MoveEffect').single, contains('(0,0,1)'));
    expect(_calls(dir, 'RemoveEffect').single, contains('(0,2)'));
    expect(_calls(dir, 'CopyEffects'), hasLength(1));
    expect(_calls(dir, 'ApplyEffects'), hasLength(1));
  });

  testWidgets('a Transform is shaped on the canvas as the Transform box (ADR 0086)', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await settleReal(tester, rounds: 10);
    final edit = find.byKey(const ValueKey('fx-transform-edit'));
    final box = find.byKey(const ValueKey('tf-box'));
    final cancel = find.byIcon(Icons.close);

    // Something on the layer for the box to frame.
    await _selectTool(tester, 'Shape');
    await _until(tester, _commit, () => _dragFigure(tester));
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 4);
    expect(find.byIcon(Icons.visibility), findsOneWidget, reason: 'painted on the one layer');

    // Adding a Transform closes the sheet and opens the box, with its own tool row.
    await _openLayerSheet(tester, 0);
    await _tapIn(tester, find.byKey(const ValueKey('layer-effects')));
    await _tapIn(tester, find.byKey(const ValueKey('fx-add')));
    await _tapIn(tester, find.text(l.fxNameTransform).last);
    expect(_sheet, findsNothing, reason: 'the sheet gave way to the canvas');
    expect(box, findsOneWidget);
    expect(_commit, findsOneWidget, reason: 'the box counts as the open Draft');
    expect(_keep, findsNothing, reason: 'the Effect is live already');
    expect(find.byKey(const ValueKey('tf-lock')), findsOneWidget);
    expect(find.byKey(const ValueKey('tf-clean')), findsOneWidget);

    // A drag away from every handle moves the content; a chip flips it; the scale is typed.
    final g = await tester.startGesture(_onCanvas + const Offset(-120, 110));
    await tester.pump(const Duration(milliseconds: 30));
    await g.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 30));
    await g.moveBy(const Offset(40, 30));
    await tester.pump(const Duration(milliseconds: 30));
    await g.up();
    await settleReal(tester, rounds: 3);
    await _tapIn(tester, find.byKey(const ValueKey('tf-flip-h')));
    await _tapIn(tester, find.byKey(const ValueKey('tf-scale')));
    await tester.enterText(find.byType(TextField).last, '2');
    await _tapIn(tester, find.text(l.commonOk));
    expect(box, findsOneWidget, reason: 'still open: nothing is written before Commit');

    // Commit writes the Effect once and goes back to the sheet, open on the Transform.
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 9);
    expect(box, findsNothing);
    expect(_commit, findsNothing);
    expect(_sheet, findsOneWidget, reason: 'back in the Effects sheet');
    expect(edit, findsOneWidget, reason: 'on the Transform that was edited');
    expect(find.byKey(const ValueKey('fx-slider-rot')), findsOneWidget, reason: 'the sliders stay, for exact numbers');

    // Edit opens it again; cancel leaves it and goes back to the sheet too.
    await _tapIn(tester, edit);
    expect(_sheet, findsNothing);
    expect(box, findsOneWidget);
    await _tapIn(tester, find.byKey(const ValueKey('tf-flip-v')));
    await tester.tap(cancel.last);
    await settleReal(tester, rounds: 9);
    expect(box, findsNothing);
    expect(_sheet, findsOneWidget);

    // Picking another tool during the edit ends it without bringing the sheet back.
    await _tapIn(tester, edit);
    expect(box, findsOneWidget);
    await _selectTool(tester, 'Pencil');
    await settleReal(tester, rounds: 9);
    expect(box, findsNothing);
    expect(_commit, findsNothing);
    expect(_sheet, findsNothing);

    await closeEditor(tester);
    expect(_calls(dir, 'AddEffect').single, contains('transform,'));
    expect(_calls(dir, 'PreviewEffect'), isEmpty, reason: 'a preview is never journaled');
    final set = _calls(dir, 'SetEffect');
    expect(set, hasLength(1), reason: 'one Effects change for the whole edit; the canceled one wrote nothing');
    final spec = set.single.substring(set.single.indexOf('transform,')).replaceAll(')', '').split(',');
    expect((spec[5], spec[6]), ('2000', '2000'), reason: 'the typed scale');
    expect(spec[10], 'h', reason: 'the flip');
    expect(int.parse(spec[3]), greaterThan(0), reason: 'the body drag moved it right');
    expect(int.parse(spec[4]), greaterThan(0), reason: 'and down');
  });

  testWidgets('a Gradient overlay is placed and edited on the canvas as a Draft of the Gradient tool (ADR 0075)', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    final l = l10nFor(const Locale('en'));
    await settleReal(tester, rounds: 10);
    final edit = find.byKey(const ValueKey('fx-gradient-edit'));
    final cancel = find.byIcon(Icons.close);

    // Adding one closes the sheet and opens it on the canvas to be placed.
    await _openLayerSheet(tester, 0);
    await _tapIn(tester, find.byKey(const ValueKey('layer-effects')));
    await _tapIn(tester, find.byKey(const ValueKey('fx-add')));
    await _tapIn(tester, find.text(l.fxNameGradient).last);
    expect(_sheet, findsNothing, reason: 'the sheet gave way to the canvas');
    expect(_commit, findsOneWidget, reason: 'the overlay is open as a Draft');
    expect(_keep, findsNothing, reason: 'opened from an Effect, Commit is the edit');
    expect(find.byIcon(Icons.visibility), findsOneWidget);

    // Its ends are dragged like any gradient Draft; Commit writes the Effect and goes back to
    // the sheet, with the overlay's settings showing.
    await _dragFigure(tester);
    await settleReal(tester, rounds: 3);
    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 9);
    expect(_commit, findsNothing);
    expect(_sheet, findsOneWidget, reason: 'back in the Effects sheet');
    expect(edit, findsOneWidget, reason: 'on the overlay that was edited');
    expect(find.byKey(const ValueKey('fx-slider-x0')), findsNothing, reason: 'no sliders for where it runs');
    expect(find.byKey(const ValueKey('fx-slider-op')), findsOneWidget, reason: 'opacity stays in the sheet');
    expect(find.byIcon(Icons.visibility), findsOneWidget, reason: 'no layer was added, nothing painted');

    // Edit opens it again; cancel leaves it and goes back to the sheet too.
    await _tapIn(tester, edit);
    expect(_sheet, findsNothing);
    expect(_commit, findsOneWidget);
    await tester.tap(cancel.last);
    await settleReal(tester, rounds: 9);
    expect(_commit, findsNothing);
    expect(_sheet, findsOneWidget);
    expect(edit, findsOneWidget);

    // Picking another tool during the edit ends it without bringing the sheet back.
    await _tapIn(tester, edit);
    expect(_commit, findsOneWidget);
    await _selectTool(tester, 'Pencil');
    await settleReal(tester, rounds: 9);
    expect(_commit, findsNothing);
    expect(_sheet, findsNothing);

    await closeEditor(tester);
    expect(_calls(dir, 'AddEffect').single, contains('gradient,'));
    expect(_calls(dir, 'EffectEdit'), hasLength(3));
    expect(_calls(dir, 'EffectEdit').first, contains('(0,0)'));
    expect(_calls(dir, 'ShapeCommit'), hasLength(1));
    expect(_calls(dir, 'LiveEdit'), isEmpty, reason: 'an Effect was edited, not a Live layer');
    expect(_calls(dir, 'ShapeKeepLive'), isEmpty);
  });
}
