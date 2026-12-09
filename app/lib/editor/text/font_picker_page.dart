// The font picker (ADR 0039; docs/text-tool/DESIGN.md "The font picker"): every bundled Font,
// smallest native size first, each row drawn in its own glyphs and showing the artist's current
// text. Recently used Fonts ride on top, and the Fonts that cannot draw the current text sink to
// the bottom, dimmed, closest first, each saying how many characters it lacks; every sample shows
// the Draft's amber Missing-glyph marker where its Font lacks a character. Three chips narrow the
// list by what a Font is MADE FOR, not by what it happens to contain: every CJK Font also carries
// Latin letters, but they are not what one picks it for, so "Latin" lists only the Fonts that are
// not CJK. The page opens on the chip that suits the text and the current Font; "All" lists the two
// families apart, the suited one first. A pinned "Preview size" ticker above the list sets the
// whole-number magnification every sample is drawn at (1x to 6x); a sample wider than its row
// scrolls sideways. The page owns no editor state: it takes plain values and pops the chosen Font's
// id, so a widget test drives it without the engine.
import 'package:flutter/material.dart';

import 'package:makapix_club/l10n/l10n.dart';

import 'pixel_font.dart';
import 'text_draft_painter.dart';
import 'text_layout.dart';

/// The sample a row shows: the first line of the artist's text, or the Font's own name.
String fontSampleText(String text, PixelFontEntry entry) {
  final line = text.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
  if (line.isEmpty) return entry.name;
  final runes = line.runes.toList();
  return runes.length <= 32 ? line : String.fromCharCodes(runes.take(32));
}

/// Whether [cp] belongs to Chinese, Japanese or Korean writing.
bool _isCjkCodePoint(int cp) =>
    (cp >= 0x1100 && cp <= 0x11FF) || // Hangul jamo
    (cp >= 0x2E80 && cp <= 0x9FFF) || // radicals, kana, CJK symbols, unified ideographs
    (cp >= 0xAC00 && cp <= 0xD7AF) || // Hangul syllables
    (cp >= 0xF900 && cp <= 0xFAFF) || // compatibility ideographs
    (cp >= 0xFF00 && cp <= 0xFFEF) || // full-width forms
    (cp >= 0x20000 && cp <= 0x3FFFF); // extension planes

bool _isCyrillicCodePoint(int cp) => cp >= 0x0400 && cp <= 0x052F;

/// The filter a Font is listed under besides "All": 'cjk' for a CJK Font; otherwise 'latin', or
/// also 'cyrillic' when it has those letters. A CJK Font is never a Latin or Cyrillic one here,
/// whatever letters it carries.
bool fontMatchesFilter(PixelFontEntry e, String filter) => switch (filter) {
      'latin' => !e.isCjk, // l10n-ignore: filter id
      'cyrillic' => !e.isCjk && e.scripts.contains('cyrillic'), // l10n-ignore: filter id
      'cjk' => e.isCjk, // l10n-ignore: filter id
      _ => true,
    };

/// The filter the picker opens on. A current Font that can draw the text keeps its own family
/// in view (also a CJK Font deliberately picked for Latin words); otherwise the text decides:
/// any CJK character asks for the CJK Fonts, else Cyrillic letters for the Fonts that have
/// them, else the Latin ones.
String initialFontFilter({required String text, PixelFontEntry? current, required bool currentCanDraw}) {
  var cjk = false, cyrillic = false;
  for (final cp in text.runes) {
    if (_isCjkCodePoint(cp)) cjk = true;
    if (_isCyrillicCodePoint(cp)) cyrillic = true;
  }
  if (current != null && currentCanDraw) {
    if (current.isCjk) return 'cjk'; // l10n-ignore: filter id
    return cyrillic ? 'cyrillic' : 'latin'; // l10n-ignore: filter id
  }
  if (cjk) return 'cjk'; // l10n-ignore: filter id
  return cyrillic ? 'cyrillic' : 'latin'; // l10n-ignore: filter id
}

/// The Preview size: logical pixels per font pixel in a row's sample. Always a whole number,
/// [kFontPreviewScaleMin] to [kFontPreviewScaleMax]; a new install starts at the default.
const int kFontPreviewScaleMin = 1, kFontPreviewScaleMax = 6, kFontPreviewScaleDefault = 2;

class FontPickerPage extends StatefulWidget {
  const FontPickerPage({
    super.key,
    required this.library,
    required this.currentId,
    required this.text,
    required this.recents,
    this.preferredLang,
    this.previewScale = kFontPreviewScaleDefault,
    this.onPreviewScale,
  });

  final PixelFontLibrary library;
  final String? currentId;

  /// The Text Draft's words (may be empty).
  final String text;

  /// Recently used Font ids, most recent first.
  final List<String> recents;

  /// The language form to list first among the CJK entries of one size ('ja', 'zh-Hans', …).
  final String? preferredLang;

  /// The Preview size the page opens at (clamped to the allowed range).
  final int previewScale;

  /// Told every Preview size the artist steps to, so the caller can remember it.
  final ValueChanged<int>? onPreviewScale;

  @override
  State<FontPickerPage> createState() => _FontPickerPageState();
}

class _FontPickerPageState extends State<FontPickerPage> {
  String _filter = 'all'; // l10n-ignore: filter id

  /// The filter the page opened on; under "All" its family is listed first.
  String _suited = 'latin'; // l10n-ignore: filter id
  late int _scale = widget.previewScale.clamp(kFontPreviewScaleMin, kFontPreviewScaleMax);

  void _stepScale(int d) {
    final v = (_scale + d).clamp(kFontPreviewScaleMin, kFontPreviewScaleMax);
    if (v == _scale) return;
    setState(() => _scale = v);
    widget.onPreviewScale?.call(v);
  }
  late final Future<void> _loaded = widget.library.loadAll().then((_) {
    final id = widget.currentId;
    final current = id == null ? null : widget.library.entry(id);
    final font = id == null ? null : widget.library.peek(id);
    _suited = initialFontFilter(
      text: widget.text,
      current: font == null ? null : current,
      currentCanDraw: font != null && font.missingIn(widget.text) == 0,
    );
    _filter = _suited;
  });

  bool _matches(PixelFontEntry e) => fontMatchesFilter(e, _filter);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.fontPickerTitle)),
      body: FutureBuilder<void>(
        future: _loaded,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(l10n.fontPickerLoadFailed)));
          }
          // The ticker is pinned: it stays put while the list scrolls under it.
          return Column(children: [
            _previewSizeBar(context),
            const Divider(height: 1),
            Expanded(child: _buildList(context)),
          ]);
        },
      ),
    );
  }

  Widget _previewSizeBar(BuildContext context) {
    Widget step(String id, IconData icon, int d, bool enabled) => IconButton(
          key: ValueKey('font-preview-$id'),
          onPressed: enabled ? () => _stepScale(d) : null,
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          icon: Icon(icon),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
      child: Row(children: [
        Expanded(
          child: Text(context.l10n.fontPickerPreviewSize,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w600)),
        ),
        step('minus', Icons.remove, -1, _scale > kFontPreviewScaleMin),
        SizedBox(
          width: 28,
          child: Text('${_scale}x', // l10n-ignore: magnification
              key: const ValueKey('font-preview-value'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontFeatures: [FontFeature.tabularFigures()])),
        ),
        step('plus', Icons.add, 1, _scale < kFontPreviewScaleMax),
      ]),
    );
  }

  Widget _buildList(BuildContext context) {
    final l10n = context.l10n;
    final lib = widget.library;
    // The preferred language form leads its size's CJK group; everything else keeps the
    // manifest order (smallest first).
    final entries = [...lib.entries];
    if (widget.preferredLang != null) {
      int rank(PixelFontEntry e) => e.lang == widget.preferredLang ? 0 : 1;
      final indexed = [for (var i = 0; i < entries.length; i++) (i, entries[i])];
      indexed.sort((a, b) {
        final (ai, ae) = a;
        final (bi, be) = b;
        if (ae.isCjk && be.isCjk && ae.px == be.px && rank(ae) != rank(be)) return rank(ae) - rank(be);
        return ai - bi;
      });
      entries
        ..clear()
        ..addAll(indexed.map((p) => p.$2));
    }
    final can = <PixelFontEntry>[], cannot = <PixelFontEntry>[];
    for (final e in entries.where(_matches)) {
      final f = lib.peek(e.id);
      if (f == null) continue;
      (f.missingIn(widget.text) == 0 ? can : cannot).add(e);
    }
    // The closest Fonts first: fewest characters missing, then the list's own order.
    final missing = {for (final e in cannot) e.id: lib.peek(e.id)!.missingDistinctIn(widget.text)};
    final order = {for (final (i, e) in cannot.indexed) e.id: i};
    cannot.sort((a, b) => missing[a.id] != missing[b.id] ? missing[a.id]! - missing[b.id]! : order[a.id]! - order[b.id]!);
    final recents = [
      for (final id in widget.recents)
        if (lib.entry(id) != null && lib.peek(id) != null) lib.entry(id)!,
    ];
    final rows = <Widget>[
      if (recents.isNotEmpty) ...[
        _sectionLabel(l10n.fontPickerRecent),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final e in recents)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  key: ValueKey('font-recent-${e.id}'),
                  label: Text(e.name),
                  onPressed: () => Navigator.of(context).pop(e.id),
                ),
              ),
          ]),
        ),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Wrap(spacing: 8, children: [
          for (final (id, label) in [
            ('all', l10n.optAll),
            ('latin', l10n.fontFilterLatin),
            ('cyrillic', l10n.fontFilterCyrillic),
            ('cjk', l10n.fontFilterCjk),
          ])
            ChoiceChip(
              key: ValueKey('font-filter-$id'),
              label: Text(label),
              selected: _filter == id,
              selectedColor: const Color(0xFF30A050),
              onSelected: (_) => setState(() => _filter = id),
            ),
        ]),
      ),
      if (_filter == 'all') ...[
        // Two families apart, never shuffled by size; the one that suits the text leads.
        for (final cjk in _suited == 'cjk' ? const [true, false] : const [false, true])
          if (can.any((e) => e.isCjk == cjk)) ...[
            _sectionLabel(cjk ? l10n.fontFilterCjk : l10n.fontFilterLatin,
                key: ValueKey(cjk ? 'font-section-cjk' : 'font-section-latin')),
            for (final e in can.where((e) => e.isCjk == cjk)) _row(context, e, dimmed: false),
          ],
      ] else
        for (final e in can) _row(context, e, dimmed: false),
      if (cannot.isNotEmpty) ...[
        _sectionLabel(l10n.fontPickerCannotDraw),
        for (final e in cannot) _row(context, e, dimmed: true, missing: missing[e.id]!),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Text(
          [for (final c in lib.credits.values) c].join('\n'),
          style: const TextStyle(fontSize: 11, color: Colors.white54),
        ),
      ),
    ];
    return ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => rows[i]);
  }

  Widget _sectionLabel(String s, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Text(s, style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w600)),
      );

  Widget _row(BuildContext context, PixelFontEntry e, {required bool dimmed, int missing = 0}) {
    final font = widget.library.peek(e.id)!;
    final layout = layoutText(fontSampleText(widget.text, e), font);
    // Every row is drawn at the same whole-number magnification, so the list shows the fonts'
    // true relative sizes: the one fact a pixel artist is choosing by.
    // A sample wider than the row scrolls sideways; a tap on it still picks the Font.
    final scale = _scale.toDouble();
    final selected = e.id == widget.currentId;
    return Material(
      color: selected ? const Color(0xFF24382A) : Colors.transparent,
      child: InkWell(
        key: ValueKey('font-row-${e.id}'),
        onTap: () => Navigator.of(context).pop(e.id),
        child: Opacity(
          opacity: dimmed ? 0.45 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${e.px} px', // l10n-ignore: unit
                    style: const TextStyle(fontSize: 11, color: Colors.white60, fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.white70)),
                ),
                if (missing > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(context.l10n.fontPickerMissingCount(missing),
                        key: ValueKey('font-missing-${e.id}'),
                        style: const TextStyle(fontSize: 11, color: Color(0xFFFFB300))),
                  ),
                if (selected) const Icon(Icons.check, size: 16, color: Color(0xFF6DAA2C)),
              ]),
              const SizedBox(height: 6),
              SingleChildScrollView(
                key: ValueKey('font-sample-${e.id}'),
                scrollDirection: Axis.horizontal,
                child: CustomPaint(
                  size: TextSamplePainter.sizeFor(layout, scale),
                  painter: TextSamplePainter(layout, scale: scale, color: Colors.white),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
