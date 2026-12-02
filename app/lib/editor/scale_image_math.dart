// Size arithmetic of the Scale image dialog (☰ → Canvas → Scale image…, ADR 0052). Pure Dart so
// it is tested without the engine.

/// A target size in canvas pixels.
typedef ScaleSize = ({int w, int h});

/// The size that keeps `srcW`:`srcH` when the artist sets the width to [w]. The partner side is
/// rounded to the nearest pixel; when it would leave `min..max`, it is clamped and the width is
/// re-derived from it, so the pair never drifts off the aspect ratio at the limits.
ScaleSize scaleLockedFromWidth(int w, int srcW, int srcH, {required int min, required int max}) {
  var nw = w.clamp(min, max);
  final ideal = (nw * srcH / srcW).round();
  final nh = ideal.clamp(min, max);
  if (nh != ideal) nw = (nh * srcW / srcH).round().clamp(min, max);
  return (w: nw, h: nh);
}

/// [scaleLockedFromWidth] with the height as the side the artist set.
ScaleSize scaleLockedFromHeight(int h, int srcW, int srcH, {required int min, required int max}) {
  final r = scaleLockedFromWidth(h, srcH, srcW, min: min, max: max);
  return (w: r.h, h: r.w);
}

/// The source size times `num/den`, or null when that is not a whole number of pixels on both
/// sides or leaves `min..max`: a preset only exists when it is exact.
ScaleSize? scalePreset(int srcW, int srcH, int num, int den, {required int min, required int max}) {
  if ((srcW * num) % den != 0 || (srcH * num) % den != 0) return null;
  final w = srcW * num ~/ den, h = srcH * num ~/ den;
  if (w < min || h < min || w > max || h > max) return null;
  return (w: w, h: h);
}
