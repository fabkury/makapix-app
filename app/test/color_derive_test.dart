import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/color_derive.dart';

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

  group('shadeRamp', () {
    const base = Color(0xFF3A7BD5);
    test('has the base in the middle, exactly', () {
      final ramp = shadeRamp(base);
      expect(ramp.length, 2 * kShadeSteps + 1);
      expect(ramp[kShadeSteps], base);
    });
    test('runs from dark to light', () {
      final values = [for (final c in shadeRamp(base)) HSVColor.fromColor(c).value];
      for (var i = 1; i < values.length; i++) {
        expect(values[i], greaterThanOrEqualTo(values[i - 1]));
      }
      expect(values.first, lessThan(values.last));
    });
    test('shadows drift toward blue, highlights toward yellow', () {
      final ramp = shadeRamp(const Color(0xFF30C040)); // green, hue ≈ 127°
      final h = HSVColor.fromColor(ramp[kShadeSteps]).hue;
      expect(HSVColor.fromColor(ramp.first).hue, greaterThan(h));
      expect(HSVColor.fromColor(ramp.last).hue, lessThan(h));
    });
    test('a gray stays gray', () {
      for (final c in shadeRamp(const Color(0xFF808080))) {
        expect(HSVColor.fromColor(c).saturation, 0);
      }
    });
    test('keeps the alpha', () {
      for (final c in shadeRamp(const Color(0x803A7BD5))) {
        expect((c.a * 255).round(), 0x80);
      }
    });
  });

  group('harmonies', () {
    test('base first, then the neighbors, the complement and the triad', () {
      final hs = harmonies(const Color(0xFFFF0000));
      expect(hs.length, kHarmonyOffsets.length);
      expect(hs[0], const Color(0xFFFF0000));
      expect(hs[3], const Color(0xFF00FFFF)); // complement
      expect(hs[4], const Color(0xFF00FF00)); // +120°
      expect(hs[5], const Color(0xFF0000FF)); // −120°
    });
    test('keeps the alpha', () {
      for (final c in harmonies(const Color(0x40FF8000))) {
        expect((c.a * 255).round(), 0x40);
      }
    });
  });
}
