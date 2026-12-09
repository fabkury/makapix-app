// The Frame duration page (docs/frames-page/DESIGN.md "The Frame duration page"): a preview
// viewport with a compact Play, the roll as a film strip with a toggle selection, and two
// equal ways to state one duration, milliseconds and frames per second, that always show the
// same value. Every edit lands on the selected frames at once, but only on the page: the
// durations are STAGED here and reach the artwork when the artist taps Done, as one verb and
// one undo step. Back with staged changes asks first.
//
// Talks to the editor only through [FramesHost] (the frame snapshot and thumbnails); it never
// runs a verb. It pops the whole roll's new durations in microseconds, or nothing, and the
// caller turns them into `SetFrameDurationsUs` with [frameDurationsDsl].

import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../tap_again.dart';
import '../thumbnail.dart';
import '../widgets/painters.dart';
import 'frame_model.dart';
import 'frame_set.dart';
import 'frame_tile.dart';
import 'frames_host.dart';

/// The one-tap presets of each area, in the order the chips show. Pixel art runs slow, so the
/// fps chips stop at 30.
const List<int> kDurationMsPresets = [50, 80, 120, 250];
const List<int> kDurationFpsPresets = [30, 15, 10, 8];

/// The slowest and fastest rates the engine's duration range allows (a 4 s frame is 0.25 fps;
/// ADR 0085).
const double kMinFps = 0.25;
const double kMaxFps = 60;

int durationUsFromMs(double ms) => clampDurationUs((ms * 1000).round());

/// A rate below 1 fps that is a whole number of seconds as the field would show it (0.33 is
/// 3 s, not 3030.3 ms) lands on that second, so what the stepper shows can be typed back.
int durationUsFromFps(double fps) {
  final us = clampDurationUs((1000000 / fps.clamp(kMinFps, kMaxFps)).round());
  if (fps >= 1) return us;
  final whole = clampDurationUs((us / 1000000).round() * 1000000);
  return (fps - 1000000 / whole).abs() < 0.005 ? whole : us;
}

/// One step of the milliseconds stepper: the next whole millisecond in [dir]'s direction.
int stepDurationMs(int us, int dir) {
  final ms = us / 1000;
  final next = dir > 0 ? (ms + 1e-6).floor() + 1 : (ms - 1e-6).ceil() - 1;
  return clampDurationUs(next * 1000);
}

/// One step of the fps stepper: the next whole rate in [dir]'s direction. A rate the
/// microsecond grid only approximates (30 fps is 33 333 µs) counts as that whole rate.
///
/// There is no whole rate below 1 fps, so from there down the steps are whole seconds
/// instead: 1, 0.5, 0.33, 0.25 fps (ADR 0085).
int stepDurationFps(int us, int dir) {
  const second = 1000000;
  if (dir < 0 && us >= second) return clampDurationUs((us ~/ second + 1) * second);
  if (dir > 0 && us > second) return clampDurationUs((us - 1) ~/ second * second);
  final fps = 1000000 / us;
  final next = dir > 0 ? (fps + 0.005).floor() + 1 : (fps - 0.005).ceil() - 1;
  return durationUsFromFps(next < 1 ? 1 : next.toDouble()); // just under 1 s steps to 1 s first
}

/// The duration as the milliseconds field shows it: whole when it is, else one decimal.
String durationMsText(int us) => fmtFixed(us / 1000, us % 1000 == 0 ? 0 : 1);

/// The duration as the fps field shows it: whole when it is within the grid's rounding of a
/// whole rate, else one decimal. Below 1 fps one decimal cannot tell 3 s from 4 s, so those
/// show two (0.33, 0.25), or one when that is exact (0.5).
String durationFpsText(int us) {
  final fps = 1000000 / us;
  if (fps < 0.995) {
    final tenths = (fps * 10).roundToDouble() / 10;
    return fmtFixed(fps, (fps - tenths).abs() < 0.0005 ? 1 : 2);
  }
  return fmtFixed(fps, (fps - fps.roundToDouble()).abs() < 0.005 ? 0 : 1);
}

/// The verb that turns [frames] into [afterUs] (one duration per frame of the whole roll):
/// only the frames whose duration changes are named. `null` when nothing changes.
String? frameDurationsDsl(List<FrameInfo> frames, List<int> afterUs) {
  final changed = <int>[
    for (var i = 0; i < frames.length && i < afterUs.length; i++)
      if (clampDurationUs(afterUs[i]) != frames[i].durationUs) i,
  ];
  if (changed.isEmpty) return null;
  return frameSetDsl('SetFrameDurationsUs', changed, [changed.map((i) => clampDurationUs(afterUs[i])).join(' ')]);
}

const Color _kPageBg = Color(0xFF15171A);
const Color _kViewBg = Color(0xFF0C0D0F);
const double _kStripHeight = 86;
const double _kStripTile = 68;

/// The viewport's image cache: native-size frames, bounded by bytes so a long roll of large
/// frames never piles up (a 512 x 512 frame is 1 MiB).
const int _kViewCacheBytes = 32 << 20;
const int _kStripThumbSide = 64;
const int _kThumbsPerPump = 6;

class FrameDurationPage extends StatefulWidget {
  const FrameDurationPage({super.key, required this.host, required this.initialSelection});

  final FramesHost host;

  /// The frames selected when the page opens (indices; out-of-range ones are dropped, and an
  /// empty list selects the first frame).
  final List<int> initialSelection;

  @override
  State<FrameDurationPage> createState() => _FrameDurationPageState();
}

class _FrameDurationPageState extends State<FrameDurationPage> with SingleTickerProviderStateMixin {
  FramesHost get host => widget.host;

  late final List<FrameInfo> _frames = host.frames;

  /// The staged durations, one per frame.
  late final List<int> _dur = [for (final f in _frames) clampDurationUs(f.durationUs)];
  final SplayTreeSet<int> _sel = SplayTreeSet<int>();

  /// The value both fields show: what the next edit, chip or "All frames" writes.
  int _us = kDefaultDurationUs;

  final TextEditingController _msCtrl = TextEditingController();
  final TextEditingController _fpsCtrl = TextEditingController();
  final FocusNode _msFocus = FocusNode();
  final FocusNode _fpsFocus = FocusNode();
  late final ScrollController _strip;
  late final TapAgainArm _allArm = TapAgainArm(onChanged: () {
    if (mounted) setState(() {});
  });

  // Playback: a ticker walks the staged durations; nothing reaches the engine.
  late final Ticker _ticker;
  bool _playing = false;
  int _playFrame = 0;
  int _playRemainUs = 0;
  int _lastElapsedUs = 0;

  // Strip thumbnails (small) and viewport frames (native size, LRU by bytes).
  final Map<int, ui.Image> _thumbs = {};
  final List<int> _thumbQueue = [];
  final Set<int> _thumbFailed = {};
  bool _pumpBooked = false;
  final LinkedHashMap<int, ui.Image> _views = LinkedHashMap<int, ui.Image>();
  final Set<int> _viewInFlight = {};
  int _viewBytes = 0;
  int? _shown; // the frame whose image the viewport currently draws

  /// The controls' laid-out height (measured; a first guess until the first frame). The
  /// preview gets exactly what the strip and the controls leave.
  double _controlsHeight = 330;

  int get _count => _frames.length;
  int get _first => _sel.first;
  int get _viewFrame => _playing ? _playFrame : _first;

  bool get _dirty {
    for (var i = 0; i < _count; i++) {
      if (_dur[i] != _frames[i].durationUs) return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick); // now, not lazily: a page that never played still disposes it
    for (final i in widget.initialSelection) {
      if (i >= 0 && i < _count) _sel.add(i);
    }
    if (_sel.isEmpty && _count > 0) _sel.add(0);
    _us = _count > 0 ? _dur[_first] : kDefaultDurationUs;
    _writeFields();
    _strip = ScrollController(
        initialScrollOffset: _count > 0 ? ((_first - 1) * _kStripTile).clamp(0, double.infinity).toDouble() : 0);
    _msFocus.addListener(() {
      if (!_msFocus.hasFocus) _writeFields(fps: false);
    });
    _fpsFocus.addListener(() {
      if (!_fpsFocus.hasFocus) _writeFields(ms: false);
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _allArm.dispose();
    _msCtrl.dispose();
    _fpsCtrl.dispose();
    _msFocus.dispose();
    _fpsFocus.dispose();
    _strip.dispose();
    for (final img in _thumbs.values) {
      img.dispose();
    }
    for (final img in _views.values) {
      img.dispose();
    }
    super.dispose();
  }

  // ---- the value ----

  void _writeFields({bool ms = true, bool fps = true}) {
    if (ms) _msCtrl.text = durationMsText(_us);
    if (fps) _fpsCtrl.text = durationFpsText(_us);
  }

  /// Stage [us] on every selected frame. The field being typed in is never rewritten (a
  /// partial "5" on the way to "50" must survive); everything else follows at once.
  void _stage(int us, {bool writeMs = true, bool writeFps = true}) {
    setState(() {
      _us = clampDurationUs(us);
      for (final i in _sel) {
        _dur[i] = _us;
      }
      _writeFields(ms: writeMs, fps: writeFps);
    });
  }

  double? _parse(String t) {
    final v = double.tryParse(t.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite || v <= 0 ? null : v;
  }

  void _typedMs(String t) {
    final v = _parse(t);
    if (v != null) _stage(durationUsFromMs(v), writeMs: false);
  }

  void _typedFps(String t) {
    final v = _parse(t);
    if (v != null) _stage(durationUsFromFps(v), writeFps: false);
  }

  void _allFrames() {
    setState(() {
      for (var i = 0; i < _count; i++) {
        _dur[i] = _us;
      }
    });
  }

  // ---- selection ----

  /// A tap toggles the frame in or out; the selection never becomes empty.
  void _toggle(int i) {
    if (_sel.contains(i)) {
      if (_sel.length == 1) return;
      _sel.remove(i);
    } else {
      _sel.add(i);
    }
    _selectionChanged();
  }

  /// A hold selects that frame alone: the way back from a wide selection.
  void _selectOnly(int i) {
    _sel
      ..clear()
      ..add(i);
    HapticFeedback.selectionClick();
    _selectionChanged();
  }

  void _selectionChanged() {
    setState(() {
      _us = _dur[_first];
      _writeFields();
    });
  }

  // ---- playback ----

  void _togglePlay() {
    if (_playing) {
      _ticker.stop();
      setState(() => _playing = false); // the viewport returns to the first selected frame
      return;
    }
    // Hidden frames do not play (ADR 0082): the preview walks the frames the animation has,
    // starting at the first selected one or the next that plays.
    if (_frames.where((f) => !f.hidden).length < 2) return;
    var start = _first;
    for (var k = 0; k < _count && _frames[start].hidden; k++) {
      start = (start + 1) % _count;
    }
    setState(() {
      _playing = true;
      _playFrame = start;
      _playRemainUs = _dur[_playFrame];
      _lastElapsedUs = 0;
    });
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds;
    var dt = now - _lastElapsedUs;
    _lastElapsedUs = now;
    if (dt > 500000) dt = 500000; // a stall resumes where it left off (the editor's clamp)
    _playRemainUs -= dt;
    if (_playRemainUs > 0) return;
    var f = _playFrame;
    var guard = _count * 2;
    while (_playRemainUs <= 0 && guard-- > 0) {
      f = (f + 1) % _count;
      if (_frames[f].hidden) continue; // takes no time
      _playRemainUs += _dur[f];
    }
    if (f != _playFrame) setState(() => _playFrame = f);
  }

  // ---- images ----

  double get _aspect {
    final c = host.canvasSize;
    return c.h > 0 ? c.w / c.h : 1;
  }

  void _requestThumb(int i) {
    if (_thumbs.containsKey(i) || _thumbFailed.contains(i) || _thumbQueue.contains(i)) return;
    _thumbQueue.add(i);
    if (_pumpBooked) return;
    _pumpBooked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _pumpThumbs());
  }

  Future<void> _pumpThumbs() async {
    _pumpBooked = false;
    if (!mounted) return;
    final c = host.canvasSize;
    final (tw, th) = thumbSizeFor(c.w, c.h, maxSide: _kStripThumbSide);
    var n = 0;
    while (_thumbQueue.isNotEmpty && n < _kThumbsPerPump) {
      final i = _thumbQueue.removeLast(); // most recently built = on screen now
      if (_thumbs.containsKey(i)) continue;
      n++;
      final bytes = host.thumbBytes(i, tw, th);
      if (bytes.length < tw * th * 4) {
        _thumbFailed.add(i);
        continue;
      }
      final img = await decodeRgbaImage(bytes, tw, th);
      if (!mounted) {
        img.dispose();
        return;
      }
      _thumbs[i] = img;
    }
    if (!mounted) return;
    setState(() {});
    if (_thumbQueue.isNotEmpty && !_pumpBooked) {
      _pumpBooked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _pumpThumbs());
    }
  }

  /// The native-size image of frame [i], or null while it is being fetched.
  ui.Image? _viewImage(int i) {
    final hit = _views.remove(i);
    if (hit != null) {
      _views[i] = hit; // most recently used last
      return hit;
    }
    _fetchView(i);
    return null;
  }

  Future<void> _fetchView(int i) async {
    if (_viewInFlight.contains(i) || i < 0 || i >= _count) return;
    final c = host.canvasSize;
    if (c.w <= 0 || c.h <= 0) return;
    _viewInFlight.add(i);
    final bytes = host.thumbBytes(i, c.w, c.h);
    if (bytes.length < c.w * c.h * 4) {
      return; // stays in flight: a frame the engine cannot draw is not asked for again
    }
    final img = await decodeRgbaImage(bytes, c.w, c.h);
    _viewInFlight.remove(i);
    if (!mounted) {
      img.dispose();
      return;
    }
    _views[i] = img;
    _viewBytes += c.w * c.h * 4;
    // Evict the least recently used, never the one on screen or the one just fetched.
    final keys = _views.keys.toList();
    for (final k in keys) {
      if (_viewBytes <= _kViewCacheBytes || _views.length <= 2) break;
      if (k == _shown || k == i) continue;
      _views.remove(k)?.dispose();
      _viewBytes -= c.w * c.h * 4;
    }
    setState(() {});
  }

  // ---- leaving ----

  /// Set by Save and Cancel: their pop is deliberate, so the "Discard changes?" guard that
  /// Back meets must let it through.
  bool _leaving = false;

  void _leave([List<int>? result]) {
    setState(() => _leaving = true);
    // The guard reads `canPop` from the built tree, so pop once the rebuild has landed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  void _done() => _leave(_dirty ? List<int>.of(_dur) : null);

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.commonDiscardTitle),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonKeepEditing)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonDiscard)),
        ],
      ),
    );
    if (discard == true && mounted) _leave();
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: !_dirty || _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        backgroundColor: _kPageBg,
        // The title has the bar to itself: beside a Done button it is cut short on a small
        // phone in half the languages. Done sits in its own bar at the bottom.
        appBar: AppBar(title: Text(l10n.durationPageTitle)),
        body: SafeArea(
          child: _count == 0
              ? const SizedBox.shrink()
              : Column(children: [
                  Expanded(child: LayoutBuilder(builder: (context, box) {
                  final wide = box.maxWidth >= 640 && box.maxWidth > box.maxHeight;
                  if (wide) {
                    return Row(children: [
                      Expanded(child: Column(children: [Expanded(child: _viewport()), _stripBar()])),
                      SizedBox(width: 380, child: SingleChildScrollView(child: _controls(context))),
                    ]);
                  }
                  // The preview takes what the controls leave; with the keyboard up it steps
                  // aside so the field being typed in and the strip stay on screen.
                  final room = box.maxHeight - _kStripHeight - _controlsHeight;
                  return Column(children: [
                    if (room >= 72) SizedBox(height: room, child: _viewport()),
                    _stripBar(),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _MeasureHeight(
                          onHeight: (h) {
                            if ((h - _controlsHeight).abs() < 0.5) return;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) setState(() => _controlsHeight = h);
                            });
                          },
                          child: _controls(context),
                        ),
                      ),
                    ),
                  ]);
                  })),
                  // While the keyboard is up its own Done key closes it; the bar would only
                  // take room from the field being typed in.
                  if (MediaQuery.viewInsetsOf(context).bottom == 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      // Cancel drops everything staged here, at once (the button says so;
                      // only Back, which can be a stray swipe, asks first). Save lands it all
                      // as one undo step.
                      child: Row(children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('duration-cancel'),
                            onPressed: _leave,
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.commonCancel, maxLines: 1)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('duration-done'),
                            onPressed: _done,
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.commonSave, maxLines: 1)),
                          ),
                        ),
                      ]),
                    ),
                ]),
        ),
      ),
    );
  }

  Widget _viewport() {
    final want = _viewFrame;
    final fresh = _viewImage(want);
    // Stale beats blank: while the wanted frame decodes, the last one stays up.
    if (fresh != null) _shown = want;
    final img = fresh ?? (_shown == null ? null : _views[_shown]);
    if (_playing && _count > 1) _viewImage((want + 1) % _count); // warm the next frame
    return ColoredBox(
      color: _kViewBg,
      child: Stack(fit: StackFit.expand, children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: AspectRatio(
              aspectRatio: _aspect,
              child: CustomPaint(
                painter: const CheckerPainter(),
                child: img == null
                    ? null
                    : RawImage(
                        key: const ValueKey('duration-viewport'),
                        image: img,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.none),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// The film strip, and to its right the frame readout over the Play button. They live here,
  /// sharing the strip's row, so that nothing ever covers the artwork in the viewport.
  Widget _stripBar() {
    final l10n = context.l10n;
    return SizedBox(
      height: _kStripHeight,
      child: Row(children: [
        Expanded(child: _frameStrip()),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(
              l10n.frameOfCount(_viewFrame + 1, _count),
              key: const ValueKey('duration-frame-label'),
              maxLines: 1,
              style: const TextStyle(fontSize: 12, color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()]),
            ),
            const SizedBox(height: 4),
            IconButton.filledTonal(
              key: const ValueKey('duration-play'),
              visualDensity: VisualDensity.compact,
              tooltip: _playing ? l10n.playbackPause : l10n.playbackPlay,
              onPressed: _count < 2 ? null : _togglePlay,
              icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _frameStrip() {
    return SizedBox(
      height: _kStripHeight,
      child: ListView.builder(
        key: const ValueKey('duration-strip'),
        controller: _strip,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemExtent: _kStripTile,
        itemCount: _count,
        itemBuilder: (context, i) {
          final img = _thumbs[i];
          if (img == null) _requestThumb(i);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: GestureDetector(
              key: ValueKey('duration-frame-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _toggle(i),
              onLongPress: () => _selectOnly(i),
              child: FrameTile(
                image: img,
                aspect: _aspect,
                number: i + 1,
                durationMs: _dur[i] / 1000,
                active: _playing && i == _playFrame, // the playhead, in the roll's blue
                selected: _sel.contains(i),
                scale: 1,
                hidden: _frames[i].hidden,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          l10n.framesSelectedCount(_sel.length),
          key: const ValueKey('duration-selected-count'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: kFramesSelect),
        ),
        const SizedBox(height: 10),
        _area(
          heading: l10n.durationMsHeading,
          id: 'ms', // l10n-ignore: key
          unit: 'ms', // l10n-ignore: unit
          ctrl: _msCtrl,
          focus: _msFocus,
          onTyped: _typedMs,
          onStep: (d) => _stage(stepDurationMs(_us, d)),
          canDown: _us > kMinDurationUs,
          canUp: _us < kMaxDurationUs,
          chips: [
            for (final ms in kDurationMsPresets)
              (label: '$ms ms', us: ms * 1000), // l10n-ignore: unit
          ],
        ),
        const Divider(height: 22, thickness: 1, color: Colors.white24),
        _area(
          heading: l10n.durationFpsHeading,
          id: 'fps', // l10n-ignore: key
          unit: 'fps', // l10n-ignore: unit
          ctrl: _fpsCtrl,
          focus: _fpsFocus,
          onTyped: _typedFps,
          onStep: (d) => _stage(stepDurationFps(_us, d)),
          // A slower rate is a longer duration, and the other way around.
          canDown: _us < kMaxDurationUs,
          canUp: _us > kMinDurationUs,
          chips: [
            for (final f in kDurationFpsPresets)
              (label: '$f fps', us: durationUsFromFps(f.toDouble())), // l10n-ignore: unit
          ],
        ),
        const Divider(height: 22, thickness: 1, color: Colors.white24),
        // Full width and one line in both states, so arming it never moves the page.
        _allFramesButton(l10n),
      ]),
    );
  }

  /// Second-tap confirmation (ADR 0022's arm, not its red): the first tap relabels the button,
  /// a second within the window stages the value on every frame, and the window's end, or a
  /// change of the value, resets it.
  Widget _allFramesButton(AppLocalizations l10n) {
    final armed = _allArm.armed && _allArm.armedKey == _us;
    void tap() {
      if (_allArm.tap(_us)) _allFrames();
    }

    const icon = Icon(Icons.dynamic_feed, size: 18);
    return armed
        ? FilledButton.icon(
            key: const ValueKey('duration-all-frames'),
            style: FilledButton.styleFrom(backgroundColor: kFramesSelect, foregroundColor: Colors.black),
            onPressed: tap,
            icon: icon,
            // Shrinks a little rather than be cut: the longest translation is wider than a
            // 320 px phone's button.
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.tapAgainConfirm, maxLines: 1)),
          )
        : OutlinedButton.icon(
            key: const ValueKey('duration-all-frames'),
            onPressed: tap,
            icon: icon,
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.optAllFrames, maxLines: 1)),
          );
  }

  Widget _area({
    required String heading,
    required String id,
    required String unit,
    required TextEditingController ctrl,
    required FocusNode focus,
    required ValueChanged<String> onTyped,
    required ValueChanged<int> onStep,
    required bool canDown,
    required bool canUp,
    required List<({String label, int us})> chips,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(heading, style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _StepButton(
            key: ValueKey('duration-$id-minus'), icon: Icons.remove, onStep: canDown ? () => onStep(-1) : null),
        const SizedBox(width: 8),
        SizedBox(
          width: 132,
          child: TextField(
            key: ValueKey('duration-$id-field'),
            controller: ctrl,
            focusNode: focus,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20, fontFeatures: [FontFeature.tabularFigures()]),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              LengthLimitingTextInputFormatter(7),
            ],
            decoration: InputDecoration(
              suffixText: unit,
              isDense: true,
              border: const OutlineInputBorder(),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onChanged: onTyped,
            onSubmitted: (_) => focus.unfocus(),
          ),
        ),
        const SizedBox(width: 8),
        _StepButton(key: ValueKey('duration-$id-plus'), icon: Icons.add, onStep: canUp ? () => onStep(1) : null),
      ]),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
        for (final c in chips)
          ChoiceChip(
            key: ValueKey('duration-chip-${c.label}'),
            label: Text(c.label),
            selected: _us == c.us,
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            selectedColor: const Color(0xFF30A050),
            onSelected: (_) {
              FocusScope.of(context).unfocus();
              _stage(c.us);
            },
          ),
      ]),
    ]);
  }
}

/// A stepper button: a tap is one step, a hold repeats it.
class _StepButton extends StatefulWidget {
  const _StepButton({super.key, required this.icon, required this.onStep});

  final IconData icon;
  final VoidCallback? onStep;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  Timer? _repeat;

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void didUpdateWidget(covariant _StepButton old) {
    super.didUpdateWidget(old);
    if (widget.onStep == null) _stop(); // reached the end of the range mid-hold
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPressStart: widget.onStep == null
          ? null
          : (_) {
              _stop();
              widget.onStep?.call();
              _repeat = Timer.periodic(const Duration(milliseconds: 70), (_) => widget.onStep?.call());
            },
      onLongPressEnd: (_) => _stop(),
      onLongPressCancel: _stop,
      child: IconButton.outlined(
        onPressed: widget.onStep,
        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        icon: Icon(widget.icon),
      ),
    );
  }
}

/// Reports its child's laid-out height after every layout that changes it.
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureHeight renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (_last != size.height) {
      _last = size.height;
      onHeight(size.height);
    }
  }
}
