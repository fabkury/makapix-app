part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState, a State subclass, so calling the @protected
// setState here is safe; see editor_page.text.dart.)

// The Transform box (ADR 0086): a layer's Transform effect edited on the canvas.
//
// The Effects sheet's Edit button on a Transform closes the sheet and frames the layer's
// content where the Transform shows it. A corner scales, the round knob turns, the amber
// crosshair is the pivot, and a drag anywhere else moves. The Commit pill writes the Effect
// back as one undo step, or leaves it as it was, and the sheet opens again on it.
//
// It is driven from the shell: the engine holds no Draft. While the box is open the canvas
// shows the engine's Effect preview (`PreviewEffect`, display only), and Commit is the
// `SetEffect` the sheet's sliders send. So there is no new verb, nothing new in a Journal, and
// a Replay sees one Effects change. What a Draft gets from the engine the box does here:
//
//   * it counts as the open Draft (`_hasAnyDraft`), so the Commit pill shows, and a tool
//     pick, a layer or frame change, Undo and Redo cancel it;
//   * the engine drops an Effect preview when any other verb runs. `_send` marks the box
//     stale then and `_present` shows the preview again before it reads the display;
//   * after every state refresh the box checks that its Effect is still the one it opened
//     (`_tfValidate`), and goes away without writing anything when it is not.
//
// Everything here is behind `liveLayersOn`.

// l10n-ignore-start: engine verbs and spec tokens

/// The Transform box while it is open: the Effect it edits and the gesture in flight.
class _TfBox {
  _TfBox({
    required this.layer,
    required this.index,
    required this.orig,
    required this.cur,
    required this.box,
    required this.drawn,
    required this.oneScale,
  });

  /// The layer (of the active frame) and the Effect's place in its list.
  final int layer, index;

  /// The Effect's spec in the document: what Cancel leaves, and what the box checks for.
  final String orig;

  /// The settings as edited so far.
  TfEdit cur;

  /// The layer's content: left, top, right, bottom, in canvas pixels, before the Transform.
  final (double, double, double, double) box;

  /// A layer the engine draws from its settings (a Shape, Line, Gradient or Curve layer).
  final bool drawn;

  /// A Shape, Line or Gradient layer: one scale for both axes (ADR 0072). A curve takes any
  /// Transform into its control points (ADR 0095).
  final bool oneScale;

  /// The engine dropped the preview (another verb ran): show it again before the next present.
  bool stale = false;

  /// The gesture in flight: 0 none · 1 the body (move) · 2 the knob (turn) · 3 the pivot ·
  /// 4 a corner · 5 a side · 6 a press on the degree chip that may still be a tap.
  int drag = 0;
  int handle = 0; // which corner or side
  TfEdit? start; // the settings the gesture began with
  Offset? downPos; // where the press landed, screen px
  Offset? lastCell; // the body drag's last canvas pixel
  double? typedDeg; // the angle as last typed (see angleReadout)

  TfHandles? _handles;
  TfEdit? _handlesOf;

  /// The handles of [cur], kept until it changes: the painter compares them by identity.
  TfHandles get handles {
    if (!identical(_handlesOf, cur)) {
      _handlesOf = cur;
      _handles = TfHandles(cur, box);
    }
    return _handles!;
  }
}

extension _EditorTfBox on _EditorPageState {
  /// Whether the box scales both axes by one factor: always on a figure or a gradient, else the Lock chip
  /// (the Resize tool's own, so the two agree).
  bool get _tfLock => (_tf?.oneScale ?? false) || _resizeLockRatio;

  // ---- open, preview, close ---------------------------------------------------------------------

  /// The Edit button of a Transform in the Effects sheet: open the Effect at [index] of
  /// [layer] as the Transform box. The sheet is closed by the caller. Returns whether it opened.
  bool _openTfBox(int layer, int index) {
    if (!liveLayersOn || !_engineReady) return false;
    if (_hasAnyDraft) _cancelActiveDraft(); // one Draft at a time
    if (_activeLayerIndex() != layer) _act('SetActiveLayer($layer)');
    final layers = _layerList();
    if (layer >= layers.length) return false;
    final map = layers[layer];
    if (map is Map && map['locked'] == true) return false;
    final list = layerFx(map);
    if (index >= list.length || list[index].kind != 'transform' || !list[index].on) return false;
    final cur = TfEdit.parse(list[index].spec);
    if (cur == null) return false;
    // The box frames what the layer holds. An empty layer, and one that covers the canvas and
    // more (a Gradient layer fills the gutter too), is framed by the canvas.
    final b = engine.layerBounds(engine.activeFrame, layer);
    final w = _canvasW.toDouble(), h = _canvasH.toDouble();
    var box = (0.0, 0.0, w, h);
    if (b != null && !(b.x <= 0 && b.y <= 0 && b.x + b.w >= w && b.y + b.h >= h)) {
      box = (b.x.toDouble(), b.y.toDouble(), (b.x + b.w).toDouble(), (b.y + b.h).toDouble());
    }
    if (_playing) _pause();
    setState(() {
      _tf = _TfBox(
        layer: layer,
        index: index,
        orig: list[index].spec,
        cur: cur,
        box: box,
        drawn: layerLive(map)?.engineDrawn ?? false,
        oneScale: (layerLive(map)?.engineDrawn ?? false) && !layerLive(map)!.isCurve,
      );
      _helpTopic = HelpTopic.transformBox;
      _helpSeq++;
    });
    _redraw();
    return true;
  }

  /// Show the settings as edited so far. [full] also rebuilds the tool row (its readouts).
  void _tfPreview({bool full = false}) {
    final t = _tf;
    if (t == null) return;
    t.stale = false;
    _send('PreviewEffect(${t.layer},${t.index},${t.cur.spec})', activity: false);
    _redraw(full: full, refetchSelection: false);
  }

  /// Before the display is read: the engine dropped the preview when another verb ran.
  void _tfRearm() {
    final t = _tf;
    if (t == null || !t.stale || !_engineReady) return;
    t.stale = false;
    if (t.cur.spec != t.orig) engine.run('PreviewEffect(${t.layer},${t.index},${t.cur.spec})');
  }

  /// After a state refresh: the box belongs to one Effect of the active layer. If that Effect
  /// is gone, changed, switched off or on a layer that is no longer the active one (an undo, a
  /// paste of Effects, anything the box did not do), the box goes away and writes nothing.
  void _tfValidate() {
    final t = _tf;
    if (t == null) return;
    final layers = _layerList();
    var ok = t.layer < layers.length && _activeLayerIndex() == t.layer;
    if (ok) {
      final map = layers[t.layer];
      final list = layerFx(map);
      ok = !(map is Map && map['locked'] == true) &&
          t.index < list.length &&
          list[t.index].on &&
          list[t.index].spec == t.orig;
    }
    if (!ok) {
      _tf = null;
      if (_helpTopic == HelpTopic.transformBox) _helpTopic = null;
    }
  }

  /// Close the box. [commit] writes the settings to the Effect as one undo step; otherwise
  /// the Effect stays as it was. [back] reopens the Effects sheet on it (the Commit pill);
  /// not when the box closed because the artist went somewhere else.
  void _closeTfBox({required bool commit, bool back = true}) {
    final t = _tf;
    if (t == null) return;
    final spec = t.cur.spec;
    setState(() {
      _tf = null;
      if (_helpTopic == HelpTopic.transformBox) _helpTopic = null;
    });
    _send('CancelEffectPreview()', activity: false);
    if (commit && spec != t.orig) _send('SetEffect(${t.layer},${t.index},$spec)');
    _refreshState();
    _redraw();
    if (back) _returnToEffects((layer: t.layer, index: t.index, tool: _tool));
  }

  // ---- row 1 --------------------------------------------------------------------------------------

  /// The tool row while the box is open: what the handles do not reach.
  void _tfToolOptions(List<Widget> children, AppLocalizations l10n) {
    final t = _tf!;
    void put(TfEdit next) {
      t.cur = next;
      t.typedDeg = null;
      _tfPreview(full: true);
    }

    Widget chip(String label, bool on, ValueChanged<bool> onSelected, {String? tooltip, Key? key}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            key: key,
            selected: on,
            label: Text(label),
            tooltip: tooltip,
            selectedColor: const Color(0xFF30A050),
            onSelected: onSelected,
          ),
        );

    children.add(chip(l10n.optFlipH, t.cur.flipH, (v) => put(t.cur.copyWith(flipH: v)),
        tooltip: l10n.canvasFlipH, key: const ValueKey('tf-flip-h')));
    children.add(chip(l10n.optFlipV, t.cur.flipV, (v) => put(t.cur.copyWith(flipV: v)),
        tooltip: l10n.canvasFlipV, key: const ValueKey('tf-flip-v')));
    if (!t.oneScale) {
      children.add(chip(l10n.optLock, _resizeLockRatio, (v) {
        setState(() => _resizeLockRatio = v);
        _showHelp(HelpTopic.resizeLock);
        // Locking again takes X for both axes, as in the Resize tool.
        if (v && t.cur.sx != t.cur.sy) put(t.cur.copyWith(sy: t.cur.sx));
      }, tooltip: helpTopicTooltip(l10n, HelpTopic.resizeLock), key: const ValueKey('tf-lock')));
    }
    // The scale, as a number to tap and type: one with Lock on, X and Y without.
    Widget scaleValue(String name, int milli, void Function(int) set, Key key) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InkWell(
            key: key,
            onTap: () => _editSliderValue(name, milli / 1000, 0.1, 16, (v) => set((v * 1000).round()),
                integer: false, decimals: 2),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Text('$name ${fmtFixed(milli / 1000, 2)}×',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                      decorationColor: Colors.white24)),
            ),
          ),
        );
    if (_tfLock && t.cur.sx == t.cur.sy) {
      children.add(scaleValue(l10n.optScale, t.cur.sx, (s) => put(t.cur.copyWith(sx: s, sy: s)),
          const ValueKey('tf-scale')));
    } else {
      // Locked with uneven scales (a Transform that came that way): typing one keeps the ratio.
      children.add(scaleValue('X', t.cur.sx, (s) {
        put(_tfLock ? t.cur.copyWith(sx: s, sy: (t.cur.sy * s / t.cur.sx).round()) : t.cur.copyWith(sx: s));
      }, const ValueKey('tf-scale-x')));
      children.add(scaleValue('Y', t.cur.sy, (s) {
        put(_tfLock ? t.cur.copyWith(sy: s, sx: (t.cur.sx * s / t.cur.sy).round()) : t.cur.copyWith(sy: s));
      }, const ValueKey('tf-scale-y')));
    }
    if (!t.drawn) {
      // cleanEdge resamples a pixel layer's content when it grows or turns. Such a layer is drawn
      // afresh from its settings, so it has nothing to resample.
      children.add(chip('cleanEdge', t.cur.clean, (v) { // the algorithm's name, never translated
        put(t.cur.copyWith(clean: v));
        _showHelp(HelpTopic.cleanEdge);
      }, tooltip: helpTopicTooltip(l10n, HelpTopic.cleanEdge), key: const ValueKey('tf-clean')));
    }
  }

  // ---- the handles on screen ----------------------------------------------------------------------

  // How far (screen px) a touch may land from a handle and still take it. The knob is the
  // family's (the Rotate and Resize handles use 40); the box's own handles sit closer together.
  static const double _kTfKnobGrab = 34, _kTfCornerGrab = 26, _kTfSideGrab = 22, _kTfPivotGrab = 22;

  Offset _tfScreen((double, double) p, double s, Offset off) => Offset(off.dx + p.$1 * s, off.dy + p.$2 * s);

  /// The knob's arm (screen px): past the farthest corner, so the knob never sits on the
  /// content, but no longer than keeps it in view on a deep zoom.
  double _tfArm(double s, Offset off, Size box) {
    final t = _tf!;
    final p = _tfScreen(t.handles.pivot, s, off);
    var far = 0.0;
    for (final c in t.handles.corners) {
      far = math.max(far, (_tfScreen(c, s, off) - p).distance);
    }
    return math.min(math.max(56.0, far + 30.0), math.max(56.0, box.shortestSide * 0.42));
  }

  Offset _tfKnob(double s, Offset off, Size box) {
    final t = _tf!;
    final a = t.cur.angle;
    return _tfScreen(t.handles.pivot, s, off) + Offset(math.cos(a), math.sin(a)) * _tfArm(s, off, box);
  }

  List<Widget> _tfOverlays(double vScale, Offset vOff) {
    final t = _tf;
    final box = _lastCanvasBox;
    if (t == null || box == null) return const [];
    final (px, py) = t.handles.pivot;
    final label = t.cur.sx == t.cur.sy
        ? '${fmtFixed(t.cur.sx / 1000, 2)}×'
        : '${fmtFixed(t.cur.sx / 1000, 2)}× · ${fmtFixed(t.cur.sy / 1000, 2)}×';
    return [
      CustomPaint(
        key: const ValueKey('tf-box'),
        painter: TransformBoxPainter(t.handles, vScale, vOff, showSides: !_tfLock, label: label),
        size: Size.infinite,
      ),
      // The knob and its degree chip are the Rotate handle's (cell coordinates: its center is
      // the middle of a pixel, half a pixel past the continuous pivot).
      CustomPaint(
        painter: ShapeRotateHandlePainter(Offset(px - 0.5, py - 0.5), Offset(px - 0.5, py - 0.5), t.cur.angle, vScale, vOff,
            arm: _tfArm(vScale, vOff, box), typedDeg: t.typedDeg),
        size: Size.infinite,
      ),
    ];
  }

  // ---- gestures -----------------------------------------------------------------------------------

  /// One finger on the canvas while the box is open. The nearest handle within reach takes
  /// the drag; anywhere else moves the content.
  void _beginTfDrag(Offset pos, Size box) {
    final t = _tf;
    if (t == null) return;
    final (s, off) = _view(box);
    final h = t.handles;
    var best = 1.0; // distance over reach: under 1 is a hit, the smallest wins
    var kind = 1, which = 0;
    void offer(Offset at, double reach, int k, [int i = 0]) {
      final r = (pos - at).distance / reach;
      if (r < best) {
        best = r;
        kind = k;
        which = i;
      }
    }

    final knob = _tfKnob(s, off, box);
    offer(knob, _kTfKnobGrab, 2);
    offer(rotateChipCenter(_tfScreen(h.pivot, s, off), knob), kRotateChipTapRadius, 6);
    for (var i = 0; i < 4; i++) {
      offer(_tfScreen(h.corners[i], s, off), _kTfCornerGrab, 4, i);
      if (!_tfLock) offer(_tfScreen(h.sides[i], s, off), _kTfSideGrab, 5, i);
    }
    offer(_tfScreen(h.pivot, s, off), _kTfPivotGrab, 3);
    t.drag = kind;
    t.handle = which;
    t.start = t.cur;
    t.downPos = pos;
    t.lastCell = _toCanvas(pos, box);
  }

  void _continueTfDrag(Offset pos, Size box) {
    final t = _tf;
    if (t == null || t.drag == 0) return;
    if (t.drag == 6) {
      if ((pos - t.downPos!).distance < _kHandTapSlop) return; // still a tap on the chip
      t.drag = 1; // a drag after all: it moves the content, from where it is now
      t.lastCell = _toCanvas(pos, box);
      return;
    }
    final q = _toCanvasRaw(pos, box);
    final start = t.start!;
    TfEdit next;
    switch (t.drag) {
      case 2:
        final (px, py) = start.pivotShown;
        next = start.turnedTo(math.atan2(q.dy - py, q.dx - px));
      case 3:
        next = start.pivotAt(q.dx, q.dy); // from the start: the half-pixel rounding never adds up
      case 4:
        final (hx, hy) = t.handles.cornerMade(t.handle);
        next = start.scaledBy(hx, hy, q.dx, q.dy, lock: _tfLock);
      case 5:
        final (hx, hy) = t.handles.sideMade(t.handle);
        final onX = t.handle == 1 || t.handle == 3;
        next = start.scaledBy(hx, hy, q.dx, q.dy, lock: false, onX: onX, onY: !onX);
      default:
        final p = _toCanvas(pos, box);
        final dx = (p.dx - t.lastCell!.dx).round(), dy = (p.dy - t.lastCell!.dy).round();
        if (dx == 0 && dy == 0) return;
        t.lastCell = p;
        next = t.cur.movedBy(dx, dy);
    }
    if (next.spec == t.cur.spec) return;
    t.cur = next;
    t.typedDeg = null;
    _tfPreview();
  }

  /// The finger lifted, or ([cancel]) a second finger took over for a pinch: the settings stay
  /// where they got to, awaiting the Commit pill. [revert] (Esc, Undo mid-drag) puts back what
  /// the gesture began with.
  void _endTfDrag({bool cancel = false, bool revert = false}) {
    final t = _tf;
    if (t == null || t.drag == 0) return;
    final wasChipTap = t.drag == 6 && !cancel && !revert;
    if (revert && t.start != null) t.cur = t.start!;
    t.drag = 0;
    t.start = null;
    t.downPos = null;
    t.lastCell = null;
    if (wasChipTap) {
      _editTfAngle();
      return;
    }
    _tfPreview(full: true); // the tool row's readouts catch up
  }

  /// A tap on the degree chip: type the angle.
  Future<void> _editTfAngle() async {
    final t = _tf;
    if (t == null) return;
    final ctrl = TextEditingController(text: angleReadout(t.cur.angle, typedDeg: t.typedDeg));
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    final deg = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.optAngle),
        content: TextField(
          key: const ValueKey('angle-entry'),
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          // As the Rotate handle's own entry (`_editAngle`).
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^-?\d{0,9}([.,]\d?)?'))],
          decoration: const InputDecoration(suffixText: '°'),
          onSubmitted: (s) => Navigator.pop(ctx, parseAngleEntry(s)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, parseAngleEntry(ctrl.text)), child: Text(ctx.l10n.commonOk)),
        ],
      ),
    );
    if (deg == null || !mounted || !identical(_tf, t)) return; // the box went away under the dialog
    t.cur = t.cur.turnedTo(deg * math.pi / 180, whole: false);
    t.typedDeg = deg;
    _tfPreview(full: true);
  }
}
// l10n-ignore-end
