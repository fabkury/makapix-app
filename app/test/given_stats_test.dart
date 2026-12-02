// The profile's "given" stats (server `messages/0015-given-stats/`): the four new `stats`
// fields, and the stats row that flips between received and given.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/auth/club_session.dart';
import 'package:makapix_club/club/auth/github_oauth.dart';
import 'package:makapix_club/club/config/club_config.dart';
import 'package:makapix_club/club/models/page.dart' as club;
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/models/server_config.dart';
import 'package:makapix_club/club/models/user_profile.dart';
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/feed_providers.dart';
import 'package:makapix_club/club/state/paged.dart';
import 'package:makapix_club/club/state/profile_providers.dart';
import 'package:makapix_club/club/state/publish_providers.dart';
import 'package:makapix_club/club/ui/follows_page.dart';
import 'package:makapix_club/club/ui/profile_page.dart';

import 'l10n/club_fixtures.dart';

class _SignedOutAuth extends AuthController {
  _SignedOutAuth._(ClubSession session, ClubConfig cfg)
      : super(session: session, api: ClubApiClient(session), oauth: GithubOAuth(cfg)) {
    state = const AuthState.signedOut();
  }

  factory _SignedOutAuth(ClubConfig cfg) => _SignedOutAuth._(ClubSession(config: cfg), cfg);

  @override
  Future<void> init() async {}
}

class _FakeProfile extends ProfileController {
  _FakeProfile(super.ref, super.sqid, UserProfile p) {
    state = AsyncValue.data(p);
  }

  @override
  Future<void> load() async {}
  @override
  Future<void> reload() async {}
}

/// Received figures that no given figure repeats, so a number on screen names its side.
UserProfile _profile({GivenStats? given, bool own = false}) => UserProfile(
      userKey: 'u-key-1',
      sqid: 't5',
      handle: 'PixelFab',
      bio: null,
      tagline: null,
      website: null,
      avatarUrl: null,
      reputation: 0,
      tagBadges: const [],
      stats: ProfileStats(
          totalPosts: 3,
          totalReactionsReceived: 310,
          totalViews: 1204,
          totalImpressions: 48112,
          followerCount: 128,
          given: given),
      isFollowing: false,
      isOwnProfile: own,
      isBlockedByViewer: false,
      highlights: const [],
    );

PagedNotifier<T> _empty<T>() {
  final n = PagedNotifier<T>((_) async => club.Page<T>(items: const []));
  n.loadInitial();
  return n;
}

Widget _harness(UserProfile profile) {
  final cfg = ClubConfig.defaultConfig;
  return ProviderScope(
    overrides: [
      authControllerProvider.overrideWith((ref) => _SignedOutAuth(cfg)),
      serverConfigProvider.overrideWith((ref) async => ClubServerConfig.fallback),
      profileProvider('t5').overrideWith((ref) => _FakeProfile(ref, 't5', profile)),
      ownerFeedProvider('u-key-1').overrideWith((ref) => _empty<Post>()),
      followersProvider('t5').overrideWith((ref) => _empty<PostOwner>()),
      followingProvider('t5').overrideWith((ref) => _empty<PostOwner>()),
    ],
    child: const MaterialApp(home: ProfilePage(sqid: 't5')),
  );
}

final _flip = find.byKey(const ValueKey('stats-flip'));

void main() {
  group('ProfileStats given fields', () {
    const received = {
      'total_posts': 42,
      'follower_count': 128,
      'total_reactions_received': 310,
      'total_views': 1204,
      'total_impressions': 48112,
    };

    test('an older server sends none: no given side', () {
      expect(ProfileStats.fromJson(received).given, isNull);
    });

    test('all four parse', () {
      final g = ProfileStats.fromJson({
        ...received,
        'following_count': 37,
        'total_reactions_given': 296,
        'total_views_given': 602,
        'total_impressions_given': 17897,
      }).given!;
      expect(g.followingCount, 37);
      expect(g.reactionsGiven, 296);
      expect(g.viewsGiven, 602);
      expect(g.impressionsGiven, 17897);
    });

    test('null views and impressions stay null (hidden), zero stays zero', () {
      final hidden = ProfileStats.fromJson({
        ...received,
        'following_count': 0,
        'total_reactions_given': 0,
        'total_views_given': null,
        'total_impressions_given': null,
      }).given!;
      expect(hidden.followingCount, 0);
      expect(hidden.viewsGiven, isNull);
      expect(hidden.impressionsGiven, isNull);

      final zero = ProfileStats.fromJson({
        ...received,
        'following_count': 1,
        'total_reactions_given': 0,
        'total_views_given': 0,
        'total_impressions_given': 0,
      }).given!;
      expect(zero.viewsGiven, 0);
      expect(zero.impressionsGiven, 0);
    });

    test('a follow that updates follower_count keeps the given side', () {
      final s = ProfileStats.fromJson({...received, 'following_count': 37})
          .copyWith(followerCount: 129);
      expect(s.followerCount, 129);
      expect(s.given!.followingCount, 37);
    });
  });

  group('profile stats row', () {
    testWidgets('no given figures: no flip chip, the received row as before', (tester) async {
      await tester.pumpWidget(_harness(_profile()));
      await tester.pumpAndSettle();
      expect(_flip, findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      expect(find.text('128'), findsOneWidget);
    });

    testWidgets('opens on received, flips to given and back', (tester) async {
      await tester.pumpWidget(_harness(_profile(
          given: const GivenStats(
              followingCount: 37,
              reactionsGiven: 296,
              viewsGiven: 602,
              impressionsGiven: 17897))));
      await tester.pumpAndSettle();

      expect(_flip, findsOneWidget);
      expect(find.byTooltip('Show what this member gave'), findsOneWidget);
      expect(find.text('Followers'), findsOneWidget);
      for (final n in ['128', '310', '1.2k', '48.1k']) {
        expect(find.text(n), findsOneWidget, reason: 'received $n');
      }
      expect(find.text('37'), findsNothing);

      await tester.tap(_flip);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Show what this member received'), findsOneWidget);
      expect(find.text('Followers'), findsNothing);
      expect(find.text('Following'), findsOneWidget);
      for (final n in ['37', '296', '602', '17.9k']) {
        expect(find.text(n), findsOneWidget, reason: 'given $n');
      }
      expect(find.text('3'), findsOneWidget); // posts: the same on both sides
      expect(find.text('128'), findsNothing);

      await tester.tap(_flip);
      await tester.pumpAndSettle();
      expect(find.text('Followers'), findsOneWidget);
      expect(find.text('128'), findsOneWidget);
    });

    testWidgets('hidden views and impressions draw a dash, not 0', (tester) async {
      await tester.pumpWidget(_harness(
          _profile(given: const GivenStats(followingCount: 37, reactionsGiven: 296))));
      await tester.pumpAndSettle();
      await tester.tap(_flip);
      await tester.pumpAndSettle();
      expect(find.text('–'), findsNWidgets(2));
      expect(find.text('0'), findsNothing);
      expect(find.text('296'), findsOneWidget);
    });

    testWidgets('the follow stat opens Followers when received, Following when given',
        (tester) async {
      await tester.pumpWidget(
          _harness(_profile(given: const GivenStats(followingCount: 37))));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Followers'));
      await tester.pumpAndSettle();
      expect(DefaultTabController.of(tester.element(find.byType(TabBar))).index, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(_flip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Following'));
      await tester.pumpAndSettle();
      expect(find.byType(FollowsPage), findsOneWidget);
      expect(DefaultTabController.of(tester.element(find.byType(TabBar))).index, 1);
    });

    testWidgets('given reactions open the Reacted tab; received ones are not tappable',
        (tester) async {
      // The shared Club fixture: a signed-in viewer on pixel_bob's profile (2345 given).
      final backend = fixtureBackend();
      await tester.pumpWidget(ProviderScope(
        overrides: clubOverrides(backend: backend),
        child: const MaterialApp(home: ProfilePage(sqid: 'b7')),
      ));
      await tester.pumpAndSettle();
      TabController tabs() => DefaultTabController.of(tester.element(find.byType(TabBar)));
      final gallery = tabs().index;

      await tester.tap(find.text('Reactions'));
      await tester.pumpAndSettle();
      expect(tabs().index, gallery);

      await tester.tap(_flip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2.3k'));
      await tester.pumpAndSettle();
      expect(tabs().index, tabs().length - 1); // Reacted is the last tab
      expect(tabs().index, isNot(gallery));
    });

    testWidgets('signed out there is no Reacted tab: given reactions do nothing',
        (tester) async {
      await tester.pumpWidget(_harness(
          _profile(given: const GivenStats(followingCount: 37, reactionsGiven: 296))));
      await tester.pumpAndSettle();
      await tester.tap(_flip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('296'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('296'), findsOneWidget);
      expect(find.byType(ProfilePage), findsOneWidget);
    });

    testWidgets('own profile: the chip flips the row without opening the dashboard',
        (tester) async {
      await tester.pumpWidget(_harness(
          _profile(own: true, given: const GivenStats(followingCount: 37))));
      await tester.pumpAndSettle();
      await tester.tap(_flip);
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);
      expect(find.text('37'), findsOneWidget);
    });
  });
}
