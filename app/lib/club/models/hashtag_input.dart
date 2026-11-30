/// The one hashtag parser of the app (server thread `messages/0010-hashtag-input/`): the
/// Publish page, the Edit details page, and the moderator hashtags sheet all read what the
/// member typed through it, so what the app previews is what the server stores.
library;

/// What separates hashtags, and is never part of one: whitespace (`\s` covers newlines and the
/// ideographic space U+3000), `#`, the comma, and their full-width forms `＃` `，` `、`. The same
/// set as the server's and the website's.
final RegExp hashtagSeparators = RegExp(r'[\s#＃,，、]+');

/// Typed text → the hashtags it holds: split on [hashtagSeparators], lowercase, drop empties,
/// order-preserving dedupe. `#n64 #zelda`, `n64, zelda` and `n64 zelda` all give `[n64, zelda]`.
///
/// Caps and the per-tag length bound are the caller's (and the server's) to apply.
List<String> parseHashtags(String raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final part in raw.split(hashtagSeparators)) {
    final tag = part.toLowerCase();
    if (tag.isEmpty || !seen.add(tag)) continue;
    out.add(tag);
  }
  return out;
}

/// The list form: every item goes through [parseHashtags], as the server does for the
/// `hashtags` list of `PATCH /post/{id}` and `PUT /post/{id}/mod-hashtags`. One item can
/// therefore give several hashtags (`['#n64 #zelda']` → `[n64, zelda]`).
List<String> normalizeHashtags(Iterable<String> raw) => parseHashtags(raw.join(','));
