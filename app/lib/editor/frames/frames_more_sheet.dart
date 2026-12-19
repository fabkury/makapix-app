// The Frames page's "More" sheet (ADR 0031): every batch operation that is not on the action
// bar (Set duration included, since 2026-09-14), grouped Structure · Timing · Transform ·
// Layers, each row popping its [FramesOp]. Two
// fixed 20 px slots under Transform carry the unobtrusive notes (the undo-memory estimate, the
// non-square rotate note) so the sheet never reflows. `dslForOp` is the pure mapping from an op
// to the verb line, tested without widgets.

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';

import '../dialogs/copy_placement_dialog.dart';
import 'frame_model.dart';
import 'frame_output.dart';
import 'frame_set.dart';

/// Above this retained payload, the Transform section shows the memory note (warn-only).
const int kRetainedWarnBytes = 64 << 20;

sealed class FramesOp {
  const FramesOp();
}

class RepeatAfterOp extends FramesOp {
  const RepeatAfterOp();
}

class InsertBlankOp extends FramesOp {
  const InsertBlankOp({required this.before});
  final bool before;
}

class ReverseOp extends FramesOp {
  const ReverseOp();
}

/// Opens the "Shift by N…" dialog on the page.
class ShiftByOp extends FramesOp {
  const ShiftByOp();
}

/// Opens the duration dialog on the page (one value or an fps preset for the whole set).
class SetDurationOp extends FramesOp {
  const SetDurationOp();
}

/// `permille == null` opens the free-factor dialog.
class ScaleOp extends FramesOp {
  const ScaleOp(this.permille);
  final int? permille;
}

class FlipOp extends FramesOp {
  const FlipOp({required this.horizontal});
  final bool horizontal;
}

class RotateOp extends FramesOp {
  const RotateOp(this.quarters);
  final int quarters;
}

class InvertOp extends FramesOp {
  const InvertOp();
}

class CopyLayerOp extends FramesOp {
  const CopyLayerOp();
}

/// Every layer of each member into one that looks the same; hidden layers discarded (ADR 0038).
class FlattenOp extends FramesOp {
  const FlattenOp();
}

/// The visible layers of each member into one; hidden layers stay (ADR 0038).
class MergeVisibleOp extends FramesOp {
  const MergeVisibleOp();
}

class RemoveLayerNamedOp extends FramesOp {
  const RemoveLayerNamedOp();
}

class SetLayersVisibleOp extends FramesOp {
  const SetLayersVisibleOp({required this.visible});
  final bool visible;
}

/// Hide the members, or show them again (ADR 0082): a hidden frame stays in the roll and is
/// left out of the animation.
class SetHiddenOp extends FramesOp {
  const SetHiddenOp({required this.hidden});
  final bool hidden;
}

class SetLayersLockedOp extends FramesOp {
  const SetLayersLockedOp({required this.locked});
  final bool locked;
}

/// Save or export the members (ADR 0098). Not a verb: the editor makes the output from a copy of
/// the drawing, and the roll is left as it is.
class OutputOp extends FramesOp {
  const OutputOp(this.kind);
  final FramesOutput kind;
}

/// The verb line for [op] over [indices]. Ops that need more input take it as named args: the
/// layer name for the by-name ops, the (already clamped) delta for ShiftBy, the per-mille for
/// Scale, the milliseconds for SetDuration, the stack placement ([bottom]) for CopyLayer.
String dslForOp(FramesOp op, List<int> indices, {String? layerName, int? delta, int? permille, double? ms, bool bottom = false}) {
  final name = sanitizeLayerName(layerName ?? '');
  return switch (op) {
    RepeatAfterOp() => frameSetDsl('RepeatFramesAfter', indices),
    InsertBlankOp(:final before) => frameSetDsl('InsertBlankFrames', indices, [before ? 'before' : 'after']),
    ReverseOp() => frameSetDsl('ReverseFrames', indices),
    SetHiddenOp(:final hidden) => frameSetDsl('SetFramesHidden', indices, [hidden ? '1' : '0']),
    ShiftByOp() => frameSetDsl('ShiftFrames', indices, ['${delta ?? 0}']),
    SetDurationOp() => frameSetDsl('SetFrameDurations', indices, [(ms ?? 100).toStringAsFixed(2)]),
    ScaleOp(permille: final p) => frameSetDsl('ScaleFrameDurations', indices, ['${permille ?? p ?? 1000}']),
    FlipOp(:final horizontal) => frameSetDsl(horizontal ? 'FlipFramesH' : 'FlipFramesV', indices),
    RotateOp(:final quarters) => frameSetDsl('RotateFrames', indices, ['$quarters']),
    InvertOp() => frameSetDsl('InvertFrames', indices),
    CopyLayerOp() => frameSetDsl('CopyLayerToFrames', indices, [copyPlacementArg(bottom: bottom)]),
    FlattenOp() => frameSetDsl('FlattenFrames', indices),
    MergeVisibleOp() => frameSetDsl('MergeVisible', indices),
    RemoveLayerNamedOp() => frameSetDsl('RemoveLayersNamed', indices, [name]),
    SetLayersVisibleOp(:final visible) => frameSetDsl('SetLayersVisibleNamed', indices, [visible ? '1' : '0', name]),
    SetLayersLockedOp(:final locked) => frameSetDsl('SetLayersLockedNamed', indices, [locked ? '1' : '0', name]),
    OutputOp() => '', // runs no verb
  };
}

/// Whether [op] rewrites pixels (its thumbnails must regenerate afterwards).
bool opChangesContent(FramesOp op) => switch (op) {
      FlipOp() || RotateOp() || InvertOp() || CopyLayerOp() || RemoveLayerNamedOp() || SetLayersVisibleOp() => true,
      // The look is unchanged, but the frame's content hash is not: its thumbnail re-keys.
      FlattenOp() || MergeVisibleOp() => true,
      _ => false,
    };

/// Whether [op] needs a layer name from the picker.
bool opNeedsLayerName(FramesOp op) => switch (op) {
      RemoveLayerNamedOp() || SetLayersVisibleOp() || SetLayersLockedOp() => true,
      _ => false,
    };

String _mb(int bytes) => (bytes / (1024 * 1024)).round().toString();

Future<FramesOp?> showFramesMoreSheet(
  BuildContext context, {
  required int selectedCount,
  required bool canvasSquare,
  required int retainedBytes,
  required bool anyTargetAtLayerCap,
  required bool hasLayerNames,
  required bool canFlatten,
  required bool canMergeVisible,
  required bool anyShown,
  required bool anyHidden,
  required bool hidesEveryFrame,
}) {
  final n = selectedCount;
  return showAppSheet<FramesOp>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: const Color(0xFF1A1C1F),
    builder: (ctx) {
      void pick(FramesOp op) => Navigator.pop(ctx, op);
      final l = ctx.l10n;
      final maxH = MediaQuery.sizeOf(ctx).height * 0.85;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ListTile(dense: true, title: Text(l.framesSelectedCount(n), style: const TextStyle(fontWeight: FontWeight.bold))),
              const Divider(height: 1),
              _section(l.sectionStructure),
              _row(Icons.repeat, l.framesRepeatAfter, l.framesRepeatAfterSub, () => pick(const RepeatAfterOp())),
              _row(Icons.add_box_outlined, l.framesInsertBefore, null, () => pick(const InsertBlankOp(before: true))),
              _row(Icons.add_box_outlined, l.framesInsertAfter, null, () => pick(const InsertBlankOp(before: false))),
              _row(Icons.swap_horiz, l.batchReverse, n < 2 ? l.framesNeedTwo : null, n < 2 ? null : () => pick(const ReverseOp())),
              _row(Icons.moving, l.framesShiftByN, null, () => pick(const ShiftByOp())),
              _section(l.sectionTiming),
              _row(Icons.timer_outlined, l.framesSetDuration, l.framesSetDurationSub, () => pick(const SetDurationOp())),
              _chips([
                ('× ${fmtFixed(0.5, 1)}', () => pick(const ScaleOp(500))),
                ('× 2', () => pick(const ScaleOp(2000))),
                ('× …', () => pick(const ScaleOp(null))),
              ]),
              // Hidden frames (ADR 0082). Hiding every frame that plays is refused by the engine;
              // the row says so here instead of sending a verb that cannot work.
              _row(
                  Icons.visibility_off,
                  l.framesHide,
                  !anyShown ? l.framesAllHidden : (hidesEveryFrame ? l.refuseHideAllFrames : l.framesHideSub),
                  anyShown && !hidesEveryFrame ? () => pick(const SetHiddenOp(hidden: true)) : null),
              _row(Icons.visibility, l.framesShow, anyHidden ? null : l.framesNoneHidden,
                  anyHidden ? () => pick(const SetHiddenOp(hidden: false)) : null),
              _section(l.sectionTransform),
              _slot(
                retainedBytes > kRetainedWarnBytes
                    ? (Icons.warning_amber_rounded, l.batchUndoHolds(_mb(retainedBytes)), Colors.amber)
                    : null,
              ),
              _slot(canvasSquare ? null : (Icons.info_outline, l.batchNotSquare, Colors.white54)),
              _chips([
                (l.opFlipH, () => pick(const FlipOp(horizontal: true))),
                (l.opFlipV, () => pick(const FlipOp(horizontal: false))),
                (l.opRotate90, () => pick(const RotateOp(1))),
                ('180°', () => pick(const RotateOp(2))),
                ('270°', () => pick(const RotateOp(3))),
                (l.toolInvert, () => pick(const InvertOp())),
              ]),
              _section(l.sectionLayers),
              _row(Icons.layers, l.framesCopyActiveLayer, anyTargetAtLayerCap ? l.framesAtLayerCap(kMaxLayers) : null,
                  anyTargetAtLayerCap ? null : () => pick(const CopyLayerOp())),
              _row(Icons.call_merge, l.framesMergeVisible, canMergeVisible ? l.framesMergeVisibleSub : l.framesNothingToMerge,
                  canMergeVisible ? () => pick(const MergeVisibleOp()) : null),
              _row(Icons.compress, l.framesFlatten, canFlatten ? l.framesFlattenSub : l.framesNothingToMerge,
                  canFlatten ? () => pick(const FlattenOp()) : null),
              _row(Icons.layers_clear, l.framesRemoveLayerNamed, hasLayerNames ? null : l.framesNoLayers, hasLayerNames ? () => pick(const RemoveLayerNamedOp()) : null),
              _row(Icons.visibility, l.framesShowLayerNamed, null, hasLayerNames ? () => pick(const SetLayersVisibleOp(visible: true)) : null),
              _row(Icons.visibility_off, l.framesHideLayerNamed, null, hasLayerNames ? () => pick(const SetLayersVisibleOp(visible: false)) : null),
              _row(Icons.lock, l.framesLockLayerNamed, null, hasLayerNames ? () => pick(const SetLayersLockedOp(locked: true)) : null),
              _row(Icons.lock_open, l.framesUnlockLayerNamed, null, hasLayerNames ? () => pick(const SetLayersLockedOp(locked: false)) : null),
              // Outputs of the selection (ADR 0098). The two layered ones keep hidden frames; the
              // exports leave them out, so a selection of hidden frames only has nothing to export.
              _section(l.sectionSaveExport),
              _row(Icons.save, l.framesSaveAsMkpx, l.framesSaveAsMkpxSub, () => pick(const OutputOp(FramesOutput.mkpxFile))),
              _row(Icons.collections_bookmark_outlined, l.framesNewDrawing, null,
                  () => pick(const OutputOp(FramesOutput.newDrawing))),
              _row(Icons.gif_box_outlined, l.framesExportAs('GIF'), anyShown ? null : l.framesExportHiddenOnly, // l10n-ignore: format name
                  anyShown ? () => pick(const OutputOp(FramesOutput.gif)) : null),
              _row(Icons.animation, l.framesExportAs('WebP'), anyShown ? null : l.framesExportHiddenOnly, // l10n-ignore: format name
                  anyShown ? () => pick(const OutputOp(FramesOutput.webp)) : null),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      );
    },
  );
}

Widget _section(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
      child: Text(label.toUpperCase(), style: const TextStyle(fontSize: 11, letterSpacing: 1.2, color: Colors.white54)),
    );

Widget _row(IconData icon, String label, String? subtitle, VoidCallback? onTap) => ListTile(
      dense: true,
      enabled: onTap != null,
      leading: Icon(icon, size: 20),
      title: Text(label),
      subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(fontSize: 11)),
      onTap: onTap,
    );

Widget _chips(List<(String, VoidCallback)> items) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Wrap(spacing: 6, runSpacing: 4, children: [
        for (final (label, onTap) in items) ActionChip(label: Text(label), onPressed: onTap),
      ]),
    );

/// A fixed two-line note slot: text and color change, the height never does (no reflow). Two
/// lines because one cut the "not square" note off on a phone, in English too.
Widget _slot((IconData, String, Color)? note) => SizedBox(
      height: 30,
      child: note == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Icon(note.$1, size: 14, color: note.$3),
                const SizedBox(width: 6),
                Expanded(child: Text(note.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, height: 1.25, color: note.$3))),
              ]),
            ),
    );
