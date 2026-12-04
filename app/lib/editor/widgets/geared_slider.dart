// The editor's house slider: geared, drag-only. Shared by the row-1 tool options, the
// resize dialogs, and the color picker page.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The house gearing: pixels of pointer travel per pixel of thumb travel. 1.0 would be
/// direct (ungeared) dragging; higher makes a slider "heavier" and easier to land on an exact
/// number. Deliberately not user-configurable — adjust here on tester feedback.
const double kSliderGearRatio = 6.0;

/// A Slider whose drag is geared down by [gearRatio] (the house [kSliderGearRatio] unless a
/// slider asks for its own): pointer travel is divided by the ratio before moving the thumb, so
/// exact values are easy to hit. A [value] outside [min]..[max] (a typed over-range Size) shows
/// the thumb pinned at that end. Pressing the track never jumps the thumb — only dragging moves
/// it (a typed value covers the exact and the far-away cases).
///
/// With [trackColors] the Material track is replaced by a painted one: a left-to-right gradient
/// of those colors (the colors the slider would produce), over a transparency checker when
/// [trackChecker] is set. The input behavior is the same either way.
class GearedSlider extends StatefulWidget {
  final double value, min, max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onChangeStart; // fired once when a drag begins
  final VoidCallback? onChangeEnd; // fired once when the drag ends/cancels [battery F5]
  final double gearRatio; // pointer px per thumb px
  final List<Color>? trackColors;
  final bool trackChecker;
  const GearedSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.gearRatio = kSliderGearRatio,
    this.trackColors,
    this.trackChecker = false,
  });

  /// Horizontal inset of the painted track: room for the thumb at either end.
  static const double tintedInset = 11;

  /// Height of the painted-track variant.
  static const double tintedHeight = 36;

  @override
  State<GearedSlider> createState() => _GearedSliderState();
}

class _GearedSliderState extends State<GearedSlider> {
  // Unrounded value accumulated across the current drag. Integer sliders round what we report and
  // hand the rounded value back on rebuild, so sub-unit progress must be kept here or slow drags
  // would never cross a unit boundary. Null when not dragging (then the parent's value is shown).
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final v = (_dragValue ?? widget.value).clamp(widget.min, widget.max).toDouble();
    final tinted = widget.trackColors != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        setState(() => _dragValue = v);
        widget.onChangeStart?.call();
      },
      onHorizontalDragUpdate: (d) {
        // Material insets the track by the 24px thumb-overlay radius on each side.
        final inset = tinted ? GearedSlider.tintedInset : 24.0;
        final trackWidth = math.max(1.0, (context.size?.width ?? 120) - 2 * inset);
        final dv = d.delta.dx / widget.gearRatio / trackWidth * (widget.max - widget.min);
        // Clamp the accumulator itself so reversing at an end responds immediately.
        final prev = _dragValue ?? v;
        final next = (prev + dv).clamp(widget.min, widget.max).toDouble();
        // A typed value past the slider's range keeps the thumb pinned at that end: pushing
        // further out must not pull the value back into range. Only a drag inward does.
        final outside = widget.value > widget.max || widget.value < widget.min;
        if (outside && next == prev) return;
        setState(() => _dragValue = next);
        widget.onChanged(next);
      },
      onHorizontalDragEnd: (_) {
        setState(() => _dragValue = null);
        widget.onChangeEnd?.call();
      },
      onHorizontalDragCancel: () {
        setState(() => _dragValue = null);
        widget.onChangeEnd?.call();
      },
      child: tinted
          ? SizedBox(
              height: GearedSlider.tintedHeight,
              child: CustomPaint(
                painter: _TintedTrackPainter(
                  widget.trackColors!,
                  widget.trackChecker,
                  widget.max > widget.min ? (v - widget.min) / (widget.max - widget.min) : 0,
                ),
                size: Size.infinite,
              ),
            )
          // The Slider is display-only (the GestureDetector owns all input); the no-op onChanged
          // keeps it in the enabled visual state.
          : AbsorbPointer(
              child: Slider(value: v, min: widget.min, max: widget.max, onChanged: (_) {}),
            ),
    );
  }
}

class _TintedTrackPainter extends CustomPainter {
  final List<Color> colors;
  final bool checker;
  final double t; // thumb position, 0..1
  const _TintedTrackPainter(this.colors, this.checker, this.t);

  static const double _trackH = 14, _cell = 7;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = GearedSlider.tintedInset;
    final bar = Rect.fromLTWH(inset, (size.height - _trackH) / 2, math.max(1, size.width - 2 * inset), _trackH);
    final rr = RRect.fromRectAndRadius(bar, const Radius.circular(4));
    canvas.save();
    canvas.clipRRect(rr);
    if (checker) {
      // The same two grays as the canvas transparency checker.
      canvas.drawRect(bar, Paint()..color = const Color(0xFF9A9A9A));
      final dark = Paint()
        ..color = const Color(0xFF666666)
        ..isAntiAlias = false;
      for (var row = 0; row * _cell < bar.height; row++) {
        for (var col = row.isEven ? 0 : 1; col * _cell < bar.width; col += 2) {
          canvas.drawRect(Rect.fromLTWH(bar.left + col * _cell, bar.top + row * _cell, _cell, _cell), dark);
        }
      }
    }
    canvas.drawRect(
      bar,
      Paint()
        ..shader = LinearGradient(colors: colors.length == 1 ? [colors[0], colors[0]] : colors).createShader(bar),
    );
    canvas.restore();
    // A hairline, so a dark track still reads on the dark page.
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white24,
    );
    // The thumb: a white ring with a black outline, readable over any color.
    final c = Offset(bar.left + bar.width * t.clamp(0.0, 1.0), size.height / 2);
    canvas.drawCircle(
      c,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.black,
    );
    canvas.drawCircle(
      c,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_TintedTrackPainter o) {
    if (o.t != t || o.checker != checker || o.colors.length != colors.length) return true;
    for (var i = 0; i < colors.length; i++) {
      if (o.colors[i] != colors[i]) return true;
    }
    return false;
  }
}
