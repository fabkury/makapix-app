// Makapix Club app — Flutter entry point. Kept deliberately thin (Flutter requires
// lib/main.dart as the default build target); the neutral app root lives in app.dart
// and the two co-equal pillars in lib/editor/ and lib/club/.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'club/api/club_user_agent.dart';
import 'club/state/pulse_providers.dart';
import 'dev/battery_stats.dart';
import 'editor/emoji/emoji_licenses.dart';
import 'editor/live/live_flag.dart';
import 'editor/live/pre_live_backup.dart';
import 'editor/text/font_licenses.dart';
import 'l10n/app_locale.dart';
import 'shell/launch_pillar.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  BatteryStats.start(); // battery debug counters — compiled out of release builds
  registerPixelFontLicenses(); // the Text tool's fonts on About → Licenses (lazy, no I/O here)
  registerEmojiLicenses(); // the Emoji tool's pictures and names, likewise
  // The Club User-Agent (`MakapixClub/<version> (<platform>; …)`) resolves through platform
  // plugins, and the Dio clients capture it synchronously when built — so it is awaited here,
  // before any provider can construct one. Never throws; a plugin failure leaves the fallback.
  await ClubUserAgent.init();
  // A build with Live layers copies the drawings aside before it touches one (the editor
  // waits on the same run). Started here so it happens whichever pillar opens. Local files
  // only, never awaited on the launch path.
  if (liveLayersOn) unawaited(preLiveBackup());
  // Which pillar to mount first: the editor if that is where the user was within the last
  // 24 h (ADR 0035), else the Club. Decided before the first frame so nothing flashes; a
  // preferences hiccup means the Club. Never throws, bounded at 2 s.
  final launchPillar = await LaunchPillarMemory.read();
  // The language the user picked, if any — read before the first frame so the app never opens in
  // the device's language and then flips. Never throws, bounded at 2 s; null follows the device.
  final localeOverride = await AppLocalePrefs.read();
  // Whether the Club home opens on Pulse: only once an earlier session saw the server answer
  // for it (a server from before Pulse has nothing to show there). Never throws, bounded at 2 s.
  final pulseLanding = await PulseLandingMemory.read();
  // ProviderScope hosts the Riverpod state (Club social layer + the editor↔Club bridge).
  runApp(ProviderScope(
    overrides: [
      launchPillarProvider.overrideWithValue(launchPillar),
      initialAppLocaleProvider.overrideWithValue(localeOverride),
      pulseLandingProvider.overrideWithValue(pulseLanding),
    ],
    child: const MakapixApp(),
  ));
}
