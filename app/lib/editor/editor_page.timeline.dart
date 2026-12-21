part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// The frame film-roll and the layer strip: cached thumbnails, frame/layer menus,
// move-group selection, and their builders.
extension _EditorTimeline on _EditorPageState {
  Future<void> _genFrameThumb(int i, int hash) async {
    if (_thumbInFlight.contains(i)) return;
    _thumbInFlight.add(i);
    final (tw, th) = _thumbSize();
    final bytes = engine.frameThumb(i, tw, th);
    if (bytes.length < tw * th * 4) {
      _thumbInFlight.remove(i);
      return;
    }
    final img = await _decode(bytes, tw, th);
    _thumbInFlight.remove(i);
    if (!mounted) {
      img.dispose();
      return;
    }
    _frameThumbs[i]?.img.dispose();
    _frameThumbs[i] = ThumbCache(hash, img);
    if (_frameThumbs.length > 80) {
      final victim = _frameThumbs.keys.firstWhere((k) => k != engine.activeFrame, orElse: () => -1);
      if (victim >= 0) _frameThumbs.remove(victim)?.img.dispose();
    }
    setState(() {});
  }

  // "Film roll" of frame thumbnails: a horizontal band at the top of the canvas area in portrait,
  // or a vertical strip left of the canvas in landscape (same content, transposed — the ☰ menu
  // stays the leading item, the New frame / Duplicate frame button pair the trailing one).
  Widget _buildFilmRoll({Axis axis = Axis.horizontal}) {
    final vertical = axis == Axis.vertical;
    final count = engine.frameCount;
    final active = engine.activeFrame;
    final hiddenFrames = hiddenFlags(_state['frame_detail'] as List?); // ADR 0082
    final (tw, th) = _thumbSize();
    // Main-axis tile extent follows the artwork's aspect; the cross axis fills the band.
    // Vertical tiles get extra room for the frame-number line under the thumb.
    final s = _chromeScale;
    final tileMain =
        vertical ? (46.0 * s * th / tw).clamp(28.0 * s, 84.0 * s) + 12 : (46.0 * s * tw / th).clamp(28.0 * s, 84.0 * s);
    _filmTileExtent = tileMain + 10; // container (tileMain + 6) + 2+2 main-axis margins, both axes
    if (_filmRevealPending) {
      _filmRevealPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureActiveFrameVisible();
      });
    }
    final strip = StripScroller(
      axis: axis,
      controller: _filmCtrl,
      child: ListView.builder(
        controller: _filmCtrl,
        scrollDirection: axis,
        itemCount: count,
        padding: vertical ? const EdgeInsets.symmetric(vertical: 4) : const EdgeInsets.symmetric(horizontal: 4),
        itemBuilder: (_, i) {
          final hash = engine.frameHash(i);
          final cached = _frameThumbs[i];
          if (cached == null || cached.hash != hash) _genFrameThumb(i, hash);
          final sel = i == active;
          final hidden = i < hiddenFrames.length && hiddenFrames[i];
          // The tile, with [playhead] true when Follow marks it as the frame on screen: an
          // orange border (the Pause button's color) over the Active frame's blue one, since
          // the Playhead and the Active target are different things (ADR 0012).
          Widget tile(bool playhead) => Container(
              key: playhead ? const ValueKey('film-playhead') : null,
              width: vertical ? null : tileMain + 6,
              height: vertical ? tileMain + 6 : null,
              margin: vertical
                  ? const EdgeInsets.symmetric(horizontal: 5, vertical: 2)
                  : const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFF101214),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: playhead ? const Color(0xFFE08A3C) : (sel ? const Color(0xFF4080C0) : Colors.black26),
                    width: (playhead || sel) ? 2 : 1),
              ),
              child: Column(children: [
                Expanded(
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.all(2),
                    color: const Color(0xFF3A3D42),
                    alignment: Alignment.center,
                    // Transparent pixels read as transparent, like the layer strip — but the
                    // checker is confined to the artwork's own rect (the tile's aspect follows
                    // the artwork, so any letterbox left by rounding stays the flat gray).
                    child: cached != null
                        ? AspectRatio(
                            aspectRatio: cached.img.width / cached.img.height,
                            child: CustomPaint(
                              painter: const CheckerPainter(),
                              // A hidden frame (ADR 0082) is dimmed under a wash and wears the
                              // crossed eye of a hidden layer beside its number.
                              foregroundPainter: hidden ? const HiddenFrameWash() : null,
                              child: RawImage(image: cached.img, fit: BoxFit.fill, filterQuality: FilterQuality.none),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (hidden)
                    const Padding(
                      padding: EdgeInsets.only(right: 2),
                      child: Icon(Icons.visibility_off, size: 9, color: Colors.white54),
                    ),
                  Text('${i + 1}',
                      style: TextStyle(
                          fontSize: 9, color: (sel || playhead) ? Colors.white : (hidden ? Colors.white38 : Colors.white54))),
                ]),
              ]),
            );
          return GestureDetector(
            onTap: () {
              // Under an open layer sheet (the strip shows through its barrier): the sheet moves
              // to the tapped frame's layers and stays open. Nothing else a tile does applies.
              final sheet = _layerSheetLink;
              if (sheet != null) {
                if (sheet.busy() || i == engine.activeFrame) return;
                _clearLayerGroup(); // the group indexed the previous frame's layers
                _act('SetActiveFrame($i)');
                sheet.frameChanged();
                return;
              }
              // Under an open frame sheet (same window): the tapped frame becomes the active
              // one and the sheet moves to it. The sheet may be showing a frame that is not the
              // active one, so a tap on the active tile moves it too.
              final frameSheet = _frameSheetLink;
              if (frameSheet != null) {
                if (i != engine.activeFrame) {
                  _clearLayerGroup(); // the group indexed the previous frame's layers
                  _act('SetActiveFrame($i)');
                }
                frameSheet.show(engine.activeFrame);
                return;
              }
              final second = _stripSecondTap(-1 - i);
              if (i != active) _clearLayerGroup(); // the group indexed the previous frame's layers
              _act('SetActiveFrame($i)');
              // Double-tap: the Frames page, which opens scrolled to the active frame (the page's
              // own double-tap comes back here).
              if (second && i == engine.activeFrame) _openFramesPage();
            },
            onLongPress: () => _frameMenuUnlessSheet(i),
            onSecondaryTap: () => _frameMenuUnlessSheet(i),
            // While Follow plays, only the tile listens to the Playhead: the strip itself (and
            // its per-tile hashes) is not rebuilt on a tick.
            child: (_playing && _playFollow)
                ? ValueListenableBuilder<int>(valueListenable: _playheadVN, builder: (_, at, _) => tile(at == i))
                : tile(false),
          );
        },
      ),
    );
    final children = [
      _editorMenuButton(), // ☰ — the former top-bar items (file/import/export/grid/fit), leading
      Container(width: vertical ? null : 1, height: vertical ? 1 : null, color: Colors.black26),
      Expanded(child: KeyedSubtree(key: _filmStripKey, child: strip)),
      Container(width: vertical ? null : 1, height: vertical ? 1 : null, color: Colors.black26),
      // Two one-tap buttons sharing the band's end: New frame, and Duplicate frame right below it
      // (side by side in the landscape column). Neither has a hold action.
      SizedBox(
        key: _frameButtonsKey,
        width: vertical ? null : 48,
        height: vertical ? 48 : null,
        child: Flex(direction: vertical ? Axis.horizontal : Axis.vertical, children: [
          Expanded(
            child: _frameStripButton(context.l10n.editorAddFrame, Icons.add_box, () => _frameButton(_addFrame)),
          ),
          Expanded(
            child: _frameStripButton(
                context.l10n.cmdDuplicateFrame, Icons.control_point_duplicate, () => _frameButton(_duplicateFrame)),
          ),
        ]),
      ),
      // The Frames page (ADR 0031) is reached from the frame sheet and Shift+T;
      // its former ⊞ button here was dropped 2026-09-14 to give the strip its width back.
    ];
    return Container(
      height: vertical ? null : 70 * s,
      width: vertical ? 70 * s : null,
      color: const Color(0xFF15171A),
      child: vertical ? Column(children: children) : Row(children: children),
    );
  }

  // A hold (or right-click) on a frame tile opens the frame sheet, except through the barrier
  // window of an open layer sheet or frame sheet, where only a tap and a scroll do anything.
  void _frameMenuUnlessSheet(int i) {
    if (_layerSheetLink == null && _frameSheetLink == null) _frameMenu(i);
  }

  // A tap on the strip's Add frame or Duplicate frame button. Under an open layer sheet (the
  // buttons show through its barrier since 2026-12-08, asked for by Monster) the sheet stays
  // open and moves to the new frame's layers, as it does for a tap on a frame tile. Under an
  // open frame sheet (2026-12-10, Monster again) that sheet stays open and moves to the new
  // frame, whichever frame it was showing: the buttons act on the active frame.
  void _frameButton(VoidCallback verb) {
    final frameSheet = _frameSheetLink;
    if (frameSheet != null) {
      final count = engine.frameCount;
      verb();
      if (engine.frameCount != count) frameSheet.show(engine.activeFrame); // not at the frame cap
      return;
    }
    final sheet = _layerSheetLink;
    if (sheet == null) {
      verb();
      return;
    }
    if (sheet.busy()) return;
    final count = engine.frameCount;
    verb();
    if (engine.frameCount != count) sheet.frameChanged(); // at the frame cap nothing happened
  }

  // Where the frame tiles' list and the two buttons that end it sit in the navigator's overlay:
  // the window an open layer sheet leaves in its barrier. Null when the strip is not on screen
  // (the tight layout drops it).
  Rect? _filmStripRect() {
    if (!mounted) return null;
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    Rect? of(GlobalKey key) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    }

    final strip = of(_filmStripKey);
    if (strip == null) return null;
    // The buttons sit right after the list in the same band, so the two boxes' bounding
    // rectangle is the band's end (and the hairline between them).
    final buttons = of(_frameButtonsKey);
    return buttons == null ? strip : strip.expandToInclude(buttons);
  }

  // Whether this tap on a strip tile is the second one on the same tile inside the double-tap
  // window. Detected by hand, as on the Frames and Layers pages: a GestureDetector.onDoubleTap
  // would hold every single tap back for that window, and switching frames must stay instant.
  // A third tap starts a new pair.
  bool _stripSecondTap(int key) {
    final now = DateTime.now();
    final at = _stripTapAt;
    if (_stripTapKey == key && at != null && now.difference(at) < kDoubleTapTimeout) {
      _stripTapKey = null;
      _stripTapAt = null;
      return true;
    }
    _stripTapKey = key;
    _stripTapAt = now;
    return false;
  }

  // Scroll the film-roll just enough that the active frame's tile is fully visible (no-op when it
  // already is). Called by the Play tool's frame-jump controls (prev/next/Go to…) — deliberately
  // not by playback ticks or thumbnail taps. Near moves ease briefly; anything farther than one
  // viewport (the last↔first wrap, a distant Go to…) snaps instantly instead of sweeping the strip.
  // Reveal the active frame after the frame count may have changed (a frame added, duplicated,
  // removed, reordered). The scroll must wait for the strip to lay out the new count: its scroll
  // range still has the old length until then, and a reveal measured against it stops one tile
  // short, leaving a frame added at the end hidden past the strip's trailing edge. The page
  // rebuild that normally follows a command comes only after an asynchronous canvas decode, later
  // than the next frame, so this asks for a rebuild now and lets that build book the scroll.
  void _revealActiveFrameAfterLayout() {
    if (!mounted) return;
    setState(() => _filmRevealPending = true);
  }

  void _ensureActiveFrameVisible() =>
      _revealStripTile(_filmCtrl, _filmTileExtent, engine.activeFrame, engine.frameCount);

  // The layer strip's reveal, for a layer just added or duplicated: same booking as the frame
  // strip's (the scroll waits for the build that carries the new layer count), same ease/snap rule.
  void _revealActiveLayerAfterLayout() {
    if (!mounted) return;
    setState(() => _layerRevealPending = true);
  }

  void _ensureActiveLayerVisible() =>
      _revealStripTile(_layerStripCtrl, _layerTileExtent, _activeLayerIndex(), _layerList().length);

  // Scroll a strip of `count` equal tiles just enough that tile `index` is fully visible.
  void _revealStripTile(ScrollController ctrl, double extent, int index, int count) {
    if (!ctrl.hasClients || extent <= 0) return;
    final pos = ctrl.position;
    final start = 4 + index * extent; // 4 = the strip's leading padding
    final end = start + extent;
    double target;
    if (start < pos.pixels) {
      target = start;
    } else if (end > pos.pixels + pos.viewportDimension) {
      target = end - pos.viewportDimension;
    } else {
      return;
    }
    // The range is worked out from the tile count, not read from pos.maxScrollExtent: a lazy
    // list re-measures its range only when it lays out again, and a changed item count alone
    // does not make it (only a list already scrolled to its end does). After a frame is added
    // (or a layer) with the strip scrolled elsewhere the position still reports the old range,
    // one tile short, and a target clamped to it leaves the new tile hidden past the trailing edge.
    final maxExtent = math.max(0.0, count * extent + 8 - pos.viewportDimension);
    target = target.clamp(0.0, maxExtent).toDouble();
    if ((target - pos.pixels).abs() > pos.viewportDimension) {
      ctrl.jumpTo(target);
    } else {
      ctrl.animateTo(target, duration: const Duration(milliseconds: 150), curve: Curves.easeOutCubic);
    }
  }

  // One of the frame strip's two trailing buttons: it fills its half of the pair, so the whole
  // half is the touch target.
  Widget _frameStripButton(String tooltip, IconData icon, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        child: Center(child: Icon(icon, size: 20)),
      ),
    );
  }

  // The + button of the layer strip. A tap adds; a hold (or a desktop
  // right-click, the app's long-press convention) opens the Add / Duplicate sheet. The tooltip is
  // hover-only (manual trigger): a Tooltip's own long-press would win the gesture over the hold.
  Widget _addButton({required String tooltip, required VoidCallback onTap, required VoidCallback onHold}) {
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        onLongPress: onHold,
        onSecondaryTap: onHold,
        child: IconButton(iconSize: 20, onPressed: onTap, icon: const Icon(Icons.add_box)),
      ),
    );
  }

  // The sheet behind a held + button: add a blank one, or duplicate the current one.
  void _addOrDuplicateSheet({
    required String addLabel,
    required VoidCallback onAdd,
    required String duplicateLabel,
    required VoidCallback onDuplicate,
  }) {
    if (_playing) _pause();
    showAppSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: Text(addLabel),
            onTap: () {
              Navigator.pop(ctx);
              onAdd();
            },
          ),
          ListTile(
            leading: const Icon(Icons.control_point_duplicate),
            title: Text(duplicateLabel),
            onTap: () {
              Navigator.pop(ctx);
              onDuplicate();
            },
          ),
        ]),
      ),
    );
  }

  // A blank frame right after the active one (not at the end of the roll).
  void _addFrame() {
    _clearLayerGroup();
    _act('AddFrameAt(${engine.activeFrame + 1})');
  }

  // A copy of the active frame, right after it.
  void _duplicateFrame() {
    _clearLayerGroup(); // a different frame becomes active
    _act('DuplicateFrame(${engine.activeFrame})');
  }

  // A blank layer just above the active one (not at the top of the stack), like the layer
  // sheet's "New layer above".
  void _addLayer() {
    _clearLayerGroup(); // focus moves to the new layer; the engine resets its group too
    _act('AddLayerAt(${_activeLayerIndex() + 1})');
  }

  // Holding the layer strip's + button: Add layer (what a tap on + does) or Duplicate layer (a
  // copy of the active layer, right above it).
  void _addLayerMenu() {
    _addOrDuplicateSheet(
      addLabel: context.l10n.editorAddLayer,
      onAdd: _addLayer,
      duplicateLabel: context.l10n.editorDuplicateLayer,
      onDuplicate: () {
        _clearLayerGroup(); // focus moves to the copy; the engine resets its group too
        _act('DuplicateLayer(${_activeLayerIndex()})');
      },
    );
  }

  // The editor's ☰ menu (left of the film-strip): everything that used to be in the top bar except
  // the Undo/Redo/Play/Onion actions (which are now row-3 tools). The top block is the document at a
  // glance and its own pages: artwork name (tap to rename) + canvas size + frame count, then
  // Watch replay. Below the divider, five grouped submenus (Social / File /
  // Import & export / Canvas / View) open as bottom sheets — matching the frame/layer/palette menus —
  // so the list stays short; the Club actions (Exit to Club / Post to Club / Share…) live in Social.
  PopupMenuItem<String> _menuRow(String value, IconData icon, String label,
          {bool submenu = false, Widget? trailing}) =>
      PopupMenuItem<String>(
        value: value,
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 12),
          // The label wraps rather than overflow the menu (long translations, large fonts), and
          // takes the row's spare width so a submenu's chevron sits at the right edge. It must be
          // the row's ONLY flexible child: with a Spacer beside it (as 2026-10-01 had) the menu
          // sizes itself to twice the label's width and each chevron floats mid-row.
          Expanded(child: Text(label)),
          ?trailing,
          if (submenu) const Icon(Icons.chevron_right, size: 18, color: Colors.white54),
        ]),
      );

  // The count of unread Club notifications, as a badge (ADR 0071): on the ☰ button, and on the
  // two "Exit to Club" rows so the number points at the way to it. Null while the View setting
  // is off. Its own Consumer, so a new notification rebuilds the badge and not the editor.
  //
  // On the two rows the badge is `tappable`: the row leaves for the Club home as always, and
  // the badge leaves for the Notifications page. Its tap area is a finger-sized square at the
  // row's right end (the pill alone is about 15 px wide), and it closes the menu or sheet it
  // sits in, which is the route of the Consumer's own context.
  Widget? _clubBadgeOrNull({bool tappable = false}) => !_clubBadge
      ? null
      : Consumer(builder: (context, ref, _) {
          final n = ref.watch(editorUnreadProvider);
          final badge = UnreadBadge(count: n, semanticsLabel: context.l10n.editorUnreadBadge(n));
          if (!tappable || n <= 0) return badge;
          return Semantics(
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Navigator.pop(context);
                _exitToNotifications();
              },
              child: SizedBox(
                width: kMinInteractiveDimension,
                height: kMinInteractiveDimension,
                child: Align(alignment: Alignment.centerRight, child: badge),
              ),
            ),
          );
        });

  Widget _editorMenuButton() {
    final badge = _clubBadgeOrNull();
    final button = _editorMenuButtonBare();
    if (badge == null) return button;
    return Stack(alignment: Alignment.center, children: [
      button,
      Positioned(top: 4, right: 4, child: IgnorePointer(child: badge)),
    ]);
  }

  Widget _editorMenuButtonBare() {
    final l10n = context.l10n;
    return PopupMenuButton<String>(
      tooltip: l10n.editorMenu,
      icon: const Icon(Icons.menu),
      // Opening any menu stops the animation preview (the Play tool's contract).
      onOpened: () {
        if (_playing) _pause();
      },
      onSelected: _onEditorMenu,
      itemBuilder: (_) => [
        // The whole name row is the rename button (the pencil is the affordance); it must be an
        // *enabled* item — children of disabled PopupMenuItems have unreliable hit-testing.
        PopupMenuItem<String>(
          value: 'rename',
          child: Row(children: [
            Expanded(
              child: Text(_drawingTitle,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            ),
            const SizedBox(width: 12),
            const Icon(Icons.edit, size: 16),
          ]),
        ),
        PopupMenuItem<String>(
          enabled: false,
          child: Text(l10n.editorDocInfo(engine.width, engine.height, engine.frameCount),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
        ),
        _menuRow('watchReplay', Icons.replay, l10n.menuWatchReplay),
        _menuRow('history', Icons.history, l10n.historyTitle),
        const PopupMenuDivider(),
        _menuRow('social', Icons.groups_outlined, l10n.menuSocial, submenu: true),
        _menuRow('file', Icons.folder_outlined, l10n.menuFile, submenu: true),
        _menuRow('share', Icons.import_export, l10n.menuImportExport, submenu: true),
        _menuRow('canvas', Icons.crop_rotate, l10n.menuCanvas, submenu: true),
        _menuRow('view', Icons.visibility_outlined, l10n.menuView, submenu: true),
        _menuRow('keyboard', Icons.keyboard_outlined, l10n.menuKeyboard),
        // The editor is reachable without ever opening the Club's Settings, so the language
        // choice has its own entry here. Hidden while the app ships one language.
        if (availableLanguages.length > 1) _menuRow('language', Icons.language, l10n.menuLanguage),
        // The way out, last and on its own: users reported the Social submenu's entry hard to
        // find (2026-11-23). Same action, same name, two places.
        const PopupMenuDivider(),
        _menuRow('exit', Icons.logout, l10n.menuExitToClub, trailing: _clubBadgeOrNull(tappable: true)),
      ],
    );
  }

  // Leave the editor for the Club pillar (the shell switches; the drawing is autosaved).
  void _exitToClub() => ref.read(openClubProvider.notifier).state++;

  // Leave for the Club's Notifications page (a tap on an Exit to Club row's badge). It goes the
  // way a tapped OS push does: a push that names no artwork or profile opens that page, over
  // the Club home, so Back shows the Club.
  void _exitToNotifications() {
    ref.read(pendingPushOpenProvider.notifier).state = const PushOpen();
    _exitToClub();
  }

  void _onEditorMenu(String v) {
    switch (v) {
      case 'exit':
        _exitToClub();
        break;
      case 'rename':
        _renameCurrentDrawing();
        break;
      case 'social':
        _socialMenu();
        break;
      case 'watchReplay':
        _watchReplay();
        break;
      case 'history':
        _openHistory();
        break;
      case 'file':
        _fileMenu();
        break;
      case 'share':
        _importExportMenu();
        break;
      case 'canvas':
        _canvasMenu();
        break;
      case 'view':
        _viewMenu();
        break;
      case 'keyboard':
        _openKeyboardHelp();
        break;
      case 'language':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LanguagePage()));
        break;
    }
  }

  // A grouped submenu, as a bottom sheet (consistent with the frame/layer/palette menus). `rows`
  // builds the action tiles with the sheet's own context so each can dismiss itself.
  void _editorSubMenu(String title, List<Widget> Function(BuildContext) rows) {
    showAppSheet(
      context: context,
      // Scrolls: the Canvas submenu is taller than half of a small phone (it overflowed
      // by 124 px on a 320 x 568 screen).
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(dense: true, title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))),
            const Divider(height: 1),
            ...rows(ctx),
          ]),
        ),
      ),
    );
  }

  ListTile _sheetItem(BuildContext ctx, IconData icon, String label, VoidCallback action,
          {Color? color, Widget? trailing}) =>
      ListTile(
        leading: Icon(icon, color: color),
        title: Text(label),
        trailing: trailing,
        onTap: () {
          Navigator.pop(ctx);
          action();
        },
      );

  // The Club-facing actions: leave for the Club pillar, publish this drawing, or hand it to another
  // app. The system share sheet is a mobile concept; desktop users export to a file instead.
  void _socialMenu() => _editorSubMenu(context.l10n.menuSocial, (ctx) => [
        _sheetItem(ctx, Icons.public, ctx.l10n.menuExitToClub, _exitToClub,
            trailing: _clubBadgeOrNull(tappable: true)),
        _sheetItem(ctx, Icons.cloud_upload_outlined, ctx.l10n.publishTitle, _postToClub),
        if (Platform.isAndroid || Platform.isIOS) _sheetItem(ctx, Icons.share, ctx.l10n.menuShare, _share),
        if (Platform.isAndroid || Platform.isIOS)
          _sheetItem(ctx, Icons.layers_outlined, ctx.l10n.menuShareLayers, _shareLayers),
      ]);

  void _fileMenu() => _editorSubMenu(context.l10n.menuFile, (ctx) => [
        _sheetItem(ctx, Icons.insert_drive_file_outlined, ctx.l10n.fileNew, _newDialog),
        _sheetItem(ctx, Icons.collections_bookmark_outlined, ctx.l10n.fileMyDrawings, _openGallery),
        _sheetItem(ctx, Icons.folder_open, ctx.l10n.fileOpen, _open),
        // The phone's photo library (ADR 0100); Windows has none.
        if (Platform.isAndroid || Platform.isIOS)
          _sheetItem(ctx, Icons.photo_library_outlined, ctx.l10n.fileOpenPhotos, _openFromPhotos),
        _sheetItem(ctx, Icons.save, ctx.l10n.commonSave, _save),
        // Opens the Frames page, whose More sheet saves or exports a set of frames (ADR 0098).
        _sheetItem(ctx, Icons.save_as_outlined, ctx.l10n.fileSaveFrames, _openFramesPage),
      ]);

  void _importExportMenu() => _editorSubMenu(context.l10n.menuImportExport, (ctx) => [
        _sheetItem(ctx, Icons.image_outlined, ctx.l10n.ioImportFile, _importFromFile),
        if (Platform.isAndroid || Platform.isIOS)
          _sheetItem(ctx, Icons.photo_library_outlined, ctx.l10n.ioImportPhotos, _importFromPhotos),
        _sheetItem(ctx, Icons.collections_bookmark_outlined, ctx.l10n.ioImportMyDrawings, _importFromMyDrawings),
        // Frame/layer stills offer PNG or lossless WebP inside the export dialog.
        _sheetItem(ctx, Icons.photo_outlined, ctx.l10n.ioExportFrame, _exportFrame),
        _sheetItem(ctx, Icons.layers_outlined, ctx.l10n.ioExportLayer, _exportLayer),
        _sheetItem(ctx, Icons.gif_box_outlined, ctx.l10n.ioExportAnimation('GIF'), _exportGif), // l10n-ignore: format name
        _sheetItem(ctx, Icons.animation, ctx.l10n.ioExportAnimation('WebP'), _exportWebp), // l10n-ignore: format name
        // Post to Club lives in the Social submenu, beside Exit to Club.
      ]);

  // Whole-canvas operations (all frames + layers). The Rotate/Flip *tools* act on the active layer
  // or selection; these are the document-wide versions.
  void _canvasMenu() => _editorSubMenu(context.l10n.menuCanvas, (ctx) => [
        _sheetItem(ctx, Icons.aspect_ratio, ctx.l10n.canvasResize, _resizeCanvasDialog),
        _sheetItem(ctx, Icons.photo_size_select_large, ctx.l10n.canvasScale, _scaleImageDialog),
        _sheetItem(ctx, Icons.crop, ctx.l10n.canvasCrop, _cropCanvasPage),
        const Divider(height: 1),
        _sheetItem(ctx, Icons.rotate_right, ctx.l10n.optRotateCw, () => _act('Rotate(1)')),
        _sheetItem(ctx, Icons.rotate_left, ctx.l10n.optRotateCcw, () => _act('Rotate(3)')),
        _sheetItem(ctx, Icons.sync, ctx.l10n.canvasRotate180, () => _act('Rotate(2)')),
        const Divider(height: 1),
        _sheetItem(ctx, Icons.swap_horiz, ctx.l10n.canvasFlipH, () => _act('FlipCanvasH()')),
        _sheetItem(ctx, Icons.swap_vert, ctx.l10n.canvasFlipV, () => _act('FlipCanvasV()')),
      ]);

  // View > Grid…: the pixel grid's switch and the Divisions picker. The sheet stays open and
  // has no scrim, so each choice shows on the canvas behind it at once.
  void _gridSheet() {
    showAppSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1A1C1F),
      barrierColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final l = ctx.l10n;
        void change(VoidCallback f) {
          setState(f);
          setS(() {});
          _redraw();
        }

        return _sheetScaffold(ctx, [
          Text(l.gridTitle, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          SwitchListTile(
            key: const ValueKey('grid-pixel'),
            contentPadding: EdgeInsets.zero,
            title: Text(l.gridPixel),
            subtitle: Text(l.gridPixelSub, style: const TextStyle(fontSize: 12, color: Colors.white60)),
            value: _grid,
            onChanged: (v) => change(() => _grid = v),
          ),
          const SizedBox(height: 4),
          Text(l.gridDivisions, style: const TextStyle(fontSize: 14)),
          const SizedBox(height: 2),
          Text(l.gridDivisionsSub, style: const TextStyle(fontSize: 12, color: Colors.white60)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final d in kGridDivisionChoices)
              ChoiceChip(
                key: ValueKey('grid-div-$d'),
                selected: _gridDivisions == d,
                showCheckmark: false,
                selectedColor: const Color(0xFF30A050),
                label: Text(d == 0 ? l.optOff : '$d × $d'),
                onSelected: (_) => change(() => _gridDivisions = d),
              ),
          ]),
          const SizedBox(height: 8),
        ]);
      }),
    );
  }

  void _viewMenu() => _editorSubMenu(context.l10n.menuView, (ctx) => [
        _sheetItem(ctx, (_grid || _gridDivisions > 0) ? Icons.grid_on : Icons.grid_off, ctx.l10n.viewGrid, _gridSheet),
        _sheetItem(
          ctx,
          _overscan ? Icons.crop_free : Icons.crop_din,
          _overscan ? ctx.l10n.viewOverscanOn : ctx.l10n.viewOverscanOff,
          () {
            setState(() => _overscan = !_overscan);
            // Through _act (not a bare _send): the toggle changes the DISPLAY size (canvas ↔
            // storage), and only _act's _refreshState re-reads it into the _dispW/_dispH cache.
            // A bare _send left the cache stale, so the next present decoded the 3×3 storage
            // buffer at canvas dimensions — a gray sheet over the canvas, no gutter, until an
            // unrelated verb refreshed the cache (2026-09-03). _act also journals it and taps
            // the autosave gate like every engine mutation. [replay]
            _act('SetOverscanView(${_overscan ? 1 : 0})');
          },
        ),
        _sheetItem(
          ctx,
          _threeRowToolbar ? Icons.table_rows : Icons.table_rows_outlined,
          _threeRowToolbar ? ctx.l10n.viewThreeRowOn : ctx.l10n.viewThreeRowOff,
          () {
            setState(() => _threeRowToolbar = !_threeRowToolbar);
            _persistThreeRowToolbar();
            _syncMirrorToShown(); // leaving 3 rows drops the pinned slot a hidden Mirror sat in
          },
        ),
        // ADR 0090: hidden, the primary swatch moves to row-1 and opens the Swatches sheet.
        _sheetItem(
          ctx,
          _paletteRowHidden ? Icons.palette_outlined : Icons.palette,
          _paletteRowHidden ? ctx.l10n.viewPaletteRowHidden : ctx.l10n.viewPaletteRowShown,
          () {
            setState(() => _paletteRowHidden = !_paletteRowHidden);
            _persistPaletteRowHidden();
          },
        ),
        _sheetItem(
          ctx,
          _clubBadge ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
          _clubBadge ? ctx.l10n.viewClubBadgeOn : ctx.l10n.viewClubBadgeOff,
          () {
            setState(() => _clubBadge = !_clubBadge);
            _persistClubBadge();
          },
        ),
        // ADR 0018: the hidden count rides the label so a tidied grid never reads as "my tool vanished".
        _sheetItem(
          ctx,
          Icons.checklist,
          _hiddenTools.isEmpty
              ? ctx.l10n.viewShowHideTools
              : ctx.l10n.viewShowHideToolsCount(_hiddenTools.length),
          _showHideToolsSheet,
        ),
        _sheetItem(ctx, Icons.fit_screen, ctx.l10n.viewFit, _fitView),
        // ADR 0068: with every tool option remembered, this is the way back to the defaults.
        _sheetItem(ctx, Icons.restart_alt, ctx.l10n.viewResetToolSettings, _resetToolSettings),
      ]);

  List<dynamic> _layerList() {
    final frames = (_state['frame_detail'] as List?) ?? [];
    final active = engine.activeFrame;
    if (active < frames.length) {
      return (frames[active]['layers'] as List?) ?? [];
    }
    return [];
  }

  int _activeLayerIndex() {
    final frames = (_state['frame_detail'] as List?);
    if (frames != null && engine.activeFrame < frames.length) {
      return frames[engine.activeFrame]['active_layer'] ?? 0;
    }
    return 0;
  }

  // The move-group is a set of layer indices into the active frame. The engine resets or remaps
  // its own copy (Session.layer_sel) whenever the layer list or the active frame changes; these
  // two helpers mirror that locally so the UI chips never point at the wrong layer.
  void _clearLayerGroup() {
    if (_selLayers.isNotEmpty) setState(() => _selLayers.clear());
  }

  // After deleting layer `removed`: drop it from the group and shift higher indices down,
  // matching the engine's own remap.
  void _remapLayerGroupRemoved(int removed) {
    if (_selLayers.isEmpty) return;
    final next = _selLayers.where((li) => li != removed).map((li) => li > removed ? li - 1 : li).toSet();
    setState(() => _selLayers
      ..clear()
      ..addAll(next));
  }

  // Push the current move-group to the engine's layer selection so both the Move-tool layer drag
  // and the nudge buttons act on the whole group (or just the active layer when none is grouped).
  void _syncLayerSel() {
    if (_selLayers.isNotEmpty) {
      // SetMoveGroup sets the Move group without changing the active layer (it stays put).
      // ANY non-empty set is a real group now, one member included: the engine holds it by
      // layer id and an empty group means "no group", so a lone badged layer really is what
      // the Move tool drags [G-33, ADR 0013].
      final list = (_selLayers.toList()..sort()).join(',');
      _send('SetMoveGroup($list)');
    } else {
      _send('SetActiveLayer(${_activeLayerIndex()})');
    }
  }

  // Nudge whatever the Move tool would drag: the selected pixels if there's a selection, else the
  // active layer / move-group. Pixel/layer nudges always go through the move DRAFT — an arrow tap
  // with no draft pending opens one first (like a canvas drag's first movement), so the nudge stays
  // uncommitted until Commit/Cancel. Selection-mask nudges stay immediate by decision: they are
  // lightweight, fully undoable, and have no floating preview to commit.
  //
  // A HELD arrow is one undo step everywhere (2026-12-10): pixel/layer moves already are (one
  // draft), and a selection-mask hold opens the same MoveSelectionBegin/Commit session a canvas
  // drag of the mask does.
  void _nudgeMoveHoldStart() {
    if (!_moveSelectionMode || _nudgeHoldSel) return;
    _send('MoveSelectionBegin()');
    _nudgeHoldSel = true;
  }

  // Runs in a microtask when the arrows left the tree mid-hold (a tool switch), hence `mounted`.
  // MoveSelectionCommit is a no-op when no session is open.
  void _nudgeMoveHoldEnd() {
    if (!_nudgeHoldSel) return;
    _nudgeHoldSel = false;
    if (!mounted) return;
    _send('MoveSelectionCommit()');
    _refreshState(); // pick up the new undo/redo availability
    setState(() {});
  }

  void _nudgeMove(int dx, int dy) {
    if (_moveSelectionMode) {
      _act('MoveSelection($dx,$dy)'); // move only the selection mask
      return;
    }
    if (_playing) _pause(); // a nudge is editing intent (ADR 0012), same as a canvas stroke
    if (!_hasMoveDraft) {
      if (!_moveFrameMode) _syncLayerSel(); // a frame move takes every layer, never the group
      // Refused when there is nothing to move (empty layer, no selection): the follow-up
      // MoveDraftMove is then a clean engine no-op and the tap does nothing, matching a drag.
      _send(_moveDraftBeginVerb);
    }
    _send('MoveDraftMove($dx,$dy)');
    _refreshState();
    _redraw();
  }

  // Fetch one layer thumbnail and decode it into the cache, without rebuilding anything. True
  // when an image was stored. A second request for a key whose load is under way gets that load.
  Future<bool> _loadLayerThumb(int frame, int layer, int hash) {
    final key = _layerKey(frame, layer);
    final pending = _layerThumbInFlight[key];
    if (pending != null) return pending;
    final (tw, th) = _thumbSize();
    final bytes = engine.layerThumb(frame, layer, tw, th);
    if (bytes.length < tw * th * 4) return Future.value(false);
    late final Future<bool> load;
    load = () async {
      final ui.Image img;
      try {
        img = await _decode(bytes, tw, th);
      } finally {
        // A document switch clears the guards mid-decode; only drop our own entry.
        if (identical(_layerThumbInFlight[key], load)) _layerThumbInFlight.remove(key);
      }
      if (!mounted) {
        img.dispose();
        return false;
      }
      _storeLayerThumb(key, hash, img);
      return true;
    }();
    _layerThumbInFlight[key] = load;
    return load;
  }

  // Put a thumbnail in the cache as its most recently used entry, then evict the least recently
  // used ones past the cap. The active frame's thumbnails are never evicted: they are what the
  // strip is showing, and dropping one makes its tile blank until it is fetched again.
  void _storeLayerThumb(int key, int hash, ui.Image img) {
    _layerThumbs.remove(key)?.img.dispose();
    _layerThumbs[key] = ThumbCache(hash, img);
    if (_layerThumbs.length <= _EditorPageState._kLayerThumbCap) return;
    final active = engine.activeFrame;
    final victims = <int>[];
    for (final k in _layerThumbs.keys) {
      if (_layerThumbs.length - victims.length <= _EditorPageState._kLayerThumbCap) break;
      if (k != key && k ~/ _EditorPageState._kLayerKeyStride != active) victims.add(k);
    }
    for (final k in victims) {
      _layerThumbs.remove(k)?.img.dispose();
    }
  }

  // The strip's and the layer sheet's lazy path: load, then rebuild the page.
  Future<void> _genLayerThumb(int frame, int layer, int hash) async {
    if (await _loadLayerThumb(frame, layer, hash) && mounted) setState(() {});
  }

  // Bring one thumbnail up to [hash]. A load already under way may have started from older
  // content, so its result is checked and the thumbnail fetched once more if it is behind.
  Future<void> _ensureLayerThumb(int frame, int layer, int hash) async {
    final key = _layerKey(frame, layer);
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!mounted || _layerThumbs[key]?.hash == hash) return;
      await _loadLayerThumb(frame, layer, hash);
    }
  }

  // Called by the presenter before a full rebuild: make the thumbnails of the layer tiles on
  // screen (and a few on either side) current for the active frame, missing and out-of-date ones
  // alike. Null when there is nothing to wait for. Tiles farther along a long strip keep the
  // lazy path, so a 128-layer frame does not hold the canvas back.
  Future<void>? _warmLayerThumbs() {
    const margin = 2; // tiles warmed past each end of the viewport
    const fallback = 12; // tiles warmed when the strip has not been laid out yet
    final count = _layerList().length;
    if (count == 0) return null;
    final frame = engine.activeFrame;
    var first = 0, last = math.min(count, fallback) - 1;
    final ext = _layerTileExtent;
    if (ext > 0 && _layerStripCtrl.positions.length == 1) {
      final pos = _layerStripCtrl.position;
      if (pos.hasPixels && pos.hasViewportDimension) {
        final view = pos.viewportDimension;
        // The new frame may have fewer layers than the one the strip is scrolled for: the list
        // clamps its offset on the next layout, so measure from the clamped one. (4 = the
        // list's leading padding.)
        final maxOffset = math.max(0.0, count * ext + 8 - view);
        final offset = pos.pixels.clamp(0.0, maxOffset);
        first = ((offset - 4) / ext).floor() - margin;
        last = ((offset + view - 4) / ext).ceil() + margin;
      }
    }
    first = first.clamp(0, count - 1);
    last = last.clamp(0, count - 1);
    final loads = <Future<void>>[];
    for (var i = first; i <= last; i++) {
      final hash = engine.layerHash(frame, i);
      final key = _layerKey(frame, i);
      final cached = _layerThumbs[key];
      if (cached != null && cached.hash == hash) {
        // On screen and current: mark it recently used.
        _layerThumbs.remove(key);
        _layerThumbs[key] = cached;
      } else {
        loads.add(_ensureLayerThumb(frame, i, hash));
      }
    }
    return loads.isEmpty ? null : Future.wait(loads);
  }

  // Layers film-strip (mirrors the frame film-roll): each tile shows just that layer on a
  // checkerboard (transparent) background. Horizontal band in portrait, vertical strip right of
  // the canvas in landscape. "Add layer" is the leading item (hold it for Duplicate layer); the
  // other per-layer actions live in each tile's long-press menu.
  Widget _buildLayers(List<dynamic> layers, {Axis axis = Axis.horizontal}) {
    final vertical = axis == Axis.vertical;
    final frames = (_state['frame_detail'] as List?);
    int activeLayer = 0;
    if (frames != null && engine.activeFrame < frames.length) {
      activeLayer = frames[engine.activeFrame]['active_layer'] ?? 0;
    }
    final frame = engine.activeFrame;
    final (tw, th) = _thumbSize();
    final s = _chromeScale;
    final tileMain =
        vertical ? (40.0 * s * th / tw).clamp(26.0 * s, 72.0 * s) : (40.0 * s * tw / th).clamp(26.0 * s, 72.0 * s);
    _layerTileExtent = tileMain + 10; // container (tileMain + 6) + 2+2 main-axis margins, both axes
    if (_layerRevealPending) {
      _layerRevealPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureActiveLayerVisible();
      });
    }
    return Container(
      height: vertical ? null : 56 * s,
      width: vertical ? 56 * s : null,
      color: const Color(0xFF1A1C1F),
      child: Flex(direction: vertical ? Axis.vertical : Axis.horizontal, children: [
        // Tap adds a blank layer; hold (or right-click) offers Add layer / Duplicate layer.
        _addButton(tooltip: context.l10n.editorAddLayer, onTap: _addLayer, onHold: _addLayerMenu),
        Container(width: vertical ? null : 1, height: vertical ? 1 : null, color: Colors.black26),
        Expanded(
          child: StripScroller(
            axis: axis,
            controller: _layerStripCtrl,
            child: ListView.builder(
              controller: _layerStripCtrl,
              scrollDirection: axis,
              itemCount: layers.length,
              padding: vertical ? const EdgeInsets.symmetric(vertical: 4) : const EdgeInsets.symmetric(horizontal: 4),
              itemBuilder: (_, i) {
                final l = layers[i] as Map<String, dynamic>;
                final sel = i == activeLayer;
                final inGroup = _selLayers.contains(i);
                final visible = l['visible'] == true;
                final hash = engine.layerHash(frame, i);
                final key = _layerKey(frame, i);
                final cached = _layerThumbs[key];
                if (cached == null || cached.hash != hash) _genLayerThumb(frame, i, hash);
                // The eye's box, which is also all of the tile that takes its tap: up to 22 px,
                // and never as far as the middle of the tile, which selects the layer (the box
                // sits inside the tile's border, up to 2 px, hence the 3).
                final eyeBox = math.min(22.0, ((tileMain + 6) / 2 - 3).floorToDouble());
                return GestureDetector(
                  onTap: () {
                    final second = _stripSecondTap(_layerKey(frame, i));
                    setState(() => _selLayers.clear());
                    _act('SetActiveLayer($i)');
                    // Double-tap: the Layers page, which opens scrolled to the active layer. (The
                    // eye below takes its own taps, so toggling visibility twice never lands here.)
                    if (second && i == _activeLayerIndex()) _openLayersPage();
                  },
                  onLongPress: () => _layerOptions(i),
                  onSecondaryTap: () => _layerOptions(i),
                  child: Container(
                    width: vertical ? null : tileMain + 6,
                    height: vertical ? tileMain + 6 : null,
                    margin: vertical
                        ? const EdgeInsets.symmetric(horizontal: 5, vertical: 2)
                        : const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF101214),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        // active layer always shows blue (it stays put while grouped); other
                        // grouped layers show amber.
                        color: sel ? const Color(0xFF4080C0) : (inGroup ? Colors.amber : Colors.black26),
                        width: (sel || inGroup) ? 2 : 1,
                      ),
                    ),
                    child: Stack(fit: StackFit.expand, children: [
                      Padding(
                        padding: const EdgeInsets.all(2),
                        child: Opacity(
                          opacity: visible ? 1 : 0.35,
                          child: CustomPaint(
                            painter: const CheckerPainter(),
                            child: cached != null
                                ? RawImage(image: cached.img, fit: BoxFit.contain, filterQuality: FilterQuality.none)
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      // quick visibility toggle (top-left)
                      Positioned(
                        left: 0,
                        top: 0,
                        child: GestureDetector(
                          key: ValueKey('layer-eye-$i'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _act('SetLayerVisible($i, ${!visible})'),
                          // A 16 px eye in a 20 px box on a square canvas's tile (2026-12-08,
                          // asked for by Monster; it was a 13 px icon in a 15 px box). The box is
                          // the whole tap area: a wider corner (28 px at first) reached the middle
                          // of the tile, so a tap meant to select the layer hid it instead.
                          child: Container(
                            width: eyeBox,
                            height: eyeBox,
                            padding: const EdgeInsets.all(2),
                            color: const Color(0xCC000000),
                            child: Icon(visible ? Icons.visibility : Icons.visibility_off,
                                size: eyeBox - 4, color: Colors.white70),
                          ),
                        ),
                      ),
                      // top-right badges: in-move-group (amber move icon, ~ the size of the top-left
                      // visibility icon) and locked. A Row keeps them from overlapping.
                      if (inGroup || l['locked'] == true)
                        Positioned(
                          right: 1,
                          top: 1,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (inGroup)
                              Container(
                                padding: const EdgeInsets.all(1),
                                color: const Color(0xCC000000),
                                child: const Icon(Icons.open_with, size: 13, color: Colors.amber),
                              ),
                            if (l['locked'] == true)
                              const Padding(
                                padding: EdgeInsets.only(left: 1),
                                child: Icon(Icons.lock, size: 12, color: Colors.white54),
                              ),
                          ]),
                        ),
                      // bottom-left: the Live layer's kind and "fx" (ADR 0064)
                      if (liveLayersOn && (layerLive(l) != null || layerFx(l).isNotEmpty))
                        Positioned(
                          left: 1,
                          bottom: 1,
                          child: Container(
                            key: ValueKey('layer-badge-$i'),
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            color: const Color(0xCC000000),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              if (layerLive(l) != null)
                                Icon(liveKindIcon(layerLive(l)!.kind), size: 11, color: const Color(0xFF8FB8F0)),
                              if (layerFx(l).isNotEmpty)
                                const Text('fx', // l10n-ignore: the universal abbreviation
                                    style: TextStyle(fontSize: 9, height: 1.1, color: Color(0xFF8FB8F0), fontWeight: FontWeight.w700)),
                            ]),
                          ),
                        ),
                      // bottom-right: two-letter blend-mode badge, only when non-Normal
                      if (blendBadgeText(context.l10n, '${l['blend'] ?? 'Normal'}').isNotEmpty) // l10n-ignore: engine blend mode
                        Positioned(
                          right: 1,
                          bottom: 1,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                            color: const Color(0xCC000000),
                            child: Text(
                              blendBadgeText(context.l10n, '${l['blend'] ?? 'Normal'}'), // l10n-ignore: engine blend mode
                              style: const TextStyle(
                                  fontSize: 8, color: Colors.white70, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),
      ]),
    );
  }

}
