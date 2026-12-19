// Outputs of a frame set and the destinations of an import (ADR 0098): the pure rules, tested
// without the engine.
//
// An output of a frame set (a `.mkpx`, a new drawing, a GIF or a WebP of the Frames page's
// selection) is made on a copy of the drawing: the copy drops every other frame, then is saved or
// encoded as a whole drawing is. [keepFramesScript] is what the copy runs.

import 'package:makapix_club/engine_ffi.dart' show ImportDest;

import 'frame_set.dart';

/// What the Frames page can make of its selection.
enum FramesOutput {
  /// A `.mkpx` file holding only those frames, layers kept.
  mkpxFile,

  /// A drawing in My Drawings holding only those frames.
  newDrawing,
  gif,
  webp,
}

/// The script that leaves a copy of a drawing with only the frames at [keep], or `null` when
/// that is every frame as it is. [hidden] has one flag per frame of the drawing.
///
/// A layered output keeps hidden frames hidden. A drawing always has one frame that is not
/// hidden, so when every kept frame is hidden, [showFirst] shows the first of them; without it
/// (the flattened exports, which leave hidden frames out) the engine refuses the script, and the
/// caller does not offer the output.
String? keepFramesScript(List<bool> hidden, List<int> keep, {required bool showFirst}) {
  final kept = keep.where((i) => i >= 0 && i < hidden.length).toSet();
  if (kept.isEmpty) return null;
  final drop = [
    for (var i = 0; i < hidden.length; i++)
      if (!kept.contains(i)) i,
  ];
  final sorted = kept.toList()..sort();
  final lines = [
    if (showFirst && sorted.every((i) => hidden[i])) frameSetDsl('SetFramesHidden', [sorted.first], ['0']), // l10n-ignore: engine verb
    if (drop.isNotEmpty) frameSetDsl('RemoveFrames', drop), // l10n-ignore: engine verb
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// The destination the import dialog proposes: one frame is most often a picture for the frame
/// the artist is on, several are most often more animation. Never remembered.
ImportDest defaultImportDest(int chosenFrames) => chosenFrames > 1 ? ImportDest.newFrames : ImportDest.layersOnTop;

/// The frames an import's frame picker opens with: every frame that is not a hidden one.
List<int> defaultImportFrames(List<bool> hidden) => [
      for (var i = 0; i < hidden.length; i++)
        if (!hidden[i]) i,
    ];
