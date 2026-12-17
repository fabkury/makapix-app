// What the user reads when the engine refuses a change (ADR 0031: a refused verb changes
// nothing and says why). The engine says why in English ("RemoveFrames: cannot delete every
// frame"), and stays that way: its state JSON is part of its tests, and it knows nothing about
// languages. The shell recognizes each of its sentences here and shows the translated message;
// a sentence it does not recognize shows as is in English and as the generic message elsewhere.
//
// The patterns mirror the format strings in crates/engine/src/session.rs, session/frames.rs,
// session/layers.rs, and session/effects.rs. test/refusal_l10n_test.dart pins them with the engine's exact
// sentences; change both together.
// l10n-ignore-file: engine sentences matched, never shown
import 'package:makapix_club/l10n/l10n.dart';

typedef _Rule = (RegExp, String Function(AppLocalizations l, RegExpMatch m));

final List<_Rule> _rules = [
  (RegExp(r'^\w+: frame (\d+) is out of range \(the animation has (\d+) frames\)$'),
      (l, m) => l.framesErrBeyond(int.parse(m[1]!), int.parse(m[2]!))),
  (RegExp(r'^\w+: \d+ \+ \d+ frames would exceed the (\d+)-frame cap$'),
      (l, m) => l.refuseFrameCap(int.parse(m[1]!))),
  (RegExp(r'^RemoveFrames: cannot delete every frame$'), (l, m) => l.refuseDeleteAllFrames),
  // Hidden frames (ADR 0082): a roll always keeps one frame that is not hidden.
  (RegExp(r'^RemoveFrame: cannot delete the only frame that is not hidden$'), (l, m) => l.refuseDeleteLastShownFrame),
  (RegExp(r'^RemoveFrames: cannot delete every frame that is not hidden$'), (l, m) => l.refuseDeleteLastShownFrame),
  (RegExp(r'^SetFramesHidden: cannot hide every frame$'), (l, m) => l.refuseHideAllFrames),
  (RegExp(r'^CopyLayerToFrames: frame \d+ already has (\d+) layers$'),
      (l, m) => l.framesAtLayerCap(int.parse(m[1]!))),
  (RegExp(r'^CopyLayersToFrames: frame \d+ would exceed the (\d+)-layer cap \(\d+ \+ \d+ layers\)$'),
      (l, m) => l.framesAtLayerCap(int.parse(m[1]!))),
  (RegExp(r'^\w+: layer (\d+) is out of range \(the frame has (\d+) layers\)$'),
      (l, m) => l.layersErrBeyond(int.parse(m[1]!), int.parse(m[2]!))),
  (RegExp(r'^\w+: \d+ \+ \d+ layers would exceed the (\d+)-layer cap$'),
      (l, m) => l.layersAtCap(int.parse(m[1]!))),
  (RegExp(r'^\w+: this frame already has (\d+) layers$'), (l, m) => l.layersAtCap(int.parse(m[1]!))),
  (RegExp(r'^\w+: (\d+) selected layers? (?:is|are) locked — unlock (?:it|them) first$'),
      (l, m) => l.layersLockedFirst(int.parse(m[1]!))),
  (RegExp(r'^MergeLayers: the selection has a gap'), (l, m) => l.layersMergeGap),
  (RegExp(r'^\w+: frame (\d+) has a locked layer — unlock it first$'),
      (l, m) => l.refuseLockedLayerInFrame(int.parse(m[1]!))),
  (RegExp(r'exceeds the document memory budget$'), (l, m) => l.memBlocked),
  // A canvas over the area limit (ADR 0092). The size dialogs stop it before it gets here.
  (RegExp(r'^\w+: \d+x\d+ is over the limit of \d+ pixels$'), (l, m) => l.refuseCanvasArea),
  // A write on a layer that cannot take one (ADR 0064): painting, a figure or stamp commit, a
  // transform, an adjustment, and every Effect verb.
  (RegExp(r'^(?:effects: )?the layer is locked, unlock it '), (l, m) => l.refuseLayerLocked),
  (RegExp(r'^the layer is hidden, show it to change it$'), (l, m) => l.refuseLayerHidden),
  (RegExp(r'^every layer of this frame is hidden or locked$'), (l, m) => l.refuseFrameAllBlocked),
  // Live layers (ADR 0064, session/live.rs): nothing paints on one; frame and batch verbs
  // skip them; a canvas-wide transform rasterizes them.
  (RegExp(r'^this is a shape layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveShape),
  (RegExp(r'^this is a line layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveLine),
  (RegExp(r'^this is a text layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveText),
  (RegExp(r'^this is an emoji layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveEmoji),
  (RegExp(r'^this is a gradient layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveGradient),
  (RegExp(r'^this is a curve layer, rasterize it to paint on it$'), (l, m) => l.refuseLiveCurve),
  (RegExp(r'^effects: this layer already has a transform$'), (l, m) => l.refuseOneTransform),
  // A stroke would land on the pixels as they are, not as the Transform shows them.
  (RegExp(r'^this layer has a transform, apply effects to paint on it$'), (l, m) => l.refusePaintUnderTransform),
  (RegExp(r'^(\d+) live layers? left unchanged, rasterize to change$'),
      (l, m) => l.liveLayersSkipped(int.parse(m[1]!))),
  // A frame-scope erase that also left Pixel layers shown through a Transform: one count.
  (RegExp(r'^(\d+) layers? left unchanged, rasterize or apply effects to change$'),
      (l, m) => l.layersSkippedTurned(int.parse(m[1]!))),
  (RegExp(r'^(\d+) live layers? (?:was|were) rasterized by this change$'),
      (l, m) => l.liveLayersRasterized(int.parse(m[1]!))),
  (RegExp(r'^effects: this layer already has (\d+) effects$'),
      (l, m) => l.refuseEffectsCap(int.parse(m[1]!))),
];

/// The message to show for the engine's refusal sentence [raw].
String shownRefusal(AppLocalizations l, String raw) {
  for (final (re, text) in _rules) {
    final m = re.firstMatch(raw);
    if (m != null) return text(l, m);
  }
  return l.localeName == 'en' ? raw : l.engineRefusedFallback;
}
