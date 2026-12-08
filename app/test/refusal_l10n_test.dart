// Every refusal sentence the engine can produce is recognized and shown in the user's language
// (lib/editor/refusal_l10n.dart). The sentences are the engine's exact format strings
// (crates/engine/src/session.rs, session/frames.rs, session/layers.rs) with sample numbers.
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/refusal_l10n.dart';

import 'l10n/l10n_test_support.dart';

const _engineSentences = [
  'RemoveFrames: frame 9 is out of range (the animation has 5 frames)',
  'DuplicateFrames: 1020 + 8 frames would exceed the 1024-frame cap',
  'RemoveFrames: cannot delete every frame',
  'CopyLayerToFrames: frame 3 already has 128 layers',
  'CopyLayersToFrames: frame 2 would exceed the 128-layer cap (127 + 2 layers)',
  'ShiftLayers: layer 9 is out of range (the frame has 4 layers)',
  'DuplicateLayers: 127 + 2 layers would exceed the 128-layer cap',
  'AddLayer: this frame already has 128 layers',
  'MergeLayers: 1 selected layer is locked — unlock it first',
  'FlipLayersH: 3 selected layers are locked — unlock them first',
  'MergeLayers: the selection has a gap — Merge needs one contiguous run',
  'FlattenFrames: frame 4 has a locked layer — unlock it first',
  'MergeVisible: frame 12 has a locked layer — unlock it first',
  'edit exceeds the document memory budget',
  'frame change exceeds the document memory budget',
  "'DuplicateFrames' exceeds the document memory budget",
  'the layer is locked, unlock it to change it',
  'the layer is hidden, show it to change it',
  'every layer of this frame is hidden or locked',
  'effects: the layer is locked, unlock it first',
  'effects: this layer already has 16 effects',
  'this is a shape layer, rasterize it to paint on it',
  'this is a line layer, rasterize it to paint on it',
  'this is a text layer, rasterize it to paint on it',
  'this is an emoji layer, rasterize it to paint on it',
  'effects: this layer already has a transform',
  '1 live layer left unchanged, rasterize to change',
  '3 live layers left unchanged, rasterize to change',
  '1 live layer was rasterized by this change',
  '2 live layers were rasterized by this change',
  // Hidden frames (ADR 0082).
  'RemoveFrame: cannot delete the only frame that is not hidden',
  'RemoveFrames: cannot delete every frame that is not hidden',
  'SetFramesHidden: cannot hide every frame',
];

void main() {
  test('every engine refusal has its own translated message', () {
    for (final locale in allLocales) {
      final l = l10nFor(locale);
      for (final s in _engineSentences) {
        final shown = shownRefusal(l, s);
        expect(shown, isNot(l.engineRefusedFallback), reason: '$locale: not recognized: $s');
        expect(shown, isNot(s), reason: '$locale: shown untranslated: $s');
      }
    }
  });

  test('the numbers come through', () {
    final en = l10nFor(const Locale('en'));
    expect(shownRefusal(en, _engineSentences[0]), 'Frame 9 is beyond the last frame (5)');
    expect(shownRefusal(en, _engineSentences[9]), '3 selected layers are locked. Unlock them first.');
    expect(shownRefusal(en, _engineSentences[12]), 'Frame 12 has a locked layer. Unlock it first.');
  });

  test('an unknown sentence: as is in English, the generic message elsewhere', () {
    const unknown = 'SomeVerb: something new';
    expect(shownRefusal(l10nFor(const Locale('en')), unknown), unknown);
    final de = l10nFor(const Locale('de'));
    expect(shownRefusal(de, unknown), de.engineRefusedFallback);
  });
}
