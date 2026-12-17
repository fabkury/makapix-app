part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// Engine/DSL plumbing, document state sync, tool selection, cursor, color helpers,
// view transform (fit/pan/zoom), playback, and tool-order persistence.
extension _EditorEngine on _EditorPageState {

  ToolDef _toolDef(String dsl) => tools.firstWhere((t) => t.dsl == dsl, orElse: () => tools.first);

  Future<void> _loadToolOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey);
      final threeRow = prefs.getBool(_prefs3RowKey); // null = never chosen → 2-row default
      final clubBadge = prefs.getBool(_prefsClubBadgeKey) ?? true;
      final paletteRowHidden = prefs.getBool(_prefsPaletteRowHiddenKey) ?? false;
      final pinned3 = prefs.getString(_prefsPinnedThirdKey);
      var hiddenSaved = prefs.getStringList(_prefsHiddenKey);
      // Hide-on-arrival tools (ADR 0047): a tool that ships hidden joins an already-saved
      // hidden set once; a never-saved set gets it through the default.
      final arriving = toolsArrivingHidden(prefs.getStringList(_prefsHiddenArrivedKey));
      if (arriving.isNotEmpty) {
        if (hiddenSaved != null) {
          hiddenSaved = {...hiddenSaved, ...arriving}.toList();
          await prefs.setStringList(_prefsHiddenKey, hiddenSaved);
        }
        await prefs.setStringList(_prefsHiddenArrivedKey, kHiddenOnArrivalTools.toList());
      }
      final aa = prefs.getBool(_kAaPref) ?? false;
      final pixelTap = prefs.getBool(_kPixelTapPref) ?? false;
      final pickReturn = prefs.getBool(_kPickReturnPref) ?? true;
      final gradSaved = prefs.getStringList(_kGradExtraPref);
      final gradCount = prefs.getInt(_kGradCountPref);
      final patSaved = prefs.getString(_kPatternPref);
      final patOnSaved = prefs.getStringList(_kPatternOnPref);
      final gradDither = prefs.getString(_kGradDitherPrefV2) ?? prefs.getInt(_kGradDitherPref)?.toString();
      final patRecents = prefs.getStringList(_kPatternRecentsPref);
      final patColors = prefs.getStringList(_kPatternColorsPref);
      final framesColumns = prefs.getInt(_kFramesColumnsPref);
      final framesPreview = prefs.getBool(_kFramesPreviewPref) ?? false;
      final layersRoomy = prefs.getBool(_kLayersRoomyRowsPref);
      final all = tools.map((t) => t.dsl).toList();
      List<String>? reconciled;
      if (saved != null) {
        // keep saved order, drop unknown tools, append any new tools at the end
        reconciled = <String>[for (final d in saved) if (all.contains(d)) d];
        for (final d in all) {
          if (!reconciled.contains(d)) reconciled.add(d);
        }
      }
      if (mounted) {
        setState(() {
          if (reconciled != null) _toolOrder = reconciled;
          if (framesColumns != null) _framesColumns = framesColumns.clamp(kFramesMinColumns, kFramesMaxColumns);
          _framesPreviewOpen = framesPreview;
          if (layersRoomy != null) _layersRoomyRows = layersRoomy;
          _threeRowPref = threeRow;
          _clubBadge = clubBadge;
          _paletteRowHidden = paletteRowHidden;
          _pickReturn = pickReturn;
          // validate against the catalog — a stale/removed dsl in old prefs falls back to the default
          if (pinned3 != null && tools.any((t) => t.dsl == pinned3)) _pinnedThirdTool = pinned3;
          // Unknown dsl dropped, an all-hidden set discarded (the one-visible floor), new tools
          // visible by construction.
          _hiddenTools = reconcileHiddenTools(hiddenSaved, all);
          _pixelTap = pixelTap;
          if (aa != _aa) {
            _aa = aa;
            // The prefs read is async and can land after engine boot already pushed the
            // default — re-send so the engine agrees with the restored chip state.
            _send('SetAA($_aa)');
          }
          // The gradient roster: slot by slot over the defaults (a shorter or longer stored
          // list, or an unparseable entry, leaves that slot's default), then the count
          // clamped to the roster. Same re-send rule as AA if the Gradient tool is already up.
          var gradChanged = false;
          if (gradSaved != null) {
            for (var i = 0; i < gradSaved.length && i < _gradExtra.length; i++) {
              final c = _tryParseHex(gradSaved[i]);
              if (c != null && c != _gradExtra[i]) {
                _gradExtra[i] = c;
                gradChanged = true;
              }
            }
          }
          if (gradCount != null) {
            final n = gradCount.clamp(2, _gradMax);
            if (n != _gradCount) {
              _gradCount = n;
              gradChanged = true;
            }
          }
          if (gradChanged && _tool == 'Gradient') _sendGradientStops();
          // Patterns (ADR 0025): fail-soft — a malformed tile reads as "none", an unknown tool
          // name in the On list is dropped, a bad dither size is Off. Re-send like AA if the
          // current tool is affected, since engine boot already pushed the defaults.
          final pat = patSaved == null ? null : PatternTile.parse(patSaved);
          // Held at the smallest repeating size: an older build's catalog listed some Bayer
          // tiles at 2×2, 4×4, and 8×8, and one pattern must be one tile (and one recent).
          if (pat != null) _pattern = pat.canonical;
          if (patOnSaved != null) {
            for (final t in patOnSaved) {
              if (_kPatternTools.contains(t)) _patternOn[t] = true;
            }
          }
          if (patRecents != null) {
            _patternRecents
              ..clear()
              ..addAll(canonicalRecents([for (final s in patRecents) ?PatternTile.parse(s)]));
          }
          if (patColors != null && patColors.length == 2) {
            _patternOnColor = _tryParseHex(patColors[0]) ?? _patternOnColor;
            _patternOffColor = _tryParseHex(patColors[1]) ?? _patternOffColor;
          }
          final dither = gradDither == null ? null : DitherKind.parse(gradDither);
          if (dither != null) {
            _gradDither = dither;
            if (!dither.isOff) _gradDitherLast = dither;
          }
          if (_patternActive) _send(_patternDsl);
          if (!_gradDither.isOff) _send('SetGradientDither(${_gradDither.dsl})');
        });
        // Last: the remembered tool and tool options (ADR 0068). After the toolbar state above,
        // which its hidden-tools rule reads.
        _restoreToolSettings(prefs);
      }
    } catch (_) {/* prefs unavailable → keep defaults */}
  }

  Future<void> _persistOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, _toolOrder);
    } catch (_) {}
  }

  Future<void> _persistClubBadge() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsClubBadgeKey, _clubBadge);
    } catch (_) {}
  }

  Future<void> _persistPaletteRowHidden() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsPaletteRowHiddenKey, _paletteRowHidden);
    } catch (_) {}
  }

  Future<void> _persistThreeRowToolbar() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefs3RowKey, _threeRowToolbar);
    } catch (_) {}
  }

  Future<void> _persistPinnedThirdTool() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsPinnedThirdKey, _pinnedThirdTool);
    } catch (_) {}
  }

  Future<void> _persistHiddenTools() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsHiddenKey, _hiddenTools.toList());
    } catch (_) {}
  }

  Future<void> _persistGradient() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kGradExtraPref, [for (final c in _gradExtra) _hex(c)]);
      await prefs.setInt(_kGradCountPref, _gradCount);
    } catch (_) {}
  }

  Future<void> _persistPickReturn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPickReturnPref, _pickReturn);
    } catch (_) {}
  }

  /// The Color picker's Return chip: a finished pick goes back to the last paint tool. Not
  /// while the hold-S spring owns the tool (it restores its own previous tool on release), and
  /// only from the picker itself.
  void _returnFromPick() {
    if (!_pickReturn || _tool != 'Eyedropper' || _holdPickPrevTool != null) return;
    _selectTool(_lastPaintTool);
  }

  Future<void> _persistAa() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kAaPref, _aa);
    } catch (_) {}
  }

  Future<void> _persistPixelTap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPixelTapPref, _pixelTap);
    } catch (_) {}
  }

  Future<void> _persistPattern() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pat = _pattern;
      if (pat == null) {
        await prefs.remove(_kPatternPref);
      } else {
        await prefs.setString(_kPatternPref, pat.pref);
      }
      await prefs.setStringList(_kPatternOnPref, [for (final e in _patternOn.entries) if (e.value) e.key]);
      await prefs.setString(_kGradDitherPrefV2, _gradDither.dsl);
      await prefs.setStringList(_kPatternRecentsPref, [for (final t in _patternRecents) t.pref]);
      await prefs.setStringList(_kPatternColorsPref, [_hex(_patternOnColor), _hex(_patternOffColor)]);
    } catch (_) {}
  }

  // The row-3 grid's order in *visible* space: the user-hidden tools (ADR 0018) are filtered out,
  // and in 3-row mode so is the configured pinned tool (pinned beside Undo/Redo instead). Both stay
  // in _toolOrder. All drag/drop indexes (_dropIndex, `others`) live in this space.
  List<String> _visibleOrder(List<String> order) =>
      visibleToolOrder(order, _hiddenTools, pinned: _threeRowToolbar ? _pinnedThirdTool : null);

  // The tools the grid excludes right now (the complement of _visibleOrder over the full order):
  // what a visible-space reorder must reinsert at the former slots (see _commitToolDrag).
  Set<String> get _excludedFromGrid => {..._hiddenTools, if (_threeRowToolbar) _pinnedThirdTool};

  // Hide / unhide one row-3 tool (ADR 0018). Hiding never touches the tool selection — a hidden
  // active tool simply stays active — with the decided exceptions of _syncMirrorToShown (Onion
  // among them: hiding it turns onion skinning off, so no invisible toggle keeps shading the
  // canvas). The one-visible floor is enforced here too (the sheet also disables the last
  // visible row). Persists at once.
  void _setToolHidden(String dsl, bool hidden) {
    if (hidden == _hiddenTools.contains(dsl)) return;
    final all = tools.map((t) => t.dsl).toList();
    if (hidden && !canHideAnotherTool(_hiddenTools, all)) return;
    setState(() {
      if (hidden) {
        _hiddenTools = {..._hiddenTools, dsl};
      } else {
        _hiddenTools = {..._hiddenTools}..remove(dsl);
      }
    });
    _persistHiddenTools();
    if (hidden) _syncMirrorToShown();
  }

  // Whether the Mirror tool is on screen in row-3: in the grid, or in the pinned third slot
  // (which shows its tool even when the grid hides it).
  bool get _mirrorToolShown =>
      !_hiddenTools.contains('Mirror') || (_threeRowToolbar && _pinnedThirdTool == 'Mirror');

  // ADR 0054: mirror drawing never outlives its tool's tile. Once the Mirror tool is off row-3
  // (hidden, or unpinned while hidden) mirroring turns off, silently like Onion, so nobody is
  // left mirroring with no visible way to stop. If the Mirror tool was the active tool it is
  // left too: its row-1 would otherwise switch mirroring back on with the tile still hidden.
  // ADR 0057: the same rule for Wrap and its tile.
  void _syncMirrorToShown() {
    if (!_mirrorToolShown) {
      if (_symOn) _setSymmetry(0);
      if (_isMirrorTool) _selectTool(_lastPaintTool);
    }
    if (!_wrapToolShown) {
      if (_wrapOn) _setWrapMode(0);
      if (_isWrapTool) _selectTool(_lastPaintTool);
    }
    // ADR 0084: the same rule for the Frame pill and the Play tool's tile, whose row holds the
    // only switch that turns the pill off.
    if (!_playToolShown && _framePill) setState(() => _framePill = false);
    // ADR 0087: and for onion skin and the Onion tool's tile (the rule ADR 0018 gave the old
    // toggle). The N key can still switch it on with the tile hidden, as before.
    if (!_onionToolShown) {
      if (_onion) _setOnion(false);
      if (_isOnionTool) _selectTool(_lastPaintTool);
    }
  }

  // Whether the Onion tool is on screen in row-3 (grid or pinned third slot), like Mirror.
  bool get _onionToolShown =>
      !_hiddenTools.contains('Onion') || (_threeRowToolbar && _pinnedThirdTool == 'Onion');

  // Whether the Play tool is on screen in row-3 (grid or pinned third slot), like Mirror.
  bool get _playToolShown =>
      !_hiddenTools.contains('PlayPause') || (_threeRowToolbar && _pinnedThirdTool == 'PlayPause');

  // Whether the Wrap tool is on screen in row-3 (grid or pinned third slot), like Mirror.
  bool get _wrapToolShown =>
      !_hiddenTools.contains('Wrap') || (_threeRowToolbar && _pinnedThirdTool == 'Wrap');

  // ☰ → View → Show/hide tools → Show all: unhide everything; the order is untouched.
  void _showAllTools() {
    if (_hiddenTools.isEmpty) return;
    setState(() => _hiddenTools = {});
    _persistHiddenTools();
  }

  // The row-3 order to display (visible space): while dragging, the dragged tool is placed at the
  // live drop index among the other tools, so the menu rearranges in real time as a preview.
  List<String> _displayToolOrder() {
    final visible = _visibleOrder(_toolOrder);
    if (_dragTool == null) return visible;
    final others = visible.where((t) => t != _dragTool).toList();
    final drop = (_dropIndex ?? others.length).clamp(0, others.length);
    return [...others.sublist(0, drop), _dragTool!, ...others.sublist(drop)];
  }

  // Commit the live-previewed order when the drag ends. The preview is in visible space, so every
  // grid-excluded tool — the hidden set, plus the pinned tile in 3-row mode — is reinserted at its
  // former index to keep the full order (in 2-row mode the pinned tool is itself draggable in the
  // grid, so it is not excluded there).
  void _commitToolDrag() {
    if (_dragTool == null) return;
    // No release haptic by design: it proved unfeelable in device testing — Android can drop
    // performHapticFeedback effects (all of HapticFeedback.*) once the touch has ended. The
    // drag's haptic story is the pick-up tick plus the per-reflow ticks; don't re-add one here.
    final display = _displayToolOrder();
    final order = restoreHiddenTools(display, _toolOrder, _excludedFromGrid);
    setState(() {
      _toolOrder = order;
      _dragTool = null;
      _dropIndex = null;
    });
    _persistOrder();
  }

  // Pull the selection (or live drag-preview) mask and turn it into thin boundary segments
  // for the screen-space marching-ants overlay.
  // Refetch the selection mask (FFI + O(w·h) scan) and cache its boundary segments. Call this only
  // when the selection may have changed (a selection tool acted, or a discrete action ran) — NOT on
  // every paint move; the cheap [_rebuildOutlineEdges] handles per-move footprint updates. [F-11]
  void _updateOutline() {
    if (!_engineReady) return;
    // Trace in display coordinates (storage-sized under overscan); the outline overlay is drawn at
    // the same image offset as the display, so gutter marquees line up with the shown pixels.
    final w = _dispW, h = _dispH; // cached in _refreshState [battery F20]
    final mask = engine.outlineMask(); // presence-gated: empty is free [battery F13]
    final edges = <List<int>>[];
    if (mask.isNotEmpty && mask.length >= w * h) {
      bool sel(int x, int y) => x >= 0 && y >= 0 && x < w && y < h && mask[y * w + x] != 0;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (mask[y * w + x] == 0) continue;
          final t = x + y;
          if (!sel(x - 1, y)) edges.add([x, y, x, y + 1, t]);
          if (!sel(x + 1, y)) edges.add([x + 1, y, x + 1, y + 1, t]);
          if (!sel(x, y - 1)) edges.add([x, y, x + 1, y, t]);
          if (!sel(x, y + 1)) edges.add([x, y + 1, x + 1, y + 1, t]);
        }
      }
    }
    _selectionEdges = edges;
    _rebuildOutlineEdges();
  }

  // Recompose the overlay edge list from the cached selection marquee plus the live eraser
  // footprint. Cheap (no FFI, no full-canvas scan): safe to call on every eraser move. [F-11]
  void _rebuildOutlineEdges() {
    if (_eraserX != null && _eraserY != null) {
      // While erasing, outline the eraser footprint at its current position so the user sees
      // exactly which pixels are being erased — and, under symmetry, its mirrored images too.
      // A press still deciding under Pixel tap erases one pixel (ADR 0067).
      final fp = _footprintEdges(_eraserX!, _eraserY!, airbrush: false, sizeOverride: _tapDown != null ? 1 : null);
      _outlineEdges = [..._selectionEdges, ...fp, ..._mirrorEdges(fp)];
    } else {
      _outlineEdges = _selectionEdges;
    }
    // This path runs on per-move redraws that only bump _overlayVN (no setState/build), so sync the
    // ants clock here too — otherwise a selection appearing mid-stroke wouldn't start it. [audit]
    _syncAntsAnimation();
  }

  // The exact set of canvas pixels a stamp/spray at (ex,ey) would cover with the current Size and
  // Shape, clipped to the canvas — mirrors the engine so an outline of these pixels is faithful.
  // `airbrush` uses the spray disc (radius == size, an approximation of the random dab); otherwise
  // it's the brush/eraser stamp footprint (ADR 0036, `raster::stamp_disc` / `stamp_square`):
  // exactly `size` wide over the window lo = -(size-1)/2 ..= hi = size/2 (even sizes lean +x/+y);
  // Round keeps pixels within r = (size-1)/2 of the anchor for odd sizes and, for even sizes,
  // within N/2 - 1/4 of the window's center (a pixel corner) — in doubled units u = 2dx - (lo+hi),
  // u² + v² <= N² - N. The mirrored ghosts reflect these cells, which is exactly the engine's
  // flipped footprint.
  //
  // Returns the boundary segments (canvas-corner coords, with a marching-ants phase `t`) around
  // that footprint. The cells live in a byte mask over the footprint's canvas-clipped bounding
  // box, not a hash set: Size reaches 255 since 2026-11-28 (a 65k-cell stamp, a 200k-cell spray
  // disc) and this runs on every eraser move and cursor rebuild.
  List<List<int>> _footprintEdges(int ex, int ey, {required bool airbrush, int? sizeOverride}) {
    final w = engine.width, h = engine.height;
    final size = sizeOverride ?? (_brushSize < 1 ? 1 : _brushSize);
    // The window lo..=hi around the anchor, and the test a window cell must pass.
    int lo, hi;
    bool Function(int dx, int dy) inside;
    if (_tool == 'Eyedropper' || _tool == 'SelectByColor') {
      lo = hi = 0; // samples/seeds exactly the reticle pixel (ignores brush size)
      inside = (_, _) => true;
    } else if (airbrush) {
      final r = size; // engine airbrush_dab sprays within radius == size
      lo = -r;
      hi = r;
      inside = (dx, dy) => dx * dx + dy * dy <= r * r;
    } else {
      lo = -((size - 1) ~/ 2);
      hi = size ~/ 2;
      if (!_round || size <= 1) {
        inside = (_, _) => true;
      } else {
        final o = lo + hi;
        final limit = size.isOdd ? (size - 1) * (size - 1) : size * size - size;
        inside = (dx, dy) {
          final u = 2 * dx - o, v = 2 * dy - o;
          return u * u + v * v <= limit;
        };
      }
    }
    final x0 = math.max(0, ex + lo), x1 = math.min(w - 1, ex + hi);
    final y0 = math.max(0, ey + lo), y1 = math.min(h - 1, ey + hi);
    final edges = <List<int>>[];
    if (x0 > x1 || y0 > y1) return edges; // wholly off the canvas
    final bw = x1 - x0 + 1, bh = y1 - y0 + 1;
    final mask = Uint8List(bw * bh);
    for (var y = y0; y <= y1; y++) {
      final row = (y - y0) * bw;
      for (var x = x0; x <= x1; x++) {
        if (inside(x - ex, y - ey)) mask[row + x - x0] = 1;
      }
    }
    bool cov(int x, int y) => x >= x0 && x <= x1 && y >= y0 && y <= y1 && mask[(y - y0) * bw + x - x0] != 0;
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        if (mask[(y - y0) * bw + x - x0] == 0) continue;
        final t = x + y;
        if (!cov(x - 1, y)) edges.add([x, y, x, y + 1, t]);
        if (!cov(x + 1, y)) edges.add([x + 1, y, x + 1, y + 1, t]);
        if (!cov(x, y - 1)) edges.add([x, y, x + 1, y, t]);
        if (!cov(x, y + 1)) edges.add([x, y + 1, x + 1, y + 1, t]);
      }
    }
    return edges;
  }

  // The images of a footprint's edges under the current symmetry (ADR 0026), for the ghost
  // cursor. Edges are in canvas-CORNER coordinates: a pixel column x spans corners x..x+1 and
  // reflects to A − x, so a corner c reflects to A + 1 − c. Empty when symmetry is Off.
  List<List<int>> _mirrorEdges(List<List<int>> edges) {
    if (!_symOn || edges.isEmpty) return const [];
    final h = _symHAxis, v = _symVAxis;
    final out = <List<int>>[];
    void add(bool fx, bool fy) {
      for (final e in edges) {
        final x1 = fx ? h! + 1 - e[0] : e[0];
        final x2 = fx ? h! + 1 - e[2] : e[2];
        final y1 = fy ? v! + 1 - e[1] : e[1];
        final y2 = fy ? v! + 1 - e[3] : e[3];
        out.add([x1, y1, x2, y2, e[4]]);
      }
    }
    if (h != null) add(true, false);
    if (v != null) add(false, true);
    if (h != null && v != null) add(true, true);
    return out;
  }

  String _hex(Color c) {
    String two(int x) => x.toRadixString(16).padLeft(2, '0');
    final v = c.toARGB32(); // 8-bit ARGB, reordered to #RRGGBBAA
    return '#${two((v >> 16) & 0xFF)}${two((v >> 8) & 0xFF)}${two(v & 0xFF)}${two((v >> 24) & 0xFF)}'.toUpperCase();
  }

  Color _parseHex(String h) {
    h = h.replaceAll('#', '');
    if (h.length == 6) h = '${h}FF'; // l10n-ignore: hex digits
    final v = int.parse(h, radix: 16);
    return Color.fromARGB(v & 0xFF, (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF);
  }

  // _parseHex for untrusted input (stored preferences): null instead of a throw.
  Color? _tryParseHex(String h) {
    h = h.replaceAll('#', '').trim();
    if (h.length != 6 && h.length != 8) return null;
    if (int.tryParse(h, radix: 16) == null) return null;
    return _parseHex(h);
  }

  // `journal: false` runs the line without recording it: only the Pixel tap's provisional
  // stroke uses it (see _beginPixelTap), and every such line is either undone the same way or
  // recorded later, so the Journal still replays to the same document.
  void _send(String dsl, {bool activity = true, bool journal = true}) {
    if (!_engineReady) return;
    // A recorded line while a Pixel tap is still undecided: the provisional stroke enters the
    // Journal first, so the record keeps the order the engine ran things in.
    if (journal && _tapDown != null && !_tapJournaled) {
      _tapJournaled = true;
      _journal?.record('SetBrushSize(1)');
      _journal?.record('PointerDown($_tapCx,$_tapCy)');
    }
    _sendSeq++; // playback decode-on-change stamp (see _onPlayTick)
    // Any edit disarms the keyboard "Delete frame" second-press (ADR 0022) — the confirm must
    // apply to the state the artist armed. Playback ticks (activity:false) are not edits.
    if (activity) _frameDeleteArm.disarm();
    if (journal) _journal?.record(dsl); // the Journal tap: verbatim, before run (record what was SENT)
    final err = engine.run(dsl);
    if (err != null) debugPrint('DSL error: $err  <- $dsl');
    // The engine drops an Effect preview when any other verb runs; the Transform box shows
    // its own again before the next present (ADR 0086).
    if (_tf != null && !dsl.startsWith('PreviewEffect(')) _tf!.stale = true;
    // Playback verbs pass activity:false — AdvanceClock at vsync rate must not re-arm the
    // autosave 60-120×/s (docs/memory-audit/REPORT.md hotspot; doc retired to git history 2026-09-16). Every document mutation
    // still funnels through here with the default (gates the autosave).
    if (activity) _autosave?.markActivity();
  }

  // Tell the engine what the next Text or Emoji step says in the History list (ADR 0069):
  // the words, or the emoji. Sent right before the stamp, outside the Journal (a Replay has
  // no History list, and the stamp alone is the whole edit) and without touching the autosave.
  void _stepNote(String words) => _send(historyNoteDsl(words), activity: false, journal: false);

  // Request a canvas recomposite + overlay refresh. [battery R1: the redraw scheduler]
  //   full            — true: setState (rebuild the whole tree incl. film-roll/layer strips);
  //                      false: bump _overlayVN only (repaint canvas + overlays, leave the strips).
  //                      Freehand strokes use false so the per-tile-FFI strips don't rebuild on
  //                      every pointer move; the strips refresh once on stroke end. [audit F-9]
  //   refetchSelection — true: re-pull the selection mask (FFI + O(w·h) scan); false: just recombine
  //                      the cached marquee with the live eraser footprint (cheap). [audit F-11]
  //
  // This only marks dirty flags; _present() does the work. An idle canvas presents
  // IMMEDIATELY (leading edge — first-touch latency unchanged); requests arriving while a
  // present is in flight or booked coalesce into one trailing present aligned to the next
  // frame. Net: ≤1 engine fetch + premultiply + decode + GPU upload per display frame, no
  // matter the input rate (before R1: one full chain per raw pointer event, 2-4× per frame
  // on fast digitizers, the surplus decoded then discarded). The presenter also setStates
  // when a full request was pending, so call sites no longer follow _redraw() with their own
  // setState(() {}) — that double rebuild re-ran the per-tile FFI hashes twice per
  // action. [battery F16] Playback frame changes route through here too (was
  // _decodePlayFrame): one publisher means decodes can't land out of order by construction,
  // which is what retired the _imageGen staleness stamp.
  void _redraw({bool full = true, bool refetchSelection = true}) {
    if (!_engineReady) return;
    _dirtyImage = true;
    _dirtyFull |= full;
    _dirtySelection |= refetchSelection;
    if (_presentInFlight || _presentBooked) return; // coalesce into the pending present
    unawaited(_present()); // leading edge: idle → present now
  }

  // The single presentation worker (see _redraw). Consumes the dirty flags at start, so
  // requests landing during the async decode gap accumulate for exactly one trailing
  // present, aligned to the next frame via scheduleFrameCallback — that alignment is what
  // bounds presents to the display rate under sustained input.
  Future<void> _present() async {
    _presentInFlight = true;
    try {
      final full = _dirtyFull;
      final refetch = _dirtySelection;
      _dirtyImage = false;
      _dirtyFull = false;
      _dirtySelection = false;
      if (refetch) {
        _updateOutline();
      } else {
        _rebuildOutlineEdges();
      }
      // Playback composites the canvas; editing uses the display, which is storage-sized (canvas +
      // gutter) under the overscan view. Size the decode to whichever we asked for.
      final playing = _playing;
      if (!playing) _tfRearm(); // the Transform box's preview, if another verb dropped it
      final editing = !playing && !_onionPeek; // the one fetch that comes premultiplied
      final bytes = playing
          ? engine.compositeFrame(engine.playFrame)
          // No grid: the pixel grid is drawn as a thin screen-space overlay (GridPainter), not
          // baked into the upscaled canvas where it would render as thick lines.
          // No checker: likewise the transparency checker: CanvasPainter draws it in screen
          // space at a fixed cell size, so it does not zoom with the artwork (which is what lets
          // painted gray checkers be distinguished from true transparency).
          // A held Peek shows the frame before, alone, in place of the editing display (ADR 0087).
          : _onionPeek
              ? engine.displayFlip(checker: false)
              : engine.displayPremultiplied(onion: _onion);
      var (w, h) = playing ? (_canvasW, _canvasH) : (_dispW, _dispH); // cached [battery F20]
      if (bytes.length != w * h * 4) {
        // Self-heal: the cache disagrees with what the engine actually returned (a display-size
        // change that bypassed _refreshState). Decoding at the wrong size paints garbage silently
        // — the 2026-09-03 overscan gray sheet — so re-read the truth for this present.
        _canvasW = engine.width;
        _canvasH = engine.height;
        _dispW = engine.displayWidth;
        _dispH = engine.displayHeight;
        (w, h) = playing ? (_canvasW, _canvasH) : (_dispW, _dispH);
        assert(bytes.length == w * h * 4, 'display bytes ${bytes.length} vs ${w}x$h');
      }
      // A full present rebuilds the layer strip. Its thumbnails are fetched now, from the same
      // engine state as the canvas bytes, and decoded alongside the canvas, so the strip never
      // shows a frame's tiles before their images exist (they used to arrive a screen frame or
      // two late: empty tiles flashed on every frame switch).
      final warm = full ? _warmLayerThumbs() : null;
      final img = await _decode(bytes, w, h, premultiplied: editing);
      if (warm != null) await warm;
      if (!mounted) {
        img.dispose(); // we navigated away mid-decode; don't leak the GPU image [audit F-10]
        return;
      }
      final old = _imageVN.value;
      _imageIsCanvasSized = playing; // [G-23] the painter picks its offset from this
      _imageVN.value = img;
      old?.dispose(); // release the previous composited image (was leaked every redraw) [audit F-10]
      if (full) {
        setState(() {}); // rebuild the whole tree (overlays + strips + tool rows)
      } else {
        _overlayVN.value++; // repaint just the canvas overlays; leave the strips/rows alone [F-9]
      }
    } finally {
      _presentInFlight = false;
      if (_dirtyImage && mounted) {
        // Trailing edge: requests arrived while this present was in flight. Book exactly one
        // follow-up on the next frame; its flag snapshot sees the very latest engine state.
        _presentBooked = true;
        SchedulerBinding.instance.scheduleFrameCallback((_) {
          _presentBooked = false;
          if (_dirtyImage && !_presentInFlight && mounted) unawaited(_present());
        });
      }
    }
  }

  /// Surface the engine's memory-budget telemetry (SPEC §8.2b): a persistent banner while the
  /// document is over the soft budget, and a snackbar each time the engine rolled a mutation
  /// back at the hard budget. The engine is authoritative — the shell only narrates.
  void _syncMemBudgetUi() {
    final soft = _state['mem_soft_exceeded'] == true;
    final refusals = (_state['mem_refusals'] as num?)?.toInt() ?? 0;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    if (soft != _memBannerShown) {
      _memBannerShown = soft;
      messenger.hideCurrentMaterialBanner();
      if (soft) {
        final used = ((_state['mem_unique_bytes'] as num?) ?? 0) / (1024 * 1024);
        final hard = ((_state['mem_hard_budget'] as num?) ?? 1) / (1024 * 1024);
        messenger.showMaterialBanner(MaterialBanner(
          content: Text(context.l10n.memLargeBanner(used.toStringAsFixed(0), hard.toStringAsFixed(0))),
          leading: const Icon(Icons.data_usage),
          actions: [
            TextButton(
              onPressed: () => messenger.hideCurrentMaterialBanner(),
              child: Text(context.l10n.commonDismiss),
            ),
          ],
        ));
      }
    }
    final memRefused = _memRefusalsSeen >= 0 && refusals > _memRefusalsSeen;
    if (memRefused) {
      messenger.showSnackBar(SnackBar(content: Text(context.l10n.memBlocked)));
    }
    _memRefusalsSeen = refusals;
    // Every other refusal shows the engine's own reason (a memory refusal advances this channel
    // too, and has just been narrated above).
    final seq = (_state['refusal_seq'] as num?)?.toInt() ?? 0;
    if (_refusalSeqSeen >= 0 && seq > _refusalSeqSeen && !memRefused && !_suppressRefusalToast) {
      // The engine says why in English; refusal_l10n.dart shows it in the user's language.
      final raw = _state['last_refusal'] as String?;
      final reason = raw == null ? context.l10n.engineRefusedFallback : shownRefusal(context.l10n, raw);
      messenger.showSnackBar(SnackBar(content: Text(reason)));
    }
    _refusalSeqSeen = seq;
    // The edit was made, but it pushed art past the off-canvas area, where it is lost.
    final cuts = (_state['art_cuts'] as num?)?.toInt() ?? 0;
    if (_artCutsSeen >= 0 && cuts > _artCutsSeen) {
      messenger.showSnackBar(SnackBar(content: Text(context.l10n.artCutOff)));
    }
    _artCutsSeen = cuts;
  }

  void _refreshState() {
    if (!_engineReady) return;
    try {
      _state = json.decode(engine.stateJson()) as Map<String, dynamic>;
      _tfValidate(); // the Transform box lives only while its Effect is the one it opened
      if (_revealAfterLoad) {
        _revealAfterLoad = false;
        _redrawHeldLayers(); // Text and Emoji layers are drawn again from their settings (ADR 0065)
        _revealActiveFrameAfterLayout();
        _revealActiveLayerAfterLayout();
      }
      // The Ruler's endpoints are canvas pixels; if the canvas dimensions changed (New / resize /
      // crop / open / import / a loaded Club artwork), the line is stale, so clear it.
      final w = engine.width, h = engine.height;
      if (_hasRuler && (w != _canvasW || h != _canvasH)) {
        _rulerA = null;
        _rulerB = null;
        _rulerC = null; // _rulerAngle stays: it's a UI preference, not a coordinate
        _rulerDrag = 0;
        _rulerPinned = false; // a pin never outlives its ruler (matches the Clear button)
      }
      _canvasW = w;
      _canvasH = h;
      _dispW = engine.displayWidth; // cached for the per-event hot paths [battery F20]
      _dispH = engine.displayHeight;
      _hasPasteDraft = _state['paste'] != null; // [x,y,w,h] when a paste draft is floating, else null
      _hasMoveDraft = _state['move_draft'] != null; // [x,y,w,h] when a move draft is pending, else null
      _strokeDraftLen = (_state['stroke_draft'] as num?)?.toInt() ?? 0; // strokes in the open Stroke Draft
      _syncMemBudgetUi();
      // {x,y,w,h,px2,py2,angle_mrad,ox,oy} while a Rotate "Angle" draft is open, else null.
      final rd = _state['rotate_draft'];
      if (rd is Map) {
        _hasRotateDraft = true;
        // The box the draft turns about (ADR 0070): the selection's bounds, the bounds of what
        // is drawn on the layer or frame, or the whole STORAGE (canvas + overscan gutter) for
        // a selection-less box with nothing in it (the engine opens no such draft since
        // ADR 0079). It can reach past the canvas, and the handle's arm should relate to
        // the visible canvas, so it is clamped. Only the arm reads the clamped box: the center
        // of the handle is the engine's pivot below, which the clamp must not move.
        final box = Rect.fromLTWH(
          (rd['x'] as num).toDouble(),
          (rd['y'] as num).toDouble(),
          (rd['w'] as num).toDouble(),
          (rd['h'] as num).toDouble(),
        );
        final seen = box.intersect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
        _rotDraftRect = seen.width > 0 && seen.height > 0 ? seen : box; // all of it off the canvas
        // The pivot, in canvas half pixels (a box center is always a whole number of them).
        _rotDraftPivot = Offset(
            ((rd['px2'] as num?)?.toDouble() ?? box.center.dx * 2) / 2,
            ((rd['py2'] as num?)?.toDouble() ?? box.center.dy * 2) / 2);
        _rotDraftAngle = ((rd['angle_mrad'] as num?)?.toDouble() ?? 0) / 1000.0;
        _rotDraftOff = Offset(
            ((rd['ox'] as num?) ?? 0).toDouble(), ((rd['oy'] as num?) ?? 0).toDouble());
      } else {
        _hasRotateDraft = false;
        _rotDraftRect = null;
        _rotDraftPivot = null;
        _rotateDragging = false;
        _rotDraftOff = Offset.zero;
        _rotDraftMoveLast = null;
      }
      // {x,y,w,h,px2,py2,sx_milli,sy_milli,ox,oy} while a Resize "Scale" draft is open, else null.
      final sd = _state['scale_draft'];
      if (sd is Map) {
        _hasResizeDraft = true;
        // The box the draft scales about, as for the rotate draft (ADR 0070): the selection's
        // bounds, the bounds of what is drawn, or the whole storage when nothing is. Unlike the
        // rotate draft's it is clamped to the canvas only in that last case: the outline and the
        // knob are drawn from this box around the pivot, so a clamp that moved one edge of a
        // drawing's box would draw the outline off the drawing.
        final box = Rect.fromLTWH(
          (sd['x'] as num).toDouble(),
          (sd['y'] as num).toDouble(),
          (sd['w'] as num).toDouble(),
          (sd['h'] as num).toDouble(),
        );
        final canvas = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
        final spansCanvas = box.left <= 0 && box.top <= 0 && box.right >= w && box.bottom >= h;
        _resizeDraftRect = spansCanvas && box.center == canvas.center ? canvas : box;
        // The pivot, in canvas half pixels.
        _resizeDraftPivot = Offset(
            ((sd['px2'] as num?)?.toDouble() ?? box.center.dx * 2) / 2,
            ((sd['py2'] as num?)?.toDouble() ?? box.center.dy * 2) / 2);
        _resizeSx = ((sd['sx_milli'] as num?)?.toDouble() ?? 1000) / 1000.0;
        _resizeSy = ((sd['sy_milli'] as num?)?.toDouble() ?? 1000) / 1000.0;
        _resizeDraftOff = Offset(
            ((sd['ox'] as num?) ?? 0).toDouble(), ((sd['oy'] as num?) ?? 0).toDouble());
      } else {
        _hasResizeDraft = false;
        _resizeDraftRect = null;
        _resizeDraftPivot = null;
        _resizeDragging = false;
        _resizeDraftOff = Offset.zero;
        _resizeDraftMoveLast = null;
      }
      final pal = (_state['palette'] as List?)?.cast<String>() ?? [];
      _palette = pal.map(_parseHex).toList();
      // Optional per-entry display names, aligned with _palette ('' = unnamed → null).
      final palNames = (_state['palette_color_names'] as List?)?.cast<String>() ?? [];
      _paletteNames = [
        for (var i = 0; i < _palette.length; i++)
          (i < palNames.length && palNames[i].isNotEmpty) ? palNames[i] : null,
      ];
      _primary = _colorFromPacked(engine.primaryColor);
    } catch (_) {}
  }

  Color _colorFromPacked(int pc) =>
      Color.fromARGB(pc & 0xFF, (pc >> 24) & 0xFF, (pc >> 16) & 0xFF, (pc >> 8) & 0xFF);

  // Live eyedropper feedback: pull the primary back after each pointer pick so the row-2 swatch
  // tracks the finger during a drag. The scalar FFI getter is cheap; the full-page setState is
  // gated on an actual color change so uniform areas don't rebuild the strips per move event.
  void _syncPickedPrimary() {
    final c = _colorFromPacked(engine.primaryColor);
    if (c == _primary) return;
    // [G-48] An engine-side pick IS a primary change: record the outgoing color, so the swap
    // Command restores what the artist was actually using rather than a stale earlier color.
    _previousPrimary = _primary;
    setState(() => _primary = c);
    // [G-47] The Gradient tool keeps its stops in the engine. A pick changed the first swatch,
    // so push them again or the gradient keeps drawing the colour that was replaced.
    if (_tool == 'Gradient') _sendGradientStops();
  }

  Future<ui.Image> _decode(Uint8List bytes, int w, int h, {bool premultiplied = false}) {
    BatteryStats.decode();
    // The engine emits straight alpha, but for the editing display; the raw decode expects
    // premultiplied (the shared helper premultiplies in place). Matters now that the display buffer carries real transparency
    // (the checker is no longer baked into it).
    return decodeRgbaImage(bytes, w, h, premultiplied: premultiplied);
  }

  /// What an image file holds, read without decoding the picture: its size the right way up (a phone
  /// photo may be stored turned) and how many frames it has. Null when it is not an image Flutter
  /// knows. The engine's decoder, which does the real loading, agrees on both.
  Future<({int w, int h, int frames})?> _probeImage(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? image;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      image = await ui.ImageDescriptor.encoded(buffer);
      codec = await image.instantiateCodec();
      return (w: image.width, h: image.height, frames: codec.frameCount);
    } catch (_) {
      return null;
    } finally {
      codec?.dispose();
      image?.dispose();
      buffer?.dispose();
    }
  }

  /// The single funnel every Command's DSL passes through — and therefore where two policies
  /// live (ADR 0010 gesture atomicity, ADR 0012 playback-as-a-mode) instead of at ~40 call sites.
  ///
  ///  * an in-flight Gesture is FINISHED first, as if the artist lifted, and only then does the
  ///    Command run (Esc/Undo/Redo take _cancelInteraction instead — see the dispatcher);
  ///  * playback pauses before any editing intent, so nothing lands on a frame that is not the
  ///    one on screen. Transport and pure-view verbs are the only exemptions.
  ///
  /// Gesture traffic itself uses [_send] directly and so never re-enters this gate.
  /// Select layer pixels (ADR 0081): the row-1 button of Select by color. The active layer's
  /// pixels more opaque than the row's Threshold become the selection, combined by the row's
  /// mode. Threshold is a color tolerance up to 255; as an alpha cutoff 255 would select
  /// nothing, so it reads as 254 (fully opaque pixels only).
  void _selectLayerPixels() {
    _send('SetAlphaCutoff(${_threshold.clamp(0, 254)})');
    _act('SelectByAlpha($_selMode)');
  }

  /// Run [work] behind a busy sign when it is likely to block for a while (ADR 0092). The engine
  /// works on this thread, so the sign is put on screen first and stands still meanwhile. Light
  /// work runs at once, inside this call. [layers] is how many layers the work rewrites.
  Future<void> _busyThen(VoidCallback work, {int layers = 1}) async {
    if (_busySign != null) return; // a second press behind the sign
    if (_canvasW * _canvasH * layers < _kBusyPixels) return work();
    final sign = OverlayEntry(
      builder: (ctx) => Stack(children: [
        const ModalBarrier(dismissible: false, color: Colors.black26),
        Center(
          child: Card(
            color: const Color(0xFF202327),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.hourglass_top, size: 20, color: Colors.white70),
                const SizedBox(width: 10),
                Text(ctx.l10n.working, style: const TextStyle(color: Colors.white)),
              ]),
            ),
          ),
        ),
      ]),
    );
    _busySign = sign;
    Overlay.of(context, rootOverlay: true).insert(sign);
    try {
      // The first frame draws the sign; the second says the first has been handed over.
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
      if (mounted && _engineReady) work();
    } finally {
      sign.remove();
      sign.dispose();
      _busySign = null;
    }
  }

  void _act(String dsl) {
    _finishInteraction();
    if (_isContextChangeVerb(dsl)) {
      _cancelDraftsForContextChange();
    } else if (_isBlankLayerVerb(dsl)) {
      _cancelLayerBoundDraftsForBlankLayer();
    }
    if (_playing && !_isTransportOrViewVerb(dsl)) _pause();
    _send(dsl);
    _refreshState();
    _redraw();
    // A frame-structure verb may move the active frame (or leave it partially scrolled out of the
    // film-roll, e.g. a frame inserted at the strip's trailing edge). Reveal it once the roll has
    // laid out the new tile count — the same ease/snap rule the Play tool's frame jumps use.
    if (_isFrameStructureVerb(dsl)) _revealActiveFrameAfterLayout();
    // Likewise a layer added or duplicated while the layer strip is scrolled elsewhere.
    if (_isNewLayerVerb(dsl)) _revealActiveLayerAfterLayout();
  }

  /// Verbs that make one new layer and activate it — after any of these the layer strip scrolls
  /// just enough to show it. The copies across frames count (ADR 0088): when the frame on screen
  /// is among the targets its copy is the active layer; when it is not, the active layer has not
  /// moved and showing it changes little.
  static bool _isNewLayerVerb(String dsl) {
    for (final part in dsl.split(';')) {
      final name = part.trim().split('(').first.trim();
      // l10n-ignore-start: engine verbs
      if (name == 'AddLayer' || name == 'AddLayerAt' || name == 'DuplicateLayer') return true;
      if (name == 'CopyLayerToFrames' || name == 'CopyLayersToFrames') return true;
      // l10n-ignore-end
    }
    return false;
  }

  /// Verbs that add, duplicate, remove, or reorder animation frames — after any of these the
  /// film-roll scrolls just enough to keep the active frame fully visible.
  static bool _isFrameStructureVerb(String dsl) {
    for (final part in dsl.split(';')) {
      final name = part.trim().split('(').first.trim();
      // l10n-ignore-start: engine verbs
      if (const {
        'AddFrame',
        'AddFrameAt',
        'DuplicateFrame',
        'RemoveFrame',
        'ReorderFrame',
        // The frame-set batch verbs that add, remove, or reorder frames (ADR 0031).
        'RemoveFrames',
        'DuplicateFrames',
        'RepeatFramesAfter',
        'InsertBlankFrames',
        'ShiftFrames',
        'ReverseFrames',
      }.contains(name)) {
        // l10n-ignore-end
        return true;
      }
    }
    return false;
  }

  /// The sixteen frame-set batch verbs (ADR 0031) and the eighteen layer-set batch verbs
  /// (ADR 0033). Every one is a context change: a batch may remove, reorder, or rewrite the
  /// frame or layer a Draft was made on, so the Draft dies first.
  // l10n-ignore-start: engine verbs
  static const Set<String> _kBatchVerbs = {
    'RemoveLayers',
    'DuplicateLayers',
    'MergeLayers',
    'ShiftLayers',
    'ReverseLayers',
    'InsertBlankLayers',
    'SetLayersVisible',
    'SetLayersLocked',
    'SetLayersOpacity',
    'SetLayersBlend',
    'ResetLayers',
    'RenameLayers',
    'FlipLayersH',
    'FlipLayersV',
    'RotateLayers',
    'InvertLayers',
    'ClearLayers',
    'CopyLayersToFrames',
    'RemoveFrames',
    'DuplicateFrames',
    'RepeatFramesAfter',
    'InsertBlankFrames',
    'ShiftFrames',
    'ReverseFrames',
    'SetFrameDurations',
    'SetFrameDurationsUs',
    'ScaleFrameDurations',
    'SetFramesHidden', // ADR 0082
    'FlipFramesH',
    'FlipFramesV',
    'RotateFrames',
    'InvertFrames',
    'CopyLayerToFrames',
    'RemoveLayersNamed',
    'SetLayersVisibleNamed',
    'SetLayersLockedNamed',
    // Collapsing a frame's stack (ADR 0038): layers of the Draft's frame may vanish.
    'FlattenFrames',
    'MergeVisible',
  };
  // l10n-ignore-end

  /// Verbs that may run while playback is running (ADR 0012): transport, plus pure-view verbs
  /// that change nothing in the document (SetOverscanView only resizes the editing display).
  /// Everything else is editing intent and pauses first; the default direction is deliberately
  /// "pauses", so a new verb is safe.
  static bool _isTransportOrViewVerb(String dsl) {
    const exempt = {'Play', 'Pause', 'AdvanceClock', 'Stop', 'SetOverscanView'}; // l10n-ignore: engine verbs
    for (final part in dsl.split(';')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      final name = t.split('(').first.trim();
      if (!exempt.contains(name)) return false;
    }
    return true;
  }

  /// Verbs that move the artist to another frame or layer. ADR 0011 makes those context
  /// changes, so every open Draft dies with them — nothing can commit onto a surface the artist
  /// is no longer looking at [G-13, G-15, G-16]. Besides the explicit activations, every verb
  /// that creates, duplicates, removes, or merges a frame/layer counts: the engine activates the
  /// new frame/layer (or retargets after a removal), so a Draft would otherwise survive onto a
  /// surface the artist never drew it on. Reorders keep the same content active and are not
  /// context changes. The layer-strip RESYNC deliberately uses _send, not _act, so it is not a
  /// context change either. Adding a *blank* layer is the one carve-out (ADR 0016) — see
  /// [_isBlankLayerVerb].
  static bool _isContextChangeVerb(String dsl) {
    for (final part in dsl.split(';')) {
      final name = part.trim().split('(').first.trim();
      // l10n-ignore-start: engine verbs
      if (const {
            'SetActiveFrame',
            'SetActiveLayer',
            'AddFrame',
            'AddFrameAt',
            'DuplicateFrame',
            'RemoveFrame',
            'DuplicateLayer',
            'RemoveLayer',
            'MergeDown',
          }.contains(name) ||
          // l10n-ignore-end
          _kBatchVerbs.contains(name)) {
        return true;
      }
    }
    return false;
  }

  /// ADR 0016: inserting a blank layer into the current frame is *preparation for a commit*, not
  /// a context change. The composited preview is unchanged and the new (empty, active) layer is
  /// exactly where "draw this on its own layer" wants the Draft to land — so the retargeting
  /// families (figure, paste, Select marquee) survive. Only the two blank-layer verbs qualify:
  /// DuplicateLayer activates a layer that already has content under the Draft, and stays a
  /// context change.
  static bool _isBlankLayerVerb(String dsl) {
    for (final part in dsl.split(';')) {
      final name = part.trim().split('(').first.trim();
      if (name == 'AddLayer' || name == 'AddLayerAt') return true;
    }
    return false;
  }

  /// ADR 0011: cancel whatever Draft is open — silently and irrecoverably. Tool switches have
  /// always done this in _selectTool; this is the same contract extended to frame, layer, and
  /// document changes. At most one Draft can exist at a time, so one call is enough.
  void _cancelDraftsForContextChange() {
    if (_tf != null) {
      // Not through the pill's cancel: that one reopens the Effects sheet, and the artist
      // has just gone to another layer or frame.
      _closeTfBox(commit: false, back: false);
      return;
    }
    if (_hasAnyDraft) _cancelActiveDraft();
  }

  /// ADR 0016: on a blank-layer insert, cancel only the Drafts bound to the *old* layer's content.
  /// Transform Drafts (Move/Rotate/Scale) hold lifted pixels pinned by layer id, so surviving would
  /// let the commit pill land on a layer that is no longer active — the hidden off-surface commit
  /// ADR 0011 exists to forbid. Adjust Drafts (HSV/Brightness-Contrast/Levels) preview the active
  /// layer, which is now blank — a stuck slider adjusting nothing. Everything else stays open.
  void _cancelLayerBoundDraftsForBlankLayer() {
    final layerBound = (_tool == 'Move' && _hasMoveDraft) ||
        (_tool == 'Rotate' && _hasRotateDraft) ||
        (_tool == 'Resize' && _hasResizeDraft) ||
        (_tool == 'HsvShift' && _hasHsvDraft) ||
        (_tool == 'BrightnessContrast' && _hasBcDraft) ||
        (_tool == 'Levels' && _hasLevelsDraft);
    if (_tf != null) {
      _closeTfBox(commit: false, back: false); // the box is bound to the layer that was active
      return;
    }
    if (layerBound) _cancelActiveDraft();
  }

  /// ADR 0010: end an in-flight Gesture as if the artist lifted. Value gestures (control drags)
  /// commit where they are; view gestures (pinch, trackpad) simply end; a stroke gets its
  /// PointerUp so the engine records one undo step for it.
  void _finishInteraction() {
    if (_endingInteraction || !_interactionActive) return;
    _endingInteraction = true;
    try {
      if (_drawPointer != null) _endDraw();
      if (_pinching) {
        _pinching = false;
        _touchPos.clear();
      }
      if (_penDown) {
        _send('CursorPenUp()');
        _penDown = false;
      }
      _trackpadGesture = false;
      if (_controlDragTool != null) {
        _controlDragTool = null;
        _controlDragRevert = null;
        _controlDragDead = true; // ignore the rest of the still-held drag
      }
    } finally {
      _endingInteraction = false;
    }
  }

  /// ADR 0010: abort an in-flight Gesture — Esc and Undo/Redo mean "not this", so they discard
  /// the stroke, revert a control drag to its pre-drag value, and consume the keystroke rather
  /// than reaching the engine's history. View gestures have nothing to revert and just end.
  void _cancelInteraction() {
    if (_endingInteraction || !_interactionActive) return;
    _endingInteraction = true;
    try {
      if (_drawPointer != null) {
        if (_tf != null && _tf!.drag != 0) {
          _endTfDrag(revert: true); // the Transform box: back to what the drag began with
        } else if (!_abortPixelTap()) {
          _send('CancelStroke()');
        }
        _drawPointer = null;
      }
      if (_pinching) {
        _pinching = false;
        _touchPos.clear();
      }
      if (_penDown) {
        _send('CursorPenUp()');
        _penDown = false;
      }
      _trackpadGesture = false;
      if (_controlDragTool != null) {
        _controlDragRevert?.call();
        _controlDragTool = null;
        _controlDragRevert = null;
        _controlDragDead = true;
      }
      _refreshState();
      _redraw();
    } finally {
      _endingInteraction = false;
    }
  }

  // ---- control-drag latch (ADR 0010) -----------------------------------------------------

  void _beginControlDrag(double pre, ValueChanged<double> onChanged) {
    if (_controlDragTool != null || _controlDragDead) return;
    _controlDragTool = _tool;
    _controlDragRevert = () => onChanged(pre);
  }

  void _endControlDrag() {
    _controlDragTool = null;
    _controlDragRevert = null;
    _controlDragDead = false;
  }

  /// Discard every pending transform draft — paste, move, rotate (Angle), resize (Scale) — and
  /// erase its preview, exactly as the row-1 Cancel buttons do. Called when navigating away
  /// (`_selectTool`) and before Crop canvas / Resize canvas: a draft holds positions in the old
  /// canvas geometry, and the engine cancels it on a geometry change anyway (fuzz FZ-7), so the
  /// UI must not keep offering Commit for it.
  void _cancelTransformDrafts() {
    if (_tf != null) _closeTfBox(commit: false, back: false); // its box is in the old geometry too
    // A Text Draft's box is a canvas position too; the engine drops its mask preview on a
    // geometry change like the other drafts.
    if (_text != null) _cancelText();
    if (_emoji != null) _cancelEmoji();
    if (_curve != null) _cancelCurve();
    if (_hasPasteDraft) {
      _send('PasteCancel()');
      _hasPasteDraft = false;
      _pasteDragLast = null;
      _redraw();
    }
    if (_hasMoveDraft) {
      _send('MoveDraftCancel()');
      _hasMoveDraft = false;
      _moveDragLast = null;
      _moveDraftStarted = false;
      _redraw();
    }
    if (_hasRotateDraft) {
      _send('RotateDraftCancel()');
      _hasRotateDraft = false;
      _rotateDragging = false;
      _redraw();
    }
    if (_hasResizeDraft) {
      _send('ScaleDraftCancel()');
      _hasResizeDraft = false;
      _resizeDragging = false;
      _redraw();
    }
  }

  void _selectTool(String t) {
    if (_playing) _pause(); // selecting another tool stops the animation preview
    _abortPixelTap(); // a press still deciding never spans a tool switch (ADR 0067)
    _axisDrag = null; // an axis drag never spans a tool switch
    // The keyboard can select a hidden Mirror tool (Shift+J). Mirroring set there does not
    // outlive the visit: no tile would show it once another tool is active (ADR 0054).
    if (_isMirrorTool && t != 'Mirror' && !_mirrorToolShown && _symOn) _setSymmetry(0);
    if (_isWrapTool && t != 'Wrap' && !_wrapToolShown && _wrapOn) _setWrapMode(0); // ADR 0057
    if (_penDown) {
      _send('CursorPenUp()');
      _penDown = false;
    }
    // Navigating away mid-draft (changing tools) cancels the pending figure and erases its preview
    // — same as the row-1 Cancel button (this also redraws, so the outline doesn't linger).
    if (_hasShapeDraft) _cancelShapeDraft();
    // The Transform box closes like a Draft, and does not reopen the Effects sheet: the artist
    // is already somewhere else (as a Gradient overlay under edit, ADR 0075).
    if (_tf != null) _closeTfBox(commit: false, back: false);
    // A Stroke Draft dies with its tool too (the engine drops it on its own at a SelectTool, but
    // the UI-only tools send none).
    if (_hasStrokeDraft) _cancelStrokeDraft();
    // A Text Draft dies with its tool like every Draft (ADR 0011); the words are remembered.
    if (_text != null) _cancelText();
    if (_emoji != null) _cancelEmoji();
    if (_curve != null) _cancelCurve();
    // Likewise, a pending Select Shape draft is discarded (and its ants erased) when leaving the tool.
    if (_hasSelDraft) _cancelSelDraft();
    if (_hasPolyDraft) _cancelPolyDraft();
    // Likewise, pending paste / move / rotate / resize drafts are discarded when navigating away
    // (same as their row-1 Cancel buttons).
    _cancelTransformDrafts();
    // A pending HSV / Brightness-Contrast / Levels adjustment (a display-only preview, like the
    // drafts above) is likewise canceled when leaving its tool, so returning starts clean instead
    // of resuming a stale draft — same as the Commit pill's Cancel.
    if (_tool == 'HsvShift' && t != 'HsvShift' && _hasHsvDraft) _resetHsvDraft();
    if (_tool == 'BrightnessContrast' && t != 'BrightnessContrast' && _hasBcDraft) _resetBcDraft();
    if (_tool == 'Levels' && t != 'Levels' && _hasLevelsDraft) _resetLevelsDraft();
    // The Ruler keeps its measurement across tool switches (its full overlay hides while another
    // tool is active — unless pinned, when a simplified echo stays — and reappears on return);
    // clear it with the Ruler's row-1 "Clear" button.
    _rulerDrag = 0;
    _handTapPos = null; // a double tap never spans a tool switch
    _finishViewGlide(); // entering a tool may park the reticle by the view (ADR 0048)
    if (_kPaintTools.contains(t)) _lastPaintTool = t; // where a color pick returns to
    final peeking = _onionPeek; // a Peek never spans a tool switch (ADR 0087)
    setState(() {
      _tool = t;
      _onionPeek = false;
      _helpTopic = null; // a tool tap brings the band back to the tool's own tip (ADR 0056)
    });
    if (peeking) _redraw(full: false, refetchSelection: false);
    if (_transformTools.contains(t) || t == 'PlayPause' || t == 'Hand' || t == 'Echo' || t == 'Mirror' || t == 'Wrap' || t == 'Onion') {
      // UI-only group (the transform groups, the Play tool, and the Hand): no engine draw-tool change — the
      // engine has no such ToolKind and the canvas is inert.
      return;
    }
    if (t == 'Shape') {
      _send('SelectTool($_shapeKind)'); // 'Shape' is a shell grouping; engine draws by ToolKind
    } else if (t == 'Airbrush') {
      // 'Airbrush' is a shell grouping over the engine's Airbrush/AirbrushSoft/AirbrushMist.
      _send('SelectTool($_airbrushMode)');
    } else if (t == 'SelectShape') {
      // 'SelectShape' is a shell grouping over the engine's SelectRect/SelectEllipse/SelectFree.
      _send('SelectTool(${selectShapeEngineTool(_selShapeKind)})');
    } else if (t != 'Ruler' && t != 'Text' && t != 'Emoji' && t != 'Curve') {
      _send('SelectTool($t)'); // Ruler, Text, Emoji and Curve have no engine draw tool (the last three stamp)
    }
    // Entering a tool that remembers precision-on keeps the reticle where it is while it is on
    // screen, and brings it into view otherwise.
    if (_precisionOn.contains(t)) {
      _parkReticle(keepIfVisible: true);
      _redraw();
    }
    _pushToolSettings();
    if (t == 'Gradient') {
      _send('SetGradientType($_gradKind)');
      _send('SetGradientSmoothstep($_gradSmooth)');
      _send(_gradStopsDsl());
    }
    // Picking the tool of the active Live layer opens that layer for editing (ADR 0064).
    if (liveLayersOn && !_liveReopening && (t == 'Shape' || t == 'Line' || t == 'Text' || t == 'Emoji' || t == 'Gradient' || t == 'Curve')) {
      _reopenActiveLive();
    }
  }

  // Re-push every shell-side tool setting to the engine. One block shared by _selectTool and
  // the Journal's replay baseline (_emitReplayBaseline) so the two can never drift. [replay]
  void _pushToolSettings() {
    _send('SetBrushSize($_brushSize); SetBrushShape(${_round ? 'Round' : 'Square'})');
    _send('SetThreshold($_threshold); SetContiguous($_contiguous)');
    _send('SetDiagonal($_diagonal)'); // own line: an old app's replay drops only this verb
    _send('SetIntensity($_intensity); SetShapeFill($_shapeFill); SetLineWidth($_lineWidth)');
    _send('SetFillAllLayers($_fillAllLayers)');
    // SetProtectPixels is no longer emitted (ADR 0023): the engine default is off and nothing in the
    // shell can turn it on. Old journals carrying the verb still replay through the engine as before.
    _send('SetSelectionMode($_selMode)');
    // On its own line (the replay line-skip drops an unknown verb's whole line on an old app).
    _send(_wrapDsl);
    _send('SetPixelPerfect($_perfect); SetOverscanView(${_overscan ? 1 : 0})');
    // On its own line: under the replay line-skip an old app drops exactly the unknown verb's
    // line, so SetAA must not carry siblings it would take down with it.
    _send('SetAA($_aa)');
    // Patterns (ADR 0025), each on its own line for the same reason: the tile in force for THIS
    // tool (per-tool On/Off is a shell concept, like per-tool Precision), and the Gradient's dither.
    _send(_patternDsl);
    _send('SetGradientDither(${_gradDither.dsl})');
    // Symmetry (ADR 0026), on its own line for the same line-skip reason. Global, not per tool:
    // the engine ignores it for the tools that do not mirror.
    _send(_symDsl);
    _send('SetEyedropSource(${_eyedropLayer ? 'Layer' : 'Frame'})');
    _send('SetSelectColorSource(${_selColorLayer ? 'Layer' : 'Frame'})');
    _send('SetCopySource(${_copyLayer ? 'Layer' : 'Frame'})');
    // Eraser scope (ADR 0043), on its own line: an old app's replay drops only this verb.
    _send('SetEraseScope(${_eraseFrame ? 'Frame' : 'Layer'})');
    // Eraser Intensity (ADR 0051), on its own line for the same reason.
    _send('SetEraseIntensity($_eraseIntensity)');
    // Stroke Draft (ADR 0046), on its own line for the same reason.
    _send('SetStrokeDraft($_strokeDraft)');
    _send('SetCleanEdge($_cleanEdge); SetCleanEdgeWidth(${(_cleanEdgeWidth * 1000).round()})');
    _send('SetScaleCleanEdge($_resizeCleanEdge); SetScaleCleanEdgeWidth(${(_resizeCleanEdgeWidth * 1000).round()})');
  }

  // The engine ToolKind name for the current shell tool, or null for UI-only tools (the transform
  // groups, Play, Ruler) that have no engine draw tool. Resolves the shell groupings ('Shape',
  // 'SelectShape') to the concrete engine tool their mode toggle points at.
  String? get _engineToolName {
    if (_transformTools.contains(_tool) || _tool == 'PlayPause' || _tool == 'Hand' || _tool == 'Echo' || _tool == 'Mirror' || _tool == 'Wrap' || _tool == 'Onion' || _tool == 'Ruler' || _tool == 'Text' || _tool == 'Emoji' || _tool == 'Curve') {
      return null;
    }
    if (_tool == 'Shape') return _shapeKind;
    if (_tool == 'Airbrush') return _airbrushMode;
    if (_tool == 'SelectShape') return selectShapeEngineTool(_selShapeKind);
    return _tool;
  }

  // Re-point the engine at the current tool (used after NewDocument/load, when the session's tool
  // may have reset). UI-only tools send nothing — the engine has no ToolKind for them.
  void _resendEngineTool() {
    final t = _engineToolName;
    if (t != null) _send('SelectTool($t)');
  }

  // ---- HSV / Brightness-Contrast / Levels drafts (a non-identity pending adjustment) -----------
  // Commit bakes the adjustment into the document (one undo step, the row-1 Apply of old). The
  // engine consumes the pending settings inside Apply* — its display can never show the adjustment
  // twice, even to a fetch landing before our reset — so on commit the reset's identity re-send is
  // a harmless no-op that just zeroes the slider state. Reset alone is the cancel: it zeroes the
  // settings so the display-only preview reverts. Both are driven by the Commit pill,
  // and Reset also fires on the implicit cancel when switching tools in row-3.

  void _commitHsvDraft() {
    _send('SetHsvShift($_hsvH, $_hsvS, $_hsvV)');
    _act('ApplyHsvShift()');
    _resetHsvDraft();
  }

  void _resetHsvDraft() {
    setState(() {
      _hsvH = 0;
      _hsvS = 0;
      _hsvV = 0;
    });
    _send('SetHsvShift(0, 0, 0)');
    _redraw();
  }

  void _commitBcDraft() {
    _send('SetBrightnessContrast(${_bcBright.round()}, ${1.0 + _bcContrast / 100})');
    _act('ApplyBrightnessContrast()');
    _resetBcDraft();
  }

  void _resetBcDraft() {
    setState(() {
      _bcBright = 0;
      _bcContrast = 0;
    });
    _send('SetBrightnessContrast(0, 1)');
    _redraw();
  }

  void _commitLevelsDraft() {
    _send('SetLevels($_lvLow, $_lvGammaTh, $_lvHigh)');
    _act('ApplyLevels()');
    _resetLevelsDraft();
  }

  void _resetLevelsDraft() {
    // NB the Levels identity is (0, 1000, 255), not zeros.
    setState(() {
      _lvLow = 0;
      _lvGammaTh = 1000;
      _lvHigh = 255;
    });
    _send('SetLevels(0, 1000, 255)');
    _redraw();
  }

  // Rasterize the pending figure or gradient draft into the active layer, then clear the
  // handles/buttons. Over a Live layer the engine writes an open edit back to it, or paints a
  // fresh figure or gradient on a new layer above (ADR 0073, 0074).
  void _commitShape() {
    final above = liveLayersOn && _activeLive != null && !_liveEditOpen;
    final back = _fxEdit; // a Gradient overlay under edit: Commit writes it back (ADR 0075)
    _send('ShapeCommit()');
    setState(() {
      _shapeA = null;
      _shapeB = null;
      _shapeDrag = 0;
      _shapeRot = 0;
      _triTip = 0;
    });
    _endLiveEdit();
    _refreshState();
    _redraw();
    if (above) _revealActiveLayerAfterLayout();
    _returnToEffects(back);
  }

  // Discard the pending figure draft without drawing anything.
  void _cancelShapeDraft() {
    _send('ShapeCancel()');
    setState(() {
      _shapeA = null;
      _shapeB = null;
      _shapeDrag = 0;
      _shapeRot = 0;
      _triTip = 0;
    });
    if (!_liveReopening) _endLiveEdit();
    _redraw();
  }

  // Commit the pending selection draft into the real selection. The engine tool is already
  // SelectRect/SelectEllipse, so replaying the draft as one pointer drag runs the engine's immediate
  // selection path — combining the rect/ellipse into the current selection (Replace/Add/Subtract/
  // Intersect) as one undo step — exactly as before, just deferred behind the draft.
  void _commitSelDraft() {
    if (!_hasSelDraft) return;
    final a = _selA!, b = _selB!;
    _send('PointerDown(${a.dx.round()},${a.dy.round()})');
    _send('PointerMove(${b.dx.round()},${b.dy.round()})');
    _send('PointerUp()');
    setState(() {
      _selA = null;
      _selB = null;
      _selDrag = 0;
      _selDraftEdges = const [];
    });
    _refreshState(); // pick up the new selection + undo/redo availability
    _redraw(); // the committed selection's marching ants replace the draft's
  }

  // Discard the pending selection draft without changing the selection (just drops the draft ants).
  void _cancelSelDraft() {
    setState(() {
      _selA = null;
      _selB = null;
      _selDrag = 0;
      _selDraftEdges = const [];
    });
  }

  // Commit the Poly draft: the engine tool is SelectPoly, whose pointer path IS the outline, so
  // the corners replay as one press (first corner), one move per further corner, and a release.
  // The engine closes the path, fills it even-odd and combines it into the selection as one undo
  // step. Fewer than three corners enclose nothing, so Commit waits for the third.
  void _commitPolyDraft() {
    if (_polyPts.length < 3) return;
    final pts = _polyPts;
    _send('PointerDown(${pts[0].dx.round()},${pts[0].dy.round()})');
    for (var i = 1; i < pts.length; i++) {
      _send('PointerMove(${pts[i].dx.round()},${pts[i].dy.round()})');
    }
    _send('PointerUp()');
    _dropPolyDraft();
    _refreshState();
    _redraw();
  }

  // Discard the Poly draft; the selection was never touched.
  void _cancelPolyDraft() => _dropPolyDraft();

  void _dropPolyDraft() {
    setState(() {
      _polyPts = const [];
      _polyDrag = -1;
      _polyDragNew = false;
      _polyDragOrig = null;
      _polyGrabOffset = Offset.zero;
      _polyCloseTap = null;
      _selDraftEdges = const [];
    });
  }

  // Undo inside a Poly draft takes back the corner placed last (the Draft ends with its first).
  void _undoPolyCorner() {
    if (!_hasPolyDraft) return;
    setState(() {
      _polyPts = _polyPts.sublist(0, _polyPts.length - 1);
      _polyDrag = -1;
      _polyCloseTap = null;
      _rebuildPolyDraftEdges();
    });
  }

  // Stroke Draft (ADR 0046): land every stroke of the open Draft as ONE coat and one undo step.
  void _commitStrokeDraft() {
    _send('StrokeDraftCommit()');
    _refreshState();
    _redraw();
  }

  // Discard the open Stroke Draft; the document was never touched.
  void _cancelStrokeDraft() {
    _send('StrokeDraftCancel()');
    _refreshState();
    _redraw();
  }

  // Undo inside a Stroke Draft takes back its latest stroke; the first one closes the Draft.
  void _undoStrokeDraft() {
    _send('StrokeDraftUndo()');
    _refreshState();
    _redraw();
  }

  // Control tips (ADR 0056): show [topic] in the help band, from now until another control
  // with a topic is tapped or a tool is selected. Called from the control's own tap handler:
  // the tap acts and explains at once.
  void _showHelp(HelpTopic topic) {
    setState(() {
      _helpTopic = topic;
      _helpSeq++;
    });
  }

  // The Draft chip. Turning it off commits the open Draft (the engine does, on the verb).
  // ---- Pixel tap (ADR 0067) -------------------------------------------------------------
  // With the chip on, a press starts as a provisional size-1 stroke (the pixel shows at
  // once). Lifting inside the slop keeps it: the tap. Traveling discards it and restarts the
  // stroke from the press point at the real Size: the drag, which loses nothing.

  void _setPixelTap(bool on) {
    setState(() => _pixelTap = on);
    _persistPixelTap();
    _redraw(full: false, refetchSelection: false); // the reticle gains or loses its pixel mark
  }

  // Open the provisional size-1 stroke at cell (cx,cy). Unrecorded until the press resolves.
  void _beginPixelTap(Offset pos, int cx, int cy) {
    _tapDown = pos;
    _tapCx = cx;
    _tapCy = cy;
    _tapSlop = _drawKind == PointerDeviceKind.touch ? _kPixelTapSlopTouch : _kPixelTapSlopPrecise;
    _tapJournaled = false;
    _send('SetBrushSize(1)', journal: false);
    _send('PointerDown($cx,$cy)', journal: false);
  }

  // Whether a press now at `pos`, over cell (cx,cy), is still a tap: it has not left both the
  // slop circle and the cell it landed on (at high zoom one cell is far wider than the slop).
  bool _stillPixelTap(Offset pos, int cx, int cy) =>
      (pos - _tapDown!).distance <= _tapSlop || (cx == _tapCx && cy == _tapCy);

  // Drop the provisional stroke and give the engine its Size back. Recorded only if the
  // provisional stroke already reached the Journal. False when no tap was pending.
  bool _abortPixelTap() {
    if (_tapDown == null) return false;
    final rec = _tapJournaled;
    _tapDown = null;
    _send('CancelStroke()', journal: rec);
    _send('SetBrushSize($_brushSize)', journal: rec);
    return true;
  }

  // The Precision Draw button under Pixel tap: one pixel at the reticle.
  void _plotCursor() {
    if (_pixelTapLive) {
      _send('SetBrushSize(1)');
      _send('PlotCursor()');
      _send('SetBrushSize($_brushSize)');
    } else {
      _send('PlotCursor()');
    }
  }

  void _setStrokeDraft(bool on) {
    setState(() => _strokeDraft = on);
    _send('SetStrokeDraft($on)');
    _refreshState();
    _redraw();
  }

  // Finalize the pending move draft as one undo step (drops the "pending" wash).
  void _commitMoveDraft() {
    _send('MoveDraftCommit()');
    _moveDragLast = null;
    _moveDraftStarted = false;
    _refreshState(); // clears _hasMoveDraft (move_draft → null)
    _redraw();
  }

  // Discard the pending move draft, restoring the pixels (and marquee) to where they were.
  void _cancelMoveDraft() {
    _send('MoveDraftCancel()');
    _moveDragLast = null;
    _moveDraftStarted = false;
    _refreshState();
    _redraw();
  }

  // Toggle the active paint tool's precision (off-finger reticle) mode. Remembered per tool.
  void _setPrecision(bool on) {
    if (!_precisionCapable) return;
    // Leaving precision while a pen line is mid-stroke commits it cleanly.
    if (!on && _penDown) {
      _send('CursorPenUp()');
      _penDown = false;
    }
    setState(() {
      if (on) {
        _precisionOn.add(_tool);
      } else {
        _precisionOn.remove(_tool);
      }
    });
    if (on) _parkReticle(); // park the reticle in the middle of what is being looked at
    _redraw();
  }

  // Park the reticle at the center of the visible canvas (reticle_park.dart), so it is on screen
  // however the view is zoomed or panned. With [keepIfVisible] a reticle already on screen stays
  // put. Before the first layout there is no view to read, so it parks at the canvas center.
  void _parkReticle({bool keepIfVisible = false}) {
    final box = _lastCanvasBox;
    if (box == null) {
      _setCursor(engine.width ~/ 2, engine.height ~/ 2);
      return;
    }
    final (s, off) = _view(box);
    if (keepIfVisible &&
        canvasCellVisible(x: _cursorX, y: _cursorY, box: box, scale: s, canvasTopLeft: off)) {
      _setCursor(_cursorX, _cursorY); // re-assert: the engine's cursor follows the shell mirror
      return;
    }
    final (x, y) =
        visibleCanvasCenter(box: box, scale: s, canvasTopLeft: off, canvasW: _canvasW, canvasH: _canvasH);
    _setCursor(x, y);
  }

  void _setPrimary(Color c) {
    // Remember the outgoing primary for the X Command's swap (only on a real change, so
    // re-picking the current color never collapses previous onto current).
    if (c != _primary) _previousPrimary = _primary;
    setState(() => _primary = c);
    _send('SetPrimaryColor(${_hex(c)})');
    if (_tool == 'Gradient') {
      // The gradient's first color IS the primary, so re-push the stops (refreshes a draft too).
      _sendGradientStops();
    } else if (_hasShapeDraft || _text != null || _curve != null || _hasStrokeDraft) {
      // A pending figure draft (Line/Rect/Ellipse), Text Draft, Curve Draft, or Stroke Draft is drawn in the primary color —
      // refresh its preview now instead of waiting for the next drag.
      _redraw();
    }
  }

  // The gradient's colors: the primary first, then the independent extras, evenly spaced 0..1.
  List<Color> _gradColors() => [_primary, ..._gradExtra.take(_gradCount - 1)];

  String _gradStopsDsl() {
    final colors = _gradColors();
    final n = colors.length;
    final parts = [for (var i = 0; i < n; i++) '${_hex(colors[i])}@${(i / (n - 1)).toStringAsFixed(4)}'];
    return 'SetGradientStops([${parts.join(', ')}])';
  }

  void _sendGradientStops() {
    _send(_gradStopsDsl());
    if (_hasShapeDraft) _redraw(); // a pending gradient draft updates its preview live
  }

  // Place the reticle at an absolute canvas pixel, mirroring the engine's clamping.
  void _setCursor(int x, int y) {
    _cursorX = x.clamp(0, engine.width - 1);
    _cursorY = y.clamp(0, engine.height - 1);
    _send('SetCursor($_cursorX,$_cursorY)');
  }

  // Move the reticle by a pixel delta. Uses MoveCursor so the engine still paints the precision
  // pen line while the pen is down; the local mirror clamps identically to stay in sync.
  void _moveCursor(int dx, int dy) {
    _cursorX = (_cursorX + dx).clamp(0, engine.width - 1);
    _cursorY = (_cursorY + dy).clamp(0, engine.height - 1);
    _send('MoveCursor($dx,$dy)');
  }

  // A held arrow with Hold on paints ONE stroke: the same pen segment a reticle drag opens,
  // so the whole run is one undo step. A tap stays its own step (see _nudgeCursor).
  void _nudgeCursorHoldStart() {
    if (!_penDown || _nudgeHoldStroke) return;
    _send('CursorStrokeBegin()');
    _nudgeHoldStroke = true;
  }

  // Runs in a microtask when the arrows left the tree mid-hold (a tool switch), hence `mounted`.
  // CursorStrokeEnd is a no-op if the segment is already closed (Hold turned off mid-hold).
  void _nudgeCursorHoldEnd() {
    if (!_nudgeHoldStroke) return;
    _nudgeHoldStroke = false;
    if (!mounted) return;
    _send('CursorStrokeEnd()');
    _refreshState();
  }

  void _nudgeCursor(int dx, int dy) {
    if (_penDown && !_nudgeHoldStroke) {
      // While Hold is on a tapped nudge paints, and each tap is its own undo step (like a drag).
      _send('CursorStrokeBegin()');
      _moveCursor(dx, dy);
      _send('CursorStrokeEnd()');
      _refreshState();
    } else {
      _moveCursor(dx, dy);
    }
    _redraw();
  }

  // ---- canvas view transform (fit + two-finger pan/zoom) ----

  // Screen pixels per canvas pixel when fit-to-screen (zoom == 1). Uses the cached canvas
  // size — _toCanvas runs per pointer event and used to make 3 FFI crossings each. [battery F20]
  double _fitScale(Size box) {
    final sx = box.width / _canvasW, sy = box.height / _canvasH;
    return sx < sy ? sx : sy;
  }

  // The zoom floor: _kMinZoom, or lower when that is what it takes to reach half size, the
  // Hand row's 50% chip (a small canvas fits the screen at several screen pixels per canvas
  // pixel, so 1:1 and 50% sit below a quarter of fit). Every clamp uses this, so no gesture
  // snaps back out of such a view.
  double _minZoom(Size box) => math.min(_kMinZoom, 0.5 / _fitScale(box));

  // The zoom ceiling: _kMaxZoom, or higher when the canvas is so large that 32 times fit would
  // still leave its pixels too small to aim at (6 dp at 2048 on a phone).
  double _maxZoom(Size box) => math.max(_kMaxZoom, _kMaxZoomDp / _fitScale(box));

  // Top-left of the canvas, in screen pixels, if it were centered at scale [s].
  Offset _centeredOffset(Size box, double s) =>
      Offset((box.width - _canvasW * s) / 2, (box.height - _canvasH * s) / 2);

  // The effective view: (scale = screen px per canvas px, topLeft = canvas origin in screen px),
  // for a given zoom/pan. Defaults to the current _zoom/_pan.
  (double, Offset) _view(Size box, {double? zoom, Offset? pan}) {
    final z = zoom ?? _zoom;
    final s = _fitScale(box) * z;
    return (s, _centeredOffset(box, s) + (pan ?? _pan));
  }

  // Screen-space top-left of the (storage-sized under overscan) display image. The view transform
  // keeps the *canvas* fixed; the image's origin sits `gutter` canvas-pixels up-and-left of the
  // canvas so the canvas lands at the same place either way. Equals `off` in the normal view.
  Offset _imageOffset(double scale, Offset off) {
    final gx = (_dispW - _canvasW) / 2.0;
    final gy = (_dispH - _canvasH) / 2.0;
    return off - Offset(gx * scale, gy * scale);
  }

  Offset _toCanvas(Offset local, Size box) {
    final (s, off) = _view(box);
    return Offset(((local.dx - off.dx) / s).floorToDouble(), ((local.dy - off.dy) / s).floorToDouble());
  }

  // Like _toCanvas but un-floored (sub-pixel canvas coords) — for smooth handle projection.
  Offset _toCanvasRaw(Offset local, Size box) {
    final (s, off) = _view(box);
    return Offset((local.dx - off.dx) / s, (local.dy - off.dy) / s);
  }

  void _fitView() => _glideViewTo(1.0, Offset.zero);

  // ---- the view glide (ADR 0048) ----

  // Move the view to ([zoom], [pan]) over _kViewGlide, or at once under the OS reduce-motion
  // setting. A glide already in flight is retargeted from where the view is right now.
  void _glideViewTo(double zoom, Offset pan) {
    if (MediaQuery.disableAnimationsOf(context) || (zoom == _zoom && pan == _pan)) {
      _stopViewGlide();
      setState(() {
        _zoom = zoom;
        _pan = pan;
      });
      return;
    }
    _viewFromZoom = _zoom;
    _viewFromPan = _pan;
    _viewGlideZoom = zoom;
    _viewGlidePan = pan;
    final ticker = _viewTicker ??= createTicker(_onViewGlideTick);
    if (ticker.isActive) ticker.stop(); // restart: the elapsed time counts from this target
    ticker.start();
  }

  // The zoom moves geometrically (equal ratios per unit time), which is what reads as a steady
  // zoom. The pan follows the SCALE, not the clock: a focal zoom's pan is affine in the scale,
  // so this keeps the focal point exactly still on every frame, and a Fit likewise turns about
  // one fixed point instead of swinging.
  void _onViewGlideTick(Duration elapsed) {
    final z1 = _viewGlideZoom;
    if (z1 == null) return;
    final t = elapsed.inMicroseconds / _kViewGlide.inMicroseconds;
    if (t >= 1.0) {
      _finishViewGlide();
      return;
    }
    final e = Curves.easeOutCubic.transform(t);
    final z0 = _viewFromZoom;
    final z = z0 * math.pow(z1 / z0, e).toDouble();
    final u = (z1 - z0).abs() < 1e-9 ? e : (z - z0) / (z1 - z0);
    setState(() {
      _zoom = z;
      _pan = Offset.lerp(_viewFromPan, _viewGlidePan, u)!;
    });
  }

  // End a glide ON its target. Called before anything that reads the view to place input.
  void _finishViewGlide() {
    final z1 = _viewGlideZoom;
    if (z1 == null) return;
    _stopViewGlide();
    setState(() {
      _zoom = z1;
      _pan = _viewGlidePan;
    });
  }

  void _stopViewGlide() {
    _viewGlideZoom = null;
    _viewTicker?.stop();
  }

  void _startPinch() {
    final pts = _touchPos.values.toList();
    if (pts.length < 2) return;
    _pinching = true;
    _pinchStartDist = ((pts[1] - pts[0]).distance).clamp(1.0, double.infinity);
    _pinchStartMid = (pts[0] + pts[1]) / 2;
    _pinchStartZoom = _zoom;
    _pinchStartPan = _pan;
  }

  // Focal-point pinch: the canvas point under the start midpoint stays under the live midpoint,
  // while the distance ratio drives the zoom. Pan is left unclamped (zoom-out with margins is OK).
  void _updatePinch(Size box) {
    final pts = _touchPos.values.toList();
    if (pts.length < 2) return;
    final dist = (pts[1] - pts[0]).distance;
    final mid = (pts[0] + pts[1]) / 2;
    final sFit = _fitScale(box);
    final newZoom = (_pinchStartZoom * (dist / _pinchStartDist)).clamp(_minZoom(box), _maxZoom(box));
    final (s0, off0) = _view(box, zoom: _pinchStartZoom, pan: _pinchStartPan);
    final c = (_pinchStartMid - off0) / s0; // focal point in canvas space
    final s1 = sFit * newZoom;
    final off1 = mid - c * s1; // desired top-left so the focal point sits under the live midpoint
    setState(() {
      _zoom = newZoom;
      _pan = off1 - _centeredOffset(box, s1);
    });
  }

  // Focal-point zoom: the canvas point under [focalScreen] stays put while the zoom moves to
  // [targetZoom] (clamped). The keyboard zoom steps aim at the box center; the mouse wheel and
  // trackpad pinch aim at the cursor. Pan is left unclamped, matching the pinch.
  // With [glide] the view animates there (ADR 0048), and the focal point is read from the view a
  // glide in flight is heading to, so quick repeated steps add up instead of drifting.
  void _zoomAt(Size box, Offset focalScreen, double targetZoom, {bool glide = false}) {
    if (!glide) _finishViewGlide();
    final z = targetZoom.clamp(_minZoom(box), _maxZoom(box)).toDouble();
    final (s0, off0) = _view(box, zoom: _viewGlideZoom, pan: _viewGlideZoom == null ? null : _viewGlidePan);
    final c = (focalScreen - off0) / s0; // focal point in canvas space
    final s1 = _fitScale(box) * z;
    final pan = (focalScreen - c * s1) - _centeredOffset(box, s1);
    if (glide) {
      _glideViewTo(z, pan);
      return;
    }
    setState(() {
      _zoom = z;
      _pan = pan;
    });
  }

  // One vsync tick of the playback preview: send the MEASURED elapsed ms to the engine's
  // virtual clock (real time never enters the engine — the shell picks the deltas), then
  // decode only when there is something new to show. Frames shorter than a vsync period
  // are skipped, never stretched: the preview is a refresh-rate sampling of the animation's
  // true timeline, so pacing stays wall-clock accurate up to the engine's 60 fps content
  // ceiling. While an opaque route covers the editor the ticker is muted (no sends, no
  // decodes) but its clock keeps elapsing — PlaybackClock clamps the tick after popping
  // back to maxTickUs, so playback resumes near where it left off instead of teleporting
  // (app backgrounding doesn't rely on the clamp: it auto-pauses, see
  // didChangeAppLifecycleState).
  void _onPlayTick(Duration elapsed) {
    if (!_engineReady || !_playing) return;
    // TEMPORARY: edits are still legal during playback, so any _send since our previous
    // tick (stamp mismatch) must refresh the composite even when the play frame index
    // didn't move. Snapshot BEFORE our own AdvanceClock send below (which also bumps
    // _sendSeq). Remove once edit-during-playback is made illegal. (Ticker mode only —
    // in timer mode an edit's own _redraw refreshes the composite through the R1
    // presenter, which composites the play frame while playing.)
    final editsSeen = _sendSeq != _playSeenSendSeq;
    // The shared stopwatch — not the Ticker's own elapsed — is the time source, so
    // ticker↔timer mode switches keep one continuous timeline. [battery R3]
    final ms = _playClock.advance(_playStopwatch.elapsedMicroseconds);
    if (ms > 0) _send('AdvanceClock($ms)', activity: false);
    _playSeenSendSeq = _sendSeq;
    final (frame, nextUs) = engine.playStatus; // one O(log n) scalar [battery F15]
    if (frame != _playShownFrame || editsSeen) _showPlayFrame(frame);
    _maybeParkOnTimer(nextUs);
  }

  // [battery R3] The hybrid clock's slow half: when the next visible frame change is
  // further away than ~2 display frames, vsync frame production buys nothing — stop the
  // ticker and arm a one-shot timer to the boundary (the always-on ticker measured
  // ~750 mW for a 2 fps animation on the 120 Hz Pixel, docs/battery/BASELINE.md). Fast
  // content stays on the ticker with its device-verified wall-clock pacing untouched.
  // The engine's reported wait is a lower bound, so a frame can never show late; at
  // worst the timer fires just before the boundary and re-arms once.
  static const int _kPlayTimerModeUs = 34000; // ≈2×60 Hz frames; >~29 fps content stays vsync

  /// The ONE place a newly displayed Playhead frame is published. Playback advances through two
  /// paths — the vsync ticker for fast content and a parked timer for anything slower than
  /// ~29 fps [battery R3] — and ordinary pixel-art timing (100 ms/frame) spends nearly all its
  /// time on the TIMER path. Wiring row-1's live frame counter into only one of them left the
  /// counter frozen for every realistic animation, so both now route through here.
  void _showPlayFrame(int frame) {
    _playShownFrame = frame;
    _playheadVN.value = frame; // row-1's live frame counter (no full-tree rebuild)
    if (_playFollow) _followPlayhead(frame);
    // Route through the presenter (single _imageVN publisher; no full-tree setState, so the
    // row-3 tiles stay stable and tappable during playback). [battery R1]
    _redraw(full: false, refetchSelection: false);
  }

  // Follow: keep the Playhead's tile in view on the film strip. A jump, never an animated
  // scroll: at playback speed the next tick would land in the middle of the last one's ease.
  void _followPlayhead(int frame) {
    if (!_filmCtrl.hasClients || _filmTileExtent <= 0) return;
    final pos = _filmCtrl.position;
    final start = 4 + frame * _filmTileExtent; // 4 = the strip's leading padding
    final end = start + _filmTileExtent;
    double target;
    if (start < pos.pixels) {
      target = start;
    } else if (end > pos.pixels + pos.viewportDimension) {
      target = end - pos.viewportDimension;
    } else {
      return;
    }
    final maxExtent = math.max(0.0, engine.frameCount * _filmTileExtent + 8 - pos.viewportDimension);
    _filmCtrl.jumpTo(target.clamp(0.0, maxExtent).toDouble());
  }

  void _maybeParkOnTimer(int nextUs) {
    if (nextUs <= _kPlayTimerModeUs) return;
    _playTicker?.stop();
    _playTimer?.cancel();
    _playTimer = Timer(Duration(microseconds: nextUs), _onPlayTimerFire);
  }

  void _onPlayTimerFire() {
    if (!_engineReady || !_playing) return;
    // A planned wait to a frame boundary, not a stall — unclamped, or slow content
    // would be paced at maxTickUs and drift off the wall clock. [battery R3]
    final ms = _playClock.advanceUnclamped(_playStopwatch.elapsedMicroseconds);
    if (ms > 0) _send('AdvanceClock($ms)', activity: false);
    _playSeenSendSeq = _sendSeq;
    final (frame, nextUs) = engine.playStatus;
    if (frame != _playShownFrame) _showPlayFrame(frame);
    if (nextUs > _kPlayTimerModeUs) {
      _playTimer = Timer(Duration(microseconds: nextUs), _onPlayTimerFire);
    } else if (!(_playTicker?.isActive ?? true)) {
      _playTicker?.start(); // content sped up — back to vsync pacing
    }
  }

  void _play() {
    if (engine.shownFrameCount <= 1) return; // hidden frames do not play (ADR 0082)
    setState(() => _playing = true);
    _send('Play()', activity: false);
    _playClock.reset();
    _playStopwatch
      ..reset()
      ..start(); // the run's single time source, across ticker AND timer modes [battery R3]
    _playShownFrame = -1; // force the first tick to decode the starting frame's composite
    _playheadVN.value = engine.playFrame; // starts at the Active target (engine contract)
    _playSeenSendSeq = _sendSeq; // the Play() send itself is not an "edit"
    _playTicker ??= createTicker(_onPlayTick);
    _playTicker!
      ..stop() // defensive restart guard (start() asserts if active), mirrors the old cancel()
      ..start();
  }

  void _pause() {
    _playTicker?.stop();
    _playTimer?.cancel(); // the hybrid clock's timer half [battery R3]
    _playTimer = null;
    _playStopwatch.stop();
    setState(() => _playing = false);
    _send('Pause()', activity: false);
    _redraw();
  }

  // Echo (ADR 0049): re-apply swatch [slot] of the strip to the target the row-1 switch names.
  // The span is whichever of This frame, Before and After are lit; the engine runs it in one
  // undo step. A lit segment with no frames on its side (Before on the first frame) adds
  // nothing, and a span that holds no frame at all sends nothing, so the journal records no
  // empty Echo. On this frame alone, the advance chip steps to the next frame afterwards
  // (stopping at the last one, never wrapping, so a run of taps cannot start the animation over).
  void _echoApply(int slot) {
    final scope = _echoFrame ? 'frame' : 'layer';
    final before = _echoBefore && engine.activeFrame > 0;
    final after = _echoAfter && engine.activeFrame + 1 < engine.frameCount;
    if (!_echoThis && !before && !after) return;
    final span = [if (before) 'before', if (_echoThis) 'this', if (after) 'after'].join('+');
    _act(span == 'this' ? 'Echo($slot, $scope)' : 'Echo($slot, $scope, $span)');
    if (_echoAdvance && _echoThisOnly && engine.activeFrame + 1 < engine.frameCount) {
      _clearLayerGroup(); // the move-group indexed the previous frame's layer stack
      _act('SetActiveFrame(${engine.activeFrame + 1})');
      _ensureActiveFrameVisible();
    }
  }

  // Pin or unpin a swatch of the Echo strip: a pinned one keeps its slot (ADR 0049).
  void _echoTogglePin(int slot, bool pinned) {
    HapticFeedback.selectionClick();
    _act('EchoPin($slot, ${!pinned})');
  }

  // Step to the previous (delta = -1) or next (delta = +1) animation frame, wrapping around the
  // ends. Pressing either auto-pauses playback first (the Play tool's contract).
  void _stepFrame(int delta) {
    if (_playing) _pause();
    final n = engine.frameCount;
    if (n <= 1) return;
    final next = ((engine.activeFrame + delta) % n + n) % n;
    _clearLayerGroup(); // the move-group indexed the previous frame's layer stack
    _act('SetActiveFrame($next)');
    _ensureActiveFrameVisible();
  }

  // The Select tool's Expand / Contract buttons: ask for the thickness and shape, then grow or
  // shrink the selection mask (one undo step). The dialog opens on the values used last; both
  // buttons share them, remembered (ADR 0068). Cancel changes nothing.
  Future<void> _growSelectionDialog({required bool expand}) async {
    final r = await showSelectionGrowDialog(context, expand: expand, thickness: _selGrowBy, shape: _selGrowShape);
    if (r == null || !mounted) return;
    setState(() {
      _selGrowBy = r.thickness;
      _selGrowShape = r.shape;
    });
    final verb = expand ? 'ExpandSelection' : 'ContractSelection'; // l10n-ignore: DSL verbs
    unawaited(_busyThen(() => _act('$verb(${r.thickness}, ${r.shape})')));
  }

  // "Go to…" — prompt for a 1-based frame number and jump to it. Auto-pauses playback first; an
  // empty/out-of-range entry is clamped, and Cancel leaves the active frame unchanged.
  Future<void> _gotoFrameDialog() async {
    if (_playing) _pause();
    final n = engine.frameCount;
    final ctrl = TextEditingController(text: '${engine.activeFrame + 1}');
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    final entered = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.gotoFrameTitle),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: ctx.l10n.gotoFrameLabel(n)),
          onSubmitted: (s) => Navigator.pop(ctx, int.tryParse(s.trim())),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())), child: Text(ctx.l10n.gotoFrameGo)),
        ],
      ),
    );
    if (entered == null || !mounted) return;
    final target = (entered - 1).clamp(0, n - 1);
    if (target != engine.activeFrame) _clearLayerGroup();
    _act('SetActiveFrame($target)');
    _ensureActiveFrameVisible();
  }

}
