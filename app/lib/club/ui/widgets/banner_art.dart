import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'common.dart';

/// The cover-crop alignment for a profile banner's `position` (0 = top edge, 50 = center,
/// 100 = bottom edge): CSS `object-position: 50% {position}%`. Horizontal stays centered.
Alignment bannerAlignment(int position) => Alignment(0, position.clamp(0, 100) / 50 - 1);

/// The height the profile header's banner strip aims for, full window width: taller at tablet
/// width so the header keeps its proportions. The strip's real height is [bannerStripHeight],
/// the nearest one that ends on a whole row of the artwork. The banner editor previews at the
/// same size, so what the member sets is what their own device shows.
double profileBannerHeight(bool tablet) => tablet ? 180 : 120;

/// The part of an artwork that a banner strip shows, in whole artwork pixels: [cols] x [rows]
/// pixels from column [left], row [top]. A banner never shows part of a pixel, so the strip
/// takes its height from the crop ([bannerStripHeight]) and not the other way round.
class BannerCrop {
  final int cols;
  final int rows;
  final int left;
  final int top;
  final int _artWidth;
  final int _artHeight;
  const BannerCrop._(
      this.cols, this.rows, this.left, this.top, this._artWidth, this._artHeight);

  /// The crop that fills [frameWidth] and comes nearest to [frameHeight], at the vertical
  /// focus [position]. An artwork as narrow as the frame or narrower shows every column and a
  /// whole number of rows; a wider one shows every row and a whole number of columns, centered.
  /// Null when a dimension is unknown.
  static BannerCrop? of(
      {required double frameWidth,
      required double frameHeight,
      required int artWidth,
      required int artHeight,
      int position = 50}) {
    if (artWidth <= 0 || artHeight <= 0 || frameWidth <= 0 || frameHeight <= 0) return null;
    final cols = (artHeight * frameWidth / frameHeight).round().clamp(1, artWidth);
    final rows = (frameHeight * cols / frameWidth).round().clamp(1, artHeight);
    return BannerCrop._(cols, rows, (artWidth - cols) ~/ 2,
        (position.clamp(0, 100) / 100 * (artHeight - rows)).round(), artWidth, artHeight);
  }

  /// Where a [BoxFit.cover] image must sit in the strip to show exactly this crop.
  Alignment get alignment =>
      Alignment(_align(left, _artWidth - cols), _align(top, _artHeight - rows));

  static double _align(int offset, int hidden) => hidden <= 0 ? 0 : 2 * offset / hidden - 1;
}

/// The height of a banner strip [frameWidth] wide that aims for [targetHeight]: a whole number
/// of the artwork's rows. Where rows are cropped it is rounded to the device's pixels ([dpr] per
/// logical pixel), so that its bottom edge is a sharp one. [targetHeight] itself while the artwork's size is unknown.
double bannerStripHeight(
    {required double frameWidth,
    required double targetHeight,
    required int artWidth,
    required int artHeight,
    required double dpr}) {
  final crop = BannerCrop.of(
      frameWidth: frameWidth,
      frameHeight: targetHeight,
      artWidth: artWidth,
      artHeight: artHeight);
  if (crop == null) return targetHeight;
  final height = crop.rows * frameWidth / crop.cols;
  // Cropped left and right, the height sets the scale: rounding it would move the side crops
  // off the pixel boundaries.
  if (crop.cols < artWidth) return height;
  return math.max(1, (height * dpr).round()) / dpr;
}

/// How far (in logical pixels) a cover-cropped artwork of [artWidth] x [artHeight] can slide
/// vertically inside a frame of [frameWidth] x [frameHeight]: the part cropped off top and
/// bottom. Zero when the artwork is as wide as the frame or wider (the crop is then left and
/// right, and `position` has no visible effect), and for unknown dimensions.
double bannerTravel(
    {required double frameWidth,
    required double frameHeight,
    required int artWidth,
    required int artHeight}) {
  final crop = BannerCrop.of(
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      artWidth: artWidth,
      artHeight: artHeight);
  // Every row shown: what is left over is only the strip's rounding to device pixels.
  if (crop == null || crop.rows >= artHeight) return 0;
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
/// focus, in whole artwork pixels ([BannerCrop]): give it a box of [bannerStripHeight].
/// Animated artworks play like every other artwork in the app (shared clock, the member's
/// autoplay setting, reduce-motion).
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
        child: LayoutBuilder(
          builder: (context, box) => PixelArtImage(
            url: url,
            fit: BoxFit.cover,
            alignment: BannerCrop.of(
                        frameWidth: box.maxWidth,
                        frameHeight: box.maxHeight,
                        artWidth: width,
                        artHeight: height,
                        position: position)
                    ?.alignment ??
                bannerAlignment(position),
            frameCount: frameCount,
            width: width,
            height: height,
          ),
        ),
      );
}
