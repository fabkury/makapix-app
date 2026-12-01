import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/reticle_park.dart';

void main() {
  const box = Size(400, 300);

  (int, int) center(double scale, Offset off, {int w = 64, int h = 64}) =>
      visibleCanvasCenter(box: box, scale: scale, canvasTopLeft: off, canvasW: w, canvasH: h);

  group('visibleCanvasCenter', () {
    test('whole canvas in view parks at the canvas center', () {
      // 64 px canvas at 4 px/px = 256 screen px, centered in the box.
      expect(center(4, const Offset(72, 22)), (32, 32));
    });

    test('zoomed in parks at the viewport center', () {
      // 32 px/px: the box shows 12.5 x 9.375 canvas px starting at canvas (40, 10).
      expect(center(32, const Offset(-40 * 32.0, -10 * 32.0)), (46, 14));
    });

    test('a partly visible canvas parks at the middle of the visible part', () {
      // Canvas origin at screen x = 300: only canvas x 0..25 is on screen (100 px / 4).
      expect(center(4, const Offset(300, 22)), (12, 32));
      // Canvas pushed left so only its last 10 columns show.
      expect(center(4, const Offset(-216, 22)), (59, 32));
    });

    test('a canvas entirely off-screen parks on the nearest edge cell', () {
      expect(center(4, const Offset(1000, 22)), (0, 32));
      expect(center(4, const Offset(-1000, -1000)), (63, 63));
    });

    test('a 1x1 canvas always parks at its only cell', () {
      expect(center(100, const Offset(150, 100), w: 1, h: 1), (0, 0));
      expect(center(100, const Offset(-5000, 9000), w: 1, h: 1), (0, 0));
    });
  });

  group('canvasCellVisible', () {
    bool visible(int x, int y, double scale, Offset off) =>
        canvasCellVisible(x: x, y: y, box: box, scale: scale, canvasTopLeft: off);

    test('a cell inside the box is visible', () {
      expect(visible(32, 32, 4, const Offset(72, 22)), isTrue);
    });

    test('a cell panned out of the box is not', () {
      const off = Offset(-40 * 32.0, -10 * 32.0);
      expect(visible(32, 32, 32, off), isFalse); // the old canvas-center park
      expect(visible(46, 14, 32, off), isTrue);
      expect(visible(39, 14, 32, off), isFalse); // one column left of the view
      expect(visible(40, 14, 32, off), isTrue);
    });
  });
}
