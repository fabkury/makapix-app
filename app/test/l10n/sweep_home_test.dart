// T4 sweeps: the Club home and its pages — Contribute, the feeds, search — plus notifications,
// the hashtag feed, the comments page, and the About dialog (batch C3).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/state/live_impressions.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/about_dialog.dart';
import 'package:makapix_club/club/ui/club_home_page.dart';
import 'package:makapix_club/club/ui/comments_page.dart';
import 'package:makapix_club/club/ui/contribute_page.dart';
import 'package:makapix_club/club/ui/hashtag_feed_page.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/search_page.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'club_fixtures.dart';
import 'sweep.dart';

const _commentBodies = ['8-bit', '16-bit', '32-bit', '64-bit'];

/// The community rules already accepted, so the home is not covered by the rules gate.
const _rulesAccepted = <String, Object>{kRulesPrefKey: kRulesVersion};

/// One row of `GET /live/impressions`.
Map<String, dynamic> _showing(String id, int post,
        {String? model, bool web = false, String title = 'Sunset Tower', int secondsAgo = 20}) =>
    {
      'id': id,
      'shown_at':
          DateTime.now().toUtc().subtract(Duration(seconds: secondsAgo)).toIso8601String(),
      'device_model': model,
      'web_player': web,
      'post': fixturePostJson(post, title: title),
    };

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Makapix Club',
      packageName: 'club.makapix.app',
      version: '1.11.0',
      buildNumber: '38',
      buildSignature: '',
    );
  });

  sweepScreen(
    'Club home, Recent feed',
    prefs: _rulesAccepted,
    build: () => const ClubHomePage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    act: (tester) => tester.tap(find.byIcon(Icons.visibility_outlined)),
  );

  // The landing page: one card of every kind.
  sweepScreen(
    'Club home, Pulse',
    prefs: _rulesAccepted,
    build: () => const ClubHomePage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: const ['p3a', ..._commentBodies],
  );

  // A server from before Pulse answers 404: the page says it is coming.
  sweepScreen(
    'Club home, Pulse before the server has it',
    prefs: _rulesAccepted,
    build: () => const ClubHomePage(),
    backend: () => fixtureBackend()..on('GET', r'/pulse', (_) => const FakeStatus(404)),
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Club home, menu open (moderator)',
    prefs: _rulesAccepted,
    build: () => const ClubHomePage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    act: (tester) => tester.tap(find.byIcon(Icons.menu)),
    allowLatin: const ['p3a', ..._commentBodies], // Pulse shows behind the menu
  );

  sweepScreen(
    'Club home, signed in from the cached identity while offline',
    prefs: _rulesAccepted,
    build: () => const ClubHomePage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(offline: true, backend: b),
    allowLatin: const ['p3a', ..._commentBodies],
  );

  sweepScreen(
    'Contribute page',
    build: () => const Scaffold(body: ContributePage()),
    overrides: (b) => clubOverrides(),
  );

  // "Live on players" (messages/0021-live-impressions/): one row per kind of device, each
  // with its own sentence. An artwork's title and its artist's handle are user text, cut with
  // an ellipsis by design where the row's two lines do not hold them.
  sweepScreen(
    'Contribute page, with Live on players',
    build: () => const Scaffold(body: ContributePage()),
    backend: () => FakeBackend()
      ..on('GET', '/live/impressions', (_) => {
            'items': [
              _showing('a', 1, model: 'p3a'),
              _showing('b', 2, web: true, secondsAgo: 200),
              _showing('c', 3, title: '', secondsAgo: 2000),
            ],
          }),
    overrides: (b) => [
      ...clubOverrides(backend: b, config: const {'live_impressions': true}),
      liveStreamUpProvider.overrideWithValue(true),
    ],
    allowLatin: const ['p3a', 'Sunset Tower', 'pixel_bob'],
    allowTruncated: const ['pixel_bob'],
    drain: const Duration(seconds: 1),
  );

  sweepScreen(
    'Search, before a query',
    build: () => const Scaffold(body: SafeArea(child: SearchView())),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Search, users tab',
    build: () => const Scaffold(body: SafeArea(child: SearchView())),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    act: (tester) => tester.tap(find.byType(Tab).at(1)),
  );

  sweepScreen(
    'Search, hashtags tab',
    build: () => const Scaffold(body: SafeArea(child: SearchView())),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    act: (tester) => tester.tap(find.byType(Tab).at(2)),
  );

  sweepScreen(
    'Notifications',
    build: () => const NotificationsPage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _commentBodies,
    // A notification is two lines, ellipsized by design; the long ones (trust, approval)
    // run past that in every language, English included.
    allowTruncated: [RegExp('.')],
  );

  sweepScreen(
    'Notifications, empty',
    build: () => const NotificationsPage(),
    backend: () =>
        fixtureBackend()..on('GET', r'/social-notifications/', (_) => {'items': const []}),
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Hashtag feed, empty',
    build: () => const HashtagFeedPage(tag: 'wip'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Comments page',
    build: () => CommentsPage(post: fixturePost(1, title: '')),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _commentBodies,
  );

  sweepScreen(
    'About dialog',
    build: () => Opener((context, ref) => showMakapixAboutDialog(context)),
    overrides: (b) => clubOverrides(),
    act: tapOpener,
    // A repository address is one long unbreakable string; it wraps wherever it must.
    allowTruncated: const ['github.com'],
    // Repository addresses and the author's name are shown as written.
    allowLatin: const [
      'github.com/fabkury/makapix-app',
      'github.com/fabkury/makapix',
      'Fabrício Kury',
      'Google Play',
      'App Store',
    ],
  );
}
