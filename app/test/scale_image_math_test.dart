// Size arithmetic of the Scale image dialog (ADR 0052).
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/scale_image_math.dart';

void main() {
  group('aspect lock', () {
    test('the partner side follows the ratio, rounded', () {
      expect(scaleLockedFromWidth(128, 64, 64, min: 1, max: 512), (w: 128, h: 128));
      expect(scaleLockedFromWidth(100, 64, 32, min: 1, max: 512), (w: 100, h: 50));
      expect(scaleLockedFromWidth(33, 64, 48, min: 1, max: 512), (w: 33, h: 25)); // 24.75
      expect(scaleLockedFromHeight(50, 64, 32, min: 1, max: 512), (w: 100, h: 50));
    });

    test('a partner at the limit pulls the moved side back', () {
      // 32x64 at width 400 would need height 800.
      expect(scaleLockedFromWidth(400, 32, 64, min: 1, max: 512), (w: 256, h: 512));
      expect(scaleLockedFromHeight(400, 64, 32, min: 1, max: 512), (w: 512, h: 256));
      // 512x8 at width 10 would need height 0.16.
      expect(scaleLockedFromWidth(10, 512, 8, min: 1, max: 512), (w: 64, h: 1));
    });

    test('the moved side is clamped first', () {
      expect(scaleLockedFromWidth(9999, 64, 64, min: 1, max: 512), (w: 512, h: 512));
      expect(scaleLockedFromWidth(0, 64, 64, min: 1, max: 512), (w: 1, h: 1));
    });
  });

  group('presets', () {
    test('exact multiples inside the limits', () {
      expect(scalePreset(64, 32, 2, 1, min: 1, max: 512), (w: 128, h: 64));
      expect(scalePreset(64, 32, 1, 2, min: 1, max: 512), (w: 32, h: 16));
      expect(scalePreset(128, 128, 4, 1, min: 1, max: 512), (w: 512, h: 512));
    });

    test('none when inexact or out of range', () {
      expect(scalePreset(65, 32, 1, 2, min: 1, max: 512), isNull); // 32.5
      expect(scalePreset(256, 64, 3, 1, min: 1, max: 512), isNull); // 768
      expect(scalePreset(1, 1, 1, 2, min: 1, max: 512), isNull);
    });
  });
}
