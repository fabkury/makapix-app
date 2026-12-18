// International member text (messages/0022-international-text/): counting by code point,
// cutting between grapheme clusters, the avatar initial, and the handle refusal reason.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/auth/account_validators.dart';
import 'package:makapix_club/club/models/mention_markup.dart';
import 'package:makapix_club/club/ui/widgets/code_point_limit.dart';
import 'package:makapix_club/club/ui/widgets/mention_field.dart' show findMentionToken;
import 'package:makapix_club/l10n/app_localizations_en.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/share/image_share.dart' show capFileNameBytes, sanitizeShareFilename;

const family = '\u{1F469}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}'; // 7 code points, 11 units
const scriptP = '\u{1D4DF}'; // MATHEMATICAL BOLD SCRIPT CAPITAL P, outside the BMP

TextEditingValue v(String text) =>
    TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));

void main() {
  test('server limits count code points, not UTF-16 units', () {
    expect(family.length, 11);
    expect(codePointLength(family), 7);
    expect(codePointLength('$scriptP\u{1D4F2}'), 2);
  });

  group('truncateToCodePoints', () {
    test('returns the text when it fits', () {
      expect(truncateToCodePoints('abc', 3), 'abc');
    });
    test('never splits an emoji sequence', () {
      // 'a' + family = 8 code points; at 7 the family does not fit whole.
      expect(truncateToCodePoints('a$family', 7), 'a');
      expect(truncateToCodePoints('a$family', 8), 'a$family');
    });
    test('never strips the marks off a letter', () {
      const e = 'e\u0301\u0302'; // one grapheme, 3 code points
      expect(truncateToCodePoints('ab$e', 4), 'ab');
    });
    test('never splits a surrogate pair', () {
      expect(truncateToCodePoints('$scriptP$scriptP', 1), scriptP);
    });
  });

  group('handleInitial', () {
    test('takes the first grapheme, not the first UTF-16 unit', () {
      expect(handleInitial('$scriptP\u{1D4F2}\u{1D501}'), scriptP);
      expect(handleInitial('pixel'), 'P');
      expect(handleInitial('像素藝術'), '像');
    });
    test('keeps a letter with its accent', () {
      expect(handleInitial('e\u0301clair'), 'E\u0301');
    });
    test('caps stacked marks at 4 so old Zalgo text stays in the circle', () {
      final zalgo = 'z${'\u0300' * 29}algo';
      expect(handleInitial(zalgo), 'Z${'\u0300' * 4}');
    });
    test('empty handle', () {
      expect(handleInitial(''), '?');
      expect(handleInitial('  '), '?');
    });
  });

  group('CodePointLimitFormatter', () {
    const f = CodePointLimitFormatter(8);
    test('accepts text within the cap, emoji counted by code point', () {
      final out = f.formatEditUpdate(v(''), v('a$family'));
      expect(out.text, 'a$family');
    });
    test('cuts a paste between graphemes', () {
      final out = f.formatEditUpdate(v(''), v('ab$family'));
      expect(out.text, 'ab');
      expect(out.selection.baseOffset, 2);
    });
    test('refuses growth at the cap', () {
      final out = f.formatEditUpdate(v('abcdefgh'), v('abcdefghi'));
      expect(out.text, 'abcdefgh');
    });
    test('lets text already over the cap shrink', () {
      final out = f.formatEditUpdate(v('abcdefghijk'), v('abcdefghij'));
      expect(out.text, 'abcdefghij');
    });
    test('waits for an input method to finish composing', () {
      const composing = TextEditingValue(
          text: 'abcdefghij', composing: TextRange(start: 8, end: 10));
      expect(f.formatEditUpdate(v('abcdefgh'), composing).text, 'abcdefghij');
    });
  });

  group('capMarks', () {
    test('cuts a run of 29 marks to 4 and leaves ordinary text alone', () {
      final zalgo = 'z${'\u0300' * 29}a';
      expect(capMarks(zalgo), 'z${'\u0300' * 4}a');
      const ok = 'tie\u0301\u0302\u0303\u0304 แก้ไข 1\uFE0F\u20E3';
      expect(identical(capMarks(ok), ok), isTrue);
    });
    test('capMarksDeep reaches nested values and leaves keys and ids alone', () {
      final z = 'x${'\u0301' * 9}';
      final json = <String, dynamic>{
        'id': 42,
        'title': z,
        'owner': {'handle': 'ok', 'tagline': z},
        'tags': [z, 'plain'],
      };
      capMarksDeep(json);
      final capped = 'x${'\u0301' * 4}';
      expect(json['title'], capped);
      expect(json['owner']['tagline'], capped);
      expect(json['tags'], [capped, 'plain']);
      expect(json['id'], 42);
    });
  });

  group('code point neighbors', () {
    test('a letter outside the BMP is one step, not two', () {
      final s = 'a$scriptP';
      expect(codePointBefore(s, s.length), scriptP);
      expect(codePointAt(s, 1), scriptP);
      expect(codePointBefore(s, 0), isNull);
      expect(codePointAt(s, s.length), isNull);
    });
  });

  group('mentions with letters outside the BMP', () {
    const fancy = '$scriptP\u{1D4F2}\u{1D501}\u{1D4EE}\u{1D4F5}'; // 𝓟𝓲𝔁𝓮𝓵
    test('autocomplete finds the token', () {
      final text = 'hi @$fancy';
      final t = findMentionToken(text, text.length);
      expect(t, isNotNull);
      expect(t!.query, fancy);
    });
    test('a 33-code-point run is not a handle', () {
      final text = '@${scriptP * 33}';
      expect(findMentionToken(text, text.length), isNull);
      final ok = '@${scriptP * 32}';
      expect(findMentionToken(ok, ok.length), isNotNull);
    });
    test('an astral letter before @ makes it no mention', () {
      final out = serializeMentions('$scriptP@bob', const [PickedMention(handle: 'bob', sqid: 'X1')]);
      expect(out, '$scriptP@bob');
    });
    test('an astral letter after the handle makes it no mention', () {
      final out = serializeMentions('@bob$scriptP', const [PickedMention(handle: 'bob', sqid: 'X1')]);
      expect(out, '@bob$scriptP');
    });
  });

  group('file names from titles', () {
    test('keeps letters of every script', () {
      expect(sanitizeShareFilename('ピクセル 猫'), 'ピクセル_猫');
      expect(sanitizeShareFilename('Пиксель-арт'), 'Пиксель-арт');
    });
    test('stays under the byte limit without splitting a character', () {
      final name = capFileNameBytes('像' * 128); // 384 bytes
      expect(name, '像' * 40);
      expect(capFileNameBytes('a$family', maxBytes: 10), 'a');
    });
  });

  test('handle refusal too_many_marks has its own message', () {
    debugResetAppL10n();
    expect(handleReasonMessage('too_many_marks'), AppLocalizationsEn().handleTooManyMarks);
    expect(handleReasonMessage('something_new'), AppLocalizationsEn().handleUnavailable);
  });
}
