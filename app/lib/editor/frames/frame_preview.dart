// The Frames page's animation preview (2026-12-08, asked for by Monster; it reverses ADR 0031's
// "no playback tools" for v1): a section above the grid that folds away, with the artwork at
// its top and Previous / Play / Next under it. It plays the frames as the page holds them
// right now, hidden frames left out (ADR 0082), and never touches the engine's own playback or
// the active frame: it is a look, not a tool.
//
// The page is told which frame the preview shows (`onPlayhead`), so the grid can mark it.

import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../thumbnail.dart';
import '../widgets/painters.dart';
import 'frame_model.dart';
import 'frames_host.dart';

const Color _kViewBg = Color(0xFF0C0D0F);
const Color _kBarBg = Color(0xFF15171A);

/// Native-size frames kept decoded, least recently used first out.
const int _kViewCacheBytes = 32 << 20;

class FramePreview extends StatefulWidget {
  const FramePreview({
    super.key,
    required this.host,
    required this.frames,
    required this.open,
    required this.onOpenChanged,
    required this.onPlayhead,
    required this.viewHeight,
  });

  final FramesHost host;

  /// The page's current frames: a batch verb replaces the list, and the preview follows.
  final List<FrameInfo> frames;

  /// Whether the section is unfolded. The page owns it (and has it remembered).
  final bool open;
  final ValueChanged<bool> onOpenChanged;

  /// The frame the preview shows, or null while it is folded away.
  final ValueChanged<int?> onPlayhead;

  /// Height of the artwork's box when unfolded.
  final double viewHeight;

  @override
  State<FramePreview> createState() => _FramePreviewState();
}

class _FramePreviewState extends State<FramePreview> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  bool _playing = false;
  late int _frame = widget.host.activeFrameIndex;
  int _remainUs = 0;
  int _lastElapsedUs = 0;

  // Decoded frames by index, each with the content hash it was made from: an edit on the page
  // (reorder, delete, flatten) changes what an index shows, and the hash tells.
  final LinkedHashMap<int, (int, ui.Image)> _views = LinkedHashMap<int, (int, ui.Image)>();
  final Set<int> _inFlight = {};
  int _viewBytes = 0;
  ui.Image? _shown; // what the box draws while the wanted frame decodes

  int get _count => widget.frames.length;
  int get _playable => widget.frames.where((f) => !f.hidden).length;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _frame = _count == 0 ? 0 : _frame.clamp(0, _count - 1);
    if (widget.open) _tellPlayhead();
  }

  @override
  void didUpdateWidget(FramePreview old) {
    super.didUpdateWidget(old);
    if (_count == 0) {
      _stop();
      _frame = 0;
    } else if (_frame >= _count) {
      _frame = _count - 1;
    }
    if (_playing && _playable < 2) _stop();
    if (!widget.open && _playing) _stop();
    if (old.open != widget.open || old.frames.length != _count) _tellPlayhead();
  }

  @override
  void dispose() {
    _ticker.dispose();
    for (final (_, img) in _views.values) {
      img.dispose();
    }
    super.dispose();
  }

  // The page rebuilds on this, so it is told after the frame, never during a build.
  void _tellPlayhead() {
    final at = widget.open && _count > 0 ? _frame : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPlayhead(at);
    });
  }

  void _stop() {
    _ticker.stop();
    _playing = false;
  }

  void _togglePlay() {
    if (_playing) {
      setState(_stop);
      return;
    }
    if (_playable < 2) return;
    var start = _frame;
    for (var k = 0; k < _count && widget.frames[start].hidden; k++) {
      start = (start + 1) % _count;
    }
    setState(() {
      _playing = true;
      _frame = start;
      _remainUs = widget.frames[start].durationUs;
      _lastElapsedUs = 0;
    });
    _tellPlayhead();
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds;
    var dt = now - _lastElapsedUs;
    _lastElapsedUs = now;
    if (dt > 500000) dt = 500000; // a stall resumes where it left off (the editor's clamp)
    _remainUs -= dt;
    if (_remainUs > 0 || _count == 0) return;
    var f = _frame;
    var guard = _count * 2;
    while (_remainUs <= 0 && guard-- > 0) {
      f = (f + 1) % _count;
      if (widget.frames[f].hidden) continue; // takes no time
      _remainUs += widget.frames[f].durationUs;
    }
    if (f != _frame) {
      setState(() => _frame = f);
      widget.onPlayhead(f);
    }
  }

  // Previous / Next: every frame in turn, hidden ones too (stepping is looking, not playing).
  void _step(int delta) {
    if (_count == 0) return;
    setState(() {
      _stop();
      _frame = (_frame + delta) % _count;
    });
    widget.onPlayhead(_frame);
  }

  ui.Image? _viewImage(int i) {
    if (i < 0 || i >= _count) return null;
    final hash = widget.host.frameHash(i);
    final hit = _views.remove(i);
    if (hit != null && hit.$1 == hash) {
      _views[i] = hit; // most recently used last
      return hit.$2;
    }
    if (hit != null) {
      // Stale: the frame at this index changed. It may still be on screen for one more build.
      final c = widget.host.canvasSize;
      _viewBytes -= c.w * c.h * 4;
      final old = hit.$2;
      if (identical(old, _shown)) _shown = null;
      old.dispose();
    }
    _fetch(i, hash);
    return null;
  }

  Future<void> _fetch(int i, int hash) async {
    if (_inFlight.contains(i)) return;
    final c = widget.host.canvasSize;
    if (c.w <= 0 || c.h <= 0) return;
    _inFlight.add(i);
    final bytes = widget.host.thumbBytes(i, c.w, c.h);
    if (bytes.length < c.w * c.h * 4) {
      _inFlight.remove(i);
      return;
    }
    final img = await decodeRgbaImage(bytes, c.w, c.h);
    _inFlight.remove(i);
    if (!mounted) {
      img.dispose();
      return;
    }
    _views.remove(i)?.$2.dispose();
    _views[i] = (hash, img);
    _viewBytes += c.w * c.h * 4;
    for (final k in _views.keys.toList()) {
      if (_viewBytes <= _kViewCacheBytes || _views.length <= 2) break;
      if (k == i || identical(_views[k]!.$2, _shown)) continue;
      _views.remove(k)?.$2.dispose();
      _viewBytes -= c.w * c.h * 4;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final header = Material(
      color: _kBarBg,
      child: InkWell(
        key: const ValueKey('frames-preview-toggle'),
        onTap: () => widget.onOpenChanged(!widget.open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            const Icon(Icons.smart_display_outlined, size: 18, color: Colors.white70),
            const SizedBox(width: 8),
            Expanded(
              child: Text(l10n.framesPreview,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Colors.white70)),
            ),
            Icon(widget.open ? Icons.expand_less : Icons.expand_more, size: 20, color: Colors.white54),
          ]),
        ),
      ),
    );
    if (!widget.open || _count == 0) return header;

    final fresh = _viewImage(_frame);
    if (fresh != null) _shown = fresh;
    final img = fresh ?? _shown;
    if (_playing && _count > 1) _viewImage((_frame + 1) % _count); // warm the next frame
    final c = widget.host.canvasSize;
    final aspect = c.h > 0 ? c.w / c.h : 1.0;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      header,
      Container(
        height: widget.viewHeight,
        width: double.infinity,
        color: _kViewBg,
        padding: const EdgeInsets.all(8),
        child: Center(
          child: AspectRatio(
            aspectRatio: aspect,
            child: CustomPaint(
              painter: const CheckerPainter(),
              child: img == null
                  ? null
                  : RawImage(
                      key: const ValueKey('frames-preview-view'),
                      image: img,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.none),
            ),
          ),
        ),
      ),
      ColoredBox(
        color: _kBarBg,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(children: [
            IconButton(
              key: const ValueKey('frames-preview-prev'),
              tooltip: l10n.optPrevFrame,
              onPressed: _count > 1 ? () => _step(-1) : null,
              icon: const Icon(Icons.skip_previous),
            ),
            IconButton.filledTonal(
              key: const ValueKey('frames-preview-play'),
              tooltip: _playing ? l10n.playbackPause : l10n.playbackPlay,
              onPressed: _playable > 1 ? _togglePlay : null,
              icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
            ),
            IconButton(
              key: const ValueKey('frames-preview-next'),
              tooltip: l10n.optNextFrame,
              onPressed: _count > 1 ? () => _step(1) : null,
              icon: const Icon(Icons.skip_next),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.frameOfCount(_frame + 1, _count),
                key: const ValueKey('frames-preview-label'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}
