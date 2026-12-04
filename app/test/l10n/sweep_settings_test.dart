// T4 sweeps: Settings, its Notifications page, and the language picker.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/push/push_messaging.dart';
import 'package:makapix_club/club/state/push_controller.dart';
import 'package:makapix_club/club/ui/notification_settings_page.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/settings_page.dart';
import 'package:makapix_club/ui/language_page.dart';

import 'club_fixtures.dart';
import 'sweep.dart';

void main() {
  sweepScreen(
    'Settings, signed in',
    build: () => const SettingsPage(),
    overrides: (_) => clubOverrides(signedIn: true),
  );

  sweepScreen(
    'Settings, signed out',
    build: () => const SettingsPage(),
    overrides: (_) => clubOverrides(signedIn: false),
  );

  // On a desktop: the switches, under the line that says this device gets no notifications.
  sweepScreen(
    'Notification settings, device without push',
    build: () => const NotificationSettingsPage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  // On a phone that has not allowed notifications, as a moderator (the fifth switch).
  sweepScreen(
    'Notification settings, moderator, permission off',
    build: () => const NotificationSettingsPage(),
    backend: fixtureBackend,
    overrides: (b) => [
      ...clubOverrides(backend: b, me: fixtureModerator()),
      pushMessagingProvider.overrideWithValue(FakePush()),
    ],
  );

  // The same, after the system prompt was refused: the hint replaces the button.
  sweepScreen(
    'Notification settings, permission refused',
    build: () => const NotificationSettingsPage(),
    backend: fixtureBackend,
    overrides: (b) => [
      ...clubOverrides(backend: b),
      pushMessagingProvider.overrideWithValue(FakePush()),
    ],
    act: (tester) => tester.tap(find.byType(TextButton)),
  );

  // The one-time question over the Notifications page.
  sweepScreen(
    'Notifications, turn-on question',
    build: () => const NotificationsPage(),
    backend: fixtureBackend,
    overrides: (b) => [
      ...clubOverrides(backend: b),
      pushMessagingProvider.overrideWithValue(FakePush(current: PushPermission.notDetermined)),
    ],
    allowLatin: const ['8-bit', '16-bit', '32-bit'],
    allowTruncated: [RegExp('.')],
  );

  sweepScreen(
    'Language picker',
    build: () => const LanguagePage(),
    // The picker lists each language under its own name, in its own script.
    allowLatin: const ['Deutsch', 'English', 'Español', 'Français', 'Português (Brasil)'],
  );
}
