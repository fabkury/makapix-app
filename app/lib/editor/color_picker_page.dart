import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/layout.dart';
import 'color_derive.dart';
import 'widgets/geared_slider.dart';
import 'widgets/painters.dart';

// Picker-area geometry. The square takes whatever fits beside the fixed-width hue ramp, capped
// so the sliders below stay within reach, and floored so a degenerate window still shows
// something grabbable. Sizing is MediaQuery-driven and computed in build().
const double _kHueW = 26, _kGap = 8;
const double _kMaxSq = 280, _kMinSq = 96;
// The ring that marks the current color on the square and on the wheel. It is filled with the
// color and large enough to read at a glance (user request, 2026-12-05).
const double _kRingR = 12;
// The page's content padding. The painters draw their markers past the paint bounds (the ring
// is r=12 with a 4px stroke at a clamped center; a bar marker overhangs 2px per side); the
// padding is part of the scroll content, so it is also the slack that keeps a marker at an
// extreme from being clipped.
const double _kPagePad = 16;
// The widest the stacked controls grow on a tablet or desktop window.
const double _kControlsMaxW = 520;
// Landscape: the picker area sits left, every other control in a scrolling pane on the right.
// The pane needs this much width to be usable; a narrower window keeps the stacked layout.
const double _kMinPaneW = 280;

// The sources strip's swatch size and spacing (Primary / Prev / palette lane).
const double _kSourceSz = 28, _kSourceGap = 6;

// Which trio of sliders is shown; the choice is a lasting user preference.
const String kColorPickerModePref = 'editor.colorPickerMode_v1';
// The harmony kind the Harmonies strip shows: a lasting preference too.
const String kColorPickerHarmonyPref = 'editor.colorPickerHarmony_v1';

// Which coarse picker the picker area shows: a lasting preference too.
const String kColorPickerStylePref = 'editor.colorPickerStyle_v1';

enum _ColorFieldMode { rgb, hsv }

/// The two coarse pickers. [square]: Saturation×Value square beside a hue ramp. [wheel]: a disc
/// (angle = hue, radius = saturation) beside a brightness bar.
enum _PickerStyle { square, wheel }

// The page's sliders are geared lighter than the row-1 house 6×: their tracks are page-wide, so
// 6× made crossing a range a chore (user decision 2026-12-04). Hue keeps the house ratio: 360
// steps on the same track need the finer hand.
const double kColorSliderGearRatio = 4.0;

// The row the arrow keys nudge: one of the three model rows, or alpha.
const int _kAlphaRow = 3;

/// The color picker page: a coarse picker for fast picking (a Saturation×Value square with a hue
/// ramp beside it, or a hue wheel with a brightness bar: the user's choice, remembered), then
/// one geared slider and one typed field for every number (the selected model's
/// three channels and alpha), a hex field, and colors derived from the pick (a shade ramp and
/// harmonies). Every slider is the house [GearedSlider]: drag-only, geared down (4:1; 6:1 for hue), with its track
/// painted in the colors it would produce.
///
/// On the square and on the wheel a drag is **off-finger**: the color moves by as much as the
/// finger does, from where it was, so the finger never has to cover the color being picked. A
/// tap still puts the color at the tapped point. The two bars follow the finger directly.
///
/// This page is the editor's one color-picking contract: every editable color (the primary,
/// a gradient stop, a palette slot, anything added later) opens it, and it always offers the
/// known colors as one-tap **sources** — the [primary], the [previous] primary (the X swap
/// partner), and the active [palette] — so "set this color TO the primary" is chip → Primary
/// → OK from anywhere, with no per-target UI. A source tap only sets the working color; OK
/// commits (the route pops with the color), Back discards (the route pops with null).
/// Pass [primary] as null when the page is picking the primary itself (a "Primary" source
/// would be a no-op there); [previous] and [palette] stay useful in that case.
///
/// Desktop keys: Enter confirms, Esc cancels, Left/Right nudge the row touched last by one
/// unit (ten with Shift), Up/Down move to the neighboring row.
class ColorPickerPage extends StatefulWidget {
  final Color initial;
  final Color? primary;
  final Color? previous;
  final List<Color> palette;
  const ColorPickerPage({
    super.key,
    required this.initial,
    this.primary,
    this.previous,
    this.palette = const [],
  });
  @override
  State<ColorPickerPage> createState() => _ColorPickerPageState();
}

class _ColorPickerPageState extends State<ColorPickerPage> {
  double h = 0, s = 0, v = 0, a = 255;
  _ColorFieldMode _mode = _ColorFieldMode.rgb;
  _PickerStyle _style = _PickerStyle.square;
  // Where the finger was at the last step of a drag on the square or the wheel.
  Offset? _dragLast;
  int _activeRow = 0;
  // The color the shade ramp and the harmonies are built from. It follows every edit EXCEPT a
  // tap on one of those derived swatches, so the strips hold still while they are explored
  // (tap a shade, tap another, tap the base again).
  late Color _anchor;
  HarmonyKind _harmony = HarmonyKind.analogous;
  final FocusNode _pageFocus = FocusNode(debugLabel: 'colorPickerPage');
  late final TextEditingController _hexCtrl,
      _rCtrl,
      _gCtrl,
      _bCtrl,
      _hCtrl,
      _sCtrl,
      _vCtrl,
      _aCtrl;

  @override
  void initState() {
    super.initState();
    final c = HSVColor.fromColor(widget.initial);
    h = c.hue;
    s = c.saturation;
    v = c.value;
    a = (widget.initial.a * 255).round().toDouble();
    _anchor = widget.initial;
    _hexCtrl = TextEditingController();
    _rCtrl = TextEditingController();
    _gCtrl = TextEditingController();
    _bCtrl = TextEditingController();
    _hCtrl = TextEditingController();
    _sCtrl = TextEditingController();
    _vCtrl = TextEditingController();
    _aCtrl = TextEditingController();
    _syncFromColor();
    _loadModePref();
  }

  // The RGB/HSV choice is a lasting preference, not per-page state. Worst case for
  // the async load is one frame of the RGB default before a stored HSV arrives.
  Future<void> _loadModePref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final hsv = prefs.getString(kColorPickerModePref) == _ColorFieldMode.hsv.name;
      final stored = prefs.getString(kColorPickerHarmonyPref);
      final kind = HarmonyKind.values.where((k) => k.name == stored).firstOrNull;
      final wheel = prefs.getString(kColorPickerStylePref) == _PickerStyle.wheel.name;
      if (hsv || wheel || (kind != null && kind != _harmony)) {
        setState(() {
          if (hsv) _mode = _ColorFieldMode.hsv;
          if (wheel) _style = _PickerStyle.wheel;
          _harmony = kind ?? _harmony;
        });
      }
    } catch (_) {
      // No prefs (or a bad value): keep the RGB default.
    }
  }

  void _setMode(_ColorFieldMode m) {
    if (m == _mode) return;
    setState(() => _mode = m);
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setString(kColorPickerModePref, m.name))
          .catchError((_) => true),
    );
  }

  void _setStyle(_PickerStyle st) {
    if (st == _style) return;
    _unfocus();
    setState(() => _style = st);
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setString(kColorPickerStylePref, st.name))
          .catchError((_) => true),
    );
  }

  void _setHarmony(HarmonyKind k) {
    if (k == _harmony) return;
    _unfocus();
    setState(() => _harmony = k);
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setString(kColorPickerHarmonyPref, k.name))
          .catchError((_) => true),
    );
  }

  @override
  void dispose() {
    for (final c in [
      _hexCtrl,
      _rCtrl,
      _gCtrl,
      _bCtrl,
      _hCtrl,
      _sCtrl,
      _vCtrl,
      _aCtrl,
    ]) {
      c.dispose();
    }
    _pageFocus.dispose();
    super.dispose();
  }

  Color get _color => HSVColor.fromAHSV(a / 255, h, s, v).toColor();
  int get _r => (_color.r * 255).round();
  int get _g => (_color.g * 255).round();
  int get _b => (_color.b * 255).round();

  String get _hex {
    String two(int x) => x.toRadixString(16).padLeft(2, '0');
    final base = '${two(_r)}${two(_g)}${two(_b)}';
    return (a.round() < 255 ? '$base${two(a.round())}' : base).toUpperCase();
  }

  // Every edit goes through here: apply [change], re-anchor the derived strips (unless the edit
  // IS a derived swatch), and push the color into the text fields. `skip*` leaves the group
  // the user is actively typing in untouched, so the caret doesn't jump while editing it.
  void _edit(
    VoidCallback change, {
    bool keepAnchor = false,
    bool skipRgb = false,
    bool skipHsv = false,
    bool skipAlpha = false,
  }) {
    setState(() {
      change();
      if (!keepAnchor) _anchor = _color;
    });
    _syncFromColor(skipRgb: skipRgb, skipHsv: skipHsv, skipAlpha: skipAlpha);
  }

  void _syncFromColor({
    bool skipRgb = false,
    bool skipHsv = false,
    bool skipAlpha = false,
  }) {
    _hexCtrl.text = _hex;
    if (!skipRgb) {
      _rCtrl.text = _r.toString();
      _gCtrl.text = _g.toString();
      _bCtrl.text = _b.toString();
    }
    if (!skipHsv) {
      _hCtrl.text = h.round().toString();
      _sCtrl.text = (s * 100).round().toString();
      _vCtrl.text = (v * 100).round().toString();
    }
    if (!skipAlpha) _aCtrl.text = a.round().toString();
  }

  // Take an RGB triple as the color. A gray has no hue and black has no saturation either:
  // keep the ones already set, so dragging a channel through gray (or to black) does not snap
  // the square to red and lose where the user was.
  void _setRgb(int r, int g, int b) {
    final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
    if (hsv.value > 0) {
      s = hsv.saturation;
      if (hsv.saturation > 0) h = hsv.hue;
    }
    v = hsv.value;
  }

  // ---- the slider rows ----

  double _rowMax(int row) => row == _kAlphaRow || _mode == _ColorFieldMode.rgb
      ? 255
      : row == 0
      ? 360
      : 100;

  double _rowValue(int row) {
    if (row == _kAlphaRow) return a;
    if (_mode == _ColorFieldMode.rgb) return [_r, _g, _b][row].toDouble();
    return [
      h.roundToDouble(),
      (s * 100).roundToDouble(),
      (v * 100).roundToDouble(),
    ][row];
  }

  // Set one row to a whole number of its own unit. The slider path and the arrow keys both
  // land here; the typed fields have their own appliers (they must not rewrite their own text).
  void _setRow(int row, double value) {
    final x = value.round().clamp(0, _rowMax(row).round());
    _edit(() {
      if (row == _kAlphaRow) {
        a = x.toDouble();
      } else if (_mode == _ColorFieldMode.rgb) {
        final c = [_r, _g, _b]..[row] = x;
        _setRgb(c[0], c[1], c[2]);
      } else if (row == 0) {
        h = x.toDouble();
      } else if (row == 1) {
        s = x / 100;
      } else {
        v = x / 100;
      }
    });
  }

  // The colors a row's slider would produce, left to right, at the other channels' current
  // values. Opaque for the model rows; the alpha row fades in over a checker.
  List<Color> _rowTrack(int row) {
    if (row == _kAlphaRow) {
      final c = Color.fromARGB(255, _r, _g, _b);
      return [c.withAlpha(0), c];
    }
    if (_mode == _ColorFieldMode.rgb) {
      Color at(int x) {
        final c = [_r, _g, _b]..[row] = x;
        return Color.fromARGB(255, c[0], c[1], c[2]);
      }

      return [at(0), at(255)];
    }
    Color hsv(double hh, double ss, double vv) =>
        HSVColor.fromAHSV(1, hh, ss, vv).toColor();
    return switch (row) {
      0 => [for (var k = 0; k <= 6; k++) hsv(k * 60.0, s, v)],
      1 => [hsv(h, 0, v), hsv(h, 1, v)],
      _ => [hsv(h, s, 0), hsv(h, s, 1)],
    };
  }

  // Apply the alpha field (0–255). A blank/invalid value is ignored.
  void _applyAlpha() {
    final x = int.tryParse(_aCtrl.text.trim());
    if (x == null) return;
    _activeRow = _kAlphaRow;
    _edit(() => a = x.clamp(0, 255).toDouble(), skipAlpha: true);
  }

  // Apply the R/G/B fields (0–255 each) as the color. A blank/invalid field keeps its channel.
  void _applyRgb(int row) {
    int chan(TextEditingController ctrl, int cur) =>
        (int.tryParse(ctrl.text.trim()) ?? cur).clamp(0, 255).toInt();
    final r = chan(_rCtrl, _r), g = chan(_gCtrl, _g), b = chan(_bCtrl, _b);
    _activeRow = row;
    _edit(() => _setRgb(r, g, b), skipRgb: true);
  }

  // Apply the H (0–360) / S (0–100) / V (0–100) fields as the color.
  void _applyHsv(int row) {
    final hh = double.tryParse(_hCtrl.text.trim());
    final ss = double.tryParse(_sCtrl.text.trim());
    final vv = double.tryParse(_vCtrl.text.trim());
    _activeRow = row;
    _edit(() {
      if (hh != null) h = hh.clamp(0.0, 360.0).toDouble();
      if (ss != null) s = (ss / 100).clamp(0.0, 1.0).toDouble();
      if (vv != null) v = (vv / 100).clamp(0.0, 1.0).toDouble();
    }, skipHsv: true);
  }

  // iOS's plain number pad has no return key AT ALL, so the on-screen keyboard could
  // only be dismissed by tapping elsewhere. signed:true selects the
  // numbers-and-punctuation keyboard, which has one (labeled Done via
  // textInputAction). Android's number pad already has an enter key — keep it bare.
  TextInputType get _numKeyboard =>
      Theme.of(context).platform == TargetPlatform.iOS
      ? const TextInputType.numberWithOptions(signed: true)
      : TextInputType.number;

  // Leaving a text field hands the focus back to the page, which is what listens to the
  // desktop keys (and what dismisses the on-screen keyboard).
  void _unfocus() {
    if (!_pageFocus.hasPrimaryFocus) _pageFocus.requestFocus();
  }

  // One row: the channel letter, its geared slider, its typed field.
  Widget _sliderRow(
    int row,
    String id,
    String letter,
    TextEditingController ctrl,
    VoidCallback apply,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 18,
          child: Text(
            letter,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: _activeRow == row
                  ? FontWeight.bold
                  : FontWeight.normal,
              color: _activeRow == row ? Colors.white : Colors.white70,
            ),
          ),
        ),
        Expanded(
          child: GearedSlider(
            key: Key('pickerSlider_$id'),
            value: _rowValue(row),
            max: _rowMax(row),
            min: 0,
            gearRatio: _mode == _ColorFieldMode.hsv && row == 0 ? kSliderGearRatio : kColorSliderGearRatio,
            trackColors: _rowTrack(row),
            trackChecker: row == _kAlphaRow,
            onChangeStart: () {
              _unfocus(); // touching a slider means the user is done typing
              setState(() => _activeRow = row);
            },
            onChanged: (x) => _setRow(row, x),
          ),
        ),
        SizedBox(
          width: 54,
          child: TextField(
            key: Key('pickerField_$id'),
            controller: ctrl,
            keyboardType: _numKeyboard,
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            ),
            onChanged: (_) => apply(),
            onSubmitted: (_) => _unfocus(),
          ),
        ),
      ],
    ),
  );

  List<Widget> _buildSliderRows() {
    final l = context.l10n;
    return [
      if (_mode == _ColorFieldMode.rgb) ...[
        _sliderRow(0, 'r', l.colorLetterR, _rCtrl, () => _applyRgb(0)),
        _sliderRow(1, 'g', l.colorLetterG, _gCtrl, () => _applyRgb(1)),
        _sliderRow(2, 'b', l.colorLetterB, _bCtrl, () => _applyRgb(2)),
      ] else ...[
        _sliderRow(0, 'h', l.colorLetterH, _hCtrl, () => _applyHsv(0)),
        _sliderRow(1, 's', l.colorLetterS, _sCtrl, () => _applyHsv(1)),
        _sliderRow(2, 'v', l.colorLetterV, _vCtrl, () => _applyHsv(2)),
      ],
      _sliderRow(_kAlphaRow, 'a', l.colorLetterA, _aCtrl, _applyAlpha),
    ];
  }

  // ---- the picker area ----

  // A tap on the saturation×value square: the color goes to the tapped point.
  void _tapSv(Offset local, double sq) {
    _unfocus(); // touching the picker area means the user is done typing
    _edit(() {
      s = (local.dx / sq).clamp(0.0, 1.0);
      v = 1 - (local.dy / sq).clamp(0.0, 1.0);
    });
  }

  // A drag on the square or the wheel starts: nothing moves yet (off-finger dragging).
  void _dragStart(Offset local) {
    _unfocus();
    _dragLast = local;
  }

  // How far the finger moved since the last step. Read from the 2-D position because a
  // per-axis recognizer reports its own axis only in `delta`.
  Offset _dragStep(Offset local) {
    final d = local - (_dragLast ?? local);
    _dragLast = local;
    return d;
  }

  // A drag on the square: the color moves by the finger's travel from where it was.
  void _dragSv(Offset local, double sq) {
    final d = _dragStep(local);
    if (d == Offset.zero) return;
    _edit(() {
      s = (s + d.dx / sq).clamp(0.0, 1.0);
      v = (v - d.dy / sq).clamp(0.0, 1.0);
    });
  }

  // The wheel: hue is the angle (0° at the right, clockwise, like the hue ramp read top to
  // bottom), saturation the distance from the center.
  Offset _wheelPoint(double sq) {
    final r = sq / 2, ang = h * math.pi / 180;
    return Offset(r + math.cos(ang) * s * r, r + math.sin(ang) * s * r);
  }

  // Take a point of the wheel's box as the color; a point outside the disc lands on the rim.
  void _setWheelPoint(Offset p, double sq) {
    final r = sq / 2, dx = p.dx - r, dy = p.dy - r;
    final dist = math.sqrt(dx * dx + dy * dy);
    _edit(() {
      s = (dist / r).clamp(0.0, 1.0);
      // The exact center has no angle: keep the hue.
      if (dist > 0) {
        h = ((math.atan2(dy, dx) * 180 / math.pi) % 360).clamp(0.0, 359.999);
      }
    });
  }

  void _tapWheel(Offset local, double sq) {
    _unfocus();
    _setWheelPoint(local, sq);
  }

  void _dragWheel(Offset local, double sq) {
    final d = _dragStep(local);
    if (d == Offset.zero) return;
    _setWheelPoint(_wheelPoint(sq) + d, sq);
  }

  // Live update from a drag/tap on the hue ramp.
  void _onHue(Offset local, double height) {
    _unfocus(); // touching the picker area means the user is done typing
    _edit(() => h = (local.dy / height * 360).clamp(0.0, 359.999));
  }

  // Live update from a drag/tap on the brightness bar (the wheel's companion): full value at
  // the top.
  void _onValue(Offset local, double height) {
    _unfocus();
    _edit(() => v = 1 - (local.dy / height).clamp(0.0, 1.0));
  }

  void _applyHex(String text) {
    final t = text.trim().replaceAll('#', '');
    if (t.length == 6 || t.length == 8) {
      int? p(int i) => int.tryParse(t.substring(i, i + 2), radix: 16);
      final r = p(0), g = p(2), b = p(4);
      if (r != null && g != null && b != null) {
        final al = t.length == 8 ? (p(6) ?? 255) : 255;
        // Unchanged text (the common case on OK) must not disturb the working color.
        if (t.toUpperCase() != _hex) {
          _edit(() {
            _setRgb(r, g, b);
            a = al.toDouble();
          });
          return;
        }
      }
    }
    _syncFromColor();
  }

  // The saturation×value square.
  //
  // Per-AXIS drag recognizers, NOT pan: inside the SingleChildScrollView,
  // a pan recognizer loses vertical drags to the scrollable's own
  // vertical-drag recognizer — and iOS's bouncing physics accepts drags
  // even when the content fits (rubber-band), which made the picker
  // nearly ungrabbable on iPhones while Android's clamping physics
  // (refusing drags at zero extent) masked the bug. An innermost
  // same-axis recognizer wins the arena (the nested-scrollable rule).
  // Every update handler reads the full 2-D localPosition, so whichever
  // axis claims the gesture, the color still tracks both axes.
  //
  // A drag is off-finger (it moves the color from where it is, by the finger's travel), so
  // there is no down handler here: only a finished tap puts the color under the finger.
  Widget _buildSvSquare(double sq) => SizedBox(
    width: sq,
    height: sq,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _tapSv(d.localPosition, sq),
      onVerticalDragStart: (d) => _dragStart(d.localPosition),
      onVerticalDragUpdate: (d) => _dragSv(d.localPosition, sq),
      onHorizontalDragStart: (d) => _dragStart(d.localPosition),
      onHorizontalDragUpdate: (d) => _dragSv(d.localPosition, sq),
      child: CustomPaint(
        key: const Key('pickerSvSquare'),
        painter: _SvPainter(h, s, v),
        size: Size(sq, sq),
      ),
    ),
  );

  // The hue wheel: same recognizers and the same off-finger drag as the square.
  Widget _buildWheel(double sq) => SizedBox(
    width: sq,
    height: sq,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _tapWheel(d.localPosition, sq),
      onVerticalDragStart: (d) => _dragStart(d.localPosition),
      onVerticalDragUpdate: (d) => _dragWheel(d.localPosition, sq),
      onHorizontalDragStart: (d) => _dragStart(d.localPosition),
      onHorizontalDragUpdate: (d) => _dragWheel(d.localPosition, sq),
      child: CustomPaint(
        key: const Key('pickerWheel'),
        painter: _WheelPainter(h, s, v),
        size: Size(sq, sq),
      ),
    ),
  );

  // The brightness bar beside the wheel, in the hue ramp's place and with its recognizers.
  Widget _buildValueBar(double sq) => SizedBox(
    width: _kHueW,
    height: sq,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragDown: (d) => _onValue(d.localPosition, sq),
      onVerticalDragUpdate: (d) => _onValue(d.localPosition, sq),
      onHorizontalDragUpdate: (d) => _onValue(d.localPosition, sq),
      child: CustomPaint(
        key: const Key('pickerValueBar'),
        painter: _ValuePainter(h, s, v),
        size: Size(_kHueW, sq),
      ),
    ),
  );

  // The hue ramp. Same recognizer set as the square: the horizontal recognizer never
  // competes with the (vertical) scrollable, and it keeps a sideways-starting drag
  // tracking the hue instead of going to nobody.
  Widget _buildHueRamp(double sq) => SizedBox(
    width: _kHueW,
    height: sq,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragDown: (d) => _onHue(d.localPosition, sq),
      onVerticalDragUpdate: (d) => _onHue(d.localPosition, sq),
      onHorizontalDragUpdate: (d) => _onHue(d.localPosition, sq),
      child: CustomPaint(
        key: const Key('pickerHueRamp'),
        painter: _HuePainter(h),
        size: Size(_kHueW, sq),
      ),
    ),
  );

  Widget _buildPickerArea(double sq) => Row(
    mainAxisSize: MainAxisSize.min,
    children: _style == _PickerStyle.square
        ? [
            _buildSvSquare(sq),
            const SizedBox(width: _kGap),
            _buildHueRamp(sq),
          ]
        : [
            _buildWheel(sq),
            const SizedBox(width: _kGap),
            _buildValueBar(sq),
          ],
  );

  // ---- swatches: before/after, sources, derived ----

  // Adopt a color wholesale (alpha included) as the working color; the page stays open so the
  // user can nudge it before OK. [derived] = a shade or harmony swatch, which must not move
  // the strips it was tapped on.
  void _adopt(Color c, {bool derived = false}) {
    _unfocus();
    final hsv = HSVColor.fromColor(c);
    _edit(() {
      h = hsv.hue;
      s = hsv.saturation;
      v = hsv.value;
      a = (c.a * 255).round().toDouble();
    }, keepAnchor: derived);
  }

  // Before / after: the color the page opened with beside the working color. Same dual
  // indicator as the row-2 swatches: a translucent color splits along the anti-diagonal (opaque
  // top-left / real alpha over the transparency checker bottom-right). Tapping the original
  // goes back to it.
  Widget _buildBeforeAfter() => LayoutBuilder(
    builder: (context, cons) {
      final w = (cons.maxWidth - 8) / 2;
      Widget half(Color c, String label, {Key? key, VoidCallback? onTap}) =>
          GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AlphaSwatch(
                  color: c,
                  width: w,
                  height: 32,
                  diagonal: true,
                  borderRadius: 4,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: const TextStyle(fontSize: 11, color: Colors.white60),
                ),
              ],
            ),
          );
      return Row(
        children: [
          half(
            widget.initial,
            context.l10n.pickOriginal,
            key: const Key('pickerOriginal'),
            onTap: () => _adopt(widget.initial),
          ),
          const SizedBox(width: 8),
          half(_color, context.l10n.pickNew, key: const Key('pickerNew')),
        ],
      );
    },
  );

  bool get _hasSources =>
      widget.primary != null ||
      widget.previous != null ||
      widget.palette.isNotEmpty;

  // One source swatch; a white ring marks the source the working color currently equals, so
  // after tapping Primary the page visibly sits "on Primary" until something nudges it.
  Widget _sourceSwatch(Color c, {String? label, Key? key}) {
    final selected = _color.toARGB32() == c.toARGB32();
    final swatch = AlphaSwatch(
      color: c,
      width: _kSourceSz,
      height: _kSourceSz,
      diagonal: true,
      borderRadius: 4,
      borderColor: selected ? Colors.white : Colors.white38,
      borderWidth: selected ? 2 : 1,
    );
    return Padding(
      padding: const EdgeInsets.only(right: _kSourceGap),
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: () => _adopt(c),
        child: label == null
            ? swatch
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  swatch,
                  const SizedBox(height: 2),
                  Text(label, style: const TextStyle(fontSize: 9, height: 1)),
                ],
              ),
      ),
    );
  }

  // The sources strip: the labeled Primary / Prev swatches, then the palette as a horizontal
  // lane that scrolls (never wraps). Absent entirely when nothing was passed in.
  Widget _buildSourcesStrip() {
    final fixed = <Widget>[
      if (widget.primary != null)
        _sourceSwatch(
          widget.primary!,
          label: context.l10n.pickSourcePrimary,
          key: const Key('pickerSourcePrimary'),
        ),
      if (widget.previous != null)
        _sourceSwatch(
          widget.previous!,
          label: context.l10n.pickSourcePrev,
          key: const Key('pickerSourcePrevious'),
        ),
    ];
    final pal = widget.palette;
    return SizedBox(
      // The labeled swatches set the height; the palette lane top-aligns with their swatches.
      // The label line grows with the system font size.
      height: _kSourceSz + 2 + MediaQuery.textScalerOf(context).scale(11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...fixed,
          if (fixed.isNotEmpty && pal.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: _kSourceGap),
              child: SizedBox(
                width: 1,
                height: _kSourceSz,
                child: const ColoredBox(color: Colors.white24),
              ),
            ),
          if (pal.isNotEmpty)
            Expanded(
              child: SizedBox(
                height: _kSourceSz,
                child: ListView.builder(
                  key: const Key('pickerSourcePalette'),
                  scrollDirection: Axis.horizontal,
                  itemCount: pal.length,
                  itemBuilder: (_, i) => _sourceSwatch(pal[i]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // A labeled strip of derived swatches sharing the width equally. A tap adopts the swatch but
  // leaves the strip as it is (see [_anchor]); the white ring marks the working color.
  // [chooser] sits between the label and the swatches (the harmony kinds).
  Widget _derivedStrip(String label, Key key, List<Color> colors, {Widget? chooser}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.white60)),
      const SizedBox(height: 4),
      if (chooser != null) ...[chooser, const SizedBox(height: 6)],
      LayoutBuilder(
        builder: (context, cons) {
          const gap = 4.0;
          final w = (cons.maxWidth - gap * (colors.length - 1)) / colors.length;
          return Row(
            key: key,
            children: [
              for (var i = 0; i < colors.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _adopt(colors[i], derived: true),
                  child: AlphaSwatch(
                    color: colors[i],
                    width: w,
                    height: 30,
                    diagonal: true,
                    borderRadius: 4,
                    borderColor: _color.toARGB32() == colors[i].toARGB32()
                        ? Colors.white
                        : Colors.white38,
                    borderWidth: _color.toARGB32() == colors[i].toARGB32()
                        ? 2
                        : 1,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    ],
  );

  Widget _buildHexRow() => Row(
    children: [
      const Text('#'),
      const SizedBox(width: 6),
      Expanded(
        child: TextField(
          key: const Key('pickerField_hex'),
          controller: _hexCtrl,
          // [G-46] Losing focus applies too, so tapping OK straight from the field keeps the
          // typed value instead of silently discarding it. Unparseable text is still ignored.
          onTapOutside: (_) => _applyHex(_hexCtrl.text),
          decoration: const InputDecoration(
            isDense: true,
            border: OutlineInputBorder(),
          ),
          textCapitalization: TextCapitalization.characters,
          onSubmitted: (t) {
            _applyHex(t);
            _unfocus();
          },
        ),
      ),
    ],
  );

  // The RGB/HSV chips, and at the row's end the button that swaps the coarse picker.
  Widget _buildModeChips() => Row(
    children: [
      Expanded(
        child: Wrap(
          spacing: 6,
          children: [
            for (final m in _ColorFieldMode.values)
              ChoiceChip(
                label: Text(
                  m == _ColorFieldMode.rgb
                      ? context.l10n.colorModelRgb
                      : context.l10n.toolHsvShort,
                ),
                selected: _mode == m,
                selectedColor: const Color(0xFF30A050),
                visualDensity: VisualDensity.compact,
                onSelected: (_) => _setMode(m),
              ),
          ],
        ),
      ),
      _buildStyleToggle(),
    ],
  );

  // Shows a small picture of the OTHER coarse picker: a tap switches to it.
  Widget _buildStyleToggle() {
    final toWheel = _style == _PickerStyle.square;
    return IconButton(
      key: const Key('pickerStyleToggle'),
      tooltip: toWheel
          ? context.l10n.pickStyleWheel
          : context.l10n.pickStyleSquare,
      visualDensity: VisualDensity.compact,
      onPressed: () =>
          _setStyle(toWheel ? _PickerStyle.wheel : _PickerStyle.square),
      icon: ClipRRect(
        borderRadius: BorderRadius.circular(toWheel ? 12 : 3),
        child: CustomPaint(
          size: const Size(24, 24),
          painter: toWheel
              ? const _WheelPainter(0, 0, 1, marker: false)
              : _SvPainter(h, 1, 1, marker: false),
        ),
      ),
    );
  }

  String _harmonyLabel(HarmonyKind k) => switch (k) {
    HarmonyKind.analogous => context.l10n.pickHarmonyAnalogous,
    HarmonyKind.complement => context.l10n.pickHarmonyComplement,
    HarmonyKind.triad => context.l10n.pickHarmonyTriad,
    HarmonyKind.square => context.l10n.pickHarmonySquare,
  };

  // Which harmony the strip below shows. A Wrap: the longer translations take a second line
  // on a narrow phone instead of being cut.
  Widget _buildHarmonyChips() => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final k in HarmonyKind.values)
        ChoiceChip(
          key: Key('pickerHarmony_${k.name}'),
          label: Text(_harmonyLabel(k)),
          selected: _harmony == k,
          selectedColor: const Color(0xFF30A050),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onSelected: (_) => _setHarmony(k),
        ),
    ],
  );

  // Everything but the picker area, shared verbatim by both arrangements.
  List<Widget> _buildControls() => [
    _buildModeChips(),
    const SizedBox(height: 4),
    ..._buildSliderRows(),
    const SizedBox(height: 8),
    _buildHexRow(),
    const SizedBox(height: 16),
    _derivedStrip(
      context.l10n.pickShades,
      const Key('pickerShades'),
      shadeRamp(_anchor),
    ),
    const SizedBox(height: 12),
    _derivedStrip(
      context.l10n.pickHarmonies,
      const Key('pickerHarmonies'),
      harmonies(_anchor, _harmony),
      chooser: _buildHarmonyChips(),
    ),
  ];

  List<Widget> _buildSwatches() => [
    _buildBeforeAfter(),
    const SizedBox(height: 10),
    if (_hasSources) ...[_buildSourcesStrip(), const SizedBox(height: 6)],
  ];

  // ---- commit, keys ----

  void _confirm() {
    // [G-46] Apply whatever is typed in the hex field before returning: pressing OK without
    // Enter used to discard it silently. Unparseable text leaves the color as it is.
    _applyHex(_hexCtrl.text);
    Navigator.pop(context, _color);
  }

  // The desktop keys. Only while the page itself has the focus: inside a text field the keys
  // belong to the field (arrows move the caret, Enter finishes the field).
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!node.hasPrimaryFocus || e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (e is KeyDownEvent) {
      if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.numpadEnter) {
        _confirm();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.escape) {
        Navigator.pop(context);
        return KeyEventResult.handled;
      }
    }
    final step = HardwareKeyboard.instance.isShiftPressed ? 10 : 1;
    if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      _setRow(
        _activeRow,
        _rowValue(_activeRow) +
            (k == LogicalKeyboardKey.arrowRight ? step : -step),
      );
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      setState(
        () => _activeRow =
            (_activeRow + (k == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(
              0,
              _kAlphaRow,
            ),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---- layout ----

  Widget _buildPortrait(Size size) {
    final contentW = math.min(size.width, _kControlsMaxW) - 2 * _kPagePad;
    // Never more than a share of the height: the sliders are the point of the page and must
    // not start a full screen down.
    final sq = math
        .min(contentW - _kGap - _kHueW, size.height * 0.36)
        .clamp(_kMinSq, _kMaxSq)
        .toDouble();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(_kPagePad),
      child: CenteredContent(
        maxWidth: _kControlsMaxW - 2 * _kPagePad,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._buildSwatches(),
            const SizedBox(height: 4),
            _buildPickerArea(sq),
            const SizedBox(height: 10),
            ..._buildControls(),
          ],
        ),
      ),
    );
  }

  Widget _buildLandscape(double bodyW, double bodyH) {
    final sq = math
        .min(
          bodyH - 2 * _kPagePad,
          bodyW - _kMinPaneW - _kHueW - _kGap - 2 * _kPagePad,
        )
        .clamp(_kMinSq, _kMaxSq)
        .toDouble();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // No scrollable ancestor on this side, so nothing can clip the marker overhang.
        Padding(
          padding: const EdgeInsets.all(_kPagePad),
          child: _buildPickerArea(sq),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              0,
              _kPagePad,
              _kPagePad,
              _kPagePad,
            ),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _kControlsMaxW),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [..._buildSwatches(), ..._buildControls()],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final bodyW = size.width - pad.horizontal;
    // The height the body can really use: MediaQuery.size does not shrink for the on-screen
    // keyboard — the view insets carry it.
    final bodyH =
        size.height -
        MediaQuery.viewInsetsOf(context).bottom -
        pad.vertical -
        kToolbarHeight;
    // editorUsesLandscape is the app's single orientation rule. The guards are not a second
    // one: side-by-side panes need room for the square beside a usable controls pane, and a
    // landscape phone with the keyboard up can leave too little height for the square.
    final twoPane =
        editorUsesLandscape(size) &&
        bodyH >= _kMinSq + 2 * _kPagePad &&
        bodyW >= _kMinSq + _kGap + _kHueW + 2 * _kPagePad + _kMinPaneW;
    return Scaffold(
      appBar: AppBar(
        // Scales down before it is cut: beside the OK button a 320 px phone leaves the title
        // less than the longer translations need.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(context.l10n.pickColorTitle),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: FilledButton(
              key: const Key('pickerConfirm'),
              onPressed: _confirm,
              child: Text(context.l10n.commonOk),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Focus(
          focusNode: _pageFocus,
          autofocus: true,
          onKeyEvent: _onKey,
          // Translucent, so it only receives taps nothing else claims: a tap on any
          // non-interactive part of the page dismisses the keyboard — which, on the iOS
          // number pad, has no key of its own to do that.
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _unfocus,
            child: twoPane
                ? _buildLandscape(bodyW, bodyH)
                : _buildPortrait(size),
          ),
        ),
      ),
    );
  }
}

// The ring at the current color: filled with it, black under white so it reads on anything.
void _paintRing(Canvas canvas, Offset c, Color fill) {
  canvas.drawCircle(c, _kRingR, Paint()..color = fill);
  canvas.drawCircle(
    c,
    _kRingR,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.black
      ..strokeWidth = 4,
  );
  canvas.drawCircle(
    c,
    _kRingR,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white
      ..strokeWidth = 2,
  );
}

// The marker across a vertical bar at [y]: black under white, like the ring.
void _paintBarMarker(Canvas canvas, Size size, double y) {
  final r = Rect.fromLTWH(-1, y - 2, size.width + 2, 4);
  canvas.drawRect(
    r,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.black
      ..strokeWidth = 4,
  );
  canvas.drawRect(
    r,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white
      ..strokeWidth = 2,
  );
}

const _kHues = [
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

/// The saturation (x) × value (y) square for the current hue, with a ring at the current S,V.
class _SvPainter extends CustomPainter {
  final double h, s, v;
  final bool marker;
  const _SvPainter(this.h, this.s, this.v, {this.marker = true});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hue = HSVColor.fromAHSV(1, h, 1, 1).toColor();
    // white → full-saturation hue (left→right), then transparent → black (top→bottom)
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, hue],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    if (!marker) return;
    _paintRing(
      canvas,
      Offset(
        (s * size.width).clamp(0, size.width).toDouble(),
        ((1 - v) * size.height).clamp(0, size.height).toDouble(),
      ),
      HSVColor.fromAHSV(1, h, s, v).toColor(),
    );
  }

  @override
  bool shouldRepaint(_SvPainter o) =>
      o.h != h || o.s != s || o.v != v || o.marker != marker;
}

/// The hue wheel: hue around (0° at the right, clockwise), saturation outward, shown at the
/// current value, so the color under the ring is the current color. A ring marks it.
class _WheelPainter extends CustomPainter {
  final double h, s, v;
  final bool marker;
  const _WheelPainter(this.h, this.s, this.v, {this.marker = true});

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: r);
    canvas.save();
    canvas.clipPath(Path()..addOval(rect));
    canvas.drawRect(
      rect,
      Paint()..shader = const SweepGradient(colors: _kHues).createShader(rect),
    );
    // white at the center fading out to the pure hue at the rim
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          colors: [Colors.white, Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    if (v < 1) {
      canvas.drawRect(
        rect,
        Paint()..color = Colors.black.withValues(alpha: 1 - v),
      );
    }
    canvas.restore();
    if (!marker) return;
    final ang = h * math.pi / 180;
    _paintRing(
      canvas,
      center + Offset(math.cos(ang), math.sin(ang)) * (s.clamp(0.0, 1.0) * r),
      HSVColor.fromAHSV(1, h, s, v).toColor(),
    );
  }

  @override
  bool shouldRepaint(_WheelPainter o) =>
      o.h != h || o.s != s || o.v != v || o.marker != marker;
}

/// The vertical brightness bar beside the wheel: the current hue and saturation at full value
/// (top) down to black, with a marker at the current value.
class _ValuePainter extends CustomPainter {
  final double h, s, v;
  const _ValuePainter(this.h, this.s, this.v);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [HSVColor.fromAHSV(1, h, s, 1).toColor(), Colors.black],
        ).createShader(rect),
    );
    _paintBarMarker(
      canvas,
      size,
      ((1 - v) * size.height).clamp(0, size.height).toDouble(),
    );
  }

  @override
  bool shouldRepaint(_ValuePainter o) => o.h != h || o.s != s || o.v != v;
}

/// The vertical hue ramp (0–360°) with a marker at the current hue.
class _HuePainter extends CustomPainter {
  final double h;
  const _HuePainter(this.h);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: _kHues,
        ).createShader(rect),
    );
    _paintBarMarker(
      canvas,
      size,
      (h / 360 * size.height).clamp(0, size.height).toDouble(),
    );
  }

  @override
  bool shouldRepaint(_HuePainter o) => o.h != h;
}
