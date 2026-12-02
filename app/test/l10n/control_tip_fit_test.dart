// T5c (docs/i18n/TESTING.md): every control tip (ADR 0056) fits the help band, in every
// language.
//
// A control tip is the control's name in bold, a separator, and the tip, in the same fixed
// two-line band the tool tips use. A longer one is cut with an ellipsis, and the part that is
// cut is the end of the explanation. This lays out every one exactly as the band does
// (`HelpBand.controlTipSpan`) at the band's text width on a 360 px phone, with the widest symbol the
// band allows in front, and counts the lines.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/help_topics.dart';
import 'package:makapix_club/editor/widgets/help_band.dart';

import 'l10n_test_support.dart';

const double _lineHeight = HelpBand.fontSize * HelpBand.lineHeightFactor;

/// The band's text width on a screen [screen] px wide.
double _textWidth(double screen) =>
    screen - 2 * HelpBand.horizontalPadding - HelpBand.maxIconWidth - HelpBand.iconGap;

const double _phone = 360;

void main() {
  for (final locale in allLocales) {
    testWidgets('control tips fit two lines on a $_phone px phone — $locale', (tester) async {
      final l = l10nFor(locale);
      await pumpLocalized(
        tester,
        locale,
        Scaffold(
          body: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final topic in HelpTopic.values)
                SizedBox(
                  width: _textWidth(_phone),
                  child: Text.rich(HelpBand.controlTipSpan(
                      helpTopicName(l, topic), kHelpNameSeparator, helpTopicTip(l, topic))),
                ),
            ]),
          ),
        ),
        size: const Size(412, 915),
      );
      final tooLong = <String>[];
      for (final ro in paragraphs(tester)) {
        final lines = (ro.size.height / _lineHeight).round();
        if (lines > 2) tooLong.add('$lines lines: "${ro.text.toPlainText()}"');
      }
      expect(tooLong, isEmpty, reason: 'control tips cut off in the help band in $locale');
    });

    test('control tips are sentences with a name — $locale', () {
      final l = l10nFor(locale);
      for (final topic in HelpTopic.values) {
        final name = helpTopicName(l, topic), tip = helpTopicTip(l, topic);
        expect(name.trim(), isNotEmpty, reason: '$topic has a name');
        expect(tip, matches(RegExp(r'[.。]$')), reason: '$topic ends as a sentence: "$tip"');
        expect(tip, isNot(contains('—')), reason: '$topic: no em dashes');
      }
    });
  }
}
