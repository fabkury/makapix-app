import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pixel art drawn at this many device pixels per image pixel, or more, is not treated as
/// shrunk: a fit that lands a hair under 1:1 keeps hard pixels instead of going soft.
const double kPixelArtSmoothBelow = 0.95;

/// The Club's one scaling rule for pixel art (artworks, avatars, badge icons) drawn at [scale]
/// device pixels per image pixel: nearest neighbor at its own size or larger, bilinear only
/// when it is drawn smaller than its file (below [kPixelArtSmoothBelow]), where nearest
/// neighbor would drop whole rows and columns.
///
/// Bilinear is [FilterQuality.low] on purpose: it builds no mipmaps, so a shrunk image costs
/// no more texture memory than a nearest-neighbor one (Android's fast-browse crash is texture
/// pressure; see the Impeller note in `CLAUDE.md`).
FilterQuality pixelArtFilterFor(double scale) =>
    scale >= kPixelArtSmoothBelow ? FilterQuality.none : FilterQuality.low;

/// Device pixels per image pixel for an image of [natural] pixels fitted with [fit] into
/// [box] logical pixels, at [dpr] device pixels per logical pixel. 1 when either size is
/// unknown or unbounded.
double pixelArtScale(Size natural, Size box, BoxFit fit, double dpr) {
  if (natural.isEmpty || !box.isFinite || box.isEmpty) return 1;
  final sx = box.width / natural.width, sy = box.height / natural.height;
  final s = switch (fit) {
    BoxFit.cover => math.max(sx, sy),
    BoxFit.fitWidth => sx,
    BoxFit.fitHeight => sy,
    BoxFit.none => 1.0,
    BoxFit.scaleDown => math.min(1.0, math.min(sx, sy)),
    // fill stretches each axis on its own; the more shrunk one decides.
    BoxFit.contain || BoxFit.fill => math.min(sx, sy),
  };
  return s * dpr;
}

/// [pixelArtFilterFor] an image of [natural] pixels laid out under [constraints] the way an
/// unsized [Image] or [RawImage] is: at its own size, shrunk to fit, or at the tight size.
FilterQuality pixelArtFilterForLayout(
    Size natural, BoxConstraints constraints, BoxFit fit, double dpr) {
  if (natural.isEmpty) return FilterQuality.none;
  final box = constraints.constrainSizeAndAttemptToPreserveAspectRatio(natural);
  return pixelArtFilterFor(pixelArtScale(natural, box, fit, dpr));
}

/// A pixel-art image (an artwork, an avatar, a badge icon) that picks its filter from how it
/// is scaled ([pixelArtFilterFor]): enlarged pixel art keeps hard pixels, never the smooth
/// interpolation `CircleAvatar.backgroundImage` and a plain [Image] default to. Until the
/// image's own size is known it draws with nearest neighbor.
///
/// It expands to its box by default; give it a bounded one. With [expand] off it is sized
/// like a plain unsized [Image] (its own size, shrunk to fit loose constraints).
class PixelScaledImage extends StatefulWidget {
  final ImageProvider image;
  final BoxFit fit;
  final Alignment alignment;
  final bool expand;
  final String? semanticLabel;

  /// Drawn in place of an image that failed to load; nothing when null.
  final WidgetBuilder? errorBuilder;

  const PixelScaledImage({
    super.key,
    required this.image,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.expand = true,
    this.semanticLabel,
    this.errorBuilder,
  });

  @override
  State<PixelScaledImage> createState() => _PixelScaledImageState();
}

class _PixelScaledImageState extends State<PixelScaledImage> {
  ImageStream? _stream;
  late final ImageStreamListener _listener =
      ImageStreamListener(_onImage, onError: (_, _) {/* the Image below draws the error */});

  /// The image's own size in pixels; null until its first frame arrives.
  Size? _natural;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(PixelScaledImage old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) {
      _natural = null;
      _resolve();
    }
  }

  void _resolve() {
    final next = widget.image.resolve(createLocalImageConfiguration(context));
    if (next.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = next..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool _) {
    final size = Size(info.image.width.toDouble(), info.image.height.toDouble());
    info.dispose();
    if (!mounted || size == _natural) return;
    setState(() => _natural = size);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      final n = _natural;
      final FilterQuality filter;
      if (n == null) {
        filter = FilterQuality.none;
      } else if (widget.expand) {
        filter = pixelArtFilterFor(pixelArtScale(n, box.biggest, widget.fit, dpr));
      } else {
        filter = pixelArtFilterForLayout(n, box, widget.fit, dpr);
      }
      return Image(
        image: widget.image,
        width: widget.expand && box.hasBoundedWidth ? box.maxWidth : null,
        height: widget.expand && box.hasBoundedHeight ? box.maxHeight : null,
        fit: widget.fit,
        alignment: widget.alignment,
        filterQuality: filter,
        semanticLabel: widget.semanticLabel,
        excludeFromSemantics: widget.semanticLabel == null,
        gaplessPlayback: true,
        errorBuilder: (context, _, _) =>
            widget.errorBuilder?.call(context) ?? const SizedBox.shrink(),
      );
    });
  }
}

/// A circle of [radius] filled with the pixel-art [image] ([PixelScaledImage], cover), over
/// [backgroundColor] while it loads. [fallback] is centered in the circle when the image
/// fails to load.
class PixelCircleImage extends StatelessWidget {
  final ImageProvider image;
  final double radius;
  final Color backgroundColor;
  final Widget? fallback;

  const PixelCircleImage({
    super.key,
    required this.image,
    required this.radius,
    this.backgroundColor = const Color(0xFF2A2D31),
    this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: radius * 2,
      height: radius * 2,
      child: ClipOval(
        child: ColoredBox(
          color: backgroundColor,
          child: PixelScaledImage(
            image: image,
            errorBuilder: fallback == null ? null : (_) => Center(child: fallback),
          ),
        ),
      ),
    );
  }
}
