// What Effects and Live layer kinds are called on screen, and the symbol a Live layer wears
// on its tile (ADR 0064). The kinds are the engine's spec tokens.
// l10n-ignore-file: engine spec tokens, never shown as they are

import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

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

/// What a Live layer kind is called on screen (its tool's name).
String liveKindName(AppLocalizations l, String kind) => switch (kind) {
      'shape' => l.toolShape,
      'line' => l.toolLine,
      'text' => l.toolText,
      'emoji' => l.toolEmoji,
      'gradient' => l.toolGradient,
      _ => kind,
    };

/// The symbol a Live layer kind wears on its tile.
IconData liveKindIcon(String kind) => switch (kind) {
      'shape' => Icons.category_outlined,
      'line' => Icons.show_chart,
      'text' => Icons.title,
      'emoji' => Icons.emoji_emotions_outlined,
      'gradient' => Icons.gradient,
      _ => Icons.auto_awesome,
    };
