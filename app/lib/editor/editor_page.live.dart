part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState, a State subclass, so calling the @protected
// setState here is safe; see editor_page.text.dart.)

// Live layers and Effects in the shell (ADR 0064; docs/live-layers/DESIGN.md).
//
// The engine owns the rules (`crates/engine/src/session/live.rs`, `session/effects.rs`); this
// file is the four places the artist meets them:
//   * the Commit pill's third button, Keep live;
//   * reopening a Live layer as a Draft of its tool (the layer sheet's Edit button, or picking
//     the tool while the layer is active). Only a Draft opened this way edits the layer; one
//     drawn fresh over a Live layer goes on a new layer above it (ADR 0073);
//   * the redraw of Text and Emoji layers after a file opens (the shell draws those kinds);
//   * the Effects sheet, and the Gradient overlay it opens as a Draft of the Gradient tool
//     (ADR 0075). The Transform it opens as a box on the canvas is editor_page.tfbox.dart
//     (ADR 0086).
// Everything here is behind `liveLayersOn`.

// l10n-ignore-start: engine verbs and spec tokens

/// What an in-place edit of a Live layer changed in the tools, to put back when it ends.
typedef _LiveRestore = void Function();

extension _EditorLive on _EditorPageState {
  // ---- what the active layer is ---------------------------------------------------------------

  Map<String, dynamic>? get _activeLayerMap {
    final layers = _layerList();
    final i = _activeLayerIndex();
    return (i >= 0 && i < layers.length && layers[i] is Map<String, dynamic>) ? layers[i] as Map<String, dynamic> : null;
  }

  /// The active layer's Live entry, or null on a Pixel layer or with the feature off.
  LiveInfo? get _activeLive => liveLayersOn ? layerLive(_activeLayerMap) : null;

  bool get _hasSelection => _selectionEdges.isNotEmpty;

  // ---- handles on a layer that is shown through a Transform (ADR 0076) --------------------------
  //
  // A Draft is kept in the layer's own coordinates, and a Transform effect shows the layer
  // somewhere else. So the handles are drawn where the Transform puts them, and a touch is read
  // back through it: what the artist drags is what moves.

  /// The Transform the active layer is shown through: the first one that is on, as the engine
  /// picks it. Null without one, and for one that changes nothing.
  FxTransform? get _layerTransform {
    if (!liveLayersOn) return null;
    String? spec;
    for (final e in layerFx(_activeLayerMap)) {
      if (e.on && e.kind == 'transform') {
        spec = e.spec;
        break;
      }
    }
    if (spec != _layerTfSpec) {
      _layerTfSpec = spec;
      final t = spec == null ? null : FxTransform.parse(spec);
      _layerTf = (t == null || t.isIdentity || t.det.abs() < 1e-9) ? null : t;
    }
    return _layerTf;
  }

  /// The Transform the open figure or gradient Draft is shown through: the layer's, while the
  /// Draft is that layer under edit. A Draft drawn fresh is not on the layer yet, and a
  /// Gradient overlay under edit is one of its Effects.
  FxTransform? get _shapeVia => (_liveEditOpen && _fxEdit == null && _isDraftTool && _hasShapeDraft) ? _layerTransform : null;

  /// The Transform an open Angle or Scale Draft is shown through. Not in Frame scope (every
  /// layer has its own) and not with a selection (the marquee is not transformed).
  FxTransform? _draftVia({required bool rotate}) =>
      ((rotate ? _rotateFrame : _resizeFrame) || _hasSelection) ? null : _layerTransform;

  /// Whether the open Angle Draft turns a figure's own angle (ADR 0072), which a Transform
  /// adds to; any other layer's Draft is a turn of its pixels.
  bool get _rotDraftOwnAngle => _activeLive?.engineDrawn ?? false;

  /// The canvas position (sub-pixel) of the layer's own content under the screen point [pos].
  Offset _madeRaw(Offset pos, Size box, FxTransform? via) {
    final r = _toCanvasRaw(pos, box);
    if (via == null) return r;
    final (x, y) = via.unapply(r.dx, r.dy);
    return Offset(x, y);
  }

  /// As [_madeRaw], the pixel.
  Offset _madeCell(Offset pos, Size box, FxTransform? via) {
    if (via == null) return _toCanvas(pos, box);
    final r = _madeRaw(pos, box, via);
    return Offset(r.dx.floorToDouble(), r.dy.floorToDouble());
  }

  /// Where the pixel-index position [c] of the layer's own content is shown.
  Offset _shownCell(Offset c, FxTransform? via) {
    if (via == null) return c;
    final (x, y) = via.apply(c.dx + 0.5, c.dy + 0.5);
    return Offset(x - 0.5, y - 0.5);
  }

  /// The pixel-index position of the layer's own content that is shown at [c].
  Offset _madeOfShownCell(Offset c, FxTransform? via) {
    if (via == null) return c;
    final (x, y) = via.unapply(c.dx + 0.5, c.dy + 0.5);
    return Offset(x - 0.5, y - 0.5);
  }

  /// The open figure Draft as it is shown: its two handles, its angle, and its apex skew.
  /// [exact] says whether these are the figure the engine draws (it took the Transform into
  /// the figure's settings); otherwise the pixels are resampled and the handles sit where the
  /// Transform sends them.
  ({Offset a, Offset b, double rot, double tip, bool exact}) get _shownShape {
    final via = _shapeVia;
    if (via == null) return (a: _shapeA!, b: _shapeB!, rot: _shapeRot, tip: _triTip, exact: true);
    final f = via.foldEnds(_shapeA!.dx.toInt(), _shapeA!.dy.toInt(), _shapeB!.dx.toInt(), _shapeB!.dy.toInt(),
        points: _tool != 'Shape', rotMrad: (_shapeRot * 1000).round());
    return (
      a: Offset(f.ax, f.ay),
      b: Offset(f.bx, f.by),
      rot: via.shownRot(_shapeRot),
      tip: via.flipH != via.flipV ? -_triTip : _triTip,
      exact: via.fitsFigure,
    );
  }

  /// The angle the Rotate tool's handle and readout show for the open Angle Draft.
  double get _rotShownAngle {
    final via = _draftVia(rotate: true);
    if (via == null) return _rotDraftAngle;
    return _rotDraftOwnAngle ? via.shownRot(_rotDraftAngle) : via.shownTurn(_rotDraftAngle);
  }

  /// The Angle Draft's own angle for the shown angle [theta]: the inverse of [_rotShownAngle].
  double _rotMadeAngle(double theta) {
    final via = _draftVia(rotate: true);
    if (via == null) return theta;
    return _rotDraftOwnAngle ? via.madeRot(theta) : via.shownTurn(theta);
  }

  // ---- Keep live --------------------------------------------------------------------------------

  /// Whether a Live layer is open for editing: the Draft in hand was opened from the active
  /// layer's settings (`_reopenActiveLive`), and its commit writes back to that layer. Any
  /// other Draft over a Live layer is something new (ADR 0073).
  bool get _liveEditOpen => _liveRestore != null;

  /// Whether the pending Draft can be kept live. A Draft opened from a Live layer is that
  /// layer being edited, and Commit already writes it back: no third button then. A Draft
  /// that would become an Effect has none while a selection exists or in Frame scope (an Effect
  /// covers its whole layer), and neither has a gradient Draft while a selection exists (a
  /// Gradient layer fills the canvas, ADR 0074).
  bool get _canKeepLive {
    if (!liveLayersOn || _tf != null) return false; // the Transform box edits an Effect that is live already
    final live = _activeLive;
    if (_isDraftTool && _hasShapeDraft) {
      if (_tool == 'Gradient') return !_hasSelection && !_liveEditOpen;
      return !_liveEditOpen;
    }
    if (_isTextTool && _text != null) return !_liveEditOpen && _text!.layout.mask != null;
    if (_isEmojiTool && _emoji != null) return !_liveEditOpen;
    if (_curveDraftOpen) return !_liveEditOpen; // a Curve layer (ADR 0095)
    // On a layer the engine draws these two Drafts change the layer's own settings
    // (ADR 0072, 0074, 0095): Commit already keeps it live.
    final figure = live?.engineDrawn ?? false;
    if (_tool == 'Rotate' && _hasRotateDraft) return !_rotateFrame && !_hasSelection && !figure;
    if (_tool == 'Resize' && _hasResizeDraft) return !_resizeFrame && !_hasSelection && !figure;
    if (_tool == 'HsvShift' && _hasHsvDraft) return !_hsvFrame && !_hasSelection;
    if (_tool == 'BrightnessContrast' && _hasBcDraft) return !_bcFrame && !_hasSelection;
    if (_tool == 'Levels' && _hasLevelsDraft) return !_lvFrame && !_hasSelection;
    return false;
  }

  /// The Commit pill's third button.
  void _keepLiveActiveDraft() {
    if (!_canKeepLive) return;
    if (_isDraftTool && _hasShapeDraft) {
      // A gradient Draft becomes a Gradient layer (ADR 0074). `GradientKeepLive()`, which made
      // a Gradient overlay of it, is no longer sent; the engine keeps it for old journals.
      _send('ShapeKeepLive()');
      setState(() {
        _shapeA = null;
        _shapeB = null;
        _shapeDrag = 0;
        _shapeRot = 0;
        _triTip = 0;
      });
      _refreshState();
      _redraw();
      _revealActiveLayerAfterLayout();
    } else if (_isTextTool && _text != null) {
      _commitText(live: true);
    } else if (_isEmojiTool && _emoji != null) {
      _commitEmoji(live: true);
    } else if (_curveDraftOpen) {
      _commitCurve(live: true);
    } else if (_tool == 'Rotate') {
      _send('RotateDraftKeepLive()');
      _rotateDragging = false;
      _refreshState();
      _redraw();
    } else if (_tool == 'Resize') {
      _send('ScaleDraftKeepLive()');
      _resizeDragging = false;
      _refreshState();
      _redraw();
    } else if (_tool == 'HsvShift') {
      _send('SetHsvShift($_hsvH, $_hsvS, $_hsvV)');
      _act('HsvKeepLive()');
      _resetHsvDraft();
    } else if (_tool == 'BrightnessContrast') {
      _send('SetBrightnessContrast(${_bcBright.round()}, ${1.0 + _bcContrast / 100})');
      _act('BcKeepLive()');
      _resetBcDraft();
    } else if (_tool == 'Levels') {
      _send('SetLevels($_lvLow, $_lvGammaTh, $_lvHigh)');
      _act('LevelsKeepLive()');
      _resetLevelsDraft();
    }
  }

  /// The settings a Text layer keeps for the open Draft [d].
  HeldText _liveTextOf(_TextDraft d) => HeldText(
        words: _textCtrl.text,
        font: _textFontId ?? '',
        align: _textAlign.index,
        letter: _textLetterSp,
        line: _textLineSp,
        wrap: d.wrap,
        color: _hex(_primary),
        dx: d.layout.maskX * _textSize,
        dy: d.layout.maskY * _textSize,
        size: _textSize,
      );

  /// `MaskKeepLive(…)` for the open Text Draft, or null when it has no ink.
  String? _textKeepLiveDsl(_TextDraft d) {
    final m = d.layout.mask;
    if (m == null) return null;
    final t = _liveTextOf(d);
    return 'MaskKeepLive(${_textMaskArgs(d, m)},${t.color},${t.dataHex}$_textScaleArg)';
  }

  /// `SpriteKeepLive(…)` for the open Emoji Draft.
  String _emojiKeepLiveDsl(_EmojiDraft d) => 'SpriteKeepLive(${d.dslArgs},${HeldEmoji(_emojiId ?? '', d.scale).dataHex})';

  // ---- reopening a Live layer -------------------------------------------------------------------

  /// End an in-place edit: put the tools back as they were before the layer was opened, and
  /// tell the engine the layer is no longer under edit (a commit has told it already).
  void _endLiveEdit() {
    final r = _liveRestore;
    _fxEdit = null; // whoever takes the artist back to the Effects sheet read it first
    if (r == null) return;
    _liveRestore = null;
    _send('LiveEditEnd()');
    r();
  }

  /// Reopen the active layer as a Draft of its tool, if it is a Live layer the tool in hand
  /// (or [forceTool]) edits. Returns whether a Draft was opened.
  Future<bool> _reopenActiveLive({bool selectTool = false}) async {
    final live = _activeLive;
    final map = _activeLayerMap;
    if (live == null || map == null) return false;
    if (map['locked'] == true) {
      if (selectTool) _toast(context.l10n.refuseLayerLocked);
      return false;
    }
    switch (live.kind) {
      case 'shape' || 'line':
        final s = LiveShape.parse(live.spec);
        if (s == null) return false;
        final tool = s.kind == 'Line' ? 'Line' : 'Shape';
        if (!selectTool && _tool != tool) return false;
        _openFigure(s, tool);
        return true;
      case 'gradient':
        final g = LiveGradient.parse(live.spec);
        if (g == null || g.colors.length < 2) return false;
        if (!selectTool && _tool != 'Gradient') return false;
        _openGradient(g);
        return true;
      case 'curve':
        final c = LiveCurve.parse(live.spec);
        if (c == null || (!selectTool && _tool != 'Curve')) return false;
        _openCurve(c);
        return true;
      case 'text':
        if (!selectTool && _tool != 'Text') return false;
        final h = HeldSpec.parse(live.spec);
        final t = h == null ? null : HeldText.of(h.data);
        if (h == null || t == null) return false;
        return _openHeldText(h, t);
      case 'emoji':
        if (!selectTool && _tool != 'Emoji') return false;
        final h = HeldSpec.parse(live.spec);
        final e = h == null ? null : HeldEmoji.of(h.data);
        if (h == null || e == null) return false;
        return _openHeldEmoji(h, e);
    }
    return false;
  }

  void _openFigure(LiveShape s, String tool) => _openDrawn(tool, s.look, shape: s, () {
        setState(() {
          _shapeA = Offset(s.ax.toDouble(), s.ay.toDouble());
          _shapeB = Offset(s.bx.toDouble(), s.by.toDouble());
          _shapeRot = s.rotMrad / 1000;
          _triTip = s.tipMilli / 1000;
          _shapeDrag = 0;
        });
        _pushShape();
        _send('LiveEdit()'); // this Draft is the layer under edit, not a new figure (ADR 0073)
        _redraw();
      });

  /// Open a Curve layer as a Draft of the Curve tool (ADR 0095), its points, arms and corners as
  /// they were kept.
  void _openCurve(LiveCurve k) => _openDrawn('Curve', k.look, () {
        final shape = CurveShape.kept(k.nodes, k.chain);
        setState(() {
          _curve = shape;
          _curveKept = (shape: shape, nodes: k.nodes, chain: k.chain.join(','));
          _curveUndo.clear();
          _curveSel = null;
          _curveLast = 0;
        });
        _send('LiveEdit()'); // as `_openFigure`
        _syncCurveDraft();
      });

  /// Open a layer the engine draws with one color as a Draft of [tool]: the tool takes the
  /// layer's settings ([look], and [shape]'s kind and fill), [place] puts the Draft on the canvas,
  /// and the artist's own settings come back when the edit ends.
  void _openDrawn(String tool, LiveLook look, VoidCallback place, {LiveShape? shape}) {
    _endLiveEdit(); // an edit still open gives its tools back first: `prev` must be the artist's own
    final prev = (
      primary: _primary,
      previous: _previousPrimary,
      fill: _shapeFill,
      lw: _lineWidth,
      aa: _aa,
      sym: _symMode,
      ax: _symAx,
      ay: _symAy,
      wrap: _wrapMode,
      kind: _shapeKind,
    );
    _liveReopening = true;
    try {
      setState(() {
        if (tool == 'Shape') _shapeKind = shape!.kind;
        if (shape != null) _shapeFill = shape.fill;
        _lineWidth = look.lineWidth;
        _aa = look.aa;
      });
      _selectTool(tool); // cancels any other Draft, selects the engine tool, pushes the settings
      final argb = argbOfHex(look.color);
      if (argb != null) {
        setState(() => _primary = Color(argb));
        _send('SetPrimaryColor(${look.color})');
      }
      _setSymmetry(look.symMode, ax: look.symAx, ay: look.symAy, keepAxes: false);
      _setWrapMode(look.wrapMode);
      place();
    } finally {
      _liveReopening = false;
    }
    _liveRestore = () {
      setState(() {
        _shapeFill = prev.fill;
        _lineWidth = prev.lw;
        _aa = prev.aa;
        _shapeKind = prev.kind;
        _primary = prev.primary;
        _previousPrimary = prev.previous;
      });
      _send('SetPrimaryColor(${_hex(prev.primary)})');
      _send('SetShapeFill($_shapeFill); SetLineWidth($_lineWidth)');
      _send('SetAA($_aa)');
      if (_tool == 'Shape') _send('SelectTool($_shapeKind)');
      _setSymmetry(prev.sym, ax: prev.ax, ay: prev.ay, keepAxes: false);
      _setWrapMode(prev.wrap);
    };
  }

  /// Open a Gradient layer as a Draft of the Gradient tool (ADR 0074): the tool takes the
  /// layer's kind, colors, smoothing and dither, and gives them back when the edit ends.
  /// With [fx], what is opened is that Gradient overlay Effect of the active layer instead
  /// (ADR 0075): the same Draft, and Commit writes it back to the Effect.
  void _openGradient(LiveGradient g, {({int layer, int index})? fx}) {
    _endLiveEdit(); // as `_openFigure`
    final tool = _tool;
    final prev = (
      primary: _primary,
      previous: _previousPrimary,
      kind: _gradKind,
      smooth: _gradSmooth,
      count: _gradCount,
      extra: List<Color>.of(_gradExtra),
      dither: _gradDither,
      ditherLast: _gradDitherLast,
    );
    _liveReopening = true;
    try {
      final argb = [for (final c in g.colors) argbOfHex(c)];
      final dither = DitherKind.parse(g.dither);
      setState(() {
        if (_EditorPageState._gradKinds.contains(g.kind)) _gradKind = g.kind;
        _gradSmooth = g.smooth;
        if (argb.first != null) _primary = Color(argb.first!);
        // The tool offers as many colors as a Gradient layer or overlay holds; were one to
        // carry more, it would keep the first ones while it is under edit.
        _gradCount = argb.length.clamp(2, _gradMax);
        for (var i = 1; i < _gradCount; i++) {
          if (argb[i] != null) _gradExtra[i - 1] = Color(argb[i]!);
        }
        if (dither != null) _gradDither = dither;
      });
      _send('SetPrimaryColor(${_hex(_primary)})');
      _selectTool('Gradient'); // cancels any other Draft, selects the engine tool, pushes kind and colors
      _send('SetGradientDither(${_gradDither.dsl})');
      setState(() {
        _shapeA = Offset(g.ax.toDouble(), g.ay.toDouble());
        _shapeB = Offset(g.bx.toDouble(), g.by.toDouble());
        _shapeRot = 0;
        _triTip = 0;
        _shapeDrag = 0;
      });
      _pushShape();
      _send(fx == null ? 'LiveEdit()' : 'EffectEdit(${fx.layer},${fx.index})'); // as `_openFigure`
      _redraw();
    } finally {
      _liveReopening = false;
    }
    if (fx != null) _fxEdit = (layer: fx.layer, index: fx.index, tool: tool);
    _liveRestore = () {
      setState(() {
        _gradKind = prev.kind;
        _gradSmooth = prev.smooth;
        _gradCount = prev.count;
        for (var i = 0; i < _gradExtra.length; i++) {
          _gradExtra[i] = prev.extra[i];
        }
        _gradDither = prev.dither;
        _gradDitherLast = prev.ditherLast;
        _primary = prev.primary;
        _previousPrimary = prev.previous;
      });
      _send('SetPrimaryColor(${_hex(prev.primary)})');
      _send('SetGradientType($_gradKind)');
      _send('SetGradientSmoothstep($_gradSmooth)');
      _send(_gradStopsDsl());
      _send('SetGradientDither(${_gradDither.dsl})');
      // A color or dither changed during the edit was stored as it was picked: store the
      // artist's own again.
      _persistGradient();
      _persistPattern();
    };
  }

  /// The Edit button of a Gradient overlay in the Effects sheet (ADR 0075): open the Effect at
  /// [index] of [layer] as a Draft of the Gradient tool. The sheet is closed by the caller;
  /// the pill's Commit or cancel brings the artist back to it ([_returnToEffects]).
  void _editFxGradient(int layer, int index) {
    if (_activeLayerIndex() != layer) _act('SetActiveLayer($layer)');
    final layers = _layerList();
    if (layer >= layers.length) return;
    final list = layerFx(layers[layer]);
    if (index >= list.length || list[index].kind != 'gradient') return;
    final g = LiveGradient.ofOverlay(list[index].spec);
    if (g == null || g.colors.length < 2) return;
    _openGradient(g, fx: (layer: layer, index: index));
  }

  /// After the pill committed or canceled the edit of a Gradient overlay: give back the tool
  /// that was in hand, and reopen the Effects sheet on that Effect (user decision, ADR 0075).
  /// Nothing after any other Draft ([back] is null), and nothing when the edit ended because
  /// the artist picked another tool: they are already somewhere else.
  void _returnToEffects(({int layer, int index, String tool})? back) {
    if (back == null || !mounted) return;
    if (back.tool != _tool) {
      _liveReopening = true; // going back to a tool is not picking it: open no Live layer
      try {
        _selectTool(back.tool);
      } finally {
        _liveReopening = false;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openEffectsSheet(back.layer, expand: back.index);
    });
  }

  Future<bool> _openHeldText(HeldSpec h, HeldText t) async {
    final lib = _fontLib;
    if (lib == null || lib.entry(t.font) == null) return false;
    final font = await lib.load(t.font);
    if (!mounted || font == null) return false;
    _endLiveEdit(); // as `_openFigure`
    final prev = (
      primary: _primary,
      previous: _previousPrimary,
      fontId: _textFontId,
      font: _textFont,
      align: _textAlign,
      letter: _textLetterSp,
      line: _textLineSp,
      size: _textSize,
      words: _textWordsMemory,
      wrap: _textLastWrap,
    );
    _liveReopening = true;
    try {
      _selectTool('Text');
      final argb = argbOfHex(t.color);
      setState(() {
        _textFontId = t.font;
        _textFont = font;
        _textAlign = TextAlignX.values[t.align];
        _textLetterSp = t.letter;
        _textLineSp = t.line;
        _textSize = t.size;
        if (argb != null) _primary = Color(argb);
      });
      if (argb != null) _send('SetPrimaryColor(${t.color})');
      _textWordsMemory = t.words;
      _send('LiveEdit()'); // as `_openFigure`
      _openTextDraft(h.x - t.dx, h.y - t.dy, t.wrap);
    } finally {
      _liveReopening = false;
    }
    _liveRestore = () {
      setState(() {
        _textFontId = prev.fontId;
        _textFont = prev.font;
        _textAlign = prev.align;
        _textLetterSp = prev.letter;
        _textLineSp = prev.line;
        _textSize = prev.size;
        _textLastWrap = prev.wrap;
        _primary = prev.primary;
        _previousPrimary = prev.previous;
      });
      _textWordsMemory = prev.words;
      _send('SetPrimaryColor(${_hex(prev.primary)})');
    };
    return true;
  }

  bool _openHeldEmoji(HeldSpec h, HeldEmoji e) {
    final lib = _emojiLib;
    final i = lib?.indexOf(e.id);
    if (lib == null || i == null) return false;
    _endLiveEdit(); // as `_openFigure`
    final prev = (id: _emojiId, scale: _emojiScale);
    _liveReopening = true;
    try {
      _selectTool('Emoji');
      setState(() {
        _emojiId = e.id;
        _emojiScale = e.scale;
        _emoji = _EmojiDraft(h.x, h.y, lib.sprite(i), e.scale);
      });
      _send('LiveEdit()'); // as `_openFigure`
      _syncEmojiDraft();
    } finally {
      _liveReopening = false;
    }
    _liveRestore = () => setState(() {
          _emojiId = prev.id;
          _emojiScale = prev.scale;
        });
    return true;
  }

  /// The layer sheet's Edit button: make [layer] active and open it with its tool.
  Future<void> _editLiveLayer(int layer) async {
    if (_activeLayerIndex() != layer) _act('SetActiveLayer($layer)');
    await _reopenActiveLive(selectTool: true);
  }

  // ---- redraw after a load ----------------------------------------------------------------------

  /// Draw every Text and Emoji layer again from its settings (user decision, ADR 0065: the
  /// settings are the truth, the stored pixels a working copy). The engine takes the redraw
  /// only while the history is empty, which it is right after a load; later calls are ignored.
  Future<void> _redrawHeldLayers() async {
    if (!liveLayersOn || !_engineReady) return;
    final frames = (_state['frame_detail'] as List?) ?? const [];
    final jobs = <(int, int, LiveInfo)>[];
    for (var f = 0; f < frames.length; f++) {
      final layers = (frames[f] is Map ? (frames[f] as Map)['layers'] : null) as List? ?? const [];
      for (var l = 0; l < layers.length; l++) {
        final live = layerLive(layers[l]);
        if (live != null && !live.engineDrawn) jobs.add((f, l, live));
      }
    }
    if (jobs.isEmpty) return;
    final lines = <String>[];
    for (final (f, l, live) in jobs) {
      final h = HeldSpec.parse(live.spec);
      if (h == null) continue;
      if (live.kind == 'text') {
        final t = HeldText.of(h.data);
        final lib = _fontLib ?? await PixelFontLibrary.shared();
        if (t == null || lib.entry(t.font) == null) continue;
        final font = await lib.load(t.font);
        if (font == null) continue;
        final m = layoutText(
                t.words,
                font,
                TextLayoutOptions.forSize(
                    align: TextAlignX.values[t.align],
                    letterSpacing: t.letter,
                    lineSpacing: t.line,
                    canvasWrap: t.wrap,
                    size: t.size))
            .mask;
        if (m != null) lines.add('LiveRedrawMask($f,$l,${m.dslArgs},${t.color}${t.size > 1 ? ',${t.size}' : ''})');
      } else {
        final e = HeldEmoji.of(h.data);
        final lib = _emojiLib ?? await EmojiLibrary.shared();
        final i = e == null ? null : lib.indexOf(e.id);
        if (e == null || i == null) continue;
        lines.add('LiveRedrawSprite($f,$l,${e.scale},${lib.sprite(i).dslArgs})');
      }
    }
    if (!mounted || !_engineReady || lines.isEmpty) return;
    for (final line in lines) {
      _send(line, activity: false);
    }
    _redraw();
  }

  // ---- names and badges -------------------------------------------------------------------------

  /// The name to show for a `frame_detail` layer entry (see [shownLayerName]).
  String _shownLayerName(AppLocalizations l, Object? layer) {
    final stored = layer is Map ? '${layer['name'] ?? ''}' : '';
    final live = liveLayersOn ? layerLive(layer) : null;
    String? title;
    if (live?.kind == 'text') {
      final h = HeldSpec.parse(live!.spec);
      title = (h == null ? null : HeldText.of(h.data))?.title();
    }
    return shownLayerName(l, stored, liveKind: live?.kind, liveTitle: title);
  }

  // ---- the Effects sheet ------------------------------------------------------------------------

  GradientSeed get _gradientSeed => GradientSeed(
        kind: _gradKind,
        smooth: _gradSmooth,
        dither: _gradDither.dsl,
        stops: [for (final c in _gradColors()) _hex(c)],
      );

  /// One row of the sheet: a label, a slider that previews while it moves and commits on
  /// release, and the value (tap to type).
  Widget _fxSlider(
    BuildContext ctx,
    StateSetter setS,
    Map<String, double> drag,
    String id,
    String label,
    double value,
    double min,
    double max, {
    required void Function(double v, {required bool commit}) apply,
    String Function(double)? show,
    double? typedMin,
    double? typedMax,
    bool integer = true,
  }) {
    final v = (drag[id] ?? value).clamp(min, max).toDouble();
    String fmt(double x) => show != null ? show(x) : (integer ? x.round().toString() : fmtFixed(x, 2));
    // The label and the value share a line and the slider has the next one to itself: beside
    // the slider a label had 92 px, which no language's "Opacity" is sure to fit.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
        const SizedBox(width: 8),
        InkWell(
          onTap: () => _editSliderValue(label, drag[id] ?? value, typedMin ?? min, typedMax ?? max, (nv) {
            apply(integer ? nv.roundToDouble() : nv, commit: true);
            if (ctx.mounted) setS(() {});
          }, integer: integer, decimals: 2),
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Text(fmt(drag[id] ?? value),
                style: const TextStyle(fontSize: 12, decoration: TextDecoration.underline, decorationColor: Colors.white24)),
          ),
        ),
      ]),
      SizedBox(
        height: 32,
        child: Slider(
          key: ValueKey('fx-slider-$id'),
          value: v,
          min: min,
          max: max,
          onChanged: (nv) {
            final r = integer ? nv.roundToDouble() : nv;
            setS(() => drag[id] = r);
            apply(r, commit: false);
          },
          onChangeEnd: (nv) {
            final r = integer ? nv.roundToDouble() : nv;
            apply(r, commit: true);
            setS(() => drag.remove(id));
          },
        ),
      ),
    ]);
  }

  Widget _fxColorRow(BuildContext ctx, String hex, ValueChanged<String> onPick) {
    final argb = argbOfHex(hex) ?? 0xFF000000;
    return InkWell(
      key: const ValueKey('fx-color'),
      onTap: () async {
        final c = await _pickColorValue(Color(argb));
        if (c != null) onPick(_hex(c));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(child: Text(ctx.l10n.fxColor, style: const TextStyle(fontSize: 12))),
          Container(
            width: 44,
            height: 24,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.white38)),
            clipBehavior: Clip.antiAlias,
            child: CustomPaint(painter: const CheckerPainter(), child: ColoredBox(color: Color(argb))),
          ),
          const Icon(Icons.chevron_right, size: 18, color: Colors.white54),
        ]),
      ),
    );
  }

  Widget _fxChoice(String label, List<String> names, int sel, ValueChanged<int> onPick) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (label.isNotEmpty) Text(label, style: const TextStyle(fontSize: 12)),
          for (var i = 0; i < names.length; i++)
            ChoiceChip(
              label: Text(names[i], style: const TextStyle(fontSize: 12)),
              selected: i == sel,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onPick(i),
            ),
        ]),
      );

  Widget _fxToggle(String label, bool value, ValueChanged<bool> onChanged) => FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: value,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: onChanged,
      );

  /// The smallest the Add effect sheet sets a card's name before it gives up a column.
  static const double _fxKindMinFont = 10.5;

  /// A list to pick one of [names] from; returns the index, or null when dismissed.
  Future<int?> _fxPickFromList(String title, List<String> names, int sel) => showAppSheet<int>(
        context: context,
        showDragHandle: true,
        backgroundColor: const Color(0xFF1A1C1F),
        builder: (ctx) => _sheetScaffold(ctx, [
          _sheetSection(title),
          for (var i = 0; i < names.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              selected: i == sel,
              selectedTileColor: const Color(0x224080C0),
              title: Text(names[i]),
              trailing: i == sel ? const Icon(Icons.check, color: Color(0xFF4080C0)) : null,
              onTap: () => Navigator.pop(ctx, i),
            ),
        ]),
      );

  /// The Add effect sheet: one card per Effect kind, its symbol over its name, three to a
  /// row (user decision, 2026-12-14). Returns the index into [kinds], or null when dismissed.
  /// The cards of a row are as tall as the tallest and a name wraps between words, but a word
  /// is never cut: when the longest word of any name is wider than a card, every name is set
  /// a little smaller (down to [_fxKindMinFont]), and past that the grid is two to a row
  /// (German "Verlaufsüberlagerung" on a phone).
  Future<int?> _fxPickKind(List<String> kinds) => showAppSheet<int>(
        context: context,
        showDragHandle: true,
        backgroundColor: const Color(0xFF1A1C1F),
        builder: (ctx) {
          final l = ctx.l10n;
          final names = [for (final k in kinds) fxName(l, k)];
          const gap = 8.0, padH = 4.0, font = 12.0;
          TextStyle style(double size) => TextStyle(fontSize: size, height: 1.25);
          // The widest single word of any name, at the full font size.
          final base = DefaultTextStyle.of(ctx).style.merge(style(font));
          var widest = 0.0;
          for (final word in names.expand((n) => n.split(RegExp(r'\s+')))) {
            final tp = TextPainter(
              text: TextSpan(text: word, style: base),
              textDirection: Directionality.of(ctx),
              textScaler: MediaQuery.textScalerOf(ctx),
              locale: Localizations.maybeLocaleOf(ctx),
              maxLines: 1,
            )..layout();
            if (tp.width > widest) widest = tp.width;
            tp.dispose();
          }
          return _sheetScaffold(ctx, [
            _sheetSection(l.fxAdd),
            LayoutBuilder(builder: (_, box) {
              double room(int cols) => (box.maxWidth - gap * (cols - 1)) / cols - 2 * padH - 1;
              var cols = 3;
              var size = font;
              if (widest > room(3)) {
                size = font * room(3) / widest;
                if (size < _fxKindMinFont) {
                  cols = 2;
                  size = widest > room(2) ? font * room(2) / widest : font;
                }
              }
              Widget card(int i) => Expanded(
                    child: Material(
                      key: ValueKey('fx-kind-${kinds[i]}'),
                      color: const Color(0xFF25282D),
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.pop(ctx, i),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(padH, 12, padH, 10),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            fxKindIcon(kinds[i], size: 28, color: Colors.white),
                            const SizedBox(height: 7),
                            Text(names[i], textAlign: TextAlign.center, style: style(size)),
                          ]),
                        ),
                      ),
                    ),
                  );
              return Column(mainAxisSize: MainAxisSize.min, children: [
                for (var r = 0; r < kinds.length; r += cols)
                  Padding(
                    padding: const EdgeInsets.only(bottom: gap),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var c = 0; c < cols; c++) ...[
                          if (c > 0) const SizedBox(width: gap),
                          if (r + c < kinds.length) card(r + c) else const Expanded(child: SizedBox.shrink()),
                        ],
                      ]),
                    ),
                  ),
              ]);
            }),
          ]);
        },
      );

  Widget _fxLinkRow(String label, String value, VoidCallback onTap, {Key? key}) => InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Text(label, style: const TextStyle(fontSize: 12)),
            const SizedBox(width: 12),
            Expanded(
                child: Text(value,
                    textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, color: Colors.white70))),
            const Icon(Icons.chevron_right, size: 18, color: Colors.white54),
          ]),
        ),
      );

  /// The settings of one Effect. [put] sends a new spec: a preview while a slider moves, one
  /// undo step when it lands.
  List<Widget> _fxEditor(BuildContext ctx, StateSetter setS, Map<String, double> drag, FxItem fx,
      void Function(String spec, {required bool commit}) put,
      {bool figure = false, VoidCallback? onEditOnCanvas}) {
    final l = ctx.l10n;
    final spec = fx.spec;
    Widget num(String id, String label, int tok, double min, double max,
            {double scale = 1, double? typedMin, double? typedMax, bool integer = true, int offset = 0}) =>
        _fxSlider(ctx, setS, drag, id, label, (fxInt(spec, tok) - offset) / scale, min, max,
            typedMin: typedMin,
            typedMax: typedMax,
            integer: integer,
            apply: (v, {required commit}) => put(fxSet(spec, tok, (v * scale).round() + offset), commit: commit));
    void set(int tok, Object v) => put(fxSet(spec, tok, v), commit: true);
    Widget blendRow(int tok) => _fxLinkRow(l.layerBlend, blendName(l, fxTok(spec, tok)), () async {
          final at = kBlendModes.indexOf(fxTok(spec, tok));
          final i = await _fxPickFromList(l.layerBlend, [for (final m in kBlendModes) blendName(l, m)], at);
          if (i != null) set(tok, kBlendModes[i]);
        }, key: const ValueKey('fx-blend'));
    switch (fx.kind) {
      case 'outline':
        return [
          _fxColorRow(ctx, fxTok(spec, 1), (c) => set(1, c)),
          _fxChoice('', [l.optOutside, l.optInside], fxTok(spec, 2) == 'inside' ? 1 : 0, (i) => set(2, i == 1 ? 'inside' : 'outside')),
          _fxChoice('', [l.optRound, l.optSquare], fxTok(spec, 3) == 'square' ? 1 : 0, (i) => set(3, i == 1 ? 'square' : 'round')),
          num('w', l.optWidth, 4, 1, 16, typedMax: 64),
        ];
      case 'shadow':
        return [
          _fxColorRow(ctx, fxTok(spec, 1), (c) => set(1, c)),
          num('dx', l.fxOffsetX, 2, -32, 32, typedMin: -512, typedMax: 512),
          num('dy', l.fxOffsetY, 3, -32, 32, typedMin: -512, typedMax: 512),
        ];
      case 'color':
        return [
          _fxColorRow(ctx, fxTok(spec, 1), (c) => set(1, c)),
          blendRow(2),
        ];
      case 'gradient':
        // No sliders for where it runs (user decision, 2026-12-07, ADR 0075): Edit opens the
        // overlay on the canvas as a Draft of the Gradient tool, which places its two ends by
        // their handles and edits its kind, colors, smoothing and dither. What is left here is
        // what the tool does not have.
        return [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('fx-gradient-edit'),
              onPressed: onEditOnCanvas,
              icon: const Icon(Icons.edit, size: 16),
              label: Text(l.liveEdit, style: const TextStyle(fontSize: 12)),
            ),
          ),
          num('op', l.layerOpacity, 6, 0, 255),
          blendRow(7),
        ];
      case 'transform':
        final flip = fxTok(spec, 10);
        final fh = flip == 'h' || flip == 'both', fv = flip == 'v' || flip == 'both';
        String flipOf(bool a, bool b) => a && b ? 'both' : (a ? 'h' : (b ? 'v' : 'none'));
        // A Shape or Line layer takes the Transform into its own settings and is drawn afresh
        // (ADR 0072), which a skew or an uneven scale would prevent (a curve takes those too,
        // ADR 0095): those are not offered there, and one Scale drives both axes. A Transform that arrived with them (a paste,
        // an older drawing) shows every setting, so they can be taken out.
        final plain = figure && fxTransformFitsFigure(spec);
        // No offset sliders (user decision, 2026-12-07): moving the layer shows the same
        // thing, so where a layer sits has one answer, the Move tool. The offset is still in
        // the spec: a Draft that was dragged and then kept live puts its move there.
        return [
          // Edit opens the Transform on the canvas as a box around the layer's content (ADR
          // 0086): corners scale, the knob turns, the crosshair is the pivot. The sliders stay
          // for exact numbers, and for the skew, which the box shows but has no handle for.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('fx-transform-edit'),
              onPressed: fx.on ? onEditOnCanvas : null,
              icon: const Icon(Icons.edit, size: 16),
              label: Text(l.liveEdit, style: const TextStyle(fontSize: 12)),
            ),
          ),
          if (plain)
            _fxSlider(ctx, setS, drag, 's', l.optScale, fxInt(spec, 5) / 1000, 0.1, 8, typedMax: 16, integer: false,
                apply: (v, {required commit}) {
              final s = (v * 1000).round();
              put(fxSet(fxSet(spec, 5, s), 6, s), commit: commit);
            })
          else ...[
            num('sx', l.helpNameScaleX, 5, 0.1, 8, scale: 1000, integer: false, typedMax: 16),
            num('sy', l.helpNameScaleY, 6, 0.1, 8, scale: 1000, integer: false, typedMax: 16),
          ],
          // Degrees on screen, milliradians in the spec.
          _fxSlider(ctx, setS, drag, 'rot', l.optAngle, (fxInt(spec, 7) * 180 / (math.pi * 1000)).roundToDouble().clamp(0, 359), 0, 359,
              apply: (v, {required commit}) => put(fxSet(spec, 7, (v * math.pi * 1000 / 180).round()), commit: commit)),
          if (!plain) ...[
            num('kx', l.fxSkewX, 8, -2, 2, scale: 1000, integer: false, typedMin: -4, typedMax: 4),
            num('ky', l.fxSkewY, 9, -2, 2, scale: 1000, integer: false, typedMin: -4, typedMax: 4),
          ],
          Wrap(spacing: 6, children: [
            _fxToggle(l.canvasFlipH, fh, (v) => set(10, flipOf(v, fv))),
            _fxToggle(l.canvasFlipV, fv, (v) => set(10, flipOf(fh, v))),
          ]),
        ];
      case 'hsv':
        return [
          num('h', l.helpNameHue, 1, -180, 180, scale: 10),
          num('s', l.helpNameSaturation, 2, -100, 100, scale: 10),
          num('v', l.helpNameValue, 3, -100, 100, scale: 10),
        ];
      case 'bc':
        return [
          num('b', l.helpNameBrightness, 1, -255, 255),
          num('c', l.helpNameContrast, 2, -100, 100, scale: 10, offset: 1000),
        ];
      case 'levels':
        return [
          num('lo', l.optLowInput, 1, 0, 254),
          num('g', l.optGamma, 2, 0.1, 4, scale: 1000, integer: false, typedMax: 10),
          num('hi', l.optHighInput, 3, 1, 255),
        ];
      case 'palettize':
        final palettes = palettesFromState(_state);
        final at = fxInt(spec, 1);
        final name = (at >= 0 && at < palettes.length) ? palettes[at].shownName : l.fxPaletteGone;
        return [
          _fxLinkRow(l.fxPalette, name, () async {
            final i = await _fxPickFromList(l.fxPalette, [for (final p in palettes) p.shownName], at);
            if (i != null) put(fxPalettizeAim(spec, i), commit: true);
          }, key: const ValueKey('fx-palette')),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _fxToggle(l.optDither, fxTok(spec, 2) == 'dither', (v) {
              // Keep the colors: the engine refreshes them from the palette anyway.
              put(fxSet(spec, 2, v ? 'dither' : 'plain'), commit: true);
            }),
          ),
        ];
    }
    return const [];
  }

  /// The Effects of [layer] of the active frame, over the live canvas. [expand] is the Effect
  /// whose settings show at once.
  ///
  /// The sheet can move to another layer or frame without closing (2026-12-11, user decision).
  /// Layers: a mini-stack at its top, the layer sheet's own (the real layer strip is under the
  /// sheet in portrait); a tap on a tile moves the sheet only, the active layer stays. Frames:
  /// the frame strip shows through a window in the barrier, as under the layer sheet, whose
  /// link this sheet registers as: a tap on a frame tile (or the strip's Add / Duplicate frame
  /// buttons) changes the active frame and the sheet shows the layer at the same place in that
  /// frame's stack, the top one when the stack is shorter. Both are refused while a slider is
  /// being dragged: its preview belongs to the layer the drag began on.
  ///
  /// A frame change keeps the open Effect's settings open when the layer the sheet lands on has
  /// an Effect of the same kind at the same place in its list (2026-12-14, asked for by
  /// Monster): always so after Duplicate frame, whose copy has the same Effects. Otherwise, and
  /// on a mini-stack tap, the settings close: the Effects are another layer's.
  Future<void> _openEffectsSheet(int layer, {int? expand}) async {
    if (!liveLayersOn) return;
    if (_playing) _pause();
    // The sheet reached while the Transform box is open (from the layer sheet): the box is let
    // go of first, since the sheet's own sliders preview the same Effect.
    if (_tf != null) _closeTfBox(commit: false, back: false);
    int? open = expand; // the Effect whose settings are showing
    String? openKind; // its kind, as of the last build
    final drag = <String, double>{};
    final (tw, th) = _thumbSize();
    final stripTileW = (40.0 * tw / th).clamp(26.0, 72.0);
    final stripCtrl = ScrollController();
    var stripScrolledIn = false;
    void showCur({bool animate = true}) {
      if (!stripCtrl.hasClients) return;
      final pos = stripCtrl.position;
      final ext = stripTileW + 4;
      final target = (layer * ext - (pos.viewportDimension - ext) / 2).clamp(0.0, pos.maxScrollExtent);
      if (animate) {
        stripCtrl.animateTo(target, duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
      } else {
        stripCtrl.jumpTo(target);
      }
    }

    // Only over the editor itself: reached from the Layers page the sheet covers that page,
    // the frame strip is not on screen, and the barrier stays whole.
    final overEditor = ModalRoute.of(context)?.isCurrent ?? false;
    BuildContext? sheetCtx;
    StateSetter? sheetSetState;
    final link = _LayerSheetLink(
      busy: () => drag.isNotEmpty,
      frameChanged: () {
        if (!(sheetCtx?.mounted ?? false)) return;
        final layers = _layerList();
        final count = layers.length;
        sheetSetState!(() {
          if (count > 0 && layer >= count) layer = count - 1;
          // The same Effect at the same place (a duplicated frame, or a frame set up alike):
          // its settings stay open. Anything else closes them.
          final i = open;
          if (i != null) {
            final list = count > 0 ? layerFx(layers[layer]) : null;
            if (list == null || i >= list.length || list[i].kind != openKind) open = null;
          }
        });
        // Post-frame: the mini-stack must lay out the new frame's stack first.
        WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
      },
    );
    if (overEditor) _layerSheetLink = link;
    await showAppSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      barrierColor: Colors.transparent, // the canvas stays readable: the sheet edits what it shows
      barrierHole: overEditor ? _filmStripRect : null,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        sheetCtx = ctx;
        sheetSetState = setS;
        final l = ctx.l10n;
        final layers = _layerList();
        if (layer >= layers.length) return const SizedBox.shrink();
        if (!stripScrolledIn) {
          stripScrolledIn = true; // open already scrolled to this layer's tile
          WidgetsBinding.instance.addPostFrameCallback((_) => showCur(animate: false));
        }
        final map = layers[layer];
        final list = layerFx(map);
        final locked = map is Map && map['locked'] == true;
        final figureLive = layerLive(map);
        final figure = figureLive?.isFigure ?? false;
        if (open != null && open! >= list.length) open = null;
        openKind = open == null ? null : list[open!].kind;

        void run(String dsl) {
          _send('CancelEffectPreview()', activity: false);
          _act(dsl);
          if (ctx.mounted) setS(() {});
        }

        void put(int i, String spec, {required bool commit}) {
          if (commit) {
            run('SetEffect($layer,$i,$spec)');
          } else {
            _send('PreviewEffect($layer,$i,$spec)', activity: false);
            _redraw(refetchSelection: false);
          }
        }

        // What Add makes of [kind], and what Reset puts an Effect back to.
        String fresh(String kind) => fxDefault(kind,
            color: _hex(_primary),
            w: _canvasW,
            h: _canvasH,
            gradient: _gradientSeed,
            palette: (_state['active_palette'] as int?) ?? 0,
            // A figure or a curve turns and scales about its own center, as under its own tools.
            pivot2: figure || (figureLive?.isCurve ?? false) ? figureLive!.center2 : null);

        Future<void> add() async {
          final hasTransform = list.any((e) => e.kind == 'transform');
          final kinds = [for (final k in kFxKinds) if (k != 'transform' || !hasTransform) k];
          final i = await _fxPickKind(kinds);
          if (i == null) return;
          run('AddEffect($layer,${fresh(kinds[i])})');
          final now = layerFx(_layerList()[layer]);
          if (kinds[i] == 'gradient' && now.length > list.length) {
            // A new Gradient overlay opens on the canvas to be placed (user decision, ADR
            // 0075). Canceling that Draft leaves the overlay as it was added.
            if (ctx.mounted) Navigator.pop(ctx);
            _editFxGradient(layer, now.length - 1);
            return;
          }
          if (kinds[i] == 'transform' && now.length > list.length) {
            // A new Transform opens on the canvas too (ADR 0086): it changes nothing yet, and
            // the box is where it is given its shape. Canceling the box leaves it as added.
            if (ctx.mounted) Navigator.pop(ctx);
            if (!_openTfBox(layer, now.length - 1)) _returnToEffects((layer: layer, index: now.length - 1, tool: _tool));
            return;
          }
          if (ctx.mounted) setS(() => open = now.length - 1);
        }

        // Pinned at the sheet's top, like the layer sheet's.
        final strip = layers.length > 1
            ? KeyedSubtree(
                key: const ValueKey('fx-layer-strip'),
                child: _sheetLayerStrip(
                  layers: layers,
                  cur: layer,
                  frame: engine.activeFrame,
                  controller: stripCtrl,
                  tileW: stripTileW,
                  refresh: () {
                    if (ctx.mounted) setS(() {});
                  },
                  onTap: (i) {
                    if (drag.isNotEmpty || i == layer) return;
                    setS(() {
                      layer = i;
                      open = null; // the Effects are another layer's
                    });
                    showCur();
                  },
                ),
              )
            : null;

        return _sheetScaffold(ctx, pinned: strip, [
          Row(children: [
            Expanded(
              child: Text('${l.fxTitle} · ${_shownLayerName(l, map)}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15), overflow: TextOverflow.ellipsis),
            ),
            IconButton(
              key: const ValueKey('fx-copy'),
              tooltip: l.fxCopy,
              onPressed: list.isEmpty ? null : () => run('CopyEffects($layer)'),
              icon: const Icon(Icons.copy, size: 18),
            ),
            IconButton(
              key: const ValueKey('fx-paste'),
              tooltip: l.fxPaste,
              onPressed: (_state['can_paste_effects'] == true && !locked) ? () => run('PasteEffects($layer)') : null,
              icon: const Icon(Icons.content_paste, size: 18),
            ),
          ]),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(l.fxEmpty, style: const TextStyle(fontSize: 12, color: Colors.white70)),
            ),
          for (var i = 0; i < list.length; i++) ...[
            Row(key: ValueKey('fx-row-$i'), children: [
              Tooltip(
                message: l.fxOn,
                child: Switch(
                  value: list[i].on,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: locked ? null : (v) => run('SetEffectOn($layer,$i,$v)'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: InkWell(
                  onTap: () => setS(() => open = open == i ? null : i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(children: [
                      // The whole width for the name: "Gradient overlay" is long in every language.
                      Expanded(child: Text(fxName(l, list[i].kind), style: const TextStyle(fontSize: 13))),
                      Icon(open == i ? Icons.expand_less : Icons.expand_more, size: 18, color: Colors.white54),
                    ]),
                  ),
                ),
              ),
            ]),
            if (open == i && !locked)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, bottom: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ..._fxEditor(ctx, setS, drag, list[i], (spec, {required commit}) => put(i, spec, commit: commit),
                      figure: figure,
                      onEditOnCanvas: switch (list[i].kind) {
                        'gradient' => () {
                            Navigator.pop(ctx);
                            _editFxGradient(layer, i);
                          },
                        'transform' => () {
                            Navigator.pop(ctx);
                            // Refused (the layer was locked or changed under the sheet): back to the sheet.
                            if (!_openTfBox(layer, i)) _returnToEffects((layer: layer, index: i, tool: _tool));
                          },
                        _ => null,
                      }),
                  // Where it sits in the list, and its removal.
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    IconButton(
                      tooltip: l.sheetUp,
                      visualDensity: VisualDensity.compact,
                      onPressed: i > 0
                          ? () {
                              run('MoveEffect($layer,$i,${i - 1})');
                              setS(() => open = i - 1);
                            }
                          : null,
                      icon: const Icon(Icons.arrow_upward, size: 18),
                    ),
                    IconButton(
                      tooltip: l.sheetDown,
                      visualDensity: VisualDensity.compact,
                      onPressed: i + 1 < list.length
                          ? () {
                              run('MoveEffect($layer,$i,${i + 1})');
                              setS(() => open = i + 1);
                            }
                          : null,
                      icon: const Icon(Icons.arrow_downward, size: 18),
                    ),
                    // Reset (2026-12-08, asked for by Monster): this Effect as Add would make
                    // it now, in one undo step. It stays where it is in the list, and on or off.
                    IconButton(
                      key: ValueKey('fx-reset-$i'),
                      tooltip: l.fxReset,
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        drag.clear();
                        run('SetEffect($layer,$i,${fresh(list[i].kind)})');
                      },
                      icon: const Icon(Icons.restart_alt, size: 18),
                    ),
                    IconButton(
                      key: ValueKey('fx-remove-$i'),
                      tooltip: l.commonRemove,
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        run('RemoveEffect($layer,$i)');
                        setS(() => open = null);
                      },
                      icon: const Icon(Icons.delete_outline, size: 18),
                    ),
                  ]),
                ]),
              ),
          ],
          const SizedBox(height: 6),
          if (list.length >= kMaxEffects)
            Text(l.fxFull(kMaxEffects), style: const TextStyle(fontSize: 12, color: Colors.white54))
          else
            _sheetBtnRow([
              KeyedSubtree(key: const ValueKey('fx-add'), child: _sheetBtn(Icons.add, l.fxAdd, locked ? null : add)),
            ]),
          if (list.isNotEmpty) ...[
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: TapAgainDeleteButton(
                key: const ValueKey('fx-apply'),
                label: l.fxApply,
                icon: Icons.layers,
                armKey: (layer, _sendSeq),
                onConfirmed: locked
                    ? null
                    : () {
                        run('ApplyEffects($layer)');
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
              ),
            ),
          ],
        ]);
      }),
    );
    // From here on the strip is the plain strip again.
    if (identical(_layerSheetLink, link)) _layerSheetLink = null;
    stripCtrl.dispose();
    if (!mounted || !_engineReady) return;
    _send('CancelEffectPreview()', activity: false);
    _redraw();
  }
}
// l10n-ignore-end
