// What Effects and Live layer kinds are called on screen, and the symbol a Live layer wears
// on its tile (ADR 0064). The kinds are the engine's spec tokens.
// l10n-ignore-file: engine spec tokens, never shown as they are

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../makapix_icon.dart';
import '../tools.dart';

/// What an Effect kind is called on screen.
String fxName(AppLocalizations l, String kind) => switch (kind) {
      'outline' => l.toolOutline,
      'shadow' => l.fxNameShadow,
      'color' => l.fxNameColor,
      'gradient' => l.fxNameGradient,
      'transform' => l.fxNameTransform,
      'hsv' => l.toolHsv,
      'bc' => l.toolBrightness,
      'levels' => l.toolLevels,
      'invert' => l.toolInvert,
      'palettize' => l.fxNamePalettize,
      _ => kind,
    };

/// The tool whose icon an Effect kind wears, for the kinds that have a matching tool.
const Map<String, String> _fxKindTool = {
  'outline': 'Outline',
  'gradient': 'Gradient',
  'hsv': 'HsvShift',
  'bc': 'BrightnessContrast',
  'levels': 'Levels',
  'invert': 'Invert',
};

/// The symbol an Effect kind wears on its card in the Add effect sheet: its tool's icon when
/// a tool does the same thing (so the two never drift apart), a drawing of its own otherwise.
Widget fxKindIcon(String kind, {required double size, Color? color}) {
  final own = switch (kind) {
    'shadow' => MpxIcons.fxShadow,
    'color' => MpxIcons.fxColor,
    'transform' => MpxIcons.fxTransform,
    'palettize' => MpxIcons.fxPalettize,
    _ => null,
  };
  if (own != null) return MakapixIcon(own, size: size, color: color);
  final dsl = _fxKindTool[kind];
  for (final t in tools) {
    if (t.dsl == dsl) return t.iconWidget(size: size, color: color);
  }
  return Icon(Icons.auto_awesome, size: size, color: color);
}

/// What a Live layer kind is called on screen (its tool's name).
String liveKindName(AppLocalizations l, String kind) => switch (kind) {
      'shape' => l.toolShape,
      'line' => l.toolLine,
      'text' => l.toolText,
      'emoji' => l.toolEmoji,
      'gradient' => l.toolGradient,
      'curve' => l.toolCurve,
      _ => kind,
    };

/// The symbol a Live layer kind wears on its tile.
IconData liveKindIcon(String kind) => switch (kind) {
      'shape' => Icons.category_outlined,
      'line' => Icons.show_chart,
      'text' => Icons.title,
      'emoji' => Icons.emoji_emotions_outlined,
      'gradient' => Icons.gradient,
      'curve' => Icons.gesture,
      _ => Icons.auto_awesome,
    };
