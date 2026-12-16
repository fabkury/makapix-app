// Editor tool catalog: the row-3 tool grid's DSL/icon definitions. Pure data, no engine coupling.
// What the artist reads (names and the help-band tips) is in tool_l10n.dart.
// l10n-ignore-file: the strings here are engine DSL tool names, not display text.
import 'package:flutter/material.dart';

import 'package:makapix_club/l10n/l10n.dart';

import 'makapix_icon.dart';
import 'tool_l10n.dart';

class ToolDef {
  final String dsl;
  final IconData? icon;   // Material glyph (tools without an approved custom icon yet)
  final MpxIcon? custom;  // approved Makapix custom icon (wins over [icon])
  /// Which name the tile wears: the [dsl], except for an alternate face of the same tile
  /// (Repeat on the Redo tile). The names themselves are translated — see tool_l10n.dart.
  final String face;
  const ToolDef(this.dsl, this.icon, {String? face}) : custom = null, face = face ?? dsl;
  const ToolDef.custom(this.dsl, this.custom) : icon = null, face = dsl;

  /// The row-3 tile label: short enough for the 54 px tile in every language.
  String shortLabel(AppLocalizations l) => toolShortLabel(l, face);

  /// The tool's full name, for lists, tooltips, and anywhere with room.
  String name(AppLocalizations l) => toolName(l, face);

  /// The tool's glyph at [size]; custom and Material icons render alike.
  Widget iconWidget({required double size, Color? color}) => custom != null
      ? MakapixIcon(custom!, size: size, color: color)
      : Icon(icon, size: size, color: color);
}

const tools = <ToolDef>[
  ToolDef.custom('Pencil', MpxIcons.pencil),
  ToolDef('Brush', Icons.brush),
  ToolDef.custom('Airbrush', MpxIcons.airbrush),
  ToolDef.custom('Eraser', MpxIcons.eraser),
  ToolDef.custom('Bucket', MpxIcons.fill),
  // Outline (2026-09-04 rider of the Symmetry release): a UI-only action group like the
  // transforms — row-1 holds Side / Corners / Width and an Apply button, the canvas is inert.
  // Stock Material glyph until a generated painter is approved (tools/icons/).
  ToolDef('Outline', Icons.border_outer),
  ToolDef('Gradient', Icons.gradient),
  ToolDef.custom('Line', MpxIcons.line),
  // Curve (ADR 0094): a shell-only tool. The canvas places and bends a Curve Draft; the engine
  // only ever stamps the finished chain of Bezier stretches.
  ToolDef.custom('Curve', MpxIcons.curve),
  ToolDef('Shape', Icons.category_outlined),
  ToolDef('Ruler', Icons.straighten),
  // Text (ADR 0039): a shell-only tool. The canvas places and moves a Text Draft; the words
  // are typed in a docked field, and the engine only ever stamps the mask they become.
  ToolDef('Text', Icons.text_fields),
  // Emoji (ADR 0059): a shell-only tool. A picker of bundled pixel-art emoji; the canvas
  // places and moves an Emoji Draft, and the engine only ever stamps the color sprite.
  ToolDef('Emoji', Icons.emoji_emotions_outlined),
  ToolDef('Dodge', Icons.light_mode),
  ToolDef('Burn', Icons.dark_mode),
  // Blur (ADR 0047): a single-coat brush that softens what is already drawn. Hidden from the
  // grid until the user shows it (kDefaultHiddenTools / kHiddenOnArrivalTools).
  ToolDef('Blur', Icons.blur_on),
  ToolDef.custom('Eyedropper', MpxIcons.pick),
  ToolDef('Move', Icons.open_with),
  ToolDef('CopyPaste', Icons.content_copy),
  // Select Shape concentrates Rectangle/Ellipse/Lasso selection into one tool with a row-1 toggle
  // (like the Shape tool groups Ellipse/Triangle/Rectangle). Rect/Oval draft the selection before
  // committing it; Lasso selects freeform immediately on release (the engine's SelectFree tool).
  ToolDef.custom('SelectShape', MpxIcons.select),
  // Select by color also carries "Select layer pixels": a row-1 button (the former row-3
  // Select Layer tool, folded in 2026-12-08, ADR 0081). The engine keeps its SelectLayer
  // ToolKind for replay; the shell never selects it.
  ToolDef.custom('SelectByColor', MpxIcons.selColor),
  ToolDef('HsvShift', Icons.palette),
  ToolDef('BrightnessContrast', Icons.brightness_6),
  ToolDef('Levels', Icons.tune),
  // Transform actions: UI-only groups (no engine draw tool). Selecting one reveals its
  // action button(s) in row-1; the canvas is inert while one is selected.
  ToolDef.custom('Flip', MpxIcons.flip),
  ToolDef('Rotate', Icons.rotate_90_degrees_cw),
  ToolDef('Resize', Icons.aspect_ratio),
  ToolDef('Invert', Icons.invert_colors),
  // Play: a selectable tool group (like the transform tools above). Selecting it reveals its
  // playback controls in row-1 (play/pause, prev/next frame, go to frame) and leaves the canvas
  // inert. Onion is a tool of the same kind since ADR 0087 (its tile is at the end of the list).
  // (Undo/Redo are NOT here — they are pinned at the left of row-3, see _buildToolBar.)
  ToolDef('PlayPause', Icons.play_arrow),
  // Hand (ADR 0048): a shell-only tool that navigates the view with one finger. A drag pans, a
  // double tap zooms in, row-1 holds the zoom controls; the engine never hears about it.
  // Hidden from the grid until the user shows it (kDefaultHiddenTools / kHiddenOnArrivalTools).
  ToolDef('Hand', Icons.pan_tool),
  // Echo (ADR 0049): a UI-only action group. Row-1 holds a strip of the last eight recorded
  // operations; tapping one re-applies it to the frame or the layer, whichever its switch says.
  // The canvas is inert. Hidden from the grid until the user shows it.
  ToolDef('Echo', Icons.auto_awesome_motion),
  // Mirror (ADR 0054): the one home of mirror drawing. A shell-only tool: row-1 picks the mode
  // (Off, H, V, Both) and the canvas drag moves the axis; the mode then applies to every tool
  // that mirrors. Its tile wears a border in the mode's color while mirroring is on
  // ([kMirrorModeColors]). Hidden from the grid until the user shows it (kDefaultHiddenTools).
  ToolDef('Mirror', Icons.flip),
  // Wrap (ADR 0057): the one home of edge wrap. A shell-only tool with an inert canvas: row-1
  // picks which edges wrap (Off, H, V, Both), and the mode then applies to every tool that
  // writes past an edge. Its tile wears a violet border while Wrap is on ([kWrapOnColor]).
  // Hidden from the grid until the user shows it (kDefaultHiddenTools).
  ToolDef('Wrap', Icons.all_inclusive),
  ToolDef.custom('Onion', MpxIcons.onion),
];

// Undo/Redo are pinned (fixed, non-reorderable) at the left of row-3, so they're kept out of the
// reorderable `tools` list above but still need their icon/label here.
const undoToolDef = ToolDef('Undo', Icons.undo);
const redoToolDef = ToolDef('Redo', Icons.redo);
// The Redo tile's Repeat face (ADR 0017): shown when the redo stack is empty and the engine holds
// a repeatable op. Same dsl ('Redo') so the tile keeps its tap routing; only the face changes.
const repeatToolDef = ToolDef('Redo', Icons.repeat, face: 'Repeat');

/// Row-3 grid shape for [n] tiles. Tiles always flow row-major (left→right, top→bottom).
/// Portrait (`vertical: false`): the grid scrolls horizontally in `bands` rows (2, or 3 in
/// three-band mode) of up to `perBand` tiles each. Landscape (`vertical: true`): the transpose —
/// `perBand` tiles per row (2/3), `bands` rows scrolling vertically. Pure math, unit-tested.
({int bands, int perBand}) toolGridShape({required int n, required bool threeBands, required bool vertical}) {
  final k = threeBands ? 3 : 2;
  if (vertical) return (bands: (n + k - 1) ~/ k, perBand: k);
  return (bands: k, perBand: (n + k - 1) ~/ k);
}

/// The row-3 grid's order in *visible* space: [order] minus the user-hidden tools (ADR 0018) and
/// minus [pinned] (the 3-row toolbar's pinned 3rd-slot tool, which shows beside Undo/Redo instead;
/// pass null in 2-row mode). Both exclusions are display-time only — every tool keeps its slot in
/// the full order, so unhiding / unpinning puts it back exactly where it was.
List<String> visibleToolOrder(List<String> order, Set<String> hidden, {String? pinned}) =>
    order.where((d) => !hidden.contains(d) && d != pinned).toList();

/// Rebuild the full tool order after a reorder done in *visible* space (see [visibleToolOrder]):
/// every tool of [excluded] that was in [previousFull] is reinserted at its former index there,
/// in ascending index order (clamped), so a visible-space drag never churns the hidden slots and
/// removing-then-restoring is an exact round-trip. Tools of [excluded] absent from [previousFull]
/// are ignored; if none is present, [visible] is returned as-is.
List<String> restoreHiddenTools(List<String> visible, List<String> previousFull, Set<String> excluded) {
  final slots = [
    for (var i = 0; i < previousFull.length; i++)
      if (excluded.contains(previousFull[i])) (i, previousFull[i]),
  ];
  if (slots.isEmpty) return visible;
  final out = List<String>.of(visible)..removeWhere(excluded.contains);
  for (final (at, d) in slots) {
    out.insert(at.clamp(0, out.length), d);
  }
  return out;
}

/// The one-tool form of [restoreHiddenTools] (the 3-row toolbar's pinned tool before hidden tools
/// existed); kept as the readable name for that case.
List<String> restoreHiddenTool(List<String> visible, List<String> previousFull, String hidden) =>
    restoreHiddenTools(visible, previousFull, {hidden});

/// The tools hidden from the row-3 grid until the user says otherwise (2026-09-16): the ones a
/// new user is least likely to want in the grid. An install with no saved hidden set — fresh or
/// never having opened Show/hide tools — gets exactly this set; any saved set (even an empty
/// one from "Show all") wins over it. Stored as hidden names, so the default only ever removes.
/// Select by Color and Invert joined 2026-12-01; Mirror 2026-12-02 (ADR 0054: hidden on fresh
/// installs only, so it is NOT in [kHiddenOnArrivalTools]); Wrap 2026-12-03 (ADR 0057, the
/// same rule); Onion 2026-12-06 (the same rule; the N key still toggles onion skinning while
/// the tile is hidden).
const Set<String> kDefaultHiddenTools = {
  'Outline', 'SelectByColor', 'Blur', 'Invert', 'Hand', 'Echo', 'Mirror', 'Wrap',
  'Onion',
};

/// The most frames onion skin ghosts on one side (ADR 0087); the engine's `ONION_MAX`.
const int kOnionMax = 3;

/// The Wrap tile's border color while Wrap is on, whichever mode (ADR 0057, user decision
/// 2026-12-03): violet, clear of selected blue, Onion amber, and the three Mirror colors.
const Color kWrapOnColor = Color(0xFFA070FF);

/// The Mirror tile's border color per mirror mode (ADR 0054, user decision 2026-12-02), in
/// engine order: 0 Off (no border), 1 H green, 2 V orange, 3 Both magenta (the axis lines'
/// color). Blue stays "the selected tool" and amber stays "Onion is on".
const List<Color?> kMirrorModeColors = [null, Color(0xFF3CC264), Color(0xFFFF7A1A), Color(0xFFFF4FD8)];

/// Tools that ship hidden even on an install that already saved its own hidden set (ADR 0047;
/// the Hand joined with ADR 0048, Echo with ADR 0049):
/// "new tools are visible by construction" would otherwise put them in every existing grid.
/// Each is added to the saved set ONCE, the first time the app sees it; after that the user's
/// choice stands, so showing the tool is never undone. Fresh installs get them through
/// [kDefaultHiddenTools], which must contain every name here.
const Set<String> kHiddenOnArrivalTools = {'Blur', 'Hand', 'Echo'};

/// The [kHiddenOnArrivalTools] this install has not been through yet, given the names it
/// already recorded ([arrivedSaved], `null` = none).
Set<String> toolsArrivingHidden(Iterable<String>? arrivedSaved) =>
    kHiddenOnArrivalTools.difference({...?arrivedSaved});

/// Reconcile a persisted hidden-tool set against the [catalog] (ADR 0018): a never-saved set
/// (`null`) is the [kDefaultHiddenTools] default, unknown dsl names (a tool removed from the
/// catalog) are dropped, tools new to the catalog are visible by construction, and a set that
/// would leave nothing visible is discarded outright — the UI floor is one visible tool, and
/// only catalog drift or a damaged preference can breach it.
Set<String> reconcileHiddenTools(Iterable<String>? saved, List<String> catalog) {
  final out = {for (final d in saved ?? kDefaultHiddenTools) if (catalog.contains(d)) d};
  return out.length >= catalog.length ? <String>{} : out;
}

/// Whether one more tool may be hidden: the floor keeps at least one catalog tool visible.
bool canHideAnotherTool(Set<String> hidden, List<String> catalog) => hidden.length < catalog.length - 1;

// Accent folding for [toolSortKey]: the letters the shipped Latin and Cyrillic languages use,
// mapped to their base letter so "Épaisseur" sorts with E and "Ёлка" with Е.
const _sortFold = <String, String>{
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae', // l10n-ignore: collation table
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', // l10n-ignore: collation table
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', // l10n-ignore: collation table
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'œ': 'oe', // l10n-ignore: collation table
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'ß': 'ss', // l10n-ignore: collation table
  'ё': 'е', // l10n-ignore: collation table (Cyrillic yo → ye)
};

/// The key a tool [name] sorts by in the alphabetical tool lists: lower-cased and accent-folded,
/// so case and diacritics never decide the order. Flutter ships no locale collator; this covers
/// the Latin and Cyrillic languages, and Japanese and Chinese names fall through unchanged to
/// code-point order (kana in roughly gojūon order, kanji after; decided 2026-12-01).
String toolSortKey(String name) {
  final out = StringBuffer();
  for (final r in name.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    out.write(_sortFold[c] ?? c);
  }
  return out.toString();
}

/// The catalog [tools] ordered alphabetically by their name in [l]'s language: the order of the
/// Show/hide tools sheet and the pinned-tool picker. Ties (and names equal after folding) keep
/// catalog order.
List<ToolDef> toolsAlphabetical(AppLocalizations l) {
  final keyed = [
    for (var i = 0; i < tools.length; i++) (toolSortKey(tools[i].name(l)), i),
  ];
  keyed.sort((a, b) {
    final c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  return [for (final (_, i) in keyed) tools[i]];
}

/// The engine ToolKind for a Select-tool mode ('Rectangle' | 'Ellipse' | 'Lasso' | 'Polygon').
String selectShapeEngineTool(String kind) => switch (kind) {
      'Ellipse' => 'SelectEllipse',
      'Lasso' => 'SelectFree',
      'Polygon' => 'SelectPoly',
      _ => 'SelectRect',
    };

