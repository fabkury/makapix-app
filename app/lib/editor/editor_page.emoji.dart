part of 'editor_page.dart';
// ignore_for_file: invalid_use_of_protected_member
// (These extensions are part of _EditorPageState, a State subclass, so calling the @protected
// setState here is safe; see editor_page.text.dart.)

// The Emoji tool (ADR 0059, ADR 0060; CONTEXT.md "Emoji vocabulary").
//
// The shell owns everything that makes a sprite an "emoji": the bundled set, the picker, the
// names and the Emoji Draft's position. The engine only ever receives a small RGBA sprite:
//   * `SpriteDraft` / `SpriteDraftMove` / `SpriteDraftCancel` while the Draft is open: a
//     display-only preview the Journal drops (JournalRecorder);
//   * one self-contained `SpriteStamp` at commit: the single journal line an emoji leaves.
//
// 'Emoji' is a shell-only tool id (like 'Text'): the engine has no such ToolKind and is never
// sent `SelectTool(Emoji)`.

/// The open Emoji Draft: the sprite, its whole-number scale, and its top-left on the canvas.
class _EmojiDraft {
  _EmojiDraft(this.x, this.y, this.sprite, this.scale);
  int x, y;
  EmojiSprite sprite;
  int scale;

  int get w => sprite.width * scale;
  int get h => sprite.height * scale;
  Rect get rect => Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());
  String get dslArgs => '$x,$y,$scale,${sprite.dslArgs}';
}

const _kEmojiIdPref = 'editor.emojiId_v1';
const _kEmojiScalePref = 'editor.emojiScale_v1';
const _kEmojiRecentsPref = 'editor.emojiRecents_v1';
const int _kEmojiScaleMin = 1, _kEmojiScaleMax = 8;
const int _kEmojiRecentsMax = 32;

extension _EditorEmoji on _EditorPageState {
  // ---- boot ------------------------------------------------------------------------------------

  /// Load the emoji set and the remembered emoji, scale and recents. Fail-soft: without the
  /// set the tool shows a disabled button and opens no Draft.
  Future<void> _initEmojiTool() async {
    try {
      final lib = await EmojiLibrary.shared();
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final saved = prefs.getString(_kEmojiIdPref);
      setState(() {
        _emojiLib = lib;
        _emojiId = (saved != null && lib.indexOf(saved) != null) ? saved : (lib.length > 0 ? lib.ids[0] : null);
        _emojiScale = (prefs.getInt(_kEmojiScalePref) ?? 1).clamp(_kEmojiScaleMin, _kEmojiScaleMax);
        _emojiRecents = [
          for (final r in prefs.getStringList(_kEmojiRecentsPref) ?? const <String>[])
            if (lib.indexOf(r) != null) r,
        ];
      });
    } catch (e) {
      debugPrint('Emoji tool: emoji unavailable: $e');
    }
  }

  Future<void> _persistEmojiSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = _emojiId;
      if (id != null) await prefs.setString(_kEmojiIdPref, id);
      await prefs.setInt(_kEmojiScalePref, _emojiScale);
      await prefs.setStringList(_kEmojiRecentsPref, _emojiRecents);
    } catch (_) {}
  }

  EmojiSprite? get _emojiSprite {
    final lib = _emojiLib, id = _emojiId;
    final i = (lib == null || id == null) ? null : lib.indexOf(id);
    return i == null ? null : lib!.sprite(i);
  }

  /// The current emoji as text, for its History step (ADR 0069); empty when there is none.
  String get _emojiGlyph {
    final lib = _emojiLib, id = _emojiId;
    final i = (lib == null || id == null) ? null : lib.indexOf(id);
    return i == null ? '' : lib!.glyph(i);
  }

  // ---- the Draft's lifecycle ---------------------------------------------------------------------

  /// Open an Emoji Draft of the current emoji, centered on canvas ([cx], [cy]).
  void _openEmojiDraft(int cx, int cy) {
    final sprite = _emojiSprite;
    if (sprite == null) return;
    if (_playing) _pause();
    final d = _EmojiDraft(0, 0, sprite, _emojiScale);
    d.x = cx - d.w ~/ 2;
    d.y = cy - d.h ~/ 2;
    setState(() => _emoji = d);
    _syncEmojiDraft();
  }

  /// Hand the engine the Draft for its preview. A preview verb: nothing here reaches the
  /// Journal or re-arms the autosave.
  void _syncEmojiDraft() {
    final d = _emoji;
    if (d == null) return;
    _send('SpriteDraft(${d.dslArgs})', activity: false);
    _redraw(refetchSelection: false);
  }

  /// Commit the Emoji Draft: one `SpriteStamp` (one undo step, one journal line). On a hidden
  /// or locked layer the Draft stays open and the editor says why.
  ///
  /// [live] keeps the emoji as an Emoji layer instead (ADR 0064). So does every commit of a
  /// Draft opened from an Emoji layer: it is that layer being edited. A fresh Draft over any
  /// Live layer is stamped on a new layer above it, by the engine (ADR 0073).
  void _commitEmoji({bool live = false}) {
    final d = _emoji;
    if (d == null) return;
    final inPlace = _liveEditOpen && _activeLive?.kind == 'emoji';
    if (live || inPlace) {
      if (inPlace && _activeLayerMap?['locked'] == true) {
        _toast(context.l10n.refuseLayerLocked);
        return;
      }
      final keep = _emojiKeepLiveDsl(d);
      setState(() {
        _emoji = null;
        _emojiDrag = 0;
      });
      _rememberEmoji();
      _stepNote(_emojiGlyph);
      _act(keep);
      _endLiveEdit();
      _revealActiveLayerAfterLayout();
      return;
    }
    final above = _activeLive != null; // the stamp goes on a new layer; a lock is no obstacle
    final hidden = (_activeLayerMap ?? const {})['visible'] == false;
    if (above ? hidden : !_activeLayerEditable) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.textLayerLocked)));
      return;
    }
    final stamp = 'SpriteStamp(${d.dslArgs})';
    setState(() {
      _emoji = null;
      _emojiDrag = 0;
    });
    _rememberEmoji();
    _stepNote(_emojiGlyph);
    _act(stamp); // the stamp drops the engine's draft itself
    if (above) _revealActiveLayerAfterLayout();
  }

  /// Discard the Emoji Draft.
  void _cancelEmoji() {
    if (_emoji == null) return;
    _send('SpriteDraftCancel()', activity: false);
    setState(() {
      _emoji = null;
      _emojiDrag = 0;
      _emojiDownPos = null;
    });
    if (!_liveReopening) _endLiveEdit();
    _redraw();
  }

  void _rememberEmoji() {
    final id = _emojiId;
    if (id == null) return;
    _emojiRecents = [id, ..._emojiRecents.where((r) => r != id)].take(_kEmojiRecentsMax).toList();
    _persistEmojiSettings();
  }

  // ---- options -----------------------------------------------------------------------------------

  /// Set the scale. An open Draft is rescaled around its center.
  void _setEmojiScale(int v) {
    final scale = v.clamp(_kEmojiScaleMin, _kEmojiScaleMax);
    final d = _emoji;
    setState(() {
      _emojiScale = scale;
      if (d != null) {
        final cx = d.x + d.w ~/ 2, cy = d.y + d.h ~/ 2;
        d.scale = scale;
        d.x = cx - d.w ~/ 2;
        d.y = cy - d.h ~/ 2;
      }
    });
    _persistEmojiSettings();
    _syncEmojiDraft();
  }

  /// Open the picker. A picked emoji replaces the open Draft in place, or opens a Draft at the
  /// center of the view.
  Future<void> _openEmojiPicker() async {
    final lib = _emojiLib;
    if (lib == null) return;
    if (_playing) _pause();
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en'; // l10n-ignore: language code
    final picked = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => EmojiPickerPage(library: lib, recents: _emojiRecents, languageCode: lang, currentId: _emojiId),
    ));
    if (picked == null || !mounted) return;
    setState(() => _emojiId = picked);
    _rememberEmoji();
    final sprite = _emojiSprite;
    if (sprite == null || !_isEmojiTool) return;
    final d = _emoji;
    if (d != null) {
      final cx = d.x + d.w ~/ 2, cy = d.y + d.h ~/ 2;
      d.sprite = sprite;
      d.x = cx - d.w ~/ 2;
      d.y = cy - d.h ~/ 2;
      _syncEmojiDraft();
      return;
    }
    final box = _lastCanvasBox;
    if (box == null) return;
    final c = _toCanvas(Offset(box.width / 2, box.height / 2), box);
    // Keep the new Draft on the canvas when the view's center is off it.
    _openEmojiDraft(c.dx.toInt().clamp(0, _canvasW > 0 ? _canvasW - 1 : 0), c.dy.toInt().clamp(0, _canvasH > 0 ? _canvasH - 1 : 0));
  }

  // ---- canvas overlay + gestures (routed from _beginDraw / _continueDraw / _endDraw / _cancelDraw)
  // No Draft: a tap opens one of the current emoji, centered on that point.
  // Draft open: a drag moves it (geared by Slow, ADR 0020) and a tap does nothing.

  List<Widget> _emojiOverlays(double vScale, Offset vOff) {
    final d = _emoji;
    return [
      if (d != null) CustomPaint(painter: EmojiDraftPainter(box: d.rect, scale: vScale, off: vOff), size: Size.infinite),
    ];
  }

  void _beginEmoji(Offset pos, Size box) {
    _emojiDownPos = pos;
    _emojiMoved = false;
    if (_emoji == null) {
      _emojiDrag = 1;
      return;
    }
    _emojiDrag = 2;
    _beginTotalDrag(pos, box);
  }

  void _continueEmoji(Offset pos, Size box) {
    final d = _emoji;
    switch (_emojiDrag) {
      case 1:
        if (!_emojiMoved && (pos - _emojiDownPos!).distance > 10) _emojiMoved = true;
      case 2:
        if (d == null) return;
        final (dx, dy) = _totalDragDelta(pos, box);
        if (dx == 0 && dy == 0) return;
        d.x += dx;
        d.y += dy;
        _send('SpriteDraftMove($dx,$dy)', activity: false);
        _redraw(full: false, refetchSelection: false);
    }
  }

  void _endEmoji(Size? box) {
    final mode = _emojiDrag;
    final down = _emojiDownPos;
    _emojiDrag = 0;
    _emojiDownPos = null;
    if (mode != 1 || _emojiMoved || down == null || box == null) return;
    final p = _toCanvas(down, box);
    _openEmojiDraft(p.dx.toInt(), p.dy.toInt());
  }

  void _cancelEmojiGesture() {
    _emojiDrag = 0;
    _emojiDownPos = null;
    _emojiMoved = false;
  }

  // ---- row 1 -------------------------------------------------------------------------------------

  void _buildEmojiOptions(List<Widget> children) {
    final l10n = context.l10n;
    final sprite = _emojiSprite;
    children.add(Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: l10n.optEmojiPick,
        child: ElevatedButton(
          key: const ValueKey('emoji-pick-button'),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            backgroundColor: const Color(0xFF2E3237),
          ),
          onPressed: _emojiLib == null ? null : _openEmojiPicker,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (sprite != null)
              SizedBox(width: 22, height: 22, child: CustomPaint(painter: EmojiSpritePainter(sprite)))
            else
              const Icon(Icons.emoji_emotions_outlined, size: 18),
            const Icon(Icons.arrow_drop_down, size: 18),
          ]),
        ),
      ),
    ));
    _textStepper(children, l10n.optEmojiSize, _emojiScale, _kEmojiScaleMin, _kEmojiScaleMax, _setEmojiScale,
        keyPrefix: 'emoji-size');
    children.add(_slowChip()); // gears the Draft drag (ADR 0020)
  }
}
