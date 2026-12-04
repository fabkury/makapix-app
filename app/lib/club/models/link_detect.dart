/// Web links in member-written text — finding the `http(s)://` addresses in a
/// post description or a comment so the app can make them tappable.
///
/// The rules are deliberately narrow, because this text is written by anyone
/// and a link takes the reader out of the app:
///
///  * Only an explicit `http://` or `https://` starts a link. A bare
///    `example.com` stays text: guessing at domains links file names and typos.
///  * A link is ASCII only and ends at the first character that is not. Text
///    in Japanese or Chinese often follows an address with no space, and a
///    browser copies non-ASCII addresses percent-encoded anyway. It also means
///    an internationalized host can only appear in its `xn--` form, which is
///    the honest way to show one before opening it.
///  * Punctuation that closes the sentence, and a closing bracket with no
///    opener inside the address, are left outside the link.
///  * The address must parse with a real host, or it stays text.
///
/// The link is always shown as written. There is no link text, so a link can
/// never read as one address and open another.
///
/// Nothing here talks to the network or the engine, so it runs in plain
/// `flutter test`.
library;

/// One piece of text after link detection: literal text, or a web link.
sealed class LinkPiece {
  const LinkPiece();
}

/// Literal text, rendered as-is.
final class LinkPlain extends LinkPiece {
  final String text;
  const LinkPlain(this.text);

  @override
  String toString() => 'Plain(${text.replaceAll('\n', r'\n')})';

  @override
  bool operator ==(Object other) => other is LinkPlain && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// A web link. [url] is exactly the characters in the text, which is both what
/// is shown and what is opened.
final class LinkUrl extends LinkPiece {
  final String url;
  const LinkUrl(this.url);

  @override
  String toString() => 'Link($url)';

  @override
  bool operator ==(Object other) => other is LinkUrl && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// A candidate: the scheme, then printable ASCII up to whitespace or one of
/// the characters that never belong in an address (`<`, `>`, `"`, backtick).
/// `<` matters twice over: it is also where `<@sqid>` mention markup starts.
final RegExp _candidate = RegExp(
  r'https?://[\x21\x23-\x3B\x3D\x3F-\x5F\x61-\x7E]+',
  caseSensitive: false,
);

/// Characters that end a sentence rather than an address when they come last.
const String _trailingPunctuation = '.,;:!?\'*_~';

const Map<String, String> _openerOf = {')': '(', ']': '[', '}': '{'};

/// Drops what belongs to the sentence from the end of a candidate.
String _trimTail(String s) {
  var end = s.length;
  while (end > 0) {
    final ch = s[end - 1];
    if (_trailingPunctuation.contains(ch)) {
      end--;
      continue;
    }
    final opener = _openerOf[ch];
    if (opener != null) {
      // A closer is part of the address only when its opener is too, as in
      // `…/wiki/Pixel_(art)`. Otherwise it closes a bracket the writer opened
      // before the link.
      final body = s.substring(0, end);
      if (ch.allMatches(body).length > opener.allMatches(body).length) {
        end--;
        continue;
      }
    }
    break;
  }
  return s.substring(0, end);
}

/// The parsed address when [url] is one this app will open: `http` or `https`
/// with a host. Null otherwise.
Uri? parseWebLink(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri;
}

/// Splits [text] into literal text and web links.
///
/// Adjacent text is merged, so the result never holds two consecutive
/// [LinkPlain]s and never holds an empty one. Joining the pieces back gives
/// [text] exactly.
List<LinkPiece> splitLinks(String text) {
  if (text.isEmpty) return const [];

  final out = <LinkPiece>[];
  var cursor = 0; // start of the text not yet emitted

  for (final m in _candidate.allMatches(text)) {
    // The scheme must open a token: `xhttp://…` is not a link.
    if (m.start > 0 && RegExp(r'[A-Za-z0-9]').hasMatch(text[m.start - 1])) {
      continue;
    }
    final url = _trimTail(m.group(0)!);
    if (parseWebLink(url) == null) continue;

    if (m.start > cursor) out.add(LinkPlain(text.substring(cursor, m.start)));
    out.add(LinkUrl(url));
    cursor = m.start + url.length;
  }

  if (cursor < text.length) out.add(LinkPlain(text.substring(cursor)));
  return out;
}

/// True when [text] holds at least one web link.
bool hasLink(String text) => splitLinks(text).any((p) => p is LinkUrl);
