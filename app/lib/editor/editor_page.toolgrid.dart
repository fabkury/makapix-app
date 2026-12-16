part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// Row-3 reorderable tool grid + its tiles, the shared slider/toggle/mini-button
// controls, and the new-document dialog.
extension _EditorToolgrid on _EditorPageState {
  // `selected` = the active draw tool (blue). `active` = a tool whose mode is on (Onion: amber).
  // `enabled` = false dims the tile (e.g. Undo/Redo when there's nothing to undo/redo).
  Widget _tileVisual(ToolDef t, {required bool selected, bool hover = false, bool active = false, bool enabled = true}) =>
      ToolTile(t,
          selected: selected,
          hover: hover,
          active: active,
          // The Mirror tile's border says which mode is on (ADR 0054).
          // The Wrap tile wears one violet border for any on-mode (ADR 0057).
          activeColor: switch (t.dsl) {
            'Mirror' => kMirrorModeColors[_symMode],
            'Wrap' => _wrapOn ? kWrapOnColor : null,
            _ => null,
          },
          enabled: enabled,
          scale: _chromeScale);

  // A tile that is "on" beyond being selected: Onion while onion skinning is on, the Mirror
  // tool while mirror drawing is on, Wrap while an edge wraps. Each is a selectable tool that
  // stays lit while another tool draws.
  bool _actionActive(String dsl) =>
      (dsl == 'Onion' && _onion) || (dsl == 'Mirror' && _symOn) || (dsl == 'Wrap' && _wrapOn);

  bool _actionEnabled(String dsl) {
    // A pending move draft makes Undo/Redo live so either can discard it (see _doToolAction), even
    // when there's no committed history to step through.
    // A Stroke Draft likewise: Undo takes back its latest stroke (ADR 0046).
    // A Poly draft too: Undo takes back its last corner; and a Curve Draft, its last change.
    if (dsl == 'Undo') return _hasMoveDraft || _hasStrokeDraft || _pointDraftOpen || _state['can_undo'] == true;
    // The Redo tile is also the Repeat tile (ADR 0017): live when there's a move draft to
    // discard, history to redo, or — with the redo stack empty — a repeatable op to re-execute.
    if (dsl == 'Redo') {
      if (_hasStrokeDraft) return false; // no Redo or Repeat inside a Stroke Draft (ADR 0046)
      if (_pointDraftOpen) return false; // nor inside a Poly or Curve draft
      return _hasMoveDraft || _state['can_redo'] == true || _state['can_repeat'] == true;
    }
    return true;
  }

  // ADR 0017: the Redo tile shows its Repeat face — icon and label switch — exactly when a tap
  // would repeat: no move draft to discard, no redo history, and the engine holds a repeatable
  // op. Precedence (discard draft > redo > repeat) mirrors _doToolAction's dispatch below.
  bool get _redoTileShowsRepeat =>
      !_hasMoveDraft &&
      !_hasStrokeDraft &&
      !_pointDraftOpen &&
      _state['can_redo'] != true &&
      _state['can_repeat'] == true;

  // Fire an action tool's action/toggle (not a tool selection).
  void _doToolAction(String dsl) {
    switch (dsl) {
      case 'Undo':
        // Undo/Redo first discard an in-progress move draft (same as navigating away or Cancel);
        // they only step the committed history once no draft is pending.
        if (_tf != null) {
          _closeTfBox(commit: false, back: false); // as a move draft: Undo first lets go of it
        } else if (_hasMoveDraft) {
          _cancelMoveDraft();
        } else if (_hasStrokeDraft) {
          _undoStrokeDraft();
        } else if (_polyDraftOpen) {
          _undoPolyCorner();
        } else if (_curveDraftOpen) {
          _undoCurve();
        } else if (_state['can_undo'] == true) {
          _act('Undo()');
        }
        break;
      case 'Redo':
        if (_tf != null) {
          _closeTfBox(commit: false, back: false);
        } else if (_hasMoveDraft) {
          _cancelMoveDraft();
        } else if (_hasStrokeDraft || _pointDraftOpen) {
          // Nothing: a Stroke Draft, a Poly draft or a Curve Draft has no redo (the tile is disabled).
        } else if (_state['can_redo'] == true) {
          _act('Redo()');
        } else if (_state['can_repeat'] == true) {
          // At the head of history the tile means Repeat (ADR 0017): re-execute the last
          // repeatable op on the current frame/layer/selection.
          _act('Repeat()');
        }
        break;
    }
  }

  // A single row-3 tool tile. Tap selects; long-press-drag reorders with live preview. `others` is
  // the order minus the dragged tool, used to map a hovered tile to a drop index.
  Widget _toolTile(String dsl, List<String> others) {
    final isAction = _actionTools.contains(dsl);
    final t = _toolDef(dsl);
    final selected = !isAction && dsl == _tool;
    final active = _actionActive(dsl);
    final enabled = !isAction || _actionEnabled(dsl);
    final isDragged = dsl == _dragTool;
    // A GlobalKey so the dragged tile's State (and its ongoing drag) survives being re-parented
    // between the top and bottom Rows as the live preview reflows. Also used to read its bounds.
    // It is cached per tool (_toolSlotKeys), never built here: until 2026-11-17 this was
    // GlobalObjectKey('toolslot_$dsl'), which compares by identity, and an interpolated string
    // is a new object on every build — so every rebuild remounted every tile, the drag's
    // onDragEnd never fired, and no reorder was ever committed or saved.
    final key = _toolSlotKeys.putIfAbsent(dsl, () => GlobalKey(debugLabel: 'toolslot_$dsl'));
    return DragTarget<String>(
      key: key,
      onWillAcceptWithDetails: (d) => d.data != dsl,
      onMove: (d) {
        final oi = others.indexOf(dsl);
        if (oi < 0) return;
        var insert = oi;
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box != null) {
          final center = box.localToGlobal(box.size.center(Offset.zero));
          // d.offset is the dragged feedback's top-left (child anchor); every tile shares
          // this tile's size, so half its width locates the feedback's midpoint. The tile
          // goes after the hovered one once its midpoint crosses the hovered midpoint.
          if (d.offset.dx + box.size.width / 2 > center.dx) insert = oi + 1;
        }
        if (_dropIndex != insert) {
          // A sharp tick at the exact moment the tiles reflow: the dragging finger hides the
          // grid, so the reorganization must be feelable, not just visible. (No-op on desktop.)
          HapticFeedback.selectionClick();
          setState(() => _dropIndex = insert);
        }
      },
      builder: (ctx, cand, rej) {
        // While dragged, this tile shows a placeholder gap at its live position (the preview slot).
        final gap = Container(
          width: 54 * _chromeScale,
          height: 42 * _chromeScale,
          margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.amber, width: 2),
            color: const Color(0x224080C0),
          ),
        );
        return LongPressDraggable<String>(
          data: dsl,
          // Child anchor: the feedback starts exactly over the tile — no jump at pick-up —
          // and tracks the finger 1:1 from there. (The pointer strategy snaps the tile's
          // corner to the fingertip, a visible half-tile hop the moment the drag engages.)
          dragAnchorStrategy: childDragAnchorStrategy,
          onDragStarted: () => setState(() {
            _dragTool = dsl;
            // start the gap where the tool currently sits (insertion index into the others list,
            // in visible space — the grid may hide the pinned tile in 3-row mode)
            final visible = _visibleOrder(_toolOrder);
            _dropIndex = visible.indexOf(dsl).clamp(0, visible.length - 1);
          }),
          onDragEnd: (_) => _commitToolDrag(),
          feedback: Material(color: Colors.transparent, child: _tileVisual(t, selected: true)),
          childWhenDragging: gap,
          child: GestureDetector(
            onTap: () => isAction ? _doToolAction(dsl) : _selectTool(dsl),
            child: _tileVisual(t, selected: selected && !isDragged, active: active, enabled: enabled),
          ),
        );
      },
    );
  }

  // A pinned action tile (Undo/Redo): fixed at the left of row-3, never scrolls, not reorderable.
  // Hold either one (right-click on desktop) for the History list (ADR 0063), whatever face
  // the Redo tile wears and whether or not the tile is enabled.
  Widget _pinnedActionTile(ToolDef def) {
    return GestureDetector(
      onTap: () => _doToolAction(def.dsl),
      onLongPress: _openHistory,
      onSecondaryTap: _openHistory,
      child: _tileVisual(def, selected: false, enabled: _actionEnabled(def.dsl)),
    );
  }

  // ---- History (ADR 0063) ---------------------------------------------------------------

  HistoryList _readHistory() => _engineReady ? HistoryList.parse(engine.historyJson()) : HistoryList.empty;

  // The History list: every step the engine still keeps, newest on top; a tap jumps there and
  // the sheet stays open. The scrim is transparent because the canvas above the sheet IS the
  // preview. Inside a Move draft or a Stroke Draft the Undo tile does not step the history
  // (it discards the draft, or takes back the Draft's last stroke), so there is no list to
  // offer until the draft is settled.
  void _openHistory() {
    if (!_engineReady || _hasMoveDraft || _hasStrokeDraft || _pointDraftOpen) return;
    _finishInteraction(); // a stroke in flight becomes a step before the list is read
    if (_playing) _pause();
    showAppSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      barrierColor: Colors.transparent,
      builder: (ctx) => HistorySheet(
        read: _readHistory,
        onJump: _historyJump,
        frameCount: () => engine.frameCount,
      ),
    );
  }

  // Jump to a state of the timeline (0 = the Start, k = just after step k-1): one UndoSteps
  // or RedoSteps through the same funnel a tap on the Undo tile takes, so the Journal, the
  // autosave gate, and the refresh all come along.
  void _historyJump(int state) {
    final dsl = historyJumpDsl(_readHistory().pos, state);
    if (dsl != null) _act(dsl);
  }

  // The pinned 3rd tile (3-row mode only): defaults to Pencil, but long-press picks any tool. It tap-
  // routes exactly like the grid's tile for that tool — an action tool fires via
  // _doToolAction; every other tool (incl. Play, whose controls live in row-1) selects via
  // _selectTool — so each tool keeps the behavior it has in the grid.
  Widget _pinnedThirdTile() {
    final dsl = _pinnedThirdTool;
    final isAction = _actionTools.contains(dsl);
    final t = _toolDef(dsl);
    final selected = !isAction && dsl == _tool;
    final active = _actionActive(dsl);
    final enabled = !isAction || _actionEnabled(dsl);
    return GestureDetector(
      onTap: () => isAction ? _doToolAction(dsl) : _selectTool(dsl),
      onLongPress: _pinnedThirdConfigSheet,
      onSecondaryTap: _pinnedThirdConfigSheet,
      child: _tileVisual(t, selected: selected, active: active, enabled: enabled),
    );
  }

  // Long-press the pinned 3rd slot → pick which tool it holds. Lists every tool, alphabetical in
  // the UI language like the Show/hide tools sheet (Undo/Redo are the
  // fixed slots 1&2 and never appear in `tools`); the choice hides the tool from the grid and
  // persists. Leading uses iconWidget (not a raw Icon) because tool icons can be custom MpxIcons.
  void _pinnedThirdConfigSheet() {
    if (_playing) _pause();
    showAppSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      builder: (ctx) => _sheetScaffold(ctx, [
        _sheetSection(ctx.l10n.pinnedToolTitle),
        for (final t in toolsAlphabetical(ctx.l10n))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            selected: t.dsl == _pinnedThirdTool,
            selectedTileColor: const Color(0x224080C0),
            leading: t.iconWidget(size: 22, color: t.dsl == _pinnedThirdTool ? Colors.white : Colors.white70),
            title: Text(t.name(context.l10n)),
            trailing: t.dsl == _pinnedThirdTool ? const Icon(Icons.check, color: Color(0xFF4080C0)) : null,
            onTap: () {
              Navigator.pop(ctx);
              if (t.dsl == _pinnedThirdTool) return;
              setState(() => _pinnedThirdTool = t.dsl);
              _persistPinnedThirdTool();
              _syncMirrorToShown(); // unpinning a hidden Mirror tool takes it off screen
            },
          ),
      ]),
    );
  }

  // ☰ → View → Show/hide tools… (ADR 0018). Every catalog tool, alphabetical in the UI language
  // (toolsAlphabetical; Undo/Redo are the fixed slots and never appear in `tools`), hidden and
  // visible mixed in one list so a row never moves when toggled, a check on the visible ones. Tapping a row toggles it,
  // the grid behind reflows at once, and the sheet stays open (StatefulBuilder re-renders the rows
  // from the page state _setToolHidden just changed). Hidden rows are dimmed; the active tool is
  // marked (hiding it is allowed — it stays active); the last visible tool's row is inert (the
  // one-visible floor); "Show all" restores every tool. Leading uses iconWidget (custom MpxIcons).
  void _showHideToolsSheet() {
    if (_playing) _pause();
    showAppSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final all = tools.map((t) => t.dsl).toList();
          final atFloor = !canHideAnotherTool(_hiddenTools, all);
          final n = _hiddenTools.length;
          return _sheetScaffold(ctx, [
            _sheetSection(ctx.l10n.toolsInToolbar),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.visibility_outlined, size: 22, color: n == 0 ? Colors.white38 : Colors.white),
              title: Text(ctx.l10n.toolsShowAll,
                  style: TextStyle(color: n == 0 ? Colors.white38 : Colors.white)),
              subtitle: Text(n == 0 ? ctx.l10n.toolsAllShown : ctx.l10n.toolsHiddenCount(n),
                  style: const TextStyle(fontSize: 11, color: Colors.white54)),
              onTap: n == 0 ? null : () => setSheet(_showAllTools),
            ),
            const Divider(height: 1),
            for (final t in toolsAlphabetical(ctx.l10n))
              _showHideToolRow(t, atFloor: atFloor, setSheet: setSheet),
          ]);
        },
      ),
    );
  }

  Widget _showHideToolRow(ToolDef t, {required bool atFloor, required StateSetter setSheet}) {
    final hidden = _hiddenTools.contains(t.dsl);
    final isActive = !_actionTools.contains(t.dsl) && t.dsl == _tool;
    final onNow = _actionActive(t.dsl);
    final locked = !hidden && atFloor; // the last visible tool cannot be hidden
    final fg = hidden ? Colors.white38 : Colors.white;
    final l10n = context.l10n;
    final note = [
      if (isActive) l10n.toolNoteActive,
      // Mirror names its mode instead (its name's gender differs from Onion's "on" note in
      // several languages).
      if (onNow)
        switch (t.dsl) {
          'Mirror' => _symLabel,
          'Wrap' => _wrapLabel,
          _ => l10n.toolNoteOn,
        },
      if (locked) l10n.toolNoteLastVisible,
    ].join(' · ');
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: t.iconWidget(size: 22, color: fg),
      title: Text(t.name(context.l10n), style: TextStyle(color: fg)),
      subtitle: note.isEmpty
          ? null
          : Text(note, style: TextStyle(fontSize: 11, color: hidden ? Colors.white24 : Colors.white54)),
      trailing: hidden ? null : const Icon(Icons.check, color: Color(0xFF4080C0)),
      onTap: locked ? null : () => setSheet(() => _setToolHidden(t.dsl, !hidden)),
    );
  }

  Widget _buildToolBar({Axis axis = Axis.horizontal}) {
    // Render from the live display order (visible space: 3-row mode hides the pinned tile, which is
    // pinned beside Undo/Redo instead). Long-press any tile to drag it; the rest reflow in real time, and the order
    // is committed on release. The "others" list (visible order minus the dragged tool) is the
    // index space for drop positions.
    //
    // Portrait: N bands of tiles scrolling horizontally, pinned Undo/Redo column at the left.
    // Landscape (vertical): the grid transposes — N tiles per row, rows scrolling vertically,
    // pinned Undo/Redo (+3rd) as a fixed top row. Tiles flow row-major left→right in BOTH modes,
    // so the drag-reorder drop-index math is shared.
    final vertical = axis == Axis.vertical;
    final order = _displayToolOrder();
    final others = _dragTool == null ? order : _visibleOrder(_toolOrder.where((t) => t != _dragTool).toList());
    final n = order.length;
    final bandsN = _threeRowToolbar ? 3 : 2; // portrait: band count; landscape: tiles per row
    final shape = toolGridShape(n: n, threeBands: _threeRowToolbar, vertical: vertical);
    final gridRows = [
      for (var r = 0; r < shape.bands; r++)
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = r * shape.perBand; i < n && i < (r + 1) * shape.perBand; i++) _toolTile(order[i], others),
        ]),
    ];
    // Undo / Redo (+ the configurable 3rd tile in 3-row/3-wide mode) pinned — fixed, don't scroll
    // with the rest.
    final pinned = Flex(
      direction: vertical ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _pinnedActionTile(undoToolDef),
        _pinnedActionTile(_redoTileShowsRepeat ? repeatToolDef : redoToolDef),
        if (_threeRowToolbar) _pinnedThirdTile(),
      ],
    );
    final grid = StripScroller(
      axis: axis,
      controller: _toolGridCtrl,
      child: SingleChildScrollView(
        controller: _toolGridCtrl,
        scrollDirection: axis,
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: gridRows),
      ),
    );
    // Band size derives from the (possibly tablet-scaled) tile size: tile + 3px margin each side,
    // plus 4px of band padding in the fixed dimension.
    final s = _chromeScale;
    if (vertical) {
      return Container(
        width: bandsN * (54 * s + 6),
        color: const Color(0xFF15171A),
        child: Column(children: [
          pinned,
          Container(height: 1, color: Colors.black26),
          Expanded(child: grid),
        ]),
      );
    }
    return Container(
      height: bandsN * (42 * s + 6) + 4,
      color: const Color(0xFF15171A),
      child: Row(children: [
        pinned,
        Container(width: 1, color: Colors.black26),
        Expanded(child: grid),
      ]),
    );
  }

  Widget _slider(double v, double min, double max, ValueChanged<double> onChanged,
      {VoidCallback? onChangeEnd, double gearRatio = _kSliderGearRatio, HelpTopic? help}) {
    return SizedBox(
      width: 120,
      // ADR 0010: every row-1 control drag is an in-flight Gesture. The first tick latches it
      // (with a revert to the pre-drag value), so a competing Command finishes it and Esc/Undo
      // cancel it back. The dead flag is what closes G-08: once a tool switch has ended the drag,
      // the still-held slider stops writing — into the new tool's memory or anywhere else.
      child: GearedSlider(
        value: v,
        min: min,
        max: max,
        gearRatio: gearRatio,
        onChanged: (nv) {
          if (_controlDragDead) return;
          // The slider explains itself as soon as its thumb moves (ADR 0056).
          if (help != null && _helpTopic != help) _showHelp(help);
          _beginControlDrag(v, onChanged);
          onChanged(nv);
        },
        onChangeEnd: () {
          _endControlDrag();
          onChangeEnd?.call();
        },
      ),
    );
  }

  // A row-1 slider with a tappable label: tapping the "Name value" label opens a numeric
  // text-entry dialog so the exact value can be typed instead of dragged. The text path and
  // the drag path share the same [onChanged], keeping behavior identical.
  //
  // [typedMax] (2026-11-28) lets the typed path reach past the slider: Size and Width drag
  // across their everyday range and type up to 255. A value above [max] pins the thumb at the
  // right end and stays put until a drag to the left, which resumes from [max].
  void _labeledSlider(List<Widget> children, String name, double value, double min, double max,
      ValueChanged<double> onChanged,
      {bool integer = true,
      int decimals = 1,
      VoidCallback? onChangeEnd,
      double? typedMax,
      double gearRatio = _kSliderGearRatio,
      HelpTopic? help}) {
    final shown = integer ? value.round().toString() : fmtFixed(value, decimals);
    children.add(InkWell(
      onTap: () {
        if (help != null) _showHelp(help);
        _editSliderValue(name, value, min, typedMax ?? max, onChanged,
            integer: integer, decimals: decimals, onChangeEnd: onChangeEnd);
      },
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Text('$name $shown',
            style: const TextStyle(
                fontSize: 11,
                color: Colors.white60,
                decoration: TextDecoration.underline,
                decorationColor: Colors.white24)),
      ),
    ));
    children.add(_slider(value, min, max, onChanged, onChangeEnd: onChangeEnd, gearRatio: gearRatio, help: help));
  }

  // Like _labeledSlider, but the slider position is LOGARITHMIC across [min,max], so the geometric
  // midpoint (e.g. 1.0 for 0.2..5) sits at the center and each half spans the same ratio. The label
  // taps to type an exact value. `onChanged` receives the real value (not the slider position).
  void _labeledLogSlider(List<Widget> children, String name, double value, double min, double max,
      ValueChanged<double> onChanged,
      {HelpTopic? help}) {
    final v = value.clamp(min, max);
    final lmin = math.log(min), lmax = math.log(max);
    double posOf(double x) => (math.log(x) - lmin) / (lmax - lmin); // value → 0..1
    double valOf(double t) => math.exp(lmin + t * (lmax - lmin)); // 0..1 → value
    children.add(InkWell(
      onTap: () {
        if (help != null) _showHelp(help);
        _editSliderValue(name, v, min, max, onChanged, integer: false);
      },
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Text('$name ${fmtFixed(v, 2)}',
            style: const TextStyle(
                fontSize: 11,
                color: Colors.white60,
                decoration: TextDecoration.underline,
                decorationColor: Colors.white24)),
      ),
    ));
    children.add(_slider(posOf(v), 0, 1, (t) => onChanged(valOf(t)), help: help));
  }

  Future<void> _editSliderValue(String name, double value, double min, double max,
      ValueChanged<double> onChanged,
      {required bool integer, int decimals = 1, VoidCallback? onChangeEnd}) async {
    String fmt(double d) => integer ? d.round().toString() : fmtFixed(d, decimals);
    final ctrl = TextEditingController(text: integer ? value.round().toString() : fmtFixed(value, 2));
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    final entered = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(name),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.numberWithOptions(decimal: !integer, signed: min < 0),
          decoration: InputDecoration(labelText: ctx.l10n.sliderValueRange(fmt(min), fmt(max))),
          // A decimal comma too (the decimal keyboard of many languages has no point).
          onSubmitted: (s) => Navigator.pop(ctx, double.tryParse(s.trim().replaceAll(',', '.'))),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim().replaceAll(',', '.'))), child: Text(ctx.l10n.commonOk)),
        ],
      ),
    );
    if (entered != null && entered.isFinite) {
      onChanged(entered.clamp(min, max).toDouble());
      onChangeEnd?.call(); // a typed exact value settles like a drag end [battery F5]
    }
  }

  // [onTap] null = shown but disabled. [help] is one control tip per segment (ADR 0056):
  // a tap on a segment shows that segment's tip in the help band.
  Widget _toggle(List<String> opts, int sel, ValueChanged<int>? onTap, {List<HelpTopic>? help}) {
    assert(help == null || help.length == opts.length);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ToggleButtons(
        isSelected: List.generate(opts.length, (i) => i == sel),
        onPressed: onTap == null || help == null
            ? onTap
            : (i) {
                onTap(i);
                _showHelp(help[i]);
              },
        constraints: const BoxConstraints(minHeight: 30, minWidth: 44),
        borderRadius: BorderRadius.circular(6),
        children: opts
            .map((o) => Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(o, style: const TextStyle(fontSize: 11))))
            .toList(),
      ),
    );
  }

  // Icon variant of _toggle for options that read better as glyphs than words (e.g. the brush
  // Shape toggle's circle/square). Slimmer segments than the text toggle (36 vs 44 min-width);
  // [tooltips] keeps the old wording reachable via long-press.
  Widget _iconToggle(List<IconData> icons, List<String> tooltips, int sel, ValueChanged<int> onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ToggleButtons(
        isSelected: List.generate(icons.length, (i) => i == sel),
        onPressed: onTap,
        constraints: const BoxConstraints(minHeight: 30, minWidth: 36),
        borderRadius: BorderRadius.circular(6),
        children: [
          for (var i = 0; i < icons.length; i++)
            Tooltip(message: tooltips[i], child: Icon(icons[i], size: 16)),
        ],
      ),
    );
  }

  // _iconToggle for glyphs that aren't IconData — e.g. the Shape tool's custom-painted
  // kind glyphs, which redraw filled vs hollow to track the Fill/Outline mode.
  Widget _glyphToggle(List<Widget> glyphs, List<String> tooltips, int sel, ValueChanged<int> onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ToggleButtons(
        isSelected: List.generate(glyphs.length, (i) => i == sel),
        onPressed: onTap,
        constraints: const BoxConstraints(minHeight: 30, minWidth: 36),
        borderRadius: BorderRadius.circular(6),
        children: [
          for (var i = 0; i < glyphs.length; i++) Tooltip(message: tooltips[i], child: glyphs[i]),
        ],
      ),
    );
  }

  Widget _miniBtn(String s, VoidCallback? onTap) {
    return Padding(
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
  }

  // [onLongPress] also answers a desktop right-click (the app's long-press convention).
  Widget _swatchButton(Color c, VoidCallback onTap, {VoidCallback? onLongPress}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: AlphaSwatch(color: c, width: 30, height: 30, diagonal: true, borderRadius: 4, borderColor: Colors.white54),
      ),
    );
  }

  Future<void> _newDialog() async {
    final spec = await showDialog<_NewDocumentSpec>(
      context: context,
      builder: (_) => _NewDocumentDialog(memBudget: _memHardBudget),
    );
    if (spec != null) {
      final (:w, :h, :title) = spec;
      // A new canvas is a new library drawing; the previous one stays saved in My Drawings. The
      // optional title lands on the library entry exactly as a rename would (blank = Untitled).
      await _switchToNewDrawing(title: title.isEmpty ? defaultDrawingTitle : title, mutateEngine: () {
        _send('NewDocument($w,$h)');
        _resendEngineTool();
        _clubSource = null;
      });
      if (mounted) {
        _refreshState();
        _redraw();
      }
    }
  }
}

// What the New-document dialog pops on Create: the canvas size plus the optional title, already
// trimmed (empty = the caller's "Untitled" default).
typedef _NewDocumentSpec = ({int w, int h, String title});

// The New-document dialog: an optional title (top, not autofocused so the size chips stay above
// the phone keyboard; trimmed, capped at [kDrawingTitleMaxLength] like the rename dialog), then
// free-form width × height within the engine's limits ([Engine.canvasAllowed], ADR 0092), with
// square presets as shortcuts. Sizes Makapix Club won't accept (the hardcoded
// ClubSizeRules: free-form band + small-size whitelist) get a red alert but remain creatable —
// the editor is deliberately not limited to publishable sizes. Pops a [_NewDocumentSpec].
class _NewDocumentDialog extends StatefulWidget {
  final int memBudget;
  const _NewDocumentDialog({required this.memBudget});
  @override
  State<_NewDocumentDialog> createState() => _NewDocumentDialogState();
}

class _NewDocumentDialogState extends State<_NewDocumentDialog> {
  final _title = TextEditingController();
  final _w = TextEditingController(text: '64');
  final _h = TextEditingController(text: '64');

  @override
  void dispose() {
    _title.dispose();
    _w.dispose();
    _h.dispose();
    super.dispose();
  }

  _NewDocumentSpec _spec(int w, int h) => (w: w, h: h, title: _title.text.trim());

  int? _dim(TextEditingController c) {
    final v = int.tryParse(c.text.trim());
    return (v != null && v >= Engine.minDim && v <= Engine.maxDim) ? v : null;
  }

  Widget _field(TextEditingController c, String label) {
    return Expanded(
      child: TextField(
        controller: c,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        maxLength: 4,
        decoration: InputDecoration(labelText: label, counterText: '', isDense: true),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = _dim(_w), h = _dim(_h);
    final inRange = w != null && h != null;
    final valid = inRange && Engine.canvasAllowed(w, h);
    final clubOk = !valid || ClubSizeRules.accepted(w, h);
    return AlertDialog(
      title: Text(context.l10n.newDocTitle),
      content: SizedBox(
        width: 320,
        // Scrolls: with the Club-size warning showing, the content is taller than a small
        // phone leaves for a dialog.
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _title,
            maxLength: kDrawingTitleMaxLength,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
                labelText: context.l10n.newDocName, counterText: '', isDense: true),
            // Enter/Done on a valid size creates at once — the title is the last thing typed.
            onSubmitted: (_) {
              if (valid) Navigator.pop(context, _spec(w, h));
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            _field(_w, context.l10n.canvasWidth),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('×')),
            _field(_h, context.l10n.canvasHeight),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 6, children: [
            for (final p in [16, 32, 64, 128, 256, 512])
              ActionChip(
                label: Text('$p²'),
                onPressed: () => setState(() {
                  _w.text = '$p';
                  _h.text = '$p';
                }),
              ),
          ]),
          if (!inRange) ...[
            const SizedBox(height: 10),
            Text(context.l10n.newDocSideRange(Engine.minDim, Engine.maxDim),
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
          if (inRange) _CanvasSizeNote(w, h, memBudget: widget.memBudget),
          if (valid && !clubOk) ...[
            const SizedBox(height: 10),
            _ClubSizeAlert(w, h),
          ],
        ])),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.commonCancel)),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, _spec(w, h)) : null,
          child: Text(context.l10n.commonCreate),
        ),
      ],
    );
  }
}

/// Under the size in the New, Resize and Scale dialogs (ADR 0092): why a size over the area limit
/// cannot be used, or how much room a canvas past 512x512 leaves. Nothing for the usual sizes.
class _CanvasSizeNote extends StatelessWidget {
  final int width, height, memBudget;

  /// The proportions the sides are locked to, if they are: the way out is then another size of the
  /// same shape, not another height.
  final (int, int)? locked;
  const _CanvasSizeNote(this.width, this.height, {required this.memBudget, this.locked});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final String text;
    final over = !Engine.canvasAllowed(width, height);
    if (over) {
      if (locked case (final lw, final lh)) {
        final r = largestLocked(lw, lh, max: Engine.maxDim, maxArea: Engine.maxArea);
        text = l10n.canvasOverAreaLocked(r.w, r.h);
      } else {
        text = l10n.canvasOverArea(math.min(Engine.maxDim, Engine.maxArea ~/ width));
      }
    } else if (width * height > 512 * 512) {
      text = l10n.canvasLayerRoom(paintedLayersThatFit(width, height, memBudget));
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(text, style: TextStyle(fontSize: 12, color: over ? Colors.amber : Colors.white70)),
      ),
    );
  }
}

// The row-1 sliders use the house gearing (widgets/geared_slider.dart).
const double _kSliderGearRatio = kSliderGearRatio;

// The brush Size and figure Width sliders (2026-11-28): their ranges doubled (1–64, 1–32), so
// they are geared 50% heavier to keep single steps easy to land on.
const double _kSizeSliderGearRatio = 9.0;

// Red informational alert: the given size isn't accepted by Makapix Club (the hardcoded
// ClubSizeRules). Shown in the New-document and Resize-canvas dialogs; never blocks either —
// the editor deliberately allows non-publishable sizes.
/// The Crop canvas page's Club-size line (2026-09-06): **always present, always one line**, so
/// the bottom panel never changes height while a corner is being dragged. (The boxed
/// [_ClubSizeAlert] appearing and vanishing there reflowed the preview above it, which moved the
/// image under the finger, which changed the rect, which toggled the box again — a feedback loop
/// visible as flicker.) Accepted → a muted green check; otherwise the amber warning with the
/// nearest accepted size.
class _ClubSizeStatus extends StatelessWidget {
  final int width, height;
  const _ClubSizeStatus(this.width, this.height);

  static const Color _green = Color(0xFF8BC48F);

  @override
  Widget build(BuildContext context) {
    final ok = ClubSizeRules.accepted(width, height);
    final nearest = ok ? null : ClubSizeRules.nearest(width, height);
    final color = ok ? _green : Colors.amber;
    return SizedBox(
      height: 20,
      child: Row(children: [
        Icon(ok ? Icons.check_circle_outline : Icons.warning_amber_rounded, color: color, size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            ok ? context.l10n.clubSizeOk : context.l10n.clubSizeNearest(nearest![0], nearest[1]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: color),
          ),
        ),
      ]),
    );
  }
}

class _ClubSizeAlert extends StatelessWidget {
  final int width, height;
  const _ClubSizeAlert(this.width, this.height);

  @override
  Widget build(BuildContext context) {
    final nearest = ClubSizeRules.nearest(width, height);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        // A warning, not an error (2026-09-06): the size is legal in the editor, it just
        // can't be posted to the Club as is.
        color: Colors.amber.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.amber),
      ),
      child: Row(children: [
        const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.l10n.clubSizeAlert(width, height, nearest[0], nearest[1]),
            style: const TextStyle(fontSize: 12, color: Colors.amber),
          ),
        ),
      ]),
    );
  }
}
