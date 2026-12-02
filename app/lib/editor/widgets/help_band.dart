// The help band: the non-interactive strip at the very bottom of the editor. It keeps the tool
// buttons out of Android's bottom gesture zone and explains the selected tool, or, as a control
// tip (ADR 0056), the control that was tapped last.
import 'package:flutter/material.dart';

class HelpBand extends StatefulWidget {
  const HelpBand({
    super.key,
    required this.icon,
    required this.tip,
    this.name,
    this.separator = '',
    this.pulse,
    this.compact = false,
  });

  /// The symbol in front of the text: the tool's icon, or the tapped control's own symbol.
  final Widget icon;

  /// A control tip's name, set in a brighter, heavier face in front of [tip]. Null for a
  /// tool's tip, which is the sentence alone.
  final String? name;

  /// What stands between [name] and [tip].
  final String separator;

  final String tip;

  /// Changes each time a control tip is asked for. On a change to a non-null value the text
  /// starts bright and settles to its resting color, so the eye catches that the band answered.
  final Object? pulse;

  /// Landscape: one text line and a smaller minimum gesture pad.
  final bool compact;

  static const double fontSize = 11;
  static const double lineHeightFactor = 1.25;
  static const double horizontalPadding = 12;
  static const double iconGap = 8;

  /// The box a tool's icon is drawn in.
  static const double iconSize = 13;

  /// The widest a control tip's symbol may be (the Draft symbol is a small pill, wider than
  /// it is tall). The fit test lays every tip out at the width this leaves.
  static const double maxIconWidth = 24;

  static const Color restColor = Colors.white60;
  static const Color nameRestColor = Color(0xDEFFFFFF);
  static const Color pulseColor = Colors.white;
  static const Duration pulseDuration = Duration(milliseconds: 1100);

  static const TextStyle tipStyle =
      TextStyle(fontSize: fontSize, color: restColor, height: lineHeightFactor);
  static const TextStyle nameStyle = TextStyle(
      fontSize: fontSize, color: nameRestColor, height: lineHeightFactor, fontWeight: FontWeight.w700);

  /// The lines of text the band shows.
  static int linesFor({required bool compact}) => compact ? 1 : 2;

  /// The text of a control tip, as one span: the fit test measures exactly this.
  static TextSpan controlTipSpan(String name, String separator, String tip,
          {Color nameColor = nameRestColor, Color tipColor = restColor}) =>
      TextSpan(style: tipStyle.copyWith(color: tipColor), children: [
        TextSpan(text: name, style: nameStyle.copyWith(color: nameColor)),
        TextSpan(text: separator),
        TextSpan(text: tip),
      ]);

  @override
  State<HelpBand> createState() => _HelpBandState();
}

class _HelpBandState extends State<HelpBand> with SingleTickerProviderStateMixin {
  // 0 = just pulsed (bright), 1 = at rest. Starts at rest: a band that mounts with a control
  // tip already showing has nothing new to announce.
  late final AnimationController _settle =
      AnimationController(vsync: this, duration: HelpBand.pulseDuration, value: 1);

  @override
  void didUpdateWidget(HelpBand old) {
    super.didUpdateWidget(old);
    if (widget.pulse != null && widget.pulse != old.pulse) {
      _settle.forward(from: 0);
    } else if (widget.pulse == null && _settle.isAnimating) {
      _settle.value = 1; // back to a tool's tip: nothing to settle
    }
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reserve the system gesture inset (min 16, or 8 in compact mode) as empty space below the
    // text so the Android swipe-up-to-switch-app gesture isn't blocked by tool buttons.
    final inset = MediaQuery.of(context).viewPadding.bottom;
    final minPad = widget.compact ? 8.0 : 16.0;
    final gesturePad = inset < minPad ? minPad : inset;
    // FIXED height = exactly the text lines + top padding + the reserved gesture pad, so the
    // band never changes height (no reflow of the rest of the screen). The line grows with the
    // system font size; a tip longer than the lines then ends in an ellipsis.
    final lineH =
        MediaQuery.textScalerOf(context).scale(HelpBand.fontSize) * HelpBand.lineHeightFactor;
    final lines = HelpBand.linesFor(compact: widget.compact);
    final bandHeight = 6 + lineH * lines + 6 + gesturePad;
    final name = widget.name;
    return Container(
      key: const ValueKey('editor-help-band'), // the i18n sweeps find the band by this
      width: double.infinity,
      height: bandHeight,
      color: const Color(0xFF0E1012),
      padding: EdgeInsets.fromLTRB(
          HelpBand.horizontalPadding, 6, HelpBand.horizontalPadding, gesturePad),
      alignment: Alignment.topLeft,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: HelpBand.maxIconWidth, maxHeight: lineH),
          child: widget.icon,
        ),
        const SizedBox(width: HelpBand.iconGap),
        Expanded(
          child: name == null
              ? Text(
                  widget.tip,
                  style: HelpBand.tipStyle,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                )
              : AnimatedBuilder(
                  animation: _settle,
                  builder: (context, _) {
                    final t = Curves.easeOut.transform(_settle.value);
                    return Text.rich(
                      HelpBand.controlTipSpan(
                        name,
                        widget.separator,
                        widget.tip,
                        nameColor: Color.lerp(HelpBand.pulseColor, HelpBand.nameRestColor, t)!,
                        tipColor: Color.lerp(HelpBand.pulseColor, HelpBand.restColor, t)!,
                      ),
                      key: const ValueKey('help-band-control-tip'),
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
