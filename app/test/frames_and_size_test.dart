import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/ui/widgets/common.dart';

void main() {
  test('frame count and canvas size share the website notation', () {
    expect(formatFramesAndSize(frameCount: 8, width: 64, height: 32), '8 × (64×32)');
    expect(formatFramesAndSize(frameCount: 1, width: 128, height: 128), '1 × (128×128)');
    expect(formatFramesAndSize(frameCount: 0, width: 16, height: 16), '1 × (16×16)',
        reason: 'a missing count is a still image');
  });
}
