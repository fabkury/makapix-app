// One tile of the contact sheet (ADR 0031): the thumbnail on the checker, the 1-based number,
// the duration badge, the active-frame border in the strip's blue, and the amber selection
// (wash + border + check). Stateless and lean — a roll can hold 1024 of these — so no Material
// ink, no Tooltip, a RawImage rather than Image. Every gesture lives on the grid.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../widgets/painters.dart';

/// The label strip under the thumbnail, in unscaled logical pixels.
const double kFrameTileLabelBand = 18;

/// The active-frame marker: the film roll's blue, so "active" reads the same on both.
const Color kFramesAccent = Color(0xFF4080C0);

/// The preview's playhead marker: the film strip's Follow orange.
const Color kFramesPlayhead = Color(0xFFE08A3C);

/// The selection color (wash, border, check, rubber-band): amber, never the active blue, so a
/// selected tile and the active tile stay distinguishable at a glance.
const Color kFramesSelect = Color(0xFFFFC107);
const Color _kTileBg = Color(0xFF101214);
const Color _kThumbBg = Color(0xFF3A3D42);
const Color _kSelectedWash = Color(0x48FFC107);
const Color _kBlockedWash = Color(0xC0101214);

class FrameTile extends StatelessWidget {
  const FrameTile({
    super.key,
    required this.image,
    required this.aspect,
    required this.number,
    required this.durationMs,
    required this.active,
    required this.selected,
    required this.scale,
    this.blocked = false,
    this.hidden = false,
    this.playhead = false,
  });

  final ui.Image? image;

  /// Artwork width / height (the placeholder's shape while the thumb is pending).
  final double aspect;
  final int number;
  final double durationMs;
  final bool active;
  final bool selected;
  final double scale;

  /// A frame that cannot be chosen (the page that picks the frames a layer is copied to):
  /// drawn under a dark wash.
  final bool blocked;

  /// A hidden frame (ADR 0082): left out of the animation. Dimmed, with the crossed eye a
  /// hidden layer wears, in the corner the selection check does not use.
  final bool hidden;

  /// The frame the page's preview is showing (2026-12-08): an orange border, over the active
  /// blue and the selection amber, since it is where the eye is while the preview runs.
  final bool playhead;

  @override
  Widget build(BuildContext context) {
    final img = image;
    final imgAspect = img != null && img.height > 0 ? img.width / img.height : aspect;
    final thumb = img != null
        ? CustomPaint(
            painter: const CheckerPainter(),
            child: RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.none),
          )
        : const ColoredBox(color: _kThumbBg);
    // Active wins the border (it is the drawing target); a selected active tile still shows
    // the amber wash and check.
    final border = playhead ? kFramesPlayhead : (active ? kFramesAccent : (selected ? kFramesSelect : Colors.black26));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _kTileBg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: border, width: active || selected || playhead ? 2 : 1),
      ),
      child: Column(children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            Padding(
              padding: const EdgeInsets.all(2),
              child: Center(child: AspectRatio(aspectRatio: imgAspect, child: thumb)),
            ),
            if (hidden && !blocked) const CustomPaint(painter: HiddenFrameWash()),
            if (blocked) const ColoredBox(color: _kBlockedWash),
            if (hidden)
              Positioned(
                right: 4,
                top: 4,
                child: Icon(
                  Icons.visibility_off,
                  size: 16 * scale,
                  color: Colors.white70,
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 3)],
                ),
              ),
            if (selected) ...[
              const ColoredBox(color: _kSelectedWash),
              Positioned(
                left: 4,
                top: 4,
                child: Icon(
                  Icons.check_circle,
                  size: 18 * scale,
                  color: kFramesSelect,
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 3)],
                ),
              ),
            ],
          ]),
        ),
        SizedBox(
          height: kFrameTileLabelBand * scale,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            // The band's height is part of the grid's geometry, so a large system font shrinks the
            // captions to fit it rather than cut them.
            child: Row(children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('$number',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 10 * scale, color: blocked || hidden ? Colors.white38 : (active ? Colors.white : Colors.white70), fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text('${durationMs.toStringAsFixed(durationMs == durationMs.roundToDouble() ? 0 : 1)} ms', // l10n-ignore: unit
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: 9 * scale, color: Colors.white54)),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
