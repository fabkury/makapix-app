// The alphabetical tool order of the Show/hide tools sheet and the pinned-tool picker
// (toolSortKey, toolsAlphabetical). Pure functions: no engine, no widgets.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

void main() {
  group('toolSortKey', () {
    test('folds case and accents', () {
      expect(toolSortKey('Épaisseur'), 'epaisseur');
      expect(toolSortKey('Lápis'), 'lapis');
      expect(toolSortKey('Größe'), 'grosse');
      expect(toolSortKey('Ёлка'), 'елка');
    });

    test('leaves CJK names as they are', () {
      expect(toolSortKey('消しゴム'), '消しゴム');
    });
  });

  group('toolsAlphabetical', () {
    for (final locale in AppLocalizations.supportedLocales) {
      test('$locale: every catalog tool once, in non-decreasing key order', () {
        final l = lookupAppLocalizations(locale);
        final sorted = toolsAlphabetical(l);
        expect(sorted.map((t) => t.dsl).toSet(), tools.map((t) => t.dsl).toSet());
        expect(sorted.length, tools.length);
        for (var i = 1; i < sorted.length; i++) {
          final a = toolSortKey(sorted[i - 1].name(l)), b = toolSortKey(sorted[i].name(l));
          expect(a.compareTo(b) <= 0, isTrue, reason: '"$a" before "$b"');
        }
      });
    }

    test('an accented initial sorts with its base letter', () {
      // Portuguese and French both have accented tool names; none may trail past "z".
      for (final code in ['pt', 'fr', 'es', 'de']) {
        final l = lookupAppLocalizations(Locale(code));
        final last = toolSortKey(toolsAlphabetical(l).last.name(l));
        expect(last.codeUnitAt(0) <= 'z'.codeUnitAt(0), isTrue, reason: '$code ends with "$last"');
      }
    });
  });
}
