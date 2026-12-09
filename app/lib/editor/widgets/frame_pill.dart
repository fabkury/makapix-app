// The Frame pill (ADR 0084): the fourth canvas pill, and the only one the artist places.
// Previous frame, play / pause, next frame, over the canvas whichever tool is selected.
//
// This file is the widget and nothing else: no engine, no editor state. The editor says what
// the buttons do and where the pill sits; the pill reports taps, holds and where it was
// dropped. That keeps it testable without the engine (test/frame_pill_test.dart).
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Where the Frame pill sits on a fresh install: the bottom center of the canvas area.
const Offset kFramePillDefaultPosition = Offset(0.5, 1.0);

/// The Frame pill, laid over the whole canvas area. Only the pill itself takes touches; the
/// rest of the area lets them through to the canvas beneath.
///
/// One pointer does three things, told apart by what the finger does after it lands:
///  * it lifts without moving: a tap on the button under it;
///  * it stays put on Previous or Next: the step repeats until it lifts;
///  * it moves past [dragSlop]: the pill follows it and no button fires.
class FramePill extends StatefulWidget {
  const FramePill({
    super.key,
    required this.position,
    required this.playing,
    required this.canStep,
    required this.canPlay,
    required this.onStep,
    required this.onPlayPause,
    required this.onMoved,
    required this.previousTooltip,
    required this.playTooltip,
    required this.pauseTooltip,
    required this.nextTooltip,
  });

  /// Where the pill sits, as fractions of the room it has to travel in: (0, 0) is the top-left
  /// corner of the canvas area, (1, 1) the bottom-right, whatever the area's size. A fraction
  /// keeps the pill in the same relative place across portrait, landscape and a resized window.
  final Offset position;
  final bool playing;

  /// False in a drawing with one frame: Previous and Next are dead and the pill is dimmed.
  final bool canStep;

  /// False with one frame left to play (hidden frames do not play, ADR 0082).
  final bool canPlay;

  /// -1 for Previous, +1 for Next. Called once for a tap and repeatedly while held.
  final void Function(int delta) onStep;
  final VoidCallback onPlayPause;

  /// The pill was dropped at this position (same fractions as [position]).
  final ValueChanged<Offset> onMoved;
  final String previousTooltip, playTooltip, pauseTooltip, nextTooltip;

  // Same button, gap and padding as the other canvas pills (editor_page.canvas.dart).
  static const double button = 34, gap = 3, padding = 3, border = 1;
  static const double width = 3 * button + 2 * gap + 2 * (padding + border);
  static const double height = button + 2 * (padding + border);

  /// The pill never touches the edge of the canvas area.
  static const double margin = 6;

  /// How far a finger travels before the press is a drag of the pill.
  static const double dragSlop = 10;

  /// How long a finger rests on Previous or Next before the step repeats, and how often.
  static const Duration holdDelay = Duration(milliseconds: 400);
  static const Duration repeatInterval = Duration(milliseconds: 120);

  /// The pill's top-left corner in an area of [area], for [position].
  static Offset topLeft(Size area, Offset position) {
    final rx = (area.width - width - 2 * margin).clamp(0.0, double.infinity);
    final ry = (area.height - height - 2 * margin).clamp(0.0, double.infinity);
    return Offset(margin + position.dx.clamp(0.0, 1.0) * rx, margin + position.dy.clamp(0.0, 1.0) * ry);
  }

  /// The inverse of [topLeft], clamped so the pill stays inside the area.
  static Offset positionOf(Size area, Offset topLeft) {
    final rx = area.width - width - 2 * margin;
    final ry = area.height - height - 2 * margin;
    return Offset(
      rx <= 0 ? 0.5 : ((topLeft.dx - margin) / rx).clamp(0.0, 1.0),
      ry <= 0 ? 0.5 : ((topLeft.dy - margin) / ry).clamp(0.0, 1.0),
    );
  }

  @override
  State<FramePill> createState() => _FramePillState();
}

class _FramePillState extends State<FramePill> {
  int? _pointer; // the one pointer the pill follows; others are ignored
  int? _pressed; // the button under it: 0 Previous, 1 Play, 2 Next; null over a gap
  Offset _downGlobal = Offset.zero;
  Offset _downTopLeft = Offset.zero;
  Offset? _dragTopLeft; // non-null while the pill is being dragged
  bool _repeated = false; // the hold already stepped, so the lift is not a tap
  Timer? _hold;
  Size _area = Size.zero;

  void _stopHold() {
    _hold?.cancel();
    _hold = null;
  }

  void _release() {
    _stopHold();
    _pointer = null;
    _pressed = null;
    _repeated = false;
  }

  @override
  void didUpdateWidget(covariant FramePill old) {
    super.didUpdateWidget(old);
    if (!widget.canStep) _stopHold(); // the frames went away mid-hold
  }

  @override
  void dispose() {
    _stopHold();
    super.dispose();
  }

  bool _enabled(int button) => button == 1 ? widget.canPlay : widget.canStep;

  // Which button a point of the pill's own box is on. The gaps and the rim belong to the
  // nearest button: at this size a miss by two pixels should still count.
  int _buttonAt(Offset local) {
    final x = local.dx - FramePill.padding - FramePill.border + FramePill.gap / 2;
    return (x / (FramePill.button + FramePill.gap)).floor().clamp(0, 2);
  }

  void _fire(int button) {
    if (!_enabled(button)) return;
    if (button == 1) {
      widget.onPlayPause();
    } else {
      widget.onStep(button == 0 ? -1 : 1);
    }
  }

  void _onDown(PointerDownEvent e) {
    if (_pointer != null) return;
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryMouseButton) return;
    _pointer = e.pointer;
    _downGlobal = e.position;
    _downTopLeft = FramePill.topLeft(_area, widget.position);
    _repeated = false;
    final button = _buttonAt(e.localPosition);
    setState(() => _pressed = button);
    _stopHold();
    if (button != 1 && widget.canStep) {
      _hold = Timer(FramePill.holdDelay, () {
        if (!mounted || _pointer == null) return;
        _repeated = true;
        _fire(button);
        _hold = Timer.periodic(FramePill.repeatInterval, (_) => _fire(button));
      });
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final by = e.position - _downGlobal;
    if (_dragTopLeft == null) {
      // A hold that is already repeating keeps repeating: the finger drifts while it rests.
      if (_repeated || by.distance < FramePill.dragSlop) return;
      _stopHold();
    }
    final max = Offset(
      (_area.width - FramePill.width - FramePill.margin).clamp(FramePill.margin, double.infinity),
      (_area.height - FramePill.height - FramePill.margin).clamp(FramePill.margin, double.infinity),
    );
    final to = _downTopLeft + by;
    setState(() {
      _pressed = null;
      _dragTopLeft = Offset(to.dx.clamp(FramePill.margin, max.dx), to.dy.clamp(FramePill.margin, max.dy));
    });
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final dropped = _dragTopLeft;
    final button = _pressed;
    final tap = dropped == null && !_repeated && button != null;
    setState(() {
      _release();
      _dragTopLeft = null;
    });
    if (dropped != null) {
      widget.onMoved(FramePill.positionOf(_area, dropped));
    } else if (tap && _enabled(button)) {
      HapticFeedback.selectionClick();
      _fire(button);
    }
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer != _pointer) return;
    final dropped = _dragTopLeft;
    setState(() {
      _release();
      _dragTopLeft = null;
    });
    // A canceled drag still leaves the pill where it was let go.
    if (dropped != null) widget.onMoved(FramePill.positionOf(_area, dropped));
  }

  Widget _button(int index, IconData icon, String tooltip) {
    final enabled = _enabled(index);
    final playing = index == 1 && widget.playing;
    final base = playing ? const Color(0xFFB0703A) : const Color(0xFF2A2D33);
    return Tooltip(
      message: tooltip,
      // A hold is the repeat (or the start of a drag), never the tooltip: the mouse's hover
      // still shows it.
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        onTap: enabled ? () => _fire(index) : null,
        child: Container(
          key: ValueKey('frame-pill-button-$index'),
          width: FramePill.button,
          height: FramePill.button,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _pressed == index && enabled ? Color.lerp(base, Colors.white, 0.18) : base,
          ),
          child: Icon(icon,
              size: 18, color: !enabled ? Colors.white24 : (playing ? Colors.white : Colors.white70)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      _area = box.biggest;
      final at = _dragTopLeft ?? FramePill.topLeft(_area, widget.position);
      return Stack(children: [
        Positioned(
          left: at.dx,
          top: at.dy,
          width: FramePill.width,
          height: FramePill.height,
          child: Listener(
            behavior: HitTestBehavior.opaque, // nothing on the pill reaches the canvas beneath
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onCancel,
            child: Opacity(
              key: const ValueKey('frame-pill-opacity'),
              // With one frame there is nothing to step through or play: the pill recedes, and
              // stays where it is so it can still be moved.
              opacity: widget.canStep ? 1.0 : 0.6,
              child: Container(
                key: const ValueKey('frame-pill'),
                padding: const EdgeInsets.all(FramePill.padding),
                decoration: BoxDecoration(
                  color: const Color(0xE0141618),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24, width: FramePill.border),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _button(0, Icons.skip_previous, widget.previousTooltip),
                  const SizedBox(width: FramePill.gap),
                  _button(1, widget.playing ? Icons.pause : Icons.play_arrow,
                      widget.playing ? widget.pauseTooltip : widget.playTooltip),
                  const SizedBox(width: FramePill.gap),
                  _button(2, Icons.skip_next, widget.nextTooltip),
                ]),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

/// The Frame pill's symbol: a one-color line drawing of the pill, shown on the Play tool's
/// chip that turns the pill on and off, in place of words (like the Draft chip's symbol).
class FramePillSymbol extends StatelessWidget {
  const FramePillSymbol({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget glyph(IconData icon) =>
        SizedBox(width: 13, height: 13, child: Icon(icon, size: 12, color: color));
    return Container(
      key: const ValueKey('frame-pill-symbol'),
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        glyph(Icons.skip_previous),
        const SizedBox(width: 1.5),
        glyph(Icons.play_arrow),
        const SizedBox(width: 1.5),
        glyph(Icons.skip_next),
      ]),
    );
  }
}
