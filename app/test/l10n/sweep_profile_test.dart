// T4 sweeps: profiles, the profile editor, follows, reactions, remixes, the artist dashboard,
// and post statistics (batch C4).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/user_profile.dart';
import 'package:makapix_club/club/ui/artist_dashboard_page.dart';
import 'package:makapix_club/club/ui/displayed_on_page.dart';
import 'package:makapix_club/club/ui/edit_profile_page.dart';
import 'package:makapix_club/club/ui/follows_page.dart';
import 'package:makapix_club/club/ui/my_remixes_page.dart';
import 'package:makapix_club/club/ui/post_stats_page.dart';
import 'package:makapix_club/club/ui/profile_banner_page.dart';
import 'package:makapix_club/club/ui/profile_page.dart';
import 'package:makapix_club/club/ui/reactions_page.dart';
import 'package:makapix_club/club/ui/widgets/stats_widgets.dart';

import 'club_fixtures.dart';
import 'sweep.dart';

// Fixture bio / tagline / stats content that reads the same in any language.
const _fixture = ['8-bit', '16-bit'];

void main() {
  sweepScreen(
    'Profile, someone else',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Profile, someone else, stats row flipped to given',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) => tester.tap(find.byKey(const ValueKey('stats-flip'))),
  );

  sweepScreen(
    'Profile, someone else, menu open (moderator)',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    allowLatin: _fixture,
    act: (tester) => tester.tap(find.byIcon(Icons.more_vert)),
  );

  sweepScreen(
    'Profile, block dialog',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await settleOpen(tester);
      await tester.tap(find.byIcon(Icons.block));
    },
  );

  sweepScreen(
    'Profile, blocked user',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: () => fixtureBackend()
      ..on('GET', r'/user/u/b7/profile', (_) => fixtureProfileJson(blocked: true)),
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Profile, own (empty gallery)',
    build: () => const ProfilePage(sqid: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Profile, signed out',
    build: () => const ProfilePage(sqid: 'b7'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(signedIn: false, backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Edit profile',
    build: () => EditProfilePage(profile: UserProfile.fromJson(fixtureProfileJson(own: true))),
    overrides: (b) => clubOverrides(),
    allowLatin: _fixture,
  );

  // The fixtures carry no artwork URL (no network in tests), so the preview is the empty box;
  // the slider, its labels, the hint and the button are what the sweep is for.
  sweepScreen(
    'Profile banner, from an artwork',
    build: () => const ProfileBannerPage(
        initial: BannerCandidate(postSqid: 'p1', artUrl: '', width: 64, height: 64)),
    overrides: (b) => clubOverrides(),
  );

  sweepScreen(
    'Profile banner, picker with nothing chosen (empty list)',
    build: () => const ProfileBannerPage(
        picker: BannerPickerSource(userKey: 'u-key-1', sqid: 't5')),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Profile banner, picker with a banner (empty list)',
    build: () => const ProfileBannerPage(
        initial: BannerCandidate(postSqid: 'p1', artUrl: '', width: 64, height: 64),
        picker: BannerPickerSource(userKey: 'u-key-1', sqid: 't5')),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Followers and following',
    build: () => const FollowsPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Reactions',
    build: () => ReactionsPage(post: fixturePost(1, title: '')),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Displayed on',
    build: () => DisplayedOnPage(post: fixturePost(1, title: '')),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    // Player models are device names, shown as the server sends them.
    allowLatin: const ['p3a', 'Pixel Jukebox'],
  );

  sweepScreen(
    'Displayed on, signed out',
    build: () => DisplayedOnPage(post: fixturePost(1, title: '')),
    overrides: (_) => clubOverrides(signedIn: false),
  );

  sweepScreen(
    'Remixes of my works',
    build: () => const MyRemixesPage(),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    // One-line rows, ellipsized by design.
    allowTruncated: [RegExp('@pixel_bob')],
  );

  sweepScreen(
    'Remixes of my works, empty',
    build: () => const MyRemixesPage(),
    backend: () => fixtureBackend()..on('GET', r'/me/remixes', (_) => {'items': const []}),
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Artist dashboard',
    build: () => const ArtistDashboardPage(userKey: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Artist dashboard, bottom (totals, breakdowns)',
    build: () => const ArtistDashboardPage(userKey: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) async {
      await tester.drag(find.byKey(const ValueKey('stats-metric-views')), const Offset(0, -700));
    },
  );

  sweepScreen(
    'Artist dashboard, impressions, members only, a day read out',
    build: () => const ArtistDashboardPage(userKey: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) async {
      await tester.tap(find.byKey(const ValueKey('stats-metric-impressions')));
      await settleOpen(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('stats-chart')));
      await settleOpen(tester);
      await tester.tap(find.byKey(const ValueKey('stats-chart')));
      await settleOpen(tester);
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await settleOpen(tester);
      await tester.tap(find.byType(CheckedPopupMenuItem<bool>).last);
    },
  );

  sweepScreen(
    'Artist dashboard, whose activity menu',
    build: () => const ArtistDashboardPage(userKey: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) => tester.tap(find.byIcon(Icons.filter_alt_outlined)),
  );

  sweepScreen(
    'Artist dashboard, artworks',
    build: () => const ArtistDashboardPage(userKey: 't5'),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) => tester.tap(find.byType(Tab).last),
  );

  sweepScreen(
    'Post statistics',
    build: () => PostStatsPage(artwork: StatsArtwork.ofPost(fixturePost(1))),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
  );

  sweepScreen(
    'Post statistics, bottom (breakdowns, footer)',
    build: () => PostStatsPage(artwork: StatsArtwork.ofPost(fixturePost(1, title: ''))),
    backend: fixtureBackend,
    overrides: (b) => clubOverrides(backend: b),
    allowLatin: _fixture,
    act: (tester) => tester.drag(find.byKey(const ValueKey('stats-artwork')), const Offset(0, -1200)),
  );
}
