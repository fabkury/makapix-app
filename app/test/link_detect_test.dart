// Web links in descriptions and comments: which characters become a link.
//
// The rules are in `lib/club/models/link_detect.dart`. The widget side (spans,
// the confirmation dialog) is in `link_text_test.dart`.

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/link_detect.dart';

void main() {
  List<String> links(String text) =>
      splitLinks(text).whereType<LinkUrl>().map((l) => l.url).toList();

  group('splitLinks — what is a link', () {
    test('text with no link is one plain piece', () {
      expect(splitLinks('just words'), const [LinkPlain('just words')]);
    });

    test('empty text yields nothing', () {
      expect(splitLinks(''), isEmpty);
    });

    test('a link between words', () {
      expect(splitLinks('see https://example.com/shop for more'), const [
        LinkPlain('see '),
        LinkUrl('https://example.com/shop'),
        LinkPlain(' for more'),
      ]);
    });

    test('a link that is the whole text', () {
      expect(splitLinks('http://example.com'), const [LinkUrl('http://example.com')]);
    });

    test('several links, and a line break ends one', () {
      expect(links('https://a.example/1\nhttps://b.example/2 http://c.example'), [
        'https://a.example/1',
        'https://b.example/2',
        'http://c.example',
      ]);
    });

    test('query, fragment, port and percent-encoding stay in the link', () {
      const url = 'https://example.com:8080/a%20b/c?x=1&y=2#top';
      expect(links('go $url now'), [url]);
    });

    test('the scheme may be written in capitals', () {
      expect(links('HTTPS://Example.com/A'), ['HTTPS://Example.com/A']);
    });

    test('a bare domain is not a link', () {
      expect(links('find me at example.com or www.example.com'), isEmpty);
    });

    test('other schemes are not links', () {
      expect(
        links('ftp://example.com mailto:a@example.com javascript:alert(1) '
            'file:///etc/passwd intent://x#Intent;end'),
        isEmpty,
      );
    });

    test('a scheme glued to a word is not a link', () {
      expect(links('xhttps://example.com'), isEmpty);
    });

    test('a scheme with no host is not a link', () {
      expect(links('https:// and https://. and http:///path'), isEmpty);
    });
  });

  group('splitLinks — where a link ends', () {
    test('sentence punctuation stays outside', () {
      expect(links('Look: https://example.com/a.'), ['https://example.com/a']);
      expect(links('https://example.com/a, then'), ['https://example.com/a']);
      expect(links('Is it https://example.com/a?'), ['https://example.com/a']);
      expect(links('Wow https://example.com/a!!!'), ['https://example.com/a']);
    });

    test('a dot inside the address is kept', () {
      expect(links('https://example.com/file.png'), ['https://example.com/file.png']);
    });

    test('a bracket around the link stays outside', () {
      expect(links('(https://example.com/a)'), ['https://example.com/a']);
      expect(links('[my shop: https://example.com/a].'), ['https://example.com/a']);
    });

    test('a balanced bracket inside the address is kept', () {
      expect(links('https://en.wikipedia.org/wiki/Pixel_(art)'),
          ['https://en.wikipedia.org/wiki/Pixel_(art)']);
      expect(links('(see https://en.wikipedia.org/wiki/Pixel_(art))'),
          ['https://en.wikipedia.org/wiki/Pixel_(art)']);
    });

    test('quotes and angle brackets end the link', () {
      expect(links('"https://example.com/a"'), ['https://example.com/a']);
      expect(links('<https://example.com/a>'), ['https://example.com/a']);
    });

    test('non-ASCII text right after the address is not swallowed', () {
      expect(links('https://example.com/aを見てください'), ['https://example.com/a']);
      expect(links('看这里https://example.com/a。谢谢'), ['https://example.com/a']);
      expect(links('см. https://example.com/a…'), ['https://example.com/a']);
    });

    test('mention markup right after the address is not swallowed', () {
      expect(links('https://example.com/a<@t5>'), ['https://example.com/a']);
    });
  });

  group('splitLinks — invariants', () {
    const samples = [
      '',
      'plain',
      'https://example.com',
      'a https://example.com/x. b (http://y.example) c',
      'https://. https:// xhttp://no.example',
      'みてhttps://example.com/aを。',
      'https://example.com/a\n\nhttps://example.com/b',
    ];

    test('the pieces join back into the text', () {
      for (final s in samples) {
        final joined = splitLinks(s)
            .map((p) => switch (p) {
                  LinkPlain(:final text) => text,
                  LinkUrl(:final url) => url,
                })
            .join();
        expect(joined, s);
      }
    });

    test('no empty piece and no two plain pieces in a row', () {
      for (final s in samples) {
        final pieces = splitLinks(s);
        for (var i = 0; i < pieces.length; i++) {
          final p = pieces[i];
          if (p is LinkPlain) {
            expect(p.text, isNotEmpty);
            if (i > 0) expect(pieces[i - 1], isNot(isA<LinkPlain>()));
          }
        }
      }
    });

    test('hasLink agrees with splitLinks', () {
      expect(hasLink('no'), isFalse);
      expect(hasLink('yes https://example.com'), isTrue);
    });
  });

  group('parseWebLink — what the app will open', () {
    test('http and https with a host', () {
      expect(parseWebLink('https://example.com/a')?.host, 'example.com');
      expect(parseWebLink('http://example.com')?.host, 'example.com');
    });

    test('the host is what follows any user-info, not what precedes it', () {
      // The classic disguise: the reader sees a trusted name first.
      expect(parseWebLink('https://trusted.example@evil.example/login')?.host,
          'evil.example');
    });

    test('everything else is refused', () {
      expect(parseWebLink('ftp://example.com'), isNull);
      expect(parseWebLink('javascript:alert(1)'), isNull);
      expect(parseWebLink('https://'), isNull);
      expect(parseWebLink('example.com'), isNull);
      expect(parseWebLink(''), isNull);
    });
  });
}
