part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// Row-1 tool options (per-tool sliders/toggles) and the row-2 palette manager.
extension _EditorControls on _EditorPageState {
  // ---- clipboard swatch (row-1, Copy tool): live clipboard preview + tap-to-view ----

  // The engine's clipboard as a 30×30 checker-backed square left of Copy — or an "×" while
  // empty. Cached as a ui.Image keyed by the engine's clipboard_gen; a stale gen refetches the
  // native-size pixels over FFI and decodes off-thread (the row repaints when the decode lands).
  Widget _clipboardSwatch() {
    final size = _state['clipboard_size'];
    final gen = _state['clipboard_gen'];
    final has = size is List && size.length == 2;
    if (has && gen is int && gen != _clipImageGen) {
      _fetchClipImage(gen, (size[0] as num).toInt(), (size[1] as num).toInt());
    }
    final img = has ? _clipImage : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onTap: img == null ? null : () => _showClipboardViewer(img),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white54),
            borderRadius: BorderRadius.circular(4),
          ),
          clipBehavior: Clip.antiAlias,
          child: img == null
              ? const Center(child: Icon(Icons.close, size: 16, color: Colors.white38))
              : CustomPaint(
                  painter: const CheckerPainter(),
                  child: RawImage(image: img, fit: BoxFit.contain, filterQuality: FilterQuality.none),
                ),
        ),
      ),
    );
  }

  // Refetch + decode the clipboard pixels for a new generation. The in-flight guard keeps one
  // decode outstanding; a generation that lands stale is simply refetched by the next build.
  void _fetchClipImage(int gen, int w, int h) {
    if (_clipFetchInFlight || w <= 0 || h <= 0) return;
    final bytes = engine.clipboardRgba(w, h);
    if (bytes.length != w * h * 4) return; // emptied/resized between probe and fetch — retry later
    _clipFetchInFlight = true;
    ui.decodeImageFromPixels(bytes, w, h, ui.PixelFormat.rgba8888, (img) {
      _clipFetchInFlight = false;
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _clipImage?.dispose();
        _clipImage = img;
        _clipImageGen = gen;
      });
    });
  }

  // Tap-to-view (user decision 2026-08-30): a view-only dialog — the clipboard at native
  // resolution over the editor checker, pinch/scroll to zoom, drag to pan, nearest-neighbor
  // crisp. Paste stays on row-1; the dialog is modal, so the image can't be swapped under it.
  void _showClipboardViewer(ui.Image img) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF202327),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
              child: Row(
                children: [
                  Text(ctx.l10n.clipboardTitle(img.width, img.height),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
                ],
              ),
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: double.maxFinite,
                    height: 320,
                    child: CustomPaint(
                      painter: const CheckerPainter(),
                      child: InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 32,
                        child: Center(
                          child: RawImage(
                              image: img, fit: BoxFit.contain, filterQuality: FilterQuality.none),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolOptions() {
    final l10n = context.l10n;
    // A chip that is on shows its state by Material's own check mark and the green fill; the label
    // is the same words on and off (no second, text check mark).
    // The Layer / Frame scope toggle most tools share.
    final scope = [l10n.optLayer, l10n.optFrame];
    final children = <Widget>[];
    void label(String s) => children.add(Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Text(s, style: const TextStyle(fontSize: 11, color: Colors.white60))));

    // While the Transform box is open the row is the box's own (ADR 0086): the tool in hand
    // has no say until the box closes.
    List<Widget>? tfRow;
    if (_tf != null) {
      tfRow = [];
      _tfToolOptions(tfRow, l10n);
    }

    if (_tool == 'Blur') {
      // Whole-layer blur (ADR 0047), first in the row: one coat over every pixel of the layer,
      // as if a stroke had covered the canvas. With Draft on it joins the Stroke Draft.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: l10n.optBlurLayerTip,
          child: ElevatedButton(
            key: const ValueKey('blur-layer-button'),
            style: ElevatedButton.styleFrom(
                minimumSize: const Size(44, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                backgroundColor: const Color(0xFF4080C0)),
            onPressed: () => unawaited(_busyThen(() { _send('BlurLayer()'); _refreshState(); _redraw(); })),
            child: Icon(Icons.image, size: 18, semanticLabel: l10n.optBlurLayerTip),
          ),
        ),
      ));
    }

    // NOTE: no per-tool Commit/Cancel buttons here — a pending draft (shape/gradient figure,
    // selection-shape draft, floating paste, move draft, free-angle rotate) is resolved via the
    // Commit pill over the canvas's bottom-left corner (see _commitPill).

    if (_precisionCapable) {
      // The Precision toggle: turns the active paint tool into its off-finger reticle mode.
      // Remembered per tool (see _precisionOn).
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: helpTopicTooltip(l10n, HelpTopic.precision),
          child: FilterChip(
            selected: _isPrecision,
            showCheckmark: false,
            label: Icon(Icons.gps_fixed, size: 16, color: _isPrecision ? Colors.white : Colors.white60),
            labelPadding: EdgeInsets.zero,
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              _setPrecision(v);
              _showHelp(HelpTopic.precision);
            },
          ),
        ),
      ));
    }
    if (_tool == 'SelectByColor') {
      // Select layer pixels (ADR 0081): the former row-3 Select Layer tool as one compact
      // button, right after the Precision chip (user placement). Every tap also shows its
      // control tip (user decision 2026-12-08), though one-shot actions otherwise have none.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: helpTopicTooltip(l10n, HelpTopic.selectLayer),
          child: ElevatedButton(
            key: const ValueKey('select-layer-button'),
            style: ElevatedButton.styleFrom(
                minimumSize: const Size(40, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                backgroundColor: const Color(0xFF2E3237)),
            onPressed: () {
              _selectLayerPixels();
              _showHelp(HelpTopic.selectLayer);
            },
            child: Semantics(label: l10n.toolSelectLayer, child: const MakapixIcon(MpxIcons.selLyr, size: 18)),
          ),
        ),
      ));
    }
    if (_isPrecision) {
      // off-finger reticle nudge pad (1px steps), shared by every precision tool
      // Four full-size arrows; a held one repeats (2026-12-08, asked for by Monster) and, with
      // Hold on, paints one stroke that is one undo step (2026-12-10).
      children.add(NudgeArrows(
          large: true, onNudge: _nudgeCursor, onHoldStart: _nudgeCursorHoldStart, onHoldEnd: _nudgeCursorHoldEnd));
      children.add(const SizedBox(width: 4));
      if (_tool == 'Eyedropper') {
        // PICK (one-time color pick at the reticle, off-finger). The eyedropper has no continuous
        // "Hold" mode — picking is a single operation.
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(minimumSize: const Size(0, 34), backgroundColor: const Color(0xFF4080C0)),
            onPressed: () { _send('EyedropCursor()'); _refreshState(); _redraw(); _returnFromPick(); },
            icon: const MakapixIcon(MpxIcons.pick, size: 16),
            label: Text(l10n.optPick),
          ),
        ));
      } else if (_tool == 'SelectByColor') {
        // SELECT (one-time color selection at the reticle, off-finger). Applies the same mask a
        // tap would — Threshold/Contiguous and the selection mode honored. Like Pick, no "Hold":
        // selecting is a single operation, one undo step per press.
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(minimumSize: const Size(0, 34), backgroundColor: const Color(0xFF4080C0)),
            onPressed: () { _send('SelectColorCursor()'); _refreshState(); _redraw(); },
            icon: const MakapixIcon(MpxIcons.selColor, size: 16),
            label: Text(l10n.optSelect),
          ),
        ));
      } else if (_tool == 'Bucket') {
        // FILL (one flood-fill at the reticle, off-finger). The same fill a tap would do —
        // Threshold/Contiguous/All-layers and the selection honored. Like Pick, no "Hold":
        // filling is a single operation, one undo step per press.
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(minimumSize: const Size(0, 34), backgroundColor: const Color(0xFF4080C0)),
            onPressed: () { _send('FillCursor()'); _refreshState(); _redraw(); },
            icon: const MakapixIcon(MpxIcons.fill, size: 16),
            label: Text(l10n.optFill),
          ),
        ));
      } else {
        if (_tool == 'Airbrush') {
          // SPRAY (one airbrush dab at the reticle, off-finger)
          children.add(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(minimumSize: const Size(0, 34), backgroundColor: const Color(0xFF4080C0)),
              onPressed: () { _send('AirbrushCursor()'); _refreshState(); _redraw(); },
              icon: const MakapixIcon(MpxIcons.airbrush, size: 16),
              label: Text(l10n.optSpray),
            ),
          ));
        } else {
          // DRAW (single stamp at the reticle)
          children.add(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(minimumSize: const Size(0, 34), backgroundColor: const Color(0xFF4080C0)),
              onPressed: () { _plotCursor(); _refreshState(); _redraw(); },
              icon: const Icon(Icons.brush, size: 16),
              label: Text(l10n.optDraw),
            ),
          ));
        }
        // HOLD toggle (pen held down: continuous stroke/spray while dragging the reticle)
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _penDown,
            label: Text(l10n.optHold),
            tooltip: helpTopicTooltip(l10n, HelpTopic.hold),
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              _showHelp(HelpTopic.hold);
              setState(() => _penDown = v);
              _send(v ? 'CursorPenDown()' : 'CursorPenUp()');
              _refreshState();
              _redraw();
            },
          ),
        ));
      }
    }
    if (_tool == 'Move') {
      // Mode (ADR 0041): Frame = every unlocked layer of the frame · Layer (default) = the
      // active layer / move-group · Selection = ONLY the selection mask (the marquee, not the
      // pixels). In Frame and Layer, a selection narrows the move to the selected pixels (on all
      // those layers, or on the active one) and the marquee follows. The Wrap tool's mode (ADR 0057)
      // applies to layer, pixel AND selection-mask moves. (The former
      // "Protect pixels" chip was removed 2026-09-04, ADR 0023; the engine verb lives on for replay.)
      // The arrows lead the row and no "Move layer" label follows the toggle (2026-12-14, asked
      // for by Monster; the label only repeated the toggle). Four full-size arrows; a held one
      // repeats (2026-12-08, also Monster) as one undo step (2026-12-10).
      children.add(NudgeArrows(
          large: true, onNudge: _nudgeMove, onHoldStart: _nudgeMoveHoldStart, onHoldEnd: _nudgeMoveHoldEnd));
      final mode = _moveSelectionMode ? 2 : (_moveFrameMode ? 0 : 1);
      children.add(_toggle([l10n.optFrame, l10n.optLayer, l10n.optSelection], mode, (i) {
        // Switching the move mode mid-draft discards the pending draft first.
        if (_hasMoveDraft) _cancelMoveDraft();
        setState(() {
          _moveFrameMode = i == 0;
          _moveSelectionMode = i == 2;
        });
        _showHelp(const [HelpTopic.moveFrame, HelpTopic.moveLayer, HelpTopic.moveSelection][i]);
      }));
      // (Wrap was a chip here until ADR 0057; it is the Wrap tool's mode now.)
      children.add(_slowChip()); // at the END of row-1 by decision (ADR 0020)
    }
    if (_tool == 'Ruler') {
      label(toolName(l10n, 'Ruler')); // l10n-ignore: tool id
      // Length = one measured line; Angle = a second arm A→C and the angle at the shared vertex A.
      // Purely local overlay state — the engine never hears about the Ruler.
      children.add(_toggle([l10n.optLength, l10n.optAngle], _rulerAngle ? 1 : 0, help: const [HelpTopic.rulerLength, HelpTopic.rulerAngle], (i) {
        setState(() {
          _rulerAngle = i == 1;
          if (_rulerAngle && _hasRuler && _rulerC == null) {
            _rulerC = defaultRulerC(_rulerA!, _rulerB!); // spawn 30° off A→B, same length
          }
          // Switching back to Length just hides C (kept for this session).
        });
      }));
      // Pin: keep a simplified, semitransparent echo of the measurement visible while other
      // tools are active (purely visual — no hit-testing). Disabled until a measurement exists,
      // since pinning nothing would be a silent no-op.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          selected: _rulerPinned,
          label: Text(l10n.optPin),
          selectedColor: const Color(0xFF30A050),
          tooltip: helpTopicTooltip(l10n, HelpTopic.pin),
          onSelected: _hasRuler
              ? (v) {
                  setState(() => _rulerPinned = v);
                  _showHelp(HelpTopic.pin);
                }
              : null,
        ),
      ));
      children.add(_miniBtn(l10n.optClear, () {
        setState(() {
          _rulerA = null;
          _rulerB = null;
          _rulerC = null;
          _rulerDrag = 0;
          _rulerPinned = false; // a pin never outlives its ruler
        });
      }));
    }
    if (_tool == 'Airbrush') {
      // Airbrush mode (Dots / Soft / Mist): three engine ToolKinds behind one tile, like the
      // Shape kinds. 'Airbrush' stays the Dots kind name for journal back-compat. [ADR 0006]
      const modes = ['Airbrush', 'AirbrushSoft', 'AirbrushMist']; // l10n-ignore: engine tool kinds
      // Disabled while a Stroke Draft is open: one coat cannot mix modes (ADR 0046).
      children.add(_toggle(
          [l10n.optDots, l10n.optSoft, l10n.optMist],
          modes.indexOf(_airbrushMode),
          help: const [HelpTopic.airDots, HelpTopic.airSoft, HelpTopic.airMist],
          _hasStrokeDraft
              ? null
              : (i) {
                  setState(() => _airbrushMode = modes[i]);
                  _send('SelectTool($_airbrushMode)'); // the engine draws by ToolKind; the shell groups them
                }));
    }
    // Brush footprint SIZE: every tool whose mark is a stamp/spray of `brush_size` — i.e. the
    // pixel/paint tools, the airbrush spray radius, and dodge/burn. The figure tools (Line/Rect/
    // Ellipse) ignore brush_size (they use line_width + fill), so they're deliberately excluded.
    // (_kBrushSizeTools is hoisted to editor_page.dart — the [ / ] keyboard Commands share it.)
    if (_tool == 'Eraser') {
      // Eraser scope (ADR 0043), leading the row like the Copy and Move toggles: Layer = the
      // active layer (default); Frame = every visible, unlocked layer of the frame, whatever
      // the active layer is. Remembered (ADR 0068).
      children.add(KeyedSubtree(
        key: const ValueKey('erase-scope-toggle'),
        child: _toggle([l10n.optFrame, l10n.optLayer], _eraseFrame ? 0 : 1, help: const [HelpTopic.eraseFrame, HelpTopic.eraseLayer], (i) {
          setState(() => _eraseFrame = i == 0);
          _send('SetEraseScope(${_eraseFrame ? 'Frame' : 'Layer'})');
          if (_hasStrokeDraft) _redraw(); // an open Stroke Draft follows the scope (ADR 0046)
        }),
      ));
    }
    const sizeTools = _kBrushSizeTools;
    // Stamp SHAPE (Round/Square): only tools that stamp a footprint of `brush_shape`. The airbrush
    // always sprays a disc (no shape), and figures don't stamp — both are excluded.
    const shapeTools = {'Pencil', 'Brush', 'Eraser', 'Dodge', 'Burn', 'Blur'}; // l10n-ignore: tool ids
    if (sizeTools.contains(_tool)) {
      _labeledSlider(children, help: HelpTopic.size, l10n.optSize, _brushSize.toDouble(), 1, _kSizeSliderMax, (v) {
        setState(() => _brushSize = v.round());
        _send('SetBrushSize($_brushSize)');
      }, typedMax: _kTypedSizeMax, gearRatio: _kSizeSliderGearRatio);
    }
    if (shapeTools.contains(_tool)) {
      label(l10n.optShape);
      children.add(_iconToggle(const [Icons.circle, Icons.square], [l10n.optRound, l10n.optSquare], _round ? 0 : 1, (i) {
        setState(() => _round = i == 0);
        _send('SetBrushShape(${_round ? 'Round' : 'Square'})');
      }));
    }
    if (_tool == 'Eyedropper') {
      // Pick source: Frame = the composited frame (default); Layer = the active layer's raw
      // stored pixels (its opacity/visibility ignored). Applies to taps, drags, and the
      // precision-mode Pick button alike.
      label(l10n.optSource);
      children.add(_toggle([l10n.optFrame, l10n.optLayer], _eyedropLayer ? 1 : 0, help: const [HelpTopic.sourceFrame, HelpTopic.sourceLayer], (i) {
        setState(() => _eyedropLayer = i == 1);
        _send('SetEyedropSource(${_eyedropLayer ? 'Layer' : 'Frame'})');
      }));
      // Return: after a pick, go back to the last paint tool so the color can be used at once.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('pick-return-chip'),
          selected: _pickReturn,
          label: Text(l10n.optPickReturn),
          tooltip: helpTopicTooltip(l10n, HelpTopic.pickReturn),
          selectedColor: const Color(0xFF30A050),
          onSelected: (v) {
            setState(() => _pickReturn = v);
            _persistPickReturn();
            _showHelp(HelpTopic.pickReturn);
          },
        ),
      ));
    }
    if (_tool == 'Pencil') {
      // Pixel-perfect: drop the redundant "corner double" pixels as a 1px stroke turns, keeping the
      // line a clean 1px. Only meaningful at Size 1 (the engine no-ops it above), so gray it out
      // there while keeping it visible/discoverable.
      final perfectEnabled = _brushSize == 1;
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          selected: _perfect,
          label: Text(l10n.optPerfect),
          tooltip: helpTopicTooltip(l10n, HelpTopic.perfect),
          selectedColor: const Color(0xFF30A050),
          onSelected: perfectEnabled
              ? (v) {
                  setState(() => _perfect = v);
                  _send('SetPixelPerfect($_perfect)');
                  _showHelp(HelpTopic.perfect);
                }
              : null,
        ),
      ));
    }
    if (_tool == 'Airbrush' || _tool == 'Dodge' || _tool == 'Burn' || _tool == 'Blur') {
      _labeledSlider(children, help: HelpTopic.intensity, l10n.optIntensity, _intensity.toDouble(), 1, 255, (v) {
        setState(() => _intensity = v.round());
        _send('SetIntensity($_intensity)');
        if (_hasStrokeDraft) _redraw(); // an open Dodge/Burn/Blur Draft follows the strength (ADR 0046, 0047)
      });
    }
    if (_tool == 'Eraser') {
      // Eraser Intensity (ADR 0051): the share of a pixel's alpha one stroke removes. 255 is
      // the hard eraser. Before the AA chip, as on the Blur row (user placement, 2026-12-01).
      _labeledSlider(children, help: HelpTopic.eraseIntensity, l10n.optIntensity, _eraseIntensity.toDouble(), 1, 255, (v) {
        setState(() => _eraseIntensity = v.round());
        _send('SetEraseIntensity($_eraseIntensity)');
        if (_hasStrokeDraft) _redraw(); // an open Stroke Draft follows it, like Dodge/Burn
      });
    }
    // The shared AA (anti-alias) chip (ADR 0008): shape tools always; the brush tools only in Round
    // mode (the chip hides with Square — the engine ignores AA there). One flag across all of
    // them, persisted. A size-1 brush stays hard with AA on, like Perfect above size 1 — but AA
    // stays tappable there because it also governs the shapes. Placement: right after Size/Shape
    // for Brush/Eraser (here), at the END of the row for Line/Shape (added below their blocks —
    // a user placement decision, 2026-08-15).
    void addAaChip() {
      // AA is inert while a pattern is on (ADR 0025): the engine ignores it and the chip greys
      // out, but the stored preference is untouched — AA returns when the pattern goes Off.
      final gated = _patternActive;
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: gated ? l10n.optAaGated : helpTopicTooltip(l10n, HelpTopic.aa),
          child: FilterChip(
            selected: _aa,
            label: Text('AA'), // l10n-ignore: AA is never translated (GLOSSARY)
            selectedColor: const Color(0xFF30A050),
            onSelected: gated
                ? null
                : (v) {
                    setState(() => _aa = v);
                    _send('SetAA($_aa)');
                    _persistAa();
                    _showHelp(HelpTopic.aa);
                    if (_hasShapeDraft || _curve != null) _redraw(); // the pending preview re-renders AA'd live
                  },
          ),
        ),
      ));
    }

    if (_aaCapable && _kAaBrushTools.contains(_tool)) {
      addAaChip();
    }
    // (Spacing is gone: strokes are single-coat — ADR 0007 — so there is no stamp metering
    // left to expose.)
    if (_tool == 'Bucket' || _tool == 'SelectByColor') {
      _labeledSlider(children, help: HelpTopic.threshold, l10n.optThreshold, _threshold.toDouble(), 0, 255, (v) {
        setState(() => _threshold = v.round());
        _send('SetThreshold($_threshold)');
      });
      children.add(_toggle([l10n.optContiguous, l10n.optGlobal], _contiguous ? 0 : 1, help: const [HelpTopic.contiguous, HelpTopic.global], (i) {
        setState(() => _contiguous = i == 0);
        _send('SetContiguous($_contiguous)');
      }));
      if (_contiguous) {
        // Diagonal neighbors: the region also spreads corner to corner (8-connected), so a fill
        // or a color selection crosses a one-pixel diagonal line. Meaningless under Global, so
        // the chip hides there; the setting is remembered.
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _diagonal,
            label: Text(l10n.optDiagonal),
            selectedColor: const Color(0xFF30A050),
            tooltip: helpTopicTooltip(l10n, HelpTopic.diagonal),
            onSelected: (v) {
              setState(() => _diagonal = v);
              _send('SetDiagonal($_diagonal)');
              _showHelp(HelpTopic.diagonal);
            },
          ),
        ));
      }
      if (_tool == 'SelectByColor') {
        // Source: Frame = the composited frame (default, "what you see is what you select");
        // Layer = the active layer's raw stored pixels (its opacity/visibility ignored).
        // Applies to taps and the precision-mode Select button alike.
        label(l10n.optSource);
        children.add(_toggle([l10n.optFrame, l10n.optLayer], _selColorLayer ? 1 : 0, help: const [HelpTopic.sourceFrame, HelpTopic.sourceLayer], (i) {
          setState(() => _selColorLayer = i == 1);
          _send('SetSelectColorSource(${_selColorLayer ? 'Layer' : 'Frame'})');
        }));
      }
      if (_tool == 'Bucket') {
        // Decide which pixels to fill from the whole composited image (all visible layers), while
        // still writing the fill into the active layer only.
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _fillAllLayers,
            label: Text(l10n.optAllLayers),
            tooltip: helpTopicTooltip(l10n, HelpTopic.fillAllLayers),
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              setState(() => _fillAllLayers = v);
              _send('SetFillAllLayers($_fillAllLayers)');
              _showHelp(HelpTopic.fillAllLayers);
            },
          ),
        ));
      }
    }
    // Stroke width for figures that have one: Line always, Rect/Ellipse only in Outline mode.
    void addWidth() {
      _labeledSlider(children, help: HelpTopic.width, l10n.optWidth, _lineWidth.toDouble(), 1, _kLineWidthSliderMax, (v) {
        setState(() => _lineWidth = v.round());
        _send('SetLineWidth($_lineWidth)');
        if (_hasShapeDraft || _curve != null) _redraw(); // the pending preview reflects the new width live
      }, typedMax: _kTypedSizeMax, gearRatio: _kSizeSliderGearRatio);
    }

    if (_tool == 'Line' || _isCurveTool) {
      addWidth();
    }
    if (_isCurveTool) _buildCurveOptions(children);
    if (_tool == 'Shape') {
      // Which shape to draw. Switching the kind keeps any pending draft (re-previews it live).
      // The glyphs render filled or hollow to track the Fill/Outline mode below; the names
      // stay reachable as long-press tooltips.
      const kinds = ['Ellipse', 'Triangle', 'Rectangle']; // l10n-ignore: engine tool kinds
      children.add(_glyphToggle(
        [for (final k in kinds) ShapeGlyph(kind: k, filled: _shapeFill)],
        [l10n.optEllipse, l10n.optTriangle, l10n.optRectangle],
        kinds.indexOf(_shapeKind),
        (i) {
          setState(() => _shapeKind = kinds[i]);
          _send('SelectTool($_shapeKind)'); // the engine draws by ToolKind; the shell groups them
          if (_hasShapeDraft) _redraw();
        },
      ));
      children.add(_toggle([l10n.optFilled, l10n.optOutlined], _shapeFill ? 0 : 1, (i) {
        setState(() => _shapeFill = i == 0);
        _send('SetShapeFill($_shapeFill)');
        if (_hasShapeDraft) _redraw(); // the pending preview reflects fill/outline live
      }));
      if (!_shapeFill) addWidth(); // outline thickness (filled shapes ignore line_width)
      // Lock the shape's aspect ratio (width:height) to the slider value — e.g. ratio 1 makes the
      // Rectangle draw squares and the Ellipse draw circles.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          selected: _lockRatio,
          label: Text(l10n.optLockRatio),
          tooltip: helpTopicTooltip(l10n, HelpTopic.lockRatio),
          selectedColor: const Color(0xFF30A050),
          onSelected: (v) {
            setState(() => _lockRatio = v);
            _showHelp(HelpTopic.lockRatio);
            if (v) _reapplyRatio(); // snap the pending draft to the ratio immediately
          },
        ),
      ));
      if (_lockRatio) {
        // Logarithmic 0.2..5 with 1.0 at the center (each half spans an equal ratio range).
        _labeledLogSlider(children, help: HelpTopic.ratio, l10n.optRatio, _ratio, 0.2, 5.0, (v) {
          setState(() => _ratio = v);
          _reapplyRatio();
        });
      }
    }
    // AA rides at the END of the figure tools' row (user placement decision, 2026-08-15).
    if (_aaCapable && (_tool == 'Line' || _isCurveTool || _tool == 'Shape')) {
      addAaChip();
    }
    if (_tool == 'Gradient') {
      // Changing the gradient (type, color count or any color) updates a pending draft instantly.
      children.add(_toggle(
          [l10n.optLinear, l10n.optReflected, l10n.optRadial, l10n.optDiamond, l10n.optConical],
          _EditorPageState._gradKinds.indexOf(_gradKind),
          help: const [HelpTopic.gradLinear, HelpTopic.gradReflected, HelpTopic.gradRadial, HelpTopic.gradDiamond, HelpTopic.gradConical],
          (i) {
        setState(() => _gradKind = _EditorPageState._gradKinds[i]);
        _send('SetGradientType($_gradKind)');
        if (_hasShapeDraft) _redraw();
      }));
      // Smoothstep: ease each color transition (S-curve) instead of a straight linear ramp.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          selected: _gradSmooth,
          label: Text(l10n.optSmoothstep),
          tooltip: helpTopicTooltip(l10n, HelpTopic.smoothstep),
          selectedColor: const Color(0xFF30A050),
          onSelected: (v) {
            setState(() => _gradSmooth = v);
            _send('SetGradientSmoothstep($_gradSmooth)');
            _showHelp(HelpTopic.smoothstep);
            if (_hasShapeDraft) _redraw(); // the pending gradient preview reflects it live
          },
        ),
      ));
      // Number of evenly-spaced colors in the gradient (2 up to _gradMax); the swatch count
      // follows. A compact − N + stepper, not a segmented toggle — seven segments would crowd
      // the row (user decision, 2026-08-30). The buttons gray out at the bounds, and a hold
      // repeats the step (user decision, 2026-12-07: 32 colors are 30 taps away otherwise).
      Widget step(String s, VoidCallback? onTap) => _GradStepButton(label: s, onStep: onTap);
      void setGradCount(int n) {
        setState(() => _gradCount = n);
        _sendGradientStops();
        _persistGradient();
      }

      final maxGrad = _gradMax;
      children.add(step('−', _gradCount > 2 ? () => setGradCount(_gradCount - 1) : null));
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Text('$_gradCount', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      ));
      children.add(step('+', _gradCount < maxGrad ? () => setGradCount(_gradCount + 1) : null));
      // First color = the primary (same as the row-2 primary swatch); tapping it changes the
      // primary color. The rest are independent gradient colors.
      children.add(_swatchButton(
          _primary, () => _pickColor(initial: _primary, onPick: _setPrimary, forPrimary: true)));
      // The extras: tap = pick (the dialog offers the primary as a one-tap source); long-press /
      // right-click = the quick menu (Use primary color / Set as primary / Edit color).
      for (var i = 0; i < _gradCount - 1; i++) {
        final idx = i;
        children.add(_swatchButton(
          _gradExtra[idx],
          () => _pickColor(initial: _gradExtra[idx], onPick: (c) => _setGradExtra(idx, c)),
          onLongPress: () => _gradientSwatchMenu(idx),
        ));
      }
    }
    // The Text tool's own controls come before the shared Pattern and Mirror ones.
    if (_isTextTool) _buildTextOptions(children);
    if (_isEmojiTool) _buildEmojiOptions(children);
    // The Pattern swatch (ADR 0025) rides at the END of row-1 for the four gated tools, and the
    // Gradient's Dither swatch likewise (a user placement decision, 2026-09-03).
    if (_kPatternTools.contains(_tool) || _tool == 'Gradient') {
      // On the Gradient row a thin rule keeps the Dither swatch from reading as one more
      // gradient color swatch (user decision 2026-09-04).
      if (_tool == 'Gradient') {
        children.add(Container(
          width: 1,
          height: 26,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: Colors.white30,
        ));
      }
      children.add(_patternSwatch());
    }
    // Pixel tap (ADR 0067): near the end of row-1, before the Draft chip (user placement).
    if (_kPixelTapTools.contains(_tool)) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('pixel-tap-chip'),
          selected: _pixelTap,
          label: Semantics(
            label: l10n.optPixelTap,
            child: Opacity(opacity: _pixelTap ? 1.0 : 0.45, child: const PixelTapSymbol()),
          ),
          tooltip: helpTopicTooltip(l10n, HelpTopic.pixelTap),
          showCheckmark: false,
          selectedColor: const Color(0xFF30A050),
          side: BorderSide(color: _pixelTap ? Colors.white70 : Colors.white24),
          onSelected: (v) {
            _setPixelTap(v);
            _showHelp(HelpTopic.pixelTap);
          },
        ),
      ));
    }
    // Stroke Draft (ADR 0046): the Draft chip, at the very END of row-1 on the single-coat tools.
    if (_kCoatTools.contains(_tool)) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('stroke-draft-chip'),
          selected: _strokeDraft,
          // The draft-symbol stands in for the word "Draft" (user decision 2026-12-02): a line
          // drawing of the canvas's commit/cancel pill, dimmed while the chip is off.
          label: Semantics(
            label: l10n.optDraft,
            child: Opacity(opacity: _strokeDraft ? 1.0 : 0.45, child: const _DraftSymbol()),
          ),
          tooltip: helpTopicTooltip(l10n, HelpTopic.draft),
          showCheckmark: false,
          selectedColor: const Color(0xFF4A4F58),
          side: BorderSide(color: _strokeDraft ? Colors.white70 : Colors.white24),
          onSelected: (v) {
            _setStrokeDraft(v);
            _showHelp(HelpTopic.draft);
          },
        ),
      ));
    }
    if (_tool == 'SelectShape') {
      // Which selection mode. Switching Rect↔Oval keeps any pending draft (re-previews it live)
      // and re-points the engine tool so Commit combines the right shape. Flipping to Lasso
      // discards a pending draft (it can't survive into the immediate freeform path) — same
      // shell-side-only cancel as switching tools.
      // A Poly draft (its own corner list) never survives a mode change either.
      const kinds = ['Rectangle', 'Ellipse', 'Lasso', 'Polygon']; // l10n-ignore: selection mode ids
      children.add(_toggle([l10n.optRect, l10n.optOval, l10n.optLasso, l10n.optPoly], kinds.indexOf(_selShapeKind), (i) {
        if (kinds[i] == _selShapeKind) return;
        setState(() => _selShapeKind = kinds[i]);
        if (!_isSelDraftTool && _hasSelDraft) _cancelSelDraft();
        if (_hasPolyDraft) _cancelPolyDraft();
        _send('SelectTool(${selectShapeEngineTool(_selShapeKind)})');
        if (_hasSelDraft) {
          _rebuildSelDraftEdges();
          setState(() {});
        }
      }));
    }
    if (_tool.startsWith('Select')) {
      const selModes = ['Replace', 'Add', 'Subtract', 'Intersect']; // l10n-ignore: engine modes
      children.add(_toggle([l10n.optReplace, l10n.optAdd, l10n.optSubtract, l10n.optIntersect],
          selModes.indexOf(_selMode),
          help: const [HelpTopic.selReplace, HelpTopic.selAdd, HelpTopic.selSubtract, HelpTopic.selIntersect],
          (i) {
        setState(() => _selMode = selModes[i]);
        _send('SetSelectionMode($_selMode)');
      }));
      children.add(_miniBtn(l10n.optAll, () => _act('SelectAll()')));
      if (_tool == 'SelectShape') {
        // Expand / Contract the committed selection (user request 2026-12-03): each opens a small
        // dialog for the thickness and shape. Grayed out until a selection exists; one-shot
        // actions, so no control tip.
        final hasSel = _selectionEdges.isNotEmpty;
        children.add(KeyedSubtree(
          key: const ValueKey('sel-expand'),
          child: _miniBtn(l10n.optExpand, hasSel ? () => _growSelectionDialog(expand: true) : null),
        ));
        children.add(KeyedSubtree(
          key: const ValueKey('sel-contract'),
          child: _miniBtn(l10n.optContract, hasSel ? () => _growSelectionDialog(expand: false) : null),
        ));
      }
      // Select None / Invert live on the Selection pill over the canvas (they act on an
      // existing selection, which is exactly when that menu shows). Clipboard ops (Copy/Cut/Paste)
      // and Clear live in the dedicated Copy & Paste tool.
    }
    if (_isSelDraftTool) {
      // Lock the selection's aspect ratio (width:height) to the slider value — e.g. ratio 1 makes the
      // Rectangle draft a square and the Ellipse a circle. Independent of the Shape tool's ratio.
      // Hidden in Lasso mode (a freeform path has no aspect ratio).
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          selected: _selLockRatio,
          label: Text(l10n.optLockRatio),
          tooltip: helpTopicTooltip(l10n, HelpTopic.lockRatio),
          selectedColor: const Color(0xFF30A050),
          onSelected: (v) {
            setState(() => _selLockRatio = v);
            _showHelp(HelpTopic.lockRatio);
            if (v) _reapplySelRatio(); // snap the pending draft to the ratio immediately
          },
        ),
      ));
      if (_selLockRatio) {
        // Logarithmic 0.2..5 with 1.0 at the center (each half spans an equal ratio range).
        _labeledLogSlider(children, help: HelpTopic.ratio, l10n.optRatio, _selRatio, 0.2, 5.0, (v) {
          setState(() => _selRatio = v);
          _reapplySelRatio();
        });
      }
    }
    if (_tool == 'CopyPaste') {
      // Copy source: Layer = the active layer's raw stored pixels (default); Frame = the
      // composited frame, what the canvas shows. Cut is a layer edit, so it is hidden in Frame
      // mode rather than pretending to cut a composite. Remembered, like the Eyedropper's (ADR 0068).
      children.add(_toggle(scope, _copyLayer ? 0 : 1, help: const [HelpTopic.copyLayer, HelpTopic.copyFrame], (i) {
        setState(() => _copyLayer = i == 0);
        _send('SetCopySource(${_copyLayer ? 'Layer' : 'Frame'})');
      }));
      children.add(_clipboardSwatch());
      children.add(_miniBtn(l10n.optCopy, () => _act('Copy()')));
      if (_copyLayer) children.add(_miniBtn(l10n.optCut, () => _act('Cut()')));
      children.add(_miniBtn(l10n.optPaste, () => _act('PasteDraft()')));
      children.add(_miniBtn(l10n.optClear, () => _act('ClearSelection()')));
      children.add(_slowChip()); // gears the paste-draft drag too (ADR 0020)
    }
    if (_tool == 'HsvShift') {
      // Every slider change syncs the pending shift into the engine, whose display then
      // composites a live preview of the active layer (selection-clipped, or the whole layer
      // with no selection); the document is untouched while the draft is pending. A non-zero
      // shift IS the tool's draft: the Commit pill appears (like the shape/move/rotate
      // drafts) and its Commit bakes the shift, Cancel zeroes it.
      // Thumb ticks redraw cheaply (no outline refetch, no per-tile-FFI strip rebuilds);
      // the drag end — and any typed exact value — settles with a full redraw via
      // onChangeEnd. The Levels `settle` pattern. [battery F5]
      void syncHsv(void Function() set) {
        setState(set);
        _send('SetHsvShift($_hsvH, $_hsvS, $_hsvV)');
        _redraw(full: false, refetchSelection: false);
      }

      // The scope lives in the engine too (SetHsvScope) so the live preview honors it.
      children.add(_toggle(scope, _hsvFrame ? 1 : 0, help: _kScopeHelp, (i) {
        setState(() => _hsvFrame = i == 1);
        _send('SetHsvScope(${_hsvFrame ? 'Frame' : 'Layer'})');
        _redraw();
      }));
      _labeledSlider(children, help: HelpTopic.hue, 'H', _hsvH, -180, 180, (v) => syncHsv(() => _hsvH = v),
          onChangeEnd: () => _redraw());
      _labeledSlider(children, help: HelpTopic.saturation, 'S', _hsvS, -1, 1, (v) => syncHsv(() => _hsvS = v),
          integer: false, onChangeEnd: () => _redraw());
      _labeledSlider(children, help: HelpTopic.value, 'V', _hsvV, -1, 1, (v) => syncHsv(() => _hsvV = v),
          integer: false, onChangeEnd: () => _redraw());
    }
    if (_tool == 'BrightnessContrast') {
      // The HSV block's twin: slider changes sync the pending adjustment into the engine, whose
      // display composites a live preview per the scope; a non-identity adjustment IS the tool's
      // draft, resolved by the Commit pill (Commit bakes it, Cancel zeroes it).
      // Contrast is a ±100% slider around the engine's 1.0× factor.
      // Same settle pattern as HSV/Levels: cheap per-tick redraw, full redraw on release
      // or typed entry. [battery F5]
      void syncBc(void Function() set) {
        setState(set);
        _send('SetBrightnessContrast(${_bcBright.round()}, ${1.0 + _bcContrast / 100})');
        _redraw(full: false, refetchSelection: false);
      }

      children.add(_toggle(scope, _bcFrame ? 1 : 0, help: _kScopeHelp, (i) {
        setState(() => _bcFrame = i == 1);
        _send('SetBcScope(${_bcFrame ? 'Frame' : 'Layer'})');
        _redraw();
      }));
      _labeledSlider(children, help: HelpTopic.brightness, l10n.optBrightnessLetter, _bcBright, -255, 255, (v) => syncBc(() => _bcBright = v),
          onChangeEnd: () => _redraw());
      _labeledSlider(children, help: HelpTopic.contrast, l10n.optContrastLetter, _bcContrast, -100, 100, (v) => syncBc(() => _bcContrast = v),
          onChangeEnd: () => _redraw());
    }
    if (_tool == 'Levels') {
      // The HSV/BC blocks' triplet sibling: thumb changes sync the pending (low, γ‰, high) into
      // the engine, whose display composites a live preview per the scope; a non-identity triple
      // IS the tool's draft, resolved by the Commit pill (Commit bakes it, Cancel resets
      // to identity). Thumb drags redraw cheaply (no outline refetch); the drag end — and any
      // typed exact value — settles with a full redraw (the Rotate cleanEdge pattern).
      void syncLevels(int lo, int g, int hi, {required bool settle}) {
        setState(() {
          _lvLow = lo;
          _lvGammaTh = g;
          _lvHigh = hi;
        });
        _send('SetLevels($_lvLow, $_lvGammaTh, $_lvHigh)');
        settle ? _redraw() : _redraw(full: false, refetchSelection: false);
      }

      // The tappable "Name value" label of _labeledSlider, for values whose slider is the
      // shared three-thumb track: taps open the same numeric text-entry dialog. Unlike thumb
      // drags (which clamp), a typed low/high PUSHES the other input point out of the way.
      void valueLabel(String name, String shown, VoidCallback onTap) {
        children.add(InkWell(
          onTap: () {
            _showHelp(HelpTopic.levels);
            onTap();
          },
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.only(left: 6, right: 4),
            child: Text('$name $shown',
                style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white60,
                    decoration: TextDecoration.underline,
                    decorationColor: Colors.white24)),
          ),
        ));
      }

      children.add(_toggle(scope, _lvFrame ? 1 : 0, help: _kScopeHelp, (i) {
        setState(() => _lvFrame = i == 1);
        _send('SetLevelsScope(${_lvFrame ? 'Frame' : 'Layer'})');
        _redraw();
      }));
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: LevelsSlider(
          low: _lvLow,
          gammaTh: _lvGammaTh,
          high: _lvHigh,
          gearRatio: _kSliderGearRatio,
          onChanged: (lo, g, hi) {
            if (_helpTopic != HelpTopic.levels) _showHelp(HelpTopic.levels);
            syncLevels(lo, g, hi, settle: false);
          },
          onChangeEnd: () => _redraw(),
        ),
      ));
      valueLabel(l10n.optLevelsLow, '$_lvLow', () {
        _editSliderValue(l10n.optLowInput, _lvLow.toDouble(), 0, 254, (v) {
          final (lo, hi) = levelsEnterLow(v.round(), _lvHigh);
          syncLevels(lo, _lvGammaTh, hi, settle: true);
        }, integer: true);
      });
      valueLabel('γ', levelsGammaLabel(_lvGammaTh), () {
        _editSliderValue(l10n.optGamma, _lvGammaTh / 1000, 0.1, 10, (v) {
          syncLevels(_lvLow, (v * 1000).round().clamp(100, 10000), _lvHigh, settle: true);
        }, integer: false, decimals: 2);
      });
      valueLabel(l10n.optLevelsHigh, '$_lvHigh', () {
        _editSliderValue(l10n.optHighInput, _lvHigh.toDouble(), 1, 255, (v) {
          final (lo, hi) = levelsEnterHigh(v.round(), _lvLow);
          syncLevels(lo, _lvGammaTh, hi, settle: true);
        }, integer: true);
      });
    }
    if (_tool == 'Outline') {
      // Outline (2026-09-04 rider of the Symmetry release): a ring around the active layer's
      // opaque pixels (the selection's, when one exists) in the primary color. Apply commits one
      // undo step and arms Repeat; the canvas is inert (an action group, like Flip).
      // All layers (2026-11-28) is the Bucket chip's meaning: the ring goes around what every
      // visible layer draws together, and still lands on the active layer alone.
      label(_outlineEdges.isNotEmpty
          ? l10n.optOutlineSelection
          : (_outlineAllLayers ? l10n.optOutlineAllLayers : l10n.optOutlineLayer));
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('outline-all-layers'),
          selected: _outlineAllLayers,
          label: Text(l10n.optAllLayers),
          selectedColor: const Color(0xFF30A050),
          tooltip: helpTopicTooltip(l10n, HelpTopic.outlineAllLayers),
          onSelected: (v) {
            setState(() => _outlineAllLayers = v);
            _showHelp(HelpTopic.outlineAllLayers);
          },
        ),
      ));
      children.add(_toggle([l10n.optOutside, l10n.optInside], _outlineInside ? 1 : 0, help: const [HelpTopic.outlineOutside, HelpTopic.outlineInside], (i) => setState(() => _outlineInside = i == 1)));
      children.add(_toggle([l10n.optRound, l10n.optSquare], _outlineSquare ? 1 : 0, (i) => setState(() => _outlineSquare = i == 1)));
      Widget step(String s, VoidCallback? onTap) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                backgroundColor: const Color(0xFF2E3237),
              ),
              onPressed: onTap,
              child: Text(s, style: const TextStyle(fontSize: 11)),
            ),
          );
      children.add(step('−', _outlineWidth > 1 ? () => setState(() => _outlineWidth--) : null));
      // The stepper walks 1–8; tapping the number types up to 64 (the engine's own clamp).
      // Above 8 the − button still steps down from the typed value.
      children.add(InkWell(
        key: const ValueKey('outline-width-value'),
        onTap: () => _editSliderValue(l10n.optWidth, _outlineWidth.toDouble(), 1, _kOutlineTypedMax,
            (v) => setState(() => _outlineWidth = v.round()),
            integer: true),
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          child: Text('$_outlineWidth px', // l10n-ignore: unit
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.white24)),
        ),
      ));
      children.add(step('+', _outlineWidth < _kOutlineStepMax ? () => setState(() => _outlineWidth++) : null));
      children.add(_miniBtn(
          l10n.commonApply,
          () => _act(
              'Outline(${_hex(_primary)},${_outlineInside ? 'inside' : 'outside'},${_outlineSquare ? 'square' : 'round'},$_outlineWidth'
              '${_outlineAllLayers ? ',all_layers' : ''})')));
    }
    if (_tool == 'Flip') {
      label(_flipFrame ? l10n.optFlipFrame : (_outlineEdges.isNotEmpty ? l10n.optFlipSelection : l10n.optFlipLayer));
      children.add(_toggle(scope, _flipFrame ? 1 : 0, help: _kScopeHelp, (i) => setState(() => _flipFrame = i == 1)));
      children.add(_miniBtn(l10n.optFlipH, () => _act(_flipFrame ? 'FlipFrameH()' : 'FlipH()')));
      children.add(_miniBtn(l10n.optFlipV, () => _act(_flipFrame ? 'FlipFrameV()' : 'FlipV()')));
    }
    if (_tool == 'Rotate') {
      // cleanEdge resampling toggle + its line width. Shown in BOTH row-1 states (idle and
      // mid-draft) — the engine live-updates an open draft, so tweaking these while the Angle
      // preview is up responds immediately.
      void cleanEdgeControls() {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _cleanEdge,
            label: Text('cleanEdge'), // l10n-ignore: the algorithm's name
            tooltip: helpTopicTooltip(l10n, HelpTopic.cleanEdge),
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              setState(() => _cleanEdge = v);
              _send('SetCleanEdge($_cleanEdge)');
              _showHelp(HelpTopic.cleanEdge);
              if (_hasRotateDraft) _redraw(full: false, refetchSelection: false);
            },
          ),
        ));
        if (_cleanEdge) {
          _labeledSlider(children, help: HelpTopic.cleanEdgeLine, l10n.optLine, _cleanEdgeWidth, 0.0, 2.0, (v) {
            setState(() => _cleanEdgeWidth = v);
            _send('SetCleanEdgeWidth(${(v * 1000).round()})');
            if (_hasRotateDraft) _redraw(full: false, refetchSelection: false);
          }, integer: false, decimals: 2);
        }
      }

      if (_hasRotateDraft) {
        // Free-angle "Angle" mode in progress: the Commit pill bakes/discards the draft;
        // the 90°/180° controls hide until it resolves. Row-1 just teaches the gesture.
        label(l10n.optRotateHint);
        cleanEdgeControls();
      } else {
        // 90°/180° and the free-angle draft act on the active layer (or the selected pixels), or
        // on every layer of the active frame in Frame scope.
        label(_rotateFrame ? l10n.optRotateFrame : (_outlineEdges.isNotEmpty ? l10n.optRotateSelection : l10n.optRotateLayer));
        children.add(_toggle(scope, _rotateFrame ? 1 : 0, help: _kScopeHelp, (i) => setState(() => _rotateFrame = i == 1)));
        final verb = _rotateFrame ? 'RotateFrame' : 'RotateLayer'; // l10n-ignore: DSL verbs
        void heavy(String dsl) => unawaited(_busyThen(() => _act(dsl), layers: _rotateFrame ? _layerList().length : 1));
        children.add(IconButton(iconSize: 18, tooltip: l10n.optRotateCw, onPressed: () => heavy('$verb(1)'), icon: const Icon(Icons.rotate_right)));
        children.add(IconButton(iconSize: 18, tooltip: l10n.optRotateCcw, onPressed: () => heavy('$verb(3)'), icon: const Icon(Icons.rotate_left)));
        children.add(_miniBtn('180°', () => heavy('$verb(2)')));
        children.add(const SizedBox(width: 6));
        children.add(_miniBtn(l10n.optAngle, _beginRotateDraft));
        cleanEdgeControls();
      }
    }
    if (_tool == 'Resize') {
      // The Resize tool's cleanEdge toggle + line width — independent state from the Rotate
      // tool's (SetScaleCleanEdge*). Shown in both row-1 states; the engine live-updates an open
      // draft. cleanEdge only takes effect when upscaling (engine-gated) — the chip stays
      // toggleable regardless so the preference is ready when the drag crosses 1×.
      void cleanEdgeControls() {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _resizeCleanEdge,
            label: Text('cleanEdge'), // l10n-ignore: the algorithm's name
            tooltip: helpTopicTooltip(l10n, HelpTopic.cleanEdge),
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              setState(() => _resizeCleanEdge = v);
              _send('SetScaleCleanEdge($_resizeCleanEdge)');
              _showHelp(HelpTopic.cleanEdge);
              if (_hasResizeDraft) _redraw(full: false, refetchSelection: false);
            },
          ),
        ));
        if (_resizeCleanEdge) {
          _labeledSlider(children, help: HelpTopic.cleanEdgeLine, l10n.optLine, _resizeCleanEdgeWidth, 0.0, 2.0, (v) {
            setState(() => _resizeCleanEdgeWidth = v);
            _send('SetScaleCleanEdgeWidth(${(v * 1000).round()})');
            if (_hasResizeDraft) _redraw(full: false, refetchSelection: false);
          }, integer: false, decimals: 2);
        }
      }

      if (_hasResizeDraft) {
        // Free-scale "Scale" mode in progress: drag the corner knob, or drive the factors from
        // the X/Y sliders; the Commit pill bakes/discards the draft. Both paths write
        // the same fields and send ScaleDraftSet, so knob and sliders always agree.
        void syncScale(double sx, double sy) {
          setState(() {
            _resizeSx = sx;
            _resizeSy = sy;
          });
          _send('ScaleDraftSet(${(sx * 1000).round()},${(sy * 1000).round()})');
          _redraw(full: false, refetchSelection: true); // a selection scale moves the marquee
        }

        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            selected: _resizeLockRatio,
            label: Text(l10n.optLock),
            tooltip: helpTopicTooltip(l10n, HelpTopic.resizeLock),
            selectedColor: const Color(0xFF30A050),
            onSelected: (v) {
              setState(() => _resizeLockRatio = v);
              // Re-locking adopts X for both axes (deterministic), syncing the engine at once.
              _showHelp(HelpTopic.resizeLock);
              if (v && _resizeSx != _resizeSy) syncScale(_resizeSx, _resizeSx);
            },
          ),
        ));
        _labeledLogSlider(children, help: HelpTopic.scaleX, 'X', _resizeSx, 0.1, 8.0,
            (v) => syncScale(v, _resizeLockRatio ? v : _resizeSy));
        _labeledLogSlider(children, help: HelpTopic.scaleY, 'Y', _resizeSy, 0.1, 8.0,
            (v) => syncScale(_resizeLockRatio ? v : _resizeSx, v));
        cleanEdgeControls();
      } else {
        // ½×/2× and the free-scale draft act on the active layer (or the selected pixels), or
        // on every layer of the active frame in Frame scope.
        label(_resizeFrame ? l10n.optResizeFrame : (_outlineEdges.isNotEmpty ? l10n.optResizeSelection : l10n.optResizeLayer));
        children.add(_toggle(scope, _resizeFrame ? 1 : 0, help: _kScopeHelp, (i) => setState(() => _resizeFrame = i == 1)));
        final verb = _resizeFrame ? 'ScaleFrame' : 'ScaleLayer'; // l10n-ignore: DSL verbs
        void heavy(String dsl) => unawaited(_busyThen(() => _act(dsl), layers: _resizeFrame ? _layerList().length : 1));
        children.add(_miniBtn('½×', () => heavy('$verb(500,500)')));
        children.add(_miniBtn('2×', () => heavy('$verb(2000,2000)')));
        children.add(const SizedBox(width: 6));
        children.add(_miniBtn(l10n.optScale, _beginResizeDraft));
        cleanEdgeControls();
      }
    }
    if (_tool == 'Invert') {
      label(_invertFrame ? l10n.optInvertFrame : (_outlineEdges.isNotEmpty ? l10n.optInvertSelection : l10n.optInvertLayer));
      children.add(_toggle(scope, _invertFrame ? 1 : 0, help: _kScopeHelp, (i) => setState(() => _invertFrame = i == 1)));
      children.add(_miniBtn(l10n.optInvertColors, () => _act(_invertFrame ? 'InvertFrame()' : 'Invert()')));
    }
    if (_tool == 'Hand') {
      // Hand (ADR 0048): the zoom controls. The readout is the true scale (100% = one canvas
      // pixel per screen pixel, where the 1:1 button lands), not the fit-relative _zoom.
      final box = _lastCanvasBox;
      final scale = box == null ? _zoom : _fitScale(box) * _zoom;
      children.add(IconButton(
        key: const ValueKey('hand-zoom-out'),
        iconSize: 22,
        tooltip: l10n.zoomOut,
        onPressed: _zoom > (box == null ? _kMinZoom : _minZoom(box)) ? () => _zoomStep(1 / _kZoomStep, glide: true) : null,
        icon: const Icon(Icons.remove),
      ));
      // The readout taps to type an exact percentage, like every number in this row.
      final fit = box == null ? null : _fitScale(box);
      children.add(InkWell(
        key: const ValueKey('hand-zoom-readout-tap'),
        borderRadius: BorderRadius.circular(4),
        onTap: fit == null
            ? null
            : () => _editSliderValue(
                  l10n.optZoom,
                  scale * 100,
                  (_minZoom(box!) * fit * 100).ceilToDouble(),
                  (_maxZoom(box) * fit * 100).floorToDouble(),
                  (pct) => _zoomTo(pct / 100 / fit, glide: true),
                  integer: true,
                ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 30),
          child: Center(
            widthFactor: 1,
            child: Text(
              l10n.percent((scale * 100).round()),
              key: const ValueKey('hand-zoom-readout'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12,
                  color: Colors.white70,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.white24),
            ),
          ),
        ),
      ));
      children.add(IconButton(
        key: const ValueKey('hand-zoom-in'),
        iconSize: 22,
        tooltip: l10n.zoomIn,
        onPressed: _zoom < (box == null ? _kMaxZoom : _maxZoom(box)) ? () => _zoomStep(_kZoomStep, glide: true) : null,
        icon: const Icon(Icons.add),
      ));
      children.add(const SizedBox(width: 6));
      children.add(Tooltip(
        message: l10n.viewFit,
        child: KeyedSubtree(key: const ValueKey('hand-fit'), child: _miniBtn(l10n.optFit, _fitView)),
      ));
      children.add(Tooltip(
        message: l10n.cmdActualPixels,
        child: KeyedSubtree(
          key: const ValueKey('hand-actual'),
          child: _miniBtn('1:1', _zoomActualPixels), // l10n-ignore: a ratio, the same in every language
        ),
      ));
      // Double and half size, closing the row: plain buttons like Fit and 1:1 (user decision).
      for (final pct in const [200, 50]) {
        children.add(KeyedSubtree(
          key: ValueKey('hand-zoom-$pct'),
          child: _miniBtn(l10n.percent(pct), () {
            if (fit != null) _zoomTo(pct / 100 / fit, glide: true);
          }),
        ));
      }
    }
    if (_tool == 'Mirror') children.addAll(_mirrorToolRow()); // ADR 0054
    if (_tool == 'Wrap') children.add(_wrapToolRow()); // ADR 0057
    if (_tool == 'Onion') _onionToolRow(children); // ADR 0087
    if (_tool == 'Echo') {
      // Echo (ADR 0049): the target switch, the frame-span switch, the advance chip, then the strip.
      children.add(KeyedSubtree(
        key: const ValueKey('echo-scope'),
        child: _toggle([l10n.optFrame, l10n.optLayer], _echoFrame ? 0 : 1, help: const [HelpTopic.echoFrame, HelpTopic.echoLayer], (i) => setState(() => _echoFrame = i == 0)),
      ));
      children.add(KeyedSubtree(
        key: const ValueKey('echo-span'),
        child: _echoSpanToggle(l10n),
      ));
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Tooltip(
          message: helpTopicTooltip(l10n, HelpTopic.echoAdvance),
          child: FilterChip(
            key: const ValueKey('echo-advance'),
            selected: _echoAdvance && _echoThisOnly,
            showCheckmark: false,
            label: Icon(Icons.skip_next, size: 16,
                color: _echoAdvance && _echoThisOnly ? Colors.white : Colors.white60,
                semanticLabel: l10n.optEchoAdvance),
            labelPadding: EdgeInsets.zero,
            selectedColor: const Color(0xFF30A050),
            // A tap that spans frames leaves no next frame to step to.
            onSelected: !_echoThisOnly
                ? null
                : (v) {
                    setState(() => _echoAdvance = v);
                    _showHelp(HelpTopic.echoAdvance);
                  },
          ),
        ),
      ));
      children.add(const SizedBox(width: 4));
      final strip = (_state['echo'] as List?) ?? const [];
      if (strip.isEmpty) label(l10n.optEchoEmpty);
      for (var i = 0; i < strip.length; i++) {
        children.add(_echoSwatch(i, strip[i] as Map<String, dynamic>));
      }
    }
    if (_tool == 'PlayPause') {
      final n = engine.frameCount;
      final active = engine.activeFrame;
      // Play / pause toggle — the playback control formerly on the row-3 tile. A document with
      // a single frame to play can't animate, so the button is disabled then.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(0, 34),
            backgroundColor: _playing ? const Color(0xFFB0703A) : const Color(0xFF4080C0),
            // The theme's default (the light-blue primary) reads poorly on these fills.
            foregroundColor: Colors.white,
          ),
          // Hidden frames do not play (ADR 0082): with one frame left there is nothing to animate.
          onPressed: engine.shownFrameCount > 1 ? () => _playing ? _pause() : _play() : null,
          icon: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 16),
          label: Text(_playing ? l10n.playbackPause : l10n.playbackPlay),
        ),
      ));
      children.add(const SizedBox(width: 6));
      // Prev / Next frame — pressing either auto-pauses playback first (see _stepFrame), with the
      // current "Frame X / N" between them.
      children.add(IconButton(iconSize: 22, tooltip: l10n.optPrevFrame, onPressed: () => _stepFrame(-1), icon: const Icon(Icons.skip_previous)));
      // While playing this counts the PLAYHEAD — the frame actually on screen — which is a
      // different thing from the Active target the strokes land on (ADR 0012; CONTEXT.md
      // "Playhead"). Pausing returns to the Active target, so the number snaps back with it.
      // Scoped to a ValueListenableBuilder so the per-tick update repaints this label alone.
      children.add(Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: ValueListenableBuilder<int>(
          valueListenable: _playheadVN,
          builder: (_, playhead, _) => Text(
            l10n.optFrameOf((_playing ? playhead : active) + 1, n),
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
        ),
      ));
      children.add(IconButton(iconSize: 22, tooltip: l10n.optNextFrame, onPressed: () => _stepFrame(1), icon: const Icon(Icons.skip_next)));
      children.add(const SizedBox(width: 6));
      // Go to… — type a frame number and jump to it (also auto-pauses playback first).
      children.add(_miniBtn(l10n.optGoTo, _gotoFrameDialog));
      // Follow: the film strip marks the frame on screen while the animation plays.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('play-follow-chip'),
          selected: _playFollow,
          label: Text(l10n.optFollow),
          tooltip: helpTopicTooltip(l10n, HelpTopic.playFollow),
          selectedColor: const Color(0xFF30A050),
          onSelected: (v) {
            setState(() => _playFollow = v);
            _showHelp(HelpTopic.playFollow);
            if (v && _playing) _followPlayhead(_playheadVN.value);
          },
        ),
      ));
      // The Frame pill (ADR 0084): the chip shows the pill itself, in one color, in place of
      // words (like the Draft chip), dimmed while the pill is off.
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('frame-pill-chip'),
          selected: _framePill,
          label: Semantics(
            label: l10n.optFramePill,
            child: Opacity(opacity: _framePill ? 1.0 : 0.45, child: const FramePillSymbol()),
          ),
          tooltip: helpTopicTooltip(l10n, HelpTopic.framePill),
          showCheckmark: false,
          selectedColor: const Color(0xFF4A4F58),
          side: BorderSide(color: _framePill ? Colors.white70 : Colors.white24),
          onSelected: (v) {
            setState(() => _framePill = v);
            _showHelp(HelpTopic.framePill);
          },
        ),
      ));
    }
    // Slow on the figure Drafts, the Curve Draft and the Select tool's Rect/Oval and Poly Drafts
    // (ADR 0020, amended 2026-12-19 and 2026-12-24): it gears their handles, points and corners
    // and their whole-Draft move. Added here, after every other option, so it is the last chip
    // of the row (after AA on Line, Curve and Shape, after the Dither swatch on the Gradient,
    // after Lock Ratio on Select; user decisions). Lasso has no drag it gears, so the chip is
    // not shown there.
    if (_isDraftTool || _isCurveTool || _isSelDraftTool || _isPolyTool) children.add(_slowChip());

    final optionsStrip = StripScroller(
      axis: Axis.horizontal,
      controller: _optionsRowCtrl,
      child: SingleChildScrollView(
        controller: _optionsRowCtrl,
        scrollDirection: Axis.horizontal,
        child: Row(children: [const SizedBox(width: 4), ...(tfRow ?? children), const SizedBox(width: 8)]),
      ),
    );
    return Container(
      key: const ValueKey('editor-options-row'), // the i18n sweeps find the row by this
      height: 48,
      width: double.infinity, // span full width so narrow content doesn't expose the black background on each side
      color: const Color(0xFF202327),
      // Palette row hidden (ADR 0090): the primary swatch is pinned at the left, outside the
      // scrolling strip, whatever the row shows (a tool's options or the Transform box's).
      child: _paletteRowHidden
          ? Row(children: [
              _optionsPrimarySwatch(),
              Container(width: 1, color: Colors.black26),
              Expanded(child: optionsStrip),
            ])
          : optionsStrip,
    );
  }

  // The primary swatch of row-1, shown while the palette row is hidden (ADR 0090): a square as
  // tall as the row. A tap opens the Swatches sheet; long-press / right-click keeps the row-2
  // swatch's "Add current color". The tooltip is hover-only so the long press stays the menu's.
  Widget _optionsPrimarySwatch() {
    return Tooltip(
      message: context.l10n.swatchesOpen,
      triggerMode: TooltipTriggerMode.manual,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        label: context.l10n.swatchesOpen,
        child: GestureDetector(
          key: const ValueKey('options-primary-swatch'),
          behavior: HitTestBehavior.opaque,
          onTap: _openSwatchesSheet,
          onLongPress: _addColorMenu,
          onSecondaryTap: _addColorMenu,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: AlphaSwatch(
                  color: _primary,
                  width: 40,
                  height: 40,
                  diagonal: true,
                  borderRadius: 4,
                  borderColor: Colors.white70,
                  borderWidth: 2),
            ),
          ),
        ),
      ),
    );
  }

  // The Swatches sheet (ADR 0090): the palette while its row is hidden. The swatches of row-2,
  // larger, in up to three lanes that scroll sideways; a tap takes the color and closes the
  // sheet. The header holds what else row-2 offered: the color picker for the primary, Add
  // current color, and the Palettes page. The sheet stays open under a swatch's long-press
  // menu and rebuilds with the page (_pageTick), so a move or a removal shows at once.
  void _openSwatchesSheet() {
    if (_playing) _pause();
    const k = 1.3; // swatch scale over row-2's: the sheet has the room for larger targets
    final s = _chromeScale * k;
    final laneW = 35 * s, laneH = 33 * s;
    ScrollController? ctrl;
    showAppSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: _pageTick,
          builder: (ctx, _, _) {
            final l10n = ctx.l10n;
            final n = _palette.length;
            final hasPrimary = _palette.any((c) => c.toARGB32() == _primary.toARGB32());
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                child: Row(children: [
                  Flexible(
                    child: TextButton.icon(
                      key: const ValueKey('swatches-edit-color'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _pickColor(initial: _primary, onPick: _setPrimary, forPrimary: true);
                      },
                      icon: AlphaSwatch(
                          color: _primary,
                          width: 28,
                          height: 28,
                          diagonal: true,
                          borderRadius: 4,
                          borderColor: Colors.white70,
                          borderWidth: 2),
                      label: Text(l10n.colorEdit, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const Spacer(),
                  // Off while the palette already holds the primary, like row-2's Add button.
                  IconButton(
                    key: const ValueKey('swatches-add-current'),
                    tooltip: l10n.paletteAddCurrent,
                    icon: const Icon(Icons.add),
                    onPressed: hasPrimary
                        ? null
                        : () {
                            _addCurrentColor();
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              final c = ctrl;
                              if (c == null || !c.hasClients) return;
                              c.animateTo(c.position.maxScrollExtent,
                                  duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
                            });
                          },
                  ),
                  IconButton(
                    key: const ValueKey('swatches-palettes'),
                    tooltip: l10n.optPalettes,
                    icon: const Icon(Icons.palette),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openPalettePage();
                    },
                  ),
                ]),
              ),
              if (n > 0) const Divider(height: 1),
              if (n > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                  child: LayoutBuilder(builder: (ctx, box) {
                    final lanes = swatchSheetLanes(n, box.maxWidth, laneW);
                    _swatchSheetLanes = lanes;
                    final columns = (n + lanes - 1) ~/ lanes;
                    // Opens with the primary's swatch in view (the first one that holds it).
                    if (ctrl == null) {
                      final at = _palette.indexWhere((c) => c.toARGB32() == _primary.toARGB32());
                      final want = at < 0 ? 0.0 : (at ~/ lanes) * laneW - (box.maxWidth - laneW) / 2;
                      final most = columns * laneW - box.maxWidth;
                      ctrl = ScrollController(initialScrollOffset: want.clamp(0.0, most < 0 ? 0.0 : most));
                    }
                    return SizedBox(
                      height: lanes * laneH,
                      child: StripScroller(
                        axis: Axis.horizontal,
                        controller: ctrl,
                        child: ListView.builder(
                          key: const ValueKey('swatches-sheet-strip'),
                          controller: ctrl,
                          scrollDirection: Axis.horizontal,
                          itemCount: columns,
                          itemBuilder: (_, col) => Column(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              for (var r = 0; r < lanes; r++)
                                _paletteSwatch(col * lanes + r, vertical: false, scale: k, sheet: ctx),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
            ]);
          },
        ),
      ),
    ).whenComplete(() => ctrl?.dispose());
  }

  Widget _buildPalette({Axis axis = Axis.horizontal}) {
    // Swatches are laid out in two lanes that scroll together along [axis]: in portrait, each
    // column holds the top swatch (even index) and the bottom swatch (odd index), filled column by
    // column; in landscape the grid transposes to two side-by-side columns filled row by row.
    final vertical = axis == Axis.vertical;
    final s = _chromeScale;
    final pairs = (_palette.length + 1) ~/ 2;
    // Same dual indicator as every palette swatch: a translucent primary splits along the
    // anti-diagonal (top-left triangle forced opaque, bottom-right its real alpha over the
    // transparency checker); opaque colors stay a plain fill. The swatch itself still follows
    // the row's orientation — landscape (vertical lane): 60×38 wide (60 fits the 72-wide lane
    // with 6-px margins); portrait (horizontal strip): 38×60 tall (60 fits the 72-high band
    // the same way) — and the corner-to-corner cut adapts with it.
    // Long-press (or right-click) it → "Add current color": this swatch IS the color that
    // gets added, and unlike the empty area of the strip it is always there to press.
    final primarySwatch = GestureDetector(
      key: const ValueKey('palette-primary-swatch'),
      onTap: () => _pickColor(initial: _primary, onPick: _setPrimary, forPrimary: true),
      onLongPress: _addColorMenu,
      onSecondaryTap: _addColorMenu,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Stack(alignment: Alignment.center, children: [
          AlphaSwatch(
              color: _primary,
              width: (vertical ? 60 : 38) * s,
              height: (vertical ? 38 : 60) * s,
              diagonal: true,
              borderRadius: 4,
              borderColor: Colors.white70,
              borderWidth: 2),
          const Icon(Icons.edit, size: 13, color: Colors.white70),
        ]),
      ),
    );
    // Long-press (or right-click) the empty area near the swatches → "Add current color"
    // (swatches keep their own long-press/right-click menu, which wins as the deeper gesture).
    final strip = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: _addColorMenu,
      onSecondaryTap: _addColorMenu,
      child: StripScroller(
        axis: axis,
        controller: _paletteStripCtrl,
        child: ListView.builder(
          key: const ValueKey('palette-strip'),
          controller: _paletteStripCtrl,
          scrollDirection: axis,
          itemCount: pairs,
          itemBuilder: (_, pair) => Flex(
            direction: vertical ? Axis.horizontal : Axis.vertical,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _paletteSwatch(pair * 2, vertical: vertical),
              _paletteSwatch(pair * 2 + 1, vertical: vertical),
            ],
          ),
        ),
      ),
    );
    // The two pinned buttons at the end of the row, outside the scrolling strip and stacked
    // across it so they take no room from the swatches. Add: one tap puts the primary color in
    // the palette. A full strip leaves no empty area to long-press (user report, 2026-12-06),
    // so the action needs a control that never scrolls away. It is off while the palette
    // already holds the primary (the same test as the swatch dot), so a second tap cannot
    // stack duplicates; the long-press sheet still adds one on purpose.
    final hasPrimary = _palette.any((c) => c.toARGB32() == _primary.toARGB32());
    // Not IconButtons: Material pads those to a 48-px tap target, and two of them do not fit
    // across the 72-px band.
    Widget endBtn(Key? key, String tip, IconData icon, double iconSize, VoidCallback? onTap) => Tooltip(
          message: tip,
          child: InkResponse(
            key: key,
            onTap: onTap,
            radius: 22 * s,
            child: SizedBox(
              width: (vertical ? 36 : 44) * s,
              height: (vertical ? 44 : 36) * s,
              child: Icon(icon, size: iconSize, color: onTap == null ? Colors.white24 : Colors.white70),
            ),
          ),
        );
    final addBtn = endBtn(const ValueKey('palette-add-current'), context.l10n.paletteAddCurrent, Icons.add, 20,
        hasPrimary ? null : _addCurrentColor);
    // palette management: opens the full-screen palette page
    final manageBtn = endBtn(null, context.l10n.optPalettes, Icons.palette, 18, _openPalettePage);
    return Container(
      color: const Color(0xFF1C1F22),
      child: SizedBox(
        // Taller row-2 so the 20%-larger swatches have room — bigger, easier-to-tap color targets.
        height: vertical ? null : 72 * s,
        width: vertical ? 72 * s : null,
        child: Flex(direction: vertical ? Axis.vertical : Axis.horizontal, children: [
          primarySwatch,
          Expanded(child: strip),
          Flex(
            direction: vertical ? Axis.horizontal : Axis.vertical,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [addBtn, manageBtn],
          ),
        ]),
      ),
    );
  }

  // [sheet] non-null = a swatch of the Swatches sheet (ADR 0090), with that sheet's context: a
  // tap also closes the sheet, and the long-press menu maps its arrows to the sheet's lanes.
  Widget _paletteSwatch(int i, {required bool vertical, double scale = 1, BuildContext? sheet}) {
    final s = _chromeScale * scale;
    if (i >= _palette.length) return SizedBox(width: 35 * s, height: 33 * s); // keep the lane size for an odd last swatch
    final c = _palette[i];
    final name = i < _paletteNames.length ? _paletteNames[i] : null;
    Widget swatch = GestureDetector(
      onTap: () {
        _setPrimary(c);
        if (sheet != null) Navigator.pop(sheet);
      },
      onLongPress: () => _paletteSwatchMenu(i, c, vertical: vertical, inSheet: sheet != null),
      onSecondaryTap: () => _paletteSwatchMenu(i, c, vertical: vertical, inSheet: sheet != null),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        // diagonal: translucent palette colors read as a dual indicator (opaque top-left
        // triangle / composited bottom-right); opaque ones stay a plain fill.
        // The swatch that holds the primary color carries a dot (user request, 2026-12-05).
        // Matched by color, not by slot: the primary is a color, so a color that sits in two
        // slots is marked in both.
        child: Stack(children: [
          AlphaSwatch(color: c, width: 31 * s, height: 29 * s, diagonal: true, borderRadius: 3, borderColor: Colors.black26),
          if (c.toARGB32() == _primary.toARGB32())
            Positioned(right: 3 * s, bottom: 3 * s, child: CurrentColorDot(size: 10 * s)),
        ]),
      ),
    );
    if (name != null) {
      // Hover-only (manual trigger mode): a long press must keep opening the menu, not a tooltip.
      swatch = Tooltip(message: name, waitDuration: const Duration(milliseconds: 500), triggerMode: TooltipTriggerMode.manual, child: swatch);
    }
    return swatch;
  }

  void _setGradExtra(int idx, Color c) {
    setState(() => _gradExtra[idx] = c);
    _sendGradientStops();
    _persistGradient();
  }

  // Slow (ADR 0020): one shared chip, last on the row of every tool with a Draft drag it gears
  // (drag_gear.dart). Takes effect on the NEXT drag (the divisor is captured at drag begin); a
  // pending draft is untouched. UI-only; remembered (ADR 0068).
  // The tool a recorded operation came from, by the engine's op token: its icon and its
  // translated name stand for the operation on an Echo swatch (ADR 0049).
  // l10n-ignore-start: engine op tokens and tool ids
  static const Map<String, String> _kEchoOpTools = {
    'HSV': 'HsvShift',
    'Brightness/Contrast': 'BrightnessContrast',
    'Levels': 'Levels',
    'Flip': 'Flip',
    'Rotate': 'Rotate',
    'Scale': 'Resize',
    'Paste': 'CopyPaste',
    'Fill': 'Bucket',
    'Outline': 'Outline',
    'Stamp': 'Text',
    'Sprite': 'Emoji',
    'Move': 'Move',
    'Erase': 'Eraser',
    'Invert': 'Invert',
    'Gradient': 'Gradient',
    'Line': 'Line',
    'Curve': 'Curve',
    'Shape': 'Shape',
    // Keep live (ADR 0066): a Live layer wears its tool; an Effect, the tool it was kept from.
    'live-shape': 'Shape',
    'live-line': 'Line',
    'live-text': 'Text',
    'live-emoji': 'Emoji',
    'live-gradient': 'Gradient',
    'live-curve': 'Curve',
    'fx-hsv': 'HsvShift',
    'fx-bc': 'BrightnessContrast',
    'fx-levels': 'Levels',
    'fx-gradient': 'Gradient',
    'fx-transform': 'Rotate',
  };
  // l10n-ignore-end

  // A number as a swatch caption: whole when it is whole, else two decimals at most.
  static String _echoNum(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    final s = v.toStringAsFixed(2);
    return s.endsWith('0') ? s.substring(0, s.length - 1) : s; // l10n-ignore: a digit
  }

  // The caption under a swatch's icon: the one parameter that tells two swatches of the same
  // operation apart. Arrows, digits and signs only, so it reads the same in every language.
  // l10n-ignore-start: symbols and digits
  static String _echoCaption(String op, List<double> n) {
    switch (op) {
      case 'Move':
        if (n.length < 2) return '';
        final dx = n[0].round(), dy = n[1].round();
        return [
          if (dx != 0) '${dx > 0 ? '→' : '←'}${dx.abs()}',
          if (dy != 0) '${dy > 0 ? '↓' : '↑'}${dy.abs()}',
        ].join(' ');
      case 'Rotate':
        if (n.isEmpty) return '';
        return '${_echoNum((n[0] * 180 / math.pi * 10).roundToDouble() / 10)}°';
      case 'Scale':
        if (n.length < 2) return '';
        return n[0] == n[1] ? '${_echoNum(n[0])}×' : '${_echoNum(n[0])}×${_echoNum(n[1])}';
      case 'Flip':
        return n.isNotEmpty && n[0] != 0 ? '↔' : '↕';
      case 'Sprite':
        return n.isEmpty || n[0] <= 1 ? '' : '${n[0].round()}×';
    }
    // Keep live (ADR 0066): the mark that tells a kept Live layer or Effect from the paint
    // operation of the same tool.
    if (op.startsWith('live-')) return '✦';
    if (op.startsWith('fx')) return 'fx';
    return '';
  }
  // l10n-ignore-end

  // The Echo tool's frame span (ADR 0049): three on/off segments, This frame, Before and After,
  // lit in any combination. One always stays lit, so a tap on the only lit segment does
  // nothing. Before dims on the first frame and After on the last, where they have no frames
  // to run on; a dimmed segment keeps its state and takes no taps, so "Before + After" goes on
  // meaning "every other frame" while the artist walks the strip.
  Widget _echoSpanToggle(AppLocalizations l10n) {
    final lit = [_echoThis, _echoBefore, _echoAfter];
    final dim = [false, engine.activeFrame <= 0, engine.activeFrame + 1 >= engine.frameCount];
    const help = [HelpTopic.echoThisFrame, HelpTopic.echoBefore, HelpTopic.echoAfter];
    final labels = [l10n.optEchoThisFrame, l10n.optEchoBefore, l10n.optEchoAfter];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ToggleButtons(
        isSelected: lit,
        onPressed: (i) {
          if (dim[i]) return;
          if (lit[i] && lit.where((v) => v).length == 1) return;
          setState(() {
            switch (i) {
              case 0:
                _echoThis = !_echoThis;
              case 1:
                _echoBefore = !_echoBefore;
              default:
                _echoAfter = !_echoAfter;
            }
          });
          _showHelp(help[i]);
        },
        constraints: const BoxConstraints(minHeight: 30, minWidth: 44),
        borderRadius: BorderRadius.circular(6),
        children: [
          for (var i = 0; i < 3; i++)
            Opacity(
              key: ValueKey('echo-span-$i'),
              opacity: dim[i] ? 0.38 : 1,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(labels[i], style: const TextStyle(fontSize: 11))),
            ),
        ],
      ),
    );
  }

  // One swatch of the Echo strip (ADR 0049): the operation's tool icon over its key parameter
  // (a caption, or the colors it used). A tap re-applies it; a long-press or right-click pins
  // it, and a pinned swatch wears a pin and a brighter frame.
  Widget _echoSwatch(int slot, Map<String, dynamic> e) {
    final l10n = context.l10n;
    final op = e['op'] as String? ?? '';
    final pinned = e['pin'] == true;
    final nums = [for (final v in (e['n'] as List? ?? const [])) (v as num).toDouble()];
    final colors = [for (final v in (e['c'] as List? ?? const [])) _parseHex(v as String)];
    final Widget icon;
    final String name;
    if (op == 'Replace color') { // l10n-ignore: engine op token
      icon = const Icon(Icons.find_replace, size: 17, color: Colors.white);
      name = l10n.optReplace;
    } else if (op == 'Palettize') { // l10n-ignore: engine op token
      icon = const Icon(Icons.format_paint_outlined, size: 17, color: Colors.white);
      name = l10n.paletteApplyShort;
    } else {
      final toolId = _kEchoOpTools[op];
      final def = toolId == null ? null : tools.where((t) => t.dsl == toolId).firstOrNull;
      // A figure wears its own outline: rectangle, ellipse or triangle.
      final figure = (op == 'Shape' || op == 'live-shape') && nums.isNotEmpty // l10n-ignore: engine op token
          ? switch (nums[0].round()) {
              1 => Icons.crop_square,
              2 => Icons.circle_outlined,
              3 => Icons.change_history,
              _ => null,
            }
          : null;
      // An emoji stamp wears the emoji itself (ADR 0060): the engine reports its sprite.
      final sprite = EmojiSprite.fromEcho(e['s']);
      icon = sprite != null
          ? SizedBox(width: 18, height: 18, child: CustomPaint(painter: EmojiSpritePainter(sprite)))
          : figure != null
          ? Icon(figure, size: 17, color: Colors.white)
          : (def?.iconWidget(size: 17, color: Colors.white) ?? const Icon(Icons.replay, size: 17, color: Colors.white));
      name = def == null ? op : def.name(l10n);
    }
    final caption = _echoCaption(op, nums);
    final Widget detail = colors.isNotEmpty
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            for (final c in colors.take(2))
              Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white54, width: 0.5),
                ),
              ),
          ])
        : Text(caption, maxLines: 1, style: const TextStyle(fontSize: 9, height: 1.0, color: Colors.white70));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: caption.isEmpty ? name : '$name $caption', // l10n-ignore: a name and symbols
        child: Material(
          color: const Color(0xFF2E3237),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: pinned ? const Color(0xFF30A050) : Colors.white24, width: pinned ? 1.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('echo-swatch-$slot'),
            onTap: () => _echoApply(slot),
            onLongPress: () => _echoTogglePin(slot, pinned),
            onSecondaryTap: () => _echoTogglePin(slot, pinned),
            child: SizedBox(
              width: 44,
              height: 36,
              child: Stack(children: [
                Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    icon,
                    const SizedBox(height: 2),
                    SizedBox(height: 10, child: Center(child: detail)),
                  ]),
                ),
                if (pinned)
                  const Positioned(top: 1, right: 1, child: Icon(Icons.push_pin, size: 9, color: Color(0xFF30A050))),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _slowChip() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('slow-chip'),
          selected: _slowDrafts,
          // The slow-symbol stands in for the word "Slow" (user decision 2026-12-02), in the
          // Draft chip's style: dimmed while the chip is off, no checkmark.
          label: Semantics(
            label: context.l10n.optSlow,
            child: Opacity(opacity: _slowDrafts ? 1.0 : 0.45, child: const SlowSymbol()),
          ),
          tooltip: helpTopicTooltip(context.l10n, HelpTopic.slow),
          showCheckmark: false,
          selectedColor: const Color(0xFF4A4F58),
          side: BorderSide(color: _slowDrafts ? Colors.white70 : Colors.white24),
          onSelected: (v) {
            setState(() => _slowDrafts = v);
            _showHelp(HelpTopic.slow);
          },
        ),
      );

  // The gradient extra's quick menu (long-press / right-click on its row-1 chip): the same
  // family as the palette swatch sheet — "Use primary color" wears the primary's swatch there
  // too. No reconfirm, unlike the palette's overwrite: an extra is a tool setting, re-editable in
  // one tap, and changing it never touches committed pixels. "Set as primary" is the reverse
  // direction (the tap edits the chip, it doesn't adopt it), so a gradient color can get back out.
  void _gradientSwatchMenu(int idx) {
    if (_playing) _pause();
    final color = _gradExtra[idx];
    showAppSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: AlphaSwatch(color: color, width: 28, height: 28, diagonal: true, borderRadius: 4),
            title: Text(ctx.l10n.gradColorN(idx + 2)),
            subtitle: Text(_hex(color)),
            dense: true,
          ),
          const Divider(height: 1),
          ListTile(
            leading: AlphaSwatch(color: _primary, width: 24, height: 24, borderRadius: 4),
            title: Text(ctx.l10n.colorUsePrimary),
            onTap: () {
              Navigator.pop(ctx);
              _setGradExtra(idx, _primary);
            },
          ),
          ListTile(
            leading: const Icon(Icons.colorize),
            title: Text(ctx.l10n.colorSetAsPrimary),
            onTap: () {
              Navigator.pop(ctx);
              _setPrimary(color);
            },
          ),
          ListTile(
            leading: const Icon(Icons.edit),
            title: Text(ctx.l10n.colorEdit),
            onTap: () {
              Navigator.pop(ctx);
              _pickColor(initial: color, onPick: (c) => _setGradExtra(idx, c));
            },
          ),
        ]),
      ),
    );
  }

  // Appends the primary color to the palette and scrolls the strip to its end, where the new
  // swatch lands, so the user sees it arrive.
  void _addCurrentColor() {
    _act('AddPaletteColor(${_hex(_primary)})');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_paletteStripCtrl.hasClients) return;
      final pos = _paletteStripCtrl.position;
      if (pos.maxScrollExtent <= pos.pixels) return;
      _paletteStripCtrl.animateTo(pos.maxScrollExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }

  // Long-pressing the primary swatch, or the empty swatch area, surfaces the single "Add current
  // color" option (the same action as the pinned Add button, which is off for a color already
  // in the palette; here a duplicate is allowed).
  void _addColorMenu() {
    if (_playing) _pause();
    showAppSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.add_circle_outline),
            title: Text(ctx.l10n.paletteAddCurrent),
            onTap: () {
              Navigator.pop(ctx);
              _addCurrentColor();
            },
          ),
        ]),
      ),
    );
  }

  // The palette page owns palette-level management (switch/new/rename/duplicate/reorder/
  // import/export/clear/delete + presets); the row-2 strip keeps color-level editing.
  // ---- patterns (ADR 0025) ----

  // The row-1 swatch: the tile in force, repeated at 2 px per cell in the two preview colors
  // (never the primary: it could match the toolbar); dimmed with a slash while Off (a generic
  // checker glyph if no tile was ever picked). A tap on the tile opens the page; while On, a tap
  // on the green chip area around the tile turns the pattern Off in one tap (user decision
  // 2026-09-06); long-press / right-click anywhere toggles Off ↔ the last tile without opening
  // the page. The Gradient's variant shows its dither family at the 50 % level and toggles Off ↔
  // the last family.
  // ---- Symmetry / mirror drawing (ADR 0026, ADR 0054) -----------------------------------------
  // One global mode across the mirroring tools, set only in the Mirror tool: its row-1 holds the
  // four modes, Recenter, the axis readout, the eye chip (ADR 0089: whether the drawing tools
  // show the axis line) and the Slow chip, and its canvas drag moves the axis.
  // The mode is remembered, the axis is not (ADR 0068). (Until ADR 0054 every mirroring tool carried a Mirror chip.)

  /// Row-1 of the Mirror tool.
  List<Widget> _mirrorToolRow() {
    final l10n = context.l10n;
    final centered = _symAx == null && _symAy == null;
    String fmt(int a) => fmtFixed(a / 2, a.isOdd ? 1 : 0);
    final readout = [
      if (_symH) 'x ${fmt(_symHAxis!)}', // l10n-ignore: a coordinate, the same in every language
      if (_symV) 'y ${fmt(_symVAxis!)}', // l10n-ignore: a coordinate, the same in every language
    ].join('  ');
    return [
      // The four modes in engine order: 0 off, 1 horizontal, 2 vertical, 3 both.
      KeyedSubtree(
        key: const ValueKey('mirror-mode'),
        child: _toggle([l10n.optOff, l10n.mirrorSegH, l10n.mirrorSegV, l10n.mirrorModeBoth], _symMode,
            help: const [HelpTopic.mirrorOff, HelpTopic.mirrorH, HelpTopic.mirrorV, HelpTopic.mirrorBoth],
            _setSymmetry),
      ),
      KeyedSubtree(
        key: const ValueKey('mirror-recenter'),
        child: _miniBtn(l10n.mirrorRecenter, _symOn && !centered ? _recenterAxis : null),
      ),
      // The axis position; a tap types it, like every number in this row (and like a tap on
      // the handle on the canvas).
      if (_symOn)
        InkWell(
          key: const ValueKey('mirror-axis-readout-tap'),
          borderRadius: BorderRadius.circular(4),
          onTap: _editAxisValue,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 52, minHeight: 30),
            child: Center(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  readout,
                  key: const ValueKey('mirror-axis-readout'),
                  style: const TextStyle(
                      fontSize: 12,
                      color: Colors.white70,
                      decoration: TextDecoration.underline,
                      decorationColor: Colors.white24),
                ),
              ),
            ),
          ),
        ),
      // The eye (ADR 0089): on = the drawing tools show the axis line, off = they mirror with
      // no line over the artwork. Symbol-only, in the Slow chip's style.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: FilterChip(
          key: const ValueKey('mirror-line-chip'),
          selected: _symLine,
          label: Semantics(
            label: l10n.optMirrorLine,
            child: Opacity(
              opacity: _symLine ? 1.0 : 0.45,
              child: Icon(_symLine ? Icons.visibility : Icons.visibility_off, size: 20, color: Colors.white),
            ),
          ),
          tooltip: helpTopicTooltip(l10n, HelpTopic.mirrorLine),
          showCheckmark: false,
          selectedColor: const Color(0xFF4A4F58),
          side: BorderSide(color: _symLine ? Colors.white70 : Colors.white24),
          onSelected: (v) {
            setState(() => _symLine = v);
            _showHelp(HelpTopic.mirrorLine);
          },
        ),
      ),
      _slowChip(), // gears the axis drag (ADR 0020); at the END of row-1 like everywhere
    ];
  }

  /// Off → H → V → Both → Off, from the keyboard (J). Only while the Mirror tool is on row-3
  /// (ADR 0054): with the tool hidden the key does nothing, so mirroring can never be on with
  /// no tile to show it. A toast names the new mode unless the Mirror tool's own row shows it.
  void _cycleSymmetry({bool fromKey = false}) {
    if (!_mirrorToolShown) return;
    _setSymmetry((_symMode + 1) % 4);
    if (fromKey && !_isMirrorTool) {
      _toast(_symOn ? _symLabel : context.l10n.mirrorOffToast);
    }
  }

  /// Set the mode (and optionally the axes), send the one verb, and refresh the overlay, the
  /// ghost cursor, and any pending figure preview (its mirror renders live, like AA).
  void _setSymmetry(int mode, {int? ax, int? ay, bool keepAxes = true}) {
    setState(() {
      _symMode = mode;
      if (!keepAxes || ax != null) _symAx = ax;
      if (!keepAxes || ay != null) _symAy = ay;
      if (!_symOn) _axisDrag = null;
    });
    _send(_symDsl);
    _redraw(full: false, refetchSelection: false);
  }

  // ---- Wrap (ADR 0057) -----------------------------------------------------------------------
  // One global mode across every tool that writes past an edge of the canvas, set only in the
  // Wrap tool. Remembered (ADR 0068). (Until ADR 0057 it was a chip on the Move tool, Move only.)

  /// Row-1 of the Wrap tool: the four modes in engine order (0 off, 1 H, 2 V, 3 both).
  Widget _wrapToolRow() {
    final l10n = context.l10n;
    return KeyedSubtree(
      key: const ValueKey('wrap-mode'),
      child: _toggle([l10n.optOff, l10n.mirrorSegH, l10n.mirrorSegV, l10n.mirrorModeBoth], _wrapMode,
          help: const [HelpTopic.wrapOff, HelpTopic.wrapH, HelpTopic.wrapV, HelpTopic.wrapBoth],
          _setWrapMode),
    );
  }

  /// Off → H → V → Both → Off, from the keyboard. Only while the Wrap tool is on row-3, so
  /// Wrap can never be on with no tile to show it. A toast names the new mode unless the Wrap
  /// tool's own row shows it.
  void _cycleWrap({bool fromKey = false}) {
    if (!_wrapToolShown) return;
    _setWrapMode((_wrapMode + 1) % 4);
    if (fromKey && !_isWrapTool) {
      _toast(_wrapOn ? _wrapLabel : context.l10n.wrapOffToast);
    }
  }

  /// Set the mode, send the one verb, and refresh any open draft's preview (a Move, paste,
  /// Rotate, Resize or Text draft folds live, like the commit will).
  void _setWrapMode(int mode) {
    setState(() => _wrapMode = mode);
    _send(_wrapDsl);
    _redraw(full: false, refetchSelection: false);
  }

  // ---- Onion skin (ADR 0087) -------------------------------------------------------------------
  // One view setting across every tool, set only in the Onion tool: on or off, and how the
  // neighbor frames are ghosted. Nothing here is a verb: the engine takes the settings through
  // engine.setOnion and the display fetch asks for the ghosts, so no Journal ever holds a line
  // of it. How it draws is remembered (ADR 0068); on/off is not (user decision 2026-12-05).

  /// Row-1 of the Onion tool: Off / On, how many frames before and after, the opacity, the
  /// Frame / Layer scope, Behind / In front, the Tint chip, and the Peek button.
  void _onionToolRow(List<Widget> children) {
    final l10n = context.l10n;
    children.add(KeyedSubtree(
      key: const ValueKey('onion-on'),
      child: _toggle([l10n.optOff, l10n.optOn], _onion ? 1 : 0, (i) => _setOnion(i == 1)),
    ));
    _textStepper(children, l10n.optEchoBefore, _onionPrev, 0, kOnionMax, (v) => _setOnionRange(prev: v),
        keyPrefix: 'onion-prev');
    _textStepper(children, l10n.optEchoAfter, _onionNext, 0, kOnionMax, (v) => _setOnionRange(next: v),
        keyPrefix: 'onion-next');
    _labeledSlider(children, help: HelpTopic.onionOpacity, l10n.layerOpacity, _onionOpacity.toDouble(), 5, 100, (v) {
      setState(() => _onionOpacity = v.round());
      _pushOnion();
    });
    children.add(KeyedSubtree(
      key: const ValueKey('onion-scope'),
      child: _toggle([l10n.optFrame, l10n.optLayer], _onionLayer ? 1 : 0,
          help: const [HelpTopic.onionFrame, HelpTopic.onionLayer], (i) {
        setState(() => _onionLayer = i == 1);
        _pushOnion();
      }),
    ));
    children.add(KeyedSubtree(
      key: const ValueKey('onion-placement'),
      child: _toggle([l10n.optOnionBehind, l10n.optOnionFront], _onionFront ? 1 : 0,
          help: const [HelpTopic.onionBehind, HelpTopic.onionFront], (i) {
        setState(() => _onionFront = i == 1);
        _pushOnion();
      }),
    ));
    children.add(Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: FilterChip(
        key: const ValueKey('onion-tint-chip'),
        selected: _onionTint,
        label: Text(l10n.optOnionTint),
        tooltip: helpTopicTooltip(l10n, HelpTopic.onionTint),
        selectedColor: const Color(0xFF30A050),
        onSelected: (v) {
          setState(() => _onionTint = v);
          _pushOnion();
          _showHelp(HelpTopic.onionTint);
        },
      ),
    ));
    // Peek: a hold, not a tap. A raw pointer listener, so the press shows at once (a tap
    // recognizer inside this scrolling row would wait to see whether the finger scrolls) and
    // no long-press tooltip fights the hold. With no other frame playing there is nothing to
    // look back at: dimmed, and no tip (disabled controls get none).
    final canPeek = engine.shownFrameCount > 1;
    children.add(Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Semantics(
        button: true,
        enabled: canPeek,
        label: l10n.optOnionPeek,
        child: Listener(
          onPointerDown: canPeek ? (_) => _setOnionPeek(true) : null,
          onPointerUp: (_) => _setOnionPeek(false),
          onPointerCancel: (_) => _setOnionPeek(false),
          child: Opacity(
            opacity: canPeek ? 1 : 0.38,
            child: Container(
              key: const ValueKey('onion-peek'),
              height: 30,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: _onionPeek ? const Color(0xFF4A4F58) : const Color(0xFF2E3237),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: _onionPeek ? Colors.white70 : Colors.white24),
              ),
              child: ExcludeSemantics(child: Text(l10n.optOnionPeek, style: const TextStyle(fontSize: 11))),
            ),
          ),
        ),
      ),
    ));
  }

  /// Onion skin on or off: from the tool's row, and from the keyboard (N) with any tool
  /// selected, the tile hidden or not.
  void _setOnion(bool on) {
    if (on == _onion) return;
    setState(() => _onion = on);
    _redraw(full: false, refetchSelection: false);
  }

  /// How many frames are ghosted on each side. Never none on both: taking the last side to 0
  /// gives the other side one frame, so "on" always shows something.
  void _setOnionRange({int? prev, int? next}) {
    setState(() {
      if (prev != null) _onionPrev = prev.clamp(0, kOnionMax);
      if (next != null) _onionNext = next.clamp(0, kOnionMax);
      if (_onionPrev == 0 && _onionNext == 0) {
        if (prev != null) {
          _onionNext = 1;
        } else {
          _onionPrev = 1;
        }
      }
    });
    _pushOnion();
    _showHelp(prev != null ? HelpTopic.onionBefore : HelpTopic.onionAfter);
  }

  /// Hand the engine how onion skin draws, and redraw if it is showing.
  void _pushOnion() {
    if (!_engineReady) return;
    engine.setOnion(
      prev: _onionPrev,
      next: _onionNext,
      opacity: (_onionOpacity * 255 / 100).round(),
      tint: _onionTint,
      layerOnly: _onionLayer,
      front: _onionFront,
    );
    if (_onion) _redraw(full: false, refetchSelection: false);
  }

  /// The Peek button, pressed or let go.
  void _setOnionPeek(bool held) {
    if (held == _onionPeek || !mounted) return;
    setState(() => _onionPeek = held);
    if (held) _showHelp(HelpTopic.onionPeek);
    _redraw(full: false, refetchSelection: false);
  }

  void _recenterAxis() {
    setState(() {
      _symAx = null;
      _symAy = null;
    });
    _send(_symDsl);
    _redraw(full: false, refetchSelection: false);
  }

  /// Tap-to-type on the axis handle: the axis position in canvas pixels (`15.5` = between
  /// columns 15 and 16, `15` = through column 15), one field per active direction.
  Future<void> _editAxisValue() async {
    if (!_symOn) return;
    String fmt(int a) => fmtFixed(a / 2, a.isOdd ? 1 : 0);
    final hCtrl = TextEditingController(text: _symH ? fmt(_symHAxis!) : '');
    final vCtrl = TextEditingController(text: _symV ? fmt(_symVAxis!) : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.mirrorAxisTitle),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_symH)
            TextField(
              controller: hCtrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: ctx.l10n.mirrorAxisX(engine.width - 1)),
            ),
          if (_symV)
            TextField(
              controller: vCtrl,
              autofocus: !_symH,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: ctx.l10n.mirrorAxisY(engine.height - 1)),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonOk)),
        ],
      ),
    );
    if (ok != true) return;
    int? parse(String s, int extent) {
      // A decimal comma too: the labels say ",5" in languages that write one, and their
      // decimal keyboards may offer no point.
      final v = double.tryParse(s.trim().replaceAll(',', '.'));
      if (v == null || !v.isFinite) return null;
      return (v * 2).round().clamp(0, 2 * (extent - 1));
    }
    final ax = _symH ? parse(hCtrl.text, engine.width) : _symAx;
    final ay = _symV ? parse(vCtrl.text, engine.height) : _symAy;
    setState(() {
      if (_symH && ax != null) _symAx = ax;
      if (_symV && ay != null) _symAy = ay;
    });
    _send(_symDsl);
    _redraw(full: false, refetchSelection: false);
  }

  Widget _patternSwatch() {
    final gradient = _tool == 'Gradient';
    final on = gradient ? !_gradDither.isOff : _patternActive;
    // The Gradient's swatch previews the dither family in force (the last one while Off) at its
    // 50 % density; the gated tools' swatch shows the tile itself.
    final dither = _gradDither.isOff ? _gradDitherLast : _gradDither;
    final tile = _pattern ?? bayerTile(2, 2);
    final l10n = context.l10n;
    final label = gradient ? l10n.optDither : l10n.optPattern;
    final name = gradient
        ? (on ? _gradDither.name : l10n.optOff)
        : (on ? (patternName(_pattern!) ?? l10n.patternCustom) : l10n.optOff);
    // The swatch reads like the row's other toggles (user decision 2026-09-04): while On it
    // sits in the same green chip the active FilterChips wear, with a check to its right;
    // while Off it is a plain dark chip holding the dimmed, slashed tile.
    // Two tap zones while On: the tile opens the page, the green area around it (the chip's
    // padding and the check) is a one-tap Off. The inner detector only claims taps, so a
    // long-press or right-click on the tile still reaches the outer one.
    final tileBox = GestureDetector(
      onTap: _openPatternsPage,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          border: Border.all(color: on ? Colors.white : Colors.white38),
          borderRadius: BorderRadius.circular(4),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.expand, children: [
          Opacity(
            opacity: on ? 1 : 0.35,
            child: CustomPaint(
                painter: gradient
                    ? DitherTilePainter(kind: dither, onColor: _patternOnColor, offColor: _patternOffColor, scale: 2)
                    : PatternTilePainter(tile: tile, onColor: _patternOnColor, offColor: _patternOffColor, scale: 2)),
          ),
          if (!on) const CustomPaint(painter: _SlashPainter()),
        ]),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: on ? l10n.patternSwatchTipOn(label, name) : l10n.patternSwatchTip(label, name),
        child: GestureDetector(
          onTap: on ? _togglePattern : _openPatternsPage,
          onLongPress: _togglePattern,
          onSecondaryTap: _togglePattern,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: on ? const Color(0xFF30A050) : const Color(0xFF2E3237),
              border: Border.all(color: on ? const Color(0xFF30A050) : Colors.white24),
              borderRadius: BorderRadius.circular(8),
            ),
            // When on, the same check mark the option chips show, in the same place (before the
            // content).
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (on) ...[
                const Icon(Icons.check, size: 18, color: Colors.white),
                const SizedBox(width: 4),
              ],
              tileBox,
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _openPatternsPage() async {
    if (_playing) _pause();
    if (_tool == 'Gradient') {
      final k = await Navigator.of(context).push<DitherKind>(MaterialPageRoute(
        builder: (_) => PatternsPage.gradient(
          dither: _gradDither,
          onColor: _patternOnColor,
          offColor: _patternOffColor,
          pickColor: _pickColorValue,
          onDisplayColorsChanged: _setPatternDisplayColors,
        ),
      ));
      if (!mounted || k == null) return;
      _setGradDither(k);
      return;
    }
    final tool = _tool;
    final pick = await Navigator.of(context).push<PatternPick>(MaterialPageRoute(
      builder: (ctx) => PatternsPage(
        toolName: toolName(ctx.l10n, tool),
        current: _pattern,
        on: _patternOn[tool] ?? false,
        recents: List.of(_patternRecents),
        onColor: _patternOnColor,
        offColor: _patternOffColor,
        pickColor: _pickColorValue,
        onDisplayColorsChanged: _setPatternDisplayColors,
      ),
    ));
    if (!mounted || pick == null || _tool != tool) return;
    switch (pick) {
      case PatternOff():
        setState(() => _patternOn[tool] = false);
      case PatternChosen(:final tile):
        setState(() {
          _pattern = tile;
          _patternOn[tool] = true;
          final next = pushRecentPattern(_patternRecents, tile);
          _patternRecents
            ..clear()
            ..addAll(next);
        });
    }
    _send(_patternDsl);
    if (_text != null) _redraw(full: false, refetchSelection: false); // an open Text Draft previews through it
    _persistPattern();
  }

  // The Patterns page's preview colors: applied to the row-1 swatch at once and persisted.
  void _setPatternDisplayColors(Color on, Color off) {
    setState(() {
      _patternOnColor = on;
      _patternOffColor = off;
    });
    _persistPattern();
  }

  // Long-press / right-click on the swatch: Off ↔ the last pattern (or dither size) without the
  // page. A no-op with a hint until a pattern was picked at least once.
  void _togglePattern() {
    if (_tool == 'Gradient') {
      _setGradDither(_gradDither.isOff ? _gradDitherLast : DitherKind.off);
      return;
    }
    if (_pattern == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.patternPickFirst), duration: const Duration(seconds: 2)));
      return;
    }
    setState(() => _patternOn[_tool] = !(_patternOn[_tool] ?? false));
    _send(_patternDsl);
    if (_text != null) _redraw(full: false, refetchSelection: false); // an open Text Draft previews through it
    _persistPattern();
  }

  void _setGradDither(DitherKind k) {
    setState(() {
      _gradDither = k;
      if (!k.isOff) _gradDitherLast = k;
    });
    _send('SetGradientDither(${_gradDither.dsl})');
    if (_hasShapeDraft) _redraw(); // the pending gradient preview reflects it live
    _persistPattern();
  }

  Future<void> _openPalettePage() async {
    if (_playing) _pause();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PalettePage(
        host: EnginePaletteHost(engine,
            onMutated: () => _autosave?.markActivity(),
            // [G-19] The page warns that extraction reads the committed document, not the
            // Draft preview on screen. Pushing this page is not a context change (ADR 0011),
            // so the Draft deliberately survives the trip.
            pendingDraft: () => _hasAnyDraft,
            onSetPrimary: _setPrimary, // the Artwork colors page's "Set as primary color"
            onDsl: (dsl) => _journal?.record(dsl)), // palette DSL reaches the Journal [replay]
      ),
    ));
    if (!mounted) return;
    _refreshState();
    _redraw();
  }

  /// [vertical] is the strip orientation AT OPEN; the builder re-reads it from MediaQuery on
  /// every rebuild so rotating the device while the sheet is up remaps the arrows instead of
  /// leaving them pointing the way the strip used to run [G-49].
  /// [inSheet] = opened from the Swatches sheet (ADR 0090), which always runs sideways in
  /// [_swatchSheetLanes] lanes, whatever the orientation.
  void _paletteSwatchMenu(int i, Color c, {required bool vertical, bool inSheet = false}) {
    if (_playing) _pause();
    // The sheet follows the swatch as it moves so you can nudge it several steps without
    // reopening; the four arrows are remapped per orientation (paletteMoveTargets) so they always
    // point the way the swatch visually travels — the strip transposes in landscape.
    int cur = i;
    showAppSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final n = _palette.length;
        final color = (cur >= 0 && cur < n) ? _palette[cur] : c;
        final name = (cur >= 0 && cur < _paletteNames.length) ? _paletteNames[cur] : null;
        final live = editorUsesLandscape(MediaQuery.sizeOf(ctx));
        final t = inSheet
            ? paletteMoveTargets(cur, n, vertical: false, lanes: _swatchSheetLanes)
            : paletteMoveTargets(cur, n, vertical: live);
        void move(int? partner) {
          if (partner == null) return;
          _act('SwapPaletteColors($cur, $partner)');
          setS(() => cur = partner); // follow the swatch to its new slot
        }

        // Compact arrow: the header packs [left | up/down | right] into one ListTile-high cluster.
        Widget arrow(IconData icon, String tip, int? partner) => IconButton(
              iconSize: 20,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 34, height: 26),
              tooltip: tip,
              onPressed: partner == null ? null : () => move(partner),
              icon: Icon(icon),
            );

        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Sheet header: identity on the left, the move cluster on the right — one shared band.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(children: [
                AlphaSwatch(color: color, width: 28, height: 28, borderRadius: 4),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ctx.l10n.paletteColorOf(cur + 1, n)),
                      // The name lives on its own line under the number — beside it the
                      // space was too tight for anything readable. Names run up to 64
                      // characters, so allow two lines before the ellipsis.
                      Row(children: [
                        if (name != null)
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 13, color: Color(0xFFFFD54F)),
                            ),
                          ),
                        IconButton(
                          iconSize: 15,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                          tooltip: name == null ? ctx.l10n.paletteNameThis : ctx.l10n.paletteEditName,
                          onPressed: () async {
                            final renamed = await _editColorName(cur, name);
                            if (renamed) setS(() {});
                          },
                          icon: const Icon(Icons.edit, size: 15, color: Colors.white54),
                        ),
                      ]),
                    ],
                  ),
                ),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  arrow(Icons.arrow_back, ctx.l10n.moveLeft, t.left),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    arrow(Icons.arrow_upward, ctx.l10n.moveUp, t.up),
                    arrow(Icons.arrow_downward, ctx.l10n.moveDown, t.down),
                  ]),
                  arrow(Icons.arrow_forward, ctx.l10n.moveRight, t.right),
                ]),
              ]),
            ),
            const Divider(height: 1),
            ListTile(leading: const Icon(Icons.edit), title: Text(ctx.l10n.colorEdit), onTap: () {
              Navigator.pop(ctx);
              _pickColor(initial: color, onPick: (nc) => _act('EditPaletteColor($cur, ${_hex(nc)})'));
            }),
            ListTile(
              leading: const Icon(Icons.find_replace),
              title: Text(ctx.l10n.paletteReplaceInArtwork),
              subtitle: Text(ctx.l10n.paletteReplaceInArtworkBody),
              onTap: () {
                Navigator.pop(ctx);
                _replaceColorDialog(color);
              },
            ),
            ListTile(
              leading: AlphaSwatch(color: _primary, width: 24, height: 24, borderRadius: 4),
              title: Text(ctx.l10n.paletteOverwrite),
              onTap: () async {
                final l10n = ctx.l10n;
                Navigator.pop(ctx);
                // Palette state lives OUTSIDE the engine's undo history, so overwriting is
                // irreversible — reconfirm (same rule as the palette page's destructive ops).
                if (await _confirmPaletteAction(
                    l10n.paletteOverwriteTitle, l10n.paletteOverwriteBody, l10n.paletteOverwriteAction)) {
                  _act('EditPaletteColor($cur, ${_hex(_primary)})');
                }
              },
            ),
            ListTile(leading: const Icon(Icons.copy), title: Text(ctx.l10n.commonDuplicate), onTap: () { Navigator.pop(ctx); _act('DuplicatePaletteColor($cur)'); }),
            ListTile(
              leading: const Icon(Icons.delete),
              title: Text(ctx.l10n.commonRemove),
              onTap: () async {
                final l10n = ctx.l10n;
                Navigator.pop(ctx);
                if (await _confirmPaletteAction(
                    l10n.paletteRemoveTitle, l10n.paletteRemoveBody, l10n.commonRemove)) {
                  _act('RemovePaletteColor($cur)');
                }
              },
            ),
          ]),
        );
      }),
    );
  }

  /// Replace color (2026-09-04 rider of the Symmetry release): recolor every pixel within a
  /// tolerance of [from] to the primary, over the layer, the frame, or all frames. One undo
  /// step, Repeat-able, clipped by the selection; locked and hidden layers are skipped by the
  /// engine. Transparent is allowed on both sides (a transparent primary erases the color).
  Future<void> _replaceColorDialog(Color from) async {
    if (_playing) _pause();
    var tolerance = 0;
    var scope = 'layer';
    final to = _primary;
    final same = from.toARGB32() == to.toARGB32();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        return AlertDialog(
          title: Text(ctx.l10n.replaceColorTitle),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              AlphaSwatch(color: from, width: 32, height: 32, borderRadius: 4),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Icon(Icons.arrow_forward)),
              AlphaSwatch(color: to, width: 32, height: 32, borderRadius: 4),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                      same ? ctx.l10n.replaceColorSame : ctx.l10n.replaceColorFromTo(_hex(from), _hex(to)),
                      style: const TextStyle(fontSize: 12))),
            ]),
            const SizedBox(height: 12),
            Text(ctx.l10n.replaceColorTolerance(tolerance), style: const TextStyle(fontSize: 12)),
            Slider(
              value: tolerance.toDouble(),
              min: 0,
              max: 255,
              onChanged: (v) => setS(() => tolerance = v.round()),
            ),
            Text(ctx.l10n.replaceColorToleranceHelp,
                style: const TextStyle(fontSize: 11, color: Colors.white60)),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'layer', label: Text(ctx.l10n.optLayer)),
                ButtonSegment(value: 'frame', label: Text(ctx.l10n.optFrame)),
                ButtonSegment(value: 'all', label: Text(ctx.l10n.optAllFrames)),
              ],
              selected: {scope},
              onSelectionChanged: (s) => setS(() => scope = s.first),
              showSelectedIcon: false,
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
            FilledButton(onPressed: same ? null : () => Navigator.pop(ctx, true), child: Text(ctx.l10n.optReplace)),
          ],
        );
      }),
    );
    if (go != true || same) return;
    _act('ReplaceColor(${_hex(from)},${_hex(to)},$scope,$tolerance)');
  }

  /// Reconfirm an irreversible palette operation (palette edits sit outside undo).
  Future<bool> _confirmPaletteAction(String title, String message, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return ok == true && mounted;
  }

  /// Edit the optional display name of palette entry [i]; saving an empty field clears the name.
  /// Returns true when a change was sent to the engine (so the sheet can refresh its header).
  Future<bool> _editColorName(int i, String? current) async {
    final ctrl = TextEditingController(text: current ?? '');
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(current == null ? ctx.l10n.paletteNameThis : ctx.l10n.paletteEditColorName),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 64,
          decoration: InputDecoration(
              labelText: ctx.l10n.commonNameLabel, helperText: ctx.l10n.paletteNameHelper),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(ctx.l10n.commonSave)),
        ],
      ),
    );
    if (raw == null || !mounted) return false; // canceled
    // Same DSL/JSON-safety scrub as palette names; an empty fallback keeps "" = clear.
    final name = sanitizePaletteName(raw, fallback: '');
    _act('NamePaletteColor($i, $name)');
    return true;
  }

  // The static visual of a tool tile (icon + label, highlighted when selected/hovered).
}

/// The diagonal slash over a swatch whose pattern (or dither) is Off.
class _SlashPainter extends CustomPainter {
  const _SlashPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white60
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(4, size.height - 4), Offset(size.width - 4, 4), p);
  }

  @override
  bool shouldRepaint(_SlashPainter old) => false;
}

/// The draft-symbol: a one-color line drawing of the canvas's commit/cancel pill (`_commitPill`),
/// shown on the Draft chip in place of the word.
class _DraftSymbol extends StatelessWidget {
  const _DraftSymbol({this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget glyph(IconData icon) =>
        SizedBox(width: 13, height: 13, child: Icon(icon, size: 12, color: color));
    return Container(
      key: const ValueKey('draft-symbol'),
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        glyph(Icons.close),
        const SizedBox(width: 1.5),
        glyph(Icons.check),
      ]),
    );
  }
}

/// A button of the Gradient tool's color-count stepper: a tap is one step, a hold repeats it.
class _GradStepButton extends StatefulWidget {
  const _GradStepButton({required this.label, required this.onStep});

  final String label;
  final VoidCallback? onStep;

  @override
  State<_GradStepButton> createState() => _GradStepButtonState();
}

class _GradStepButtonState extends State<_GradStepButton> {
  Timer? _repeat;

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void didUpdateWidget(covariant _GradStepButton old) {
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onLongPressStart: widget.onStep == null
            ? null
            : (_) {
                _stop();
                widget.onStep?.call();
                _repeat = Timer.periodic(const Duration(milliseconds: 90), (_) => widget.onStep?.call());
              },
        onLongPressEnd: (_) => _stop(),
        onLongPressCancel: _stop,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            backgroundColor: const Color(0xFF2E3237),
          ),
          onPressed: widget.onStep,
          child: Text(widget.label, style: const TextStyle(fontSize: 11)),
        ),
      ),
    );
  }
}
