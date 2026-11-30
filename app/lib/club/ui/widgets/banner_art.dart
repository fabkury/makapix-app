import 'package:flutter/material.dart';

import 'common.dart';

/// The cover-crop alignment for a profile banner's `position` (0 = top edge, 50 = center,
/// 100 = bottom edge): CSS `object-position: 50% {position}%`. Horizontal stays centered.
Alignment bannerAlignment(int position) => Alignment(0, position.clamp(0, 100) / 50 - 1);

/// Height of the banner strip across the profile header, full window width: taller at tablet
/// width so the header keeps its proportions. The banner editor previews at the same size, so
/// what the member sets is what their own device shows.
double profileBannerHeight(bool tablet) => tablet ? 180 : 120;

/// How far (in logical pixels) a cover-cropped artwork of [artWidth] x [artHeight] can slide
/// vertically inside a frame of [frameWidth] x [frameHeight]: the part cropped off top and
/// bottom. Zero when the artwork is as wide as the frame or wider (the crop is then left and
/// right, and `position` has no visible effect), and for unknown dimensions.
double bannerTravel(
    {required double frameWidth,
    required double frameHeight,
    required int artWidth,
    required int artHeight}) {
  if (artWidth <= 0 || artHeight <= 0 || frameWidth <= 0 || frameHeight <= 0) return 0;
  final shown = frameWidth * artHeight / artWidth;
  return shown > frameHeight ? shown - frameHeight : 0;
}

/// The `position` after dragging the preview by [dy] pixels from [startPosition]. Dragging
/// moves the artwork under the frame, so the focus moves the opposite way: pulling the
/// artwork down shows more of its top.
int bannerPositionAfterDrag(
    {required int startPosition, required double dy, required double travel, int max = 100}) {
  if (travel <= 0) return startPosition;
  return (startPosition - dy / travel * 100).round().clamp(0, max);
}

/// A profile banner's artwork: cover-cropped with crisp pixels at the member's vertical
/// focus. Animated artworks play like every other artwork in the app (shared clock, the
/// member's autoplay setting, reduce-motion).
class BannerArt extends StatelessWidget {
  final String url;
  final int width;
  final int height;
  final int frameCount;
  final int position;
  const BannerArt({
    super.key,
    required this.url,
    required this.position,
    this.width = 0,
    this.height = 0,
    this.frameCount = 1,
  });

  @override
  Widget build(BuildContext context) => ClipRect(
        child: PixelArtImage(
          url: url,
          fit: BoxFit.cover,
          alignment: bannerAlignment(position),
          frameCount: frameCount,
          width: width,
          height: height,
        ),
      );
}
