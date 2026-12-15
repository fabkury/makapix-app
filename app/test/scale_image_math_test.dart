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
      expect(scalePreset(64, 32, 2, 1, min: 1, max: 512, maxArea: 512 * 512), (w: 128, h: 64));
      expect(scalePreset(64, 32, 1, 2, min: 1, max: 512, maxArea: 512 * 512), (w: 32, h: 16));
      expect(scalePreset(128, 128, 4, 1, min: 1, max: 512, maxArea: 512 * 512), (w: 512, h: 512));
    });

    test('none when inexact or out of range', () {
      expect(scalePreset(65, 32, 1, 2, min: 1, max: 512, maxArea: 512 * 512), isNull); // 32.5
      expect(scalePreset(256, 64, 3, 1, min: 1, max: 512, maxArea: 512 * 512), isNull); // 768
      expect(scalePreset(1, 1, 1, 2, min: 1, max: 512, maxArea: 512 * 512), isNull);
    });
  });

  group('the limits of ADR 0092', () {
    const max = 4096, maxArea = 4 * 1024 * 1024;
    test('a preset keeps to the area too', () {
      expect(scalePreset(1024, 1024, 2, 1, min: 1, max: max, maxArea: maxArea), (w: 2048, h: 2048));
      expect(scalePreset(1024, 1024, 3, 1, min: 1, max: max, maxArea: maxArea), isNull);
    });
    test('the largest size at the same proportions', () {
      expect(largestLocked(64, 64, max: max, maxArea: maxArea), (w: 2048, h: 2048));
      expect(largestLocked(400, 100, max: max, maxArea: maxArea), (w: 4096, h: 1024));
      expect(largestLocked(8000, 10, max: max, maxArea: maxArea), (w: 4096, h: 5));
      for (final (w, h) in [(4000, 3000), (3, 7), (9999, 10000), (5000, 1)]) {
        final r = largestLocked(w, h, max: max, maxArea: maxArea);
        expect(r.w * r.h <= maxArea && r.w <= max && r.h <= max && r.h >= 1, isTrue, reason: '$w x $h: $r');
        expect((r.w + 2) * (r.h + 2) > maxArea || r.w > max - 2 || r.h > max - 2, isTrue, reason: '$w x $h: $r');
      }
    });
    test('room for painted layers, as measured', () {
      const budget = 320 * 1024 * 1024;
      expect(paintedLayersThatFit(1024, 1024, budget), 78);
      expect(paintedLayersThatFit(2048, 2048, budget), 19);
      expect(paintedLayersThatFit(4096, 1024, budget), 19);
    });
  });
}
