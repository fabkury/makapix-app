import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// The largest thickness the Expand / Contract dialog accepts; a larger entry clamps. Mirrors the
/// engine's `MAX_SELECTION_GROW`.
const int kSelectionGrowMax = 64;

/// The shapes a selection grows or shrinks by, as the engine's DSL tokens, in dialog order.
const List<String> kSelectionGrowShapes = ['Round', 'Square', 'Diamond']; // l10n-ignore: engine tokens

/// What the Expand / Contract dialog returns: how far, and by which shape.
typedef SelectionGrow = ({int thickness, String shape});

/// The Select tool's Expand / Contract dialog (row-1 buttons): a thickness field, the shape, and
/// Cancel for an accidental tap. Opens on [thickness] and [shape], the values used last. Returns
/// null on Cancel; an empty or out-of-range thickness clamps to 1..[kSelectionGrowMax].
Future<SelectionGrow?> showSelectionGrowDialog(
  BuildContext context, {
  required bool expand,
  required int thickness,
  required String shape,
}) {
  return showDialog<SelectionGrow>(
    context: context,
    builder: (_) => _SelectionGrowDialog(expand: expand, thickness: thickness, shape: shape),
  );
}

class _SelectionGrowDialog extends StatefulWidget {
  final bool expand;
  final int thickness;
  final String shape;

  const _SelectionGrowDialog({required this.expand, required this.thickness, required this.shape});

  @override
  State<_SelectionGrowDialog> createState() => _SelectionGrowDialogState();
}

class _SelectionGrowDialogState extends State<_SelectionGrowDialog> {
  late final TextEditingController _ctrl;
  late int _shape;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.thickness.clamp(1, kSelectionGrowMax)}');
    // Pre-selected, so typing replaces the remembered value.
    _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
    final i = kSelectionGrowShapes.indexOf(widget.shape);
    _shape = i < 0 ? 0 : i;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _confirm() {
    final n = (int.tryParse(_ctrl.text.trim()) ?? 1).clamp(1, kSelectionGrowMax);
    Navigator.pop(context, (thickness: n, shape: kSelectionGrowShapes[_shape]));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shapes = [l10n.optRound, l10n.optSquare, l10n.selGrowDiamond];
    return AlertDialog(
      title: Text(widget.expand ? l10n.selGrowExpandTitle : l10n.selGrowContractTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('sel-grow-thickness'),
              controller: _ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
              decoration: InputDecoration(labelText: l10n.selGrowThickness(kSelectionGrowMax)),
              onSubmitted: (_) => _confirm(),
            ),
            const SizedBox(height: 16),
            ToggleButtons(
              isSelected: List.generate(shapes.length, (i) => i == _shape),
              onPressed: (i) => setState(() => _shape = i),
              constraints: const BoxConstraints(minHeight: 34, minWidth: 56),
              borderRadius: BorderRadius.circular(6),
              children: [
                for (final s in shapes)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(s, style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: _confirm, child: Text(widget.expand ? l10n.optExpand : l10n.optContract)),
      ],
    );
  }
}
