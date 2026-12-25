part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (Extension on _EditorPageState — a State subclass — so calling @protected setState here is safe;
// the analyzer's check is a false positive for the part/extension split.)

// Remembered tool settings (ADR 0068): no tool option is session-only. The selected tool and
// every option of every tool survive a pillar switch, an app restart and a document switch.
//
// One JSON object under one preference key (tool_settings_store.dart), beside the older
// per-feature keys (AA, Pixel tap, the pattern, the gradient roster, the Text and Emoji
// choices), which stay where they are. `_toolSettingsMap` and `_applyToolSettings` are the two
// halves and must list the same keys: a new tool option is added to BOTH.
//
// Saving needs no call at the many places a setting changes: the State's `setState` override
// books a save a second later, and the save writes only when the object's text differs from
// what was stored last.
//
// Deliberately NOT remembered, because they are not settings: every Draft, the HSV / Brightness
// / Levels sliders (a pending adjustment), the Mirror axis position and the Ruler's points
// (canvas coordinates of one document), zoom and pan (the primary color was on this list until
// 2026-12-25; it is remembered now), Onion's on/off and Overscan (user
// decision 2026-12-05: of the view toggles only the Grid is remembered). How onion skin draws
// is a setting like any other and is remembered (ADR 0087).

const _kShapeKinds = ['Ellipse', 'Triangle', 'Rectangle']; // l10n-ignore: engine tool kinds
const _kAirbrushModes = ['Airbrush', 'AirbrushSoft', 'AirbrushMist']; // l10n-ignore: engine tool kinds
const _kSelShapeKinds = ['Rectangle', 'Ellipse', 'Lasso', 'Polygon']; // l10n-ignore: mode ids
const _kSelModes = ['Replace', 'Add', 'Subtract', 'Intersect']; // l10n-ignore: engine modes
const _kGrowShapes = ['Round', 'Square', 'Diamond']; // l10n-ignore: engine tokens

extension _EditorToolPrefs on _EditorPageState {
  /// Every remembered setting, as the object that is stored.
  Map<String, Object?> _toolSettingsMap() => {
        // The hold-pick spring borrows the tool; what is remembered is the tool it returns to.
        'tool': _holdPickPrevTool ?? _tool,
        'lastPaintTool': _lastPaintTool,
        // The primary color and its swap partner (the X Command), app-wide (ADR 0068, amended
        // 2026-12-25): the color in hand outlives a Club visit and a restart like any option.
        'primary': _hex(_primary),
        'previousPrimary': _hex(_previousPrimary),
        'sizeByTool': {..._sizeByTool},
        'intensityByTool': {..._intensityByTool},
        'round': _round,
        'precisionOn': _precisionOn.toList()..sort(),
        'perfect': _perfect,
        'eyedropLayer': _eyedropLayer,
        'selColorLayer': _selColorLayer,
        'copyLayer': _copyLayer,
        'eraseIntensity': _eraseIntensity,
        'eraseFrame': _eraseFrame,
        'threshold': _threshold,
        'contiguous': _contiguous,
        'diagonal': _diagonal,
        'fillAllLayers': _fillAllLayers,
        'shapeKind': _shapeKind,
        'shapeFill': _shapeFill,
        'lineWidth': _lineWidth,
        'lockRatio': _lockRatio,
        'ratio': _ratio,
        'airbrushMode': _airbrushMode,
        'selShapeKind': _selShapeKind,
        'selLockRatio': _selLockRatio,
        'selRatio': _selRatio,
        'selMode': _selMode,
        'selGrowBy': _selGrowBy,
        'selGrowShape': _selGrowShape,
        'gradKind': _gradKind,
        'gradSmooth': _gradSmooth,
        'flipFrame': _flipFrame,
        'rotateFrame': _rotateFrame,
        'resizeFrame': _resizeFrame,
        'invertFrame': _invertFrame,
        'hsvFrame': _hsvFrame,
        'bcFrame': _bcFrame,
        'lvFrame': _lvFrame,
        'outlineInside': _outlineInside,
        'outlineSquare': _outlineSquare,
        'outlineAllLayers': _outlineAllLayers,
        'outlineWidth': _outlineWidth,
        'cleanEdge': _cleanEdge,
        'cleanEdgeWidth': _cleanEdgeWidth,
        'resizeCleanEdge': _resizeCleanEdge,
        'resizeCleanEdgeWidth': _resizeCleanEdgeWidth,
        'resizeLockRatio': _resizeLockRatio,
        'symMode': _symMode, // the mode only: the axis belongs to one canvas
        'symLine': _symLine,
        'wrapMode': _wrapMode,
        'onionPrev': _onionPrev,
        'onionNext': _onionNext,
        'onionOpacity': _onionOpacity,
        'onionLayer': _onionLayer,
        'onionFront': _onionFront,
        'onionTint': _onionTint,
        'slowDrafts': _slowDrafts,
        'curveArms': _curveArms,
        'strokeDraft': _strokeDraft,
        'moveSelectionMode': _moveSelectionMode,
        'moveFrameMode': _moveFrameMode,
        'echoFrame': _echoFrame,
        'echoThis': _echoThis,
        'echoBefore': _echoBefore,
        'echoAfter': _echoAfter,
        'echoAdvance': _echoAdvance,
        'constrain': _constrainMode.name,
        'grid': _grid,
        'gridDivisions': _gridDivisions,
        'playFollow': _playFollow,
        'framePill': _framePill,
        'framePillX': _framePillPos.dx,
        'framePillY': _framePillPos.dy,
      };

  /// Set the fields from [r]; a key that is missing or not acceptable keeps the field as it
  /// is. Fields only: the caller wraps it in setState and then tells the engine
  /// (`_pushRestoredToolSettings`).
  void _applyToolSettings(ToolSettingsReader r) {
    bool isTool(String t) => tools.any((d) => d.dsl == t) && !_actionTools.contains(t);
    _tool = r.oneOf('tool', _tool, [for (final d in tools) if (!_actionTools.contains(d.dsl)) d.dsl]);
    _lastPaintTool = r.oneOf('lastPaintTool', _lastPaintTool, _kPaintTools);
    _primary = _tryParseHex(r.text('primary') ?? '') ?? _primary;
    _previousPrimary = _tryParseHex(r.text('previousPrimary') ?? '') ?? _previousPrimary;
    final sizes = r.intMap('sizeByTool', isTool, 1, _kTypedSizeMax.round());
    if (sizes != null) {
      _sizeByTool
        ..clear()
        ..addAll(sizes);
    }
    final intensities = r.intMap('intensityByTool', isTool, 0, 255);
    if (intensities != null) {
      _intensityByTool
        ..clear()
        ..addAll(intensities);
    }
    _round = r.boolean('round', _round);
    final precision = r.stringSet('precisionOn', _precisionTools.contains);
    if (precision != null) {
      _precisionOn
        ..clear()
        ..addAll(precision);
    }
    _perfect = r.boolean('perfect', _perfect);
    _eyedropLayer = r.boolean('eyedropLayer', _eyedropLayer);
    _selColorLayer = r.boolean('selColorLayer', _selColorLayer);
    _copyLayer = r.boolean('copyLayer', _copyLayer);
    _eraseIntensity = r.integer('eraseIntensity', _eraseIntensity, 1, 255);
    _eraseFrame = r.boolean('eraseFrame', _eraseFrame);
    _threshold = r.integer('threshold', _threshold, 0, 255);
    _contiguous = r.boolean('contiguous', _contiguous);
    _diagonal = r.boolean('diagonal', _diagonal);
    _fillAllLayers = r.boolean('fillAllLayers', _fillAllLayers);
    _shapeKind = r.oneOf('shapeKind', _shapeKind, _kShapeKinds);
    _shapeFill = r.boolean('shapeFill', _shapeFill);
    _lineWidth = r.integer('lineWidth', _lineWidth, 1, _kTypedSizeMax.round());
    _lockRatio = r.boolean('lockRatio', _lockRatio);
    _ratio = r.number('ratio', _ratio, 0.01, 100);
    _airbrushMode = r.oneOf('airbrushMode', _airbrushMode, _kAirbrushModes);
    _selShapeKind = r.oneOf('selShapeKind', _selShapeKind, _kSelShapeKinds);
    _selLockRatio = r.boolean('selLockRatio', _selLockRatio);
    _selRatio = r.number('selRatio', _selRatio, 0.01, 100);
    _selMode = r.oneOf('selMode', _selMode, _kSelModes);
    _selGrowBy = r.integer('selGrowBy', _selGrowBy, 1, kSelectionGrowMax);
    _selGrowShape = r.oneOf('selGrowShape', _selGrowShape, _kGrowShapes);
    _gradKind = r.oneOf('gradKind', _gradKind, _EditorPageState._gradKinds);
    _gradSmooth = r.boolean('gradSmooth', _gradSmooth);
    _flipFrame = r.boolean('flipFrame', _flipFrame);
    _rotateFrame = r.boolean('rotateFrame', _rotateFrame);
    _resizeFrame = r.boolean('resizeFrame', _resizeFrame);
    _invertFrame = r.boolean('invertFrame', _invertFrame);
    _hsvFrame = r.boolean('hsvFrame', _hsvFrame);
    _bcFrame = r.boolean('bcFrame', _bcFrame);
    _lvFrame = r.boolean('lvFrame', _lvFrame);
    _outlineInside = r.boolean('outlineInside', _outlineInside);
    _outlineSquare = r.boolean('outlineSquare', _outlineSquare);
    _outlineAllLayers = r.boolean('outlineAllLayers', _outlineAllLayers);
    _outlineWidth = r.integer('outlineWidth', _outlineWidth, 1, _kOutlineTypedMax.round());
    _cleanEdge = r.boolean('cleanEdge', _cleanEdge);
    _cleanEdgeWidth = r.number('cleanEdgeWidth', _cleanEdgeWidth, 0, 2);
    _resizeCleanEdge = r.boolean('resizeCleanEdge', _resizeCleanEdge);
    _resizeCleanEdgeWidth = r.number('resizeCleanEdgeWidth', _resizeCleanEdgeWidth, 0, 2);
    _resizeLockRatio = r.boolean('resizeLockRatio', _resizeLockRatio);
    _symMode = r.integer('symMode', _symMode, 0, 3);
    _symLine = r.boolean('symLine', _symLine);
    _wrapMode = r.integer('wrapMode', _wrapMode, 0, 3);
    _onionPrev = r.integer('onionPrev', _onionPrev, 0, kOnionMax);
    _onionNext = r.integer('onionNext', _onionNext, 0, kOnionMax);
    if (_onionPrev == 0 && _onionNext == 0) _onionPrev = 1; // never no frames at all
    _onionOpacity = r.integer('onionOpacity', _onionOpacity, 5, 100);
    _onionLayer = r.boolean('onionLayer', _onionLayer);
    _onionFront = r.boolean('onionFront', _onionFront);
    _onionTint = r.boolean('onionTint', _onionTint);
    _slowDrafts = r.boolean('slowDrafts', _slowDrafts);
    _curveArms = r.boolean('curveArms', _curveArms);
    _strokeDraft = r.boolean('strokeDraft', _strokeDraft);
    _moveSelectionMode = r.boolean('moveSelectionMode', _moveSelectionMode);
    _moveFrameMode = r.boolean('moveFrameMode', _moveFrameMode);
    if (_moveSelectionMode && _moveFrameMode) _moveFrameMode = false; // one toggle, one mode
    _echoFrame = r.boolean('echoFrame', _echoFrame);
    _echoThis = r.boolean('echoThis', _echoThis);
    _echoBefore = r.boolean('echoBefore', _echoBefore);
    _echoAfter = r.boolean('echoAfter', _echoAfter);
    _echoAdvance = r.boolean('echoAdvance', _echoAdvance);
    if (!_echoThis && !_echoBefore && !_echoAfter) _echoThis = true; // never no frames at all
    final constrain = r.oneOf('constrain', _constrainMode.name, [for (final m in ConstrainMode.values) m.name]);
    _constrainMode = ConstrainMode.values.firstWhere((m) => m.name == constrain);
    _grid = r.boolean('grid', _grid);
    final div = r.integer('gridDivisions', _gridDivisions, 0, 16);
    _gridDivisions = kGridDivisionChoices.contains(div) ? div : _gridDivisions;
    _playFollow = r.boolean('playFollow', _playFollow);
    _framePill = r.boolean('framePill', _framePill);
    _framePillPos = Offset(
      r.number('framePillX', _framePillPos.dx, 0, 1),
      r.number('framePillY', _framePillPos.dy, 0, 1),
    );
  }

  /// The scope of the three adjustment tools. Their verbs are sent when the toggle changes and
  /// not on a tool select, so a remembered Frame scope reaches the engine, and the Journal,
  /// through here: the restore and the replay baseline both call it.
  void _pushAdjustScopes() {
    _send('SetHsvScope(${_hsvFrame ? 'Frame' : 'Layer'})');
    _send('SetBcScope(${_bcFrame ? 'Frame' : 'Layer'})');
    _send('SetLevelsScope(${_lvFrame ? 'Frame' : 'Layer'})');
  }

  /// Bring the engine in line with the fields after a restore or a reset: the tool, every
  /// setting `_selectTool` would push, and the adjustment scopes.
  void _pushRestoredToolSettings() {
    if (!_engineReady) return;
    _resendEngineTool();
    _pushToolSettings();
    _pushAdjustScopes();
    // The engine holds the primary and `_refreshState` reads it back from there, so a restored
    // color that is not sent here is lost at the next refresh.
    _send('SetPrimaryColor(${_hex(_primary)})');
    _pushOnion(); // not a verb: the engine takes it over FFI, the Journal never sees it (ADR 0087)
    if (_tool == 'Gradient') {
      _send('SetGradientType($_gradKind)');
      _send('SetGradientSmoothstep($_gradSmooth)');
      _send(_gradStopsDsl());
    }
    if (_isPrecision) _parkReticle();
    _redraw();
  }

  /// Read the stored settings into the fields and the engine. Called once, from
  /// `_loadToolOrder`, after the toolbar preferences (the hidden-tools rule below needs them).
  /// `_initPersistence` waits for it before it opens the drawing, so the Journal's baseline is
  /// taken from the restored settings.
  void _restoreToolSettings(SharedPreferences prefs) {
    final r = ToolSettingsReader.parse(prefs.getString(kToolSettingsPref));
    if (!r.isEmpty && mounted) {
      setState(() => _applyToolSettings(r));
      // ADR 0054 / 0057: mirroring and Wrap never outlive their tool's tile. A tile hidden
      // since the settings were stored turns its mode off here.
      _syncMirrorToShown();
      _pushRestoredToolSettings();
    }
    _toolPrefsSaved = encodeToolSettings(_toolSettingsMap());
    _toolPrefsLoaded = true;
  }

  /// Book a save of the tool settings (called by every setState). One timer at a time: a burst
  /// of rebuilds costs one comparison a second later.
  void _touchToolSettings() {
    if (!_toolPrefsLoaded || _toolPrefsTimer != null) return;
    _toolPrefsTimer = Timer(const Duration(seconds: 1), () {
      _toolPrefsTimer = null;
      _saveToolSettingsNow();
    });
  }

  /// Store the settings if they differ from what was stored last. Synchronous up to the
  /// preference write, so dispose and the app going to the background can call it.
  void _saveToolSettingsNow() {
    if (!_toolPrefsLoaded) return;
    // The in-place edit of a Live layer borrows the tools and puts them back (ADR 0064):
    // nothing it sets is the artist's own choice.
    if (_liveRestore != null) return;
    final now = encodeToolSettings(_toolSettingsMap());
    if (now == _toolPrefsSaved) return;
    _toolPrefsSaved = now;
    SharedPreferences.getInstance().then((p) => p.setString(kToolSettingsPref, now)).catchError((_) => false);
  }

  /// ☰ → View → Reset tool settings: every tool option back to how a fresh install has it, and
  /// the remembered content choices cleared (gradient colors, pattern, Font, emoji). The
  /// toolbar layout, the palettes, the Grid and the drawing are not touched (user decisions
  /// 2026-12-05).
  Future<void> _resetToolSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.resetToolSettingsTitle),
        content: Text(ctx.l10n.resetToolSettingsBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          FilledButton(
            key: const ValueKey('reset-tool-settings-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.resetToolSettingsConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Leaving for the default tool first ends every Draft and pending adjustment the usual way.
    if (_symOn) _setSymmetry(0, keepAxes: false);
    _selectTool('Pencil');
    final grid = _grid, gridDivisions = _gridDivisions;
    setState(() {
      _applyToolSettings(ToolSettingsReader.parse(_toolDefaultsJson));
      _grid = grid;
      _gridDivisions = gridDivisions;
      _symAx = null;
      _symAy = null;
      // The older per-feature preferences.
      _aa = false;
      _pixelTap = false;
      _pickReturn = true;
      for (var i = 0; i < _gradExtra.length; i++) {
        _gradExtra[i] = _gradExtraDefaults[i];
      }
      _gradCount = 2;
      _gradDither = DitherKind.off;
      _gradDitherLast = DitherKind.bayer4;
      _pattern = null;
      _patternOn.clear();
      _patternRecents.clear();
      _patternOnColor = kPatternOnDefault;
      _patternOffColor = kPatternOffDefault;
      _textAlign = TextAlignX.left;
      _textLetterSp = 0;
      _textLineSp = 0;
      _textSize = 1;
      _textRecents = const [];
      _textLastWrap = null;
      final lib = _emojiLib;
      if (lib != null && lib.length > 0) _emojiId = lib.ids[0];
      _emojiScale = 1;
      _emojiRecents = const [];
    });
    _pushRestoredToolSettings();
    _saveToolSettingsNow();
    _persistAa();
    _persistPixelTap();
    _persistPickReturn();
    _persistGradient();
    _persistPattern();
    _persistEmojiSettings();
    // The Font last: its glyphs load from the bundle.
    final fonts = _fontLib;
    if (fonts != null) {
      final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en'; // l10n-ignore: language code
      final id = fonts.defaultFontId(lang);
      try {
        final font = await fonts.load(id);
        if (!mounted) return;
        setState(() {
          _textFontId = id;
          _textFont = font;
        });
      } catch (e) {
        debugPrint('reset tool settings: default font unavailable: $e');
      }
    }
    await _persistTextSettings();
    if (mounted) _toast(appL10n.resetToolSettingsDone);
  }
}
