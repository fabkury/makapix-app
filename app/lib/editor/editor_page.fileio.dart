part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState — a State subclass — so calling the
// @protected setState here is safe; the analyzer's check is a false positive for the
// part/extension split that keeps each editor file focused and under ~400 lines.)

// The Resize-canvas 3×3 anchor grid, indexed [y][x]: the engine DSL name, the arrow icon per
// cell, and the human phrase for the caption.
const _anchorNames = [
  ['TopLeft', 'Top', 'TopRight'], // l10n-ignore: DSL anchor names
  ['Left', 'Center', 'Right'], // l10n-ignore: DSL anchor names
  ['BottomLeft', 'Bottom', 'BottomRight'], // l10n-ignore: DSL anchor names
];
const _anchorIcons = [
  [Icons.north_west, Icons.north, Icons.north_east],
  [Icons.west, Icons.filter_center_focus, Icons.east],
  [Icons.south_west, Icons.south, Icons.south_east],
];
/// The caption for the anchor cell at column [x], row [y]: one whole sentence per cell, so
/// each language words its own.
String _anchorCaption(AppLocalizations l, int x, int y) => switch ((y, x)) {
      (0, 0) => l.anchorTopLeft,
      (0, 1) => l.anchorTop,
      (0, 2) => l.anchorTopRight,
      (1, 0) => l.anchorLeft,
      (1, 2) => l.anchorRight,
      (2, 0) => l.anchorBottomLeft,
      (2, 1) => l.anchorBottom,
      (2, 2) => l.anchorBottomRight,
      _ => l.anchorCenter,
    };

// Save/open .mkpx, image import, PNG/GIF export, Post-to-Club, edit/remix intake,
// and the resize/duration dialogs + color-picker entry point.
extension _EditorFileIo on _EditorPageState {
  // Export a portable .mkpx to a user-chosen location. (This is separate from the automatic library
  // autosave, which keeps the working drawing safe regardless — see editor_page.persistence.dart.)
  Future<void> _save() async {
    // A portable, user-visible file → the compact (DEFLATE) profile. The library autosave and the
    // render-snapshot paths (PNG/GIF/WebP export) keep the cheap plain profile; `_open` loads either.
    // Provenance travels with the file (META chunk), so lineage survives export/share round trips.
    final bytes = engine.saveCompactWithMeta(_provenance.toMeta());
    final l10n = context.l10n;
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: l10n.fileSaveTitle,
        fileName: 'untitled.mkpx',
        type: FileType.custom,
        allowedExtensions: ['mkpx'],
        bytes: bytes, // required on Android/iOS — the picker writes the file itself there
      );
      if (path == null) return; // the user canceled
      // On desktop, saveFile returns a path WITHOUT writing, so write here. On mobile the picker
      // already wrote the file (and `path` is a content URI that File() can't write to), so skip.
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      if (mounted) _toast(l10n.fileSaved(bytes.length ~/ 1024));
    } catch (e) {
      if (mounted) _toast(l10n.fileSaveFailed('$e'));
    }
  }

  /// User-facing message for a failed `.mkpx` load, by cause.
  String _loadFailureMessage(LoadStatus s) => switch (s) {
        LoadStatus.unsupportedVersion => appL10n.loadNewerVersion,
        LoadStatus.notMkpx => appL10n.loadNotMkpx,
        LoadStatus.corrupt => appL10n.loadCorrupt,
        LoadStatus.overBudget => appL10n.loadOverBudget,
        _ => appL10n.loadFailed,
      };

  // File → Open: any supported file becomes a NEW library drawing, true to the source (CONTEXT.md
  // "Open" — Import is the other gesture, into the current drawing). The picked bytes are sniffed
  // (open_file.dart), never trusted by extension: an .mkpx signature opens as a document, anything
  // else is tried as a raster image.
  Future<void> _open() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: kOpenExtensions);
    if (res == null || res.files.single.path == null) return;
    final name = res.files.single.name;
    final bytes = await File(res.files.single.path!).readAsBytes();
    if (!mounted) return;
    if (isMkpxBytes(bytes)) {
      await _openMkpx(name, bytes);
    } else {
      await _openRaster(name, bytes);
    }
  }

  // Open a raster file (PNG / GIF / APNG / WebP / JPEG / BMP) as a new drawing at its own size:
  // one frame per animation frame with its duration, nothing scaled, cropped, or placed. A source
  // that cannot be a drawing at its own size, or may need more memory than one can use, is offered
  // as a smaller copy (ADR 0093). Everything that can fail happens BEFORE the outgoing drawing is
  // released, so a corrupt, refused or canceled file leaves the current drawing untouched.
  Future<void> _openRaster(String name, Uint8List bytes) async {
    final src = await _probeImage(bytes);
    if (!mounted) return;
    if (src == null) {
      _toast(appL10n.openNotSupported(name));
      return;
    }
    final refusal = openRasterRefusal(name, src.w, src.h, src.frames, maxDim: Engine.maxDim);
    if (refusal != null) {
      _toast(refusal, duration: const Duration(seconds: 4));
      return;
    }
    var copy = SmallerCopy(src.w, src.h, ImportShrink.smooth);
    var ask = !Engine.canvasAllowed(src.w, src.h) ||
        paintedLayersThatFit(src.w, src.h, _memHardBudget) < src.frames;
    SmallerCopy? failed; // the last size that turned out not to fit
    PreparedImport? frames;
    while (frames == null) {
      if (ask) {
        final choice = await showSmallerCopyDialog(context,
            srcW: src.w,
            srcH: src.h,
            frames: src.frames,
            memBudget: _memHardBudget,
            failed: failed,
            shrink: copy.shrink,
            editNumber: (name, value, max, set) =>
                _editSliderValue(name, value.toDouble(), 1, max.toDouble(), (v) => set(v.round()), integer: true));
        if (choice == null || !mounted) return;
        copy = choice;
      }
      final (w, h) = (copy.w, copy.h);
      final ImportStatus status;
      (frames, status) = await _runWithImportSpinner(
          () => Engine.prepareImport(bytes,
              canvasW: w,
              canvasH: h,
              mode: 1, // Stretch: onto a canvas of its own size that is the identity
              shrink: (w, h) == (src.w, src.h) ? ImportShrink.none : copy.shrink),
          cancelable: true);
      if (!mounted) {
        frames?.dispose();
        return;
      }
      switch (status) {
        case ImportStatus.ok:
          break;
        case ImportStatus.refused:
          (ask, failed) = (true, copy);
        case ImportStatus.canceled:
          return;
        case ImportStatus.tooLarge:
          _toast(appL10n.openTooLarge(name));
          return;
        case ImportStatus.failed:
          _toast(appL10n.openUnsupported(name));
          return;
      }
    }
    var ok = false;
    try {
      if (!await _releaseOutgoingDrawingInteractive(name)) return;
      if (!mounted) return;
      _send('NewDocument(${copy.w},${copy.h})');
      ok = engine.applyImport(frames, asLayer: false) == ImportStatus.ok;
    } finally {
      frames.dispose();
    }
    _resendEngineTool();
    _clubSource = null;
    // Every pixel came from outside: the sticky import bit (artwork-provenance 0001 §1) carries
    // the format, exactly as an Import would. A failed fill holds a blank document — claim nothing.
    _provenance = ok ? (DocProvenance.fresh()..markImported(importedFormatFromFileName(name))) : DocProvenance.unknown();
    final saved = _createFreshDrawing(title: titleFromFileName(name), contentFromBytes: true, reason: 'open');
    _refreshState(); // the drawing is on screen, and can be drawn on, while it is being saved
    _redraw();
    _toast(ok ? appL10n.openedFrames(name, engine.frameCount) : appL10n.openNoMemory(name));
    await saved;
  }

  Future<void> _openMkpx(String name, Uint8List bytes) async {
    // Opening an external file is a NEW library drawing (never overwrites the current one). Ask
    // keep/discard/cancel for a non-blank canvas, release the current drawing accordingly, then
    // load; only adopt a new drawing if the load succeeds, so a corrupt file leaves the current
    // drawing intact.
    if (!await _releaseOutgoingDrawingInteractive(name)) return;
    final status = _loadIntoEngine(bytes);
    if (status.loaded) {
      if (status == LoadStatus.okWithWarnings) {
        debugPrint('open: "$name" loaded with a content-hash warning');
      }
      _clubSource = null;
      _restoreProvenance(bytes);
      final saved = _createFreshDrawing(title: titleFromFileName(name), contentFromBytes: true, reason: 'open');
      _refreshState(); // on screen while it is being saved
      _redraw();
      _toast(appL10n.opened(name));
      await saved;
    } else {
      // Load failed; resume autosaving (and journaling) the still-current drawing. The
      // release above detached the journal; re-attach in resume mode — the keep-branch's
      // flushNow wrote a fresh marker, and the discard branch deleted the folder, in which
      // case attachResume re-anchors on the engine's untouched document. [replay]
      final id = _drawingId;
      if (id != null) _resumeTracking(id);
      if (mounted) _toast(_loadFailureMessage(status));
    }
    if (mounted) {
      _refreshState();
      _redraw();
    }
  }

  Future<void> _importImage() async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'gif', 'jpg', 'jpeg', 'bmp', 'webp', 'apng'],
    );
    if (res == null || res.files.single.path == null) return;
    final bytes = await File(res.files.single.path!).readAsBytes();

    final src = await _probeImage(bytes);
    if (!mounted) return;
    if (src == null) {
      _toast(appL10n.importFailed);
      return;
    }
    final srcW = src.w, srcH = src.h;
    // The animated preview both the Crop and the Place pages draw: decoded once, disposed once
    // when the flow ends (the finally below), whichever pages were visited.
    final preview = RasterPreview(bytes, srcW: srcW, srcH: srcH);
    unawaited(preview.load());
    // The Fit / Stretch / Crop chooser only earns its place for a source larger than the canvas
    // (2026-09-01): a source no larger than the canvas is placed 1:1 centered unless the user
    // flips "Scale up to fit"; one the exact canvas size has a single outcome and no scaling UI.
    final sizeClass = importSizeClass(srcW, srcH, engine.width, engine.height);
    // The off-canvas gutter (ADR 0030): a large source that fits within the storage area gets the
    // 1:1 choice — the default, since parking the overhang is exactly what the gutter is for.
    final gutterW = (engine.storageWidth - engine.width) ~/ 2;
    final gutterH = (engine.storageHeight - engine.height) ~/ 2;
    final nativeOffered =
        sizeClass == ImportSizeClass.large && nativeSizeOffered(srcW, srcH, engine.storageWidth, engine.storageHeight);
    int mode = nativeOffered ? kImportModeNative : kImportModeFit; // large sources
    bool scaleUp = false; // small sources
    bool asLayer = true;
    Rect? cropRect; // in source pixels; set together with mode == 2, never orphaned
    // An oversize crop region keeps its size (1:1, the overhang parked off-canvas — ADR 0034,
    // the default) or is downscaled to the canvas; chosen in the crop editor, always 1:1 at the
    // start of every import (user decision 2026-09-15: never remembered).
    bool cropNative = true;
    // Full-screen crop editor. Uses the OUTER _importImage `context` (not the dialog builder's
    // `ctx`): the route stacks above the still-open import dialog and returns to it on pop, so
    // `setS` runs normally. Cancelling keeps the previous mode (and any earlier crop); editing
    // an existing crop reopens the page on it, with its 1:1 / fit choice.
    Future<void> pickCrop(StateSetter setS) async {
      final r = await Navigator.of(context).push<CropChoice>(MaterialPageRoute(
        builder: (_) => CropPage(
          preview: preview,
          srcW: srcW,
          srcH: srcH,
          canvasW: engine.width,
          canvasH: engine.height,
          gutterW: gutterW,
          gutterH: gutterH,
          initialRect: mode == 2 ? cropRect : null,
          initialNative: cropNative,
        ),
      ));
      if (r != null) {
        setS(() {
          mode = 2;
          cropRect = r.rect;
          cropNative = r.native;
        });
      }
    }
    // The engine arguments for the current choices, the on-canvas size they produce, and whether
    // the Place step (ADR 0019) has anything to place — only when the result leaves canvas
    // uncovered in some dimension. The dialog's primary button reads Next in that case. A crop
    // travels with the Native mode code when it keeps its size (the engine then skips the
    // downscale), else with the Crop code — `mode` itself stays the chooser's selection.
    ({int mode, Rect? crop}) currentArgs() => sizeClass == ImportSizeClass.large
        ? (mode: mode == 2 && cropRect != null && cropNative ? kImportModeNative : mode, crop: cropRect)
        : smallSourceImportArgs(scaleUp: scaleUp, srcW: srcW, srcH: srcH);
    ({int w, int h}) currentPlaced() {
      final a = currentArgs();
      return importPlacedSize(
          srcW: srcW, srcH: srcH, canvasW: engine.width, canvasH: engine.height, mode: a.mode, crop: a.crop);
    }
    bool placeApplies() => placementApplies(currentPlaced(), engine.width, engine.height);
    const caption = TextStyle(fontSize: 12, color: Colors.white60);
    Future<bool?> importDialog() => showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.l10n.importTitle(res.files.single.name, srcW, srcH)),
          // Scrolls: every choice of the dialog on screen at once is taller than a small phone.
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (sizeClass == ImportSizeClass.large) ...[
              Text(ctx.l10n.importScaling, style: caption),
              const SizedBox(height: 4),
              ToggleButtons(
                isSelected: [mode == 0, mode == 1, mode == 2, if (nativeOffered) mode == 3],
                // Tapping Crop opens the crop editor at once; Fit/Stretch/1:1 drop any crop.
                onPressed: (i) {
                  if (i == 2) {
                    pickCrop(setS);
                  } else {
                    setS(() {
                      mode = i;
                      cropRect = null;
                    });
                  }
                },
                children: [
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(ctx.l10n.importFit)),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(ctx.l10n.importStretch)),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(ctx.l10n.importCrop)),
                  if (nativeOffered) const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('1:1')),
                ],
              ),
              if (mode == kImportModeNative)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    ctx.l10n.importNativeNote(engine.width, engine.height),
                    style: caption,
                  ),
                ),
              if (mode == 2 && cropRect != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Builder(builder: (_) {
                    final cw = cropRect!.width.toInt(), ch = cropRect!.height.toInt();
                    final placed = currentPlaced();
                    // Downscaled: say what lands; 1:1: say so (an oversize 1:1 region parks its
                    // overhang, which the Place page then shows).
                    final how = placed.w < cw || placed.h < ch ? '→ ${placed.w}×${placed.h}' : '1:1';
                    return OutlinedButton.icon(
                      icon: const Icon(Icons.crop, size: 16),
                      label: Text(ctx.l10n.importCropSummary(cw, ch, how)),
                      onPressed: () => pickCrop(setS),
                    );
                  }),
                ),
            ] else ...[
              Text(
                sizeClass == ImportSizeClass.exact
                    ? ctx.l10n.importSameSize
                    : scaleUp
                        ? ctx.l10n.importScaledUp(engine.width, engine.height)
                        : ctx.l10n.importPlaced(engine.width, engine.height),
                style: caption,
              ),
              if (sizeClass == ImportSizeClass.small)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(ctx.l10n.importScaleUp),
                  value: scaleUp,
                  onChanged: (v) => setS(() => scaleUp = v),
                ),
            ],
            const SizedBox(height: 12),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(ctx.l10n.importAsLayer),
              subtitle: Text(ctx.l10n.importAsLayerOff, style: const TextStyle(fontSize: 11)),
              value: asLayer,
              onChanged: (v) => setS(() => asLayer = v),
            ),
            Text(ctx.l10n.importStartFrame(engine.activeFrame + 1),
                style: const TextStyle(fontSize: 12, color: Colors.white60)),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(placeApplies() ? ctx.l10n.commonNext : ctx.l10n.importAction)),
          ],
        ),
      ),
    );
    try {
      // Dialog → (Place) → import. Back on the Place page reopens the dialog with every choice
      // intact; only the Place page's Import (or the dialog's, when nothing is placeable) commits.
      (int, int)? place;
      while (true) {
        final ok = await importDialog();
        if (ok != true || !mounted) return;
        if (!placeApplies()) break;
        final args = currentArgs();
        final placed = currentPlaced();
        // The start frame's current composite is the backdrop — copied out of the engine's
        // reused scratch buffer before _decode premultiplies it in place.
        // Storage-sized (canvas + gutter) so pixels already parked off-canvas show around the
        // canvas where the import may land (ADR 0030).
        final startFrame = engine.activeFrame;
        final backdrop = await _decode(
            Uint8List.fromList(engine.compositeFrameStorage(startFrame)), engine.storageWidth, engine.storageHeight);
        if (!mounted) {
          backdrop.dispose();
          return;
        }
        final r = await Navigator.of(context).push<(int, int)>(MaterialPageRoute(
          builder: (_) => PlacePage(
            preview: preview,
            srcRect: args.crop ?? Rect.fromLTWH(0, 0, srcW.toDouble(), srcH.toDouble()),
            canvasW: engine.width,
            canvasH: engine.height,
            gutterW: gutterW,
            gutterH: gutterH,
            placedW: placed.w,
            placedH: placed.h,
            startFrame: startFrame,
            backdrop: backdrop,
            memBudgetedBytes: ((_state['mem_budgeted_bytes'] as num?) ?? 0).toInt(),
            memHardBudget: ((_state['mem_hard_budget'] as num?) ?? 0).toInt(),
          ),
        ));
        backdrop.dispose();
        if (!mounted) return;
        if (r != null) {
          place = r;
          break;
        }
      }
      // A small source resolves to the engine's crop path (whole source, 1:1) or Fit.
      final placement = currentArgs();

      // Decode on a background isolate under a modal spinner: the decode is the expensive half
      // of an import (seconds for a many-frame GIF) and used to freeze the UI [audit #3]. The
      // modal also keeps the document from changing under the import — a frame tap mid-decode
      // would retarget startFrame.
      final status = await _runWithImportSpinner(() async {
        final (frames, status) = await Engine.prepareImport(bytes,
            canvasW: engine.width,
            canvasH: engine.height,
            mode: placement.mode,
            cropX: placement.crop?.left.toInt() ?? 0,
            cropY: placement.crop?.top.toInt() ?? 0,
            cropW: placement.crop?.width.toInt() ?? 0,
            cropH: placement.crop?.height.toInt() ?? 0,
            placeX: place?.$1,
            placeY: place?.$2);
        if (frames == null) return status;
        try {
          if (!mounted) return ImportStatus.failed; // engine may be gone; skip the apply
          return engine.applyImport(frames, asLayer: asLayer, startFrame: engine.activeFrame);
        } finally {
          frames.dispose();
        }
      }, cancelable: true);
      if (!mounted) return;
      await _finishImport(status, res.files.single.name);
    } finally {
      preview.dispose();
    }
  }

  Future<void> _finishImport(ImportStatus status, String fileName) async {
    switch (status) {
      case ImportStatus.ok:
        // The sticky import bit (artwork-provenance 0001 §1): once set, it survives the work's
        // whole history — the next autosave persists it into the file's META chunk.
        _provenance.markImported(fileName.split('.').last.toLowerCase());
        // A successful import is a non-DSL document mutation: close the Journal chapter and
        // anchor the next one on the post-import content (ADR 0003). [replay]
        final cut = _journalCutAndBaseline('import');
        _refreshState();
        _redraw();
        _toast(appL10n.importedFrames(fileName, engine.frameCount));
        await cut;
        if (!mounted) return;
      case ImportStatus.refused:
        _toast(appL10n.importRefused);
      case ImportStatus.canceled:
        break; // the user knows
      case ImportStatus.tooLarge:
        _toast(appL10n.importTooLarge);
      case ImportStatus.failed:
        _toast(appL10n.importFailed);
    }
    setState(() {});
  }

  // Run `work` (a decode + import) under a modal, non-dismissible "Importing…" spinner. Mirrors
  // the share flow's progress-dialog idiom (image_share.dart): `dialogOpen` guards the closing
  // pop against the dialog having gone away with the whole route.
  // [cancelable] offers Cancel, for work that is all [Engine.prepareImport]: a long animation can take
  // minutes. The sign stays until the work has really stopped.
  Future<T> _runWithImportSpinner<T>(Future<T> Function() work, {bool cancelable = false, String? label}) async {
    var dialogOpen = true;
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(child: Text(label ?? ctx.l10n.importing)),
          ]),
          actions: [
            if (cancelable) TextButton(onPressed: Engine.cancelImport, child: Text(ctx.l10n.commonCancel)),
          ],
        ),
      ),
    ).whenComplete(() => dialogOpen = false));
    try {
      return await work();
    } finally {
      if (dialogOpen && mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  // Post to Makapix Club: export the document as a LOSSLESS WebP (static for one frame, animated
  // WebP for many) — the recommended Club format — and open the publish flow (lib/club). The engine
  // stays here; lib/club gets only bytes.
  Future<void> _postToClub() async {
    if (!_engineReady) return;
    // The artwork is the animation: hidden frames are left out of it, and of its frame count
    // and loop duration (ADR 0082). The layers file keeps them.
    final w = engine.width, h = engine.height, fc = engine.shownFrameCount;
    final hiddenCount = engine.frameCount - fc;
    // [G-40] Every part of the draft is read from ONE document state. The pieces that used to be
    // gathered AFTER the encode's await are snapshotted here, before it, and the encode itself
    // now runs behind the same modal progress dialog the other exports use — so the document
    // cannot change underneath the assembly by any route.
    //
    // Total loop duration from the document's per-frame durations, under the same
    // clamp rules feeds play by — lets the artist verify a series shares one loop.
    int? totalDurationMs;
    if (fc > 1) {
      try {
        final st = json.decode(engine.stateJson()) as Map<String, dynamic>;
        final frames = st['frame_detail'] as List?;
        if (frames != null && frames.isNotEmpty) {
          totalDurationMs = AnimationTimeline.computeTotalDurationMs(frames
              .where((f) => f['hidden'] != true)
              .map((f) => (((f['duration_us'] as num?) ?? 100000).toInt()) ~/ 1000));
        }
      } catch (_) {/* metadata only — never blocks posting */}
    }
    // The layers file offered by the "Share the layers (.mkpx)" checkbox, taken at the same
    // instant as everything else.
    // A build with Live layers writes `.mkpx` v11, which the Club and every released client
    // refuse (ADR 0065): until the launch it offers no layers file at all.
    final mkpxBytes = liveLayersOn ? null : engine.saveCompactWithMeta(_provenance.toMeta());
    // Encode off the UI thread so a multi-frame WebP doesn't jank/ANR [audit F-12], behind the
    // progress modal so no edit can land mid-assembly.
    final (bytes, canceled, _) =
        await _encodeWithProgress('webp', title: appL10n.exportRendering('WebP')); // l10n-ignore: format name
    if (!mounted || canceled) return;
    if (bytes.isEmpty) {
      _toast(appL10n.exportFailed);
      return;
    }
    final draft = PublishDraft(
      bytes: bytes,
      format: 'webp',
      filename: 'art.webp',
      width: w,
      height: h,
      frameCount: fc,
      source: _clubSource,
      provenance: _provenance,
      // Snapshotted above with the rest of the draft [G-40]; the publish page decides whether
      // it is actually sent.
      mkpxBytes: mkpxBytes,
      totalDurationMs: totalDurationMs,
      hiddenFrameCount: hiddenCount,
    );
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => PublishPage(draft: draft)));
  }

  // True when the document is pristine: a single frame with a single layer that has never been
  // painted (no allocated tiles). A layer whose pixels were all erased still has tiles, so that
  // counts as non-blank — conservative on purpose.
  bool _isBlankDocument() {
    try {
      final st = json.decode(engine.stateJson()) as Map<String, dynamic>;
      final frames = st['frame_detail'] as List? ?? const [];
      if (frames.length != 1) return false;
      final layers = (frames[0] as Map)['layers'] as List? ?? const [];
      if (layers.length != 1) return false;
      return ((layers[0] as Map)['present_tiles'] as num? ?? 1) == 0;
    } catch (_) {
      return false;
    }
  }

  // club → editor: load a downloaded Club artwork as a NEW library drawing and record its
  // provenance so publishing can offer Replace / remix. A non-blank canvas first asks
  // keep/discard/cancel for the current drawing (_releaseOutgoingDrawingInteractive); a blank
  // one is replaced silently.
  Future<void> _consumeClubEdit(ClubEditRequest req) async {
    ref.read(pendingClubEditProvider.notifier).state = null; // clear so it doesn't re-fire
    if (!_engineReady) return;
    if (!await _releaseOutgoingDrawingInteractive(req.sourceTitle)) return;
    var ok = true;
    LoadStatus? mkpxStatus;
    if (req.isMkpx) {
      // A layers (.mkpx) file: load as a full document — layers, frames,
      // palettes intact. The engine auto-detects plain vs compact profile.
      mkpxStatus = _loadIntoEngine(req.bytes);
      if (mkpxStatus == LoadStatus.okWithWarnings) {
        debugPrint('club edit: "${req.sourceTitle}" loaded with a content-hash warning');
      }
      ok = mkpxStatus.loaded;
    } else {
      // Downloaded render (often a many-frame GIF): decode off the UI isolate under the same
      // modal spinner as file import [audit #3], then stretch into the fresh document.
      _send('NewDocument(${req.width},${req.height})');
      ok = await _runWithImportSpinner(() async {
        // Club artworks are server-capped at 256×256, so a tooLarge decode can't legitimately
        // happen here — the generic failure toast below covers it.
        final (frames, _) = await Engine.prepareImport(req.bytes, canvasW: req.width, canvasH: req.height, mode: 1);
        if (frames == null) return false;
        try {
          if (!mounted) return false;
          return engine.applyImport(frames, asLayer: false) == ImportStatus.ok;
        } finally {
          frames.dispose();
        }
      });
      if (!mounted) return;
    }
    _resendEngineTool();
    // Remix seeding counts as import, and the seeding post is the work's first (base) Parent
    // (artwork-provenance 0001 §2 + 0002 §1). Deliberately NOT inherited from the downloaded
    // file's own META: the remix's parent is the post itself; grandparents live in the server's
    // lineage graph. On a failed load the engine holds unrelated content — claim nothing.
    _provenance = ok ? (DocProvenance.fresh()..addParent(req.sourceSqid)) : DocProvenance.unknown();
    await _createFreshDrawing(title: req.sourceTitle, contentFromBytes: true, reason: 'club');
    if (!mounted) return;
    if (!ok) {
      // A layers file from a newer app is the one cause the user can actually fix — name it.
      _toast(mkpxStatus == LoadStatus.unsupportedVersion
          ? appL10n.loadNewerVersion
          : appL10n.clubLoadFailed);
    }
    setState(() {
      _clubSource = ClubEditSource(
        postId: req.sourcePostId,
        sqid: req.sourceSqid,
        title: req.sourceTitle,
        ownerHandle: req.sourceOwnerHandle,
        isOwner: req.isOwner,
        hasMkpx: req.sourceHasMkpx,
        listedAt: req.sourceListedAt,
      );
    });
    _refreshState();
    _redraw();
  }

  // Save already-encoded export bytes to a user-chosen file. Mirrors _save(): `bytes` must go to
  // the picker because on Android/iOS the picker writes the file itself (and returns a content URI
  // that File() can't write to) — calling saveFile WITHOUT bytes throws on Android before any UI
  // shows, which is why the export buttons silently did nothing there. On desktop saveFile only
  // returns a path, so the write happens here. Encoding therefore runs BEFORE the dialog opens.
  Future<void> _saveExport(Uint8List bytes, {required String fileName, required String ext, required String done}) async {
    try {
      final path = await FilePicker.saveFile(
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [ext],
        bytes: bytes,
      );
      if (path == null) return; // the user canceled
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      // A long notice (the GIF flatten heads-up) gets more read time than the plain size toast.
      if (mounted) _toast(done, duration: Duration(seconds: done.length > 60 ? 4 : 2));
    } catch (e) {
      if (mounted) _toast(appL10n.fileSaveFailed('$e'));
    }
  }

  // export-dialog: every PNG/GIF/WebP export and every Share starts here (not .mkpx) — pick an
  // integer upscale factor for the output (nearest-neighbor, so pixel edges stay crisp) and,
  // when `formats` are offered (Share of an animation: GIF vs lossless WebP), the file format.
  // Returns (scale, format) — format is '' when no choice was offered — or null on Cancel. When
  // the chosen size is very large (see _kExportWarnPixels), the first press of Export/Share only
  // raises a red alert and relabels the button "… anyway" — the explicit re-confirmation for
  // exports that can take minutes and a lot of memory.
  Future<(int, String)?> _exportScaleDialog({
    required int frames,
    bool share = false,
    List<String> formats = const [],
    String initialFormat = '',
  }) =>
      showExportScaleDialog(
        context: context,
        width: engine.width,
        height: engine.height,
        frames: frames,
        share: share,
        formats: formats,
        initialFormat: initialFormat,
      );

  // Encode the document to `format` off the UI thread behind a modal progress dialog. The dialog
  // polls the engine library's process-wide export progress (one step per frame composited + one
  // per frame encoded — a 1,024-frame × 128-layer document can take minutes) and offers Cancel,
  // which asks the encoder to stop at the next frame boundary. Returns (bytes, canceled,
  // flattened): bytes is empty on failure or cancellation; flattened is true only for a GIF
  // whose semi-transparent pixels were thresholded to 1-bit alpha.
  Future<(Uint8List, bool, bool)> _encodeWithProgress(String format,
          {required String title, int frame = 0, int layer = 0, int scale = 1}) =>
      encodeWithProgress(
        context: context,
        title: title,
        encode: () => Engine.encodeInBackground(engine.save(), // [F-12]
            format: format, frame: frame, layer: layer, scale: scale),
      );

  // A single-frame export — the active composited frame, or (layerOnly) the ACTIVE layer of it
  // alone (straight alpha, canvas-sized) — as PNG or lossless static WebP; the dialog's format
  // row chooses and the choice is remembered across sessions. Instant at 1× (no dialog flash),
  // behind the progress dialog when upscaled (a 32× frame can take seconds).
  Future<void> _exportStill({required bool layerOnly}) async {
    final frame = engine.activeFrame;
    final layer = layerOnly ? _activeLayerIndex() : 0;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final remembered = prefs.getString(_kExportStillFormatPref) ?? 'PNG'; // l10n-ignore: format name
    if (!mounted) return;
    final choice = await _exportScaleDialog(
      frames: 1,
      formats: const ['PNG', 'WebP'], // l10n-ignore: format names
      initialFormat: remembered,
    );
    if (choice == null) return;
    final (scale, chosen) = choice;
    await prefs.setString(_kExportStillFormatPref, chosen);
    final webp = chosen == 'WebP';
    final format = layerOnly ? (webp ? 'layer-webp' : 'layer-png') : (webp ? 'frame-webp' : 'png');
    final ext = webp ? 'webp' : 'png';
    final baseName = layerOnly ? 'frame_${frame + 1}_layer_${layer + 1}' : 'frame_${frame + 1}'; // l10n-ignore: file name
    final l10n = appL10n;
    final Uint8List bytes;
    if (scale == 1) {
      final (b, _) = await Engine.encodeInBackground(engine.save(), format: format, frame: frame, layer: layer); // [F-12]
      bytes = b;
    } else {
      final (b, canceled, _) =
          await _encodeWithProgress(format,
              frame: frame, layer: layer, scale: scale, title: l10n.exportRendering(chosen));
      if (canceled) {
        _toast(l10n.exportCanceled);
        return;
      }
      bytes = b;
    }
    if (bytes.isEmpty) {
      _toast(l10n.exportFailed);
      return;
    }
    final kib = bytes.length ~/ 1024;
    await _saveExport(bytes,
        fileName: scale > 1 ? '${baseName}_${scale}x.$ext' : '$baseName.$ext',
        ext: ext,
        done: layerOnly ? l10n.exportedLayer(layer + 1, kib) : l10n.exportedFormat(chosen, kib));
  }

  Future<void> _exportFrame() => _exportStill(layerOnly: false);
  Future<void> _exportLayer() => _exportStill(layerOnly: true);

  Future<void> _exportGif() async {
    final fc = engine.shownFrameCount; // hidden frames are left out (ADR 0082)
    final choice = await _exportScaleDialog(frames: fc);
    if (choice == null) return;
    final (scale, _) = choice;
    final l10n = appL10n;
    final (bytes, canceled, flattened) =
        await _encodeWithProgress('gif', scale: scale, title: l10n.exportRendering('GIF')); // l10n-ignore: format name
    if (canceled) {
      _toast(l10n.exportCanceled);
      return;
    }
    if (bytes.isEmpty) {
      _toast(l10n.exportFailed);
      return;
    }
    // GIF holds 1-bit transparency; when the encode actually flattened semi-transparent pixels,
    // the artist is told the look changed (docs/animator/01-features-landscape.md decision).
    await _saveExport(bytes,
        fileName: scale > 1 ? 'animation_${scale}x.gif' : 'animation.gif', // l10n-ignore: file name
        ext: 'gif',
        done: [
          l10n.exportedAnimation('GIF', fc, bytes.length ~/ 1024), // l10n-ignore: format name
          if (flattened) l10n.exportedFlattenedNote,
        ].join(' '));
  }

  // Lossless animated WebP (static WebP for a single-frame document) — same engine export the
  // Club publish flow uses (that path stays at 1×), saved to a user-chosen file instead.
  Future<void> _exportWebp() async {
    final fc = engine.shownFrameCount; // hidden frames are left out (ADR 0082)
    final choice = await _exportScaleDialog(frames: fc);
    if (choice == null) return;
    final (scale, _) = choice;
    final l10n = appL10n;
    final (bytes, canceled, _) =
        await _encodeWithProgress('webp', scale: scale, title: l10n.exportRendering('WebP')); // l10n-ignore: format name
    if (canceled) {
      _toast(l10n.exportCanceled);
      return;
    }
    if (bytes.isEmpty) {
      _toast(l10n.exportFailed);
      return;
    }
    await _saveExport(bytes,
        fileName: scale > 1 ? 'animation_${scale}x.webp' : 'animation.webp', // l10n-ignore: file name
        ext: 'webp',
        done: l10n.exportedAnimation('WebP', fc, bytes.length ~/ 1024)); // l10n-ignore: format name
  }

  // Share the artwork with other apps via the system share sheet: animations as GIF (the format
  // chat/social apps handle best) or lossless WebP (needed when a frame exceeds GIF's 256
  // colors — the choice is remembered across sessions); stills always as PNG — deliberately
  // NEVER WebP, for receiver compatibility (the file EXPORTS offer WebP stills instead). The
  // bytes go to a temp file in the app's cache dir (no storage permission needed; share_plus
  // serves it to the receiver through its FileProvider).
  Future<void> _share() async {
    final fc = engine.shownFrameCount; // hidden frames are left out (ADR 0082)
    final animated = fc > 1;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final remembered = prefs.getString(_kShareFormatPref) ?? 'GIF'; // l10n-ignore: format name
    if (!mounted) return;
    final l10n = context.l10n;
    final choice = await _exportScaleDialog(
      frames: fc,
      share: true,
      formats: animated ? const ['GIF', 'WebP'] : const [], // l10n-ignore: format names
      initialFormat: remembered,
    );
    if (choice == null) return;
    final (scale, chosen) = choice;
    final (format, ext, mime) = !animated
        ? ('png', 'png', 'image/png')
        : chosen == 'WebP'
            ? ('webp', 'webp', 'image/webp')
            : ('gif', 'gif', 'image/gif');
    if (animated) await prefs.setString(_kShareFormatPref, chosen);

    final Uint8List bytes;
    var flattened = false;
    if (!animated && scale == 1) {
      final (b, _) = await Engine.encodeInBackground(engine.save(), format: 'png', frame: engine.activeFrame); // [F-12]
      bytes = b;
    } else {
      final (b, canceled, f) = await _encodeWithProgress(format,
          frame: engine.activeFrame,
          scale: scale,
          title: l10n.exportRendering(animated ? chosen : 'PNG')); // l10n-ignore: format name
      if (canceled) {
        _toast(l10n.shareCanceled);
        return;
      }
      bytes = b;
      flattened = f;
    }
    if (bytes.isEmpty) {
      _toast(l10n.shareFailedShort);
      return;
    }
    if (flattened) {
      // GIF holds 1-bit transparency; tell the artist the look changed before the sheet opens.
      _toast(l10n.gifFlattenedNotice, duration: const Duration(seconds: 4));
    }

    try {
      await shareImageBytes(bytes: bytes, filenameBase: _drawingTitle, ext: ext, mime: mime);
    } catch (e) {
      if (mounted) _toast(l10n.shareFailed('$e'));
    }
  }

  // W/H ride the row-1 idiom (2026-09-01): a 6×-geared slider for per-pixel control, and the
  // number beside it is a tappable label opening the numeric-entry dialog (clamped to 1 and
  // [Engine.maxDim]). The slider itself spans 1–512 until a side is larger ([_sizeSliderMax]).
  // The geared slider accumulates fractions, so every read rounds — the label, the Club check,
  // and the committed size agree (toInt() would truncate 63.7 to 63 under a "64" label).
  /// ☰ → Canvas → Crop canvas… (ADR 0027, 2026-09-06): the import flow's crop editor, opened over
  /// the document's own composited frames. Opens on the selection's bounds when there is one,
  /// else the whole canvas; "Trim to content" targets the engine's content bounds; OK issues one
  /// `CropCanvas(x, y, w, h)` verb (one undo step, journaled like any other canvas op).
  Future<void> _cropCanvasPage() async {
    _cancelTransformDrafts(); // a pending draft cannot survive the geometry change [fuzz FZ-7]
    final w = engine.width, h = engine.height;
    final n = engine.frameCount;
    // `frame_detail` is the per-frame list (`frames` is the count) — the frame sheet reads the same.
    final frames = (_state['frame_detail'] as List?) ?? const [];
    // The preview plays the animation, so hidden frames are left out of it (ADR 0082). The crop
    // itself applies to every frame.
    final hiddenFrames = hiddenFlags(frames);
    final shown = [
      for (var i = 0; i < n; i++)
        if (!(i < hiddenFrames.length && hiddenFrames[i])) i,
    ];
    final durationsUs = [
      for (final i in shown)
        i < frames.length ? (((frames[i] as Map)['duration_us'] as num?) ?? 100000).toInt() : 100000,
    ];
    final sel = engine.selectionBounds();
    final content = engine.contentBounds();
    Rect? rect(({int x, int y, int w, int h})? b) =>
        b == null ? null : Rect.fromLTWH(b.x.toDouble(), b.y.toDouble(), b.w.toDouble(), b.h.toDouble());
    // Each frame's composite is copied out of the engine's reused scratch buffer before _decode
    // premultiplies it in place (the Place step does the same).
    final preview = CanvasPreview(
      srcW: w,
      srcH: h,
      totalFrames: shown.length,
      durationsUs: durationsUs,
      composite: (f) => _decode(Uint8List.fromList(engine.compositeFrame(shown[f])), w, h),
    );
    unawaited(preview.load());
    try {
      final r = await Navigator.of(context).push<CropChoice>(MaterialPageRoute(
        builder: (_) => CropPage(
          mode: CropPageMode.canvas,
          preview: preview,
          srcW: w,
          srcH: h,
          canvasW: w,
          canvasH: h,
          initialRect: rect(sel),
          contentBounds: rect(content),
          // Always a widget, always one line: the panel height must not depend on the rect.
          sizeNote: (cw, ch) => _ClubSizeStatus(cw, ch),
        ),
      ));
      if (r == null || !mounted) return;
      final c = r.rect;
      _act('CropCanvas(${c.left.round()}, ${c.top.round()}, ${c.width.round()}, ${c.height.round()})');
    } finally {
      preview.dispose();
    }
  }

  // The hard memory budget, for what the size dialogs say about room.
  int get _memHardBudget => ((_state['mem_hard_budget'] as num?) ?? 320 * 1024 * 1024).toInt();

  // Where the size sliders end: a slider over all 4096 would step several pixels at a time, and
  // most canvases are small. Typing reaches every size, and a side past 512 opens the full range.
  double _sizeSliderMax(double w, double h) => w > 512 || h > 512 ? Engine.maxDim.toDouble() : 512;

  Future<void> _resizeCanvasDialog() async {
    _cancelTransformDrafts(); // a pending draft cannot survive the geometry change [fuzz FZ-7]
    double w = engine.width.toDouble();
    double h = engine.height.toDouble();
    var sliderMax = _sizeSliderMax(w, h); // only ever grows: a range that shrank under the thumb would jump
    int ax = 1, ay = 1; // anchor cell: 0 = left/top, 1 = center, 2 = right/bottom
    Widget dim(StateSetter setS, String short, String name, double value, ValueChanged<double> set) => Row(children: [
          SizedBox(width: 20, child: Text(short)),
          Expanded(
              child: GearedSlider(
                  value: value, min: Engine.minDim.toDouble(), max: sliderMax, onChanged: (v) => setS(() => set(v)))),
          InkWell(
            onTap: () => _editSliderValue(name, value, Engine.minDim.toDouble(), Engine.maxDim.toDouble(),
                (v) => setS(() => set(v.roundToDouble())),
                integer: true),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              width: 40,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${value.round()}',
                    style: const TextStyle(decoration: TextDecoration.underline, decorationColor: Colors.white38)),
              ),
            ),
          ),
        ]);
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          sliderMax = math.max(sliderMax, _sizeSliderMax(w, h));
          final allowed = Engine.canvasAllowed(w.round(), h.round());
          return AlertDialog(
          title: Text(ctx.l10n.resizeCanvasTitle),
          // Scrolls: with the Club-size warning showing it is taller than a small phone.
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            dim(setS, ctx.l10n.canvasWidthLetter, ctx.l10n.canvasWidth, w, (v) => w = v),
            dim(setS, ctx.l10n.canvasHeightLetter, ctx.l10n.canvasHeight, h, (v) => h = v),
            // 3×3 anchor grid: which edge/corner the existing content stays pinned to.
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              // No indent before the grid: on a 320 px phone the caption beside it has 58 px
              // with one, and a single long word of a translation no longer fits a line.
              child: Row(children: [
                Column(mainAxisSize: MainAxisSize.min, children: [
                  for (var y = 0; y < 3; y++)
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      for (var x = 0; x < 3; x++)
                        InkWell(
                          onTap: () => setS(() {
                            ax = x;
                            ay = y;
                          }),
                          child: Container(
                            width: 32,
                            height: 32,
                            margin: const EdgeInsets.all(1),
                            decoration: BoxDecoration(
                              color: (ax == x && ay == y) ? const Color(0xFF4080C0) : const Color(0xFF26292E),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Icon(_anchorIcons[y][x], size: 16, color: (ax == x && ay == y) ? Colors.white : Colors.white54),
                          ),
                        ),
                    ]),
                ]),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(_anchorCaption(ctx.l10n, ax, ay),
                        style: const TextStyle(fontSize: 12, color: Colors.white70))),
              ]),
            ),
            Wrap(spacing: 6, children: [for (final p in [16, 32, 64, 128, 256, 512]) ActionChip(label: Text('$p²'), onPressed: () => setS(() { w = p.toDouble(); h = p.toDouble(); }))]),
            _CanvasSizeNote(w.round(), h.round(), memBudget: _memHardBudget),
            if (allowed && !ClubSizeRules.accepted(w.round(), h.round())) ...[
              const SizedBox(height: 10),
              _ClubSizeAlert(w.round(), h.round()),
            ],
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
            FilledButton(onPressed: !allowed ? null : () { _act('ResizeCanvas(${w.round()}, ${h.round()}, ${_anchorNames[ay][ax]})'); Navigator.pop(ctx); }, child: Text(ctx.l10n.resizeAction)),
          ],
          );
        },
      ),
    );
  }

  /// ☰ → Canvas → Scale image… (ADR 0052): resample the whole artwork (every frame and layer)
  /// to a new size. Resize canvas changes the canvas around the pixels; this scales the pixels.
  /// One `ScaleImage(w, h, clean)` verb, one undo step.
  Future<void> _scaleImageDialog() async {
    _cancelTransformDrafts(); // a pending draft cannot survive the geometry change [fuzz FZ-7]
    final srcW = engine.width, srcH = engine.height;
    const lo = Engine.minDim, hi = Engine.maxDim;
    double w = srcW.toDouble(), h = srcH.toDouble();
    var sliderMax = _sizeSliderMax(w, h); // only ever grows, as in the Resize dialog
    bool lock = true, clean = false;
    // Under the lock the side the artist moved keeps its own value (the geared slider feeds
    // fractions) unless the partner hit a limit and pulled it back.
    void setW(double v) {
      w = v;
      if (!lock) return;
      final r = scaleLockedFromWidth(v.round(), srcW, srcH, min: lo, max: hi);
      h = r.h.toDouble();
      if (r.w != v.round()) w = r.w.toDouble();
    }

    void setH(double v) {
      h = v;
      if (!lock) return;
      final r = scaleLockedFromHeight(v.round(), srcW, srcH, min: lo, max: hi);
      w = r.w.toDouble();
      if (r.h != v.round()) h = r.h.toDouble();
    }

    Widget dim(StateSetter setS, String short, String name, double value, ValueChanged<double> set) => Row(children: [
          SizedBox(width: 20, child: Text(short)),
          Expanded(
              child: GearedSlider(
                  value: value, min: lo.toDouble(), max: sliderMax, onChanged: (v) => setS(() => set(v)))),
          InkWell(
            onTap: () => _editSliderValue(name, value, lo.toDouble(), hi.toDouble(),
                (v) => setS(() => set(v.roundToDouble())),
                integer: true),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              width: 40,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${value.round()}',
                    style: const TextStyle(decoration: TextDecoration.underline, decorationColor: Colors.white38)),
              ),
            ),
          ),
        ]);
    // Exact multiples of the current size. A preset that is not a whole number of pixels or
    // leaves the canvas limits is shown disabled rather than hidden, so the row never reflows.
    const presets = [('½×', 1, 2), ('2×', 2, 1), ('3×', 3, 1), ('4×', 4, 1)]; // l10n-ignore: factors
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final nw = w.round(), nh = h.round();
          final changed = nw != srcW || nh != srcH;
          final allowed = Engine.canvasAllowed(nw, nh);
          sliderMax = math.max(sliderMax, _sizeSliderMax(w, h));
          // cleanEdge is a reconstruction sampler, not a minifier: the engine ignores it when
          // either side shrinks, so the switch is disabled then.
          final canClean = changed && nw >= srcW && nh >= srcH;
          return AlertDialog(
            title: Text(ctx.l10n.scaleImageTitle),
            // Scrolls: with the Club-size warning showing it is taller than a small phone.
            content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              dim(setS, ctx.l10n.canvasWidthLetter, ctx.l10n.canvasWidth, w, setW),
              dim(setS, ctx.l10n.canvasHeightLetter, ctx.l10n.canvasHeight, h, setH),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(ctx.l10n.scaleKeepAspect),
                value: lock,
                onChanged: (v) => setS(() {
                  lock = v;
                  if (v) setW(w); // re-snap the height to the width
                }),
              ),
              Wrap(spacing: 6, children: [
                for (final (label, num, den) in presets)
                  ActionChip(
                    label: Text(label),
                    onPressed: switch (scalePreset(srcW, srcH, num, den, min: lo, max: hi, maxArea: Engine.maxArea)) {
                      null => null,
                      final s => () => setS(() {
                            w = s.w.toDouble();
                            h = s.h.toDouble();
                          }),
                    },
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('$srcW × $srcH → $nw × $nh', // l10n-ignore: numbers
                    style: const TextStyle(fontSize: 13, color: Colors.white70)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('cleanEdge'), // l10n-ignore: the algorithm's name
                subtitle: Text(ctx.l10n.scaleCleanEdgeHint),
                value: clean && canClean,
                onChanged: canClean ? (v) => setS(() => clean = v) : null,
              ),
              _CanvasSizeNote(nw, nh, memBudget: _memHardBudget, locked: lock ? (srcW, srcH) : null),
              if (allowed && !ClubSizeRules.accepted(nw, nh)) ...[
                const SizedBox(height: 10),
                _ClubSizeAlert(nw, nh),
              ],
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
              FilledButton(
                onPressed: !changed || !allowed
                    ? null
                    : () {
                        Navigator.pop(ctx);
                        unawaited(_busyThen(() => _act('ScaleImage($nw, $nh, ${clean && canClean})'),
                            layers: (engine.frameCount * math.max(1, nw * nh / (srcW * srcH))).ceil()));
                      },
                child: Text(ctx.l10n.scaleAction),
              ),
            ],
          );
        },
      ),
    );
  }

  /// [frame] defaults to the active one. Passing it explicitly is what lets the frame sheet
  /// edit ANOTHER frame's duration without activating it — the dialog used to switch the active
  /// frame permanently even when it was cancelled [G-36], which ADR 0013 forbids: only the
  /// artist activates.
  Future<void> _editDuration({int? frame}) async {
    final fi = frame ?? engine.activeFrame;
    if (_playing) _pause();
    // The Frame duration page (frames/frame_duration_page.dart) stages every edit and pops the
    // whole roll's new durations; they land as one verb, one undo step.
    final host = _EditorFramesHost(this);
    final before = host.frames;
    final after = await Navigator.of(context).push<List<int>>(MaterialPageRoute(
      builder: (_) => FrameDurationPage(host: host, initialSelection: [fi]),
    ));
    if (after == null || !mounted) return;
    final dsl = frameDurationsDsl(before, after);
    if (dsl != null) _act(dsl);
  }

  void _toast(String m, {Duration duration = const Duration(seconds: 2)}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), duration: duration));
  }

  // The one way any editable color reaches the picker. The page is the primary-to-target
  // contract (see ColorPickerPage): it always gets the primary, the previous primary, and the
  // palette as one-tap sources. [forPrimary] = the page is picking the primary itself, so the
  // Primary source is withheld (it would be a no-op); Prev and the palette stay.
  Future<void> _pickColor({
    required Color initial,
    required ValueChanged<Color> onPick,
    bool forPrimary = false,
  }) async {
    final c = await _pickColorValue(initial, forPrimary: forPrimary);
    if (c != null) onPick(c);
  }

  /// The color picker page as a value: the chosen color, or null when left with Back. Pages that own
  /// their own state (the Patterns page's preview colors) take this as a callback.
  Future<Color?> _pickColorValue(Color initial, {bool forPrimary = false}) {
    return Navigator.of(context).push<Color>(MaterialPageRoute(
      builder: (_) => ColorPickerPage(
        initial: initial,
        primary: forPrimary ? null : _primary,
        previous: _previousPrimary,
        palette: List<Color>.unmodifiable(_palette),
      ),
    ));
  }
}
