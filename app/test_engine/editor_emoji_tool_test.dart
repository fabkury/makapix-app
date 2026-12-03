// The Emoji tool on the REAL editor (ADR 0059, ADR 0060): a tap opens an Emoji Draft, a drag
// moves it, and a commit leaves exactly ONE journal line, a self-contained `SpriteStamp`.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/editor/emoji/emoji_library.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _pick = find.byKey(const ValueKey('emoji-pick-button'));
final _outline = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EmojiDraftPainter);
final _commit = find.byIcon(Icons.check);

/// A point well inside the canvas area of the 412 × 915 portrait layout.
const _onCanvas = Offset(206, 300);

Future<void> _selectTool(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

/// Selects the Emoji tool and waits for the bundled set, which loads in the background.
Future<void> _selectEmoji(WidgetTester tester) async {
  await _selectTool(tester, 'Emoji');
  bool loaded() => tester.widget<ElevatedButton>(_pick).onPressed != null;
  for (var i = 0; i < 50 && !loaded(); i++) {
    await settleReal(tester, rounds: 1);
  }
  expect(loaded(), isTrue, reason: 'the emoji never loaded');
}

/// The editor accepts no canvas input until its drawing is restored and journaled (ADR 0014),
/// silently, so the first tap is retried until an Emoji Draft opens.
Future<void> _openDraft(WidgetTester tester, Offset at) async {
  for (var i = 0; i < 40 && _outline.evaluate().isEmpty; i++) {
    await tester.tapAt(at);
    await settleReal(tester, rounds: 3);
  }
  expect(_outline, findsOneWidget, reason: 'no Emoji Draft opened');
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('a tap opens an Emoji Draft, a drag moves it, and commit journals one SpriteStamp', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'));
    await _selectEmoji(tester);
    expect(_outline, findsNothing, reason: 'no Draft until the canvas is touched');

    await _openDraft(tester, _onCanvas);
    final before = (tester.widget<CustomPaint>(_outline).painter! as EmojiDraftPainter).box;

    // A tap with the Draft open does nothing; a drag moves it.
    await tester.tapAt(_onCanvas + const Offset(60, 60));
    await settleReal(tester, rounds: 1);
    expect((tester.widget<CustomPaint>(_outline).painter! as EmojiDraftPainter).box, before);
    await tester.dragFrom(_onCanvas, const Offset(60, 40));
    await settleReal(tester, rounds: 2);
    final moved = (tester.widget<CustomPaint>(_outline).painter! as EmojiDraftPainter).box;
    expect(moved.left, greaterThan(before.left));
    expect(moved.size, before.size);

    // The size stepper enlarges the open Draft by whole multiples, around its center.
    await tester.tap(find.byKey(const ValueKey('emoji-size-plus')));
    await settleReal(tester, rounds: 1);
    final big = (tester.widget<CustomPaint>(_outline).painter! as EmojiDraftPainter).box;
    expect(big.width, moved.width * 2);

    await tester.tap(_commit.last);
    await settleReal(tester, rounds: 3);
    expect(_outline, findsNothing, reason: 'a commit closes the Draft');

    // A second Draft dies with its tool (ADR 0011) without committing.
    await _openDraft(tester, _onCanvas + const Offset(0, 60));
    await _selectTool(tester, 'Pencil');
    expect(_outline, findsNothing);

    await closeEditor(tester);
    final actions = _journalActions(dir);
    final stamps = actions.where((l) => l.contains('SpriteStamp(')).toList();
    expect(stamps, hasLength(1), reason: 'one commit, one journal line');
    expect(stamps.single, contains(',2,'), reason: 'the stamp carries its scale');
    expect(actions.where((l) => l.contains('SpriteDraft')), isEmpty, reason: 'the preview is never journaled');
    expect(actions.where((l) => l.contains('SelectTool(Emoji)')), isEmpty, reason: 'Emoji is a shell-only tool id');
  });

  testWidgets('the picker replaces the open Draft, and the choice is remembered', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    await _selectEmoji(tester);
    await _openDraft(tester, _onCanvas);
    await tester.tap(_pick);
    await settleReal(tester, rounds: 3);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'pizza');
    await settleReal(tester, rounds: 2);
    await tester.tap(find.byKey(const ValueKey('emoji-1F355')));
    await settleReal(tester, rounds: 3);
    expect(_outline, findsOneWidget, reason: 'the Draft stays open with the new emoji');
    final button = find.descendant(of: _pick, matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EmojiSpritePainter));
    final lib = await tester.runAsync(EmojiLibrary.shared);
    expect(identical((tester.widget<CustomPaint>(button).painter! as EmojiSpritePainter).sprite, lib!.sprite(lib.indexOf('1F355')!)), isTrue);
    await closeEditor(tester);
  });
}
