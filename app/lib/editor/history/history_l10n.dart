// Translated names of the History list's steps (ADR 0063), keyed by the engine's operation
// code (`history::Op::code`). The code is an engine identifier and is never shown. Most
// names are the tool's or the command's own, so a step reads as the control that made it.
// l10n-ignore-file: the string keys below are engine operation codes, not display text.
import 'package:makapix_club/l10n/l10n.dart';

typedef _Msg = String Function(AppLocalizations l);

const Map<String, _Msg> _names = {
  'edit': _edit,
  'pencil': _pencil,
  'brush': _brush,
  'airbrush': _airbrush,
  'eraser': _eraser,
  'bucket': _bucket,
  'gradient': _gradient,
  'dodge': _dodge,
  'burn': _burn,
  'blur': _blur,
  'move': _move,
  'line': _line,
  'curve': _curve,
  'rectangle': _rectangle,
  'ellipse': _ellipse,
  'triangle': _triangle,
  'text': _text,
  'emoji': _emoji,
  'select': _select,
  'paste': _paste,
  'cut': _cut,
  'clear': _clear,
  'outline': _outline,
  'replace_color': _replaceColor,
  'palettize': _palettize,
  'hsv': _hsv,
  'brightness_contrast': _brightness,
  'levels': _levels,
  'invert': _invert,
  'flip': _flip,
  'rotate': _rotate,
  'scale': _scale,
  'canvas_size': _canvasSize,
  'scale_image': _scaleImage,
  'crop': _crop,
  'import': _import,
  'add_layer': _addLayer,
  'delete_layer': _deleteLayer,
  'duplicate_layer': _duplicateLayer,
  'merge_layers': _mergeLayers,
  'reorder_layers': _reorderLayers,
  'layer_settings': _layerSettings,
  'copy_to_frames': _copyToFrames,
  'add_frame': _addFrame,
  'delete_frame': _deleteFrame,
  'duplicate_frame': _duplicateFrame,
  'reorder_frames': _reorderFrames,
  'frame_duration': _frameDuration,
  'frame_visibility': _frameVisibility,
  'effects': _effects,
  'apply_effects': _applyEffects,
  'rasterize': _rasterize,
};

/// Every operation code that has a name (history_l10n_test.dart checks it against the
/// engine's list).
Iterable<String> get historyOpCodes => _names.keys;

/// The name of the step whose operation code is [code]. A code this build does not know
/// (an engine newer than the shell) reads as the generic step, never as the raw code.
String historyOpName(AppLocalizations l, String code) => (_names[code] ?? _edit)(l);

// Const maps cannot hold closures, so each message gets a top-level tear-off.
String _edit(AppLocalizations l) => l.historyOpEdit;
String _pencil(AppLocalizations l) => l.toolPencil;
String _brush(AppLocalizations l) => l.toolBrush;
String _airbrush(AppLocalizations l) => l.toolAirbrush;
String _eraser(AppLocalizations l) => l.toolEraser;
String _bucket(AppLocalizations l) => l.toolFill;
String _gradient(AppLocalizations l) => l.toolGradient;
String _dodge(AppLocalizations l) => l.toolDodge;
String _burn(AppLocalizations l) => l.toolBurn;
String _blur(AppLocalizations l) => l.toolBlur;
String _move(AppLocalizations l) => l.toolMove;
String _line(AppLocalizations l) => l.toolLine;
String _curve(AppLocalizations l) => l.toolCurve;
String _rectangle(AppLocalizations l) => l.optRectangle;
String _ellipse(AppLocalizations l) => l.optEllipse;
String _triangle(AppLocalizations l) => l.optTriangle;
String _text(AppLocalizations l) => l.toolText;
String _emoji(AppLocalizations l) => l.toolEmoji;
String _select(AppLocalizations l) => l.toolSelect;
String _paste(AppLocalizations l) => l.optPaste;
String _cut(AppLocalizations l) => l.optCut;
String _clear(AppLocalizations l) => l.optClear;
String _outline(AppLocalizations l) => l.toolOutline;
String _replaceColor(AppLocalizations l) => l.replaceColorTitle;
String _palettize(AppLocalizations l) => l.historyOpPalettize;
String _hsv(AppLocalizations l) => l.toolHsv;
String _brightness(AppLocalizations l) => l.toolBrightness;
String _levels(AppLocalizations l) => l.toolLevels;
String _invert(AppLocalizations l) => l.toolInvert;
String _flip(AppLocalizations l) => l.toolFlip;
String _rotate(AppLocalizations l) => l.toolRotate;
String _scale(AppLocalizations l) => l.toolResize;
String _canvasSize(AppLocalizations l) => l.resizeCanvasTitle;
String _scaleImage(AppLocalizations l) => l.scaleImageTitle;
String _crop(AppLocalizations l) => l.cropCanvasTitle;
String _import(AppLocalizations l) => l.importAction;
String _addLayer(AppLocalizations l) => l.editorAddLayer;
String _deleteLayer(AppLocalizations l) => l.layerDelete;
String _duplicateLayer(AppLocalizations l) => l.editorDuplicateLayer;
String _mergeLayers(AppLocalizations l) => l.historyOpMergeLayers;
String _reorderLayers(AppLocalizations l) => l.historyOpReorderLayers;
String _layerSettings(AppLocalizations l) => l.cmdLayerOptions;
String _copyToFrames(AppLocalizations l) => l.historyOpCopyToFrames;
String _addFrame(AppLocalizations l) => l.editorAddFrame;
String _deleteFrame(AppLocalizations l) => l.frameDelete;
String _duplicateFrame(AppLocalizations l) => l.cmdDuplicateFrame;
String _reorderFrames(AppLocalizations l) => l.historyOpReorderFrames;
String _frameDuration(AppLocalizations l) => l.durationPageTitle;
String _frameVisibility(AppLocalizations l) => l.historyOpFrameVisibility;
String _effects(AppLocalizations l) => l.historyOpEffects;
String _applyEffects(AppLocalizations l) => l.historyOpApplyEffects;
String _rasterize(AppLocalizations l) => l.historyOpRasterize;
