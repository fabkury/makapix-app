// Lock ratio on a turned figure Draft: the pure math behind a corner drag of a Shape that the
// rotate handle has turned.
//
// A Draft is held as its two opposite corners where they are shown, plus its angle; the figure's
// own box is those corners turned back by the angle (the engine reads them the same way,
// `rotated_shape` in raster.rs). So a width:height ratio is a ratio of the figure's OWN box, and
// has to be worked out there: measured along the canvas axes it deforms a turned figure the
// moment a corner is touched, and throws the corner out from under the finger. Top-level and
// pure for testability (the drag_gear.dart precedent); pinned in shape_ratio_test.dart.
import 'dart:math' as math;
import 'dart:ui';

/// The two ends of a figure turned by [rot] (radians) once its [moving] corner is dragged with
/// the width:height [ratio] locked: `(anchor, moving)`, both where they are shown.
///
/// The dragged corner is turned back into the figure's own frame around [anchor], takes the
/// ratio there (the box reaches the finger in whichever own axis is more extended, as the
/// unturned lock does), and is turned forward again. The own box is a whole number of pixels
/// each way, as an unturned one is, so the corner travels along the figure's own diagonal in
/// whole own pixels. [anchor] comes back as it was.
///
/// With [circle], a box that comes out square is a circle, and a circle turned is the same
/// circle (ADR 0102): its unturned box is put on whole pixels, as near as can be to leaving
/// [anchor] where it is, so the engine can be sent that box and draw the exact circle. Then
/// both ends come back moved, [anchor] by 0.5 px each way at most. Pass the anchor as it was
/// when the drag began on every call of one drag, or it creeps.
(Offset, Offset) ratioedTurnedEnds(Offset anchor, Offset moving, double rot, double ratio, {bool circle = false}) {
  final r = ratio > 0 ? ratio : 1.0;
  final cs = math.cos(rot), sn = math.sin(rot);
  final vx = moving.dx - anchor.dx, vy = moving.dy - anchor.dy;
  final lx = cs * vx + sn * vy, ly = -sn * vx + cs * vy; // the drag in the figure's own frame
  final reach = (ly.abs() > lx.abs() / r) ? ly.abs() : lx.abs() / r;
  final w = (reach * r).roundToDouble(), h = reach.roundToDouble();
  final ox = lx < 0 ? -w : w, oy = ly < 0 ? -h : h;
  Offset turned(double x, double y) => Offset(cs * x - sn * y, sn * x + cs * y);
  if (circle && w == h) {
    final half = turned(ox / 2, oy / 2);
    final ideal = anchor + half; // the center that leaves the anchor exactly where it is
    final rad = w / 2;
    final c = Offset((ideal.dx - rad).roundToDouble() + rad, (ideal.dy - rad).roundToDouble() + rad);
    return (c - half, c + half);
  }
  return (anchor, anchor + turned(ox, oy));
}
