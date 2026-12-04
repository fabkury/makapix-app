// Every operation the engine can put on a history step has a name in the shell, in every
// language (ADR 0063). The engine's list is read from its source as text, so this needs no
// engine binary and fails the day an operation is added on one side only.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/history/history_l10n.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// The codes `history::Op::code` returns: the string of every `Op::X => "code",` arm.
Set<String> _engineCodes() {
  final src = File('../crates/engine/src/history.rs').readAsStringSync();
  final arms = RegExp(r'Op::\w+ => "([a-z_]+)",').allMatches(src);
  return {for (final m in arms) m.group(1)!};
}

void main() {
  test('the shell names exactly the operations the engine has', () {
    final engine = _engineCodes();
    expect(engine.length, greaterThan(40), reason: 'the scan found the engine list');
    expect(historyOpCodes.toSet(), engine);
  });

  test('every operation has a name in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      for (final code in historyOpCodes) {
        expect(historyOpName(l, code).trim(), isNotEmpty, reason: '$locale $code');
      }
      for (final s in [l.historyTitle, l.historyStart, l.historyEmpty, l.historyShowSteps, l.historyHideSteps]) {
        expect(s.trim(), isNotEmpty, reason: '$locale');
      }
    }
  });

  test('step names are single-line and carry no ellipsis or em dash', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      for (final code in historyOpCodes) {
        final name = historyOpName(l, code);
        expect(name.contains('\n'), isFalse, reason: '$locale $code');
        expect(name.contains('…'), isFalse, reason: '$locale $code: a step is done, not a menu item');
        expect(name.contains('—'), isFalse, reason: '$locale $code');
      }
    }
  });

  test('the generic step is the fallback for a code this build does not know', () {
    final l = lookupAppLocalizations(const Locale('en'));
    expect(historyOpName(l, 'not_a_code'), l.historyOpEdit);
  });
}
