// Where layer copies land in each target frame's stack: on top, or underneath everything. Asked
// before every copy of layers to other frames (the layer sheet's "Copy to other frames" and the
// Frames page's "Copy active layer to frames"); the Layers page's copy dialog carries the same
// two answers as its own buttons. One tap on an answer is the go-ahead, there is no OK step.

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// The DSL token for a placement: the trailing argument of `CopyLayerToFrames` and
/// `CopyLayersToFrames`.
String copyPlacementArg({required bool bottom}) => bottom ? 'bottom' : 'top'; // l10n-ignore: engine tokens

/// The two answers, the top one above the bottom one, each as wide as the dialog (side by side,
/// "Au sommet" was cut off on a 320 px phone). [onPick] gets `true` for the bottom of the stack.
class CopyPlacementButtons extends StatelessWidget {
  const CopyPlacementButtons({super.key, required this.onPick});

  /// `null` disables both buttons.
  final ValueChanged<bool>? onPick;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, String label, bool bottom) => FilledButton.tonalIcon(
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
          onPressed: onPick == null ? null : () => onPick!(bottom),
          icon: Icon(icon, size: 18),
          label: Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      btn(Icons.vertical_align_top, context.l10n.copyPlacementTop, false),
      const SizedBox(height: 8),
      btn(Icons.vertical_align_bottom, context.l10n.copyPlacementBottom, true),
    ]);
  }
}

/// Asks where the copies go for a copy into [frameCount] frames. Resolves to `true` for the
/// bottom of each stack, `false` for the top, `null` when dismissed.
Future<bool?> showCopyPlacementDialog(BuildContext context, {required int frameCount}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(ctx.l10n.copyPlacementTitle(frameCount)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(ctx.l10n.copyPlacementPrompt),
        const SizedBox(height: 12),
        CopyPlacementButtons(onPick: (bottom) => Navigator.pop(ctx, bottom)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
      ],
    ),
  );
}
