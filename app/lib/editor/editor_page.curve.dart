part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState, a State subclass, so calling the @protected
// setState here is safe; see editor_page.text.dart.)

// The Curve tool (ADR 0094; CONTEXT.md "Curve vocabulary").
//
// The shell owns the curve while it is a Draft: its points, their arms, and what each touch
// does (curve_shape.dart holds the geometry). The engine only ever receives a finished chain:
//   * `CurveDraft` / `CurveDraftCancel` while the Draft is open: a display-only preview the
//     Journal drops (JournalRecorder);
//   * one self-contained `CurveStamp` at commit: the single journal line a curve leaves;
//   * or one `CurveKeepLive` (ADR 0095): the curve kept as a Curve layer, or written back to
//     the Curve layer it was opened from.
//
// 'Curve' is a shell-only tool id (like 'Text'): the engine has no such ToolKind and is never
// sent `SelectTool(Curve)`.
//
// One rule covers the canvas: a tap adds, a drag moves.
//   * empty canvas: a tap adds the next point, a drag moves the whole curve;
//   * the curve:    a tap adds a point there, a drag pulls that stretch;
//   * a point:      a tap selects it (the Point pill), a drag moves it;
//   * the green start of an open curve: a tap closes the loop.

enum _CurveGrab { start, point, arm, stretch, whole }

/// What one touch on the canvas holds, from touch to lift.
class _CurveDrag {
  _CurveDrag(this.grab, this.down, this.before, this.beforeSel,
      {this.index = 0, this.side = 0, this.t = 0.5, this.rawT = 0.5});
  _CurveGrab grab;
  final Offset down; // where the touch landed, in screen px
  final CurveShape? before; // the curve before the touch: what Undo and a second finger restore
  final int? beforeSel;
  int index; // the point, or the stretch
  final int side; // the arm's side
  final double t; // where a stretch is pulled
  final double rawT; // where exactly it was touched: a tap adds its point there
  CurveShape? from; // the curve the drag is measured from; null = [before]
  bool fresh = false; // the point under the finger was added by this touch
  bool moved = false;
  bool joins = false; // an end held over the other one: lifting closes the loop
  // Slow (ADR 0020): finger travel per travel of what is held, read once when the touch lands.
  // 1 = not geared.
  double gear = 1.0;
}

/// How near a touch must land to hold the curve itself, in screen px.
const double _kCurveGrab = 20.0;

/// How near one end must come to the other to close the loop, in screen px.
const double _kCurveJoin = 20.0;

extension _EditorCurve on _EditorPageState {
  // ---- the Draft's lifecycle ---------------------------------------------------------------------

  /// Hand the engine the Draft for its preview. A preview verb: nothing here reaches the
  /// Journal or re-arms the autosave.
  void _syncCurveDraft({bool full = true}) {
    final c = _curve;
    _send(c == null ? 'CurveDraftCancel()' : 'CurveDraft(${_curveChain(c)})', activity: false);
    _redraw(full: full, refetchSelection: false);
  }

  /// The chain of [c] as the engine takes it. A layer that was opened and not changed yet gives
  /// back its own: after a turn its points lie between the steps the arms are worked out in.
  String _curveChain(CurveShape c) => identical(c, _curveKept?.shape) ? _curveKept!.chain : c.dslArgs;

  String _curveNodes(CurveShape c) => identical(c, _curveKept?.shape) ? _curveKept!.nodes : c.nodeDigits;

  void _dropCurve() {
    _curve = null;
    _curveKept = null;
    _curveUndo.clear();
    _curveSel = null;
    _curveLast = 0;
    _curveDrag = null;
  }

  /// Commit the curve: one `CurveStamp` (one undo step, one journal line). On a hidden or
  /// locked layer the Draft stays open and the editor says why. Over a Live layer the engine
  /// draws it on a new layer above (ADR 0073). With [live], and for a curve opened from a Curve
  /// layer, the curve stays a curve (ADR 0095).
  void _commitCurve({bool live = false}) {
    final c = _curve;
    if (c == null) return;
    final inPlace = _liveEditOpen && (_activeLive?.isCurve ?? false);
    if (live || inPlace) {
      if (inPlace && _activeLayerMap?['locked'] == true) {
        _toast(context.l10n.refuseLayerLocked);
        return;
      }
      final layers = _layerList().length;
      _act('CurveKeepLive(${_curveNodes(c)},${_curveChain(c)})');
      if (!inPlace && _layerList().length == layers) {
        _syncCurveDraft(); // refused (the layer cap), and the engine has said why: nothing is lost
        return;
      }
      setState(_dropCurve);
      _endLiveEdit();
      _redraw();
      _revealActiveLayerAfterLayout();
      return;
    }
    final above = _activeLive != null;
    final hidden = (_activeLayerMap ?? const {})['visible'] == false;
    if (above ? hidden : !_activeLayerEditable) {
      _toast(context.l10n.textLayerLocked);
      return;
    }
    final stamp = 'CurveStamp(${c.dslArgs})';
    setState(_dropCurve);
    _act(stamp); // the stamp drops the engine's draft itself
    if (above) _revealActiveLayerAfterLayout();
  }

  /// Discard the curve. A Curve layer under edit stays as it was.
  void _cancelCurve() {
    if (_curve == null) return;
    setState(_dropCurve);
    _syncCurveDraft();
    if (!_liveReopening && _liveEditOpen) {
      _endLiveEdit();
      _redraw();
    }
  }

  /// Undo inside the Draft takes back its latest change; the first one ends the Draft.
  void _undoCurve() {
    if (_curve == null) return;
    final (shape, sel) = _curveUndo.isEmpty ? (null, null) : _curveUndo.removeLast();
    if (shape == null) {
      _cancelCurve();
      return;
    }
    setState(() {
      _curveDrag = null;
      _curve = shape;
      _curveSel = sel;
    });
    _syncCurveDraft();
  }

  /// One change made by a button.
  void _editCurve(CurveShape Function(CurveShape c) f, {bool keepSel = false}) {
    final c = _curve;
    if (c == null) return;
    setState(() {
      _curveUndo.add((c, _curveSel));
      _curve = f(c);
      if (!keepSel) _curveSel = null;
    });
    _syncCurveDraft();
  }

  // ---- what is on the canvas ---------------------------------------------------------------------

  /// The points whose arms show: both of a single curve, else only the one touched last, so a
  /// small drawing is not buried under them.
  List<int> get _curveArmed {
    final c = _curve;
    if (!_curveArms || c == null) return const [];
    if (c.length == 2 && !c.closed) return const [0, 1];
    return [(_curveSel ?? _curveLast).clamp(0, c.length - 1)];
  }

  bool get _curveCanClose => _curve != null && !_curve!.closed && _curve!.length > 2;

  /// The point the Point pill acts on; null hides the pill.
  int? get _curvePillPoint {
    final c = _curve, sel = _curveSel;
    if (!_isCurveTool || c == null || sel == null || _curveDrag != null) return null;
    return sel < c.length && c.length > 2 ? sel : null;
  }

  // ---- Point pill: over the canvas's top-right corner ----
  Widget _pointPill(int i) {
    final l10n = context.l10n;
    final c = _curve!;
    final corner = c.nodes[i].join == CurveJoin.corner;
    return _canvasPill(key: const ValueKey('point-pill'), children: [
      if (!c.isEnd(i)) ...[
        KeyedSubtree(
          key: const ValueKey('point-corner'),
          child: _selMenuButton(Icons.expand_less, helpTopicTooltip(l10n, HelpTopic.curveCorner), () {
            _editCurve((c) => c.cornerToggled(i), keepSel: true);
            _showHelp(HelpTopic.curveCorner);
          },
              color: corner ? const Color(0xFF30A050) : const Color(0xFF2A2D33),
              iconColor: corner ? Colors.white : Colors.white70),
        ),
        const SizedBox(width: 3),
      ],
      KeyedSubtree(
        key: const ValueKey('point-delete'),
        child: _selMenuButton(Icons.delete_outline, l10n.curveDeletePoint, () {
          _curveLast = math.max(0, i - 1);
          _editCurve((c) => c.without(i));
        }),
      ),
    ]);
  }

  /// Which words the help band shows: what the curve can do next.
  String get _curveTipId {
    final c = _curve;
    if (c == null) return 'Curve'; // l10n-ignore: tip ids
    if (c.closed) return 'CurveLoop'; // l10n-ignore: tip ids
    return c.length > 2 ? 'CurveClose' : 'CurveDraft'; // l10n-ignore: tip ids
  }

  List<Widget> _curveOverlays(double vScale, Offset vOff) {
    final c = _curve;
    if (c == null) return const [];
    return [
      CustomPaint(
        painter: CurveDraftPainter(_curveVia == null ? c : c.mapped(_curveOut), vScale, vOff,
            armed: _curveArmed,
            selected: _curveSel,
            grows: _curveDrag?.grab != _CurveGrab.point,
            joining: _curveDrag?.joins ?? false),
        size: Size.infinite,
      ),
    ];
  }

  // ---- canvas gestures (routed from _beginDraw / _continueDraw / _endDraw / _cancelDraw) ----------

  // A Curve layer under edit may be shown through a Transform (ADR 0076): its handles are drawn
  // and touched where the Transform shows them, and a drag is read back through it.
  FxTransform? get _curveVia => _liveEditOpen && _curveDraftOpen ? _layerTransform : null;

  /// Where the curve's point [c] is shown.
  Offset _curveOut(Offset c) {
    final via = _curveVia;
    if (via == null) return c;
    final (x, y) = via.applyCell(c.dx, c.dy);
    return Offset(x, y);
  }

  /// The curve's point that is shown at [c].
  Offset _curveIn(Offset c) {
    final via = _curveVia;
    if (via == null) return c;
    final (x, y) = via.unapplyCell(c.dx, c.dy);
    return Offset(x, y);
  }

  /// The move of the curve that is seen as the move [d].
  Offset _curveInBy(Offset d) {
    final via = _curveVia;
    if (via == null) return d;
    final (x, y) = via.unapplyVec(d.dx, d.dy);
    return Offset(x, y);
  }

  // The curve counts whole cells from pixel centers; the canvas, from pixel corners.
  Offset _curveAt(Offset pos, Size box) => _curveIn(_toCanvasRaw(pos, box) - const Offset(0.5, 0.5));
  Offset _curveCell(Offset p) => _clampGenerous(Offset(p.dx.roundToDouble(), p.dy.roundToDouble()));

  // A new or dragged end, held by Constrain around the point it is joined to (ADR 0050), along
  // the directions that are seen.
  Offset _curvePlace(Offset p, Offset anchor) => _curveCell(
      _curveIn(constrainEndpoint(_curveOut(anchor), _curveOut(p), _endpointConstrain, pixelSpan: true)));

  void _beginCurve(Offset pos, Size box) {
    final (s, off) = _view(box);
    final c = _curve;
    Offset screen(Offset made) {
      final p = _curveOut(made);
      return Offset(off.dx + (p.dx + 0.5) * s, off.dy + (p.dy + 0.5) * s);
    }

    _CurveDrag hold(_CurveGrab g, {int index = 0, int side = 0, double t = 0.5, double rawT = 0.5}) =>
        _CurveDrag(g, pos, c, _curveSel, index: index, side: side, t: t, rawT: rawT);
    if (c == null) {
      setState(() {
        _curveDrag = hold(_CurveGrab.start);
        _curve = CurveShape([CurveNode(_curveCell(_curveAt(pos, box)))]);
        _curveLast = 0;
      });
      _syncCurveDraft();
      return;
    }
    // The nearest point or arm in reach wins.
    var best = double.infinity;
    _CurveDrag? held;
    void offer(Offset at, double reach, _CurveDrag Function() make) {
      final d = (pos - at).distance;
      if (d <= reach && d < best) {
        best = d;
        held = make();
      }
    }

    for (var i = 0; i < c.length; i++) {
      offer(screen(c.nodes[i].p), c.isEnd(i) ? handleGrabRadius(s) : polyCornerGrabRadius(s),
          () => hold(_CurveGrab.point, index: i));
    }
    for (final i in _curveArmed) {
      for (final side in const [-1, 1]) {
        final v = c.arm(i, side);
        if (v != null) {
          offer(screen(c.nodes[i].p + v), kCurveArmRadius + 8, () => hold(_CurveGrab.arm, index: i, side: side));
        }
      }
    }
    if (held == null) {
      // Then the curve itself: as near as a fingertip, or anywhere on a wide one.
      final reach = math.max(_kCurveGrab, _lineWidth * s / 2);
      var at = 0.0;
      var on = -1;
      for (var i = 0; i < c.stretches; i++) {
        final b = c.stretch(i);
        for (var k = 0; k <= 64; k++) {
          final d = (pos - screen(CurveShape.bezierAt(b, k / 64))).distance;
          if (d <= reach && d < best) {
            best = d;
            on = i;
            at = k / 64;
          }
        }
      }
      if (on >= 0) {
        // Clear of the very ends, where a pull would throw the arm far; the middle catches, so
        // an arch pulled there is even.
        final t = at.clamp(0.15, 0.85).toDouble();
        held = hold(_CurveGrab.stretch,
            index: on, t: (t - 0.5).abs() < 0.06 ? 0.5 : t, rawT: at.clamp(0.1, 0.9).toDouble());
      }
    }
    final g = held ?? hold(c.length == 1 ? _CurveGrab.start : _CurveGrab.whole);
    // Slow gears every drag of a curve that is there: a point, an arm, a pull, the whole curve.
    // The drag that places a new curve's second point stays 1:1, as with a new Line.
    if (_slowDrafts && g.grab != _CurveGrab.start) g.gear = draftGearDivisor(s);
    setState(() => _curveDrag = g);
  }

  void _continueCurve(Offset pos, Size box) {
    final g = _curveDrag, now = _curve;
    if (g == null || now == null) return;
    if (!g.moved) {
      // The finger itself, never the geared travel: Slow must not turn a short drag into a tap.
      if ((pos - g.down).distance <= _kHandTapSlop) return; // still a tap
      g.moved = true;
      if (g.grab == _CurveGrab.start) {
        // A drag from the first point carries the second one.
        g
          ..grab = _CurveGrab.point
          ..index = 1
          ..fresh = true
          ..from = now.grown(_curveAt(g.down, box));
      }
    }
    final from = g.from ?? g.before!;
    final (s, _) = _view(box);
    final seen = (pos - g.down) / (s * g.gear);
    final d = _curveInBy(seen);
    final held = _curveInBy(constrainTotal(seen, _moveConstrain));
    // The engine holds a fresh curve's arms to two canvases; a Curve layer's reach much further.
    final wf = engine.width.toDouble(), hf = engine.height.toDouble();
    final arms = _liveEditOpen
        ? const Rect.fromLTRB(-kCurveKeptMax, -kCurveKeptMax, kCurveKeptMax, kCurveKeptMax)
        : Rect.fromLTRB(-2 * wf, -2 * hf, 3 * wf, 3 * hf);
    final CurveShape next;
    switch (g.grab) {
      case _CurveGrab.start:
        return;
      case _CurveGrab.point:
        final i = g.index, n = from.length;
        final p = from.nodes[i].p;
        g.joins = false;
        Offset q;
        if (from.isEnd(i) && n > 1) {
          q = _curvePlace(p + d, from.nodes[i == 0 ? 1 : i - 1].p);
          final other = from.nodes[i == 0 ? n - 1 : 0].p;
          // Under Slow the end comes on 1/gear as fast, so the reach shrinks with it: crossing
          // it costs the finger the same travel, and the end can still be put down close by.
          if (n > 2 && (_curveOut(q) - _curveOut(other)).distance * s < _kCurveJoin / g.gear) {
            q = other;
            g.joins = true;
          }
        } else {
          q = _curveCell(p + held);
        }
        next = from.withPoint(i, q);
        _curveLast = i;
        if (!g.fresh) _curveSel = i;
      case _CurveGrab.arm:
        next = from.withArm(g.index, g.side, from.arm(g.index, g.side)! + d).armsWithin(arms);
        _curveSel = g.index;
      case _CurveGrab.stretch:
        next = from.pulled(g.index, g.t, held).armsWithin(arms);
        _curveSel = null;
      case _CurveGrab.whole:
        final (lo, hi) = from.corners;
        final (dx, dy) = _rigidDelta(Offset(held.dx.roundToDouble(), held.dy.roundToDouble()), lo, hi);
        next = from.moved(Offset(dx, dy));
    }
    setState(() => _curve = next);
    _syncCurveDraft(full: false);
  }

  void _endCurve(Size? box) {
    final g = _curveDrag;
    var c = _curve;
    if (g == null || c == null) return;
    var changed = g.moved || g.before == null;
    if (g.moved) {
      if (g.joins) {
        c = c.endsJoined(g.index);
        _curveSel = null;
        _curveLast = 0;
      }
    } else {
      switch (g.grab) {
        case _CurveGrab.point:
          if (g.index == 0 && _curveCanClose) {
            c = c.withClosed(true);
            _curveSel = null;
            changed = true;
          } else {
            _curveSel = _curveSel == g.index ? null : g.index;
          }
          _curveLast = g.index;
        case _CurveGrab.stretch:
          if (c.length < kCurveMaxPoints) {
            c = c.split(g.index, g.rawT);
            _curveSel = _curveLast = g.index + 1;
            changed = true;
          }
        case _CurveGrab.start || _CurveGrab.whole:
          _curveSel = null;
          if (g.before != null && !c.closed && c.length < kCurveMaxPoints && box != null) {
            final p = _curvePlace(_curveAt(g.down, box), c.nodes.last.p);
            if (p != c.nodes.last.p) {
              c = c.grown(p);
              _curveLast = c.length - 1;
              changed = true;
            }
          }
        case _CurveGrab.arm:
          break;
      }
    }
    final shape = c;
    setState(() {
      _curveDrag = null;
      if (changed) _curveUndo.add((g.before, g.beforeSel));
      _curve = shape;
    });
    _syncCurveDraft();
  }

  // A second finger (a pan or a zoom) takes the touch over: the curve is as it was before it.
  void _cancelCurveGesture() {
    final g = _curveDrag;
    if (g == null) return;
    setState(() {
      _curveDrag = null;
      _curve = g.before;
      _curveSel = g.beforeSel;
    });
    _syncCurveDraft();
  }

  // ---- row 1 -------------------------------------------------------------------------------------

  void _buildCurveOptions(List<Widget> children) {
    final l10n = context.l10n;
    Widget chip(String key, String label, bool on, HelpTopic topic, ValueChanged<bool>? set) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            key: ValueKey(key),
            selected: on,
            label: Text(label),
            tooltip: helpTopicTooltip(l10n, topic),
            selectedColor: const Color(0xFF30A050),
            onSelected: set == null
                ? null
                : (v) {
                    set(v);
                    _showHelp(topic);
                  },
          ),
        );
    final c = _curve;
    children
      ..add(chip('curve-arms', l10n.optArms, _curveArms, HelpTopic.curveArms,
          (v) => setState(() => _curveArms = v)))
      ..add(chip('curve-loop', l10n.optLoop, c?.closed ?? false, HelpTopic.curveLoop,
          c == null || c.length < 2 ? null : (v) => _editCurve((c) => c.withClosed(v))));
  }
}
