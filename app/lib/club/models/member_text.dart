/// Helpers for text that members write (handles, titles, descriptions, comments, bios,
/// taglines), which may be in any script (messages/0022-international-text/).
///
/// Two units matter, and neither is Dart's `String.length` (UTF-16 code units, where one
/// emoji is 2 and a family emoji is 11):
/// - **code points** (`runes`): every server length limit counts these;
/// - **grapheme clusters** (`characters`): what a reader sees as one character. Text is only
///   ever cut between two of them, so a letter never loses its accents and an emoji
///   sequence never splits.
library;

import 'package:flutter/widgets.dart' show StringCharacters;

final RegExp _mark = RegExp(r'\p{M}', unicode: true);

/// The server's cap on consecutive combining marks (`/v1/config` `max_combining_marks`).
/// Stored text from before the cap can carry more; [handleInitial] trims to it for display.
const kMaxCombiningMarks = 4;

/// Server length limits, in code points (messages/0022-international-text/ §3). Bio and
/// tagline live in `edit/profile_edit.dart`; the handle rule in `auth/account_validators.dart`.
const kPostTitleMaxCodePoints = 128;
const kPostDescriptionMaxCodePoints = 5000;
const kCommentMaxCodePoints = 2000;

final RegExp _markRunOverCap = RegExp('\\p{M}{${kMaxCombiningMarks + 1},}', unicode: true);

/// [s] with every run of more than [kMaxCombiningMarks] combining marks cut to its first
/// [kMaxCombiningMarks]: what the server stores since its cap, applied to text stored before
/// it ("Zalgo" text of ~29 marks per letter), which would otherwise paint over neighboring
/// controls, because Flutter does not clip glyphs to their line.
String capMarks(String s) {
  if (!_markRunOverCap.hasMatch(s)) return s;
  return s.replaceAllMapped(
      _markRunOverCap, (m) => String.fromCharCodes(m[0]!.runes.take(kMaxCombiningMarks)));
}

/// Applies [capMarks] to every string value inside decoded JSON, in place (map keys are left
/// alone). Returns [json] for chaining. Ids, sqids and URLs are ASCII and never change.
Object? capMarksDeep(Object? json) {
  if (json is Map) {
    for (final key in json.keys.toList()) {
      final value = json[key];
      if (value is String) {
        final capped = capMarks(value);
        if (!identical(capped, value)) json[key] = capped;
      } else if (value is Map || value is List) {
        capMarksDeep(value);
      }
    }
  } else if (json is List) {
    for (var i = 0; i < json.length; i++) {
      final value = json[i];
      if (value is String) {
        final capped = capMarks(value);
        if (!identical(capped, value)) json[i] = capped;
      } else if (value is Map || value is List) {
        capMarksDeep(value);
      }
    }
  }
  return json;
}

/// The whole code point that ends at UTF-16 index [i] of [s] (both units of a surrogate
/// pair), or null at the start. For scanners that walk text one character at a time:
/// `s[i - 1]` is half a letter outside the Basic Multilingual Plane.
String? codePointBefore(String s, int i) {
  if (i <= 0 || i > s.length) return null;
  final low = s.codeUnitAt(i - 1);
  if (low >= 0xDC00 && low <= 0xDFFF && i >= 2) {
    final high = s.codeUnitAt(i - 2);
    if (high >= 0xD800 && high <= 0xDBFF) return s.substring(i - 2, i);
  }
  return s.substring(i - 1, i);
}

/// The whole code point that starts at UTF-16 index [i] of [s], or null at the end.
String? codePointAt(String s, int i) {
  if (i < 0 || i >= s.length) return null;
  final high = s.codeUnitAt(i);
  if (high >= 0xD800 && high <= 0xDBFF && i + 1 < s.length) {
    final low = s.codeUnitAt(i + 1);
    if (low >= 0xDC00 && low <= 0xDFFF) return s.substring(i, i + 2);
  }
  return s.substring(i, i + 1);
}

/// Number of Unicode code points in [s], the unit of every server length limit.
int codePointLength(String s) => s.runes.length;

/// The longest prefix of [s] of at most [maxCodePoints] code points that ends between two
/// grapheme clusters. Returns [s] itself when it already fits.
String truncateToCodePoints(String s, int maxCodePoints) {
  if (maxCodePoints <= 0) return '';
  if (s.runes.length <= maxCodePoints) return s;
  final out = StringBuffer();
  var used = 0;
  for (final g in s.characters) {
    final n = g.runes.length;
    if (used + n > maxCodePoints) break;
    used += n;
    out.write(g);
  }
  return out.toString();
}

/// The letter an avatar placeholder shows for [handle]: its first grapheme cluster,
/// upper-cased, with no more than [kMaxCombiningMarks] combining marks so old "Zalgo" text
/// cannot paint past the circle. `?` for an empty handle.
String handleInitial(String handle) {
  final h = handle.trim();
  if (h.isEmpty) return '?';
  final first = h.characters.first;
  final out = StringBuffer();
  var marks = 0;
  for (final r in first.runes) {
    final ch = String.fromCharCode(r);
    if (_mark.hasMatch(ch)) {
      if (++marks > kMaxCombiningMarks) continue;
    } else {
      marks = 0;
    }
    out.write(ch);
  }
  return out.toString().toUpperCase();
}
