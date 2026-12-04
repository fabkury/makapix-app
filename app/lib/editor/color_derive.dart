// Colors derived from one base color, for the color picker page: the shade ramp and the
// harmonies. Pure and top-level for testability (the levels_math.dart precedent). This is UI
// arithmetic only: nothing here reaches the engine, so plain doubles are fine.
//
// Both are computed in OKLCH (Björn Ottosson's Oklab in polar form), where equal steps in
// lightness LOOK equal and a hue rotation keeps the perceived brightness. HSV has neither
// property: its "value" puts a yellow and a blue at the same number although one reads far
// brighter. OKLCH is the math only; the page's sliders stay RGB / HSV.
import 'dart:math' as math;
import 'dart:ui';

/// Steps on each side of the base color in [shadeRamp].
const int kShadeSteps = 4;

// The OKLCH hue a shadow drifts toward (blue) and the hue a highlight drifts toward (yellow),
// and the most a ramp end may drift. This is the pixel-art "hue shifting" habit: shadows go
// cool, highlights go warm.
const double _kShadowHue = 264, _kLightHue = 110, _kMaxHueShift = 30;

// The ramp's ends, as a share of the way from the base: the darkest step keeps this share of
// the base's lightness, the lightest covers this share of the distance to white and keeps
// this share of the chroma.
const double _kDarkEnd = 0.3, _kLightEnd = 0.85, _kLightChroma = 0.35;

// Below this chroma a color is a gray: its hue is noise, so whatever is derived stays gray.
const double _kGrayChroma = 0.004;

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Moves [hue] toward [target] along the shorter arc by at most [by] degrees, never past it.
double shiftHueToward(double hue, double target, double by) {
  final diff = ((target - hue + 540) % 360) - 180; // signed shortest arc, -180..180
  final step = diff.abs() <= by ? diff : by * diff.sign;
  return (hue + step + 360) % 360;
}

double _toLinear(double x) =>
    x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();

double _fromLinear(double x) =>
    x <= 0.0031308 ? x * 12.92 : 1.055 * math.pow(x, 1 / 2.4) - 0.055;

double _cbrt(double x) => x < 0 ? -math.pow(-x, 1 / 3).toDouble() : math.pow(x, 1 / 3).toDouble();

/// A color in OKLCH: perceptual lightness [l] (0 black to 1 white), chroma [c] (0 gray; sRGB
/// tops out near 0.32) and hue [h] in degrees (red ≈ 29, yellow ≈ 110, green ≈ 142,
/// blue ≈ 264).
class Oklch {
  const Oklch(this.l, this.c, this.h);

  factory Oklch.of(Color color) {
    final r = _toLinear(color.r), g = _toLinear(color.g), b = _toLinear(color.b);
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    final ll = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
    final aa = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    final hue = (math.atan2(bb, aa) * 180 / math.pi + 360) % 360;
    return Oklch(ll, math.sqrt(aa * aa + bb * bb), hue);
  }

  final double l, c, h;

  bool get isGray => c < _kGrayChroma;

  // Linear-light sRGB, unclamped: a channel outside 0..1 means the color is outside sRGB.
  (double, double, double) _linear(double chroma) {
    final rad = h * math.pi / 180;
    final aa = chroma * math.cos(rad), bb = chroma * math.sin(rad);
    final l3 = l + 0.3963377774 * aa + 0.2158037573 * bb;
    final m3 = l - 0.1055613458 * aa - 0.0638541728 * bb;
    final s3 = l - 0.0894841775 * aa - 1.2914855480 * bb;
    final lc = l3 * l3 * l3, mc = m3 * m3 * m3, sc = s3 * s3 * s3;
    return (
      4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc,
      -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc,
      -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc,
    );
  }

  bool _fits(double chroma) {
    const eps = 1e-4;
    final (r, g, b) = _linear(chroma);
    return r >= -eps && r <= 1 + eps && g >= -eps && g <= 1 + eps && b >= -eps && b <= 1 + eps;
  }

  /// The nearest sRGB color with this lightness and hue. Very light and very dark colors
  /// cannot hold much chroma, so a color outside sRGB gives up chroma — never lightness or
  /// hue — until it fits. A gray is built with three equal channels, exactly.
  Color toColor([double alpha = 1]) {
    final light = l.clamp(0.0, 1.0);
    if (isGray) {
      final y = _fromLinear(light * light * light).clamp(0.0, 1.0);
      return Color.from(alpha: alpha, red: y, green: y, blue: y);
    }
    final at = Oklch(light, c, h);
    var chroma = c;
    if (!at._fits(chroma)) {
      var lo = 0.0, hi = c;
      for (var i = 0; i < 24; i++) {
        final mid = (lo + hi) / 2;
        if (at._fits(mid)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      chroma = lo;
    }
    final (r, g, b) = at._linear(chroma);
    return Color.from(
      alpha: alpha,
      red: _fromLinear(r.clamp(0.0, 1.0)),
      green: _fromLinear(g.clamp(0.0, 1.0)),
      blue: _fromLinear(b.clamp(0.0, 1.0)),
    );
  }
}

// Snaps to the 8-bit color the editor works in, so a derived swatch compares equal to the
// working color once it has been adopted.
Color _snap(Color c) => Color(c.toARGB32());

/// A ramp of 2 × [kShadeSteps] + 1 colors, darkest first, with [base] itself in the middle.
/// Lightness moves in equal perceptual steps on each side. Darker steps drift toward blue;
/// lighter steps drift toward yellow and lose chroma. Alpha is kept.
List<Color> shadeRamp(Color base) {
  final o = Oklch.of(base);
  final darkL = o.l * _kDarkEnd, lightL = _lerp(o.l, 1, _kLightEnd);
  return [
    for (var i = -kShadeSteps; i <= kShadeSteps; i++)
      if (i == 0)
        base
      else
        () {
          final t = i.abs() / kShadeSteps;
          final dark = i < 0;
          final h = o.isGray
              ? o.h
              : shiftHueToward(o.h, dark ? _kShadowHue : _kLightHue, _kMaxHueShift * t);
          final c = dark ? o.c : _lerp(o.c, o.c * _kLightChroma, t);
          return _snap(Oklch(_lerp(o.l, dark ? darkL : lightL, t), c, h).toColor(base.a));
        }(),
  ];
}

/// The color-theory schemes [harmonies] can build.
enum HarmonyKind {
  /// The base's neighbors on the hue wheel.
  analogous([0, 30, 60, -30, -60]),

  /// The hue opposite the base.
  complement([0, 180]),

  /// Three hues a third of the wheel apart.
  triad([0, 120, 240]),

  /// Four hues a quarter of the wheel apart.
  square([0, 90, 180, 270]);

  const HarmonyKind(this.offsets);

  /// The hue offsets in degrees, the base (0) first.
  final List<double> offsets;
}

/// [base] followed by the other colors of its [kind] harmony: the same perceived lightness,
/// chroma and alpha at the OKLCH hues of [HarmonyKind.offsets]. A hue that cannot hold the
/// base's chroma at that lightness (a yellow as dark as a blue, say) comes out duller.
List<Color> harmonies(Color base, HarmonyKind kind) {
  final o = Oklch.of(base);
  return [
    for (final off in kind.offsets)
      if (off == 0) base else _snap(Oklch(o.l, o.c, (o.h + off + 360) % 360).toColor(base.a)),
  ];
}
