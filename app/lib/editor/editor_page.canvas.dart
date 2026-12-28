part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// The canvas rendering widget, multi-touch draw/pan/zoom gestures, and the
// gesture-safe tooltip help band.
// The help band's leading symbol.
const _kHelpIconColor = Color(0xFF6DAA2C);

// The control tips of the Layer / Frame scope toggle most transform and adjustment tools
// share, in the toggle's order.
const _kScopeHelp = [HelpTopic.scopeLayer, HelpTopic.scopeFrame];

extension _EditorCanvas on _EditorPageState {

  // Non-interactive help band at the very bottom. It moves the tool buttons up and out of
  // Android's bottom swipe-to-switch-app gesture zone, and teaches the current tool.
  // `compact` (landscape) drops to one text line and a smaller minimum gesture pad — vertical
  // space is scarce there and the band sits under the canvas column, not the tool grid.
  Widget _buildTooltipBand(BuildContext context, {bool compact = false}) {
    final l10n = context.l10n;
    final topic = _liveHelpTopic;
    if (topic != null) {
      return HelpBand(
        icon: _helpTopicIcon(topic),
        name: helpTopicName(l10n, topic),
        separator: kHelpNameSeparator,
        tip: helpTopicTip(l10n, topic),
        pulse: _helpSeq,
        compact: compact,
      );
    }
    final tool = tools.firstWhere((t) => t.dsl == _tool, orElse: () => tools.first);
    return HelpBand(
      icon: tool.iconWidget(size: HelpBand.iconSize, color: _kHelpIconColor),
      tip: toolTip(l10n, _isCurveTool ? _curveTipId : _tool),
      compact: compact,
    );
  }

  // The control tip to show, or null for the tool's own tip. A topic whose control is no
  // longer on screen (the AA chip hides with a Square brush, the Hold chip with Precision off)
  // gives way to the tool's tip rather than explaining something the artist cannot see.
  HelpTopic? get _liveHelpTopic {
    final topic = _helpTopic;
    if (topic == null) return null;
    final shown = switch (topic) {
      HelpTopic.moveFrame || HelpTopic.moveLayer || HelpTopic.moveSelection => _tool == 'Move',
      HelpTopic.draft => _kCoatTools.contains(_tool),
      HelpTopic.pixelTap => _kPixelTapTools.contains(_tool),
      HelpTopic.aa => _aaCapable,
      HelpTopic.precision => _precisionCapable,
      HelpTopic.hold => _isPrecision,
      HelpTopic.diagonal => _contiguous,
      HelpTopic.ratio => _tool == 'Shape' ? _lockRatio : _selLockRatio,
      HelpTopic.width => _tool == 'Line' || _isCurveTool || !_shapeFill,
      HelpTopic.curveCorner => _curvePillPoint != null,
      HelpTopic.cleanEdgeLine => _tool == 'Rotate' ? _cleanEdge : _resizeCleanEdge,
      HelpTopic.scaleX || HelpTopic.scaleY => _hasResizeDraft,
      HelpTopic.resizeLock => _hasResizeDraft || _tf != null,
      HelpTopic.transformBox => _tf != null,
      // Every other control stays on its tool's row, and a tool change clears the topic.
      _ => true,
    };
    return shown ? topic : null;
  }

  // The symbol that leads a control tip: the control's own symbol where it has one (which is
  // how a symbol-only chip gets its word back), else the icon of the tool it belongs to.
  Widget _helpTopicIcon(HelpTopic topic) {
    const size = HelpBand.iconSize;
    const color = _kHelpIconColor;
    Widget toolIcon() =>
        tools.firstWhere((t) => t.dsl == _tool, orElse: () => tools.first).iconWidget(size: size, color: color);
    Widget constrain(ConstrainMode mode) => SizedBox.square(
          dimension: size,
          // Painted in a larger box and scaled down: the glyph's 2 px rays are tuned for the
          // pill's 34 px button, and would be all stroke at 13 px.
          child: FittedBox(
            child: SizedBox.square(dimension: 26, child: CustomPaint(painter: ConstrainGlyphPainter(mode, color))),
          ),
        );
    return switch (topic) {
      HelpTopic.slow => const SlowSymbol(size: size, color: color),
      HelpTopic.draft => const FittedBox(child: _DraftSymbol(color: color)),
      HelpTopic.framePill => const FittedBox(child: FramePillSymbol(color: color)),
      HelpTopic.pixelTap => const PixelTapSymbol(size: size, color: color),
      HelpTopic.mirrorLine => const Icon(Icons.visibility, size: size, color: color),
      HelpTopic.precision || HelpTopic.hold => const Icon(Icons.gps_fixed, size: size, color: color),
      HelpTopic.constrainFree => constrain(ConstrainMode.free),
      HelpTopic.constrainStraight => constrain(ConstrainMode.straight),
      HelpTopic.constrainDiagonal => constrain(ConstrainMode.diagonal),
      HelpTopic.constrainIsometric => constrain(ConstrainMode.isometric),
      HelpTopic.selectLayer => const MakapixIcon(MpxIcons.selLyr, size: size, color: color),
      HelpTopic.echoAdvance => const Icon(Icons.skip_next, size: size, color: color),
      HelpTopic.curveCorner => const Icon(Icons.expand_less, size: size, color: color),
      HelpTopic.transformBox => const Icon(Icons.transform, size: size, color: color),
      _ => toolIcon(),
    };
  }

  // The control tip of the Constrain pill's [mode].
  HelpTopic _constrainTopic(ConstrainMode mode) => switch (mode) {
        ConstrainMode.free => HelpTopic.constrainFree,
        ConstrainMode.straight => HelpTopic.constrainStraight,
        ConstrainMode.diagonal => HelpTopic.constrainDiagonal,
        ConstrainMode.isometric => HelpTopic.constrainIsometric,
      };

  // ---- canvas pills (CONTEXT.md): compact floating button groups over the canvas corners ----

  // The shared pill body: a dark rounded capsule holding one or more round buttons.
  Widget _canvasPill({required List<Widget> children, Key? key}) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xE0141618),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  // ---- Constrain pill (ADR 0050): top-left, one button, one symbol, no text ----

  // A tap cycles Free → Straight → Diagonal → Isometric (ADR 0055) → Free. The button shows the current mode as a
  // symbol (ConstrainGlyphPainter) and turns green while a constraint is on; the mode's name
  // is the tooltip only (user decision 2026-12-01: no text on the pill). The mode applies from
  // the next pointer event, so a tap between two drags of the same Draft is enough.
  Widget _constrainPill() {
    final l10n = context.l10n;
    final on = _constrainMode != ConstrainMode.free;
    // The floating tooltip says what the band says (ADR 0056).
    final tip = helpTopicTooltip(l10n, _constrainTopic(_constrainMode));
    // On Free the whole pill is drawn at 60% opacity (user decision 2026-12-01): present and
    // tappable, but receding until a constraint is on.
    return Opacity(
      key: const ValueKey('constrain-pill-opacity'),
      opacity: on ? 1.0 : 0.6,
      child: _constrainPillBody(tip, on),
    );
  }

  Widget _constrainPillBody(String tip, bool on) {
    return _canvasPill(key: const ValueKey('constrain-pill'), children: [
      Tooltip(
        message: tip,
        child: Material(
          color: on ? const Color(0xFF30A050) : const Color(0xFF2A2D33),
          shape: const CircleBorder(),
          child: InkWell(
            key: ValueKey('constrain-pill-${_constrainMode.name}'),
            customBorder: const CircleBorder(),
            onTap: _cycleConstrain,
            child: SizedBox(
              width: 34,
              height: 34,
              child: CustomPaint(
                painter: ConstrainGlyphPainter(_constrainMode, on ? Colors.white : Colors.white70),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  void _cycleConstrain() {
    HapticFeedback.selectionClick();
    setState(() => _constrainMode = _constrainMode.next);
    _showHelp(_constrainTopic(_constrainMode)); // the mode just entered
  }

  // ---- Frame pill (ADR 0084): Previous, Play / Pause, Next; wherever the artist put it ----

  // The buttons are the Play tool's own (`_stepFrame`, `_togglePlay`), so they keep its
  // contract: a step pauses first and wraps at the ends, and pausing returns to the Active
  // frame. With one frame the pill is dimmed and dead; with one frame left to PLAY (the others
  // hidden, ADR 0082) only its middle button is.
  Widget _framePillLayer() {
    final l10n = context.l10n;
    return FramePill(
      position: _framePillPos,
      playing: _playing,
      canStep: engine.frameCount > 1,
      canPlay: engine.shownFrameCount > 1,
      onStep: _stepFrame,
      onPlayPause: _togglePlay,
      onMoved: (p) => setState(() => _framePillPos = p),
      previousTooltip: l10n.optPrevFrame,
      playTooltip: l10n.playbackPlay,
      pauseTooltip: l10n.playbackPause,
      nextTooltip: l10n.optNextFrame,
    );
  }

  // ---- Selection pill: over the canvas's bottom-right corner ----

  // Shown only while a selection exists (`_selectionEdges.isNotEmpty`; the engine treats zero
  // selected pixels as "no selection", so any op that empties the selection — including this
  // menu's own Select None — hides it). Hosts the two selection-wide actions that apply no matter
  // which tool is active; they were removed from row-1 of the selection tools in favor of this
  // single always-visible spot.
  Widget _selectionPill() {
    return _canvasPill(children: [
      _selMenuButton(Icons.deselect, context.l10n.selectNone, () => _act('SelectNone()')),
      const SizedBox(width: 3),
      _selMenuButton(Icons.tonality, context.l10n.selectInvert, () => _act('InvertSelection()')),
    ]);
  }

  // A round icon button sized for the compact pill (deliberately smaller than the usual touch
  // target — the menu must cover as little of the canvas as possible).
  Widget _selMenuButton(IconData icon, String tooltip, VoidCallback onTap,
      {Color color = const Color(0xFF2A2D33), Color iconColor = Colors.white70}) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: iconColor),
          ),
        ),
      ),
    );
  }

  // ---- Commit pill: over the canvas's bottom-left corner ----

  // Shown whenever a draft of any kind is pending (`_hasAnyDraft`: shape/gradient figure,
  // selection-shape draft, floating paste, move draft, free-angle rotate, pending HSV /
  // Brightness-Contrast adjustment). It is the ONLY
  // commit/cancel surface — row-1 no longer carries per-tool Commit/Cancel buttons — and it
  // vanishes with the draft, however it resolves (commit, cancel, or the implicit cancel when
  // switching tools in row-3).
  Widget _commitPill() {
    return _canvasPill(children: [
      _selMenuButton(Icons.close, context.l10n.commonCancel, _cancelActiveDraft,
          color: const Color(0xFFB03A3A), iconColor: Colors.white),
      const SizedBox(width: 3),
      Stack(clipBehavior: Clip.none, children: [
        _selMenuButton(Icons.check, context.l10n.draftCommit, _commitActiveDraft,
            color: const Color(0xFF30A050), iconColor: Colors.white),
        // A Text Draft with Missing-glyph markers: committing leaves those characters blank.
        if (_isTextTool && (_text?.layout.missing.isNotEmpty ?? false))
          const Positioned(right: 0, top: 0, child: _AmberDot()),
      ]),
      // Keep live (ADR 0064): the Draft becomes a Live layer, or an Effect on the layer.
      if (_canKeepLive) ...[
        const SizedBox(width: 3),
        KeyedSubtree(
          key: const ValueKey('keep-live'),
          child: _selMenuButton(Icons.auto_awesome, context.l10n.liveKeepLive, _keepLiveActiveDraft,
              color: const Color(0xFF3A6FB0), iconColor: Colors.white),
        ),
      ],
    ]);
  }

  // Commit / cancel whichever draft is pending. At most one draft can exist at a time (every tool
  // switch cancels the outgoing tool's draft), so a first-match dispatch is exact.
  void _commitActiveDraft() {
    if (_tf != null) {
      _closeTfBox(commit: true); // the Transform box (ADR 0086): one Effects change, then the sheet
    } else if (_isDraftTool && _hasShapeDraft) {
      _commitShape();
    } else if (_isSelDraftTool && _hasSelDraft) {
      _commitSelDraft();
    } else if (_polyDraftOpen) {
      _commitPolyDraft();
    } else if (_isTextTool && _text != null) {
      _commitText();
    } else if (_isEmojiTool && _emoji != null) {
      _commitEmoji();
    } else if (_curveDraftOpen) {
      _commitCurve();
    } else if (_isCopyPaste && _hasPasteDraft) {
      _act('PasteCommit()');
    } else if (_hasStrokeDraft) {
      _commitStrokeDraft();
    } else if (_tool == 'Move' && _hasMoveDraft) {
      _commitMoveDraft();
    } else if (_tool == 'Rotate' && _hasRotateDraft) {
      unawaited(_busyThen(_commitRotateDraft, layers: _rotateFrame ? _layerList().length : 1));
    } else if (_tool == 'Resize' && _hasResizeDraft) {
      unawaited(_busyThen(_commitResizeDraft, layers: _resizeFrame ? _layerList().length : 1));
    } else if (_tool == 'HsvShift' && _hasHsvDraft) {
      _commitHsvDraft();
    } else if (_tool == 'BrightnessContrast' && _hasBcDraft) {
      _commitBcDraft();
    } else if (_tool == 'Levels' && _hasLevelsDraft) {
      _commitLevelsDraft();
    }
  }

  void _cancelActiveDraft() {
    if (_tf != null) {
      _closeTfBox(commit: false);
    } else if (_isDraftTool && _hasShapeDraft) {
      final back = _fxEdit; // a Gradient overlay under edit: cancel leaves it as it was
      _cancelShapeDraft();
      _returnToEffects(back);
    } else if (_isSelDraftTool && _hasSelDraft) {
      _cancelSelDraft();
    } else if (_polyDraftOpen) {
      _cancelPolyDraft();
    } else if (_isTextTool && _text != null) {
      _cancelText();
    } else if (_isEmojiTool && _emoji != null) {
      _cancelEmoji();
    } else if (_curveDraftOpen) {
      _cancelCurve(); // a Curve layer under edit stays as it was
    } else if (_isCopyPaste && _hasPasteDraft) {
      _act('PasteCancel()');
    } else if (_hasStrokeDraft) {
      _cancelStrokeDraft();
    } else if (_tool == 'Move' && _hasMoveDraft) {
      _cancelMoveDraft();
    } else if (_tool == 'Rotate' && _hasRotateDraft) {
      _cancelRotateDraft();
    } else if (_tool == 'Resize' && _hasResizeDraft) {
      _cancelResizeDraft();
    } else if (_tool == 'HsvShift' && _hasHsvDraft) {
      _resetHsvDraft();
    } else if (_tool == 'BrightnessContrast' && _hasBcDraft) {
      _resetBcDraft();
    } else if (_tool == 'Levels' && _hasLevelsDraft) {
      _resetLevelsDraft();
    }
  }

  Widget _buildCanvas() {
    return LayoutBuilder(builder: (context, c) {
      final box = Size(c.maxWidth, c.maxHeight);
      _lastCanvasBox = box; // cached for the keyboard zoom Commands' focal-point math
      final (vScale, vOff) = _view(box);
      // The display image is storage-sized under the overscan view; offset it so the canvas stays
      // put on screen (the gutter extends past the edges). Equals vOff in the normal view.
      final vImgOff = _imageOffset(vScale, vOff);
      // [G-23] A playback composite is canvas-sized, so it must NOT be shifted by the gutter.
      final vPaintOff = _imageIsCanvasSized ? vOff : vImgOff;
      return Container(
        color: const Color(0xFF222428),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            _finishViewGlide(); // a touch never lands on a view that is still moving (ADR 0048)
            // Mouse downs without the primary button are never strokes: right-click picks the
            // color under the cursor (the Eyedropper convention), middle/other buttons are
            // inert. Touch and pen pointers keep the untouched path below.
            if (e.kind == PointerDeviceKind.mouse && (e.buttons & kPrimaryButton) == 0) {
              if ((e.buttons & kSecondaryButton) != 0) _secondaryPick(e.localPosition, box);
              return;
            }
            _touchPos[e.pointer] = e.localPosition;
            _pointerStamp = e.timeStamp;
            if (_touchPos.length == 1) _drawKind = e.kind;
            if (_touchPos.length >= 2) {
              // a second finger → pan/zoom; abort any single-finger draw in progress
              if (!_pinching) {
                if (_drawPointer != null) {
                  _cancelDraw();
                  _drawPointer = null;
                }
                _startPinch();
              } else {
                // A third finger changes which pair the pinch is measured from, so re-anchor
                // against the fingers actually on glass — otherwise the view jumps [G-09].
                _startPinch();
              }
            } else {
              // first finger → draw (unless this tool doesn't draw on the canvas). The Rotate and
              // Resize tools are otherwise inert, but accept their handle drag while a draft is
              // open. A held Space pans with ANY tool, inert ones included.
              if (_spacePanning || !_isInertCanvasTool || _isRotateHandleActive || _isResizeHandleActive || _tf != null) {
                _drawPointer = e.pointer;
                _beginDraw(e.localPosition, box);
              }
            }
          },
          onPointerMove: (e) {
            if (!_touchPos.containsKey(e.pointer)) return;
            _touchPos[e.pointer] = e.localPosition;
            if (_pinching) {
              _updatePinch(box);
              return;
            }
            if (e.pointer == _drawPointer) _continueDraw(e.localPosition, box);
          },
          onPointerUp: (e) {
            _pointerStamp = e.timeStamp;
            _endTouch(e.pointer, cancel: false);
          },
          onPointerCancel: (e) => _endTouch(e.pointer, cancel: true),
          onPointerHover: (e) => _canvasHoverPos = e.localPosition,
          // Bare mouse wheel = zoom around the cursor (pixel-editor convention; the canvas never
          // scrolls). Ignored while a stroke or pinch is in flight so an established gesture's
          // screen→canvas mapping never shifts under the pointer.
          onPointerSignal: (e) {
            if (e is! PointerScrollEvent) return;
            if (_drawPointer != null || _pinching) return;
            final factor =
                math.pow(_kWheelZoomStep, -e.scrollDelta.dy / _kWheelNotchDelta).toDouble();
            _zoomAt(box, e.localPosition, _zoom * factor);
          },
          // Desktop trackpads (Windows precision touchpads): two-finger scroll pans the view,
          // pinch zooms around the cursor. Both arrive on this pan/zoom event stream, distinct
          // from wheel PointerScrollEvents and from touch-screen pointers. Each update applies
          // the touch pinch math from gesture-start state: the canvas point under the start
          // cursor stays under the cursor shifted by the cumulative pan (a pure scroll is the
          // scale==1 case, a pure pinch the pan==0 case; mixtures compose drift-free).
          onPointerPanZoomStart: (e) {
            // A trackpad gesture that BEGINS during a stroke or pinch is ignored outright: its
            // accumulated transform would otherwise land in one jump at stroke end [G-10].
            if (_drawPointer != null || _pinching) return;
            _finishViewGlide();
            _trackpadGesture = true;
            _trackpadStartZoom = _zoom;
            _trackpadStartPan = _pan;
            // Anchor on the tracked hover position, not the event's — which this code already
            // distrusts. With no hover, fall back to the canvas center rather than an untrusted
            // event position [G-10].
            _trackpadStartFocal = _canvasHoverPos ?? Offset(box.width / 2, box.height / 2);
          },
          onPointerPanZoomEnd: (e) => _trackpadGesture = false,
          onPointerPanZoomUpdate: (e) {
            if (!_trackpadGesture) return; // began mid-stroke/pinch, or already ended
            if (_drawPointer != null || _pinching) return;
            final newZoom = (_trackpadStartZoom * e.scale).clamp(_minZoom(box), _maxZoom(box));
            final (s0, off0) = _view(box, zoom: _trackpadStartZoom, pan: _trackpadStartPan);
            final c = (_trackpadStartFocal - off0) / s0; // focal point in canvas space
            final s1 = _fitScale(box) * newZoom;
            setState(() {
              _zoom = newZoom;
              _pan = (_trackpadStartFocal + e.pan) - c * s1 - _centeredOffset(box, s1);
            });
          },
          child: Stack(fit: StackFit.expand, children: [
            // The image repaints from the notifier (so playback updates it without rebuilding the
            // rest of the tree); a RepaintBoundary keeps that repaint isolated to the canvas.
            ValueListenableBuilder<ui.Image?>(
              valueListenable: _imageVN,
              builder: (_, img, _) => RepaintBoundary(
                child: CustomPaint(painter: CanvasPainter(img, vScale, vPaintOff, devicePixelRatio: MediaQuery.devicePixelRatioOf(context)), size: Size.infinite),
              ),
            ),
            // The pixel grid is a SCREEN-space overlay (thin hairlines on the pixel boundaries), not
            // baked into the upscaled canvas — so it stays 1px thin at any zoom. Rebuilds with the
            // outer build on zoom/pan; its own RepaintBoundary keeps the ~1000-point line list from
            // being re-recorded when a sibling layer (ants, image) repaints. [battery F1]
            if (_grid)
              RepaintBoundary(
                child: CustomPaint(
                  painter: GridPainter(engine.width, engine.height, vScale, vOff),
                  size: Size.infinite,
                ),
              ),
            // The division lines: above the pixel grid, and shown at every zoom.
            if (_gridDivisions > 0)
              RepaintBoundary(
                child: CustomPaint(
                  key: const ValueKey('grid-divisions'),
                  painter: DivisionGridPainter(engine.width, engine.height, vScale, vOff, _gridDivisions),
                  size: Size.infinite,
                ),
              ),
            // The symmetry axis (ADR 0026): dashed magenta line(s), above the grid and the onion
            // skin, below the cursor and handles; hidden during playback and whenever the active
            // tool does not mirror (user decisions) — the setting stays on, only the lines go.
            // The Mirror tool itself shows them with the drag handle (ADR 0054). With the tool's
            // eye chip off (ADR 0089) the drawing tools show no line at all, and the Mirror tool
            // a faint one: it is what its canvas drag moves.
            if (_symOn && !_playing && (_isMirrorTool || (_symLine && _kMirrorTools.contains(_tool))))
              RepaintBoundary(
                child: CustomPaint(
                  painter: SymmetryAxisPainter(engine.width, engine.height, _symHAxis, _symVAxis, vScale, vOff,
                      moving: _isMirrorTool, faint: !_symLine),
                  size: Size.infinite,
                ),
              ),
            // Overlays repaint off _overlayVN so a freehand stroke can update them without a
            // full-tree setState (which would rebuild the per-tile-FFI film-roll/layer strips on
            // every pointer move). vScale/vOff are captured from the enclosing LayoutBuilder and are
            // stable during a stroke (a pinch goes through setState). [audit F-9]
            // The RepaintBoundary confines ants-phase and per-move overlay repaints to THIS layer;
            // without it every tick re-recorded the whole route (measured +1.2 W idle,
            // docs/battery/BASELINE.md). [battery F1]
            ValueListenableBuilder<int>(
              valueListenable: _overlayVN,
              builder: (_, _, _) => RepaintBoundary(
                  child: Stack(fit: StackFit.expand, children: [
                if (!_isRuler && _rulerPinned && _hasRuler)
                  // Pinned ruler: a simplified, semitransparent echo of the measurement lines
                  // while another tool is active. Drawn FIRST so the active tool's overlays and
                  // handles stay on top; purely visual — it never participates in hit-testing.
                  CustomPaint(
                    painter: PinnedRulerPainter(_rulerA!, _rulerB!, vScale, vOff,
                        c: _rulerAngle ? _rulerC : null),
                    size: Size.infinite,
                  ),
                CustomPaint(painter: OutlinePainter(_outlineEdges, vScale, vImgOff, _antPhase), size: Size.infinite),
                if (_isCursorTool && _tf == null)
                  // Amber marching outline around the EXACT pixels the actuate button would draw —
                  // a distinct visual from the selection's black/white ants (the airbrush shows its
                  // spray disc, an approximation, due to its randomized dabs).
                  Builder(builder: (_) {
                    var fp = _footprintEdges(_cursorX, _cursorY, airbrush: _tool == 'Airbrush');
                    // Pixel tap (ADR 0067, user decision): the brush outline stays, so a Size
                    // change still shows, and the one pixel Draw will paint is outlined too.
                    if (_pixelTapLive) {
                      fp = [...fp, ..._footprintEdges(_cursorX, _cursorY, airbrush: false, sizeOverride: 1)];
                    }
                    return CustomPaint(
                      painter: CursorOutlinePainter(
                        fp,
                        vScale,
                        vOff,
                        _antPhase,
                        // The mirrored ghost reticle(s) under symmetry (ADR 0026).
                        ghost: _kMirrorTools.contains(_tool) ? _mirrorEdges(fp) : const [],
                      ),
                      size: Size.infinite,
                    );
                  }),
                if (_isDraftTool && _hasShapeDraft)
                  // draggable endpoint handles for the uncommitted figure
                  // (on the figure as shown: a layer's Transform moves it, ADR 0076)
                  CustomPaint(
                    painter: HandlePainter([_shownShape.a, _shownShape.b], vScale, vOff),
                    size: Size.infinite,
                  ),
                if (_tool == 'Shape' && _hasShapeDraft)
                  // rotate handle: drag the reticle to rotate the shape about its center
                  Builder(builder: (_) {
                    final sh = _shownShape;
                    return CustomPaint(
                      painter: ShapeRotateHandlePainter((sh.a + sh.b) / 2, sh.b, sh.rot, vScale, vOff,
                          typedDeg: _shapeTypedDeg),
                      size: Size.infinite,
                    );
                  }),
                if (_hasTipHandle)
                  // Triangle apex-skew handle: a diamond that slides along the top edge
                  _tipHandlePaint(vScale, vOff),
                if (_isRotateHandleActive && _rotDraftRect != null)
                  // Rotate "Angle" handle: drag the reticle to rotate the involved pixels (the
                  // semitransparent draft preview lives in the composited image). Reuses the Shape
                  // tool's rotate-handle painter for a consistent look + live degree readout, with
                  // the arm pinned to the bbox's right border when un-rotated (must match
                  // _rotDraftReticle, the drag hit-test).
                  CustomPaint(
                    painter: ShapeRotateHandlePainter(_shownCell(_rotDraftCenter, _draftVia(rotate: true)),
                        _rotDraftCorner, _rotShownAngle, vScale, vOff,
                        arm: _rotDraftArm(vScale), typedDeg: _rotTypedDeg),
                    size: Size.infinite,
                  ),
                if (_isResizeHandleActive && _resizeDraftRect != null)
                  // Resize "Scale" handle: dashed outline of the scaled rect + a corner knob to
                  // drag (the semitransparent draft preview lives in the composited image). The
                  // knob position must match _resizeReticle, the drag hit-test.
                  CustomPaint(
                    painter: ResizeHandlePainter(
                        _resizeDraftCenter, _resizeSx, _resizeSy, _resizeDraftRect!, vScale, vOff,
                        via: _draftVia(rotate: false)),
                    size: Size.infinite,
                  ),
                if (_isSelDraftTool && _hasSelDraft) ...[
                  // The uncommitted selection draft: distinct cyan marching ants (vs the committed
                  // selection's black/white ants, still shown behind it) + draggable endpoint reticles.
                  CustomPaint(
                    painter: SelectionDraftPainter(_selDraftEdges, vScale, vOff, _antPhase),
                    size: Size.infinite,
                  ),
                  CustomPaint(
                    painter: HandlePainter([_selA!, _selB!], vScale, vOff),
                    size: Size.infinite,
                  ),
                ],
                if (_polyDraftOpen) ...[
                  // The Poly draft: the same cyan ants around the pixels it would select, plus
                  // the outline through its corners and a marker on each.
                  CustomPaint(
                    painter: SelectionDraftPainter(_selDraftEdges, vScale, vOff, _antPhase),
                    size: Size.infinite,
                  ),
                  CustomPaint(
                    painter: PolyDraftPainter(_polyPts, vScale, vOff, active: _polyDrag),
                    size: Size.infinite,
                  ),
                ],
                if (_tf != null) ..._tfOverlays(vScale, vOff), // the Transform box (ADR 0086)
                if (_isTextTool) ..._textOverlays(vScale, vOff),
                if (_isEmojiTool) ..._emojiOverlays(vScale, vOff),
                if (_isCurveTool) ..._curveOverlays(vScale, vOff),
                if (_isRuler && _hasRuler)
                  // measurement line + endpoint coords + length (never drawn to the canvas);
                  // in Angle mode a second arm A→C plus the angle at the vertex
                  CustomPaint(
                    painter: RulerPainter(_rulerA!, _rulerB!, vScale, vOff,
                        c: _rulerAngle ? _rulerC : null),
                    size: Size.infinite,
                  ),
              ])),
            ),
          ]),
        ),
      );
    });
  }

  // Right-click (secondary-button) pick: sample the color under the cursor with the engine's
  // Eyedropper — honoring its Frame/Layer source toggle — without changing the active shell
  // tool. The engine tool is swapped for the one sample and restored, all through normal
  // journaled verbs, so replay stays faithful. Inert mid-stroke/pinch/draft (a tool swap
  // would corrupt them, mirroring the hold-Alt spring's guards), while precision pen-down
  // holds an open cursor stroke, and during playback (the vsync clock owns the engine).
  void _secondaryPick(Offset pos, Size box) {
    if (_drawPointer != null || _pinching || _hasAnyDraft || _penDown || _playing) return;
    final p = _toCanvas(pos, box);
    if (p.dx < 0 || p.dy < 0) return; // gutter click: nothing to pick
    final x = p.dx.toInt(), y = p.dy.toInt();
    if (x >= engine.width || y >= engine.height) return;
    // UI-only shell tools (transform groups, Play, Ruler) have no engine draw tool to restore;
    // any tool serves — their canvas is inert anyway.
    final restore = _engineToolName ?? 'Move'; // l10n-ignore: tool id
    if (restore == 'Eyedropper') {
      _send('PointerDown($x,$y); PointerUp()');
    } else {
      _send('SelectTool(Eyedropper); PointerDown($x,$y); PointerUp()');
      _send('SelectTool($restore)');
    }
    _syncPickedPrimary(); // mirror the pick into the swatch
  }

  // A finger left the canvas (lifted or canceled). End the pinch or the draw as appropriate; once
  // pinching, drawing stays suspended until every finger has lifted.
  void _endTouch(int pointer, {required bool cancel}) {
    _touchPos.remove(pointer);
    if (_pinching) {
      if (_touchPos.length < 2) {
        _pinching = false; // back to ≤1 finger: stop pinching, don't draw
      } else {
        // Still pinching, but with a DIFFERENT pair of fingers: re-anchor from the current two
        // and the current zoom/pan, instead of re-pairing against the original anchors [G-09].
        _startPinch();
      }
      return;
    }
    if (pointer == _drawPointer) {
      if (cancel) {
        _cancelDraw();
      } else {
        _endDraw();
      }
      _drawPointer = null;
    }
  }

  // ---- single-pointer draw helpers (driven by the multi-touch state machine above) ----

  // The Move / Move-selection / Paste drags are incremental (the engine takes deltas), so a
  // constraint (the Constrain pill, or a held Shift; ADR 0050) can't be a point transform there:
  // these two helpers track the drag's ORIGIN and the total already sent (TotalDragTracker), and
  // each move sends the corrective delta toward the (constrained; geared, when Slow) total — the
  // engine's accumulated position always equals the intended total, with no drift off the
  // direction and no jump when the constraint lands mid-drag. Slow (ADR 0020) gears the drag by draftGearDivisor at the view scale
  // captured at begin (a second finger ends the drag, so the scale can't change under it).
  // A geared drag reads sub-pixel canvas positions; a 1:1 drag keeps the historical floored
  // path untouched — the two must not be mixed (a floored origin under a raw position would
  // bias the total by up to a pixel).
  void _beginTotalDrag(Offset pos, Size box) {
    final (scale, _) = _view(box);
    final divisor = _slowDrafts ? draftGearDivisor(scale) : 1.0;
    final origin = divisor > 1.0 ? _toCanvasRaw(pos, box) : _toCanvas(pos, box);
    _drag = TotalDragTracker(origin, divisor: divisor);
  }

  (int, int) _totalDragDelta(Offset pos, Size box) {
    final drag = _drag;
    if (drag == null) return (0, 0);
    final p = drag.geared ? _toCanvasRaw(pos, box) : _toCanvas(pos, box);
    return drag.step(p, constrain: _moveConstrain);
  }

  // ---- Hand tool (ADR 0048): one finger pans, a double tap zooms in ----

  // A touch under the Hand tool ended without leaving the tap slop. The second tap of a pair
  // (within the platform's double-tap window and distance) zooms in one step around itself;
  // at the zoom ceiling the clamp makes it a no-op.
  void _handTap(Offset pos) {
    final last = _handTapPos;
    if (last != null &&
        _pointerStamp - _handTapStamp <= kDoubleTapTimeout &&
        (pos - last).distance <= kDoubleTapSlop) {
      _handTapPos = null; // a triple tap is a double tap plus the first of a new pair
      final box = _lastCanvasBox;
      if (box != null) _zoomAt(box, pos, _zoom * _kZoomStep, glide: true);
      return;
    }
    _handTapPos = pos;
    _handTapStamp = _pointerStamp;
  }

  void _beginDraw(Offset pos, Size box) {
    if (_tf != null && !_spacePanning) {
      // The Transform box takes the canvas under every tool (ADR 0086); a held Space still pans.
      if (_playing) _pause();
      _beginTfDrag(pos, box);
      return;
    }
    if (_isHandTool) {
      // Before every gate below: navigating edits nothing, so it neither waits for the
      // drawing to be restored (ADR 0014) nor pauses playback (ADR 0012).
      _handDown = pos;
      _handMoved = false;
      return;
    }
    // ADR 0014 [G-39]: the boot canvas accepts no stroke it cannot journal. Silent by decision.
    if (!_persistenceReady) return;
    // ADR 0012 (playback is a mode): a stroke is editing intent, so it pauses first. Without
    // this, keyboard-started playback left the surface live and paint landed on the active
    // frame while a DIFFERENT frame was on screen — invisibly [G-21].
    if (_playing) _pause();
    if (_spacePanning) {
      // Hold-Space pan: the whole drag moves the view (screen-space deltas — _pan is in
      // screen pixels). Begin-of-drag decides; releasing Space mid-drag keeps it a pan.
      _panDragLast = pos;
      return;
    }
    if (_isMirrorTool) {
      // The Mirror tool (ADR 0054): one finger drags the axis; with mirroring off, nothing.
      if (_symOn) _beginAxisDrag(pos, box);
      return;
    }
    final chip = _angleChipCenter(box);
    if (chip != null && (pos - chip).distance <= kRotateChipTapRadius) {
      // On the degree chip: a tap types the angle. Nothing begins until the finger either
      // lifts (the tap) or travels (then it is the drag it would have been, from here).
      _angleTapDown = pos;
      return;
    }
    if (_isRotateHandleActive) {
      _beginRotateHandle(pos, box);
      return;
    }
    if (_isResizeHandleActive) {
      _beginResizeHandle(pos, box);
      return;
    }
    if (_isRuler) {
      _beginRuler(pos, box);
      return;
    }
    if (_isTextTool) {
      _beginText(pos, box);
      return;
    }
    if (_isEmojiTool) {
      _beginEmoji(pos, box);
      return;
    }
    if (_isCurveTool) {
      _beginCurve(pos, box);
      return;
    }
    if (_isDraftTool) {
      _beginShape(pos, box);
      return;
    }
    if (_isSelDraftTool) {
      _beginSelDraft(pos, box);
      return;
    }
    if (_isPolyTool) {
      _beginPolyDraft(pos, box);
      return;
    }
    if (_isCopyPaste) {
      _pasteDragLast = _toCanvas(pos, box); // a drag moves the floating paste draft (if any)
      _beginTotalDrag(pos, box);
      return;
    }
    if (_tool == 'Move' && _moveSelectionMode) {
      _moveSelDragLast = _toCanvas(pos, box); // a drag moves the selection mask, not the pixels
      _beginTotalDrag(pos, box);
      _send('MoveSelectionBegin()'); // coalesce the whole drag into ONE undo step
      return;
    }
    if (_isMoveDrafting) {
      // Move pixels / layer: the draft begins on the first actual MOVEMENT (see _continueDraw), so a
      // tap leaves the selection untouched. Just record the anchor here. `_moveDraftStarted` is a
      // per-drag latch: re-arm it from the engine's actual draft state, because a refused begin
      // (e.g. an empty layer — nothing to move) would otherwise leave it latched true and every
      // later drag would skip MoveDraftBegin, deadening the tool.
      _moveDraftStarted = _hasMoveDraft;
      _moveDragLast = _toCanvas(pos, box);
      _beginTotalDrag(pos, box);
      return;
    }
    if (_isCursorTool) {
      _lastTouch = pos;
      _accX = 0;
      _accY = 0;
      // While Hold is on, each drag (finger down → up) is its own undo step: open its edit now,
      // committed in _endDraw (CursorStrokeEnd).
      if (_penDown) _send('CursorStrokeBegin()');
      return; // off-finger: drag moves the reticle, acting is via buttons
    }
    final p = _toCanvas(pos, box);
    _paintLastCx = p.dx.toInt(); // seed the same-cell dedupe stamp [battery F4]
    _paintLastCy = p.dy.toInt();
    // A freehand stroke is constrained from where it lands (ADR 0083); the mode is read again
    // on every move until the direction latches, so a Shift pressed just after the press counts.
    _strokeOrigin = _isFreehandStroke ? Offset(p.dx.toInt().toDouble(), p.dy.toInt().toDouble()) : null;
    _strokeDir = null;
    _strokeN = 0;
    if (_tool == 'Eraser') {
      _eraserX = p.dx.toInt();
      _eraserY = p.dy.toInt();
    }
    if (_pixelTapLive) {
      _beginPixelTap(pos, p.dx.toInt(), p.dy.toInt()); // one pixel for now (ADR 0067)
    } else {
      _send('PointerDown(${p.dx.toInt()},${p.dy.toInt()})');
    }
    if (_tool == 'Eyedropper') _syncPickedPrimary(); // swatch shows the pick immediately
    // Overlay-only repaint; the strips refresh on stroke end. Selection tools/Move re-pull the
    // marquee. [audit F-9/F-11]
    _redraw(full: false, refetchSelection: _isSelectionTool || _tool == 'Move');
  }

  void _continueDraw(Offset pos, Size box) {
    if (_tf != null && _tf!.drag != 0) {
      _continueTfDrag(pos, box);
      return;
    }
    if (_handDown != null && !_handMoved) {
      if ((pos - _handDown!).distance < _kHandTapSlop) return; // still a tap
      _handMoved = true;
      _handTapPos = null;
      _panDragLast = pos; // pan from here: the view does not jump by the slop
      return;
    }
    if (_panDragLast != null) {
      _panBy(pos - _panDragLast!);
      _panDragLast = pos;
      return;
    }
    if (_axisDrag != null) {
      _continueAxisDrag(pos, box);
      return;
    }
    if (_isMirrorTool) return; // a drag that began with mirroring off draws nothing
    if (_angleTapDown != null) {
      if ((pos - _angleTapDown!).distance < _kHandTapSlop) return; // still a tap
      // A drag after all: begin the tool's own gesture at the original press, then carry on.
      final down = _angleTapDown!;
      _angleTapDown = null;
      if (_isRotateHandleActive) {
        _beginRotateHandle(down, box);
      } else {
        _beginShape(down, box);
      }
    }
    if (_isRotateHandleActive) {
      _continueRotateHandle(pos, box);
      return;
    }
    if (_isResizeHandleActive) {
      _continueResizeHandle(pos, box);
      return;
    }
    if (_isRuler) {
      _continueRuler(pos, box);
      return;
    }
    if (_isTextTool) {
      _continueText(pos, box);
      return;
    }
    if (_isEmojiTool) {
      _continueEmoji(pos, box);
      return;
    }
    if (_isCurveTool) {
      _continueCurve(pos, box);
      return;
    }
    if (_isDraftTool) {
      _continueShape(pos, box);
      return;
    }
    if (_isSelDraftTool) {
      _continueSelDraft(pos, box);
      return;
    }
    if (_isPolyTool) {
      _continuePolyDraft(pos, box);
      return;
    }
    if (_isCopyPaste) {
      if (_hasPasteDraft && _pasteDragLast != null) {
        final (dx, dy) = _totalDragDelta(pos, box);
        if (dx != 0 || dy != 0) {
          _send('PasteMove($dx, $dy)');
          _pasteDragLast = _toCanvas(pos, box);
          _redraw(full: false, refetchSelection: false); // paste preview is in the composited image
        }
      }
      return;
    }
    if (_tool == 'Move' && _moveSelectionMode) {
      if (_moveSelDragLast != null) {
        final (dx, dy) = _totalDragDelta(pos, box);
        if (dx != 0 || dy != 0) {
          _send('MoveSelection($dx, $dy)');
          _moveSelDragLast = _toCanvas(pos, box);
          _redraw(full: false, refetchSelection: true); // the marquee moved
        }
      }
      return;
    }
    if (_isMoveDrafting) {
      if (_moveDragLast != null) {
        final (dx, dy) = _totalDragDelta(pos, box);
        if (dx != 0 || dy != 0) {
          if (!_moveDraftStarted) {
            _send(_moveDraftBeginVerb); // first movement lifts the content into the draft
            _moveDraftStarted = true;
          }
          _send('MoveDraftMove($dx, $dy)');
          _moveDragLast = _toCanvas(pos, box);
          _redraw(full: false, refetchSelection: true); // a selection draft moves the marquee too
        }
      }
      return;
    }
    if (_isCursorTool) {
      final last = _lastTouch ?? pos;
      final (scale, _) = _view(box);
      _accX += (pos.dx - last.dx) / scale;
      _accY += (pos.dy - last.dy) / scale;
      _lastTouch = pos;
      final mx = _accX.truncate();
      final my = _accY.truncate();
      if (mx != 0 || my != 0) {
        _accX -= mx;
        _accY -= my;
        _moveCursor(mx, my);
        _redraw(full: false, refetchSelection: false); // reticle moves; selection unchanged [F-9]
      }
      return;
    }
    final p = _toCanvas(pos, box);
    final cx = p.dx.toInt(), cy = p.dy.toInt();
    if (_tapDown != null) {
      // Pixel tap (ADR 0067): the press is a tap until it travels. Then the one-pixel stroke
      // gives way to the real one, begun where the finger landed.
      if (_stillPixelTap(pos, cx, cy)) return;
      _abortPixelTap();
      _send('PointerDown($_tapCx,$_tapCy)');
    }
    if (_constrainStroke(cx, cy)) return;
    // Same-cell dedupe: a repeat of the last cell adds nothing for the stroke tools (the
    // engine interpolates between DISTINCT cells; an Eyedropper re-pick of the same cell is
    // the same color). The Airbrush is excluded — it sprays per EVENT (airbrush_active in
    // session.rs), so dropping repeats would thin its density. [battery F4]
    if (_tool != 'Airbrush' && cx == _paintLastCx && cy == _paintLastCy) return;
    _paintLastCx = cx;
    _paintLastCy = cy;
    if (_tool == 'Eraser') {
      _eraserX = cx;
      _eraserY = cy;
    }
    _send('PointerMove($cx,$cy)');
    // Eyedropper drags keep picking (the engine re-samples per move) so the user can slide to
    // "find" a color after an imprecise first touch — mirror each pick into the swatch.
    if (_tool == 'Eyedropper') _syncPickedPrimary();
    // The hot path: freehand drawing. Repaint the canvas + overlays only — the film-roll and layer
    // strips (each doing per-tile FFI hashes) must NOT rebuild on every move. Only selection
    // tools / Move re-pull the marquee; Eraser's footprint is recombined cheaply. [audit F-9/F-11]
    _redraw(full: false, refetchSelection: _isSelectionTool || _tool == 'Move');
  }

  // A freehand stroke under Constrain (ADR 0083). True when this move was dealt with here: the
  // stroke is held to a line through where it began, in the direction it first traveled.
  // Input-space only, like every other constraint: the engine and the Journal see ordinary
  // PointerMove cells, every one of them on the line.
  bool _constrainStroke(int cx, int cy) {
    final origin = _strokeOrigin;
    if (origin == null) return false;
    final total = Offset(cx.toDouble(), cy.toDouble()) - origin;
    var dir = _strokeDir;
    if (dir == null) {
      final mode = _moveConstrain;
      if (mode == ConstrainMode.free) {
        // Unconstrained so far. Once paint has left the origin the stroke stays free: a
        // constraint switched on mid-stroke has no line to hold it to.
        if (total != Offset.zero) _strokeOrigin = null;
        return false;
      }
      dir = strokeDirection(total, mode);
      if (dir == null) return true; // too short to tell the direction yet: paint nothing
      _strokeDir = dir;
    }
    final n = strokeIndex(dir, total);
    if (n == _strokeN && _tool != 'Airbrush') return true;
    // An isometric line is sent cell by cell (the engine joins two cells with a plain line,
    // which is not the even two-pixel step); the others are straight between any two cells.
    final cells = <int>[];
    if (dir.$1.abs() == 2 && n != _strokeN) {
      for (var i = _strokeN; i != n;) {
        i += n > i ? 1 : -1;
        cells.add(i);
      }
    } else {
      cells.add(n);
    }
    _strokeN = n;
    final buf = StringBuffer();
    var x = 0, y = 0;
    for (final i in cells) {
      final c = origin + strokeCell(dir, i);
      x = c.dx.toInt();
      y = c.dy.toInt();
      if (buf.isNotEmpty) buf.write('; ');
      buf.write('PointerMove($x,$y)');
    }
    _paintLastCx = x;
    _paintLastCy = y;
    if (_tool == 'Eraser') {
      _eraserX = x;
      _eraserY = y;
    }
    _send(buf.toString());
    _redraw(full: false, refetchSelection: false);
    return true;
  }

  void _endDraw() {
    if (_tf != null && _tf!.drag != 0) {
      _endTfDrag();
      return;
    }
    if (_handDown != null) {
      final down = _handDown!;
      _handDown = null;
      _panDragLast = null;
      if (!_handMoved) _handTap(down);
      return;
    }
    if (_panDragLast != null) {
      _panDragLast = null; // a pan drag ends without touching any tool pathway
      return;
    }
    if (_axisDrag != null) {
      _endAxisDrag(cancel: false);
      return;
    }
    if (_isMirrorTool) return;
    if (_angleTapDown != null) {
      _angleTapDown = null;
      _editAngle(); // the press lifted where it landed: a tap on the degree chip
      return;
    }
    if (_isRotateHandleActive) {
      _rotateDragging = false; // releasing leaves the angle/position where dragged (awaiting Commit)
      _rotDraftMoveLast = null;
      return;
    }
    if (_isResizeHandleActive) {
      _resizeDragging = false; // releasing leaves the scale/position where dragged (awaiting Commit)
      _resizeDraftMoveLast = null;
      return;
    }
    if (_isRuler) {
      _rulerDrag = 0;
      setState(() {});
      return;
    }
    if (_isTextTool) {
      _endText(_lastCanvasBox);
      return;
    }
    if (_isEmojiTool) {
      _endEmoji(_lastCanvasBox);
      return;
    }
    if (_isCurveTool) {
      _endCurve(_lastCanvasBox);
      return;
    }
    if (_isDraftTool) {
      _endShape();
      return;
    }
    if (_isSelDraftTool) {
      _endSelDraft();
      return;
    }
    if (_isPolyTool) {
      _endPolyDraft();
      return;
    }
    if (_isCopyPaste) {
      _pasteDragLast = null; // releasing leaves the paste where it was dragged
      return;
    }
    if (_tool == 'Move' && _moveSelectionMode) {
      _moveSelDragLast = null; // releasing leaves the selection where it was dragged
      _send('MoveSelectionCommit()'); // finalize the drag as a single undo step
      _refreshState(); // pick up the new undo/redo availability
      setState(() {});
      return;
    }
    if (_isMoveDrafting) {
      _moveDragLast = null; // releasing leaves the draft where it was dragged (awaiting Commit)
      if (_moveDraftStarted) _refreshState(); // surface move_draft → show row-1 Commit/Cancel
      setState(() {});
      return;
    }
    if (_isCursorTool) {
      _lastTouch = null;
      if (_penDown) {
        _send('CursorStrokeEnd()'); // commit this drag as ONE undo step (Hold stays on)
        _refreshState();
      }
      return;
    }
    if (_eraserX != null) {
      _eraserX = null;
      _eraserY = null;
    }
    _paintLastCx = _paintLastCy = null; // stroke over — drop the dedupe stamp [battery F4]
    _strokeOrigin = null;
    _strokeDir = null;
    _send('PointerUp()');
    if (_tapDown != null) {
      // It was a tap: the one-pixel stroke stands (recorded by the send above), and the
      // engine gets its Size back (ADR 0067).
      _tapDown = null;
      _send('SetBrushSize($_brushSize)');
    }
    _refreshState();
    _redraw();
    // A pick ends when the finger lifts (a drag keeps sampling until then): go back to painting.
    _returnFromPick();
  }

  // ---- Axis drag (ADR 0026; the Mirror tool's canvas gesture since ADR 0054) -------------------
  // One finger anywhere on the canvas moves the axis by the drag DELTA in half-pixel steps; the
  // Slow chip gears the delta (draftGearDivisor at the view scale captured at begin); a tap on
  // the handle (no travel) opens tap-to-type. The journal sees ONE SetSymmetry on release.

  void _beginAxisDrag(Offset pos, Size box) {
    final (scale, _) = _view(box);
    _axisDrag = _AxisDrag(
      start: pos,
      last: pos,
      ax0: _symHAxis,
      ay0: _symVAxis,
      divisor: _slowDrafts ? draftGearDivisor(scale) : 1.0,
      scale: scale,
    );
  }

  void _continueAxisDrag(Offset pos, Size box) {
    final d = _axisDrag;
    if (d == null) return;
    d.last = pos;
    // Total drag in canvas px (geared), then in half-pixels — applied from the START values so
    // the axis never drifts from the finger.
    final total = (pos - d.start) / d.scale / d.divisor;
    final hx = (total.dx * 2).round();
    final hy = (total.dy * 2).round();
    var changed = false;
    if (d.ax0 != null) {
      final a = (d.ax0! + hx).clamp(0, 2 * (engine.width - 1));
      if (a != _symAx) {
        _symAx = a;
        changed = true;
      }
    }
    if (d.ay0 != null) {
      final a = (d.ay0! + hy).clamp(0, 2 * (engine.height - 1));
      if (a != _symAy) {
        _symAy = a;
        changed = true;
      }
    }
    if (changed) setState(() {}); // the axis painter + the ghost cursor follow live
  }

  void _endAxisDrag({required bool cancel}) {
    final d = _axisDrag;
    _axisDrag = null;
    if (d == null) return;
    final moved = (d.last - d.start).distance;
    if (!cancel && moved < 6) {
      // A tap: on the handle it opens tap-to-type; elsewhere it is nothing.
      final box = context.size;
      if (box != null) {
        final (scale, off) = _view(box);
        final c = SymmetryAxisPainter.handleCenter(engine.width, engine.height, _symHAxis, _symVAxis, scale, off);
        if (c != null && (d.start - c).distance <= SymmetryAxisPainter.handleRadius + 12) {
          _editAxisValue();
          return;
        }
      }
      return;
    }
    // The axis is wherever the drag left it (a second finger's interruption keeps it too).
    _send(_symDsl);
    _redraw(full: false, refetchSelection: false);
  }

  // Abort an in-progress draw, discarding its marks without an undo step (used when a second finger
  // interrupts a nascent stroke to begin pan/zoom).
  void _cancelDraw() {
    if (_tf != null && _tf!.drag != 0) {
      _endTfDrag(cancel: true); // a second finger's pinch takes over; the settings stay
      return;
    }
    if (_handDown != null) {
      _handDown = null; // the second finger's pinch takes over; no tap came of this touch
      _handTapPos = null;
      _panDragLast = null;
      return;
    }
    if (_panDragLast != null) {
      _panDragLast = null; // the second finger's pinch takes over from the pan drag
      return;
    }
    if (_axisDrag != null) {
      _endAxisDrag(cancel: true); // a second finger interrupted; the axis stays where it got to
      return;
    }
    if (_isMirrorTool) return;
    if (_angleTapDown != null) {
      _angleTapDown = null; // the second finger's pinch takes over; no tap came of this touch
      return;
    }
    if (_isRotateHandleActive) {
      _rotateDragging = false; // a second finger interrupted; keep the angle/position where it is
      _rotDraftMoveLast = null;
      return;
    }
    if (_isResizeHandleActive) {
      _resizeDragging = false; // a second finger interrupted; keep the scale/position where it is
      _resizeDraftMoveLast = null;
      return;
    }
    if (_isRuler) {
      _rulerDrag = 0; // a second finger interrupted; keep the measurement as-is
      setState(() {});
      return;
    }
    if (_isTextTool) {
      _cancelTextGesture();
      return;
    }
    if (_isEmojiTool) {
      _cancelEmojiGesture();
      return;
    }
    if (_isCurveTool) {
      _cancelCurveGesture();
      return;
    }
    if (_isCopyPaste) {
      _pasteDragLast = null; // a second finger interrupted; keep the paste where it is
      return;
    }
    if (_tool == 'Move' && _moveSelectionMode) {
      _moveSelDragLast = null; // a second finger interrupted; keep the selection where it is
      _send('MoveSelectionCommit()'); // finalize the partial drag as one undo step (close the session)
      _refreshState();
      return;
    }
    if (_isMoveDrafting) {
      // A second finger started pan/zoom; keep any established move draft where it is.
      _moveDragLast = null;
      if (_moveDraftStarted) _refreshState();
      return;
    }
    if (_isDraftTool) {
      // A second finger interrupted a figure gesture (→ pan/zoom). Keep any established draft; but
      // if this was a brand-new degenerate figure (a single point, e.g. a pinch starting on empty
      // canvas), drop it so it leaves no stray dot behind.
      if (_shapeDrag == 3 && _hasShapeDraft && _shapeA == _shapeB) {
        _send('ShapeCancel()');
        _shapeA = null;
        _shapeB = null;
      }
      _shapeDrag = 0;
      _newShapeStart = null;
      _shapeDragAnchor = null;
      _shapeMoveAnchor = _shapeMoveOrigA = _shapeMoveOrigB = null;
      _redraw();
      return;
    }
    if (_isSelDraftTool) {
      // Second finger interrupted a selection-draft gesture. Keep any established draft, but drop a
      // brand-new degenerate one (a single point) so a pinch over empty canvas leaves nothing behind.
      if (_selDrag == 3 && _hasSelDraft && _selA == _selB) {
        _selA = null;
        _selB = null;
        _selDraftEdges = const [];
      }
      _selDrag = 0;
      _newSelStart = null;
      _selMoveAnchor = _selMoveOrigA = _selMoveOrigB = null;
      setState(() {});
      return;
    }
    if (_isPolyTool) {
      // Second finger interrupted a corner gesture: a corner this press added is taken back, a
      // grabbed one returns to where it was, and a tap on the first corner no longer commits.
      if (_polyDrag >= 0 && _polyDrag < _polyPts.length) {
        final pts = [..._polyPts];
        if (_polyDragNew) {
          pts.removeAt(_polyDrag);
        } else if (_polyDragOrig != null) {
          pts[_polyDrag] = _polyDragOrig!;
        }
        _polyPts = pts;
      }
      _polyDrag = -1;
      _polyDragNew = false;
      _polyDragOrig = null;
      _polyCloseTap = null;
      _rebuildPolyDraftEdges();
      setState(() {});
      return;
    }
    if (_isCursorTool) {
      _lastTouch = null;
      if (_penDown) _send('CancelStroke()'); // abort a precision pen line in progress
    } else {
      _eraserX = null;
      _eraserY = null;
      _paintLastCx = _paintLastCy = null; // stroke aborted — drop the dedupe stamp [battery F4]
      if (!_abortPixelTap()) _send('CancelStroke()');
    }
    _refreshState();
    _redraw();
  }

  // ---- figure draft gestures (Line/Rect/Ellipse: drag → adjust handles → commit) ----

  // Begin a figure gesture: grab the nearest endpoint handle if the press lands near one (generous
  // screen-space tolerance — "near, not necessarily on"). With a draft already pending, a press OFF
  // the handles starts a whole-draft reposition (a drag translates both ends; a tap leaves it as-is
  // and never resets it). A fresh figure only starts when there is no draft yet.
  void _beginShape(Offset pos, Size box) {
    // A Draft that is a layer under edit is in the layer's own coordinates, and the layer may be
    // shown through a Transform (ADR 0076): the handles are hit where they are shown, and the
    // touch is read back to where the figure is.
    final via = _shapeVia;
    final p = _madeCell(pos, box, via);
    _newShapeStart = null;
    _shapeGrabOffset = Offset.zero; // only a handle grab (below) sets it
    _draftGear = null; // only a handle grab or a whole-Draft move (below) is geared
    if (_hasShapeDraft) {
      final (s, off) = _view(box);
      // Slow (ADR 0020): the tip, the end handles and the whole-Draft move travel less than the
      // finger. The rotate handle and the drag that draws a new figure stay 1:1 (user decision
      // 2026-12-19).
      final gear = PointerGear.at(pos, s, slow: _slowDrafts);
      Offset screenOf(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
      // Rotate handle (Shape tool only) wins if grabbed — it sits out beyond the box corner.
      if (_tool == 'Shape' && (pos - _shapeRotReticle(box)).distance <= 32.0) {
        _shapeDrag = 5;
        _rotOrigA = _shapeA;
        _rotOrigB = _shapeB;
        _rotOrigAngle = _shapeRot;
        _redraw();
        return;
      }
      // Triangle apex-skew handle wins next (it rides the top edge; default top-center is clear of
      // the corner handles). Grabbing it lets the tip slide horizontally even when it overlaps a
      // base corner at the extremes.
      if (_hasTipHandle && (pos - screenOf(_shownTip().$1)).distance <= 28.0) {
        _shapeDrag = 6;
        _draftGear = gear;
        // The apex is fractional (it rides the rotated top edge), so its offset is sub-pixel.
        _shapeGrabOffset = _triApex() - _madeRaw(pos, box, via);
        _redraw();
        return;
      }
      // The ring plus a little slack: what the artist sees is what they can grab.
      final tol = handleGrabRadius(s);
      final shown = _shownShape;
      final dA = (pos - screenOf(shown.a)).distance;
      final dB = (pos - screenOf(shown.b)).distance;
      _draftGear = gear; // all three grabs below are geared
      if (dA <= tol && dA <= dB) {
        _shapeDrag = 1;
        // Keep the endpoint where it is; remember the finger→endpoint offset for the drag, so the
        // handle stays visible beside the finger instead of snapping under it.
        _shapeGrabOffset = _shapeA! - p;
        _shapeDragAnchor = _shapeB;
      } else if (dB <= tol) {
        _shapeDrag = 2;
        _shapeGrabOffset = _shapeB! - p;
        _shapeDragAnchor = _shapeA;
      } else {
        // Off the handles → reposition the whole draft (the move happens on drag in _continueShape).
        _shapeDrag = 4;
        _shapeMoveAnchor = _toCanvas(pos, box); // as seen: `_moveWholeDraft` reads the drag back
        _shapeMoveOrigA = _shapeA;
        _shapeMoveOrigB = _shapeB;
      }
    } else {
      // No draft yet: materialize a degenerate figure so a tap drops a starting handle.
      _shapeDrag = 3;
      _newShapeStart = p;
      _shapeRot = 0; // a fresh shape starts unrotated
      _triTip = 0; // …and a fresh triangle starts as a centered isosceles
      _shapeA = p;
      _shapeB = p;
      _pushShape();
    }
    _redraw();
  }

  void _continueShape(Offset pos, Size box) {
    if (_shapeDrag == 0) return;
    if (_shapeDrag == 5) {
      // Rotate: the reticle's screen angle around the box center sets the rotation; both endpoints
      // rotate rigidly with it (the box keeps its size).
      final (s, off) = _view(box);
      final via = _shapeVia;
      final c = (_rotOrigA! + _rotOrigB!) / 2;
      final seen = _shownCell(c, via);
      final cs = Offset(off.dx + (seen.dx + 0.5) * s, off.dy + (seen.dy + 0.5) * s);
      final bearing = math.atan2(pos.dy - cs.dy, pos.dx - cs.dx);
      final theta = via?.madeRot(bearing) ?? bearing; // the reticle shows the angle as seen
      final d = theta - _rotOrigAngle;
      _shapeA = _rotateAround(_rotOrigA!, c, d);
      _shapeB = _rotateAround(_rotOrigB!, c, d);
      _shapeRot = theta;
      _pushShape();
      _redraw();
      return;
    }
    // Slow: from here on the pointer is the geared one (null = this drag is 1:1).
    pos = _draftGear?.apply(pos) ?? pos;
    if (_shapeDrag == 6) {
      // Apex skew: project the finger onto the triangle's (rotated) top-edge axis and map it to
      // tip ∈ [-1, 1]. The height is fixed (set by the size handles); only x along the edge moves.
      final raw = _madeRaw(pos, box, _shapeVia) + _shapeGrabOffset; // the apex rides beside the finger
      final c = (_shapeA! + _shapeB!) / 2;
      final cs = math.cos(_shapeRot), sn = math.sin(_shapeRot);
      final lx = cs * (raw.dx - c.dx) + sn * (raw.dy - c.dy);
      final (hw, _) = _triHalfExtents();
      _triTip = hw <= 0 ? 0 : (lx / hw).clamp(-1.0, 1.0);
      _pushShape();
      _redraw();
      return;
    }
    // Constrained snapping works on raw (sub-pixel) input, rounded once inside _ratioed, so
    // the snap decision never jitters near the 22.5° boundaries at low zoom.
    // A grabbed endpoint keeps its finger offset (integer in the unconstrained path, since the
    // offset was taken from the floored press; _ratioed rounds the constrained one).
    final via = _shapeVia;
    final p = (_snapsRaw ? _madeRaw(pos, box, via) : _madeCell(pos, box, via)) + _shapeGrabOffset;
    if (_shapeDrag == 4) {
      _moveWholeDraft(_toCanvas(pos, box)); // rigid move: integer input, the pill constrains it
      return;
    }
    if (_shapeDrag == 1) {
      final (b, a) = _ratioedEnds(_shapeDragAnchor ?? _shapeB!, p); // dragging A: anchor is B
      _shapeA = a;
      _shapeB = b;
    } else if (_shapeDrag == 2) {
      final (a, b) = _ratioedEnds(_shapeDragAnchor ?? _shapeA!, p); // dragging B: anchor is A
      _shapeA = a;
      _shapeB = b;
    } else {
      // New figure: A fixed at the press point, B follows (ratio-locked to A if enabled).
      // (The fallback floors so a constrained drag's raw input never lands a fractional A.)
      final a = _newShapeStart ?? Offset(p.dx.floorToDouble(), p.dy.floorToDouble());
      _shapeA = a;
      _shapeB = _ratioed(a, p);
    }
    _pushShape();
    _redraw();
  }

  // Translate both endpoints by the drag delta from the press point (a rigid move — both ends shift
  // by the same amount). Bounded to the SAME generous off-canvas margin as dragging a single endpoint
  // (_clampGenerous), so the whole draft can be dragged partly or fully off the canvas — a legal,
  // croppable position — while staying rigid and matching the engine-stored endpoints.
  void _moveWholeDraft(Offset p) {
    final origA = _shapeMoveOrigA!, origB = _shapeMoveOrigB!, anchor = _shapeMoveAnchor!;
    // The drag and its constraint are what the artist sees; the figure moves by what shows as
    // that under the layer's Transform (ADR 0076).
    var total = _pillTotal(p - anchor);
    final via = _shapeVia;
    if (via != null) {
      final (x, y) = via.unapplyVec(total.dx, total.dy);
      total = Offset(x.roundToDouble(), y.roundToDouble());
    }
    final (dx, dy) = _rigidDelta(total, origA, origB);
    _shapeA = origA + Offset(dx, dy);
    _shapeB = origB + Offset(dx, dy);
    _pushShape();
    _redraw();
  }

  // A whole-Draft drag's total under the Constrain pill (ADR 0050), in whole pixels. Only the
  // pill reaches these drags: a held Shift never constrained them, and still does not.
  Offset _pillTotal(Offset total) {
    final t = constrainTotal(total, _constrainMode);
    return Offset(t.dx.roundToDouble(), t.dy.roundToDouble());
  }

  // Whether the endpoint being dragged snaps from raw (sub-pixel) input: under a held Shift
  // (every draft tool, as before), or under the pill for the tools whose endpoints it constrains.
  bool get _snapsRaw =>
      _constrainHeld ||
      (_constrainMode != ConstrainMode.free && (_tool == 'Line' || _tool == 'Gradient'));

  // Clamp a rigid translation `raw` so both endpoints stay within the generous off-canvas margin
  // (matching _clampGenerous: -span .. 2·span), keeping the move rigid (one delta for both ends). A
  // Draft opened from a Live layer may already be past the margin, or larger than it (moved or
  // resized there): it may then stay where it is or come back, not go further.
  (double, double) _rigidDelta(Offset raw, Offset a, Offset b) {
    final wf = engine.width.toDouble(), hf = engine.height.toDouble();
    double held(double d, double lo, double hi) => d.clamp(math.min(0.0, lo), math.max(0.0, hi)).toDouble();
    final dx = held(raw.dx, -wf - math.min(a.dx, b.dx), 2 * wf - math.max(a.dx, b.dx));
    final dy = held(raw.dy, -hf - math.min(a.dy, b.dy), 2 * hf - math.max(a.dy, b.dy));
    return (dx, dy);
  }

  // Endpoints may leave the canvas (so a shape/gradient extends past an edge and is cropped, not
  // capped) but are bounded to one canvas-span of margin so the handle matches the engine-stored
  // endpoint (clamp_pointer) and rasterization stays cheap.
  Offset _clampGenerous(Offset p) => Offset(
        p.dx.clamp(-engine.width.toDouble(), 2.0 * engine.width),
        p.dy.clamp(-engine.height.toDouble(), 2.0 * engine.height),
      );

  // Constrain `moving` so that |moving - anchor| keeps the locked width:height ratio (Rect/Ellipse
  // only). The box is sized to reach the finger in whichever axis is more extended. Bounded to the
  // generous off-canvas margin so the handles match the engine preview.
  Offset _ratioed(Offset anchor, Offset moving) {
    // Constrain (ADR 0050): Line/Gradient snap the endpoint to the directions the mode allows
    // around the other endpoint — the pill's mode, or Diagonal under a held Shift (fixed gesture
    // grammar, DESIGN.md §2.4). Shift alone squares up Shape/Select Shape (ratio 1), overriding
    // but never mutating the persisted Lock Ratio settings; the pill leaves corners alone.
    final endpoint = _endpointConstrain;
    if (endpoint != ConstrainMode.free && (_tool == 'Line' || _tool == 'Gradient')) {
      // A Line's pixels include both endpoints, so Isometric snaps it to the deltas that draw
      // even two-pixel steps (ADR 0055); a Gradient is a direction and takes the plain slope.
      // The directions are the ones seen: under a layer's Transform (ADR 0076) the snap is
      // worked out where the ends are shown and read back.
      final via = _shapeVia;
      final s = _madeOfShownCell(
          constrainEndpoint(_shownCell(anchor, via), _shownCell(moving, via), endpoint, pixelSpan: _tool == 'Line'), via);
      return _clampGenerous(Offset(s.dx.roundToDouble(), s.dy.roundToDouble()));
    }
    // Shape and Select Shape each carry their own independent lock + ratio.
    final (locked, ratio) = _tool == 'SelectShape' ? (_selLockRatio, _selRatio) : (_lockRatio, _ratio);
    if (!(locked || _constrainHeld) || !(_tool == 'Shape' || _tool == 'SelectShape')) {
      return _clampGenerous(moving);
    }
    final r = _constrainHeld ? 1.0 : (ratio <= 0 ? 1.0 : ratio);
    final dw = moving.dx - anchor.dx;
    final dh = moving.dy - anchor.dy;
    final h = (dh.abs() > dw.abs() / r) ? dh.abs() : dw.abs() / r;
    final w = h * r;
    final bx = (anchor.dx + (dw < 0 ? -w : w)).roundToDouble();
    final by = (anchor.dy + (dh < 0 ? -h : h)).roundToDouble();
    return _clampGenerous(Offset(bx, by));
  }

  // Both ends of the open figure Draft once its `moving` corner is dragged away from `anchor`.
  // A Shape the rotate handle has turned takes its locked ratio in its OWN frame, the box the
  // corners make once turned back by the angle: along the canvas axes the lock would deform it
  // the moment a corner is touched and throw the corner out from under the finger. A turned
  // circle is also kept on whole pixels, which may nudge the anchor by under a pixel
  // (`ratioedTurnedEnds`, ADR 0102). Everything else is `_ratioed`, and the anchor stays.
  (Offset, Offset) _ratioedEnds(Offset anchor, Offset moving) {
    if (_tool != 'Shape' || _shapeRot == 0 || !(_lockRatio || _constrainHeld)) {
      return (anchor, _ratioed(anchor, moving));
    }
    final r = _constrainHeld ? 1.0 : _ratio; // a held Shift squares up, as in _ratioed
    bool inReach(Offset p) => _clampGenerous(p) == p;
    if (_shapeKind == 'Ellipse') {
      final (a, m) = ratioedTurnedEnds(anchor, moving, _shapeRot, r, circle: true);
      if (inReach(a) && inReach(m)) return (a, m);
    }
    final (a, m) = ratioedTurnedEnds(anchor, moving, _shapeRot, r);
    return (a, _clampGenerous(m));
  }

  // Re-snap the pending draft to the current ratio (called when Lock Ratio or the ratio changes).
  void _reapplyRatio() {
    if (!_hasShapeDraft) return;
    final (a, b) = _ratioedEnds(_shapeA!, _shapeB!);
    _shapeA = a;
    _shapeB = b;
    _pushShape();
    _redraw();
  }

  // ---- Select Shape draft gestures (drag → adjust reticles → Commit, like the figure draft, but
  // the result is a selection). Purely shell-side: nothing reaches the engine until Commit, so the
  // canvas image never changes here — only the overlay (the distinct draft ants + reticles). ----

  // Begin a selection-draft gesture: grab the nearer endpoint reticle if the press lands near one;
  // with a draft already pending a press OFF the reticles repositions the whole draft (drag) and a
  // tap leaves it untouched. A fresh draft only starts when none is pending. Mirrors `_beginShape`.
  void _beginSelDraft(Offset pos, Size box) {
    final p = _toCanvas(pos, box);
    _newSelStart = null;
    _selGrabOffset = Offset.zero; // only a corner grab (below) sets it
    _draftGear = null; // a new Draft's first drag stays 1:1
    if (_hasSelDraft) {
      final (s, off) = _view(box);
      // Slow (ADR 0020): the corners and the whole-Draft move are geared, as in _beginShape.
      _draftGear = PointerGear.at(pos, s, slow: _slowDrafts);
      Offset screenOf(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
      final tol = handleGrabRadius(s); // the ring plus slack, as the figure handles
      final dA = (pos - screenOf(_selA!)).distance;
      final dB = (pos - screenOf(_selB!)).distance;
      if (dA <= tol && dA <= dB) {
        _selDrag = 1;
        _selGrabOffset = _selA! - p; // corner stays put, rides beside the finger (_beginShape)
      } else if (dB <= tol) {
        _selDrag = 2;
        _selGrabOffset = _selB! - p;
      } else {
        _selDrag = 4;
        _selMoveAnchor = p;
        _selMoveOrigA = _selA;
        _selMoveOrigB = _selB;
      }
    } else {
      // No draft yet: materialize a degenerate draft so a tap drops a starting reticle.
      _selDrag = 3;
      _newSelStart = p;
      _selA = p;
      _selB = p;
    }
    _rebuildSelDraftEdges();
    setState(() {});
  }

  void _continueSelDraft(Offset pos, Size box) {
    if (_selDrag == 0) return;
    pos = _draftGear?.apply(pos) ?? pos; // Slow: the geared pointer (null = 1:1)
    // Raw input under constrain, as in _continueShape (rounded once inside _ratioed).
    final p = (_constrainHeld ? _toCanvasRaw(pos, box) : _toCanvas(pos, box)) + _selGrabOffset;
    if (_selDrag == 4) {
      _moveWholeSelDraft(_toCanvas(pos, box));
      return;
    }
    if (_selDrag == 1) {
      _selA = _ratioed(_selB!, p); // dragging A: anchor is B
    } else if (_selDrag == 2) {
      _selB = _ratioed(_selA!, p); // dragging B: anchor is A
    } else {
      // New draft: A fixed at the press, B follows (ratio-locked to A). Floored fallback, as
      // in _continueShape.
      final a = _newSelStart ?? Offset(p.dx.floorToDouble(), p.dy.floorToDouble());
      _selA = a;
      _selB = _ratioed(a, p);
    }
    _rebuildSelDraftEdges();
    setState(() {});
  }

  // Translate both endpoints rigidly by the drag delta, bounded to the generous off-canvas margin
  // (same as dragging a single endpoint) so the whole selection draft can be dragged off-canvas.
  void _moveWholeSelDraft(Offset p) {
    final origA = _selMoveOrigA!, origB = _selMoveOrigB!, anchor = _selMoveAnchor!;
    final (dx, dy) = _rigidDelta(_pillTotal(p - anchor), origA, origB);
    _selA = origA + Offset(dx, dy);
    _selB = origB + Offset(dx, dy);
    _rebuildSelDraftEdges();
    setState(() {});
  }

  // Releasing leaves the draft in place (ants + reticles persist); Commit is an explicit button.
  void _endSelDraft() {
    _selDrag = 0;
    _newSelStart = null;
    _selGrabOffset = Offset.zero;
    _draftGear = null;
    _selMoveAnchor = _selMoveOrigA = _selMoveOrigB = null;
    setState(() {});
  }

  // Re-snap the pending selection draft to the current ratio (Lock Ratio / ratio slider changed).
  void _reapplySelRatio() {
    if (!_hasSelDraft) return;
    _selB = _ratioed(_selA!, _selB!);
    _rebuildSelDraftEdges();
    setState(() {});
  }

  // Recompute the cached draft ants whenever the draft changes. The boundary segments trace the EXACT
  // pixels the rect/ellipse would select (mirroring the engine's `rect_filled`/`ellipse_filled`), so
  // the cyan draft preview matches the selection that Commit will produce — only the color differs.
  void _rebuildSelDraftEdges() {
    _selDraftEdges = _hasSelDraft ? _computeSelDraftEdges() : const [];
  }

  // The on-canvas cells (`y*w+x`) the current draft covers, clipped to the canvas. Center and radii
  // for the ellipse use the UNCLIPPED box corners so an off-canvas endpoint still curves correctly.
  Set<int> _computeSelDraftCells() {
    final w = engine.width, h = engine.height;
    final ax = _selA!.dx.round(), ay = _selA!.dy.round();
    final bx = _selB!.dx.round(), by = _selB!.dy.round();
    final fx0 = math.min(ax, bx), fx1 = math.max(ax, bx);
    final fy0 = math.min(ay, by), fy1 = math.max(ay, by);
    final x0 = math.max(0, fx0), x1 = math.min(w - 1, fx1);
    final y0 = math.max(0, fy0), y1 = math.min(h - 1, fy1);
    final cells = <int>{};
    if (x1 < x0 || y1 < y0) return cells;
    if (_selShapeKind == 'Ellipse') {
      final cx = (fx0 + fx1) / 2.0, cy = (fy0 + fy1) / 2.0;
      final rx = math.max(0.5, (fx1 - fx0) / 2.0), ry = math.max(0.5, (fy1 - fy0) / 2.0);
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final nx = (x - cx) / rx, ny = (y - cy) / ry;
          if (nx * nx + ny * ny <= 1.0) cells.add(y * w + x);
        }
      }
    } else {
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          cells.add(y * w + x);
        }
      }
    }
    return cells;
  }

  // Boundary segments (canvas-corner coords + marching phase `t = x+y`) around the draft cells.
  List<List<int>> _computeSelDraftEdges() => _cellEdges(_computeSelDraftCells());

  // ---- Poly draft gestures (Select tool, Poly mode). Shell-side like the Rect/Oval draft:
  // nothing reaches the engine until Commit. ----

  // A press on a corner grabs it (the nearest one in reach); anywhere else it adds a corner
  // under the finger, which follows the drag and lands where the finger lifts, so a plain tap
  // drops a corner and a drag shows the two new edges before they land.
  void _beginPolyDraft(Offset pos, Size box) {
    final p = _toCanvas(pos, box);
    final (s, off) = _view(box);
    Offset screenOf(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
    var best = -1;
    var bestD = double.infinity;
    for (var i = 0; i < _polyPts.length; i++) {
      // The first corner is the bigger close target once the outline can close.
      final tol = polyCornerGrabRadius(s, first: i == 0 && _polyPts.length >= 3);
      final d = (pos - screenOf(_polyPts[i])).distance;
      if (d <= tol && d < bestD) {
        best = i;
        bestD = d;
      }
    }
    _polyCloseTap = null;
    // Slow (ADR 0020) gears the drag of a corner that is there. A new corner lands where the
    // finger lifts, like the drag that draws a new figure.
    _draftGear = best >= 0 ? PointerGear.at(pos, s, slow: _slowDrafts) : null;
    if (best >= 0) {
      _polyDrag = best;
      _polyDragNew = false;
      _polyDragOrig = _polyPts[best];
      _polyGrabOffset = _polyPts[best] - p; // the corner stays put and rides beside the finger
      if (best == 0 && _polyPts.length >= 3) _polyCloseTap = pos;
    } else {
      final c = _polyCell(p);
      _polyPts = [..._polyPts, c];
      _polyDrag = _polyPts.length - 1;
      _polyDragNew = true;
      _polyDragOrig = null;
      _polyGrabOffset = Offset.zero;
      HapticFeedback.selectionClick();
    }
    _rebuildPolyDraftEdges();
    setState(() {});
  }

  void _continuePolyDraft(Offset pos, Size box) {
    if (_polyDrag < 0 || _polyDrag >= _polyPts.length) return;
    if (_polyCloseTap != null) {
      if ((pos - _polyCloseTap!).distance < _kHandTapSlop) return; // still a tap on the first corner
      _polyCloseTap = null; // a drag after all: it moves the first corner
    }
    pos = _draftGear?.apply(pos) ?? pos; // Slow: the geared pointer (null = 1:1)
    final c = _polyCell(_toCanvas(pos, box) + _polyGrabOffset);
    if (c == _polyPts[_polyDrag]) return;
    _polyPts = [..._polyPts]..[_polyDrag] = c;
    _rebuildPolyDraftEdges();
    setState(() {});
  }

  // Lifting leaves the corner where it is; a tap on the first corner closes and commits.
  void _endPolyDraft() {
    final close = _polyCloseTap != null;
    _draftGear = null;
    _polyDrag = -1;
    _polyDragNew = false;
    _polyDragOrig = null;
    _polyGrabOffset = Offset.zero;
    _polyCloseTap = null;
    if (close) {
      _commitPolyDraft();
    } else {
      setState(() {});
    }
  }

  // A corner is a whole cell, bounded to the engine's one-canvas margin (clamp_pointer).
  Offset _polyCell(Offset p) => _clampGenerous(Offset(p.dx.floorToDouble(), p.dy.floorToDouble()));

  void _rebuildPolyDraftEdges() {
    _selDraftEdges = _polyPts.length < 3
        ? const []
        : _cellEdges(polygonSelectCells(
            [for (final p in _polyPts) (p.dx.round(), p.dy.round())], engine.width, engine.height));
  }

  // Boundary segments around a set of canvas cells (`y*w+x`).
  List<List<int>> _cellEdges(Set<int> cells) {
    final w = engine.width;
    final edges = <List<int>>[];
    bool cov(int x, int y) => cells.contains(y * w + x);
    for (final key in cells) {
      final x = key % w, y = key ~/ w;
      final t = x + y;
      if (!cov(x - 1, y)) edges.add([x, y, x, y + 1, t]);
      if (!cov(x + 1, y)) edges.add([x + 1, y, x + 1, y + 1, t]);
      if (!cov(x, y - 1)) edges.add([x, y, x + 1, y, t]);
      if (!cov(x, y + 1)) edges.add([x, y + 1, x + 1, y + 1, t]);
    }
    return edges;
  }

  // ---- ruler gestures (measure only — never draws to the canvas) ----
  // Ruler endpoints are NOT clamped to the canvas: a measurement may legitimately run off the edges.

  void _beginRuler(Offset pos, Size box) {
    final raw = _toCanvas(pos, box); // unclamped finger position (canvas pixels)
    if (_hasRuler) {
      // Grab the nearer endpoint if the press lands within its reticle; a press anywhere else does
      // nothing (so the measurement is only changed by dragging its reticles — fine adjustments).
      final (s, off) = _view(box);
      Offset screenOf(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
      const tol = kRulerReticleRadius;
      final dA = (pos - screenOf(_rulerA!)).distance;
      final dB = (pos - screenOf(_rulerB!)).distance;
      // C only competes for the grab in Angle mode — a hidden C must not steal presses.
      final dC = (_rulerAngle && _rulerC != null)
          ? (pos - screenOf(_rulerC!)).distance
          : double.infinity;
      if (dA <= tol && dA <= dB && dA <= dC) {
        _rulerDrag = 1;
        // Keep the endpoint where it is; remember the finger→endpoint offset for the drag.
        _rulerGrabOffset = _rulerA! - raw;
      } else if (dB <= tol && dB <= dC) {
        _rulerDrag = 2;
        _rulerGrabOffset = _rulerB! - raw;
      } else if (dC <= tol) {
        _rulerDrag = 5;
        _rulerGrabOffset = _rulerC! - raw;
      } else {
        // Off all reticles → drag the WHOLE ruler (every point together). A tap with no movement
        // leaves it as-is (the move only happens on drag, in _continueRuler).
        _rulerDrag = 4;
        _rulerMoveAnchor = raw;
        _rulerMoveOrigA = _rulerA;
        _rulerMoveOrigB = _rulerB;
        _rulerMoveOrigC = _rulerC; // hidden C rides along too, so the rig stays rigid
      }
    } else {
      // No measurement yet: a fresh drag lays one down (A fixed at the press, B follows the finger).
      _rulerDrag = 3;
      _rulerGrabOffset = Offset.zero;
      _rulerA = raw;
      _rulerB = raw;
      if (_rulerAngle) _rulerC = defaultRulerC(raw, raw); // live default while the line grows
    }
    setState(() {});
  }

  void _continueRuler(Offset pos, Size box) {
    if (_rulerDrag == 0) return;
    final raw = _toCanvas(pos, box);
    if (_rulerDrag == 4) {
      _moveWholeRuler(raw); // translate both endpoints rigidly (may run off-canvas)
    } else {
      // The endpoint tracks the finger PLUS the grab offset, so it stays beside the finger (visible)
      // rather than snapping under it. (For a fresh measurement the offset is zero, so B = finger.)
      // Not clamped — endpoints may sit off-canvas.
      final p = raw + _rulerGrabOffset;
      // Constrain (ADR 0050; the pill's mode, or Diagonal under a held Shift) snaps the dragged
      // arm to the allowed directions around its pivot (B pivots A and vice versa; C pivots the
      // vertex A). Still unclamped; rounded once after the snap.
      final mode = _endpointConstrain;
      final snaps = mode != ConstrainMode.free;
      Offset snap(Offset pivot) {
        final s = constrainEndpoint(pivot, p, mode);
        return Offset(s.dx.roundToDouble(), s.dy.roundToDouble());
      }

      if (_rulerDrag == 1) {
        _rulerA = snaps && _rulerB != null ? snap(_rulerB!) : p;
      } else if (_rulerDrag == 5) {
        _rulerC = snaps && _rulerA != null ? snap(_rulerA!) : p;
      } else {
        _rulerB = snaps && _rulerA != null ? snap(_rulerA!) : p; // dragging B, or growing a new measurement (A stays put)
        // While a fresh measurement grows in Angle mode, C tracks its default 30° position so the
        // whole rig is visible as it forms; on release it stays put and becomes independent.
        if (_rulerDrag == 3 && _rulerAngle) _rulerC = defaultRulerC(_rulerA!, _rulerB!);
      }
    }
    setState(() {});
  }

  // Translate the ruler points by the drag delta (rigid move). Not clamped — the line may run
  // off-canvas.
  void _moveWholeRuler(Offset rawFinger) {
    final d = _pillTotal(rawFinger - _rulerMoveAnchor!);
    _rulerA = _rulerMoveOrigA! + d;
    _rulerB = _rulerMoveOrigB! + d;
    if (_rulerMoveOrigC != null) _rulerC = _rulerMoveOrigC! + d;
  }

  // Releasing leaves the draft in place (preview + handles persist); commit is an explicit button.
  void _endShape() {
    _shapeDrag = 0;
    _newShapeStart = null;
    _shapeGrabOffset = Offset.zero;
    _shapeDragAnchor = null;
    _draftGear = null;
    _shapeMoveAnchor = _shapeMoveOrigA = _shapeMoveOrigB = null;
    setState(() {});
  }

  // Mirror the local draft endpoints into the engine so the preview re-renders.
  void _pushShape() {
    if (!_hasShapeDraft) return;
    var a = _shapeA!, b = _shapeB!;
    var rot = _shapeRot;
    // A circle turned is the same circle (ADR 0102): the engine gets its unturned box and no
    // angle, and draws it with the exact axis-aligned rasterizer. The Draft here keeps its
    // angle and its turned handles, so the artist can go on turning it or stretch it.
    final circle = _turnedCircleBox();
    if (circle != null) {
      (a, b) = circle;
      rot = 0;
    }
    _send('ShapeSet(${a.dx.toInt()},${a.dy.toInt()},${b.dx.toInt()},${b.dy.toInt()})');
    _send('SetShapeRotation(${(rot * 1000).round()})'); // milliradians; ignored by Line/Gradient
    _send('SetTriangleTip(${(_triTip * 1000).round()})'); // thousandths; Triangle-only
  }

  // The unturned corners of the open Draft when it is a turned circle: an Ellipse whose own box
  // (the corners turned back by the angle) is square. Null for anything else. Only here are the
  // corners still exact: once sent they are whole pixels, each rounded on its own, and a turned
  // square box is then a pixel off square at most angles, so the engine cannot tell.
  (Offset, Offset)? _turnedCircleBox() {
    if (_tool != 'Shape' || _shapeKind != 'Ellipse' || _shapeRot == 0) return null;
    final a = _shapeA!, b = _shapeB!;
    final c = (a + b) / 2;
    final cs = math.cos(_shapeRot), sn = math.sin(_shapeRot);
    final vx = b.dx - c.dx, vy = b.dy - c.dy;
    final hw = (cs * vx + sn * vy).abs(), hh = (-sn * vx + cs * vy).abs();
    if ((hw - hh).abs() > 1e-6) return null;
    final x0 = c.dx - hw, y0 = c.dy - hw, x1 = c.dx + hw, y1 = c.dy + hw;
    // Drawn unturned, its corners were whole pixels, and a turn about the center keeps them so.
    for (final v in [x0, y0, x1, y1]) {
      if ((v - v.roundToDouble()).abs() > 1e-6) return null;
    }
    return (Offset(x0.roundToDouble(), y0.roundToDouble()), Offset(x1.roundToDouble(), y1.roundToDouble()));
  }

  // True when the apex-skew handle should be live: the Shape tool, a pending Triangle draft.
  bool get _hasTipHandle => _tool == 'Shape' && _shapeKind == 'Triangle' && _hasShapeDraft;

  // The triangle's local half-extents (hw,hh) in canvas pixels, matching the engine geometry.
  (double, double) _triHalfExtents() {
    final c = (_shapeA! + _shapeB!) / 2;
    final cs = math.cos(_shapeRot), sn = math.sin(_shapeRot);
    final vbx = _shapeB!.dx - c.dx, vby = _shapeB!.dy - c.dy;
    return ((cs * vbx + sn * vby).abs(), (-sn * vbx + cs * vby).abs());
  }

  // Canvas-pixel position of the triangle's apex (top edge, skewed by _triTip), matching the engine.
  Offset _triApex() {
    final c = (_shapeA! + _shapeB!) / 2;
    final cs = math.cos(_shapeRot), sn = math.sin(_shapeRot);
    final (hw, hh) = _triHalfExtents();
    return Offset(c.dx + cs * _triTip * hw + sn * hh, c.dy + sn * _triTip * hw - cs * hh);
  }

  // The two ends of the apex's travel rail (the top edge's left/right corners), in canvas pixels.
  (Offset, Offset) _triTopEdge() {
    final c = (_shapeA! + _shapeB!) / 2;
    final cs = math.cos(_shapeRot), sn = math.sin(_shapeRot);
    final (hw, hh) = _triHalfExtents();
    Offset corner(double lx) => Offset(c.dx + cs * lx + sn * hh, c.dy + sn * lx - cs * hh);
    return (corner(-hw), corner(hw)); // top-left, top-right
  }

  // The apex and its rail as they are shown. Under a Transform the figure took into its
  // settings they are those of the figure the engine draws; under one it could not take (the
  // pixels are resampled) they are where the Transform sends the figure's own.
  (Offset, Offset, Offset) _shownTip() {
    final via = _shapeVia;
    final (ta, tb) = _triTopEdge();
    if (via == null) return (_triApex(), ta, tb);
    if (!via.fitsFigure) return (_shownCell(_triApex(), via), _shownCell(ta, via), _shownCell(tb, via));
    final sh = _shownShape;
    final c = (sh.a + sh.b) / 2;
    final cs = math.cos(sh.rot), sn = math.sin(sh.rot);
    final vbx = sh.b.dx - c.dx, vby = sh.b.dy - c.dy;
    final hw = (cs * vbx + sn * vby).abs(), hh = (-sn * vbx + cs * vby).abs();
    Offset top(double lx) => Offset(c.dx + cs * lx + sn * hh, c.dy + sn * lx - cs * hh);
    return (top(sh.tip * hw), top(-hw), top(hw));
  }

  Widget _tipHandlePaint(double s, Offset o) {
    final (apex, ta, tb) = _shownTip();
    return CustomPaint(painter: TriangleTipHandlePainter(apex, ta, tb, s, o), size: Size.infinite);
  }

  // ---- Rotate tool "Angle" draft: open/commit/cancel + the on-canvas handle drag ----

  void _beginRotateDraft() {
    // Frame scope lifts every layer of the active frame; layer scope the active layer (or the
    // selected pixels). Same handle, preview, and commit either way.
    _send(_rotateFrame ? 'RotateDraftBeginFrame()' : 'RotateDraftBegin()');
    _refreshState();
    _redraw();
  }

  void _commitRotateDraft() {
    _send('RotateDraftCommit()');
    _rotateDragging = false;
    _refreshState();
    _redraw();
  }

  void _cancelRotateDraft() {
    _send('RotateDraftCancel()');
    _rotateDragging = false;
    _refreshState();
    _redraw();
  }

  // The Rotate handle's arm length (screen px): half the bbox width, so at angle 0 the reticle
  // sits exactly ON the right border of the un-rotated bbox rather than out past the corner.
  // Clamped to a minimum (the Shape handle's 56) so that a small drawing, which the handle now
  // sits on (ADR 0070), still gets an arm long enough to aim with, and the knob's grab circle
  // (40) leaves the middle of the draft free for drag-to-move. Shared by the painter and the
  // drag hit-test so they can never disagree.
  // Under a layer's Transform (ADR 0076) the box is shown scaled, and the arm with it.
  double _rotDraftArm(double s) =>
      math.max(56.0, _rotDraftRect!.width / 2 * s * (_draftVia(rotate: true)?.zoom ?? 1.0));

  // The Rotate handle's reticle (screen px): on the _rotDraftArm circle at the draft angle.
  Offset _rotDraftReticle(Size box) {
    final (s, off) = _view(box);
    Offset sc(Offset cc) => Offset(off.dx + (cc.dx + 0.5) * s, off.dy + (cc.dy + 0.5) * s);
    final cs = sc(_shownCell(_rotDraftCenter, _draftVia(rotate: true)));
    final shown = _rotShownAngle;
    return cs + Offset(math.cos(shown), math.sin(shown)) * _rotDraftArm(s);
  }

  // Near the reticle → the angle drag; anywhere else on the canvas → move mode (drag-to-move
  // slides the whole draft by whole pixels).
  void _beginRotateHandle(Offset pos, Size box) {
    _rotateDragging = (pos - _rotDraftReticle(box)).distance <= 40.0;
    _rotDraftMoveLast = _rotateDragging ? null : _madeCell(pos, box, _draftVia(rotate: true));
  }

  // Drag → set the angle to the finger's bearing around the bbox center, live (the engine re-renders
  // the rotated preview + marquee). Mirrors the Shape rotate handle's atan2 math. Away from the
  // knob, the same drag moves the draft instead.
  void _continueRotateHandle(Offset pos, Size box) {
    if (_rotateDragging) {
      final (s, off) = _view(box);
      final c = _shownCell(_rotDraftCenter, _draftVia(rotate: true));
      final cs = Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
      // The finger's bearing is the angle as seen; the Draft takes its own (ADR 0076).
      final theta = _rotMadeAngle(math.atan2(pos.dy - cs.dy, pos.dx - cs.dx));
      _rotDraftAngle = theta;
      _send('RotateDraftSetAngle(${(theta * 1000).round()})');
      _redraw(full: false, refetchSelection: true); // a selection rotation moves the marquee too
      return;
    }
    _dragDraftMove(pos, box, isRotate: true);
  }

  // Move-mode drag shared by both transform drafts: accumulate whole-pixel deltas (the PasteMove
  // convention) and nudge the open draft; the local offset keeps the handle overlay in step
  // without a state refetch.
  void _dragDraftMove(Offset pos, Size box, {required bool isRotate}) {
    final last = isRotate ? _rotDraftMoveLast : _resizeDraftMoveLast;
    if (last == null) return;
    final p = _madeCell(pos, box, _draftVia(rotate: isRotate)); // where the content is (ADR 0076)
    final dx = (p.dx - last.dx).round(), dy = (p.dy - last.dy).round();
    if (dx == 0 && dy == 0) return;
    if (isRotate) {
      _rotDraftMoveLast = p;
      _rotDraftOff += Offset(dx.toDouble(), dy.toDouble());
      _send('RotateDraftMove($dx,$dy)');
    } else {
      _resizeDraftMoveLast = p;
      _resizeDraftOff += Offset(dx.toDouble(), dy.toDouble());
      _send('ScaleDraftMove($dx,$dy)');
    }
    _redraw(full: false, refetchSelection: true); // a selection draft moves the marquee too
  }

  // ---- Resize tool "Scale" draft: open/commit/cancel + the on-canvas corner-knob drag ----

  void _beginResizeDraft() {
    // Frame scope lifts every layer of the active frame; layer scope the active layer (or the
    // selected pixels). Same knob, preview, and commit either way.
    _send(_resizeFrame ? 'ScaleDraftBeginFrame()' : 'ScaleDraftBegin()');
    _refreshState();
    _redraw();
  }

  void _commitResizeDraft() {
    _send('ScaleDraftCommit()');
    _resizeDragging = false;
    _refreshState();
    _redraw();
  }

  void _cancelResizeDraft() {
    _send('ScaleDraftCancel()');
    _resizeDragging = false;
    _refreshState();
    _redraw();
  }

  // The Resize knob's screen position: the bottom-right corner of the SCALED rect (center +
  // half-extents × factors). Shared by the painter and the drag hit-test so they can't disagree.
  Offset _resizeReticle(Size box) {
    final (s, off) = _view(box);
    // The scaled box's bottom-right corner, where the layer's Transform shows it (ADR 0076).
    final c = _shownCell(
        _resizeDraftCenter + Offset(_resizeDraftRect!.width / 2 * _resizeSx, _resizeDraftRect!.height / 2 * _resizeSy),
        _draftVia(rotate: false));
    return Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
  }

  // Near the knob → the scale drag; anywhere else on the canvas → move mode (drag-to-move
  // slides the whole draft by whole pixels).
  void _beginResizeHandle(Offset pos, Size box) {
    _resizeDragging = (pos - _resizeReticle(box)).distance <= 40.0;
    _resizeDraftMoveLast = _resizeDragging ? null : _madeCell(pos, box, _draftVia(rotate: false));
  }

  // Drag → set the factors from the finger's offset from the bbox center, live (the engine
  // re-renders the scaled preview + marquee). Lock Ratio: uniform factor from the diagonal
  // distance ratio; unlocked: per-axis ratios. Clamped 0.1×–8× (no mirroring — Flip exists).
  void _continueResizeHandle(Offset pos, Size box) {
    if (_resizeDragging) {
      // The finger's offset from the center, in the content's own pixels (ADR 0076).
      final q = _madeRaw(pos, box, _draftVia(rotate: false));
      final c = _resizeDraftCenter;
      final vx = q.dx - (c.dx + 0.5), vy = q.dy - (c.dy + 0.5);
      final hw = math.max(0.5, _resizeDraftRect!.width / 2);
      final hh = math.max(0.5, _resizeDraftRect!.height / 2);
      if (_resizeLockRatio) {
        final u = (math.sqrt(vx * vx + vy * vy) / math.sqrt(hw * hw + hh * hh)).clamp(0.1, 8.0).toDouble();
        _resizeSx = u;
        _resizeSy = u;
      } else {
        _resizeSx = (vx / hw).clamp(0.1, 8.0).toDouble();
        _resizeSy = (vy / hh).clamp(0.1, 8.0).toDouble();
      }
      _send('ScaleDraftSet(${(_resizeSx * 1000).round()},${(_resizeSy * 1000).round()})');
      _redraw(full: false, refetchSelection: true); // a selection scale moves the marquee too
      return;
    }
    _dragDraftMove(pos, box, isRotate: false);
  }

  // The Shape tool's rotate-handle reticle (screen px): out beyond the box corner, at angle _shapeRot.
  Offset _shapeRotReticle(Size box) {
    final (s, off) = _view(box);
    Offset sc(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
    final sh = _shownShape; // where the painter draws it (ADR 0076)
    final c = (sh.a + sh.b) / 2;
    final cs = sc(c), bs = sc(sh.b);
    final arm = math.max(56.0, (bs - cs).distance + 24.0);
    return cs + Offset(math.cos(sh.rot), math.sin(sh.rot)) * arm;
  }

  // ---- Typed angle entry: a tap on the rotate handle's degree chip ----

  // Screen-px center of the degree chip on show, or null when no rotate handle is up. Built
  // from the same reticle the painter draws, so the hit zone sits on the chip.
  Offset? _angleChipCenter(Size box) {
    final (s, off) = _view(box);
    Offset sc(Offset c) => Offset(off.dx + (c.dx + 0.5) * s, off.dy + (c.dy + 0.5) * s);
    if (_isRotateHandleActive && _rotDraftRect != null) {
      return rotateChipCenter(sc(_shownCell(_rotDraftCenter, _draftVia(rotate: true))), _rotDraftReticle(box));
    }
    if (_tool == 'Shape' && _hasShapeDraft) {
      final sh = _shownShape;
      return rotateChipCenter(sc((sh.a + sh.b) / 2), _shapeRotReticle(box));
    }
    return null;
  }

  // Ask for an angle in degrees (one decimal at most) and apply it to whichever draft the
  // chip belongs to. The field starts on the readout's own digits, selected, so typing
  // replaces them.
  Future<void> _editAngle() async {
    final forRotate = _isRotateHandleActive;
    final ctrl = TextEditingController(
        text: forRotate
            ? angleReadout(_rotShownAngle, typedDeg: _rotTypedDeg)
            : angleReadout(_shownShape.rot, typedDeg: _shapeTypedDeg));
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
          // Any number, with one decimal (a decimal comma too: the decimal keyboard of many
          // languages has no point). There is no range to state: the entry is folded to the
          // same angle (`parseAngleEntry`). Nine digits is more turns than anyone types.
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
    if (deg == null || !mounted) return;
    // The typed angle is the one seen; under a layer's Transform the Draft's own differs (ADR 0076).
    final seen = deg * math.pi / 180;
    if (forRotate) {
      if (!_isRotateHandleActive) return; // the draft went away under the dialog
      final theta = _rotMadeAngle(seen);
      _rotDraftAngle = theta;
      _rotTypedDeg = deg;
      _send('RotateDraftSetAngle(${(theta * 1000).round()})');
      _redraw(full: false, refetchSelection: true); // a selection rotation moves the marquee too
    } else {
      if (_tool != 'Shape' || !_hasShapeDraft) return;
      final theta = _shapeVia?.madeRot(seen) ?? seen;
      // As the handle drag does: both endpoints turn rigidly about the box center.
      final c = (_shapeA! + _shapeB!) / 2;
      final d = theta - _shapeRot;
      _shapeA = _rotateAround(_shapeA!, c, d);
      _shapeB = _rotateAround(_shapeB!, c, d);
      _shapeRot = theta;
      _shapeTypedDeg = deg;
      _pushShape();
      _redraw();
    }
  }

  Offset _rotateAround(Offset p, Offset c, double ang) {
    final dx = p.dx - c.dx, dy = p.dy - c.dy;
    final cs = math.cos(ang), sn = math.sin(ang);
    return Offset(c.dx + dx * cs - dy * sn, c.dy + dx * sn + dy * cs);
  }

  (int, int) _thumbSize() => thumbSizeFor(engine.width, engine.height);

}

/// An in-flight Move-axis drag (ADR 0026). `ax0`/`ay0` are the resolved half-pixel sums at the
/// start (null = that direction is not mirrored); the drag applies its total to them.
class _AxisDrag {
  _AxisDrag({
    required this.start,
    required this.last,
    required this.ax0,
    required this.ay0,
    required this.divisor,
    required this.scale,
  });
  final Offset start;
  Offset last;
  final int? ax0, ay0;
  final double divisor; // Slow gearing (1.0 = ungeared)
  final double scale; // screen px per canvas px at begin
}
