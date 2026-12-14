part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (Part of _EditorPageState — see editor_page.timeline.dart for the rationale.)

// The long-press bottom sheets of the timeline strips (layers + frames), rebuilt as
// "grouped zones": an identity header (thumbnail + name), a state zone whose controls keep
// the sheet open (toggle chips, opacity, reorder), sectioned action rows sharing one button
// idiom, and the destructive action isolated at the bottom. Both sheets share the small
// building blocks below so they stay visually in lockstep.
extension _EditorSheets on _EditorPageState {
  // ── shared building blocks ────────────────────────────────────────────────

  // Identity thumbnail on the transparent checkerboard, matching the strip tiles.
  Widget _sheetThumb(ThumbCache? cached) => Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: const Color(0xFF101214),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.black26),
        ),
        padding: const EdgeInsets.all(2),
        child: CustomPaint(
          painter: const CheckerPainter(),
          child: cached != null
              ? RawImage(image: cached.img, fit: BoxFit.contain, filterQuality: FilterQuality.none)
              : const SizedBox.shrink(),
        ),
      );

  // Header: thumbnail + bold title (+ optional rename affordance) + muted subtitle.
  Widget _sheetHeader({
    required ThumbCache? thumb,
    required String title,
    required String subtitle,
    VoidCallback? onRename,
  }) =>
      Row(children: [
        _sheetThumb(thumb),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: onRename,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(title,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      overflow: TextOverflow.ellipsis),
                ),
                if (onRename != null) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.edit, size: 14, color: Colors.white54),
                ],
              ]),
            ),
            const SizedBox(height: 2),
            Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.white54)),
          ]),
        ),
      ]);

  Widget _sheetSection(String label) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 11, letterSpacing: 1.2, color: Colors.white38, fontWeight: FontWeight.w600)),
      );

  // One action button; every non-destructive action in the sheets uses this idiom.
  // [iconAtEnd] puts the icon after the label (a forward arrow reads best there).
  Widget _sheetBtn(IconData icon, String label, VoidCallback? onTap, {bool iconAtEnd = false, bool flipIcon = false}) => FilledButton.tonalIcon(
        iconAlignment: iconAtEnd ? IconAlignment.end : IconAlignment.start,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onTap,
        // flipIcon: the glyph upside down, for a pair whose two icons would look the same.
        icon: flipIcon ? Transform.flip(flipY: true, child: Icon(icon, size: 16)) : Icon(icon, size: 16),
        // Two lines before the ellipsis: half a phone's width holds "Duplicate" but not
        // every language's word for it.
        label: Text(label,
            style: const TextStyle(fontSize: 12),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            maxLines: 2),
      );

  // The same button without an icon, for a label that needs the icon's room.
  Widget _sheetTextBtn(String label, VoidCallback? onTap) => FilledButton.tonal(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onTap,
        child: Text(label,
            style: const TextStyle(fontSize: 12), textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, maxLines: 2),
      );

  // A row of equal-width action buttons, equally tall when one label takes two lines.
  // [flex] gives the buttons unequal shares (one number per button) when one label is longer
  // than its neighbors in most languages.
  Widget _sheetBtnRow(List<Widget> buttons, {List<int>? flex}) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var k = 0; k < buttons.length; k++) ...[
            if (k > 0) const SizedBox(width: 8),
            Expanded(flex: flex == null ? 1 : flex[k], child: buttons[k]),
          ],
        ]),
      );

  // The lone destructive action at the bottom of a sheet. Two taps within 3 s (ADR 0022): the
  // first arms and relabels the button, the second confirms. [armKey] = (target index, _sendSeq)
  // so a retarget in the strip OR any other sheet action (every one of them sends engine
  // traffic, which bumps _sendSeq before the sheet rebuilds) disarms it; closing the sheet
  // unmounts it. The one silent case: a `_send` that reaches the engine without a sheet rebuild
  // leaves the button armed until its window expires.
  Widget _sheetDelete(String label, VoidCallback? onTap, {required Object armKey}) => SizedBox(
        width: double.infinity,
        child: TapAgainDeleteButton(label: label, onConfirmed: onTap, armKey: armKey),
      );

  // An icon toggle chip for the state zone (visible / locked / move-group).
  Widget _stateChip({
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    Color? accent,
    String? tooltip,
  }) {
    final chip = FilterChip(
      showCheckmark: false,
      avatar: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: value,
      selectedColor: accent,
      visualDensity: VisualDensity.compact,
      onSelected: onChanged,
    );
    return tooltip != null ? Tooltip(message: tooltip, child: chip) : chip;
  }

  // What a pinned bar takes of a sheet's height (the mini-stack's 44 px, a gap, the line under
  // it), and the least room that must stay for the controls under it: about three button rows.
  static const double _sheetPinnedH = 44 + 6 + 1;
  static const double _sheetPinMinBody = 160;

  // The body of every editor sheet: one scrolling column. [pinned] is a bar that stays at the
  // sheet's top while the rest scrolls under it, with a thin line marking the edge (2026-12-14,
  // asked for by Monster: the layer sheet's mini-stack, so that Merge, Duplicate and Delete,
  // far down the sheet, are seen to act on the stack). On a short sheet (a phone held sideways)
  // pinning would leave too little of the controls in view, so there the bar is the scrolling
  // column's first child, as it was before.
  //
  // The tree has the same shape whether or not a bar is given or pinned, so the scroll view
  // keeps its offset when the bar comes or goes (a second layer added with the sheet open).
  Widget _sheetScaffold(BuildContext ctx, List<Widget> children, {Widget? pinned}) => SafeArea(
        child: LayoutBuilder(builder: (_, box) {
          final pin = pinned != null &&
              box.hasBoundedHeight &&
              box.maxHeight - _sheetPinnedH >= _sheetPinMinBody;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            if (pin)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: pinned)
            else
              const SizedBox.shrink(),
            if (pin)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Divider(key: ValueKey('sheet-pinned-edge'), height: 1),
              )
            else
              const SizedBox.shrink(),
            Flexible(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (pinned != null) ...[
                          if (!pin) pinned,
                          const SizedBox(height: 8),
                        ],
                        ...children,
                      ]),
                ),
              ),
            ),
          ]);
        }),
      );

  // Reorder a layer while keeping the move-group membership pointing at the same layers
  // (the group is a set of indices, so a reorder must swap the two slots' membership).
  void _reorderLayerTracked(int from, int to) {
    final hadFrom = _selLayers.remove(from);
    final hadTo = _selLayers.remove(to);
    if (hadFrom) _selLayers.add(to);
    if (hadTo) _selLayers.add(from);
    _act('ReorderLayer($from, $to)');
    if (_selLayers.length > 1) _syncLayerSel();
  }

  // ── the layer sheet ───────────────────────────────────────────────────────

  // The live mini-stack: a read-only mirror of the layers film strip inside the layer sheet,
  // so Up/Down reordering stays visible while the sheet covers the real strip (portrait puts
  // it at the bottom of the screen, exactly where every bottom sheet rises). Index order
  // left→right = bottom→top of stack, matching the strip. Blue border = the sheet's layer,
  // amber = move-group members, dimmed = hidden. Built lazily so big stacks only regenerate
  // the thumbnails actually on screen.
  Widget _sheetLayerStrip({
    required List<dynamic> layers,
    required int cur,
    required int frame,
    required ScrollController controller,
    required double tileW,
    required VoidCallback refresh,
    required ValueChanged<int> onTap,
  }) =>
      SizedBox(
        height: 44,
        child: StripScroller(
          axis: Axis.horizontal,
          controller: controller,
          child: ListView.builder(
            controller: controller,
            scrollDirection: Axis.horizontal,
            itemExtent: tileW + 4,
            itemCount: layers.length,
            itemBuilder: (_, i) {
              final l = layers[i] as Map<String, dynamic>;
              final hash = engine.layerHash(frame, i);
              final cached = _layerThumbs[_layerKey(frame, i)];
              if (cached == null || cached.hash != hash) {
                _genLayerThumb(frame, i, hash).then((_) => refresh());
              }
              final sel = i == cur;
              final inGroup = _selLayers.contains(i);
              return GestureDetector(
                // Retarget the sheet only (like long-pressing the tile on the real strip):
                // the engine's active layer stays put, so no side effect survives the sheet.
                onTap: () => onTap(i),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF101214),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: sel ? const Color(0xFF4080C0) : (inGroup ? Colors.amber : Colors.black26),
                      width: (sel || inGroup) ? 2 : 1,
                    ),
                  ),
                  child: Opacity(
                    opacity: l['visible'] == true ? 1 : 0.35,
                    child: CustomPaint(
                      painter: const CheckerPainter(),
                      child: cached != null
                          ? RawImage(image: cached.img, fit: BoxFit.contain, filterQuality: FilterQuality.none)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

  // Long-press menu of a layer tile. Everything except rename and Copy to other frames keeps the
  // sheet open so repeated taps chain: `cur` tracks the layer as Up/Down move it through the
  // stack, follows a duplicate/new layer/merge result, and the builder's clamp catches it after
  // a delete. Each rebuild re-reads the layer's state from the engine (the captured map would
  // go stale while the sheet stays open).
  Future<void> _layerOptions(int initial) {
    if (_playing) _pause();
    int cur = initial;
    int? dragOpacity; // non-null while the opacity slider is being dragged
    // [G-30] The opacity the drag STARTED from. History records store the frame as it was just
    // before the recorded edit, and the previews have already moved it — so the pre-drag value is
    // restored (silently) an instant before the one committing SetLayerOpacity, or Undo would
    // restore the previewed value and appear to do nothing.
    int? preDragOpacity;
    // Mini-stack scroll state. The fixed tile extent keeps offsets computable without layout
    // queries (the _ensureActiveFrameVisible precedent); showCur centers the sheet's layer.
    final (tw, th) = _thumbSize();
    final stripTileW = (40.0 * tw / th).clamp(26.0, 72.0);
    final stripCtrl = ScrollController();
    var stripScrolledIn = false;
    void showCur({bool animate = true}) {
      if (!stripCtrl.hasClients) return;
      final pos = stripCtrl.position;
      final ext = stripTileW + 4;
      final target =
          (cur * ext - (pos.viewportDimension - ext) / 2).clamp(0.0, pos.maxScrollExtent);
      if (animate) {
        stripCtrl.animateTo(target,
            duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
      } else {
        stripCtrl.jumpTo(target);
      }
    }

    // The frame strip stays live under this sheet (a window in its barrier): a tap on a frame
    // tile makes that frame active and the sheet shows ITS layers, at the same index, clamped
    // by the builder below when the new stack is shorter. A tap during an opacity drag is
    // refused: the drag's preview and its pre-drag value belong to the frame it began on.
    // Only when the sheet rises over the editor itself: opened from the Layers page it covers
    // that page, the strip is not on screen, and its barrier stays whole.
    final overEditor = ModalRoute.of(context)?.isCurrent ?? false;
    BuildContext? sheetCtx;
    StateSetter? sheetSetState;
    // The thumbnails the sheet will show for the frame just switched to: the header's, and the
    // mini-stack tiles in view now and where showCur is about to scroll. Null when all are
    // cached and current. A sheet rebuilt before they exist shows empty tiles until they load,
    // a flash on every first visit to a frame (the layer strip's own case, _warmLayerThumbs).
    Future<void>? warmFrameThumbs() {
      final count = _layerList().length;
      if (count == 0) return null;
      final frame = engine.activeFrame;
      final at = cur.clamp(0, count - 1);
      var first = at, last = at;
      if (count > 1) {
        final ext = stripTileW + 4;
        // No mini-stack yet (the frame left had one layer): it will be built at offset 0.
        final view = stripCtrl.hasClients ? stripCtrl.position.viewportDimension : kSheetMaxWidth;
        final maxOffset = math.max(0.0, count * ext - view);
        final from = stripCtrl.hasClients ? stripCtrl.position.pixels.clamp(0.0, maxOffset) : 0.0;
        final to = (at * ext - (view - ext) / 2).clamp(0.0, maxOffset);
        const margin = 2;
        first = ((math.min(from, to)) / ext).floor() - margin;
        last = ((math.max(from, to) + view) / ext).ceil() + margin;
        if (last - first > 64) {
          // A long scroll across a big stack: only where it ends; the tiles passed load lazily.
          first = (to / ext).floor() - margin;
          last = ((to + view) / ext).ceil() + margin;
        }
        first = first.clamp(0, count - 1);
        last = last.clamp(0, count - 1);
      }
      final loads = <Future<void>>[];
      for (var i = first; i <= last; i++) {
        final hash = engine.layerHash(frame, i);
        if (_layerThumbs[_layerKey(frame, i)]?.hash != hash) loads.add(_ensureLayerThumb(frame, i, hash));
      }
      return loads.isEmpty ? null : Future.wait(loads);
    }

    final link = _LayerSheetLink(
      busy: () => dragOpacity != null,
      frameChanged: () async {
        // The sheet keeps showing the frame it was on until the new one's thumbnails are in
        // (a few milliseconds), then changes in one piece.
        final frame = engine.activeFrame;
        final warm = warmFrameThumbs();
        if (warm != null) await warm;
        // A later tap went to another frame meanwhile: its own call does the rebuild.
        if (!(sheetCtx?.mounted ?? false) || engine.activeFrame != frame) return;
        sheetSetState!(() {});
        // Post-frame: the mini-stack must lay out the new frame's stack first.
        WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
      },
    );
    if (overEditor) _layerSheetLink = link;

    return showAppSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      // No scrim: the canvas shows what the sheet changes (opacity, blend, visibility).
      barrierColor: Colors.transparent,
      barrierHole: overEditor ? _filmStripRect : null,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        sheetCtx = ctx;
        sheetSetState = setS;
        final layers = _layerList();
        if (layers.isEmpty) return const SizedBox.shrink();
        if (cur >= layers.length) cur = layers.length - 1;
        final l = layers[cur] as Map<String, dynamic>;
        final count = layers.length;
        final visible = l['visible'] == true;
        final locked = l['locked'] == true;
        final inGroup = _selLayers.contains(cur);
        final belowLocked = cur > 0 && (layers[cur - 1] as Map<String, dynamic>)['locked'] == true;
        final opacity = dragOpacity ?? ((l['opacity'] ?? 255) as int);
        final blend = '${l['blend'] ?? 'Normal'}'; // l10n-ignore: engine blend mode

        final frame = engine.activeFrame;
        final hash = engine.layerHash(frame, cur);
        final key = _layerKey(frame, cur);
        final cached = _layerThumbs[key];
        if (cached == null || cached.hash != hash) {
          _genLayerThumb(frame, cur, hash).then((_) {
            if (ctx.mounted) setS(() {});
          });
        }

        // Merge visible / Flatten frame on the active frame. The sheet follows the layer it
        // was showing when that layer survives, else the frame's active layer (the merged one).
        void collapse(String verb) {
          final id = l['id'];
          _clearLayerGroup(); // the engine drops its group when the active layer is merged away
          _act('$verb(${engine.activeFrame})');
          final now = _layerList();
          final at = now.indexWhere((x) => (x as Map)['id'] == id);
          setS(() => cur = at >= 0 ? at : _activeLayerIndex().clamp(0, now.length - 1));
          WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
        }

        if (!stripScrolledIn) {
          stripScrolledIn = true; // open already scrolled to the pressed layer's tile
          WidgetsBinding.instance.addPostFrameCallback((_) => showCur(animate: false));
        }

        // The mini-stack stays at the sheet's top while the controls scroll under it.
        final strip = count > 1
            ? KeyedSubtree(
                key: const ValueKey('layer-sheet-strip'),
                child: _sheetLayerStrip(
                  layers: layers,
                  cur: cur,
                  frame: frame,
                  controller: stripCtrl,
                  tileW: stripTileW,
                  refresh: () {
                    if (ctx.mounted) setS(() {});
                  },
                  onTap: (i) {
                    setS(() {
                      cur = i;
                      dragOpacity = null; // the new layer's opacity reads fresh from the engine
                    });
                    showCur();
                  },
                ),
              )
            : null;

        return _sheetScaffold(ctx, pinned: strip, [
          _sheetHeader(
            thumb: cached, // stale-while-revalidate: old thumb beats a checkerboard flash
            title: _shownLayerName(ctx.l10n, l),
            subtitle: ctx.l10n.layerOfCount(cur + 1, count),
            onRename: () {
              Navigator.pop(ctx);
              _renameLayer(cur, _shownLayerName(context.l10n, l));
            },
          ),
          // Live layers and Effects (ADR 0064): the Effects sheet; and for a Live layer, its
          // tool (Edit) or its pixels (Rasterize, two taps like every step that loses something).
          // Effects, when it is there, shares its row with the Layers page button below
          // (Effects left, Layers right); a Live layer's Edit and Rasterize follow on their own.
          const SizedBox(height: 10),
          _sheetBtnRow([
            if (liveLayersOn)
              KeyedSubtree(
                key: const ValueKey('layer-effects'),
                child: _sheetBtn(Icons.auto_awesome,
                    layerFx(l).isEmpty ? ctx.l10n.fxTitle : '${ctx.l10n.fxTitle} · ${layerFx(l).length}', () {
                  Navigator.pop(ctx);
                  _openEffectsSheet(cur);
                }),
              ),
            // The Layers page (ADR 0033): the whole stack as a list, multi-select, batch
            // operations. Opens with nothing selected, like the ☰ entry.
            _sheetBtn(Icons.view_list, ctx.l10n.menuLayers, () {
              Navigator.pop(ctx);
              _openLayersPage();
            }),
          ]),
          if (liveLayersOn) ...[
            if (layerLive(l) != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: KeyedSubtree(
                  key: const ValueKey('layer-live-edit'),
                  child: _sheetBtn(Icons.edit, ctx.l10n.liveEdit, locked
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _editLiveLayer(cur);
                        }),
                ),
              ),
            ],
            if (layerLive(l) != null)
              SizedBox(
                width: double.infinity,
                child: TapAgainDeleteButton(
                  key: const ValueKey('layer-rasterize'),
                  label: ctx.l10n.liveRasterize,
                  icon: Icons.grid_on,
                  armKey: ('rasterize', cur, _sendSeq), // l10n-ignore: key
                  onConfirmed: locked
                      ? null
                      : () {
                          _act('RasterizeLayer($cur)');
                          setS(() {});
                        },
                ),
              ),
          ],
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 4, children: [
            _stateChip(
              icon: visible ? Icons.visibility : Icons.visibility_off,
              label: ctx.l10n.layerVisible,
              value: visible,
              onChanged: (v) {
                _act('SetLayerVisible($cur, $v)');
                setS(() {});
              },
            ),
            _stateChip(
              icon: locked ? Icons.lock : Icons.lock_open,
              label: ctx.l10n.layerLocked,
              value: locked,
              onChanged: (v) {
                _act('SetLayerLocked($cur, $v)');
                setS(() {});
              },
            ),
            _stateChip(
              icon: Icons.open_with,
              label: ctx.l10n.layerMoveGroup,
              value: inGroup,
              accent: const Color(0x59FFC107), // translucent amber, matching the tile badge
              tooltip: ctx.l10n.layerMoveGroupTip,
              onChanged: (v) {
                setState(() {
                  if (v) {
                    _selLayers.add(cur);
                  } else {
                    _selLayers.remove(cur);
                  }
                });
                _syncLayerSel();
                setS(() {});
              },
            ),
          ]),
          Row(children: [
            const Icon(Icons.opacity, size: 18, color: Colors.white70),
            const SizedBox(width: 4),
            Text(ctx.l10n.layerOpacity),
            Expanded(
              child: Slider(
                value: opacity.toDouble(),
                max: 255,
                onChanged: (v) {
                  if (_controlDragDead) return; // a Command ended this drag [ADR 0010]
                  // Latch the drag as an in-flight Gesture, with a revert to the pre-drag value.
                  preDragOpacity ??= opacity;
                  _beginControlDrag(opacity.toDouble(), (pv) {
                    _send('SetLayerOpacityPreview($cur, ${pv.round()})');
                    _redraw();
                  });
                  setS(() => dragOpacity = v.round());
                  // [G-30] Preview only — no undo record, no Journal line. The single
                  // committing SetLayerOpacity is sent from onChangeEnd below.
                  _send('SetLayerOpacityPreview($cur, ${v.round()})');
                  _redraw();
                },
                onChangeEnd: (v) {
                  _endControlDrag();
                  // Rewind the (unrecorded) preview to where the drag began, so the committing
                  // record snapshots the ORIGINAL opacity as its "before" and Undo really undoes.
                  final pre = preDragOpacity;
                  if (pre != null) _send('SetLayerOpacityPreview($cur, $pre)');
                  // [G-30] ONE undoable step for the whole drag — the same granularity the
                  // typed-entry path has always had.
                  _act('SetLayerOpacity($cur, ${v.round()})');
                  _refreshState();
                  setState(() {});
                  setS(() {
                    dragOpacity = null;
                    preDragOpacity = null;
                  });
                },
              ),
            ),
            SizedBox(
              width: 40,
              // Tap-to-type, the editor-wide slider convention (underline = tappable). Raw
              // engine units (0–255), matching what the dialog accepts.
              child: InkWell(
                onTap: () => _editSliderValue(ctx.l10n.layerOpacity, opacity.toDouble(), 0, 255, (v) {
                  _act('SetLayerOpacity($cur, ${v.round()})');
                  setS(() {});
                }, integer: true),
                borderRadius: BorderRadius.circular(4),
                child: Text('$opacity',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.white24)),
              ),
            ),
          ]),
          Row(children: [
            const Icon(Icons.gradient, size: 18, color: Colors.white70),
            const SizedBox(width: 4),
            Text(ctx.l10n.layerBlend),
            const Spacer(),
            InkWell(
              onTap: () async {
                await _blendPicker(cur);
                if (ctx.mounted) setS(() {}); // reveal the committed mode
              },
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(blendName(context.l10n, blend), style: const TextStyle(color: Colors.white70)),
                  const Icon(Icons.chevron_right, size: 18, color: Colors.white54),
                ]),
              ),
            ),
          ]),
          _sheetSection(ctx.l10n.sheetArrange),
          _sheetBtnRow([
            _sheetBtn(Icons.arrow_upward, ctx.l10n.sheetUp, cur + 1 < count
                ? () {
                    _reorderLayerTracked(cur, cur + 1);
                    setS(() => cur++);
                    showCur();
                  }
                : null),
            _sheetBtn(Icons.arrow_downward, ctx.l10n.sheetDown, cur > 0
                ? () {
                    _reorderLayerTracked(cur, cur - 1);
                    setS(() => cur--);
                    showCur();
                  }
                : null),
          ]),
          // Merge, a section of its own (suggested by user Monster): this layer with a
          // neighbor, then the whole frame's stack. Up is MergeDown on the layer above, so this
          // layer is the one that stays in both directions and the sheet does not move; it is
          // this layer's lock that refuses it, as the layer below's refuses Down.
          _sheetSection(ctx.l10n.sheetMerge),
          _sheetBtnRow([
            _sheetBtn(Icons.merge, ctx.l10n.sheetMergeUp, (cur + 1 < count && !locked)
                ? () {
                    _clearLayerGroup(); // the engine collapses its group to the merged layer
                    _act('MergeDown(${cur + 1})'); // l10n-ignore: engine verb
                    setS(() {});
                    WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
                  }
                : null),
            _sheetBtn(Icons.call_merge, ctx.l10n.sheetMergeDown, (cur > 0 && !belowLocked)
                ? () {
                    _clearLayerGroup(); // the engine collapses its group to the merged layer
                    _act('MergeDown($cur)');
                    setS(() => cur--); // follow the merged result below
                    // Post-frame: the strip must relayout its shrunken roll first.
                    WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
                  }
                : null, flipIcon: true), // the arrows point down, where Up's point up
          ]),
          const SizedBox(height: 8),
          // The whole frame's stack (ADR 0038): the visible layers into one, or every layer
          // into one. Enabled while there is something to merge; a locked layer in the way is
          // the engine's refusal, shown as a toast.
          // l10n-ignore-start: engine verbs
          _sheetBtnRow([
            _sheetBtn(Icons.layers, ctx.l10n.sheetMergeAllVisible,
                layers.where((x) => (x as Map)['visible'] == true).length >= 2 ? () => collapse('MergeVisible') : null),
            _sheetBtn(Icons.compress, ctx.l10n.frameFlatten, count >= 2 ? () => collapse('FlattenFrames') : null),
          ]),
          // l10n-ignore-end
          _sheetSection(ctx.l10n.commonCreate),
          _sheetBtnRow([
            _sheetBtn(Icons.control_point_duplicate, ctx.l10n.commonDuplicate, () {
              _clearLayerGroup(); // focus moves to the copy; the engine resets its group too
              _act('DuplicateLayer($cur)');
              // Follow the copy (the engine made it active) — unless the layer cap
              // made the verb a silent no-op.
              setS(() {
                if (_layerList().length > count) cur++;
              });
              WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
            }),
            _sheetBtn(Icons.add_box_outlined, ctx.l10n.layerNewAbove, () {
              _clearLayerGroup();
              _act('AddLayerAt(${cur + 1})');
              setS(() {
                if (_layerList().length > count) cur++;
              });
              WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
            }),
          ]),
          // This layer into the frames before the active one on the film strip, into the
          // frames after it, or (Choose…) into frames picked on a page of their own
          // (frames/copy_frames_page.dart). Before and After ask top or bottom of the stack in
          // a dialog; the page asks it on its bottom bar. Either way that answer is the
          // go-ahead, and the sheet closes on it. Strict (CopyLayerToFrames): a target at the
          // layer cap refuses the whole copy with a toast; the page does not offer such frames.
          _sheetSection(ctx.l10n.layerCopyToOtherFrames),
          () {
            final at = engine.activeFrame, n = engine.frameCount;
            final before = [for (var k = 0; k < at; k++) k];
            final after = [for (var k = at + 1; k < n; k++) k];
            void copy(List<int> targets, bool bottom) {
              Navigator.pop(ctx);
              _clearLayerGroup(); // SetActiveLayer collapses the engine group to [cur]
              final copy = frameSetDsl('CopyLayerToFrames', targets, [copyPlacementArg(bottom: bottom)]); // l10n-ignore: engine verb
              _act('SetActiveLayer($cur); $copy');
            }

            VoidCallback? copyTo(List<int> targets) => targets.isEmpty
                ? null
                : () async {
                    final bottom = await showCopyPlacementDialog(ctx, frameCount: targets.length);
                    if (bottom == null || !ctx.mounted) return; // dismissed: the sheet stays
                    copy(targets, bottom);
                  };
            Future<void> choose() async {
              final picked = await Navigator.of(ctx).push<CopyFramesChoice>(MaterialPageRoute(
                builder: (_) => CopyFramesPage(
                  host: _EditorFramesHost(this),
                  columns: _framesColumns,
                  onColumnsChanged: (c) {
                    _framesColumns = c;
                    _persistFramesColumns();
                  },
                ),
              ));
              if (picked == null || !ctx.mounted) return; // Back: the sheet stays
              copy(picked.targets, picked.bottom);
            }

            return _sheetBtnRow([
              _sheetBtn(Icons.arrow_back, ctx.l10n.layerCopyBefore, copyTo(before)),
              // No icon: with one, "Escolher…" and "Выбрать…" did not fit a third of a 320 px
              // phone, and the arrows on either side already say what the row is.
              _sheetTextBtn(ctx.l10n.layerCopyChoose, n > 1 ? choose : null),
              _sheetBtn(Icons.arrow_forward, ctx.l10n.layerCopyAfter, copyTo(after), iconAtEnd: true),
            ]);
          }(),
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 4),
          // Clear (2026-12-08, asked for by Monster): the Layers page's Clear for this one layer.
          // One tap by decision: it is one undo step and the sheet stays open. A Live layer
          // draws itself and has no pixels of its own to clear, and a locked one refuses.
          // Clear on the left and Delete on the right share one row; at half the width Delete
          // arms to the short "Tap again" the action bars use.
          _sheetBtnRow([
            KeyedSubtree(
              key: const ValueKey('layer-clear'),
              child: _sheetBtn(
                  Icons.layers_clear,
                  ctx.l10n.layerClear,
                  (locked || layerLive(l) != null)
                      ? null
                      : () {
                          _act(layerSetDsl('ClearLayers', [cur])); // l10n-ignore: engine verb
                          if (ctx.mounted) setS(() {});
                        }),
            ),
            TapAgainDeleteButton(
              label: ctx.l10n.layerDelete,
              armedText: ctx.l10n.tapAgainShort,
              armKey: (cur, _sendSeq),
              onConfirmed: count > 1
                  ? () {
                      _remapLayerGroupRemoved(cur); // matches the engine's own remap
                      _act('RemoveLayer($cur)');
                      setS(() => cur = cur.clamp(0, count - 2)); // count-1 layers remain
                      WidgetsBinding.instance.addPostFrameCallback((_) => showCur());
                    }
                  : null,
            ),
          ]),
        ]);
      }),
    ).whenComplete(() {
      // From here on (the sheet's exit animation included) the strip is the plain strip again.
      if (identical(_layerSheetLink, link)) _layerSheetLink = null;
      stripCtrl.dispose();
    });
  }

  // Grouped blend-mode picker, apply-on-close: taps preview live via PreviewLayerBlend (a
  // direct engine mutation, no undo record), and closing by ANY path — pop, swipe, back —
  // first restores the original, then commits the selection iff it changed as ONE undo step
  // (SetLayerBlend; the engine's equality guard backstops the check). An autosave firing
  // mid-preview could persist the previewed mode; the window is the open sheet, accepted.
  Future<void> _blendPicker(int cur) async {
    final layers = _layerList();
    if (cur >= layers.length) return;
    final orig = '${(layers[cur] as Map<String, dynamic>)['blend'] ?? 'Normal'}'; // l10n-ignore: engine blend mode
    var sel = orig;
    await showAppSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      barrierColor: Colors.transparent, // the taps preview on the canvas: keep it readable
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => _sheetScaffold(ctx, [
          for (final (label, modes) in kBlendGroups) ...[
            _sheetSection(blendGroupName(ctx.l10n, label)),
            for (final m in modes)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: m == sel,
                selectedTileColor: const Color(0x224080C0),
                title: Text(blendName(ctx.l10n, m)),
                trailing:
                    m == sel ? const Icon(Icons.check, color: Color(0xFF4080C0)) : null,
                onTap: () {
                  setS(() => sel = m);
                  _send('PreviewLayerBlend($cur, $m)');
                  _redraw();
                },
              ),
          ],
        ]),
      ),
    );
    // Restore BEFORE committing so edit_frame snapshots the true original as `before`.
    _send('PreviewLayerBlend($cur, $orig)');
    if (sel != orig) {
      _act('SetLayerBlend($cur, $sel)');
    } else {
      _redraw();
    }
  }

  // ── the frame sheet ───────────────────────────────────────────────────────

  // Long-press menu of a film-roll frame, mirroring the layer sheet's zones. Every action keeps
  // the sheet open so repeated taps chain (move-move-move, duplicate-duplicate, delete-delete):
  // `cur` tracks the frame across reorders, follows a new duplicate/blank, and the builder's
  // clamp catches it after a delete. Duration lives in the state zone (tap opens the existing
  // duration dialog for this frame). Completes when the sheet closes, so a caller that lent
  // the frame to it (the Frames page) can re-sync afterwards.
  //
  // Over the editor the frame strip stays live under the sheet, as it does under the layer sheet
  // (2026-12-10, asked for by Monster): the barrier has a window over the strip's tiles and its
  // Add frame / Duplicate frame buttons. A tap on a tile makes that frame active and moves the
  // sheet to it; a button adds or duplicates at the active frame and the sheet follows the new
  // frame. Opened from the Frames page the sheet covers that page, the strip is not on screen,
  // and the barrier is whole.
  Future<void> _frameMenu(int initial) async {
    if (_playing) _pause();
    int cur = initial;
    final overEditor = ModalRoute.of(context)?.isCurrent ?? false;
    BuildContext? sheetCtx;
    StateSetter? sheetSetState;
    final link = _FrameSheetLink(show: (frame) {
      if (!(sheetCtx?.mounted ?? false)) return;
      sheetSetState!(() => cur = frame);
    });
    if (overEditor) _frameSheetLink = link;
    await showAppSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      barrierColor: Colors.transparent, // no scrim, like the layer sheet: the canvas stays readable
      barrierHole: overEditor ? _filmStripRect : null,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        sheetCtx = ctx;
        sheetSetState = setS;
        final count = engine.frameCount;
        if (cur >= count) cur = count - 1;
        final frames = (_state['frame_detail'] as List?) ?? [];
        final us = cur < frames.length ? (((frames[cur]['duration_us'] as num?) ?? 100000).toInt()) : 100000;
        final ms = us / 1000.0;
        final frameLayers = cur < frames.length ? ((frames[cur]['layers'] as List?) ?? const []) : const [];
        final hidden = cur < frames.length && frames[cur]['hidden'] == true; // ADR 0082

        final hash = engine.frameHash(cur);
        final cached = _frameThumbs[cur];
        if (cached == null || cached.hash != hash) {
          _genFrameThumb(cur, hash).then((_) {
            if (ctx.mounted) setS(() {});
          });
        }

        return _sheetScaffold(ctx, [
          _sheetHeader(
            thumb: cached, // stale-while-revalidate: old thumb beats a checkerboard flash
            title: ctx.l10n.frameOfCount(cur + 1, count),
            subtitle: '${fmtFixed(ms, 1)} ms · ${fmtFixed(1000 / ms, ms > 1000 ? 2 : 1)} fps${hidden ? ' · ${ctx.l10n.frameHiddenTag}' : ''}', // l10n-ignore: units
          ),
          const SizedBox(height: 12),
          // The Frames page (ADR 0031): every frame as a grid, multi-select, batch operations.
          // The page opens with nothing selected, like the ☰ entry.
          _sheetBtn(Icons.grid_view, ctx.l10n.menuFrames, () {
            Navigator.pop(ctx);
            _openFramesPage();
          }),
          const SizedBox(height: 8),
          _sheetBtn(Icons.timer_outlined, ctx.l10n.frameEditDuration, () {
            Navigator.pop(ctx);
            // [G-36] Act on the named frame; no activation, so cancelling costs nothing and the
            // artist's drawing target never moves behind a dialog (ADR 0013).
            _editDuration(frame: cur);
          }),
          const SizedBox(height: 8),
          // Hidden frames (ADR 0082): kept in the roll, left out of Play and of every output. The
          // engine refuses to hide the last frame that plays and says why (the refusal toast).
          _sheetBtn(hidden ? Icons.visibility : Icons.visibility_off, hidden ? ctx.l10n.frameShow : ctx.l10n.frameHide, () {
            _toggleFrameHidden(cur);
            setS(() {});
          }),
          _sheetSection(ctx.l10n.sheetArrange),
          _sheetBtnRow([
            _sheetBtn(Icons.chevron_left, ctx.l10n.moveLeft, cur > 0
                ? () {
                    _act('ReorderFrame($cur, ${cur - 1})');
                    setS(() => cur--);
                  }
                : null),
            _sheetBtn(Icons.chevron_right, ctx.l10n.moveRight, cur + 1 < count
                ? () {
                    _act('ReorderFrame($cur, ${cur + 1})');
                    setS(() => cur++);
                  }
                : null),
          ]),
          _sheetSection(ctx.l10n.commonCreate),
          _sheetBtnRow([
            _sheetBtn(Icons.control_point_duplicate, ctx.l10n.commonDuplicate, () {
              _clearLayerGroup(); // a different frame becomes active
              _act('DuplicateFrame($cur)');
              // Follow the copy (the engine made it active) — unless the frame cap
              // made the verb a silent no-op.
              setS(() {
                if (engine.frameCount > count) cur++;
              });
            }),
            _sheetBtn(Icons.add_box_outlined, ctx.l10n.frameNewAfter, () {
              _clearLayerGroup();
              _act('AddFrameAt(${cur + 1})');
              setS(() {
                if (engine.frameCount > count) cur++;
              });
            }),
          ]),
          // This frame's layers (ADR 0038): the visible ones into one, or every layer into one.
          _sheetSection(ctx.l10n.sheetMerge),
          _sheetBtnRow([
            _sheetBtn(Icons.layers, ctx.l10n.sheetMergeAllVisible, frameLayers.where((x) => (x as Map)['visible'] == true).length >= 2
                ? () {
                    if (cur == engine.activeFrame) _clearLayerGroup();
                    _act('MergeVisible($cur)');
                    setS(() {});
                  }
                : null),
            _sheetBtn(Icons.compress, ctx.l10n.frameFlatten, frameLayers.length >= 2
                ? () {
                    if (cur == engine.activeFrame) _clearLayerGroup();
                    _act('FlattenFrames($cur)');
                    setS(() {});
                  }
                : null),
          ]),
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 4),
          _sheetDelete(ctx.l10n.frameDelete, count > 1
              ? () {
                  _clearLayerGroup(); // a different frame (with its own layer stack) may become active
                  _act('RemoveFrame($cur)');
                  setS(() {}); // the builder clamps cur to the shrunken roll
                }
              : null, armKey: (cur, _sendSeq)),
        ]);
      }),
    ).whenComplete(() {
      // From here on (the sheet's exit animation included) the strip is the plain strip again.
      if (identical(_frameSheetLink, link)) _frameSheetLink = null;
    });
  }

  // Hide frame [i], or show it again when it is hidden (ADR 0082). One undo step; not a change
  // of the active target.
  void _toggleFrameHidden(int i) {
    final frames = (_state['frame_detail'] as List?) ?? const [];
    if (i < 0 || i >= frames.length) return;
    final hidden = (frames[i] as Map)['hidden'] == true;
    _act('SetFramesHidden($i, ${hidden ? 0 : 1})');
  }

  // Prompt for a new layer name and apply it. Canceling (or an empty name) leaves the layer as-is.
  // Newlines and ';' are stripped because they would split the DSL command; commas survive (the
  // parser keeps everything after the index as the name).
  Future<void> _renameLayer(int i, String current) async {
    final ctrl = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.layerRenameTitle),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(ctx.l10n.commonRename)),
        ],
      ),
    );
    if (name == null) return; // canceled
    final clean = name.replaceAll(RegExp(r'[\r\n;]'), ' ').trim();
    if (clean.isEmpty) return;
    _act('RenameLayer($i, $clean)');
  }
}

// What the frame strip needs from an open layer sheet. The sheet leaves a window over the strip
// in its barrier, so the strip's tiles receive taps while the sheet is up; they hand them here
// instead of acting as they do on their own.
class _LayerSheetLink {
  const _LayerSheetLink({required this.busy, required this.frameChanged});

  /// A drag inside the sheet is in flight; switching frames now would strand it.
  final bool Function() busy;

  /// The strip made another frame active: show that frame's layers.
  final VoidCallback frameChanged;
}

// What the frame strip needs from an open frame sheet, whose barrier has the same window over
// the strip: the strip's tiles and its two buttons act, then hand the sheet its frame here.
class _FrameSheetLink {
  const _FrameSheetLink({required this.show});

  /// Show this frame in the sheet.
  final void Function(int frame) show;
}
