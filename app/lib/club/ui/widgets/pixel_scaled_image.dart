import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The filter for pixel art drawn at [scale] device pixels per image pixel: nearest neighbor
/// at its own size or larger, smoothing only when it is drawn smaller than its file (where
/// nearest neighbor would drop pixels).
FilterQuality pixelArtFilterFor(double scale) =>
    scale >= 1 ? FilterQuality.none : FilterQuality.medium;

/// A pixel-art image (an avatar, a badge icon) that fills its box with [fit] and picks its
/// filter from how it is scaled ([pixelArtFilterFor]): enlarged pixel art keeps hard pixels,
/// never the smooth interpolation `CircleAvatar.backgroundImage` and a plain [Image] default
/// to. Until the image's own size is known it draws with nearest neighbor.
///
/// Give it a bounded box (it expands to it).
class PixelScaledImage extends StatefulWidget {
  final ImageProvider image;
  final BoxFit fit;
  final String? semanticLabel;

  /// Drawn in place of an image that failed to load; nothing when null.
  final WidgetBuilder? errorBuilder;

  const PixelScaledImage({
    super.key,
    required this.image,
    this.fit = BoxFit.cover,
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
      return Image(
        image: widget.image,
        width: box.hasBoundedWidth ? box.maxWidth : null,
        height: box.hasBoundedHeight ? box.maxHeight : null,
        fit: widget.fit,
        filterQuality: pixelArtFilterFor(_scale(box.biggest, dpr)),
        semanticLabel: widget.semanticLabel,
        excludeFromSemantics: widget.semanticLabel == null,
        gaplessPlayback: true,
        errorBuilder: (context, _, _) =>
            widget.errorBuilder?.call(context) ?? const SizedBox.shrink(),
      );
    });
  }

  /// Device pixels per image pixel for the image fitted into [box]; 1 while unknown.
  double _scale(Size box, double dpr) {
    final n = _natural;
    if (n == null || n.isEmpty || !box.isFinite || box.isEmpty) return 1;
    final sx = box.width / n.width, sy = box.height / n.height;
    final s = switch (widget.fit) {
      BoxFit.cover => math.max(sx, sy),
      BoxFit.fill => math.min(sx, sy),
      _ => math.min(sx, sy),
    };
    return s * dpr;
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
