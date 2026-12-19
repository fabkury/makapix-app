// The pure rules of frame-set outputs and import destinations (frames/frame_output.dart,
// ADR 0098). No engine, no widgets.
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/engine_ffi.dart' show ImportDest;
import 'package:makapix_club/editor/frames/frame_output.dart';

void main() {
  group('keepFramesScript', () {
    const none = [false, false, false, false, false];

    test('drops every other frame', () {
      expect(keepFramesScript(none, [1, 3], showFirst: true), 'RemoveFrames(0 2 4)');
      expect(keepFramesScript(none, [2, 3, 4], showFirst: false), 'RemoveFrames(0-1)');
    });

    test('nothing to run when every frame is kept as it is', () {
      expect(keepFramesScript(none, [0, 1, 2, 3, 4], showFirst: true), isNull);
      expect(keepFramesScript(none, const [], showFirst: true), isNull);
      expect(keepFramesScript(none, [9], showFirst: true), isNull, reason: 'no such frame');
    });

    test('a layered output of hidden frames only shows the first of them, then drops the rest', () {
      const hidden = [false, true, true, false];
      expect(keepFramesScript(hidden, [2, 1], showFirst: true), 'SetFramesHidden(1, 0)\nRemoveFrames(0 3)');
      // One shown frame among the kept ones: the hidden ones stay hidden.
      expect(keepFramesScript(hidden, [0, 1], showFirst: true), 'RemoveFrames(2-3)');
      // A drawing whose every frame is kept and hidden cannot exist; the rule still holds.
      expect(keepFramesScript(const [true, true], [0, 1], showFirst: true), 'SetFramesHidden(0, 0)');
    });

    test('a flattened export never shows a hidden frame', () {
      const hidden = [false, true, true, false];
      expect(keepFramesScript(hidden, [1, 2], showFirst: false), 'RemoveFrames(0 3)');
    });
  });

  test('the destination follows the source: one frame is a layer, several are frames', () {
    expect(defaultImportDest(1), ImportDest.layersOnTop);
    expect(defaultImportDest(2), ImportDest.newFrames);
    expect(defaultImportDest(40), ImportDest.newFrames);
  });

  test('the picker opens with every frame that is not hidden', () {
    expect(defaultImportFrames(const [false, true, false, true]), [0, 2]);
    expect(defaultImportFrames(const [false, false]), [0, 1]);
  });

  test('the destination codes are the engine\'s', () {
    expect(ImportDest.replace.index, 0);
    expect(ImportDest.layersOnTop.index, 1);
    expect(ImportDest.layersAtBottom.index, 2);
    expect(ImportDest.newFrames.index, 3);
  });
}
