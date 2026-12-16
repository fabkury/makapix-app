// The History list (ADR 0063): every step the engine still keeps, newest on top, as a bottom
// sheet over the tool rows. A tap on a row jumps there — many undo or redo steps at once —
// and the sheet stays open, so the canvas above is the preview. Runs of the same operation
// on the same frame collapse into one row that a chevron opens.
//
// A row wears the icon of the tool that made its step, where the tool has a tile, and a
// second line that says how the tool was used, where the step has something to say
// (ADR 0069): "Flip" over "Horizontal". The current row is the blue one; its icon is blue too.
//
// The sheet talks to the editor through two callbacks and never to the engine, so it is
// widget-tested without the engine binary.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../tools.dart';
import 'history_detail.dart';
import 'history_l10n.dart';
import 'history_model.dart';

/// Height of a row that is only a name, and of one with a detail line under it. A row's
/// height follows from its data alone, so a history of thousands of steps builds only what is
/// on screen and the sheet can open already scrolled to the current row.
const double kHistoryRowExtent = 44;
const double kHistoryTallRowExtent = 56;

/// The color that marks the current row: its icon, and (dimmer) its background.
const Color kHistoryCurrentColor = Color(0xFF6EA8E0);

// The tile whose icon a step wears, by operation code. A step made by a command with no tile
// (a layer or frame command, Clear, Import) has no icon.
// l10n-ignore-start: engine operation codes and tool names
const Map<String, String> _iconTool = {
  'pencil': 'Pencil',
  'brush': 'Brush',
  'airbrush': 'Airbrush',
  'eraser': 'Eraser',
  'bucket': 'Bucket',
  'gradient': 'Gradient',
  'dodge': 'Dodge',
  'burn': 'Burn',
  'blur': 'Blur',
  'move': 'Move',
  'line': 'Line',
  'curve': 'Curve',
  'rectangle': 'Shape',
  'ellipse': 'Shape',
  'triangle': 'Shape',
  'text': 'Text',
  'emoji': 'Emoji',
  'select': 'SelectShape',
  'paste': 'CopyPaste',
  'cut': 'CopyPaste',
  'outline': 'Outline',
  'hsv': 'HsvShift',
  'brightness_contrast': 'BrightnessContrast',
  'levels': 'Levels',
  'invert': 'Invert',
  'flip': 'Flip',
  'rotate': 'Rotate',
  'scale': 'Resize',
};
// l10n-ignore-end

/// The tile whose icon the step with operation [code] wears, or null when it has none.
ToolDef? historyIconTool(String code) {
  final dsl = _iconTool[code];
  if (dsl == null) return null;
  for (final t in tools) {
    if (t.dsl == dsl) return t;
  }
  return null;
}

/// The sheet's list takes at most this share of the screen height, which leaves the canvas
/// in view above it on a phone.
const double kHistoryMaxHeightFraction = 0.42;

class HistorySheet extends StatefulWidget {
  const HistorySheet({super.key, required this.read, required this.onJump, required this.frameCount});

  /// The engine's timeline as it stands now. Read at open and again after every jump.
  final HistoryList Function() read;

  /// Move the document to [state] (see history_model.dart): 0 is the Start, k is just after
  /// step k-1. The host sends the engine verb through its usual funnel.
  final void Function(int state) onJump;

  /// Frames in the document now; rows name their frame only when there is more than one.
  final int Function() frameCount;

  @override
  State<HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<HistorySheet> {
  late HistoryList _h = widget.read();
  final Set<int> _expanded = {}; // first step index of each opened run
  late final ScrollController _scroll = ScrollController(initialScrollOffset: _offsetOfCurrent());

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<HistoryRow> get _rows => historyRows(_h, _expanded);

  bool _isExpanded(HistoryRow r) => r.run != null && _expanded.contains(r.run!.first);

  // A row with a detail is two lines. A run's header keeps its detail line when the run is
  // open, so a row never changes height under the finger.
  double _extent(HistoryRow r) => r.details.isEmpty ? kHistoryRowExtent : kHistoryTallRowExtent;

  // Open with the current row in view, a row or two of context above it. The viewport clamps
  // an offset past the end by itself.
  double _offsetOfCurrent() {
    final rows = _rows;
    final i = rows.indexWhere((r) => historyRowStatus(r, _h.pos, expanded: _isExpanded(r)) == HistoryRowStatus.current);
    var offset = 0.0;
    for (var k = 0; k < i - 2; k++) {
      offset += _extent(rows[k]);
    }
    return offset;
  }

  void _jump(int state) {
    if (state == _h.pos) return;
    widget.onJump(state);
    setState(() => _h = widget.read());
  }

  void _toggle(HistoryRun run) => setState(() {
        if (!_expanded.remove(run.first)) _expanded.add(run.first);
      });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rows = _rows;
    final showFrames = widget.frameCount() > 1;
    final maxHeight = MediaQuery.sizeOf(context).height * kHistoryMaxHeightFraction;
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(l10n.historyTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        ),
        const Divider(height: 1),
        SizedBox(
          height: math.min(rows.fold(0.0, (sum, r) => sum + _extent(r)), maxHeight),
          child: ListView.builder(
            controller: _scroll,
            itemExtentBuilder: (i, _) => i < rows.length ? _extent(rows[i]) : null,
            itemCount: rows.length,
            itemBuilder: (ctx, i) => _row(ctx, rows[i], showFrames),
          ),
        ),
        if (_h.steps.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(l10n.historyEmpty, style: const TextStyle(fontSize: 12, color: Colors.white54)),
          ),
      ]),
    );
  }

  Widget _row(BuildContext context, HistoryRow row, bool showFrames) {
    final l10n = context.l10n;
    final run = row.run;
    final expanded = _isExpanded(row);
    final status = historyRowStatus(row, _h.pos, expanded: expanded);
    final current = status == HistoryRowStatus.current;
    final fg = status == HistoryRowStatus.undone ? Colors.white38 : Colors.white;
    const dim = TextStyle(fontSize: 12, color: Colors.white54);
    // What follows the name: a run's size, or how far into it the document is.
    String? count;
    if (run != null) {
      final applied = run.appliedAt(_h.pos);
      // No spaces around the slash: with them the longest step names ("Luminosité et
      // contraste") ran a few pixels past a 320 px phone.
      count = current && applied < run.length ? '$applied/${run.length}' : '×${run.length}';
    } else if (row.child) {
      count = '${row.ordinal}';
    }
    final icon = row.isStart ? null : historyIconTool(row.code);
    final detail = historyRowPieces(l10n, row.code, row.details);
    final name = Text.rich(
      TextSpan(children: [
        TextSpan(text: row.isStart ? l10n.historyStart : historyOpName(l10n, row.code)),
        if (count != null) TextSpan(text: '  $count', style: dim),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        color: fg,
        fontWeight: current ? FontWeight.w600 : FontWeight.normal,
        fontStyle: row.isStart ? FontStyle.italic : FontStyle.normal,
      ),
    );
    return Material(
      key: ValueKey('history-row-${row.child ? 'c' : 'r'}-${row.state}'),
      color: current ? kHistoryCurrentColor.withValues(alpha: 0.2) : Colors.transparent,
      child: InkWell(
        onTap: () => _jump(row.state),
        child: Padding(
          padding: EdgeInsets.only(left: row.child ? 28 : 8, right: 4),
          child: Row(children: [
            SizedBox(
              width: 24,
              child: icon == null
                  ? null
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: icon.iconWidget(
                        size: 18,
                        color: current
                            ? kHistoryCurrentColor
                            : (status == HistoryRowStatus.undone ? Colors.white30 : Colors.white70),
                      ),
                    ),
            ),
            Expanded(
              child: detail.isEmpty
                  ? name
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        name,
                        const SizedBox(height: 2),
                        _detailLine(detail, status == HistoryRowStatus.undone),
                      ],
                    ),
            ),
            if (showFrames && row.frame > 0)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(l10n.frameNumber(row.frame), style: dim),
              ),
            if (run != null)
              IconButton(
                tooltip: expanded ? l10n.historyHideSteps : l10n.historyShowSteps,
                visualDensity: VisualDensity.compact,
                icon: Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 20, color: Colors.white70),
                onPressed: () => _toggle(run),
              )
            else
              const SizedBox(width: 12),
          ]),
        ),
      ),
    );
  }

  // The second line of a row: how the step was used, words and color swatches on one line,
  // cut with an ellipsis when it does not fit.
  Widget _detailLine(List<HistoryDetailPiece> pieces, bool undone) {
    final color = undone ? Colors.white30 : Colors.white60;
    return Text.rich(
      TextSpan(children: [
        for (final p in pieces)
          if (p.color != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: p.color,
                  border: Border.all(color: Colors.white38, width: 1),
                ),
              ),
            )
          else
            TextSpan(text: p.text),
      ]),
      key: const ValueKey('history-detail'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: color),
    );
  }
}
