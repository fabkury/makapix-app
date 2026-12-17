// Profile banners (server messages/0011-profile-banner/): the model and its launch signals, the
// crop math, what the picker may offer, the profile header in its three states, and the banner
// editor's drag, slider and save.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/api/profile_api.dart';
import 'package:makapix_club/club/auth/club_session.dart';
import 'package:makapix_club/club/auth/github_oauth.dart';
import 'package:makapix_club/club/config/club_config.dart';
import 'package:makapix_club/club/models/club_error.dart';
import 'package:makapix_club/club/models/page.dart' as club;
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/models/server_config.dart';
import 'package:makapix_club/club/models/user_profile.dart';
import 'package:makapix_club/club/state/api_providers.dart';
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/feed_providers.dart';
import 'package:makapix_club/club/state/paged.dart';
import 'package:makapix_club/club/state/profile_providers.dart';
import 'package:makapix_club/club/state/publish_providers.dart';
import 'package:makapix_club/club/ui/profile_banner_page.dart';
import 'package:makapix_club/club/ui/profile_page.dart';
import 'package:makapix_club/club/ui/widgets/banner_art.dart';
import 'package:makapix_club/l10n/app_localizations.dart';

Map<String, dynamic> _bannerJson({int position = 30}) => {
      'post_sqid': 'k3Xb',
      'art_url': 'https://vault.makapix.club/a/b.webp',
      'width': 64,
      'height': 64,
      'frame_count': 4,
      'title': 'Night market',
      'position': position,
      'owner_handle': 'ana',
      'owner_public_sqid': 'u7Qe',
    };

Map<String, dynamic> _profileJson([Map<String, dynamic> extra = const {}]) => {
      'user_key': 'u-key-1',
      'public_sqid': 't5',
      'handle': 'PixelFab',
      'stats': const <String, dynamic>{},
      'highlights': const [],
      ...extra,
    };

Post _post(int id,
        {String ownerKey = 'u-key-1',
        bool public = true,
        bool hiddenByUser = false,
        bool hiddenByMod = false,
        String kind = 'artwork',
        String artUrl = 'https://vault.makapix.club/x.png'}) =>
    Post.fromJson({
      'id': id,
      'public_sqid': 'p$id',
      'kind': kind,
      'title': 'post $id',
      'art_url': artUrl,
      'width': 64,
      'height': 64,
      'frame_count': 1,
      'owner': {'user_key': ownerKey, 'public_sqid': 's', 'handle': 'h'},
      'public_visibility': public,
      'hidden_by_user': hiddenByUser,
      'hidden_by_mod': hiddenByMod,
    });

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

/// Records `PUT /user/me/banner` calls; answers with [answer] or throws [error].
class _FakeProfileApi extends ProfileApi {
  _FakeProfileApi() : super(ClubApiClient(ClubSession(config: ClubConfig.defaultConfig)));

  final List<(String, int)> sets = [];
  ClubError? error;

  @override
  Future<ProfileBanner?> setBanner(String postSqid, int position) async {
    sets.add((postSqid, position));
    if (error != null) throw error!;
    return ProfileBanner(postSqid: postSqid, artUrl: 'https://x/y.png', position: position);
  }
}

Widget _profileHarness(UserProfile profile) {
  final cfg = ClubConfig.defaultConfig;
  return ProviderScope(
    overrides: [
      authControllerProvider.overrideWith((ref) => _SignedOutAuth(cfg)),
      serverConfigProvider.overrideWith((ref) async => ClubServerConfig.fallback),
      profileProvider('t5').overrideWith((ref) => _FakeProfile(ref, 't5', profile)),
      ownerFeedProvider('u-key-1').overrideWith((ref) {
        final n = PagedNotifier<Post>((_) async => club.Page<Post>(items: const []));
        n.loadInitial();
        return n;
      }),
    ],
    child: const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ProfilePage(sqid: 't5'),
    ),
  );
}

// The header used to draw a generated pixel pattern when it had no art; it must not come back.
final _pattern = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter.runtimeType.toString().contains('Pattern'));
const _bannerKey = ValueKey('profile-banner');

void main() {
  group('ProfileBanner', () {
    test('parses the server object', () {
      final b = ProfileBanner.fromJson(_bannerJson())!;
      expect(b.postSqid, 'k3Xb');
      expect(b.artUrl, 'https://vault.makapix.club/a/b.webp');
      expect((b.width, b.height, b.frameCount), (64, 64, 4));
      expect(b.title, 'Night market');
      expect(b.position, 30);
      expect(b.ownerHandle, 'ana');
      expect(b.ownerSqid, 'u7Qe');
    });

    test('defaults: position 50, one frame; out-of-range position is clamped', () {
      final b = ProfileBanner.fromJson({'post_sqid': 'a', 'art_url': 'u'})!;
      expect((b.position, b.frameCount), (50, 1));
      expect(ProfileBanner.fromJson(_bannerJson(position: 250))!.position, 100);
      expect(ProfileBanner.fromJson(_bannerJson(position: -4))!.position, 0);
    });

    test('null, a non-object, or one that cannot be drawn or opened is no banner', () {
      expect(ProfileBanner.fromJson(null), isNull);
      expect(ProfileBanner.fromJson('k3Xb'), isNull);
      expect(ProfileBanner.fromJson({'post_sqid': 'a', 'art_url': ''}), isNull);
      expect(ProfileBanner.fromJson({'post_sqid': '', 'art_url': 'u'}), isNull);
    });
  });

  group('UserProfile.banner', () {
    test('null or absent: no banner', () {
      expect(UserProfile.fromJson(_profileJson({'banner': null})).banner, isNull);
      expect(UserProfile.fromJson(_profileJson()).banner, isNull);
    });

    test('an object is the banner', () {
      final p = UserProfile.fromJson(_profileJson({'banner': _bannerJson()}));
      expect(p.banner!.postSqid, 'k3Xb');
    });

    test('withBanner replaces and removes; copyWith keeps it', () {
      final p = UserProfile.fromJson(_profileJson({'banner': _bannerJson()}));
      expect(p.copyWith(isFollowing: true).banner!.postSqid, 'k3Xb');
      expect(p.withBanner(null).banner, isNull);
      const other = ProfileBanner(postSqid: 'zz', artUrl: 'u');
      expect(p.withBanner(other).banner!.postSqid, 'zz');
    });
  });

  group('launch signal', () {
    test('absent config key: choosing stays hidden', () {
      final c = ClubServerConfig.fromJson(const {});
      expect(c.profileBannerPositionMax, isNull);
      expect(c.profileBannerEnabled, isFalse);
      expect(ClubServerConfig.fallback.profileBannerEnabled, isFalse);
    });

    test('present config key', () {
      final c = ClubServerConfig.fromJson(const {'profile_banner_position_max': 100});
      expect(c.profileBannerPositionMax, 100);
      expect(c.profileBannerEnabled, isTrue);
    });
  });

  test('banner_post_not_eligible has the app\'s own message', () {
    final e = ClubError.fromBody(403, {
      'error': {'code': 'banner_post_not_eligible', 'message': 'server prose'}
    });
    expect(e.specific, isTrue);
    expect(e.serverText, isNull);
    expect(e.describe('Could not set the profile banner.'),
        "This artwork can't be a banner. Another member's artwork must be approved for public release first.");
  });

  group('crop math', () {
    test('alignment is CSS object-position 50% {position}%', () {
      expect(bannerAlignment(0), const Alignment(0, -1));
      expect(bannerAlignment(50), Alignment.center);
      expect(bannerAlignment(100), const Alignment(0, 1));
      expect(bannerAlignment(25).y, closeTo(-0.5, 1e-9));
      expect(bannerAlignment(400), const Alignment(0, 1));
    });

    test('travel is the part cropped off top and bottom', () {
      // A square artwork across a 360 x 120 strip is shown 360 tall: 240 hidden.
      expect(
          bannerTravel(frameWidth: 360, frameHeight: 120, artWidth: 64, artHeight: 64), 240);
      // Wider than the strip: the crop is left and right, nothing to slide.
      expect(
          bannerTravel(frameWidth: 360, frameHeight: 120, artWidth: 128, artHeight: 16), 0);
      // Unknown dimensions.
      expect(bannerTravel(frameWidth: 360, frameHeight: 120, artWidth: 0, artHeight: 0), 0);
    });

    test('dragging the artwork down moves the focus up, and the reverse', () {
      expect(bannerPositionAfterDrag(startPosition: 50, dy: 24, travel: 240), 40);
      expect(bannerPositionAfterDrag(startPosition: 50, dy: -24, travel: 240), 60);
      expect(bannerPositionAfterDrag(startPosition: 50, dy: 9999, travel: 240), 0);
      expect(bannerPositionAfterDrag(startPosition: 50, dy: -9999, travel: 240), 100);
      expect(bannerPositionAfterDrag(startPosition: 37, dy: 80, travel: 0), 37);
    });
  });

  group('whole artwork pixels', () {
    test('the crop: every column and whole rows, or every row and whole columns', () {
      final tall = BannerCrop.of(
          frameWidth: 360, frameHeight: 120, artWidth: 64, artHeight: 64, position: 100)!;
      expect((tall.cols, tall.rows, tall.left, tall.top), (64, 21, 0, 43));
      final wide =
          BannerCrop.of(frameWidth: 360, frameHeight: 120, artWidth: 128, artHeight: 16)!;
      expect((wide.cols, wide.rows, wide.left, wide.top), (48, 16, 40, 0));
      expect(BannerCrop.of(frameWidth: 360, frameHeight: 120, artWidth: 0, artHeight: 0), isNull);
    });

    test('unknown size: the strip keeps its target height', () {
      expect(
          bannerStripHeight(
              frameWidth: 360, targetHeight: 120, artWidth: 0, artHeight: 0, dpr: 3),
          120);
    });

    // What the image is really painted with: the part of the artwork that BoxFit.cover and the
    // crop's alignment select. Each edge must sit on a pixel boundary, to within the half
    // device pixel that rounding the strip's height costs (nearest neighbor samples the middle
    // of a device pixel, so that much shows nothing of the next artwork pixel).
    test('every device, artwork and focus: no edge cuts through a pixel', () {
      for (final (width, dpr, target) in [
        (1080 / 2.4375, 2.4375, 120.0),
        (1344 / 2.8, 2.8, 120.0),
        (390.0, 3.0, 120.0),
        (820.0, 2.0, 180.0),
        (1600.0, 1.25, 180.0),
        (358.0, 2.625, 96.0),
      ]) {
        for (final (w, h) in [
          (16, 16), (32, 32), (64, 64), (100, 75), (128, 32), (128, 37), (128, 128), //
          (256, 64), (64, 256), (200, 17), (256, 256)
        ]) {
          final height = bannerStripHeight(
              frameWidth: width, targetHeight: target, artWidth: w, artHeight: h, dpr: dpr);
          final box = Size(width, height);
          for (var position = 0; position <= 100; position += 7) {
            final crop = BannerCrop.of(
                frameWidth: width,
                frameHeight: height,
                artWidth: w,
                artHeight: h,
                position: position)!;
            final art = Size(w.toDouble(), h.toDouble());
            final src = crop.alignment
                .inscribe(applyBoxFit(BoxFit.cover, art, box).source, Offset.zero & art);
            final tol = 0.501 * crop.cols / (width * dpr);
            final why = '${w}x$h in $box at $dpr, position $position: $src';
            expect(src.left, closeTo(crop.left, tol), reason: why);
            expect(src.right, closeTo(crop.left + crop.cols, tol), reason: why);
            expect(src.top, closeTo(crop.top, tol), reason: why);
            expect(src.bottom, closeTo(crop.top + crop.rows, tol), reason: why);
          }
        }
      }
    });

    testWidgets('the profile header takes its height from the crop', (tester) async {
      tester.view.physicalSize = const Size(1080, 2404);
      tester.view.devicePixelRatio = 2.4375;
      addTearDown(tester.view.reset);
      const b = ProfileBanner(postSqid: 'k3Xb', artUrl: '', width: 64, height: 64);
      await tester.pumpWidget(
          _profileHarness(UserProfile.fromJson(_profileJson()).withBanner(b)));
      await tester.pump();
      // 16.875 device pixels per artwork pixel: 17 rows are nearest to 120 dp.
      expect(tester.getSize(find.byKey(_bannerKey)).height * 2.4375, closeTo(287, 1e-6));
    });
  });

  group('bannerPickable', () {
    test('own artwork: approval not needed', () {
      expect(bannerPickable(_post(1, public: false), 'u-key-1'), isTrue);
    });

    test('another member\'s artwork: only when approved for public release', () {
      expect(bannerPickable(_post(1, ownerKey: 'other'), 'u-key-1'), isTrue);
      expect(bannerPickable(_post(1, ownerKey: 'other', public: false), 'u-key-1'), isFalse);
    });

    test('hidden posts, posts of another kind and posts without artwork are left out', () {
      expect(bannerPickable(_post(1, hiddenByUser: true), 'u-key-1'), isFalse);
      expect(bannerPickable(_post(1, hiddenByMod: true), 'u-key-1'), isFalse);
      expect(bannerPickable(_post(1, kind: 'collection'), 'u-key-1'), isFalse);
      expect(bannerPickable(_post(1, artUrl: ''), 'u-key-1'), isFalse);
    });
  });

  // The Reacted tab reads `reacted-posts`, whose items carry `public_visibility`, the hidden
  // flags and `kind` since messages/0011-profile-banner/0005. Before that they carried none,
  // and the tab dropped every artwork that was not the member's own.
  group('banner picker, Reacted tab', () {
    Future<void> openReacted(WidgetTester tester, List<Post> reacted) async {
      PagedNotifier<Post> feed(List<Post> items) {
        final n = PagedNotifier<Post>((_) async => club.Page<Post>(items: items));
        n.loadInitial();
        return n;
      }

      await tester.pumpWidget(ProviderScope(
        overrides: [
          ownerFeedProvider('u-key-1').overrideWith((ref) => feed(const [])),
          reactedFeedProvider('t5').overrideWith((ref) => feed(reacted)),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProfileBannerPage(picker: BannerPickerSource(userKey: 'u-key-1', sqid: 't5')),
        ),
      ));
      await tester.pump();
      await tester.tap(find.text('Reacted'));
      await tester.pump();
      await tester.pump();
    }

    Finder tile(int id) => find.byKey(ValueKey<String>('p$id'));

    testWidgets('two tabs: My artworks and Reacted', (tester) async {
      await openReacted(tester, const []);
      expect(find.byType(Tab), findsNWidgets(2));
      expect(find.text('My artworks'), findsOneWidget);
    });

    testWidgets('offers approved artworks of other members and the member\'s own',
        (tester) async {
      await openReacted(tester, [
        _post(1, ownerKey: 'other'),
        _post(2, ownerKey: 'other-2'),
        _post(3, public: false), // the member's own, awaiting approval
      ]);
      expect(tile(1), findsOneWidget);
      expect(tile(2), findsOneWidget);
      expect(tile(3), findsOneWidget);
    });

    testWidgets('leaves out what the server would refuse', (tester) async {
      await openReacted(tester, [
        _post(1, ownerKey: 'other'),
        _post(2, ownerKey: 'other', public: false),
        _post(3, ownerKey: 'other', hiddenByMod: true),
        _post(4, hiddenByUser: true),
        _post(5, ownerKey: 'other', kind: 'collection'),
      ]);
      expect(tile(1), findsOneWidget);
      for (final id in [2, 3, 4, 5]) {
        expect(tile(id), findsNothing, reason: 'post $id');
      }
    });

    testWidgets('an item without the fields (a server before 0005) is not offered',
        (tester) async {
      final bare = Post.fromJson({
        'id': 9,
        'public_sqid': 'p9',
        'title': 'post 9',
        'art_url': 'https://vault.makapix.club/x.png',
        'owner': {'user_key': 'other', 'public_sqid': 's', 'handle': 'h'},
      });
      await openReacted(tester, [bare]);
      expect(tile(9), findsNothing);
      expect(find.text('Reacted'), findsOneWidget);
    });
  });

  group('profile header', () {
    // An empty art URL keeps the test off the network; the banner strip is still built.
    const banner = ProfileBanner(
        postSqid: 'k3Xb', artUrl: '', title: 'Night market', ownerHandle: 'ana', position: 20);

    UserProfile profile({ProfileBanner? b}) =>
        UserProfile.fromJson(_profileJson({'banner': null})).withBanner(b);

    testWidgets('no banner: no header art and no pattern', (tester) async {
      await tester.pumpWidget(_profileHarness(profile()));
      await tester.pump();
      expect(_pattern, findsNothing);
      expect(find.byKey(_bannerKey), findsNothing);
      // The header closes up: the handle sits well above where the 120/180 strip would put it.
      expect(tester.getTopLeft(find.text('PixelFab')).dy, lessThan(56 + 120));
    });

    testWidgets('a banner shows, labeled with its artwork and artist', (tester) async {
      await tester.pumpWidget(_profileHarness(profile(b: banner)));
      await tester.pump();
      expect(_pattern, findsNothing);
      expect(find.byKey(_bannerKey), findsOneWidget);
      expect(find.bySemanticsLabel('Banner artwork: Night market by ana'), findsOneWidget);
      final art = tester.widget<BannerArt>(find.byType(BannerArt));
      expect(art.position, 20);
    });

    testWidgets('the fade runs past the strip, so no row of the artwork is left half-covered',
        (tester) async {
      await tester.pumpWidget(_profileHarness(profile(b: banner)));
      await tester.pump();
      final fade = find.descendant(
          of: find.byKey(_bannerKey),
          matching: find.byWidgetPredicate((w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).gradient != null));
      expect(tester.getRect(fade).bottom,
          greaterThanOrEqualTo(tester.getRect(find.byKey(_bannerKey)).bottom + 1));
    });
  });

  group('banner editor', () {
    late _FakeProfileApi api;

    Future<ProfileBanner? Function()> open(WidgetTester tester,
        {int initialPosition = 50}) async {
      api = _FakeProfileApi();
      ProfileBanner? result;
      await tester.pumpWidget(ProviderScope(
        overrides: [profileApiProvider.overrideWithValue(api)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await Navigator.push<ProfileBanner>(
                    context,
                    MaterialPageRoute(
                        builder: (_) => ProfileBannerPage(
                              // Empty URL: no network; the dimensions drive the crop math.
                              initial: const BannerCandidate(
                                  postSqid: 'k3Xb', artUrl: '', width: 64, height: 64),
                              initialPosition: initialPosition,
                            ))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return () => result;
    }

    double slider(WidgetTester tester) => tester.widget<Slider>(find.byType(Slider)).value;

    testWidgets('opens at the given focus; Save sends the artwork and the position',
        (tester) async {
      final result = await open(tester, initialPosition: 30);
      expect(slider(tester), 30);
      await tester.tap(find.text('Use as banner'));
      await tester.pumpAndSettle();
      expect(api.sets, [('k3Xb', 30)]);
      expect(result()!.postSqid, 'k3Xb');
      expect(result()!.position, 30);
      expect(find.byType(ProfileBannerPage), findsNothing);
    });

    testWidgets('dragging the preview down moves the focus toward the top', (tester) async {
      await open(tester);
      final preview = find.byKey(const ValueKey('banner-preview'));
      final size = tester.getSize(preview);
      final travel = bannerTravel(
          frameWidth: size.width, frameHeight: size.height, artWidth: 64, artHeight: 64);
      expect(travel, greaterThan(0));
      // A fifth of the travel, measured after the gesture is recognized as a drag.
      final gesture = await tester.startGesture(tester.getCenter(preview));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      final atSlop = slider(tester);
      await gesture.moveBy(Offset(0, travel / 5));
      await gesture.up();
      await tester.pump();
      expect(slider(tester), closeTo(atSlop - 20, 1.01));
      expect(slider(tester), lessThan(50));
    });

    testWidgets('the slider sets the position that Save sends', (tester) async {
      await open(tester);
      final s = find.byType(Slider);
      await tester.tapAt(tester.getTopLeft(s) + Offset(tester.getSize(s).width * 0.9, 24));
      await tester.pump();
      final v = slider(tester).round();
      expect(v, greaterThan(70));
      await tester.tap(find.text('Use as banner'));
      await tester.pumpAndSettle();
      expect(api.sets, [('k3Xb', v)]);
    });

    testWidgets('a refusal keeps the page open and says why', (tester) async {
      final result = await open(tester);
      api.error = ClubError.fromBody(403, {
        'error': {'code': 'banner_post_not_eligible', 'message': 'x'}
      });
      await tester.tap(find.text('Use as banner'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(ProfileBannerPage), findsOneWidget);
      expect(find.textContaining("This artwork can't be a banner."), findsOneWidget);
      expect(result(), isNull);
      // The button is live again for another try.
      final save = find.byWidgetPredicate((w) => w is FilledButton);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    });

    testWidgets('too many changes has its own line', (tester) async {
      await open(tester);
      api.error = ClubError.fromBody(429, {
        'error': {'code': 'rate_limited', 'message': 'x'}
      });
      await tester.tap(find.text('Use as banner'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Too many banner changes. Try again later.'), findsOneWidget);
    });
  });
}
