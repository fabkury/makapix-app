// Makapix Editor — the animated pixel-art editor pillar. Smartphone-first three-row UI
// (SPEC §20) over the deterministic Rust engine: the engine owns the document; this shell
// captures input and presents composited buffers. One of the app's two co-equal pillars
// (see lib/shell/app_shell.dart); reachable without signing in.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/club/anim/animation_timeline.dart';
import 'package:makapix_club/club/edit/club_edit_request.dart';
import 'package:makapix_club/club/publish/conformance.dart';
import 'package:makapix_club/club/publish/doc_provenance.dart';
import 'package:makapix_club/club/publish/publish_draft.dart';
import 'package:makapix_club/club/state/auth_controller.dart' show authControllerProvider;
import 'package:makapix_club/club/state/edit_bridge.dart';
import 'package:makapix_club/club/push/push_messaging.dart' show PushOpen;
import 'package:makapix_club/club/state/notifications_providers.dart' show editorUnreadProvider;
import 'package:makapix_club/club/state/push_controller.dart' show pendingPushOpenProvider;
import 'package:makapix_club/club/ui/publish_page.dart';
import 'package:makapix_club/club/ui/unread_badge.dart';
import 'package:makapix_club/dev/battery_stats.dart';
import 'package:makapix_club/engine_ffi.dart';
import 'package:makapix_club/l10n/app_locale.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/share/image_share.dart';
import 'package:makapix_club/ui/language_page.dart';
import 'package:makapix_club/ui/layout.dart';
import 'package:makapix_club/ui/picked_file.dart';

import 'blend_modes.dart';
import 'blend_l10n.dart';
import 'dialogs/selection_grow_dialog.dart';
import 'refusal_l10n.dart';
import 'drag_gear.dart';
import 'frames/frame_grid_geometry.dart';
import 'frames/frame_model.dart';
import 'frames/frame_output.dart';
import 'frames/frame_set.dart';
import 'frames/pick_frames_page.dart';
import 'frames/frames_host.dart';
import 'frames/copy_frames_page.dart';
import 'frames/frames_page.dart';
import 'layers/layer_model.dart';
import 'layers/layer_names.dart';
import 'layers/layers_host.dart';
import 'layers/layers_page.dart';
import 'curve_shape.dart';
import 'emoji/emoji_library.dart';
import 'emoji/emoji_picker_page.dart';
import 'gallery/gallery_page.dart';
import 'help_topics.dart';
import 'history/history_model.dart';
import 'history/history_sheet.dart';
import 'levels_math.dart';
import 'live/effect_model.dart';
import 'live/live_flag.dart';
import 'live/live_l10n.dart';
import 'open_file.dart';
import 'oval_select.dart';
import 'prepared_picture.dart';
import 'palette_io.dart';
import 'palette_library.dart';
import 'poly_select.dart';
import 'palette_page.dart';
import 'patterns/gradient_dither.dart';
import 'patterns/pattern_tile.dart';
import 'patterns/patterns_catalog.dart';
import 'patterns/patterns_page.dart';
import 'reticle_park.dart';
import 'scale_image_math.dart';
import 'shape_ratio.dart';
import 'tap_again.dart';
import 'text/font_picker_page.dart';
import 'text/pixel_font.dart';
import 'text/text_draft_painter.dart';
import 'text/text_layout.dart';
import 'keyboard/bindings_store.dart';
import 'keyboard/cheat_sheet.dart';
import 'keyboard/commands.dart';
import 'keyboard/constrain.dart';
import 'keyboard/default_bindings.dart';
import 'keyboard/dispatcher.dart';
import 'keyboard/editor_access.dart';
import 'persistence/autosave_controller.dart';
import 'persistence/drawing_meta.dart';
import 'persistence/drawing_store.dart';
import 'playback_clock.dart';
import 'replay/journal_format.dart';
import 'replay/journal_recorder.dart';
import 'replay/replay_host.dart';
import 'replay/replay_page.dart';
import 'replay/timelapse_export.dart';
import 'replay/timelapse_plan.dart';
import 'makapix_icon.dart';
import 'tool_l10n.dart';
import 'tool_settings_store.dart';
import 'tools.dart';
import 'thumbnail.dart';
import 'widgets/frame_pill.dart';
import 'widgets/geared_slider.dart';
import 'widgets/help_band.dart';
import 'widgets/painters.dart';
import 'widgets/pixel_tap_symbol.dart';
import 'widgets/slow_symbol.dart';
import 'widgets/tool_tile.dart';
import 'widgets/strip_scroller.dart';
import 'dialogs/copy_placement_dialog.dart';
import 'dialogs/crop_dialog.dart';
import 'dialogs/place_dialog.dart';
import 'dialogs/raster_preview.dart';
import 'color_picker_page.dart';
import 'frames/frame_duration_page.dart';
import 'dialogs/rename_drawing_dialog.dart';
import 'dialogs/smaller_copy_dialog.dart';

// The editor screen's implementation is split across part files (each a private
// `extension _Editor* on _EditorPageState`) to keep every file focused and under
// ~400 lines; this file holds the widget, state fields, lifecycle, and build().
part 'editor_page.engine.dart';
part 'editor_page.fileio.dart';
part 'editor_page.canvas.dart';
part 'editor_page.timeline.dart';
part 'editor_page.sheets.dart';
part 'editor_page.controls.dart';
part 'editor_page.toolgrid.dart';
part 'editor_page.persistence.dart';
part 'editor_page.replay.dart';
part 'editor_page.keyboard.dart';
part 'editor_page.frames.dart';
part 'editor_page.layers.dart';
part 'editor_page.text.dart';
part 'editor_page.curve.dart';
part 'editor_page.emoji.dart';
part 'editor_page.live.dart';
part 'editor_page.tfbox.dart';
part 'editor_page.toolprefs.dart';

const double _kMinZoom = 0.25, _kMaxZoom = 32.0;
// The closest view is never short of this many dp per canvas pixel, however large the canvas (ADR 0092).
const double _kMaxZoomDp = 32.0;

// From this many rewritten pixels a resample is slow enough to say so (see _busyThen): about 300 ms
// on a Pixel 10 Pro XL, at 100 ns a pixel. A full-canvas 512 layer is a twelfth of it.
const int _kBusyPixels = 3 * 1024 * 1024;

// From this size a document is never encoded on the UI thread: a Galaxy A15 took over ten seconds for
// 314 MiB while the app was going to the background, and Android ended it (see _heavyDocument).
const int _kHeavyDocumentBytes = 8 * 1024 * 1024;
// One zoom step: the keyboard Commands, the Hand tool's row-1 buttons, and its double tap.
const double _kZoomStep = 1.5;
// Hand tool (ADR 0048): a touch that stays within this many screen pixels of where it landed is
// a tap, not a pan; the view does not move until the finger leaves that radius.
const double _kHandTapSlop = 6.0;
// How long a commanded view change (double tap, the Hand row's buttons, Fit, 1:1) takes to
// glide to its target (ADR 0048). Gestures and the wheel stay immediate.
const Duration _kViewGlide = Duration(milliseconds: 150);
// One mouse-wheel notch zooms by this factor. The notch delta is what the Windows embedder
// delivers per notch (20 logical px per line × the default 3-line wheel setting); high-resolution
// wheels and free-spinning flicks send other magnitudes, which the exponent scales smoothly.
const double _kWheelZoomStep = 1.2, _kWheelNotchDelta = 60.0;
const _prefsKey = 'tool_order_v1';
const _prefs3RowKey = 'toolbar_3row_v1'; // ☰ → View → 3-row toolbar (row-3 grid in 3 rows, Play pinned)
const _prefsClubBadgeKey = 'editor_club_badge_v1'; // ☰ → View → Notification badge (ADR 0071); absent = on
const _prefsPaletteRowHiddenKey = 'editor_palette_row_hidden_v1'; // ☰ → View → Palette row (ADR 0090); absent = shown
const _prefsPinnedThirdKey = 'toolbar_pinned3_v1'; // 3-row mode: which tool is pinned in the 3rd slot (long-press to change)
const _prefsHiddenArrivedKey = 'tool_hidden_arrived_v1'; // hide-on-arrival tools already applied (ADR 0047)
const _prefsHiddenKey = 'tool_hidden_v1'; // ☰ → View → Show/hide tools: dsl names hidden from the row-3 grid (ADR 0018)
const _kFramesPreviewPref = 'editor.framesPreview_v1'; // the Frames page's preview, unfolded or not
const _kFramesColumnsPref = 'editor.framesColumns_v1'; // the Frames page's grid density (ADR 0031), editor-wide
const _kLayersRoomyRowsPref = 'editor.layersRoomyRows_v1'; // the Layers page's row density (ADR 0033), editor-wide
const _kCurrentDrawing = 'editor.currentDrawingId'; // last-open library drawing (silent restore)
const _kShareFormatPref = 'editor.shareFormat_v1'; // last-used Share format for animations (GIF/WebP)
const _kExportStillFormatPref = 'editor.exportStillFormat_v1'; // last-used frame/layer export format (PNG/WebP)
const _kPickReturnPref = 'editor.pickReturn_v1'; // the Color picker's Return chip (2026-11-23), persisted
const _kPixelTapPref = 'editor.pixelTap_v1'; // the shared Pixel tap chip (ADR 0067), persisted across restarts
const _kAaPref = 'editor.aa_v1'; // the shared AA (anti-alias) toggle (ADR 0008), persisted across restarts
// The Gradient tool's extra colors (#RRGGBBAA list) and color count: a tool setting, not an
// artwork fact, so it is one editor-wide preference (like AA) rather than per drawing — and it
// survives the pillar switch that remounts the editor.
const _kGradExtraPref = 'editor.gradientColors_v1';
const _kGradCountPref = 'editor.gradientCount_v1';
// Patterns (ADR 0025): the global tile (`w,h,hex`), the tools that have it On, the Gradient's
// dither, and the recents strip — editor-wide preferences like the gradient roster. The dither
// moved from a Bayer size (v1, an int) to a `DitherKind` token (v2, a string) with ADR 0028; v1
// is still read for the migration (its numbers are valid v2 tokens).
const _kPatternPref = 'editor.pattern_v1';
const _kPatternOnPref = 'editor.patternOn_v1';
const _kGradDitherPref = 'editor.gradientDither_v1';
const _kGradDitherPrefV2 = 'editor.gradientDither_v2';
const _kPatternRecentsPref = 'editor.patternRecents_v1';
const _kPatternColorsPref = 'editor.patternColors_v1'; // [ON, OFF] preview colors as #RRGGBBAA
// Outline (2026-09-04 rider) rides the same "UI-only action group" rails: row-1 buttons, no
// engine draw tool, an inert canvas.
const _transformTools = {'Flip', 'Rotate', 'Resize', 'Invert', 'Outline'}; // l10n-ignore: tool ids
// Row-3 "action" tools in the reorderable grid: tapping fires an action/toggle immediately rather
// than selecting a draw tool (handled in _toolTile / _doToolAction). Undo/Redo are NOT here — they
// are pinned at the left of row-3 (see _buildToolBar / _pinnedActionTile). Play is NOT here either —
// it is a selectable tool group whose controls live in row-1 (see _isPlayTool / _buildToolOptions);
// in 3-row toolbar mode it is also pinned beside Undo/Redo and hidden from the grid.
// None today: Onion was the one action tool until it got an options row of its own (ADR 0087).
const _actionTools = <String>{};
// Tools that support a "Precision" mode (off-finger reticle + act-by-button). Precision is
// a per-tool toggle, remembered independently per tool — see [_precisionTools].
const _precisionTools = {'Pencil', 'Brush', 'Airbrush', 'Eraser', 'Bucket', 'Dodge', 'Burn', 'Blur', 'Eyedropper', 'SelectByColor'}; // l10n-ignore: tool ids
// Tools whose mark is a stamp/spray of `brush_size` — the row-1 Size slider's audience and the
// [ / ] keyboard Commands' enablement (the figure tools use line_width + fill instead).
const _kBrushSizeTools = {'Pencil', 'Brush', 'Airbrush', 'Eraser', 'Dodge', 'Burn', 'Blur'}; // l10n-ignore: tool ids
// Per-tool starting sizes where 1px is the wrong default; every other size tool starts at 1.
const _kDefaultBrushSize = {'Airbrush': 8, 'Eraser': 6};
// Size / Width ranges (2026-11-28). The sliders cover the everyday range; the tappable label
// types up to [_kTypedSizeMax], and the [ / ] keys step across that whole range. These are shell
// limits only: the engine takes any u16 size or width and clamps an Outline at 64.
const double _kSizeSliderMax = 64; // Pencil, Brush, Airbrush, Eraser, Dodge, Burn
const double _kLineWidthSliderMax = 32; // Line, and Shape in Outline mode
const double _kTypedSizeMax = 255;
const int _kOutlineStepMax = 8; // the Outline tool's − / + stepper
const double _kOutlineTypedMax = 64; // the Outline tool's typed width
// The tools a pattern gates (ADR 0025). The Gradient has its own Bayer dither instead and never
// reads the pattern; every other tool paints ungated.
// Text joined with the Text tool (ADR 0039): its mask stamp reads the pattern too.
const _kPatternTools = {'Pencil', 'Brush', 'Eraser', 'Bucket', 'Text'}; // l10n-ignore: tool ids
// The tools that paint with the primary color: what the Color picker returns to after a pick
// (its Return chip, user decision 2026-11-23). Eraser, Dodge/Burn, Move, the selections and the
// adjustments are not here: none of them can use the color that was just picked.
const _kPaintTools = {'Pencil', 'Brush', 'Airbrush', 'Bucket', 'Line', 'Curve', 'Shape', 'Gradient', 'Text'}; // l10n-ignore: tool ids
// The tools whose writes mirror under Symmetry (ADR 0026). The mode itself is set in the Mirror
// tool (ADR 0054); these tools only show the axis lines and the ghost cursor.
// Gradient, Move/Paste, the selections, Eyedropper, Ruler, the adjustments, and the transforms
// never mirror (design decision 2026-09-04).
// A committed text mirrors as well (ADR 0039, user decision 2026-11-19), and so does an emoji
// (ADR 0059).
// The round-brush tools the AA chip governs (ADR 0008, 0096); the figure tools have it too.
const _kAaBrushTools = {'Brush', 'Eraser', 'Blur', 'Dodge', 'Burn'}; // l10n-ignore: tool ids
// The single-coat tools (ADR 0007): the ones a Stroke Draft applies to (ADR 0046).
const _kCoatTools = {'Brush', 'Airbrush', 'Eraser', 'Dodge', 'Burn', 'Blur'}; // l10n-ignore: tool ids
// Pixel tap (ADR 0067): the tools whose canvas tap can shrink to one pixel. Every tool with a
// Size slider except the Airbrush (a 1 px spray in Dots or Mist can land nothing).
const _kPixelTapTools = {'Pencil', 'Brush', 'Eraser', 'Dodge', 'Burn', 'Blur'}; // l10n-ignore: tool ids
// How far (logical px) a press may wander and still be a tap under Pixel tap: a fingertip
// rolls as it lands and lifts; a mouse or stylus does not.
const double _kPixelTapSlopTouch = 12.0;
const double _kPixelTapSlopPrecise = 3.0;
const _kMirrorTools = {'Pencil', 'Brush', 'Eraser', 'Airbrush', 'Dodge', 'Burn', 'Blur', 'Bucket', 'Line', 'Curve', 'Shape', 'Text', 'Emoji'}; // l10n-ignore: tool ids

class EditorPage extends ConsumerStatefulWidget {
  const EditorPage({super.key});
  @override
  ConsumerState<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends ConsumerState<EditorPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late Engine engine;

  /// Set by dispose() as it frees [engine]. An async continuation can resume after the widget is
  /// gone (the Journal attach awaits file writes), and [_engineReady] is what it checks first.
  bool _engineFreed = false;
  // ---- Local persistence: the current library drawing + its autosave (see editor_page.persistence)
  DrawingStore? _store;
  SharedPreferences? _prefs;
  AutosaveController? _autosave;
  String? _drawingId;

  /// Bumped whenever the engine stops holding the tracked drawing's document (a release, or any
  /// `engine.load`). Each autosave captures it at start and refuses to write once it moves, so one
  /// drawing's content can never be saved into another's folder (ADR 0014, amended 2026-09-22).
  int _docGen = 0;
  String _drawingTitle = defaultDrawingTitle;
  DateTime _drawingCreatedAt = DateTime.now();
  DateTime? _lastAutosaveWarn; // throttles the "couldn't autosave" toast
  // ---- The always-on Journal (CONTEXT.md "Replay vocabulary"; see editor_page.replay.dart):
  // the per-drawing action recorder, attached at every identity transition. `_journalAttaching`
  // is awaited by the autosave's preWrite so the first marker never races the attach;
  // `_resumeDocBytes` stashes the bytes _loadDrawingIntoEngine actually loaded (their FNV is
  // what attachResume reconciles against).
  JournalRecorder? _journal;

  /// The same recorder as [_journal], but deliberately NOT cleared by dispose: the final flush's
  /// preWrite still has to land its write-ahead marker after dispose has run, and reading the
  /// nulled [_journal] is why every session end used to re-anchor [G-42]. Cleared on release.
  JournalRecorder? _journalWriter;

  /// False until _initPersistence has finished restoring (or created) the current drawing.
  /// ADR 0014 gates canvas input on it: the boot canvas must not accept a stroke it cannot
  /// journal and that the restore is about to overwrite [G-39]. Silent by design — the drawing
  /// appearing IS the feedback.
  bool _persistenceReady = false;
  Future<void>? _journalAttaching;

  // The busy sign on screen, if any (see _busyThen).
  OverlayEntry? _busySign;
  Uint8List? _resumeDocBytes;

  // The palette a drawing made with New starts with, when the artist chose one on the
  // Palettes page (null = the engine's built-in palette). Read from the app's preferences by
  // `_switchToNewDrawing` just before each New; `_sendStartPalette` swaps it in right after a
  // `NewDocument`. It is kept here because a fresh drawing's Journal re-sends `NewDocument` as
  // its origin line (`_JournalMode.freshBlank`), which puts the built-in palette back: the
  // swap is sent again there, so it is on the record and a replay starts on the same palette.
  PaletteInfo? _freshStartPalette;
  // The composited canvas image. A ValueNotifier so playback can repaint just the canvas
  // without a full-tree setState — that churn made the row-3 drag tiles' taps (e.g. Pause) flaky.
  final ValueNotifier<ui.Image?> _imageVN = ValueNotifier<ui.Image?>(null);
  // The redraw scheduler ("one frame, one fetch" — battery R1). _redraw() only marks these
  // dirty flags; _present() is the single worker that fetches + decodes + publishes, so at
  // most one engine display fetch and one GPU upload are in flight at any moment, and
  // sustained request bursts (120-240 Hz digitizers) coalesce to at most one presentation
  // per display frame. The old per-publisher _imageGen staleness stamp is gone: with a
  // single-flight presenter, decodes can no longer land out of order by construction.
  bool _presentInFlight = false; // _present() is running (leading edge taken)

  /// Whether the image currently in [_imageVN] is CANVAS-sized (a playback composite) rather
  /// than storage-sized (the editing display, canvas + overscan gutter). The two need different
  /// offsets, and painting a canvas-sized composite at the gutter-shifted offset displaced the
  /// whole animation under the overscan view [G-23].
  bool _imageIsCanvasSized = false;
  bool _presentBooked = false; // a trailing present is booked on the next frame
  bool _dirtyImage = false; // any presentation request pending
  bool _dirtyFull = false; // pending request wants a full-tree rebuild
  bool _dirtySelection = false; // pending request wants the selection mask re-pulled
  // Bumped to repaint ONLY the canvas overlays (selection ants, reticle, handles, ruler) during a
  // freehand stroke, instead of a full-tree setState that would also rebuild the film-roll and
  // layer strips (each doing per-tile FFI hash calls) on every pointer move. [audit F-9]
  final ValueNotifier<int> _overlayVN = ValueNotifier<int>(0);
  // Marching-ants phase (0..3). Driven by a 175 ms Timer — NOT an AnimationController: an
  // active controller forces full-refresh-rate frame production (measured 120 fps / +1.2 W
  // on an idle canvas, docs/battery/BASELINE.md), while the ants have only 4 visual states
  // per 700 ms period. The timer repaints the overlay layer ~5.7×/s instead. [battery F2]
  final ValueNotifier<int> _antPhase = ValueNotifier<int>(0);
  Timer? _antTimer;
  List<List<int>> _outlineEdges = const []; // each: [x1,y1,x2,y2,t] in canvas-corner coords
  // Cached selection-marquee boundary segments, refreshed only when the selection may have changed
  // (a selection tool acted) — NOT on every paint move; the live eraser footprint is recombined on
  // top cheaply each move. [audit F-11]
  List<List<int>> _selectionEdges = const [];
  // ---- Document memory budget (engine SPEC §8.2b): the engine rolls back mutations past the
  // hard budget and reports telemetry in state_json; the shell surfaces a banner while the soft
  // budget is exceeded and a snackbar per refusal. -1 = "not yet seen", so a loaded session's
  // pre-existing refusal count doesn't toast on the first refresh.
  int _memRefusalsSeen = -1;
  bool _memBannerShown = false;
  // The generic refusal channel (`refusal_seq` / `last_refusal`, ADR 0031): any verb the engine
  // refused with a reason — the layer cap (ADR 0032), a frame-set verb past the roll. Toasted the
  // same way as a memory refusal (which also advances this channel, so it is not toasted twice);
  // the Frames page narrates its own refusals on its status line and suppresses the toast.
  int _refusalSeqSeen = -1;
  int _artCutsSeen = -1; // likewise `art_cuts`: edits that cut art off (ADR 0092)
  bool _suppressRefusalToast = false;
  // ---- Remembered tool settings (ADR 0068, editor_page.toolprefs.dart): no tool option is
  // session-only. `_toolPrefsLoading` is the startup read `_initPersistence` waits for;
  // `_toolPrefsLoaded` keeps a save from storing the defaults over the stored settings before
  // that read has landed; `_toolPrefsSaved` is the text stored last; `_toolDefaultsJson` and
  // `_gradExtraDefaults` are the fresh-install values, captured in initState for the reset.
  Future<void>? _toolPrefsLoading;
  bool _toolPrefsLoaded = false;
  String? _toolPrefsSaved;
  Timer? _toolPrefsTimer;
  late final String _toolDefaultsJson;
  late final List<Color> _gradExtraDefaults;
  String _tool = 'Pencil'; // l10n-ignore: tool id
  Color _primary = const Color(0xFF000000);
  // The last primary before the current one — the X Command's swap partner ("swap with
  // previous color"; the editor has no secondary color by design). Starts white so the very
  // first X toggles black↔white. Maintained by _setPrimary.
  Color _previousPrimary = const Color(0xFFFFFFFF);
  List<Color> _palette = [];
  // Optional per-entry display names, aligned with _palette (null = unnamed). Slot-bound in the
  // engine: they follow swaps/sorts/duplicates and survive in-place color edits.
  List<String?> _paletteNames = [];
  // "Size" and "Intensity" are remembered PER TOOL (keyed by the active tool), not shared
  // across tools. Each map holds a tool's last value; the getters fall back to the defaults.
  final Map<String, int> _sizeByTool = {};
  final Map<String, int> _intensityByTool = {};
  // Default size when the user hasn't chosen one: 8px for the Airbrush (a 1px airbrush is useless),
  // 6px for the Eraser (2026-09-16: a 1px eraser is a slow way to clear anything), 1px otherwise.
  int get _brushSize => _sizeByTool[_tool] ?? _kDefaultBrushSize[_tool] ?? 1;
  set _brushSize(int v) => _sizeByTool[_tool] = v;
  bool _round = true;
  // The shared AA (anti-alias) flag (ADR 0008): one engine setting for round Brush, the shapes
  // (Line/Rect/Ellipse/Triangle), and the round Eraser. Default OFF; persisted (_kAaPref).
  bool _aa = false;
  // Symmetry / mirror drawing (ADR 0026): a session setting — Off with a centered axis on every
  // editor open until ADR 0068; the MODE is remembered now, the axis is not, and neither is in .mkpx. Mode 0 Off · 1 H (left ↔ right, vertical
  // axis line) · 2 V (top ↔ bottom) · 3 Both. Each axis is an integer in HALF-PIXEL canvas
  // units (`x' = A − x`; even = through a pixel column, odd = between two), null = centered
  // (follows resizes). Set only from the Mirror tool (ADR 0054), where one finger on the canvas
  // drags the axis.
  int _symMode = 0;
  int? _symAx, _symAy;
  // Whether the drawing tools show the axis line (ADR 0089): the Mirror tool's eye chip, on by
  // default, remembered. Off = mirroring works with no line over the artwork; the Mirror tile's
  // border still says it is on, and the Mirror tool itself keeps a faint line to drag.
  bool _symLine = true;
  // The Color picker's Return chip: after a pick, go back to the last paint tool, so the picked
  // color can be used at once. On by default, persisted (_kPickReturnPref). `_lastPaintTool` is
  // the most recently selected member of _kPaintTools (remembered, ADR 0068; Pencil until one is chosen).
  bool _pickReturn = true;
  String _lastPaintTool = 'Pencil'; // l10n-ignore: tool id
  bool _eyedropLayer = false; // Eyedropper source: false = composited frame (default), true = active layer's raw pixels
  bool _selColorLayer = false; // Select Color source: false = composited frame (default), true = active layer's raw pixels
  bool _copyLayer = true; // Copy source: true = active layer's raw pixels (default), false = composited frame; remembered (ADR 0068)
  // Eraser Intensity (ADR 0051): how much alpha one Eraser stroke removes, 1..255. 255 is the
  // hard eraser and the default; remembered since ADR 0068. Its own field and
  // verb, not `_intensity`: the engine's Eraser never read `SetIntensity`.
  int _eraseIntensity = 255;
  bool _eraseFrame = false; // Eraser scope (ADR 0043): false = the active layer (default), true = every visible, unlocked layer of the frame; remembered (ADR 0068)
  bool _perfect = false; // Pencil pixel-perfect: drop L-corner doubles on a 1px stroke
  int _threshold = 0; // Bucket / Select-by-Color color tolerance: exact-match by default
  bool _contiguous = true;
  // Bucket / Select Color "Diagonal" (2026-09-16): 8-connected regions — a flood or color
  // selection also joins through diagonal neighbors. Shared by both tools like Contiguous,
  // shown only under Contiguous (inert in Global), remembered (ADR 0068).
  bool _diagonal = false;
  bool _fillAllLayers = false; // Bucket: decide the fill region from the composited image
  bool _shapeFill = false; // shapes default to Outline (the engine is told on tool select)
  int _lineWidth = 1; // stroke thickness for Line and outline Rectangle/Ellipse (engine line_width)
  bool _lockRatio = false; // Rect/Ellipse: constrain width:height to _ratio (1 = square/circle)
  double _ratio = 1.0; // locked aspect ratio (width / height)
  // Pending figure draft (Line/Rect/Ellipse): two endpoints in canvas-pixel coords, or null when
  // no uncommitted figure. While set, a live preview + draggable handles show and row-1 gets
  // Commit/Cancel; nothing is written to the layer until Commit.
  Offset? _shapeA, _shapeB;
  // active gesture: 0=none, 1=dragging A, 2=dragging B, 3=drawing a new figure, 4=moving the whole
  // draft, 5=rotating, 6=dragging the Triangle's apex (horizontal tip position)
  int _shapeDrag = 0;
  // Start point of a not-yet-materialized new figure: when a press lands off the handles over an
  // existing draft, we defer replacing it until the finger actually moves, so a pinch-zoom or a
  // stray tap leaves the current draft intact.
  Offset? _newShapeStart;
  // Whole-draft reposition (drag off the handles): the canvas point where the move began and the
  // two endpoints at that moment, so each move is a rigid translation from the originals.
  Offset? _shapeMoveAnchor, _shapeMoveOrigA, _shapeMoveOrigB;
  // Canvas-space offset from the finger to the grabbed handle (endpoint or Triangle apex), kept for
  // the whole drag so the handle stays visible beside the finger instead of snapping under it —
  // the Ruler's _rulerGrabOffset convention.
  Offset _shapeGrabOffset = Offset.zero;
  // The corner that stays put while the other is dragged, as it was when the drag began. A
  // locked circle that is turned may nudge it to keep the circle on whole pixels
  // (`ratioedTurnedEnds`); measuring every move from this one keeps it from creeping.
  Offset? _shapeDragAnchor;
  // Slow (ADR 0020) on a figure or Select Draft: set when a geared handle, Poly corner or
  // whole-Draft drag begins, null for every other gesture (1:1). One gesture runs at a time, so
  // the figure Drafts and the Select Drafts share it.
  PointerGear? _draftGear;
  // Shape-tool rotation (radians, around the box center) + the rotate-handle drag origin.
  double _shapeRot = 0;
  Offset? _rotOrigA, _rotOrigB;
  double _rotOrigAngle = 0;
  // Typed angle entry (a tap on the rotate handle's degree chip, Shape tool and Rotate draft).
  // `_angleTapDown` marks a press that landed on the chip and has not moved yet: lifting it
  // there opens the entry, dragging past the slop hands the press to the tool as the drag it
  // always was. `_shapeTypedDeg` / `_rotTypedDeg` hold the last typed angle (degrees) so the
  // readout can keep its decimal; a stale one is harmless (see angleReadout).
  Offset? _angleTapDown;
  double? _shapeTypedDeg, _rotTypedDeg;
  // Triangle apex skew along its top edge, in [-1, 1] (0 = centered isosceles; ±1 = right triangle).
  double _triTip = 0;
  // ---- Select Shape draft (Rectangle/Ellipse): an uncommitted selection the user drafts on the
  // canvas before it becomes a real selection. PURELY shell-side — the engine's selection is
  // untouched until Commit (then replayed as one pointer drag, the engine's immediate-select path).
  // Two endpoints in canvas-pixel coords (or null when no draft is pending) plus the kind toggle.
  Offset? _selA, _selB;
  String _selShapeKind = 'Rectangle'; // l10n-ignore: mode id. 'Rectangle' | 'Ellipse' | 'Lasso' (row-1 toggle → engine SelectRect/SelectEllipse/SelectFree)
  // The Select Shape tool keeps its OWN aspect-ratio lock, independent of the Shape tool's _lockRatio
  // /_ratio (so locking a square selection never disturbs a locked shape-draw ratio, and vice versa).
  bool _selLockRatio = false; // constrain the selection draft's width:height to _selRatio
  double _selRatio = 1.0; // locked selection aspect ratio (width / height); 1 = square/circle
  // active gesture: 0=none, 1=dragging A, 2=dragging B, 3=drawing a new draft, 4=moving the whole draft
  int _selDrag = 0;
  Offset? _newSelStart; // deferred start of a not-yet-materialized new draft (a stray tap leaves any draft intact)
  Offset? _selMoveAnchor, _selMoveOrigA, _selMoveOrigB; // whole-draft reposition origins
  Offset _selGrabOffset = Offset.zero; // finger→grabbed-corner offset, as _shapeGrabOffset
  // Cached distinct marching-ants boundary segments of the draft (the exact rect/ellipse pixels it
  // would select), rebuilt only when the draft changes — NOT on every animation tick. Each segment
  // is [x1,y1,x2,y2,t] in canvas-corner coords, mirroring _selectionEdges.
  List<List<int>> _selDraftEdges = const [];
  // Poly mode's Draft: the corners placed so far, in order, as whole canvas cells (the outline
  // closes from the last back to the first). Shell-only until Commit, like the Rect/Oval draft;
  // its ants ride _selDraftEdges.
  List<Offset> _polyPts = const [];
  int _polyDrag = -1; // index of the corner under the finger, or -1
  bool _polyDragNew = false; // that corner was added by this press (a second finger takes it back)
  Offset? _polyDragOrig; // where a grabbed corner started (a second finger puts it back)
  Offset _polyGrabOffset = Offset.zero; // finger→grabbed-corner offset, as _selGrabOffset
  Offset? _polyCloseTap; // screen spot of a press on the first corner: a tap there commits
  // Ruler tool: a non-destructive measurement line (two draggable endpoints in canvas-pixel
  // coords). Never drawn to the canvas; kept across tool switches (hidden unless pinned).
  Offset? _rulerA, _rulerB;
  // Pin: keep a simplified, semitransparent, non-interactive echo of the ruler visible while
  // other tools are active. Cleared together with the ruler (Clear button or canvas resize).
  bool _rulerPinned = false;
  // Angle mode: a third point forming a second arm A→C (A is the vertex). C is kept while the
  // mode is toggled off (hidden, remembered for the session); the mode itself resets on restart.
  Offset? _rulerC;
  bool _rulerAngle = false;
  int _rulerDrag = 0; // 0=none, 1=dragging A, 2=dragging B, 3=new measurement, 4=moving all, 5=dragging C
  // Canvas-space offset from the finger to the grabbed endpoint, kept for the whole drag so the
  // endpoint stays visible beside the finger instead of snapping under it.
  Offset _rulerGrabOffset = Offset.zero;
  // Whole-ruler drag (off both reticles): the finger anchor and the points at the move start,
  // so the move is a rigid translation clamped on-canvas.
  Offset? _rulerMoveAnchor, _rulerMoveOrigA, _rulerMoveOrigB, _rulerMoveOrigC;
  int _canvasW = 0, _canvasH = 0; // last-seen canvas size; a change auto-clears the stale ruler
  // Cached display (storage under overscan) size. Every size/overscan change funnels through
  // _act → _refreshState, so these are always current — the view-transform helpers and the
  // redraw path read them instead of making scalar FFI crossings per pointer event. [battery F20]
  int _dispW = 0, _dispH = 0;
  // Gradient mode, as its `SetGradientType` token; `_gradKinds` is the options-row order
  // (line-based, then distance-from-center, then angular; ADR 0045).
  // l10n-ignore: engine DSL tokens, never shown
  static const _gradKinds = ['Linear', 'Reflected', 'Radial', 'Diamond', 'Conical'];
  String _gradKind = 'Linear'; // l10n-ignore: engine DSL token
  bool _gradSmooth = false; // Gradient: ease each color transition with the smoothstep curve
  // Per-tool starting points for the Intensity slider (until the user moves it): a 50 spray reads
  // as a gentle airbrush; Dodge/Burn open at the 128 midpoint so the first stroke visibly
  // lightens/darkens; Blur opens at 90, a radius of about 4 on its eased curve (ADR 0047);
  // anything else keeps 25.
  int get _intensity =>
      _intensityByTool[_tool] ?? switch (_tool) { 'Airbrush' => 50, 'Dodge' || 'Burn' => 128, 'Blur' => 90, _ => 25 };
  set _intensity(int v) => _intensityByTool[_tool] = v;
  String _selMode = 'Replace'; // l10n-ignore: engine mode
  // Select tool, Expand / Contract dialog: the thickness and shape used last (remembered,
  // shared by both buttons). The shape is the engine token: 'Round' | 'Square' | 'Diamond'.
  int _selGrowBy = 1;
  String _selGrowShape = 'Round'; // l10n-ignore: engine token
  // Gradient: the first color is ALWAYS the primary color; the remaining (count-1) colors are
  // independent (_gradExtra). _gradCount is the total number of evenly-spaced colors, 2 up to
  // _gradMax (the engine's SetGradientStops has no cap of its own). These are the defaults;
  // _loadToolOrder restores the persisted roster and count over them (_kGradExtraPref /
  // _kGradCountPref), _persistGradient stores them.
  int _gradCount = 2;
  // The roster always holds 31 extras: the seven a store build offers, then 24 hues a
  // twenty-fourth of the wheel apart, every other one darker, so a raised count always adds a
  // color unlike its neighbor.
  final List<Color> _gradExtra = [
    const Color(0xFFFFFFFF),
    const Color(0xFFFF8000),
    const Color(0xFF0080FF),
    const Color(0xFFFF00FF),
    const Color(0xFF00C040),
    const Color(0xFFFFD000),
    const Color(0xFFE02020),
    for (var i = 0; i < 24; i++) HSVColor.fromAHSV(1, i * 15.0, 1, i.isEven ? 1 : 0.6).toColor(),
  ];
  // How many colors the Gradient tool offers: 32 with Live layers and Effects, the most a
  // Gradient layer or a Gradient overlay holds (the engine's MAX_GRADIENT_STOPS); 8 in a build
  // without them, as shipped. The launch makes it 32 for everyone.
  int get _gradMax => liveLayersOn ? 32 : 8;
  // Patterns (ADR 0025): ONE global tile, remembered until replaced (null until the first pick),
  // with an On/Off flag per gated tool — pick Bayer 4×4 once, have the Pencil On and the Bucket
  // Off. The engine holds only what is in force for the current tool: _pushToolSettings resolves
  // the pair into `SetPattern(w,h,hex)` or `SetPattern(off)` on every tool switch, so a journal
  // replays the same lines the live session ran. The Gradient keeps its own dither family
  // (ADR 0028; Off = a smooth ramp) and the last non-Off one for the long-press toggle. All
  // persisted editor-wide.
  PatternTile? _pattern;
  final Map<String, bool> _patternOn = {};
  final List<PatternTile> _patternRecents = [];
  DitherKind _gradDither = DitherKind.off, _gradDitherLast = DitherKind.bayer4;
  // The two colors patterns are PREVIEWED in (the row-1 swatch and the Patterns/Dither pages),
  // never the primary color: a primary close to the toolbar would hide the tile. Black on white
  // by default (user decision 2026-09-04), editable on the page, persisted editor-wide. The tool
  // itself still paints ON cells with the primary color.
  Color _patternOnColor = kPatternOnDefault, _patternOffColor = kPatternOffDefault;
  // HSV-shift sliders: zero = no change, so entering the tool previews the document as-is.
  double _hsvH = 0, _hsvS = 0, _hsvV = 0;
  // Brightness/Contrast sliders: zero = no change too (the contrast slider is ±% around the 1.0×
  // factor, mapped to the engine's cf = 1 + v/100).
  double _bcBright = 0, _bcContrast = 0;
  // Levels thumbs (SetLevels(low, gamma‰, high)): the identity is NON-zero — (0, 1000, 255) —
  // so "reset" means this triple, never zeros.
  int _lvLow = 0, _lvGammaTh = 1000, _lvHigh = 255;
  // Flip/Rotate/Invert/HSV/BC/Levels scope toggles: false = the active layer (or selection), true =
  // every layer of the active frame (FlipFrame*/RotateFrame/InvertFrame/SetHsvScope/SetBcScope/
  // SetLevelsScope in the engine). Layer is the default.
  bool _flipFrame = false, _rotateFrame = false, _resizeFrame = false, _invertFrame = false, _hsvFrame = false, _bcFrame = false, _lvFrame = false;
  // Outline tool (2026-09-04 rider): Side (outside/inside), Corners (round = 4-connected,
  // square = 8-connected), Width 1–4. Remembered, like every tool option (ADR 0068).
  bool _outlineInside = false, _outlineSquare = false;
  bool _outlineAllLayers = false; // Outline: read every visible layer, still write the active one; remembered (ADR 0068)
  int _outlineWidth = 1;
  // Rotate tool cleanEdge resampling (SetCleanEdge/SetCleanEdgeWidth): free-angle rotations
  // sample the edge-aware cleanEdge reconstruction instead of nearest-neighbor. On by default
  // (must match the engine's ToolSettings default). Width 0–2 like the reference site's slider.
  bool _cleanEdge = true;
  double _cleanEdgeWidth = 1.0;
  // Resize tool cleanEdge (SetScaleCleanEdge/SetScaleCleanEdgeWidth) — INDEPENDENT from the
  // Rotate tool's pair above by design; defaults must match the engine's. Only applies when
  // upscaling (both factors ≥ 1); downscaling is always nearest-neighbor engine-side.
  bool _resizeCleanEdge = true;
  double _resizeCleanEdgeWidth = 1.0;
  // Wrap (ADR 0057): which edges of the canvas wrap around, for every tool that writes past an
  // edge. 0 off · 1 H (left and right) · 2 V (top and bottom) · 3 both, in engine order. Set
  // only from the Wrap tool; remembered (ADR 0068). (Until ADR 0057 this was a chip on the Move tool.
  // The former "Protect pixels" companion was removed from the UI 2026-09-04, ADR 0023; the
  // engine's SetProtectPixels and SetWrap verbs stay functional so old journals replay.)
  int _wrapMode = 0;
  // Slow (ADR 0020): the Draft drags are geared down (drag_gear.dart) so an exact pixel is easy
  // to land. One switch shared by every tool that shows the chip (Move, CopyPaste, Mirror, Text,
  // Emoji, and since 2026-12-19 Line, Shape, Gradient and Select Rect/Oval), remembered
  // (ADR 0068) and UI-only — the engine never hears about it.
  bool _slowDrafts = false;
  // Stroke Draft (ADR 0046): one chip shared by the single-coat tools. On = strokes collect in a
  // Draft (one coat) until the commit pill lands them. Remembered (ADR 0068), default off.
  // `_strokeDraftLen` = strokes in the open Draft, from the engine state JSON ("stroke_draft").
  bool _strokeDraft = false;
  // Pixel tap (ADR 0067): one chip shared by _kPixelTapTools, default off, persisted
  // (_kPixelTapPref). On = a tap on the canvas paints ONE pixel whatever the Size; a drag keeps
  // the brush. Shell-only: the engine never hears about it, a tap is a size-1 stroke.
  bool _pixelTap = false;
  // Whether Pixel tap changes anything for the active tool right now (at Size 1 it cannot).
  bool get _pixelTapLive => _pixelTap && _kPixelTapTools.contains(_tool) && _brushSize > 1;
  // A press that is still a tap: where it landed (screen), its cell, and the slop it may
  // wander. Non-null from pointer-down until it lifts (a tap) or travels (a drag). The engine
  // holds a provisional size-1 stroke meanwhile, kept OUT of the Journal until the press
  // resolves (`_tapJournaled`): a drag must replay as the plain stroke it turned into.
  Offset? _tapDown;
  int _tapCx = 0, _tapCy = 0;
  double _tapSlop = _kPixelTapSlopTouch;
  bool _tapJournaled = false;
  PointerDeviceKind _drawKind = PointerDeviceKind.touch; // the device of the drawing pointer
  int _strokeDraftLen = 0;
  bool get _hasStrokeDraft => _strokeDraftLen > 0;
  // Move tool mode: false = move the layer/pixels (default); true = move only the selection mask.
  bool _moveSelectionMode = false;
  // Move tool "Frame" mode (ADR 0041): the draft lifts every unlocked layer of the frame, not
  // just the active layer / move-group. Remembered (ADR 0068); never true together with
  // `_moveSelectionMode` (the row-1 toggle is Frame · Layer · Selection).
  bool _moveFrameMode = false;
  // The verb that opens the pixel move draft for the current mode. // l10n-ignore: DSL verbs
  String get _moveDraftBeginVerb => _moveFrameMode ? 'MoveDraftBeginFrame()' : 'MoveDraftBegin()';
  Offset? _moveSelDragLast; // last canvas position while dragging the selection mask
  // Onion skin (ADR 0087). On/off is a view toggle and is not remembered (user decision
  // 2026-12-05); how it draws is a tool setting and is (ADR 0068).
  bool _onion = false;
  int _onionPrev = 1; // frames ghosted before the active one, 0..kOnionMax
  int _onionNext = 1; // and after it; never both 0
  int _onionOpacity = 50; // of the nearest ghost, percent
  bool _onionLayer = true; // ghost only the layer at the active layer's place
  bool _onionFront = false; // ghosts over the frame instead of beneath it
  bool _onionTint = true; // red before, blue after
  bool _onionPeek = false; // the Peek button is held: the frame before shows alone
  bool _grid = false;
  // Division lines over the canvas (2026-12-08, asked for by Monster): 0 for none, else the
  // canvas is cut into this many equal parts each way (2, 4, 8 or 16). A view choice like the
  // pixel grid, and remembered with it.
  int _gridDivisions = 0;
  // Follow (2026-12-08, asked for by Monster): while the animation plays, the film strip marks
  // the frame on screen and keeps it in view. A Play tool option, remembered (ADR 0068).
  bool _playFollow = false;
  // The Frame pill (ADR 0084, asked for by Monster): Previous, Play and Next floating over the
  // canvas under every tool. A Play tool option, default off; the artist drags it anywhere, and
  // where it sits is a fraction of the canvas area (FramePill.position). Both remembered
  // (ADR 0068). Shell only: it calls what the Play tool's row calls, so nothing new is journaled.
  bool _framePill = false;
  Offset _framePillPos = kFramePillDefaultPosition;
  // The pill steps aside while a Draft is open: a frame change cancels every Draft (ADR 0011),
  // and that must stay a deliberate reach for the film strip, not a slip beside the work.
  bool get _framePillVisible => _framePill && !_hasAnyDraft;
  bool _overscan = false; // show the off-canvas gutter (dimmed) around the canvas
  bool _playing = false;
  // Vsync-driven playback preview (replaced the old Timer.periodic(33): late or lost timer
  // callbacks lost virtual time so playback ran slow under load, and 30 Hz sampling aliased
  // 60 fps content). Created lazily in _play(); each tick sends the MEASURED elapsed ms to
  // the engine clock and decodes only when there is something new to show (_onPlayTick).
  Ticker? _playTicker;
  // R3 hybrid playback clock: the vsync ticker paces fast content; slow content parks on a
  // one-shot timer to the next frame boundary (zero frame production between changes). The
  // shared stopwatch is the single time source across both modes. [battery R3]
  Timer? _playTimer;
  final Stopwatch _playStopwatch = Stopwatch();
  final PlaybackClock _playClock = PlaybackClock();
  int _playShownFrame = -1; // playFrame at the last decode; -1 forces the first-tick decode

  /// The Playhead frame, republished every time the displayed composite changes. Row-1's
  /// "Frame X / Y" listens to THIS rather than rebuilding the whole tree each tick: the play tick
  /// deliberately avoids a full-tree setState so the row-3 tiles stay stable and tappable
  /// [battery R1], and a live frame counter must not undo that.
  final ValueNotifier<int> _playheadVN = ValueNotifier<int>(0);
  int _sendSeq = 0; // bumped by every _send — the tick handler's "did anything change" stamp
  int _playSeenSendSeq = 0; // _sendSeq snapshot taken after the tick's own AdvanceClock send
  Map<String, dynamic> _state = {};
  String? _error;
  final Set<int> _selLayers = {}; // layers grouped to move together with the Move tool (no selection)
  ClubEditSource? _clubSource; // set when a Club artwork is opened (enables Replace / remix)
  // Provenance of the working document (sticky import bit + Club parent sqids). Rides in the
  // .mkpx META chunk on every save, so it survives save-to-local / reopen / export — the
  // server-contract requirement from docs/artwork-provenance message 0002. Unlike _clubSource
  // (in-memory Replace conveniences), this is durable history.
  DocProvenance _provenance = DocProvenance.fresh();
  // Precision mode is remembered per tool: a tool name is present here while its Precision toggle
  // is on. Only tools in [_precisionTools] are ever added.
  final Set<String> _precisionOn = {};
  // precision off-finger cursor (shared by whichever paint tool is in precision mode)
  bool _penDown = false;
  // A held row-1 nudge arrow is ONE undo step (2026-12-10). Set while the hold has an engine
  // grouping open: a pen segment (precision tool with Hold on) or a selection-mask drag
  // session (Move in Selection mode). Pixel/layer moves need neither, the move draft groups them.
  bool _nudgeHoldStroke = false;
  bool _nudgeHoldSel = false;
  Offset? _lastTouch;
  double _accX = 0, _accY = 0;
  int _cursorX = 0, _cursorY = 0; // reticle position (canvas px), mirrored from the engine
  int? _eraserX, _eraserY; // eraser footprint center (canvas px) during an active erase drag
  // Last canvas cell sent on the freehand paint path — the same-cell dedupe stamp. At zoom > 1
  // several screen-pixel moves land in one cell; repeats would re-run the full engine
  // roundtrip + composite + GPU upload for zero visual change. [battery F4]
  int? _paintLastCx, _paintLastCy;
  int _lastLifecycleFlushMs = 0; // debounces the background-walk autosave flush [battery F11]
  // Canvas view transform: _zoom is relative to fit-to-screen (1.0 = fit), _pan is an extra
  // screen-pixel offset. Two fingers, the mouse wheel, and trackpad gestures pan/zoom; the
  // app-bar Fit button resets both.
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  // Last laid-out canvas box (cached by _buildCanvas): the keyboard zoom Commands need the
  // box for focal-point math outside the LayoutBuilder.
  Size? _lastCanvasBox;
  // Hold bindings (DESIGN.md §2.3). While Space is held, canvas drags pan the view; the
  // routing decision is taken at drag BEGIN (`_panDragLast` non-null marks a pan drag), so a
  // mid-drag press/release never changes a gesture's meaning under the finger.
  bool _spacePanning = false;
  Offset? _panDragLast; // last screen position of an in-flight hold-Space pan drag
  // Hand tool (ADR 0048). `_handDown` marks a touch that BEGAN under the Hand tool (so it keeps
  // that meaning until it lifts, whatever happens to the tool meanwhile); `_handMoved` says it
  // left the tap slop and became a pan. `_handTapPos`/`_handTapStamp` remember the last tap for
  // the double tap; `_pointerStamp` is the timestamp of the pointer event being handled.
  // Echo tool (ADR 0049), remembered like the Move mode (ADR 0068): the target its swatches apply to
  // (Frame, or the active layer), the frames a tap runs on (this frame, the ones before it,
  // the ones after it, in any combination but never none), and whether a tap then steps to
  // the next frame.
  bool _echoFrame = false;
  bool _echoThis = true;
  bool _echoBefore = false;
  bool _echoAfter = false;
  bool _echoAdvance = false;
  // The advance chip works only while a tap runs on this frame alone: a tap that spans frames
  // leaves no next frame to step to.
  bool get _echoThisOnly => _echoThis && !_echoBefore && !_echoAfter;
  Offset? _handDown;
  bool _handMoved = false;
  Offset? _handTapPos;
  Duration _handTapStamp = Duration.zero;
  Duration _pointerStamp = Duration.zero;
  // The view glide (ADR 0048): while `_viewGlideZoom` is non-null the view is animating from
  // the `_viewFrom*` pair to the `_viewGlide*` target, driven by `_viewTicker`. Every touch,
  // wheel notch, trackpad gesture and tool switch ends it first (_finishViewGlide), so no
  // gesture ever maps screen to canvas through a view that is still moving.
  Ticker? _viewTicker;
  double? _viewGlideZoom;
  Offset _viewGlidePan = Offset.zero;
  double _viewFromZoom = 1.0;
  Offset _viewFromPan = Offset.zero;
  // An in-flight Move-axis drag (ADR 0026): screen start, the last screen position, the axis
  // values at the start (half-pixel sums), and the accumulated canvas-px delta not yet applied.
  _AxisDrag? _axisDrag;
  String? _holdPickPrevTool; // tool to restore when the hold-Alt Eyedropper is released
  // Held Shift (DESIGN.md §2.4): directional drags snap/lock while true. Fixed gesture
  // grammar, not a Binding; mid-drag changes re-evaluate on the next pointer event.
  bool _constrainHeld = false;
  // The Constrain pill's mode (ADR 0050, 0055): Free, Straight, Diagonal or Isometric, cycled by a tap on the
  // pill. One mode for every tool, remembered across restarts since ADR 0068 (it always
  // opened on Free before). Input-space like the held Shift: no verb, nothing journaled.
  ConstrainMode _constrainMode = ConstrainMode.free;
  // Control tips (ADR 0056): the control whose explanation the help band shows in place of
  // the tool's tip. Set by a tap on a control that has a HelpTopic (_showHelp); cleared by
  // selecting a tool, the current one included. Never persisted, nothing journaled.
  HelpTopic? _helpTopic;
  // Counts the asks, so the band brightens on every one, a repeat of the same topic included.
  int _helpSeq = 0;
  // The pill wins; on Free a held Shift keeps its historical meaning per drag kind: Straight
  // for the moving drags, Diagonal for the Line / Gradient / Ruler endpoints.
  ConstrainMode get _moveConstrain => _constrainMode != ConstrainMode.free
      ? _constrainMode
      : (_constrainHeld ? ConstrainMode.straight : ConstrainMode.free);
  ConstrainMode get _endpointConstrain => _constrainMode != ConstrainMode.free
      ? _constrainMode
      : (_constrainHeld ? ConstrainMode.diagonal : ConstrainMode.free);
  // A constrained freehand stroke (ADR 0083): where it began, the direction it latched once it
  // had traveled far enough to tell (null until then), and the last cell of its line sent to
  // the engine. All null / zero outside a stroke.
  Offset? _strokeOrigin;
  (int, int)? _strokeDir;
  int _strokeN = 0;
  // The brushes a finger drags freely, when it is the finger that paints (the off-finger
  // reticle has its own arrows and is not constrained).
  bool get _isFreehandStroke => _kBrushSizeTools.contains(_tool) && !_isPrecision;
  // The pill shows exactly while the next canvas drag is one it constrains: Move, the freehand
  // brushes (ADR 0083), and Line / Gradient / Ruler, always (their first drag is already a positioning drag); the Paste, Text,
  // Shape and Select Shape tools only while their Draft exists (only then is there something
  // to move).
  bool get _constrainPillVisible {
    return _tool == 'Move' ||
        _isFreehandStroke ||
        _tool == 'Line' ||
        _isCurveTool ||
        _tool == 'Gradient' ||
        _isRuler ||
        (_tool == 'Shape' && _hasShapeDraft) ||
        (_isSelDraftTool && _hasSelDraft) ||
        (_isCopyPaste && _hasPasteDraft) ||
        (_isTextTool && _text != null) ||
        (_isEmojiTool && _emoji != null);
  }
  // Shared by the Move / Move-selection / Paste drags (at most one drag exists at a time):
  // the drag origin in canvas coords, the gear divisor, and the total delta already sent to
  // the engine. The continue handlers send CORRECTIVE deltas toward the (possibly axis-locked,
  // geared) total from the origin, so a held Shift locks the whole drag without off-axis drift
  // and a Slow drag carries its fractional remainder across events (drag_gear.dart).
  TotalDragTracker? _drag;
  // Multi-touch on the canvas: one finger draws, two+ fingers pan/zoom. While pinching, drawing is
  // suspended until all fingers lift.
  final Map<int, Offset> _touchPos = {}; // live position of every finger on the canvas
  int? _drawPointer; // the finger that owns the in-progress draw (null = none/suspended)
  bool _pinching = false;

  // ---- ADR 0010: gesture atomicity -------------------------------------------------------
  // A Gesture is atomic: nothing else reaches the engine until it ends, and competing input ends
  // it first (finish-then-do). These latch the three gesture families the pointer fields above
  // do not already cover, so ONE predicate (_interactionActive) knows about all five.

  /// True between onPointerPanZoomStart/End — a trackpad pan/zoom is in flight. Latched at Start
  /// so an Update can tell whether its gesture BEGAN during a stroke or pinch [G-10].
  bool _trackpadGesture = false;

  /// The tool that owned a row-1 (or opacity) slider when its drag began; null when no control
  /// drag is live. Keyed by tool so a mid-drag tool switch cannot write into the new tool's
  /// per-tool memory [G-08].
  String? _controlDragTool;

  /// Restores the pre-drag value of the live control drag (ADR 0010: value gestures revert on
  /// cancel, view gestures only end).
  VoidCallback? _controlDragRevert;

  /// Set when a competing Command finished or cancelled a control drag: further ticks from the
  /// still-held slider are ignored until the widget reports onChangeEnd.
  bool _controlDragDead = false;

  /// Guards the teardown itself against the gate that triggers it (the PointerUp we send to
  /// finish a stroke must not try to finish it again).
  bool _endingInteraction = false;

  /// Any Gesture in flight: canvas drag, pinch, precision pen, trackpad gesture, control drag.
  bool get _interactionActive =>
      _drawPointer != null || _pinching || _penDown || _trackpadGesture || _controlDragTool != null;
  double _pinchStartDist = 1, _pinchStartZoom = 1;
  Offset _pinchStartMid = Offset.zero, _pinchStartPan = Offset.zero;
  // Desktop trackpad gesture (PointerPanZoomEvent stream): two-finger scroll pans, pinch zooms
  // around the cursor. The event's pan and scale are cumulative from gesture start, so each
  // update recomputes the whole transform from this start state (incremental application of
  // panDelta + a re-anchored zoom drifts — the pinch fights its own pan component).
  double _trackpadStartZoom = 1;
  Offset _trackpadStartPan = Offset.zero, _trackpadStartFocal = Offset.zero;
  // Last mouse hover position over the canvas, in canvas-local coords — the pinch focal point.
  // The PanZoom events' own position is NOT trusted: on Windows, DirectManipulation gesture
  // events don't carry the cursor point (it can arrive as the window origin), which sent the
  // canvas flying sideways on pinch. Hover events are the same local space the wheel zoom
  // anchors with, which is verified correct.
  Offset? _canvasHoverPos;
  // configurable bottom toolbar
  List<String> _toolOrder = tools.map((t) => t.dsl).toList();
  // ☰ → View → 3-row toolbar: the row-3 grid reflows to 3 rows (3 tiles per row in landscape) and
  // the pinned tool joins Undo/Redo (its grid tile hides, but it stays in _toolOrder so the saved
  // order never churns). The persisted choice always wins; until the user chooses, every device
  // defaults to 2-row (the former tablet-defaults-to-3-row rule was removed by decision 2026-07-24).
  bool? _threeRowPref;
  // ☰ → View → Notification badge (ADR 0071): the count of unread Club notifications rides the
  // ☰ button and the two "Exit to Club" rows. On until the user turns it off; while off nothing
  // here watches the count, so the editor never starts the Club's live stream by itself.
  bool _clubBadge = true;
  bool get _threeRowToolbar => _threeRowPref ?? false;
  // ☰ → View → Palette row (ADR 0090): hidden, row-2 is gone, the primary swatch is pinned at
  // the left of row-1 and a tap on it opens the Swatches sheet. Shown by default.
  bool _paletteRowHidden = false;
  // Bumped by every setState, so a sheet that shows editor state (the Swatches sheet, which
  // stays open under the swatch menu) can rebuild with the page.
  final ValueNotifier<int> _pageTick = ValueNotifier<int>(0);
  // How many lanes the Swatches sheet shows now (1 to 3): the swatch menu opened from it maps
  // its move arrows by this.
  int _swatchSheetLanes = 3;
  set _threeRowToolbar(bool v) => _threeRowPref = v;
  // Chrome scale: tablets get ~20% larger strips/tiles/swatches — bigger touch targets, and the
  // bands don't look skeletal at tablet sizes. Applied multiplicatively in the region builders.
  double get _chromeScale => isTabletish(context) ? 1.2 : 1.0;
  // 3-row mode: the tool pinned in the 3rd slot (below Undo/Redo). Defaults to Pencil; long-press the
  // slot to change. The pinned tool stays in _toolOrder (only hidden from the grid) so pinning never
  // churns the saved order — see _visibleOrder / _pinnedThirdTile / _pinnedThirdConfigSheet.
  String _pinnedThirdTool = 'Pencil'; // l10n-ignore: tool id
  // ☰ → View → Show/hide tools (ADR 0018): tools hidden from the row-3 grid. Display-time only —
  // hidden tools keep their slot in _toolOrder (unhide restores it), stay fully reachable through
  // the keyboard / hold-pick / paste / pinned slot, and the active tool may be hidden (it stays
  // active). Persisted editor-wide (_prefsHiddenKey); see _visibleOrder / _setToolHidden.
  Set<String> _hiddenTools = {...kDefaultHiddenTools}; // the async prefs read replaces it
  // The Frames page's column count (ADR 0031): 3–8, chosen by pinch or the page's menu, persisted
  // editor-wide (_kFramesColumnsPref).
  int _framesColumns = kFramesDefaultColumns;
  bool _framesPreviewOpen = false; // the Frames page's preview section, as the artist left it
  // The Layers page's row density (ADR 0033): bigger rows on demand, persisted editor-wide.
  bool _layersRoomyRows = false;
  String? _dragTool; // tool dsl being long-press-dragged in row-3 (null = not dragging)
  int? _dropIndex; // live insertion index among the non-dragged tools (for drag preview)
  // One GlobalKey per row-3 tile, created once and kept for the page's life. The key must be the
  // SAME object on every build: the dragged tile's Draggable has to stay mounted for the whole
  // drag, because Flutter skips onDragEnd — which commits the reorder — on an unmounted one.
  final Map<String, GlobalKey> _toolSlotKeys = {};
  // film-roll frame thumbnails (cached, invalidated by per-frame content hash)
  final Map<int, ThumbCache> _frameThumbs = {};
  final Set<int> _thumbInFlight = {};
  // Film-roll scroll position, shared by the portrait band and the landscape strip (only one is
  // mounted at a time). _filmTileExtent is the per-tile main-axis extent (tile + margins) stashed
  // by _buildFilmRoll so _ensureActiveFrameVisible can compute tile offsets without layout queries.
  final ScrollController _filmCtrl = ScrollController();
  double _filmTileExtent = 0;
  // Set by _revealActiveFrameAfterLayout, consumed by the next _buildFilmRoll: that build is the
  // one known to carry the new frame count, so the reveal is booked from there.
  bool _filmRevealPending = false;
  // Set by _adopt (every document switch), consumed by the next _refreshState: the first point
  // where the incoming document's frame and layer counts are known to the strips, which then
  // reveal its active frame and active layer.
  bool _revealAfterLoad = false;
  // The frame tiles' scrolling list alone (not the menu button, not the Add / Duplicate pair):
  // the window an open layer sheet leaves in its barrier.
  final GlobalKey _filmStripKey = GlobalKey();
  final GlobalKey _frameButtonsKey = GlobalKey();
  // Non-null while the layer sheet is open (see _LayerSheetLink).
  _LayerSheetLink? _layerSheetLink;
  // Non-null while the frame sheet is open over the editor (see _FrameSheetLink).
  _FrameSheetLink? _frameSheetLink;
  // Controllers for the strips StripScroller's wheel remap drives (the film roll reuses
  // _filmCtrl above; the layer-sheet mini-stack owns its controller in the sheet). Like
  // _filmCtrl, each serves both orientations — only one instance is ever mounted.
  final ScrollController _layerStripCtrl = ScrollController();
  final ScrollController _optionsRowCtrl = ScrollController();
  final ScrollController _paletteStripCtrl = ScrollController();
  final ScrollController _toolGridCtrl = ScrollController();
  // layers film-strip thumbnails, keyed by (frame,layer) and invalidated by per-layer content hash.
  // The map's insertion order is its recency order (least recently used first): a stored or
  // warmed entry moves to the end, and eviction takes from the front.
  final Map<int, ThumbCache> _layerThumbs = {};
  // Loads under way, by key. The future completes once the thumbnail is in the cache, so the
  // presenter can wait for a load the strip's build already started.
  final Map<int, Future<bool>> _layerThumbInFlight = {};
  static const int _kLayerKeyStride = 100000;
  int _layerKey(int frame, int layer) => frame * _kLayerKeyStride + layer;
  // At most 16 KiB each (64x64 RGBA), so about 8 MiB when full. Far above one frame's 128-layer
  // cap (ADR 0032): revisiting a frame of a many-layered animation usually finds it cached.
  static const int _kLayerThumbCap = 512;
  // Per-tile main-axis extent of the layer strip (tile + margins), stashed by _buildLayers so
  // _warmLayerThumbs can tell which tiles are on screen without a layout query.
  double _layerTileExtent = 0;
  // The layer strip's twin of _filmRevealPending: set by _revealActiveLayerAfterLayout, consumed
  // by the next _buildLayers.
  bool _layerRevealPending = false;
  // The last tap on a frame-strip or layer-strip tile, for _stripSecondTap: which tile (a
  // `_layerKey`, or a frame index below zero) and when. One pair serves both strips.
  int? _stripTapKey;
  DateTime? _stripTapAt;

  // Whether the current tool offers a Precision toggle at all.
  bool get _precisionCapable => _precisionTools.contains(_tool);
  // Whether the current tool offers the AA toggle: the shape tools always; Brush and Eraser
  // only in Round mode (the engine ignores AA for Square, so the chip hides with it).
  bool get _aaCapable => _tool == 'Line' || _isCurveTool || _tool == 'Shape' || (_kAaBrushTools.contains(_tool) && _round);
  // Whether the current tool paints through the pattern right now (ADR 0025).
  bool get _patternActive => _kPatternTools.contains(_tool) && (_patternOn[_tool] ?? false) && _pattern != null;
  // The pattern line the engine needs for the current tool — what _pushToolSettings emits.
  String get _patternDsl => _patternActive ? _pattern!.dsl : 'SetPattern(off)';
  // ---- symmetry (ADR 0026) ----
  bool get _symOn => _symMode != 0;
  bool get _symH => _symMode == 1 || _symMode == 3;
  bool get _symV => _symMode == 2 || _symMode == 3;
  static const _kSymModeTokens = ['off', 'h', 'v', 'both'];
  // The verb the engine needs (what _pushToolSettings emits and every change sends).
  String get _symDsl => 'SetSymmetry(${_kSymModeTokens[_symMode]},${_symAx ?? 'c'},${_symAy ?? 'c'})';
  String get _symLabel {
    final l10n = context.l10n;
    return switch (_symMode) {
      1 => l10n.mirrorChipH,
      2 => l10n.mirrorChipV,
      3 => l10n.mirrorChipBoth,
      _ => l10n.mirrorChip,
    };
  }
  // The resolved half-pixel sums the engine will use (its own clamp mirrored here), or null for
  // a direction that is not mirrored — the overlay, the ghost cursor, and the drag read these.
  int? get _symHAxis => _symH ? _resolveAxis(_symAx, engine.width) : null;
  int? get _symVAxis => _symV ? _resolveAxis(_symAy, engine.height) : null;
  static int _resolveAxis(int? explicit, int extent) {
    final hi = 2 * (extent - 1);
    return (explicit ?? (extent - 1)).clamp(0, hi < 0 ? 0 : hi);
  }
  // Whether the current tool is *in* precision mode right now.
  bool get _isPrecision => _precisionOn.contains(_tool);

  // UI-only action groups: selecting one reveals its row-1 buttons but does not change the
  // engine's draw tool, and the canvas is inert while one is active.
  bool get _isTransformTool => _transformTools.contains(_tool);

  // The Play tool: a selectable playback group (like the transform tools). Its controls — play/pause,
  // prev/next frame, go to frame — live in row-1, and the canvas is inert while it's active.
  bool get _isPlayTool => _tool == 'PlayPause';

  // The Hand tool (ADR 0048): one finger navigates the view. Shell-only, like the Ruler: no
  // engine draw tool, nothing journaled. Its canvas is not inert; it pans and zooms.
  bool get _isHandTool => _tool == 'Hand';

  // The Echo tool (ADR 0049): row-1 holds the strip of recorded operations; a tap on a swatch
  // re-applies it. A UI-only group like the transform tools: no engine draw tool, inert canvas.
  bool get _isEchoTool => _tool == 'Echo';

  // The Mirror tool (ADR 0054): row-1 sets the mirror mode for every mirroring tool, and one
  // finger on the canvas drags the axis. Shell-only: no engine draw tool; it sends SetSymmetry.
  bool get _isMirrorTool => _tool == 'Mirror';

  // The Wrap tool (ADR 0057): row-1 sets which edges wrap for every tool; the canvas is inert.
  // Shell-only: no engine draw tool; it sends SetWrapMode.
  bool get _isWrapTool => _tool == 'Wrap';

  // The Onion tool (ADR 0087): row-1 switches onion skin on and sets how it draws, for every
  // tool; the canvas is inert. Shell-only: no engine draw tool, no verb (engine.setOnion).
  bool get _isOnionTool => _tool == 'Onion';
  bool get _wrapOn => _wrapMode != 0;
  String get _wrapDsl => 'SetWrapMode(${_kSymModeTokens[_wrapMode]})';
  String get _wrapLabel {
    final l10n = context.l10n;
    return switch (_wrapMode) {
      1 => l10n.wrapChipH,
      2 => l10n.wrapChipV,
      3 => l10n.wrapChipBoth,
      _ => l10n.toolWrap,
    };
  }

  // Tools whose canvas is inert (no drawing on tap/drag): the transform action groups, the Play
  // group, Echo and Wrap.
  bool get _isInertCanvasTool => _isTransformTool || _isPlayTool || _isEchoTool || _isWrapTool || _isOnionTool;

  // Freehand selection tools — their drag grows a live marquee preview, so the outline must be
  // re-pulled on every move (unlike paint tools). Excludes the inert SelectLayer. [audit F-9/F-11]
  bool get _isSelectionTool => _tool.startsWith('Select');

  // Off-finger "reticle" mode: dragging moves a cursor (drawn as a screen-space marching-ants
  // overlay) rather than the finger, and an action button effects one operation at a time. This
  // is exactly the active tool being in precision mode.
  bool get _isCursorTool => _isPrecision;

  // Draft tools use the draft flow (drag → adjust the two endpoint handles → commit), not
  // immediate-on-release: the figures (Line/Rect/Ellipse) and the Gradient.
  bool get _isDraftTool => _tool == 'Line' || _tool == 'Shape' || _tool == 'Gradient';
  // Which shape the unified "Shape" tool draws (Ellipse/Triangle/Rectangle); maps to a ToolKind.
  String _shapeKind = 'Rectangle'; // l10n-ignore: engine tool kind
  // Which Airbrush mode is active (Dots/Soft/Mist); stored as the engine ToolKind name the
  // shell grouping resolves to ('Airbrush' = Dots, for journal back-compat). [ADR 0006]
  String _airbrushMode = 'Airbrush'; // l10n-ignore: engine tool kind
  bool get _hasShapeDraft => _shapeA != null && _shapeB != null;

  // The unified "Select" tool's Rect/Oval DRAFT flow: drag → adjust reticles → Commit, like the
  // Shape tool but the payload is a selection (combined Replace/Add/Subtract/Intersect) rather
  // than drawn pixels. The Lasso mode is excluded: it forwards raw pointer events to the engine
  // (the immediate SelectFree path), like the other freehand selection tools.
  bool get _isSelDraftTool =>
      _tool == 'SelectShape' && (_selShapeKind == 'Rectangle' || _selShapeKind == 'Ellipse');
  bool get _hasSelDraft => _selA != null && _selB != null;

  // The Select tool's Poly mode: corners are tapped or dragged into place one by one, any of
  // them can be dragged again, Undo takes the last one back, and Commit (the pill, or a tap on
  // the first corner) sends the whole outline to the engine's SelectPoly as one pointer path.
  bool get _isPolyTool => _tool == 'SelectShape' && _selShapeKind == 'Polygon';
  bool get _hasPolyDraft => _polyPts.isNotEmpty;
  bool get _polyDraftOpen => _isPolyTool && _hasPolyDraft;

  // The Ruler is a pure measurement overlay (no engine tool, no drawing).
  bool get _isRuler => _tool == 'Ruler';
  bool get _hasRuler => _rulerA != null && _rulerB != null;

  // Copy & Paste tool: hosts clipboard ops; a pending paste floats as a movable, semi-transparent
  // draft until committed. `_hasPasteDraft` comes from the engine state JSON.
  bool get _isCopyPaste => _tool == 'CopyPaste';
  // Clipboard swatch (row-1, Copy tool): the clipboard rendered as a ui.Image, cached by the
  // engine's clipboard_gen (bumped on every copy/cut and on document load). -1 = nothing cached.
  ui.Image? _clipImage;
  int _clipImageGen = -1;
  bool _clipFetchInFlight = false;
  bool _hasPasteDraft = false;
  Offset? _pasteDragLast; // last canvas position while dragging the paste draft

  // ---- The Text tool (ADR 0039; editor_page.text.dart). 'Text' is a shell-only tool id: the
  // engine never hears of it, only of the 1-bit mask a laid-out text becomes. `_text` is the
  // open Text Draft (shell state, like the Select marquee: the engine holds just its preview
  // mask). The Font and the typography settings persist editor-wide; the words live in a
  // top-level memory that outlasts this State (see _textWordsMemory).
  bool get _isTextTool => _tool == 'Text';
  // ---- The Emoji tool (ADR 0059; editor_page.emoji.dart). 'Emoji' is a shell-only tool id
  // too: the engine only hears of the color sprite an emoji is. `_emoji` is the open Emoji
  // Draft; the current emoji, the scale and the recents persist editor-wide.
  bool get _isEmojiTool => _tool == 'Emoji';
  // The Curve tool (ADR 0094, editor_page.curve.dart) is shell-only too: `_curve` is the open
  // Curve Draft, and the engine only hears of the finished chain.
  bool get _isCurveTool => _tool == 'Curve';
  CurveShape? _curve;
  // The Draft before each of its changes, with the point then selected: what Undo steps back
  // through. A null shape = before the first point.
  final List<(CurveShape?, int?)> _curveUndo = [];
  int? _curveSel; // the selected point: the Point pill acts on it
  int _curveLast = 0; // the point touched last: its arms show when none is selected
  bool _curveArms = false; // the Arms chip (remembered, ADR 0068)
  _CurveDrag? _curveDrag; // the touch in progress
  // The Curve layer under edit as it was opened (ADR 0095): until the curve is changed, what
  // the engine is told is what the layer holds, digit for digit.
  ({CurveShape shape, String nodes, String chain})? _curveKept;
  bool get _curveDraftOpen => _isCurveTool && _curve != null;
  // Drafts made of points placed one by one: Undo steps back inside them, and there is no Redo,
  // Repeat or History list until they end.
  bool get _pointDraftOpen => _polyDraftOpen || _curveDraftOpen;
  EmojiLibrary? _emojiLib; // null until the bundled emoji have loaded
  String? _emojiId; // the current emoji (EmojiLibrary.ids)
  int _emojiScale = 1;
  List<String> _emojiRecents = const [];
  _EmojiDraft? _emoji;
  // Active canvas gesture: 0 none · 1 a tap that may open a Draft · 2 moving the Draft.
  int _emojiDrag = 0;
  bool _emojiMoved = false;
  Offset? _emojiDownPos;
  PixelFontLibrary? _fontLib; // null until the bundled fonts have loaded
  String? _textFontId;
  PixelFont? _textFont;
  TextAlignX _textAlign = TextAlignX.left;
  int _textLetterSp = 0, _textLineSp = 0;
  int _textSize = 1; // a whole multiple of the Font's Native size (ADR 0080)
  List<String> _textRecents = const [];
  int _textPreviewScale = kFontPreviewScaleDefault; // the font picker's Preview size
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _textFocus = FocusNode(debugLabel: 'text-draft');
  _TextDraft? _text;
  // Live layers (ADR 0064, editor_page.live.dart): what to put back in the tools when the
  // in-place edit of a Live layer ends, and the guard while one is being opened.
  _LiveRestore? _liveRestore;
  bool _liveReopening = false;
  // The active layer's Transform as geometry (ADR 0076), kept by the spec it was read from:
  // the handle painters compare it by identity.
  String? _layerTfSpec;
  FxTransform? _layerTf;
  // The Gradient overlay the open gradient Draft was opened from (ADR 0075): its layer, its
  // place in that layer's Effects, and the tool to give back. Null for every other Draft.
  ({int layer, int index, String tool})? _fxEdit;
  // The Transform box (ADR 0086, editor_page.tfbox.dart): the Transform effect open on the
  // canvas, or null. It counts as the open Draft, though the engine holds none.
  _TfBox? _tf;
  String _textLaidOut = ''; // the words the Draft's layout was last built from
  int? _textLastWrap; // the Wrap width the Wrap chip restores
  // Active canvas gesture: 0 none · 1 starting a Draft (a tap, or a drag sweeping its box) ·
  // 2 moving the Draft · 3 dragging the Wrap-width handle.
  int _textDrag = 0;
  bool _textMoved = false;
  Offset? _textDownPos, _textDragNow; // screen positions of the gesture's start and its latest move
  // The keyboard-up layout (see build): the strips under the text field give their room to the
  // keyboard. `_belowTextBarKey` wraps those strips so their height can be read back; the latch
  // holds the layout from the moment the rising keyboard is taller than them until the falling
  // keyboard is shorter again, whether or not the Draft is still open.
  final GlobalKey _belowTextBarKey = GlobalKey();
  double? _belowTextBarH;
  bool _belowMeasuredInLandscape = false;
  bool _typingLatch = false, _wasTyping = false;
  double? _normalCanvasH; // the canvas box's height in the ordinary layout

  // Move tool draft: dragging the selected pixels (or the layer/move-group, with no selection) lifts
  // them into a relocatable, semi-transparently washed draft, committed via row-1. The draft begins
  // on the first drag MOVEMENT (a tap does nothing). `_hasMoveDraft` comes from the engine state JSON
  // ("move_draft" rect). The mask-only sub-mode (`_moveSelectionMode`) stays immediate.
  bool _hasMoveDraft = false;
  bool get _isMoveDrafting => _tool == 'Move' && !_moveSelectionMode;
  Offset? _moveDragLast; // last canvas position while dragging the move draft
  bool _moveDraftStarted = false; // whether this drag has begun the draft yet (begin on first move)

  // Rotate tool: 90°/180° act on the active layer (or the selected pixels). The "Angle" mode opens a
  // free-angle draft — the involved pixels show a semitransparent preview with a drag handle until
  // Commit. `_hasRotateDraft`/`_rotDraftRect`/`_rotDraftAngle` come from the engine state JSON
  // ("rotate_draft"). The whole-canvas rotation lives in the timeline ☰ menu instead.
  bool _hasRotateDraft = false;
  Rect? _rotDraftRect; // the box the draft turns about, canvas pixels (pre-rotation), clamped to the canvas
  Offset? _rotDraftPivot; // the engine's pivot in canvas pixels: the UNclamped box's center (ADR 0070)
  double _rotDraftAngle = 0; // current draft angle (radians, clockwise)
  bool _rotateDragging = false; // a finger is currently dragging the rotate handle
  Offset _rotDraftOff = Offset.zero; // whole-pixel drag-to-move offset (JSON "rotate_draft".ox/oy)
  Offset? _rotDraftMoveLast; // canvas pos while dragging the draft body (move mode)
  bool get _isRotateHandleActive => _tool == 'Rotate' && _hasRotateDraft;
  // Handle geometry in the painter's cell-index space (sc() adds +0.5 to reach the cell center, so
  // the geometric pivot is pivot − 0.5), shifted by the drag-to-move offset so the handle follows
  // the moved draft. The center is the engine's pivot: the middle of the selection, or of what is
  // drawn on the layer or frame (ADR 0070). The handle's arm is half the box's width, so at angle
  // 0 the reticle sits on the box's right border (see _rotDraftReticle).
  Offset get _rotDraftCenter {
    final p = _rotDraftPivot ?? _rotDraftRect!.center;
    return Offset(p.dx - 0.5 + _rotDraftOff.dx, p.dy - 0.5 + _rotDraftOff.dy);
  }
  Offset get _rotDraftCorner =>
      Offset(_rotDraftRect!.right - 1 + _rotDraftOff.dx, _rotDraftRect!.bottom - 1 + _rotDraftOff.dy);

  // Resize tool: ½×/2× act instantly; the "Scale" mode opens a free-scale draft — the involved
  // pixels show a semitransparent preview with a corner knob until Commit.
  // `_hasResizeDraft`/`_resizeDraftRect`/`_resizeSx`/`_resizeSy` come from the engine state JSON
  // ("scale_draft"). The engine verb is Scale (ScaleDraft*/ScaleLayer/ScaleFrame).
  bool _hasResizeDraft = false;
  Rect? _resizeDraftRect; // the box the draft scales about, canvas pixels (pre-scale)
  Offset? _resizeDraftPivot; // the engine's pivot in canvas pixels: that box's center (ADR 0070)
  double _resizeSx = 1.0, _resizeSy = 1.0; // current draft factors
  bool _resizeDragging = false; // a finger is currently dragging the corner knob
  bool _resizeLockRatio = true; // uniform scaling by default; unlock for X/Y stretch
  Offset _resizeDraftOff = Offset.zero; // whole-pixel drag-to-move offset (JSON "scale_draft".ox/oy)
  Offset? _resizeDraftMoveLast; // canvas pos while dragging the draft body (move mode)
  bool get _isResizeHandleActive => _tool == 'Resize' && _hasResizeDraft;
  // Same cell-index-space convention as _rotDraftCenter (sc() adds +0.5 to reach cell centers),
  // shifted by the drag-to-move offset so the outline + knob follow the moved draft.
  // The center is the engine's pivot: the middle of the selection, or of what is drawn (ADR 0070).
  Offset get _resizeDraftCenter {
    final p = _resizeDraftPivot ?? _resizeDraftRect!.center;
    return Offset(p.dx - 0.5 + _resizeDraftOff.dx, p.dy - 0.5 + _resizeDraftOff.dy);
  }

  // Whether ANY draft is pending — drives the Commit pill over the canvas's bottom-left
  // corner. Mirrors the per-tool guards in _commitActiveDraft/_cancelActiveDraft; at most one draft
  // can exist at a time because every tool switch cancels the outgoing tool's draft.
  bool get _hasAnyDraft =>
      _tf != null ||
      (_isDraftTool && _hasShapeDraft) ||
      (_isSelDraftTool && _hasSelDraft) ||
      (_isPolyTool && _hasPolyDraft) ||
      (_isCopyPaste && _hasPasteDraft) ||
      (_isTextTool && _text != null) ||
      (_isEmojiTool && _emoji != null) ||
      _curveDraftOpen ||
      (_tool == 'Move' && _hasMoveDraft) ||
      _hasStrokeDraft ||
      (_tool == 'Rotate' && _hasRotateDraft) ||
      (_tool == 'Resize' && _hasResizeDraft) ||
      (_tool == 'HsvShift' && _hasHsvDraft) ||
      (_tool == 'BrightnessContrast' && _hasBcDraft) ||
      (_tool == 'Levels' && _hasLevelsDraft);

  // A non-identity pending HSV / Brightness-Contrast / Levels adjustment is that tool's draft: it
  // exists as a display-only engine preview, and the Commit pill bakes (Commit = the old Apply) or
  // resets it to identity.
  bool get _hasHsvDraft => _hsvH != 0 || _hsvS != 0 || _hsvV != 0;
  bool get _hasBcDraft => _bcBright != 0 || _bcContrast != 0;
  bool get _hasLevelsDraft => _lvLow != 0 || _lvGammaTh != 1000 || _lvHigh != 255;

  /// The engine exists and has not been freed: false when it failed to load, and from dispose()
  /// on. `_send` and every direct engine call are gated on it, so a call that arrives after the
  /// unmount is dropped instead of reaching a freed session.
  bool get _engineReady => _error == null && !_engineFreed;

  // ---- Physical keyboard (DESIGN.md; ADR 0009): the Command registry, the default Binding
  // table, and the EditorAccess adapter the EditorKeyboard dispatcher drives. All fixed
  // defaults in v1; phase 6.B swaps _keyboardBindings for the stored/merged table.
  late final _EditorKeyboardHost _keyboardHost = _EditorKeyboardHost(this);
  final List<CommandDef> _keyboardCommands = buildCommands();
  // Defaults at construction; _initPersistence swaps in the stored/merged table (fail-soft).
  BindingTable _keyboardBindings = defaultBindings();

  @override
  void initState() {
    super.initState();
    // The ants timer starts stopped; _syncAntsAnimation() runs it only while marching ants
    // are actually on screen (a selection/eraser outline, the cursor footprint, or a
    // selection draft). [audit][battery F2]
    // Every field still holds its default here: what Reset tool settings goes back to.
    _toolDefaultsJson = encodeToolSettings(_toolSettingsMap());
    _gradExtraDefaults = List.of(_gradExtra);
    _toolPrefsLoading = _loadToolOrder();
    _textCtrl.addListener(_onTextChanged);
    _initTextTool();
    _initEmojiTool();
    try {
      engine = Engine(64, 64);
      _send('SelectTool(Pencil)');
      _refreshState();
      _redraw();
    } catch (e) {
      _error = '$e';
    }
    WidgetsBinding.instance.addObserver(this); // autosave-flush on app background (Android OS-kill)
    // Resolve the local library, silently restore the last drawing (or start a fresh one), wire
    // autosave, and consume any pending Club "Edit in Makapix" request. Async; the default 64×64
    // doc shows until the restore swaps in. See editor_page.persistence.dart.
    _initPersistence();
  }

  // Run the marching-ants clock only while something animated is on screen: the committed selection
  // / eraser outline (`_outlineEdges`), the precision cursor footprint (`_isCursorTool`), or a
  // selection draft. The `??=` keeps a repeated call from resetting the period mid-tick, and the
  // phase value itself is never reset (a reset would freeze the ants). Idempotent — safe to call
  // from build() and from per-move edge updates. [audit][battery F2]
  void _syncAntsAnimation() {
    final antsOnScreen =
        _outlineEdges.isNotEmpty ||
        _isCursorTool ||
        (_isSelDraftTool && _hasSelDraft) ||
        (_isPolyTool && _hasPolyDraft);
    if (antsOnScreen) {
      _antTimer ??= Timer.periodic(const Duration(milliseconds: 175), (_) {
        _antPhase.value = (_antPhase.value + 1) & 3; // 700 ms period / 4 phases
      });
    } else {
      _antTimer?.cancel();
      _antTimer = null;
    }
  }

  // Dispose and drop every cached film-roll / layer thumbnail (and clear the in-flight guards).
  // Called on teardown AND on every document switch: the caches are keyed by frame/layer index, so
  // after loading a different drawing index 0's cached image is stale — it would be painted for one
  // frame before the content-hash mismatch regenerates it, and the previous document's ui.Images
  // would sit resident until evicted. Clearing on switch fixes both. [audit]
  void _resetThumbCaches() {
    for (final t in _frameThumbs.values) {
      t.img.dispose();
    }
    _frameThumbs.clear();
    _thumbInFlight.clear();
    for (final t in _layerThumbs.values) {
      t.img.dispose();
    }
    _layerThumbs.clear();
    _layerThumbInFlight.clear();
    // The clipboard swatch cache follows the same lifecycle (the engine bumps clipboard_gen on
    // load, so a stale image would be refetched anyway — this just frees it promptly).
    _clipImage?.dispose();
    _clipImage = null;
    _clipImageGen = -1;
  }

  /// The keyboard "Delete frame" command's second-press arm (ADR 0022; the sheet buttons carry
  /// their own inside [TapAgainDeleteButton]). Keyed by frame index; `_send` disarms it.
  final _frameDeleteArm = TapAgainArm();

  // Every settings change in the editor goes through setState, so this is the one place that
  // books a save of the remembered tool settings (ADR 0068).
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _touchToolSettings();
    _pageTick.value++;
  }

  @override
  void dispose() {
    // The settings as they stand, so a pillar switch never loses the last second of changes.
    _toolPrefsTimer?.cancel();
    _toolPrefsTimer = null;
    _saveToolSettingsNow();
    _frameDeleteArm.dispose();
    _playTicker?.dispose(); // legal while active; must precede super.dispose (mixin asserts)
    _viewTicker?.dispose();
    _playTimer?.cancel(); // the timer half of the hybrid playback clock [battery R3]
    WidgetsBinding.instance.removeObserver(this);
    // Flush the in-progress drawing to disk before the engine is freed so it survives this unmount
    // (Club switch) AND any later crash. flushNow() serializes + builds metadata SYNCHRONOUSLY (so
    // the async write below never touches the freed engine); stop() then cancels the timer and lets
    // that write complete. Replaces the old in-memory EditorSession snapshot.
    // [G-42] The write-ahead marker must land BEFORE the recorder detaches, so the detach is
    // chained onto the flush's own future rather than racing it. [G-41] The whole teardown runs
    // under the drawing folder's single-writer lock, so the next editor mount cannot read or
    // re-anchor underneath these writes.
    final teardownId = _drawingId;
    // A large document is snapshotted here and encoded in the background instead: on this thread it
    // would freeze the switch for seconds, and Android ends an app that stops answering for ten.
    final Future<void>? teardownFlush;
    if (_engineReady && _heavyDocument) {
      teardownFlush = _autosave?.finishInBackground();
    } else {
      teardownFlush = _engineReady ? _autosave?.flushNow() : null;
      _autosave?.stop();
    }
    // The journal's lines were captured synchronously as strings at record() time, so this
    // fire-and-forget drain never touches the engine. The flushNow above already routed the
    // final marker through preWrite; this catches lines recorded since the last autosave delta.
    final teardownJournal = _journal;
    _journal = null;
    if (teardownId != null) {
      _withFolderLock(teardownId, () async {
        if (teardownFlush != null) await teardownFlush;
        teardownJournal?.detachSoon();
      });
    } else {
      teardownJournal?.detachSoon();
    }
    _antTimer?.cancel();
    _antPhase.dispose();
    _resetThumbCaches();
    _imageVN.value?.dispose(); // release the composited canvas image before the notifier [F-10]
    _imageVN.dispose();
    _overlayVN.dispose();
    _playheadVN.dispose();
    _filmCtrl.dispose();
    _layerStripCtrl.dispose();
    _optionsRowCtrl.dispose();
    _paletteStripCtrl.dispose();
    _pageTick.dispose();
    _toolGridCtrl.dispose();
    _textCtrl.dispose();
    _textFocus.dispose();
    if (_engineReady) {
      engine.dispose();
      _engineFreed = true;
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A backgrounded app stops producing frames but the play Ticker's clock keeps elapsing,
    // so resuming would leap the animation forward by the whole background span: auto-pause
    // instead. `inactive` (permission prompts, the notification shade) deliberately does NOT
    // pause; the _playing guard makes Android's hidden→paused walk idempotent.
    if (_playing &&
        (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)) {
      _pause();
    }
    // The ants Timer, unlike a muted Ticker, keeps firing while backgrounded — stop it and
    // let the resume path re-arm it to whatever is on screen. [battery F2]
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _antTimer?.cancel();
      _antTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      _syncAntsAnimation();
    }
    // Android can kill a backgrounded app with no further callback, so flush the moment we lose
    // foreground. flushNow() serializes synchronously; the write finishes in the background.
    // Android walks resumed→inactive→hidden→paused on a single backgrounding — the debounce
    // keeps that walk from serializing the whole document three times back-to-back (flushNow
    // itself already skips the WRITE when nothing changed). [battery F11]
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _saveToolSettingsNow(); // Android can kill a backgrounded app with no further callback
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastLifecycleFlushMs > 2000) {
        _lastLifecycleFlushMs = now;
        final autosave = _autosave;
        if (autosave != null && _heavyDocument) {
          // Off this thread: a small phone takes ten seconds over a full drawing, and Android then
          // ends the app for not answering. The process lives on long enough to finish.
          if (!autosave.isSettled) unawaited(autosave.saveInBackground());
        } else {
          autosave?.flushNow();
        }
      }
      // The 5 s autosave timer buys nothing while backgrounded (the flush above captured the
      // state); `inactive` keeps it — the app is still visible. [battery F12]
      if (state != AppLifecycleState.inactive) _autosave?.pause();
    } else if (state == AppLifecycleState.resumed) {
      _autosave?.resume();
    }
  }

  @override
  Widget build(BuildContext context) {
    // club → editor bridge: when the Club UI requests an edit, load it.
    ref.listen<ClubEditRequest?>(pendingClubEditProvider, (prev, next) {
      if (next != null) _consumeClubEdit(next);
    });
    // Start/stop the marching-ants clock to match what's on screen (catch-all for every
    // setState-driven change: selection, tool switch, draft). Side-effect-free re controller
    // listeners — it never markNeedsBuild, so no rebuild loop. [audit]
    _syncAntsAnimation();
    if (!_engineReady) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
                // l10n-ignore: a developer message; only a desktop build without its engine library sees it
                'Engine load failed:\n$_error\n\nBuild the DLL with:\n  cargo build -p makapix-ffi --release',
                textAlign: TextAlign.center),
          ),
        ),
      );
    }
    final layers = _layerList();
    // No top bar: the frame film-strip (with its leading ☰ menu) is the topmost area. SafeArea
    // keeps it clear of the status bar (and of landscape notches via its side insets); the bottom
    // inset is handled by the tooltip band. The body arrangement follows the viewport aspect —
    // a pure function of size, so desktop resizes and iPad Split View behave like rotations.
    final landscape = editorUsesLandscape(MediaQuery.sizeOf(context));
    // While the on-screen keyboard is up for a Text Draft, the strips under the text field give
    // their room to the keyboard; closing the keyboard brings them back with the Draft still
    // open (docs/text-tool/DESIGN.md "Typing").
    //
    // The canvas is drawn to fit its box, so any jump in the box's height is a visible zoom.
    // The swap is therefore made at the one moment it changes nothing: when the keyboard is
    // exactly as tall as the strips it replaces. Below that height the keyboard simply slides
    // over them (the Scaffold no longer resizes for it); above it, the strips are gone and the
    // layout is padded by the keyboard's height. The canvas box then only ever shrinks or grows
    // smoothly with the keyboard — it never collapses and springs back, which is what a commit
    // used to do: the Draft closed, every strip returned at once while the keyboard was still
    // up, and the canvas was squeezed to a sliver for the length of the keyboard's exit.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final strips = _belowTextBarKey.currentContext?.findRenderObject();
    if (strips is RenderBox && strips.hasSize && strips.size.height > 0) {
      _belowTextBarH = strips.size.height;
      _belowMeasuredInLandscape = landscape;
    }
    final below = (_belowTextBarH != null && _belowMeasuredInLandscape == landscape)
        ? _belowTextBarH!
        : (landscape ? 32.0 : 220.0); // before the first measurement: a typical height
    if (keyboard <= below) {
      _typingLatch = false;
    } else if (_text != null) {
      _typingLatch = true;
    }
    final typing = _typingLatch;
    if (!typing && !_wasTyping && keyboard == 0 && _text == null && _lastCanvasBox != null) {
      _normalCanvasH = _lastCanvasBox!.height;
    }
    _wasTyping = typing;
    // On a short screen the keyboard would leave the canvas almost no room: there, and only
    // there, the frame and layer strips step aside too (one jump, instead of an unusable canvas).
    final tight = typing && !landscape && (_normalCanvasH ?? 400) + below - keyboard - 56 < 180;
    return Scaffold(
      resizeToAvoidBottomInset: false, // the keyboard-up layout above does this by hand
      body: SafeArea(
        bottom: false,
        child: EditorKeyboard(
          access: _keyboardHost,
          commands: _keyboardCommands,
          bindings: _keyboardBindings,
          child: landscape
              ? _buildLandscapeBody(layers, keyboard: typing ? keyboard : null)
              : _buildPortraitBody(layers, keyboard: typing ? keyboard : null, tight: tight),
        ),
      ),
    );
  }

  // ClipRect so a zoomed canvas can't paint outside its region (the CustomPaint draws the
  // scaled image past its box otherwise) — it stays behind the film-strip and bottom rows.
  // The canvas pills (CONTEXT.md) float over the canvas area, ABOVE the canvas Listener, so
  // their taps never fall through and start a draw gesture beneath them: the Selection pill on
  // the bottom-right, the Commit pill (cancel/commit of the pending draft) on the bottom-left,
  // and the Constrain pill (ADR 0050) on the top-left. The Frame pill (ADR 0084) goes wherever
  // the artist drags it, so it sits UNDER the three fixed ones: dropped onto a corner, it never
  // covers the pill that belongs there.
  Widget _buildCanvasStack() {
    return ClipRect(
      child: Stack(fit: StackFit.expand, children: [
        _buildCanvas(),
        if (_framePillVisible) Positioned.fill(child: _framePillLayer()),
        if (_selectionEdges.isNotEmpty) Positioned(right: 10, bottom: 10, child: _selectionPill()),
        if (_hasAnyDraft) Positioned(left: 10, bottom: 10, child: _commitPill()),
        if (_constrainPillVisible) Positioned(left: 10, top: 10, child: _constrainPill()),
        if (_curvePillPoint case final i?) Positioned(right: 10, top: 10, child: _pointPill(i)),
      ]),
    );
  }

  // [keyboard] non-null = the keyboard-up layout (see build): its height replaces the strips
  // under the text field. [tight] also drops the frame and layer strips (short screens only).
  Widget _buildPortraitBody(List<dynamic> layers, {double? keyboard, bool tight = false}) {
    return Column(
      children: [
        if (!tight) _buildFilmRoll(), // frame film-strip + ☰ menu — the topmost area
        Expanded(child: _buildCanvasStack()),
        const Divider(height: 1),
        if (!tight) _buildLayers(layers), // layers film-strip, directly above the tool options
        _buildToolOptions(), // row-1
        if (_text != null) _buildTextBar(), // the Text Draft's field, right above the keyboard
        if (keyboard != null)
          SizedBox(height: keyboard)
        else
          Column(key: _belowTextBarKey, mainAxisSize: MainAxisSize.min, children: [
            if (!_paletteRowHidden) _buildPalette(), // row-2 (ADR 0090: can be hidden)
            _buildToolBar(), // row-3 (also holds the pinned Undo/Redo)
            _buildTooltipBand(context),
          ]),
      ],
    );
  }

  // Landscape: the horizontal bands become vertical panels flanking the canvas —
  // frames · palette | canvas / tool options / tooltip | layers · tools.
  Widget _buildLandscapeBody(List<dynamic> layers, {double? keyboard}) {
    return Row(
      children: [
        _buildFilmRoll(axis: Axis.vertical), // frames + ☰ menu, outermost left
        if (!_paletteRowHidden) _buildPalette(axis: Axis.vertical), // row-2, beside the canvas
        Expanded(
          child: Column(
            children: [
              Expanded(child: _buildCanvasStack()),
              const Divider(height: 1),
              _buildToolOptions(), // row-1 stays horizontal, under the canvas
              if (_text != null) _buildTextBar(),
              if (keyboard != null)
                SizedBox(height: keyboard)
              else
                KeyedSubtree(key: _belowTextBarKey, child: _buildTooltipBand(context, compact: true)),
            ],
          ),
        ),
        _buildLayers(layers, axis: Axis.vertical), // right of the canvas
        _buildToolBar(axis: Axis.vertical), // row-3, outermost right
      ],
    );
  }
}
