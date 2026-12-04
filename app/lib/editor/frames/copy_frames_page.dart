// The page behind "Choose…" in the layer sheet's "Copy to other frames" section: every frame
// of the animation as the Frames page's grid, where the artist picks the frames that get a
// copy of one layer. Same tiles and gestures as the Frames page (tap toggles, a sideways slide
// sweeps, pinch resizes, mouse rubber-band, Shift-range), minus everything that page does to
// frames: no tile menu, no Go-to, no verbs.
//
// Two kinds of frame cannot be chosen and are drawn under a dark wash: the frame the layer is
// in (it keeps the active marker), and any frame already at the layer cap, so the strict
// `CopyLayerToFrames` (which refuses the whole copy when one target is full) is never refused
// from here. Tapping one says why on the status line.
//
// The page opens with nothing selected. Its bottom bar asks the one remaining question, top or
// bottom of each stack; an answer is the go-ahead and pops the targets with it. Back pops
// nothing. Talks to the editor only through [FramesHost] and never runs a verb.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';

import '../keyboard/chords.dart';
import '../thumbnail.dart';
import 'frame_grid.dart';
import 'frame_grid_geometry.dart';
import 'frame_model.dart';
import 'frame_selection.dart';
import 'frame_set.dart';
import 'frame_thumb_cache.dart';
import 'frames_host.dart';

const Color _kPageBg = Color(0xFF15171A);
const int _kThumbCapacity = 300;
const int _kThumbsPerFrame = 4;
const int _kThumbMaxSide = 96;

/// What the page pops: the frames that get a copy (ascending indices, never empty) and where
/// in each stack it lands.
typedef CopyFramesChoice = ({List<int> targets, bool bottom});

class CopyFramesPage extends StatefulWidget {
  const CopyFramesPage({super.key, required this.host, this.columns = kFramesDefaultColumns, this.onColumnsChanged});

  final FramesHost host;
  final int columns;
  final ValueChanged<int>? onColumnsChanged;

  @override
  State<CopyFramesPage> createState() => _CopyFramesPageState();
}

class _CopyFramesPageState extends State<CopyFramesPage> {
  FramesHost get host => widget.host;

  // Nothing here changes the roll, so one snapshot serves the page's whole life.
  late final List<FrameInfo> _frames = host.frames;
  late final List<int> _ids = [for (final f in _frames) f.id];
  late final Map<int, int> _indexOf = {for (var i = 0; i < _ids.length; i++) _ids[i]: i};
  late final int _source = host.activeFrameIndex;

  /// The frames that cannot be chosen, by id: the source and the ones at the layer cap.
  late final Set<int> _blocked = {
    for (var i = 0; i < _frames.length; i++)
      if (i == _source || _frames[i].layers.length >= kMaxLayers) _ids[i],
  };
  late final List<int> _choosable = [
    for (final id in _ids)
      if (!_blocked.contains(id)) id,
  ];

  FrameSelection _sel = FrameSelection.empty;
  late int _columns = widget.columns.clamp(kFramesMinColumns, kFramesMaxColumns);

  final ScrollController _scroll = ScrollController();
  final GlobalKey<FrameGridState> _gridKey = GlobalKey<FrameGridState>();
  final FocusNode _focus = FocusNode(debugLabel: 'CopyFramesPage', skipTraversal: true);

  late final FrameThumbCache _thumbs = LruById(capacity: _kThumbCapacity, onEvict: (t) => t.img.dispose());
  final Set<int> _thumbInFlight = {};
  final Set<int> _thumbFailed = {};
  final List<int> _thumbQueue = [];
  bool _pumpBooked = false;

  /// Why the last tap chose nothing; cleared by the next change of the selection.
  String? _refusal;

  bool _sweepSelects = true;
  FrameSelection? _sweepBase;
  FrameSelection? _bandBase;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _gridKey.currentState?.revealIndex(_source);
    });
  }

  @override
  void dispose() {
    _thumbs.clear();
    _thumbQueue.clear();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---- selection ----

  List<int> get _indices => _sel.toIndices(_indexOf);

  /// Every change of the selection passes here, so a blocked frame never gets in (a sweep, a
  /// Shift-range and the rubber-band all cross them freely).
  void _setSel(FrameSelection s) => setState(() {
        _sel = s.ids.any(_blocked.contains) ? s.removeAll(_blocked) : s;
        _refusal = null;
      });

  void _tap(int id, {required bool range}) {
    if (_blocked.contains(id)) {
      final i = _indexOf[id];
      setState(() => _refusal =
          i == _source ? context.l10n.copyChooseSourceFrame : context.l10n.copyChooseFrameFull(kMaxLayers));
      return;
    }
    _setSel(range ? _sel.rangeTo(id, _ids) : _sel.toggle(id));
  }

  void _setColumns(int c) {
    final next = c.clamp(kFramesMinColumns, kFramesMaxColumns);
    if (next == _columns) return;
    setState(() => _columns = next);
    widget.onColumnsChanged?.call(next);
  }

  void _pick(bool bottom) {
    final targets = _indices;
    if (targets.isEmpty) return;
    Navigator.pop<CopyFramesChoice>(context, (targets: targets, bottom: bottom));
  }

  // ---- thumbnails ----

  double get _scale => isTabletish(context) ? 1.2 : 1.0;

  double get _thumbAspect {
    final c = host.canvasSize;
    return c.h > 0 ? c.w / c.h : 1;
  }

  ui.Image? _thumbFor(int id) => _thumbs.get(id)?.img;

  void _requestThumb(int id, int index) {
    if (_thumbs.contains(id) || _thumbInFlight.contains(id) || _thumbFailed.contains(id)) return;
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
    final c = host.canvasSize;
    final (tw, th) = thumbSizeFor(c.w, c.h, maxSide: _kThumbMaxSide);
    var n = 0;
    while (_thumbQueue.isNotEmpty && n < _kThumbsPerFrame) {
      final id = _thumbQueue.removeLast(); // most recently built = on screen now
      final i = _indexOf[id];
      if (i == null || _thumbs.contains(id) || _thumbInFlight.contains(id)) continue;
      _thumbInFlight.add(id);
      n++;
      final hash = host.frameHash(i);
      final bytes = host.thumbBytes(i, tw, th);
      if (bytes.length < tw * th * 4) {
        _thumbInFlight.remove(id);
        _thumbFailed.add(id);
        continue;
      }
      final img = await decodeRgbaImage(bytes, tw, th);
      _thumbInFlight.remove(id);
      if (!mounted) {
        img.dispose();
        return;
      }
      _thumbs.put(id, ThumbCache(hash, img));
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
      if (!repeat) _setSel(_sel.selectAll(_choosable));
      return KeyEventResult.handled;
    }
    if (chord == const Chord(LogicalKeyboardKey.escape)) {
      if (repeat) return KeyEventResult.handled;
      if (_sel.isNotEmpty) {
        _setSel(_sel.cleared());
      } else {
        Navigator.pop(context);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---- build ----

  Widget _statusLine() {
    final refusal = _refusal;
    final n = _sel.length;
    final text = refusal ??
        (n == 0 ? context.l10n.copyChooseIdleHint : context.l10n.batchSelSummary(n, formatFrameSetHuman(_indices)));
    final color = refusal != null ? Colors.amber : (n == 0 ? Colors.white38 : Colors.white70);
    // Two lines, fixed height, as on the Frames page: the text changing never moves the grid.
    return SizedBox(
      height: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          if (refusal != null) ...[Icon(Icons.info_outline, size: 14, color: color), const SizedBox(width: 6)],
          Expanded(
            child: Text(text,
                key: const ValueKey('copy-frames-status'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, height: 1.25, color: color)),
          ),
        ]),
      ),
    );
  }

  /// The question and its two answers. The answers are side by side where both fit on one
  /// line and stacked on a narrow phone (the placement dialog's reason: "Au sommet" cut off).
  Widget _placementBar() {
    final l10n = context.l10n;
    final enabled = _sel.isNotEmpty;
    Widget btn(String key, IconData icon, String label, bool bottom) => FilledButton.tonalIcon(
          key: ValueKey(key),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
          onPressed: enabled ? () => _pick(bottom) : null,
          icon: Icon(icon, size: 18),
          label: Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
        );
    final top = btn('copy-frames-top', Icons.vertical_align_top, l10n.copyPlacementTop, false);
    final bottom = btn('copy-frames-bottom', Icons.vertical_align_bottom, l10n.copyPlacementBottom, true);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: LayoutBuilder(builder: (context, box) {
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(l10n.copyPlacementPrompt,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: enabled ? Colors.white70 : Colors.white38)),
              const SizedBox(height: 8),
              if (box.maxWidth >= 440)
                Row(children: [Expanded(child: top), const SizedBox(width: 12), Expanded(child: bottom)])
              else ...[top, const SizedBox(height: 8), bottom],
            ]);
          }),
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
          child: Text(context.l10n.layerCopyToOtherFrames),
        ),
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('copy-frames-select'),
            tooltip: context.l10n.optSelect,
            icon: const Icon(Icons.checklist),
            onSelected: (v) {
              switch (v) {
                case 'all':
                  _setSel(_sel.selectAll(_choosable));
                case 'none':
                  _setSel(_sel.cleared());
                case 'invert':
                  _setSel(_sel.invert(_choosable));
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
                  key: _gridKey,
                  frames: _frames,
                  selection: _sel,
                  activeIndex: _source,
                  blocked: _blocked,
                  columns: _columns,
                  thumbAspect: _thumbAspect,
                  scale: _scale,
                  controller: _scroll,
                  thumbFor: _thumbFor,
                  requestThumb: _requestThumb,
                  onTap: _tap,
                  onSweepStart: (id) {
                    _sweepBase = _sel;
                    // A sweep that starts on a frame that cannot be chosen selects what it crosses.
                    _sweepSelects = !_sel.contains(id);
                    _setSel(_sweepSelects ? _sel.addAll([id], anchor: id) : _sel.removeAll([id], anchor: id));
                  },
                  onSweepAdd: (ids) => _setSel(_sweepSelects ? _sel.addAll(ids) : _sel.removeAll(ids)),
                  onSweepCancel: () {
                    final base = _sweepBase;
                    _sweepBase = null;
                    if (base != null) _setSel(base);
                  },
                  // The grid reports a quick second tap on one tile as a Go-to. Here it is
                  // simply a second tap: the tile flips back.
                  onGoTo: (index) => _tap(_ids[index], range: false),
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
              _placementBar(),
            ]),
          ),
        ),
      ),
    );
  }
}
