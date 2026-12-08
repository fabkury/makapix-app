// The full-screen palette page (replaces the old row-2 palette-controls bottom sheet):
// previews every document palette as swatch cards, loads one on tap, and manages them —
// rename / duplicate / export / clear / delete, drag-to-reorder, import, "from artwork
// colors", and a read-only Presets section bundled as assets. Between the two sits My
// palettes, the artist's own library kept with the app (palette_library.dart): a palette of
// the drawing is saved there on request, and a tap on one copies it into the drawing. Any
// library palette or preset can be made the palette new drawings start with. A drawing's
// palette can also be applied to the artwork (Palettize, ADR 0061).
//
// The page talks to the engine only through [PaletteHost], so widget tests can drive it with
// a fake and never need the native binary. Destructive operations (delete, clear) always
// reconfirm: palette edits live OUTSIDE the engine's undo history and cannot be undone.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';
import 'package:flutter/services.dart' show AssetBundle, HapticFeedback, rootBundle;

import '../engine_ffi.dart';
import 'artwork_colors_page.dart';
import 'palette_io.dart';
import 'palette_library.dart';

/// Palettes per document — mirrors the engine's MAX_PALETTES (the .mkpx loader bound). The
/// engine silently no-ops past it, so every add path pre-checks to avoid a NewPalette no-op
/// letting the follow-up AddPaletteColor batch pollute the active palette.
const int kMaxPalettes = 256;

/// Colors per palette — the engine's used-colors scan aborts past this many uniques.
const int kMaxPaletteColors = 256;

/// The bundled preset palettes (GIMP/Lospec .gpl), shown read-only below the document's own.
const List<String> kPresetPaletteAssets = [
  'assets/palettes/pico-8.gpl',
  'assets/palettes/endesga-32.gpl',
  'assets/palettes/resurrect-64.gpl',
  'assets/palettes/nintendo-entertainment-system.gpl',
  'assets/palettes/comfort44s.gpl',
  'assets/palettes/sweetie-16.gpl',
  'assets/palettes/dawnbringer-16.gpl',
  'assets/palettes/dawnbringer-32.gpl',
  'assets/palettes/aap-64.gpl',
  'assets/palettes/apollo.gpl',
  'assets/palettes/lost-century.gpl',
  'assets/palettes/vinik24.gpl',
  'assets/palettes/slso8.gpl',
  'assets/palettes/oil-6.gpl',
  'assets/palettes/nintendo-gameboy-bgb.gpl',
  'assets/palettes/mard-221.gpl',
];

/// Who made each bundled preset, by asset path; shown on the preset's card. The names are
/// the author field of the palette's Lospec record, or, where that is empty, the creator its
/// .gpl description names (sources: requests/13-lospec-palettes/SOURCES.md).
// l10n-ignore-start: names of people and products, the same in every language
const Map<String, String> kPresetPaletteCredits = {
  'assets/palettes/pico-8.gpl': 'Lexaloffle Games',
  'assets/palettes/endesga-32.gpl': 'ENDESGA',
  'assets/palettes/resurrect-64.gpl': 'Kerrie Lake',
  'assets/palettes/nintendo-entertainment-system.gpl': kPresetCreditNesHardware,
  'assets/palettes/comfort44s.gpl': 'AndréM. | Palm',
  'assets/palettes/sweetie-16.gpl': 'GrafxKid',
  'assets/palettes/dawnbringer-16.gpl': 'DawnBringer',
  'assets/palettes/dawnbringer-32.gpl': 'DawnBringer',
  'assets/palettes/aap-64.gpl': 'Adigun A. Polack',
  'assets/palettes/apollo.gpl': 'AdamCYounis',
  'assets/palettes/lost-century.gpl': 'SurrealEmber',
  'assets/palettes/vinik24.gpl': 'Vinik',
  'assets/palettes/slso8.gpl': 'Luis Miguel Maldonado',
  'assets/palettes/oil-6.gpl': 'GrafxKid',
  'assets/palettes/nintendo-gameboy-bgb.gpl': 'bgb emulator',
  // The bead brand. The file's own header names where its screen values come from.
  'assets/palettes/mard-221.gpl': 'MARD',
};
// l10n-ignore-end

Future<List<PaletteInfo>> loadPresetPalettes({AssetBundle? bundle}) async {
  final b = bundle ?? rootBundle;
  final out = <PaletteInfo>[];
  for (final path in kPresetPaletteAssets) {
    try {
      final stem = path.split('/').last.split('.').first;
      final p = parsePaletteFile(await b.loadString(path), fallbackName: stem);
      if (p.colors.isNotEmpty) {
        out.add(PaletteInfo(p.name, p.colors, names: p.names, credit: kPresetPaletteCredits[path]));
      }
    } catch (_) {} // a missing/corrupt asset must not take down the page
  }
  return out;
}

/// What the page needs from the engine — kept minimal so tests can fake it.
abstract class PaletteHost {
  ({List<PaletteInfo> palettes, int active}) readPalettes();

  /// Runs a DSL script; null on success, else the engine's error string.
  String? run(String dsl);

  /// The artwork's used colors in palette (SortPalette) order: `{"colors":["#RRGGBBAA",...]}`
  /// or `{"over_limit":true}` (the engine aborts past 256 uniques); `{}` when the read failed.
  /// A Future because the engine host runs the scan off the UI thread (see
  /// [Engine.usedColorsInBackground]) — the Artwork colors page shows a spinner meanwhile.
  Future<String> extractArtworkColors();

  /// Makes [c] the editor's primary color (the Artwork colors page's "Set as primary color").
  void setPrimary(Color c);

  /// True when the editor has an uncommitted Draft. Opening this page is NOT a context change
  /// under ADR 0011, so the Draft survives — but extraction reads the COMMITTED document, which
  /// is not what the artist is looking at. The page warns rather than silently disagreeing, and
  /// rather than destroying a Draft the artist only meant to glance away from [G-19].
  bool get hasPendingDraft => false;
}

class EnginePaletteHost implements PaletteHost {
  EnginePaletteHost(this.engine, {this.onMutated, this.onDsl, this.pendingDraft, this.onSetPrimary});
  final Engine engine;

  /// The editor's own primary-color setter (state + `SetPrimaryColor` through its `_send`).
  final void Function(Color c)? onSetPrimary;

  /// Supplied by the editor so the page can warn about an uncommitted Draft [G-19].
  final bool Function()? pendingDraft;

  @override
  bool get hasPendingDraft => pendingDraft?.call() ?? false;

  /// Fired after every mutation so the editor's autosave sees the activity (what `_send` does).
  final VoidCallback? onMutated;

  /// The Journal tap: invoked with each DSL script BEFORE it runs (record what was sent),
  /// mirroring `_send`. Palette edits mutate the document off the editor's `_send` seam, so
  /// without this they would be silently missing from replays. [replay]
  final void Function(String dsl)? onDsl;

  @override
  ({List<PaletteInfo> palettes, int active}) readPalettes() {
    try {
      final state = json.decode(engine.stateJson()) as Map<String, dynamic>;
      return (palettes: palettesFromState(state), active: (state['active_palette'] as int?) ?? 0);
    } catch (_) {
      return (palettes: const <PaletteInfo>[], active: 0);
    }
  }

  @override
  String? run(String dsl) {
    onDsl?.call(dsl);
    final err = engine.run(dsl);
    onMutated?.call();
    return err;
  }

  /// A `.mkpx` snapshot of the committed document, scanned in a background isolate — the
  /// session pointer never crosses isolates (the export path's idiom). [audit F-12]
  @override
  Future<String> extractArtworkColors() => Engine.usedColorsInBackground(engine.save());

  @override
  void setPrimary(Color c) => onSetPrimary?.call(c);
}

class PalettePage extends StatefulWidget {
  const PalettePage({super.key, required this.host, this.presetLoader, this.library});
  final PaletteHost host;

  /// Where My palettes and the starting palette are kept; tests pass an in-memory one.
  final PaletteLibraryStore? library;

  /// Overridable so tests can inject presets without asset bundles.
  final Future<List<PaletteInfo>> Function()? presetLoader;

  @override
  State<PalettePage> createState() => _PalettePageState();
}

class _PalettePageState extends State<PalettePage> {
  static const _green = Color(0xFF30A050); // the editor's active-highlight accent
  static const _cardBg = Color(0xFF23272B);

  List<PaletteInfo> _palettes = [];
  int _active = 0;
  late final Future<List<PaletteInfo>> _presets;

  // My palettes and the palette new drawings start with (null = the built-in one). Both load
  // once, asynchronously; the page writes every change straight back to the store.
  late final PaletteLibraryStore _store = widget.library ?? const PrefsPaletteLibraryStore();
  List<PaletteInfo> _library = [];
  PaletteInfo? _start;

  @override
  void initState() {
    super.initState();
    _reload();
    _presets = (widget.presetLoader ?? loadPresetPalettes)();
    _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    final lib = await _store.loadLibrary();
    final start = await _store.loadStart();
    if (!mounted) return;
    setState(() {
      _library = lib;
      _start = start;
    });
  }

  void _reload() {
    final r = widget.host.readPalettes();
    _palettes = r.palettes;
    _active = r.active;
  }

  void _mutate(String dsl) {
    final err = widget.host.run(dsl);
    if (err != null) debugPrint('palette DSL error: $err  <- $dsl');
    setState(_reload);
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  bool _belowCap() {
    if (_palettes.length < kMaxPalettes) return true;
    _toast(context.l10n.paletteLimit(kMaxPalettes));
    return false;
  }

  // ---- dialogs ----

  Future<bool> _confirm(String title, String message, String action) async {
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

  Future<String?> _nameDialog(String title, String initial, String action) async {
    final ctrl = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: ctx.l10n.commonNameLabel),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(action)),
        ],
      ),
    );
    return (name == null || name.trim().isEmpty) ? null : name;
  }

  // ---- per-palette actions ----

  void _paletteActions(int i) {
    final p = _palettes[i];
    showAppSheet<void>(
      context: context,
      // Scrollable: seven tiles exceed the sheet's 9/16-height cap on short screens.
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
            child: Wrap(children: [
          ListTile(
            title: Text(p.shownName, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(ctx.l10n.paletteColorCount(p.colors.length)),
          ),
          ListTile(
            leading: const Icon(Icons.edit),
            title: Text(ctx.l10n.commonRename),
            onTap: () {
              Navigator.pop(ctx);
              _renamePalette(i);
            },
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: Text(ctx.l10n.commonDuplicate),
            onTap: () {
              Navigator.pop(ctx);
              _duplicatePalette(i);
            },
          ),
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: Text(ctx.l10n.paletteExportGpl),
            onTap: () {
              Navigator.pop(ctx);
              _exportPalette(i);
            },
          ),
          ListTile(
            key: const ValueKey('pal-save-to-mine'),
            leading: const Icon(Icons.bookmark_add_outlined),
            title: Text(ctx.l10n.paletteSaveToMine),
            enabled: p.colors.isNotEmpty,
            onTap: () {
              Navigator.pop(ctx);
              _saveToLibrary(i);
            },
          ),
          ListTile(
            key: const ValueKey('pal-apply'),
            leading: const Icon(Icons.format_paint_outlined),
            title: Text(ctx.l10n.paletteApply),
            enabled: p.colors.isNotEmpty,
            onTap: () {
              Navigator.pop(ctx);
              _applyToArtwork(i);
            },
          ),
          ListTile(
            leading: const Icon(Icons.sort),
            title: Text(ctx.l10n.paletteSort),
            enabled: p.colors.length > 1,
            onTap: () {
              Navigator.pop(ctx);
              _sortPalette(i);
            },
          ),
          ListTile(
            leading: const Icon(Icons.format_color_reset),
            title: Text(ctx.l10n.paletteClear),
            enabled: p.colors.isNotEmpty,
            onTap: () {
              Navigator.pop(ctx);
              _clearPalette(i);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete),
            title: Text(ctx.l10n.commonDelete),
            enabled: _palettes.length > 1,
            onTap: () {
              Navigator.pop(ctx);
              _deletePalette(i);
            },
          ),
        ])),
      ),
    );
  }

  Future<void> _renamePalette(int i) async {
    final l10n = context.l10n;
    final name = await _nameDialog(l10n.paletteRenameTitle, _palettes[i].shownName, l10n.commonRename);
    if (name == null || !mounted) return;
    _mutate('RenamePaletteAt($i, ${sanitizePaletteName(name)})');
  }

  void _duplicatePalette(int i) {
    if (i >= _palettes.length || !_belowCap()) return;
    _mutate('DuplicatePalette($i)');
  }

  // Mirrors the editor's _saveExport: the bytes go to the picker because on Android/iOS the
  // picker writes the file itself (and returns a content URI that File() can't write to) —
  // calling saveFile WITHOUT bytes throws on Android before any UI shows, which is why this
  // button silently did nothing on the phone (bug fixed 2026-09-16). Desktop only returns a
  // path, so the write happens here. A failure is reported, never swallowed.
  Future<void> _exportPalette(int i) async {
    final p = _palettes[i];
    final l10n = context.l10n;
    final safe = p.shownName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    final bytes = utf8.encode(encodeGpl(p.shownName, p.colors));
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: l10n.paletteExportGpl,
        fileName: '$safe.gpl',
        type: FileType.custom,
        allowedExtensions: ['gpl'],
        bytes: bytes,
      );
      if (path == null || !mounted) return; // the user canceled
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      if (mounted) _toast(l10n.paletteSaved(p.colors.length));
    } catch (e) {
      if (mounted) _toast(l10n.fileSaveFailed('$e'));
    }
  }

  Future<void> _sortPalette(int i) async {
    final p = _palettes[i];
    if (p.colors.length < 2) return;
    // Reconfirm like Clear/Delete: palette state sits outside undo, and sorting
    // discards any hand-arranged swatch order for good.
    final l10n = context.l10n;
    final ok = await _confirm(l10n.paletteSortTitle(p.shownName), l10n.paletteSortBody, l10n.paletteSort);
    if (!ok) return;
    _mutate('SortPaletteAt($i)');
  }

  Future<void> _clearPalette(int i) async {
    final p = _palettes[i];
    if (p.colors.isEmpty) return;
    final l10n = context.l10n;
    final ok = await _confirm(l10n.paletteClearTitle(p.shownName), l10n.paletteClearBody, l10n.paletteClear);
    if (!ok) return;
    _mutate('ClearPaletteAt($i)');
  }

  Future<void> _deletePalette(int i) async {
    if (_palettes.length <= 1) return;
    final p = _palettes[i];
    final l10n = context.l10n;
    final ok = await _confirm(l10n.paletteDeleteTitle(p.shownName), l10n.paletteDeleteBody, l10n.commonDelete);
    if (!ok) return;
    _mutate('DeletePalette($i)');
  }

  // ---- apply to artwork (Palettize, ADR 0061) ----

  // Snap the artwork's colors to palette [i]: scope and dither are chosen in a dialog, the
  // engine does it in one undo step, and the page pops so the artist sees the result.
  Future<void> _applyToArtwork(int i) async {
    final p = _palettes[i];
    if (p.colors.isEmpty) return;
    var scope = 'layer'; // l10n-ignore: DSL token
    var dither = false;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        return AlertDialog(
          title: Text(ctx.l10n.paletteApplyTitle(p.shownName)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ctx.l10n.paletteApplyBody, style: const TextStyle(fontSize: 13)),
              if (widget.host.hasPendingDraft)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(ctx.l10n.paletteApplyPendingNote, style: const TextStyle(color: Colors.amber, fontSize: 13)),
                ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  // l10n-ignore-start: DSL tokens
                  ButtonSegment(value: 'layer', label: Text(ctx.l10n.optLayer)),
                  ButtonSegment(value: 'frame', label: Text(ctx.l10n.optFrame)),
                  ButtonSegment(value: 'all', label: Text(ctx.l10n.optAllFrames)),
                  // l10n-ignore-end
                ],
                selected: {scope},
                onSelectionChanged: (v) => setS(() => scope = v.first),
                showSelectedIcon: false,
              ),
              SwitchListTile(
                key: const ValueKey('pal-apply-dither'),
                contentPadding: EdgeInsets.zero,
                title: Text(ctx.l10n.optDither),
                subtitle: Text(ctx.l10n.paletteApplyDitherHelp, style: const TextStyle(fontSize: 12)),
                value: dither,
                onChanged: (v) => setS(() => dither = v),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonApply)),
          ],
        );
      }),
    );
    if (go != true || !mounted) return;
    _mutate('Palettize($i,$scope,$dither)');
    if (!mounted) return;
    _toast(context.l10n.paletteApplied(p.shownName));
    Navigator.of(context).pop(); // back to the canvas, where the result (and Undo) is
  }

  // ---- My palettes ----

  Future<void> _saveToLibrary(int i) async {
    final src = _palettes[i];
    if (src.colors.isEmpty) return;
    final l10n = context.l10n;
    // The copy carries the name as shown, so the built-in palette is saved under its
    // translated name rather than the engine's "Default".
    final copy = PaletteInfo(src.shownName, List.of(src.colors), names: List.of(src.names));
    final at = _library.indexWhere((e) => e.name == copy.name);
    final next = List.of(_library);
    if (at >= 0) {
      // The library is outside undo, like every palette operation: replacing reconfirms.
      final ok = await _confirm(l10n.paletteMineReplaceTitle(copy.name), l10n.paletteMineReplaceBody, l10n.optReplace);
      if (!ok) return;
      next[at] = copy;
    } else {
      if (_library.length >= kMaxLibraryPalettes) {
        _toast(l10n.paletteLimit(kMaxLibraryPalettes));
        return;
      }
      next.add(copy);
    }
    await _store.saveLibrary(next);
    if (!mounted) return;
    setState(() => _library = next);
    _toast(l10n.paletteSavedToMine(copy.name));
  }

  // A tap on a library palette copies it into the drawing and returns, as a preset does.
  void _importLibrary(PaletteInfo p) {
    if (p.colors.isEmpty || !_belowCap()) return;
    _mutate(buildImportScript(p.name, p.colors, names: p.names));
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _libraryActions(int k) {
    final p = _library[k];
    showAppSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(ctx.l10n.paletteColorCount(p.colors.length)),
          ),
          _useForNewTile(ctx, p),
          ListTile(
            leading: const Icon(Icons.edit),
            title: Text(ctx.l10n.commonRename),
            onTap: () {
              Navigator.pop(ctx);
              _renameLibrary(k);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete),
            title: Text(ctx.l10n.commonDelete),
            onTap: () {
              Navigator.pop(ctx);
              _deleteLibrary(k);
            },
          ),
        ]),
      ),
    );
  }

  void _presetActions(PaletteInfo p) {
    showAppSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(ctx.l10n.paletteColorCount(p.colors.length)),
          ),
          _useForNewTile(ctx, p),
        ]),
      ),
    );
  }

  Widget _useForNewTile(BuildContext ctx, PaletteInfo p) => ListTile(
        key: const ValueKey('pal-use-for-new'),
        leading: const Icon(Icons.flag_outlined),
        title: Text(ctx.l10n.paletteUseForNew),
        enabled: p.colors.isNotEmpty && !_isStart(p),
        onTap: () {
          Navigator.pop(ctx);
          _setStart(p);
        },
      );

  bool _isStart(PaletteInfo p) => _start != null && samePalette(_start!, p);

  // The starting palette is not destructive (no drawing changes, and one tap sets another),
  // so it takes effect without a reconfirm.
  Future<void> _setStart(PaletteInfo? p) async {
    final l10n = context.l10n;
    await _store.saveStart(p);
    if (!mounted) return;
    setState(() => _start = p);
    _toast(l10n.paletteStartLine(p?.name ?? l10n.paletteBuiltinName));
  }

  Future<void> _renameLibrary(int k) async {
    final l10n = context.l10n;
    final name = await _nameDialog(l10n.paletteRenameTitle, _library[k].name, l10n.commonRename);
    if (name == null || !mounted || k >= _library.length) return;
    final old = _library[k];
    final next = List.of(_library)..[k] = PaletteInfo(sanitizePaletteName(name), old.colors, names: old.names);
    await _store.saveLibrary(next);
    if (mounted) setState(() => _library = next);
  }

  Future<void> _deleteLibrary(int k) async {
    final p = _library[k];
    final l10n = context.l10n;
    final ok = await _confirm(l10n.paletteDeleteTitle(p.name), l10n.paletteMineDeleteBody, l10n.commonDelete);
    if (!ok || k >= _library.length) return;
    final next = List.of(_library)..removeAt(k);
    await _store.saveLibrary(next);
    if (mounted) setState(() => _library = next);
  }

  // ---- add flow ----

  void _addMenu() {
    showAppSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: Text(ctx.l10n.paletteNew),
            onTap: () {
              Navigator.pop(ctx);
              _newPalette();
            },
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: Text(ctx.l10n.paletteDuplicateCurrent),
            onTap: () {
              Navigator.pop(ctx);
              _duplicatePalette(_active);
            },
          ),
          ListTile(
            leading: const Icon(Icons.file_download_outlined),
            title: Text(ctx.l10n.paletteImport),
            onTap: () {
              Navigator.pop(ctx);
              _importFile();
            },
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome),
            title: Text(ctx.l10n.paletteFromArtwork),
            onTap: () {
              Navigator.pop(ctx);
              _fromArtwork();
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _newPalette() async {
    if (!_belowCap()) return;
    final l10n = context.l10n;
    final name = await _nameDialog(l10n.paletteNew, l10n.paletteDefaultName, l10n.commonCreate);
    if (name == null || !mounted) return;
    _mutate('NewPalette(${sanitizePaletteName(name)})');
  }

  Future<void> _importFile() async {
    if (!_belowCap()) return;
    final l10n = context.l10n;
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['gpl', 'json', 'txt']);
    if (res == null || res.files.single.path == null || !mounted) return;
    final text = await File(res.files.single.path!).readAsString();
    if (!mounted) return;
    final p = parsePaletteFile(text, fallbackName: res.files.single.name.split('.').first);
    if (p.colors.isEmpty) {
      _toast(l10n.paletteNoColors);
      return;
    }
    _mutate(buildImportScript(p.name, p.colors, names: p.names));
    _toast(l10n.paletteImported(p.name, p.colors.length));
  }

  // Inspect-before-commit (2026-09-01): the Artwork colors page extracts (spinner), shows the
  // over-cap / empty / failed message or the sorted palette as a swatch grid, and only its Accept
  // creates the palette. It pops the color count on Accept, null on Reject / back. Its color
  // sheet can also add single colors to the active palette, so the list reloads either way.
  Future<void> _fromArtwork() async {
    if (!_belowCap()) return;
    final n = await Navigator.of(context).push<int>(
      MaterialPageRoute(builder: (_) => ArtworkColorsPage(host: widget.host)),
    );
    if (!mounted) return;
    setState(_reload);
    if (n != null) _toast(context.l10n.paletteCreated(context.l10n.artworkColorsTitle, n));
  }

  void _importPreset(PaletteInfo p) {
    if (!_belowCap()) return;
    _mutate(buildImportScript(p.name, p.colors, names: p.names)); // NewPalette activates the import
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  // ---- widgets ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.optPalettes),
        actions: [IconButton(tooltip: context.l10n.paletteAdd, icon: const Icon(Icons.add), onPressed: _addMenu)],
      ),
      body: ReorderableListView(
        padding: const EdgeInsets.all(8),
        buildDefaultDragHandles: false, // long-press opens the actions sheet; drag via the handle
        header: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Text(context.l10n.palettesHint, style: const TextStyle(color: Colors.white54, fontSize: 13)),
        ),
        footer: _presetsFooter(),
        // Handle-started drags skip the framework's long-press haptic, so give pick-up its own
        // cue, mirroring the row-3 tool grid. No release cue by design (Android can drop
        // post-touch haptics), and stock ReorderableListView exposes no mid-drag shift moment.
        onReorderStart: (_) => HapticFeedback.selectionClick(),
        // onReorderItem already delivers the post-removal target index — MovePalette semantics.
        onReorderItem: (o, n) {
          if (n != o) _mutate('MovePalette($o, $n)');
        },
        children: [for (var i = 0; i < _palettes.length; i++) _paletteCard(i, _palettes[i])],
      ),
    );
  }

  Widget _paletteCard(int i, PaletteInfo p) {
    final active = i == _active;
    return Card(
      key: ValueKey('pal-$i'),
      color: _cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: active ? const BorderSide(color: _green, width: 2) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          _mutate('SetActivePalette($i)');
          Navigator.of(context).pop(); // load-and-return
        },
        onLongPress: () => _paletteActions(i),
        onSecondaryTap: () => _paletteActions(i),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (active) const Icon(Icons.check_circle, size: 18, color: _green),
              if (active) const SizedBox(width: 6),
              Expanded(
                child: Text(
                  p.shownName,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.bold, color: active ? _green : null),
                ),
              ),
              Text(context.l10n.paletteColorCount(p.colors.length),
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ReorderableDragStartListener(
                index: i,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                  child: Icon(Icons.drag_handle, size: 20, color: Colors.white38),
                ),
              ),
              IconButton(
                tooltip: context.l10n.paletteActions,
                icon: const Icon(Icons.more_vert, size: 20, color: Colors.white70),
                onPressed: () => _paletteActions(i),
              ),
            ]),
            _swatchGrid(p),
          ]),
        ),
      ),
    );
  }

  Widget _presetCard(PaletteInfo p) =>
      _shelfCard(p, onTap: () => _importPreset(p), onActions: () => _presetActions(p));

  // A palette that is not the drawing's: a preset or one of My palettes. A tap copies it into
  // the drawing; the menu (also a long-press or a right-click) holds what else it can do. It
  // wears a flag when it is the palette new drawings start with.
  Widget _shelfCard(PaletteInfo p, {Key? key, required VoidCallback onTap, required VoidCallback onActions}) {
    final start = _isStart(p);
    return Card(
      key: key,
      color: const Color(0xFF1E2226),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onActions,
        onSecondaryTap: onActions,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 4, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (start)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: context.l10n.paletteStartBadge,
                    child: const Icon(Icons.flag, size: 16, color: _green),
                  ),
                ),
              Expanded(
                child: Text(p.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              Text(context.l10n.paletteColorCount(p.colors.length),
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
              IconButton(
                tooltip: context.l10n.paletteActions,
                icon: const Icon(Icons.more_vert, size: 20, color: Colors.white70),
                onPressed: onActions,
              ),
            ]),
            if (p.credit != null)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: Text(
                  p.credit == kPresetCreditNesHardware
                      ? context.l10n.palettePresetNesHardware
                      : context.l10n.palettePresetBy(p.credit!),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            _swatchGrid(p),
          ]),
        ),
      ),
    );
  }

  // What new drawings start with, said in one line whatever it is: a library palette, a
  // preset, or a palette since deleted (the setting is a copy). Reset returns to the built-in.
  Widget _startRow() {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 0, 0),
      child: Row(children: [
        const Icon(Icons.flag, size: 16, color: Colors.white54),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            l10n.paletteStartLine(_start?.name ?? l10n.paletteBuiltinName),
            key: const ValueKey('pal-start-line'),
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
        if (_start != null)
          TextButton(
            key: const ValueKey('pal-start-reset'),
            onPressed: () => _setStart(null),
            child: Text(l10n.paletteStartReset),
          ),
      ]),
    );
  }

  Widget _librarySection() {
    final l10n = context.l10n;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
        child: Text(l10n.paletteMine, style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
      ),
      if (_library.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Text(l10n.paletteMineEmpty, style: const TextStyle(color: Colors.white38, fontSize: 13)),
        ),
      for (var k = 0; k < _library.length; k++)
        _shelfCard(
          _library[k],
          key: ValueKey('lib-$k'),
          onTap: () => _importLibrary(_library[k]),
          onActions: () => _libraryActions(k),
        ),
    ]);
  }

  Widget _swatchGrid(PaletteInfo p) {
    if (p.colors.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(context.l10n.paletteEmptyTag,
            style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.white38)),
      );
    }
    Widget swatch(int k) => _maybeNamed(
          p.nameOf(k),
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: p.colors[k],
              border: Border.all(color: Colors.white24),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
    Widget block(int from, int to) =>
        Wrap(spacing: 4, runSpacing: 4, children: [for (var k = from; k < to; k++) swatch(k)]);
    return LayoutBuilder(builder: (ctx, cons) {
      final n = p.colors.length;
      final lay = swatchLayout(n, cons.maxWidth);
      if (!lay.scrolls) return block(0, n);
      // Too big for three rows: the preview keeps its height and scrolls sideways instead,
      // one columns × 3 block after another, so the first view reads exactly like a palette
      // that fits. Blocks are built lazily (a palette can hold 256 colors). A tap or long
      // press still reaches the card; only a horizontal drag is claimed here.
      final per = lay.columns * 3;
      final blockW = lay.columns * 28.0 - 4;
      final blocks = (n / per).ceil();
      return SizedBox(
        height: 3 * 24 + 2 * 4,
        child: ScrollConfiguration(
          // Mouse drag scrolls too: the desktop build has no touch to fall back on.
          behavior: ScrollConfiguration.of(ctx).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: blocks,
            itemBuilder: (_, b) => Padding(
              padding: EdgeInsets.only(right: b == blocks - 1 ? 0 : 4),
              child: SizedBox(
                width: blockW,
                child: Align(alignment: Alignment.topLeft, child: block(b * per, math.min(n, (b + 1) * per))),
              ),
            ),
          ),
        ),
      );
    });
  }

  /// Wraps a swatch in a hover-only tooltip when the entry has a display name (manual trigger:
  /// the page's tap/long-press gestures must never be shadowed by a tooltip).
  Widget _maybeNamed(String? name, Widget child) => name == null
      ? child
      : Tooltip(
          message: name,
          waitDuration: const Duration(milliseconds: 500),
          triggerMode: TooltipTriggerMode.manual,
          child: child,
        );

  Widget _presetsFooter() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _startRow(),
      _librarySection(),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 4),
        child: Text(context.l10n.palettePresets,
            style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
      ),
      FutureBuilder<List<PaletteInfo>>(
        future: _presets,
        builder: (ctx, snap) {
          final ps = snap.data ?? const <PaletteInfo>[];
          if (snap.connectionState != ConnectionState.done) return const SizedBox(height: 48);
          if (ps.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(8),
              child: Text(ctx.l10n.paletteNoPresets, style: const TextStyle(color: Colors.white38)),
            );
          }
          return Column(children: [for (final p in ps) _presetCard(p)]);
        },
      ),
      const SizedBox(height: 24),
    ]);
  }
}
