// Colors derived from one base color, for the color picker page: the shade ramp and the
// harmonies. Pure and top-level for testability (the levels_math.dart precedent). This is UI
// arithmetic only: nothing here reaches the engine, so plain doubles are fine.
import 'dart:ui';

import 'package:flutter/painting.dart' show HSVColor;

/// Steps on each side of the base color in [shadeRamp].
const int kShadeSteps = 4;

// The hue a shadow drifts toward (blue) and the hue a highlight drifts toward (yellow), and the
// most a ramp end may drift. This is the pixel-art "hue shifting" habit: shadows go cool,
// highlights go warm.
const double _kShadowHue = 240, _kLightHue = 60, _kMaxHueShift = 30;

// Below this saturation a color is a gray: its hue is meaningless, so the ramp stays gray.
const double _kGraySaturation = 0.02;

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Moves [hue] toward [target] along the shorter arc by at most [by] degrees, never past it.
double shiftHueToward(double hue, double target, double by) {
  final diff = ((target - hue + 540) % 360) - 180; // signed shortest arc, -180..180
  final step = diff.abs() <= by ? diff : by * diff.sign;
  return (hue + step + 360) % 360;
}

/// A ramp of 2 × [kShadeSteps] + 1 colors, darkest first, with [base] itself in the middle.
/// Darker steps lose value, gain a little saturation and drift toward blue; lighter steps gain
/// value, lose saturation and drift toward yellow. Alpha is kept.
List<Color> shadeRamp(Color base) {
  final hsv = HSVColor.fromColor(base);
  final gray = hsv.saturation < _kGraySaturation;
  return [
    for (var i = -kShadeSteps; i <= kShadeSteps; i++)
      if (i == 0)
        base
      else
        () {
          final t = i.abs() / kShadeSteps;
          final dark = i < 0;
          final h = gray
              ? hsv.hue
              : shiftHueToward(hsv.hue, dark ? _kShadowHue : _kLightHue, _kMaxHueShift * t);
          final s = gray
              ? hsv.saturation
              : dark
                  ? _lerp(hsv.saturation, (hsv.saturation + 0.25).clamp(0.0, 1.0), t)
                  : _lerp(hsv.saturation, hsv.saturation * 0.15, t);
          final v = dark ? _lerp(hsv.value, hsv.value * 0.15, t) : _lerp(hsv.value, 1.0, t);
          return HSVColor.fromAHSV(hsv.alpha, h, s, v.clamp(0.0, 1.0)).toColor();
        }(),
  ];
}

/// The hue offsets of [harmonies], in order: the base, its two analogous neighbors, the
/// complement, and the two other corners of the triad.
const List<double> kHarmonyOffsets = [0, 30, -30, 180, 120, -120];

/// [base] followed by its harmonies: the same saturation, value and alpha at the hues of
/// [kHarmonyOffsets].
List<Color> harmonies(Color base) {
  final hsv = HSVColor.fromColor(base);
  return [
    for (final off in kHarmonyOffsets)
      if (off == 0) base else hsv.withHue((hsv.hue + off + 360) % 360).toColor(),
  ];
}
