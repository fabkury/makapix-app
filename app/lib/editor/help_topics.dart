// Control tips (ADR 0056): the help band at the bottom of the editor explains the control
// that was tapped last, not only the selected tool. Each explainable control is a [HelpTopic]:
// a name (the words on the control, or the words its symbol stands for) and one tip.
//
// This file is the catalog and nothing else: no widgets, no editor state, so the fit test
// (test/l10n/control_tip_fit_test.dart) can lay out every tip in every language without the
// engine. The editor decides when a topic is shown (`_showHelp` in editor_page.engine.dart)
// and which symbol leads it (`_helpTopicIcon` in editor_page.canvas.dart).
//
// To give one more control a control tip: add a value here with its two messages, add the
// `help…` message to all eight ARB files, and call `_showHelp` where the control is tapped.
import 'package:makapix_club/l10n/l10n.dart';

/// A control with a control tip. A control with several states that each need their own
/// words (a toggle's segments, the Constrain pill's modes) is one topic per state.
enum HelpTopic {
  // The Move tool's mode toggle.
  moveFrame,
  moveLayer,
  moveSelection,
  // Row-1 chips.
  wrap,
  slow,
  draft,
  aa,
  precision,
  hold,
  // The Constrain pill, one topic per mode.
  constrainFree,
  constrainStraight,
  constrainDiagonal,
  constrainIsometric,
}

/// The topic's name as the band shows it in front of the tip: the control's own label.
String helpTopicName(AppLocalizations l, HelpTopic topic) => switch (topic) {
      HelpTopic.moveFrame => l.optFrame,
      HelpTopic.moveLayer => l.optLayer,
      HelpTopic.moveSelection => l.optSelection,
      HelpTopic.wrap => l.optWrap,
      HelpTopic.slow => l.optSlow,
      HelpTopic.draft => l.optDraft,
      HelpTopic.aa => 'AA', // l10n-ignore: AA is never translated (GLOSSARY)
      HelpTopic.precision => l.optPrecision,
      HelpTopic.hold => l.optHold,
      HelpTopic.constrainFree => l.constrainNameFree,
      HelpTopic.constrainStraight => l.constrainNameStraight,
      HelpTopic.constrainDiagonal => l.constrainNameDiagonal,
      HelpTopic.constrainIsometric => l.constrainNameIsometric,
    };

/// The topic's tip: what the control does, in one or two short sentences.
String helpTopicTip(AppLocalizations l, HelpTopic topic) => switch (topic) {
      HelpTopic.moveFrame => l.helpMoveFrame,
      HelpTopic.moveLayer => l.helpMoveLayer,
      HelpTopic.moveSelection => l.helpMoveSelection,
      HelpTopic.wrap => l.helpWrap,
      HelpTopic.slow => l.helpSlow,
      HelpTopic.draft => l.helpDraft,
      HelpTopic.aa => l.helpAa,
      HelpTopic.precision => l.helpPrecision,
      HelpTopic.hold => l.helpHold,
      HelpTopic.constrainFree => l.helpConstrainFree,
      HelpTopic.constrainStraight => l.helpConstrainStraight,
      HelpTopic.constrainDiagonal => l.helpConstrainDiagonal,
      HelpTopic.constrainIsometric => l.helpConstrainIsometric,
    };

/// What stands between the name and the tip, in the band and in the floating tooltip.
const String kHelpNameSeparator = ' · '; // l10n-ignore: a middle dot, not words

/// The floating (hover / long-press) tooltip of a control that has a control tip: the same
/// name and tip the band shows, so the two never drift apart.
String helpTopicTooltip(AppLocalizations l, HelpTopic topic) =>
    '${helpTopicName(l, topic)}$kHelpNameSeparator${helpTopicTip(l, topic)}';
