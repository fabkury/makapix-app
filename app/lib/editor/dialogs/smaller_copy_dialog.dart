// "Open a smaller copy" (ADR 0093): what File → Open asks when a picture cannot be a drawing at its
// own size, or may need more memory than one can use. The artist picks the size, at the picture's own
// proportions, and how it is shrunk; nothing is ever shrunk without this yes. Memory is only
// estimated (width x height x 4 bytes x frames, an upper bound), so a size past the estimate can be
// tried anyway; past the canvas limit it cannot be picked.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../../engine_ffi.dart' show Engine, ImportShrink;
import '../scale_image_math.dart';
import '../widgets/geared_slider.dart';

/// The size to open a picture at, and how to get there.
class SmallerCopy {
  final int w, h;
  final ImportShrink shrink;
  const SmallerCopy(this.w, this.h, this.shrink);
}

/// Opens the editor's number entry for [name] (1 to [max]) and hands the typed value to [set].
typedef EditNumber = void Function(String name, int value, int max, ValueChanged<int> set);

/// The largest size the dialog offers: the picture's own when a drawing can have it, else the largest
/// of the same proportions within the canvas limits.
ScaleSize smallerCopyMax(int srcW, int srcH) => Engine.canvasAllowed(srcW, srcH)
    ? (w: srcW, h: srcH)
    : largestLocked(srcW, srcH, max: Engine.maxDim, maxArea: Engine.maxArea);

/// The size the dialog opens on: the largest that is sure to fit in [memBudget].
ScaleSize smallerCopyStart(int srcW, int srcH, int frames, int memBudget) {
  final cap = smallerCopyMax(srcW, srcH);
  if (paintedLayersThatFit(cap.w, cap.h, memBudget) >= frames) return cap;
  final area = math.max(1, memBudget * 49 ~/ (4 * 50 * frames));
  return largestLocked(srcW, srcH, max: math.max(cap.w, cap.h), maxArea: math.min(area, cap.w * cap.h));
}

Future<SmallerCopy?> showSmallerCopyDialog(
  BuildContext context, {
  required int srcW,
  required int srcH,
  required int frames,
  required int memBudget,
  required EditNumber editNumber,
  ImportShrink shrink = ImportShrink.smooth,
  SmallerCopy? failed,
}) =>
    showDialog<SmallerCopy>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SmallerCopyDialog(
          srcW: srcW,
          srcH: srcH,
          frames: frames,
          memBudget: memBudget,
          editNumber: editNumber,
          shrink: shrink,
          failed: failed),
    );

class _SmallerCopyDialog extends StatefulWidget {
  final int srcW, srcH, frames, memBudget;
  final EditNumber editNumber;
  final ImportShrink shrink;

  /// The size that was tried last and ran out of memory, if any.
  final SmallerCopy? failed;
  const _SmallerCopyDialog({
    required this.srcW,
    required this.srcH,
    required this.frames,
    required this.memBudget,
    required this.editNumber,
    required this.shrink,
    required this.failed,
  });

  @override
  State<_SmallerCopyDialog> createState() => _SmallerCopyDialogState();
}

class _SmallerCopyDialogState extends State<_SmallerCopyDialog> {
  late final ScaleSize _cap = smallerCopyMax(widget.srcW, widget.srcH);
  late ScaleSize _size = smallerCopyStart(widget.srcW, widget.srcH, widget.frames, widget.memBudget);
  late ImportShrink _shrink = widget.shrink;

  // The geared slider feeds fractions back from the value it is given, so the side being dragged
  // keeps its own.
  late double _w = _size.w.toDouble(), _h = _size.h.toDouble();

  void _set({double? w, double? h}) => setState(() {
        final max = math.max(_cap.w, _cap.h);
        final r = w != null
            ? scaleLockedFromWidth(w.round(), widget.srcW, widget.srcH, min: 1, max: max)
            : scaleLockedFromHeight(h!.round(), widget.srcW, widget.srcH, min: 1, max: max);
        _size = r.w > _cap.w || r.h > _cap.h ? _cap : r;
        _w = w != null && w.round() == _size.w ? w : _size.w.toDouble();
        _h = h != null && h.round() == _size.h ? h : _size.h.toDouble();
      });

  Widget _side(String letter, String name, double value, int max, ValueChanged<double> set) => Row(children: [
        SizedBox(width: 20, child: Text(letter)),
        Expanded(
          // A picture one pixel across has nothing to slide.
          child: max <= 1
              ? const SizedBox.shrink()
              : GearedSlider(value: value, min: 1, max: max.toDouble(), onChanged: set),
        ),
        InkWell(
          onTap: () => widget.editNumber(name, value.round(), max, (v) => set(v.toDouble())),
          borderRadius: BorderRadius.circular(4),
          child: Container(
            width: 40,
            padding: const EdgeInsets.symmetric(vertical: 6),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${value.round()}',
                  style: const TextStyle(decoration: TextDecoration.underline, decorationColor: Colors.white38)),
            ),
          ),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final failed = widget.failed;
    final fits = paintedLayersThatFit(_size.w, _size.h, widget.memBudget) >= widget.frames;
    const mb = 1024 * 1024;
    final need = (_size.w * _size.h * 4 * widget.frames / mb).ceil();
    return AlertDialog(
      title: Text(l10n.smallerCopyTitle),
      // Scrolls: taller than a small phone allows.
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (failed != null)
            Text(l10n.smallerCopyFailed(failed.w, failed.h), style: const TextStyle(color: Colors.amber))
          else if (!Engine.canvasAllowed(widget.srcW, widget.srcH))
            Text(l10n.smallerCopyTooLarge(widget.srcW, widget.srcH))
          else
            Text(l10n.smallerCopyMemory(widget.srcW, widget.srcH, widget.frames)),
          const SizedBox(height: 12),
          _side(l10n.canvasWidthLetter, l10n.canvasWidth, _w, _cap.w, (v) => _set(w: v)),
          _side(l10n.canvasHeightLetter, l10n.canvasHeight, _h, _cap.h, (v) => _set(h: v)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final (how, label) in [
              (ImportShrink.smooth, l10n.smallerCopySmooth),
              (ImportShrink.sharp, l10n.smallerCopySharp),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _shrink == how,
                onSelected: (_) => setState(() => _shrink = how),
              ),
          ]),
          const SizedBox(height: 4),
          Text(_shrink == ImportShrink.smooth ? l10n.smallerCopySmoothHint : l10n.smallerCopySharpHint,
              style: const TextStyle(fontSize: 12, color: Colors.white70)),
          const SizedBox(height: 10),
          Text(l10n.smallerCopyEstimate(need, widget.memBudget ~/ mb),
              style: TextStyle(fontSize: 12, color: fits ? Colors.white70 : Colors.amber)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, SmallerCopy(_size.w, _size.h, _shrink)),
          child: Text(fits ? l10n.smallerCopyOpen : l10n.smallerCopyTry),
        ),
      ],
    );
  }
}
