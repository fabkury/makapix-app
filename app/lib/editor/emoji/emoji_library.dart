// The Emoji tool's bundled sprites and names (ADR 0059).
//
// The shell owns everything that makes a sprite an "emoji": the picture set, the groups, the
// names and the search. The engine only ever receives a small RGBA sprite and a scale.
//
// The assets are built by tools/emoji/build_emoji.py from the SerenityOS emoji set
// (BSD-2-Clause) and Unicode CLDR names (Unicode License v3). Emoji names are data, not UI
// strings: they come from names_<language>.txt, never from the ARB files.
// l10n-ignore-file: asset paths, group ids and data parsing; no UI strings

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One emoji picture at its native size: straight-alpha RGBA, row-major.
class EmojiSprite {
  const EmojiSprite(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;

  /// The `w,h,hex` arguments of the engine's sprite verbs (`SpriteDraft`, `SpriteStamp`).
  String get dslArgs => '$width,$height,${hexOf(rgba)}';

  static const _digits = '0123456789abcdef';
  static String hexOf(Uint8List bytes) {
    final out = Uint8List(bytes.length * 2);
    for (var i = 0; i < bytes.length; i++) {
      out[i * 2] = _digits.codeUnitAt(bytes[i] >> 4);
      out[i * 2 + 1] = _digits.codeUnitAt(bytes[i] & 15);
    }
    return String.fromCharCodes(out);
  }

  /// A sprite from the engine's Echo report: `[w, h, hex]`. Null when it is malformed.
  static EmojiSprite? fromEcho(Object? s) {
    if (s is! List || s.length != 3 || s[0] is! int || s[1] is! int || s[2] is! String) return null;
    final w = s[0] as int, h = s[1] as int, hex = s[2] as String;
    if (w < 1 || h < 1 || hex.length != w * h * 8) return null;
    final px = Uint8List(w * h * 4);
    for (var i = 0; i < px.length; i++) {
      final v = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      if (v == null) return null;
      px[i] = v;
    }
    return EmojiSprite(w, h, px);
  }
}

/// One tab of the picker: a Unicode group and the range of emoji it holds.
class EmojiGroup {
  const EmojiGroup(this.id, this.start, this.count);

  /// `smileys`, `people`, `nature`, `food`, `travel`, `activities`, `objects`, `symbols`, `flags`.
  final String id;
  final int start, count;
}

/// The names of every emoji in one language, ready to search.
class EmojiNames {
  EmojiNames._(this.names, this._haystack);

  /// The display name of each emoji, by index.
  final List<String> names;
  final List<String> _haystack; // the folded name and keywords

  static EmojiNames parse(String text, int count) {
    final names = List<String>.filled(count, ''), hay = List<String>.filled(count, '');
    final lines = const LineSplitter().convert(text);
    for (var i = 0; i < count && i < lines.length; i++) {
      final tab = lines[i].indexOf('\t');
      names[i] = tab < 0 ? lines[i] : lines[i].substring(0, tab);
      hay[i] = fold(lines[i].replaceAll('\t', '|'));
    }
    return EmojiNames._(names, hay);
  }

  /// The emoji whose name or keywords hold every word of [query], in picker order.
  List<int> search(String query) {
    final words = fold(query).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    return [
      for (var i = 0; i < _haystack.length; i++)
        if (words.every(_haystack[i].contains)) i,
    ];
  }

  static const _accents = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n', 'ё': 'е',
  };

  /// Lower-case, without the common Latin accents, single-spaced: so "cafe" finds "café".
  static String fold(String s) {
    final b = StringBuffer();
    for (final ch in s.toLowerCase().characters) {
      b.write(_accents[ch] ?? ch);
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

/// The bundled emoji set.
class EmojiLibrary {
  EmojiLibrary._(this.groups, this.ids, this._sprites, this._read) : _index = {for (var i = 0; i < ids.length; i++) ids[i]: i};

  static const assetDir = 'assets/emoji';
  static const languages = ['en', 'de', 'es', 'fr', 'ja', 'pt', 'ru', 'zh'];

  final List<EmojiGroup> groups;

  /// Each emoji's identity: its code points as upper-case hex separated by spaces. Stable
  /// across rebuilds of the assets, so it is what the tool remembers.
  final List<String> ids;
  final List<EmojiSprite> _sprites;
  final Map<String, int> _index;
  final Future<Uint8List> Function(String file) _read;
  final Map<String, Future<EmojiNames>> _names = {};

  int get length => ids.length;
  EmojiSprite sprite(int i) => _sprites[i];
  int? indexOf(String id) => _index[id];

  /// The emoji as text, for screen readers and tooltips that have no name yet.
  String glyph(int i) => String.fromCharCodes(ids[i].split(' ').map((c) => int.parse(c, radix: 16)));

  /// The names in [languageCode], or English for a language the set has no names in.
  Future<EmojiNames> names(String languageCode) {
    final lang = languages.contains(languageCode) ? languageCode : 'en';
    return _names[lang] ??= () async {
      return EmojiNames.parse(utf8.decode(await _read('names_$lang.txt')), length);
    }();
  }

  /// Build a library from the two packed files. Throws a [FormatException] on a malformed one.
  static EmojiLibrary parse(Uint8List bin, String indexJson, Future<Uint8List> Function(String file) read) {
    if (bin.length < 8 || String.fromCharCodes(bin.sublist(0, 4)) != 'MKEM' || bin[4] != 1) {
      throw const FormatException('not an emoji pack');
    }
    final n = bin[6] | bin[7] << 8;
    final sprites = <EmojiSprite>[];
    var at = 8;
    for (var i = 0; i < n; i++) {
      if (at + 2 > bin.length) throw const FormatException('emoji pack truncated');
      final w = bin[at], h = bin[at + 1], len = w * h * 4;
      if (w == 0 || h == 0 || at + 2 + len > bin.length) throw const FormatException('emoji pack truncated');
      sprites.add(EmojiSprite(w, h, Uint8List.sublistView(bin, at + 2, at + 2 + len)));
      at += 2 + len;
    }
    final index = jsonDecode(indexJson) as Map<String, dynamic>;
    final ids = [for (final e in index['emoji'] as List) e as String];
    if (ids.length != n) throw const FormatException('emoji index does not match the pack');
    final groups = <EmojiGroup>[];
    var start = 0;
    for (final g in index['groups'] as List) {
      final count = (g as Map<String, dynamic>)['count'] as int;
      groups.add(EmojiGroup(g['id'] as String, start, count));
      start += count;
    }
    if (start != n) throw const FormatException('emoji groups do not match the pack');
    return EmojiLibrary._(groups, ids, sprites, read);
  }

  static Future<EmojiLibrary>? _shared;

  /// The app's library, loaded once from the asset bundle.
  static Future<EmojiLibrary> shared({AssetBundle? bundle}) {
    return _shared ??= () async {
      final b = bundle ?? rootBundle;
      // `load`, not `loadString`: see PixelFontLibrary.shared.
      Future<Uint8List> read(String file) async {
        final data = await b.load('$assetDir/$file');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      }

      return parse(await read('emoji.bin'), utf8.decode(await read('emoji.json')), read);
    }();
  }

  /// Forget the shared library. Widget tests only: a future completed in a finished test's
  /// zone never delivers to the next one.
  @visibleForTesting
  static void debugResetShared() => _shared = null;
}

/// Paints one sprite, pixel for pixel, as large as whole-number scaling fits the box.
class EmojiSpritePainter extends CustomPainter {
  const EmojiSpritePainter(this.sprite);
  final EmojiSprite sprite;

  @override
  void paint(Canvas canvas, Size size) {
    final s = sprite;
    final fit = (size.width / s.width < size.height / s.height ? size.width / s.width : size.height / s.height);
    final scale = fit >= 1 ? fit.floorToDouble() : fit;
    final ox = ((size.width - s.width * scale) / 2).roundToDouble(), oy = ((size.height - s.height * scale) / 2).roundToDouble();
    final paint = Paint()..isAntiAlias = false;
    final px = s.rgba;
    for (var y = 0; y < s.height; y++) {
      for (var x = 0; x < s.width; x++) {
        final i = (y * s.width + x) * 4;
        if (px[i + 3] == 0) continue;
        paint.color = Color.fromARGB(px[i + 3], px[i], px[i + 1], px[i + 2]);
        canvas.drawRect(Rect.fromLTWH(ox + x * scale, oy + y * scale, scale, scale), paint);
      }
    }
  }

  @override
  bool shouldRepaint(EmojiSpritePainter old) => !identical(old.sprite, sprite);
}

/// The Emoji Draft's outline on the canvas: a thin frame just outside the sprite, dark under
/// light so it reads on any artwork.
class EmojiDraftPainter extends CustomPainter {
  const EmojiDraftPainter({required this.box, required this.scale, required this.off});

  /// The Draft's rectangle in canvas pixels.
  final Rect box;
  final double scale;
  final Offset off;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0) return;
    final r = Rect.fromLTRB(off.dx + box.left * scale, off.dy + box.top * scale, off.dx + box.right * scale,
            off.dy + box.bottom * scale)
        .inflate(2);
    final p = Paint()..style = PaintingStyle.stroke;
    canvas.drawRect(r, p..color = const Color(0xCC000000)..strokeWidth = 3);
    canvas.drawRect(r, p..color = const Color(0xFFFFFFFF)..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(EmojiDraftPainter old) => old.box != box || old.scale != scale || old.off != off;
}
