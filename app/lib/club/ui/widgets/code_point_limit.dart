import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/member_text.dart';

export '../../models/member_text.dart';

/// Caps a field at [max] **code points**, the unit the server counts
/// (messages/0022-international-text/). Flutter's own `maxLength` counts grapheme clusters,
/// so a 128-character title of emoji sequences passed it and the server refused it.
///
/// Like Flutter's `LengthLimitingTextInputFormatter`, it lets an input method finish
/// composing before it cuts, cuts only between grapheme clusters, and never blocks
/// shortening text that was already over the cap (text loaded from the server).
class CodePointLimitFormatter extends TextInputFormatter {
  final int max;
  const CodePointLimitFormatter(this.max);

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.composing.isValid) return newValue;
    final n = codePointLength(newValue.text);
    if (n <= max) return newValue;
    final old = codePointLength(oldValue.text);
    if (n <= old) return newValue; // shrinking text that was already over the cap
    if (old >= max) return oldValue;
    final text = truncateToCodePoints(newValue.text, max);
    int clamp(int offset) => offset.clamp(0, text.length);
    return TextEditingValue(
      text: text,
      selection: newValue.selection.copyWith(
        baseOffset: clamp(newValue.selection.baseOffset),
        extentOffset: clamp(newValue.selection.extentOffset),
      ),
    );
  }
}

/// A `TextField.buildCounter` that counts [controller]'s text in code points against [max],
/// worded and colored as Flutter's own counter. It follows the controller by itself.
InputCounterWidgetBuilder codePointCounter(TextEditingController controller, int max) {
  return (context, {required currentLength, required isFocused, maxLength}) =>
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final n = codePointLength(controller.text);
          final theme = Theme.of(context);
          final style = theme.textTheme.bodySmall
              ?.copyWith(color: n > max ? theme.colorScheme.error : theme.hintColor);
          return Semantics(
            liveRegion: isFocused,
            label: MaterialLocalizations.of(context)
                .remainingTextFieldCharacterCount((max - n).clamp(0, max)),
            child: ExcludeSemantics(child: Text('$n/$max', style: style)),
          );
        },
      );
}
