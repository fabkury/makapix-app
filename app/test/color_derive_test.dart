import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/color_derive.dart';

double hueGap(double a, double b) => (((a - b + 540) % 360) - 180).abs();

void main() {
  group('shiftHueToward', () {
    test('takes the shorter arc, in either direction', () {
      expect(shiftHueToward(0, 240, 30), 330); // red goes to blue through magenta
      expect(shiftHueToward(120, 240, 30), 150);
      expect(shiftHueToward(350, 60, 30), 20); // across the 0° seam
    });
    test('never passes the target', () {
      expect(shiftHueToward(230, 240, 30), 240);
      expect(shiftHueToward(240, 240, 30), 240);
    });
  });

  group('Oklch', () {
    test('matches the published reference values', () {
      final white = Oklch.of(const Color(0xFFFFFFFF));
      expect(white.l, closeTo(1, 1e-3));
      expect(white.c, closeTo(0, 1e-3));
      expect(Oklch.of(const Color(0xFF000000)).l, closeTo(0, 1e-6));
      final red = Oklch.of(const Color(0xFFFF0000));
      expect(red.l, closeTo(0.628, 2e-3));
      expect(red.c, closeTo(0.2577, 2e-3));
      expect(red.h, closeTo(29.23, 0.2));
      final blue = Oklch.of(const Color(0xFF0000FF));
      expect(blue.l, closeTo(0.452, 2e-3));
      expect(blue.h, closeTo(264.05, 0.2));
    });
    test('round-trips every 8-bit color it is given', () {
      for (final argb in [0xFF3A7BD5, 0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFF00,
          0xFF123456, 0xFFFEDCBA, 0xFF010203, 0xFFFFFFFF, 0xFF000000, 0xFF808080]) {
        expect(Oklch.of(Color(argb)).toColor().toARGB32(), argb);
      }
    });
    test('a color outside sRGB gives up chroma, keeping lightness and hue', () {
      const wish = Oklch(0.9, 0.3, 264); // no blue this light is this vivid
      final got = Oklch.of(wish.toColor());
      expect(got.c, lessThan(0.1));
      expect(got.l, closeTo(0.9, 0.01));
      expect(hueGap(got.h, 264), lessThan(3));
    });
  });

  group('shadeRamp', () {
    const base = Color(0xFF3A7BD5);
    test('has the base in the middle, exactly', () {
      final ramp = shadeRamp(base);
      expect(ramp.length, 2 * kShadeSteps + 1);
      expect(ramp[kShadeSteps], base);
    });
    test('steps evenly in perceived lightness, dark to light', () {
      for (final c in const [base, Color(0xFFFF0000), Color(0xFFFFE000), Color(0xFF2040C0)]) {
        final ls = [for (final s in shadeRamp(c)) Oklch.of(s).l];
        for (final side in [ls.sublist(0, kShadeSteps + 1), ls.sublist(kShadeSteps)]) {
          final step = (side.last - side.first) / kShadeSteps;
          expect(step, greaterThan(0));
          for (var i = 1; i < side.length; i++) {
            expect(side[i] - side[i - 1], closeTo(step, 0.012), reason: '$c step $i');
          }
        }
      }
    });
    test('shadows drift toward blue, highlights toward yellow', () {
      final ramp = shadeRamp(const Color(0xFF30C040)); // green, OKLCH hue ≈ 144°
      final h = Oklch.of(ramp[kShadeSteps]).h;
      expect(Oklch.of(ramp.first).h, greaterThan(h + 10));
      expect(Oklch.of(ramp.last).h, lessThan(h - 10));
    });
    test('a gray stays gray', () {
      for (final c in shadeRamp(const Color(0xFF808080))) {
        expect(HSVColor.fromColor(c).saturation, 0);
      }
    });
    test('black and white do not break', () {
      expect(shadeRamp(const Color(0xFF000000)).first, const Color(0xFF000000));
      expect(shadeRamp(const Color(0xFFFFFFFF)).last, const Color(0xFFFFFFFF));
    });
    test('keeps the alpha', () {
      for (final c in shadeRamp(const Color(0x803A7BD5))) {
        expect((c.a * 255).round(), 0x80);
      }
    });
  });

  group('harmonies', () {
    const base = Color(0xFF3A7BD5);
    test('base first, then one color per offset', () {
      for (final kind in HarmonyKind.values) {
        final hs = harmonies(base, kind);
        expect(hs.length, kind.offsets.length);
        expect(hs.first, base);
        expect(kind.offsets.first, 0);
      }
      expect(HarmonyKind.complement.offsets, [0, 180]);
      expect(HarmonyKind.triad.offsets, [0, 120, 240]);
      expect(HarmonyKind.square.offsets, [0, 90, 180, 270]);
    });
    test('every color has the perceived lightness of the base', () {
      for (final c in const [base, Color(0xFFFF0000), Color(0xFF0000FF), Color(0xFFFFE000)]) {
        final l = Oklch.of(c).l;
        for (final kind in HarmonyKind.values) {
          for (final hc in harmonies(c, kind)) {
            expect(Oklch.of(hc).l, closeTo(l, 0.012), reason: '$c $kind');
          }
        }
      }
    });
    test('hues sit at the offsets on the OKLCH wheel', () {
      const muted = Color(0xFF7A8FB0); // low chroma: every hue fits sRGB at this lightness
      final h = Oklch.of(muted).h;
      for (final kind in HarmonyKind.values) {
        final hs = harmonies(muted, kind);
        for (var i = 1; i < hs.length; i++) {
          expect(hueGap(Oklch.of(hs[i]).h, h + kind.offsets[i]), lessThan(6), reason: '$kind $i');
        }
      }
    });
    test('the complement of red is a teal, not HSV cyan', () {
      final c = harmonies(const Color(0xFFFF0000), HarmonyKind.complement)[1];
      expect(c, isNot(const Color(0xFF00FFFF)));
      expect(c.g, greaterThan(c.r));
      expect(c.b, greaterThan(c.r));
    });
    test('a gray has gray harmonies', () {
      for (final c in harmonies(const Color(0xFF808080), HarmonyKind.square)) {
        expect(c, const Color(0xFF808080));
      }
    });
    test('keeps the alpha', () {
      for (final c in harmonies(const Color(0x40FF8000), HarmonyKind.triad)) {
        expect((c.a * 255).round(), 0x40);
      }
    });
  });
}
