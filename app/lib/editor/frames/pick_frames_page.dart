// The frame picker of an import (ADR 0098): every frame of the file or drawing that is being
// imported, as the Frames page's grid, where the artist picks the frames that come in. Shown for
// any source with more than one frame.
//
// Same tiles and gestures as the Frames page (tap toggles, a sideways slide sweeps, pinch
// resizes, mouse rubber-band, Shift-range), and nothing that page does to frames: the source is
// not the open drawing, so there is no active frame, no tile menu, no verbs.
//
// The page opens with every frame selected except the source's hidden frames, which carry their
// mark and can be added. Next pops the chosen indices; Back pops nothing.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';

import '../keyboard/chords.dart';
import 'frame_grid.dart';
import 'frame_grid_geometry.dart';
import 'frame_model.dart';
import 'frame_output.dart';
import 'frame_selection.dart';
import 'frame_set.dart';

const Color _kPageBg = Color(0xFF15171A);
const int _kThumbsPerFrame = 4;

class PickFramesPage extends StatefulWidget {
  const PickFramesPage({
    super.key,
    required this.frames,
    required this.width,
    required this.height,
    required this.makeThumb,
    this.retry,
    this.columns = kFramesDefaultColumns,
    this.onColumnsChanged,
  });

  /// The source's frames in order; a frame's `id` is its index.
  final List<FrameInfo> frames;
  final int width, height;

  /// A picture of frame `index` for its tile, which the page then owns and disposes, or `null`
  /// when there is none (yet).
  final Future<ui.Image?> Function(int index) makeThumb;

  /// Fires when [makeThumb] may have pictures it did not have before.
  final Listenable? retry;
  final int columns;
  final ValueChanged<int>? onColumnsChanged;

  @override
  State<PickFramesPage> createState() => _PickFramesPageState();
}

class _PickFramesPageState extends State<PickFramesPage> {
  late final List<int> _ids = [for (var i = 0; i < widget.frames.length; i++) i];
  late final Map<int, int> _indexOf = {for (final i in _ids) i: i};

  late FrameSelection _sel = FrameSelection(
    ids: defaultImportFrames([for (final f in widget.frames) f.hidden]).toSet(),
  );
  late int _columns = widget.columns.clamp(kFramesMinColumns, kFramesMaxColumns);

  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode(debugLabel: 'PickFramesPage', skipTraversal: true); // l10n-ignore: debug label

  final Map<int, ui.Image> _thumbs = {};
  final Set<int> _thumbInFlight = {};
  final Set<int> _thumbFailed = {};
  final List<int> _thumbQueue = [];
  bool _pumpBooked = false;

  bool _sweepSelects = true;
  FrameSelection? _sweepBase;
  FrameSelection? _bandBase;

  @override
  void initState() {
    super.initState();
    widget.retry?.addListener(_onRetry);
  }

  @override
  void dispose() {
    widget.retry?.removeListener(_onRetry);
    for (final img in _thumbs.values) {
      img.dispose();
    }
    _thumbs.clear();
    _thumbQueue.clear();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onRetry() {
    if (!mounted || _thumbFailed.isEmpty) return;
    setState(_thumbFailed.clear);
  }

  // ---- selection ----

  List<int> get _indices => _sel.toIndices(_indexOf);

  void _setSel(FrameSelection s) => setState(() => _sel = s);

  void _setColumns(int c) {
    final next = c.clamp(kFramesMinColumns, kFramesMaxColumns);
    if (next == _columns) return;
    setState(() => _columns = next);
    widget.onColumnsChanged?.call(next);
  }

  void _next() {
    final picked = _indices;
    if (picked.isEmpty) return;
    Navigator.pop<List<int>>(context, picked);
  }

  // ---- thumbnails ----

  double get _scale => isTabletish(context) ? 1.2 : 1.0;

  void _requestThumb(int id, int index) {
    if (_thumbs.containsKey(id) || _thumbInFlight.contains(id) || _thumbFailed.contains(id)) return;
    if (_thumbQueue.contains(id)) return;
    _thumbQueue.add(id);
    if (!_pumpBooked) {
      _pumpBooked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _pumpThumbs());
    }
  }

  Future<void> _pumpThumbs() async {
    _pumpBooked = false;
    if (!mounted) return;
    var n = 0;
    while (_thumbQueue.isNotEmpty && n < _kThumbsPerFrame) {
      final id = _thumbQueue.removeLast(); // most recently built = on screen now
      if (_thumbs.containsKey(id) || _thumbInFlight.contains(id)) continue;
      _thumbInFlight.add(id);
      n++;
      ui.Image? img;
      try {
        img = await widget.makeThumb(id);
      } catch (_) {
        img = null;
      }
      _thumbInFlight.remove(id);
      if (!mounted) {
        img?.dispose();
        return;
      }
      if (img == null) {
        _thumbFailed.add(id);
      } else {
        _thumbs[id] = img;
      }
    }
    if (!mounted) return;
    setState(() {});
    if (_thumbQueue.isNotEmpty && !_pumpBooked) {
      _pumpBooked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _pumpThumbs());
    }
  }

  // ---- keyboard ----

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final chord = Chord.fromEvent(event);
    if (chord == null) return KeyEventResult.ignored;
    final repeat = event is KeyRepeatEvent;
    if (chord == const Chord(LogicalKeyboardKey.keyA, primary: true)) {
      if (!repeat) _setSel(_sel.selectAll(_ids));
      return KeyEventResult.handled;
    }
    if (chord == const Chord(LogicalKeyboardKey.enter)) {
      if (!repeat) _next();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---- build ----

  Widget _statusLine() {
    final n = _sel.length;
    final text =
        n == 0 ? context.l10n.importPickIdleHint : context.l10n.batchSelSummary(n, formatFrameSetHuman(_indices));
    // Two lines, fixed height, as on the Frames page: the text changing never moves the grid.
    return SizedBox(
      height: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(text,
              key: const ValueKey('pick-frames-status'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, height: 1.25, color: n == 0 ? Colors.white38 : Colors.white70)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kPageBg,
      appBar: AppBar(
        backgroundColor: _kPageBg,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(context.l10n.importPickFramesTitle),
        ),
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('pick-frames-select'),
            tooltip: context.l10n.optSelect,
            icon: const Icon(Icons.checklist),
            onSelected: (v) {
              switch (v) {
                case 'all':
                  _setSel(_sel.selectAll(_ids));
                case 'none':
                  _setSel(_sel.cleared());
                case 'invert':
                  _setSel(_sel.invert(_ids));
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(value: 'all', child: Text(ctx.l10n.selectAll)),
              PopupMenuItem(value: 'none', child: Text(ctx.l10n.selectNone)),
              PopupMenuItem(value: 'invert', child: Text(ctx.l10n.selectInvert)),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) {
            if (!_focus.hasFocus && (ModalRoute.of(context)?.isCurrent ?? true)) _focus.requestFocus();
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: Column(children: [
              Expanded(
                child: FrameGrid(
                  frames: widget.frames,
                  selection: _sel,
                  activeIndex: -1, // the source is not the open drawing: no frame of it is active
                  columns: _columns,
                  thumbAspect: widget.height > 0 ? widget.width / widget.height : 1,
                  scale: _scale,
                  controller: _scroll,
                  thumbFor: (id) => _thumbs[id],
                  requestThumb: _requestThumb,
                  onTap: (id, {required range}) => _setSel(range ? _sel.rangeTo(id, _ids) : _sel.toggle(id)),
                  onSweepStart: (id) {
                    _sweepBase = _sel;
                    _sweepSelects = !_sel.contains(id);
                    _setSel(_sweepSelects ? _sel.addAll([id], anchor: id) : _sel.removeAll([id], anchor: id));
                  },
                  onSweepAdd: (ids) => _setSel(_sweepSelects ? _sel.addAll(ids) : _sel.removeAll(ids)),
                  onSweepCancel: () {
                    final base = _sweepBase;
                    _sweepBase = null;
                    if (base != null) _setSel(base);
                  },
                  // The grid reports a quick second tap on one tile as a Go-to. Here it is simply
                  // a second tap: the tile flips back.
                  onGoTo: (index) => _setSel(_sel.toggle(_ids[index])),
                  onTileMenu: (_) {},
                  onBand: (ids, {required additive, required done}) {
                    _bandBase ??= _sel;
                    final base = additive ? _bandBase! : FrameSelection.empty;
                    _setSel(base.addAll(ids));
                    if (done) _bandBase = null;
                  },
                  onColumnsChanged: _setColumns,
                ),
              ),
              _statusLine(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('pick-frames-next'),
                        onPressed: _sel.isEmpty ? null : _next,
                        child: Text(context.l10n.commonNext),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
