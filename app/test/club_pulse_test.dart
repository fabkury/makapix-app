// Pulse (messages/0008-pulse/): the card model, the `GET /pulse` call, and the Club home's
// landing rule. No engine, no network — a fake backend answers underneath the real API client.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/api/pulse_api.dart';
import 'package:makapix_club/club/auth/club_session.dart';
import 'package:makapix_club/club/config/club_config.dart';
import 'package:makapix_club/club/models/pulse_card.dart';
import 'package:makapix_club/club/state/pulse_providers.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/club_home_page.dart';
import 'package:makapix_club/club/ui/pulse_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/club_fixtures.dart';

Map<String, dynamic> _card(String kind, {Map<String, dynamic> extra = const {}}) => {
      'id': '$kind:b7:2026-11-25T11:40:02+00:00',
      'kind': kind,
      'actor': {'public_sqid': 'b7', 'handle': 'pixel_bob', 'avatar_url': null},
      'started_at': '2026-11-25T11:40:02+00:00',
      'updated_at': '2026-11-25T14:02:11+00:00',
      'count': 1,
      'posts': null,
      'comments': null,
      'player': null,
      'badges': null,
      'reputation': null,
      ...extra,
    };

PulseApi _api(FakeBackend backend) {
  final client = ClubApiClient(ClubSession(config: ClubConfig.defaultConfig));
  client.dio.httpClientAdapter = backend;
  return PulseApi(client);
}

Future<void> _pumpHome(WidgetTester tester, FakeBackend backend) async {
  SharedPreferences.setMockInitialValues({kRulesPrefKey: kRulesVersion});
  await tester.pumpWidget(ProviderScope(
    overrides: clubOverrides(backend: backend),
    child: const MaterialApp(home: ClubHomePage()),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('PulseCard.fromJson', () {
    test('a likes card carries its posts and counts the ones it does not', () {
      final card = PulseCard.fromJson(_card('likes', extra: {
        'count': 12,
        'posts': [for (var i = 1; i <= 6; i++) fixturePostJson(i)],
      }))!;
      expect(card.kind, PulseKind.likes);
      expect(card.actor.handle, 'pixel_bob');
      expect(card.posts.map((p) => p.sqid), ['p1', 'p2', 'p3', 'p4', 'p5', 'p6']);
      expect(card.count, 12);
      expect(card.more, 6);
      expect(card.updatedAt, DateTime.utc(2026, 11, 25, 14, 2, 11));
    });

    test('a likes card says which emoji, matched by post id and not by position', () {
      final card = PulseCard.fromJson(_card('likes', extra: {
        'count': 3,
        'posts': [fixturePostJson(1), fixturePostJson(2), fixturePostJson(3)],
        'reactions': [
          {'post_id': 2, 'emojis': ['❤️']},
          {'post_id': 1, 'emojis': ['👍', '🔥', '💎', '😊', '❤️', '👀']}, // a sixth: dropped
          {'post_id': 'x', 'emojis': ['👍']}, // malformed: dropped
          {'post_id': 9}, // malformed: dropped
        ],
      }))!;
      expect(card.reactions[1], ['👍', '🔥', '💎', '😊', '❤️']);
      expect(card.reactions[2], ['❤️']);
      expect(card.reactions.containsKey(3), isFalse);
      expect(card.reactions, hasLength(2));
    });

    test('reactions are read on likes cards only, and a server before them still parses', () {
      final posts = PulseCard.fromJson(_card('posts', extra: {
        'posts': [fixturePostJson(1)],
        'reactions': [
          {'post_id': 1, 'emojis': ['👍']},
        ],
      }))!;
      expect(posts.reactions, isEmpty);
      final old = PulseCard.fromJson(_card('likes', extra: {
        'posts': [fixturePostJson(1)],
      }))!;
      expect(old.reactions, isEmpty);
    });

    test('a comments card carries previews and their posts', () {
      final card = PulseCard.fromJson(_card('comments', extra: {
        'count': 5,
        'comments': [
          {'id': 'c1', 'preview': 'nice', 'is_reply': true, 'created_at': null, 'post': fixturePostJson(3)},
          {'id': 'c2', 'preview': 'no post'}, // malformed: dropped
        ],
      }))!;
      expect(card.comments, hasLength(1));
      expect(card.comments.single.preview, 'nice');
      expect(card.comments.single.isReply, isTrue);
      expect(card.comments.single.post.sqid, 'p3');
      expect(card.comments.single.likeCount, 0, reason: 'a server before 0009 sends none');
      expect(card.more, 4);
    });

    test('a comment carries its like count', () {
      final card = PulseCard.fromJson(_card('comments', extra: {
        'comments': [
          {'id': 'c1', 'preview': 'nice', 'like_count': 2, 'post': fixturePostJson(3)},
          {'id': 'c2', 'preview': 'ok', 'like_count': null, 'post': fixturePostJson(4)},
        ],
      }))!;
      expect([for (final c in card.comments) c.likeCount], [2, 0]);
    });

    test('player, badge and reputation cards', () {
      final player = PulseCard.fromJson(_card('player', extra: {
        'player': {'device_model': null},
      }))!;
      expect(player.playerModel, isNull);
      expect(player.more, 0);

      final badge = PulseCard.fromJson(_card('badge', extra: {
        'badges': [
          {'badge': 'roots', 'label': 'Roots', 'icon_url_64': '/b/roots.png'},
        ],
      }))!;
      expect(badge.badges.single.badge, 'roots');

      final rep = PulseCard.fromJson(_card('reputation', extra: {
        'reputation': {'delta': 15, 'total': 240},
      }))!;
      expect(rep.reputationDelta, 15);
      expect(rep.reputationTotal, 240);
    });

    test('a card this build cannot show is skipped, not an error', () {
      expect(PulseCard.fromJson(_card('joined')), isNull, reason: 'a kind added later');
      expect(PulseCard.fromJson({..._card('likes'), 'actor': null}), isNull);
      expect(PulseCard.fromJson(_card('likes')), isNull, reason: 'no posts to show');
      expect(PulseCard.fromJson(_card('reputation', extra: {
        'reputation': {'delta': 0, 'total': 9},
      })), isNull);
    });
  });

  group('PulseApi', () {
    test('sends cursor, limit and kinds; drops unknown cards; keeps the cursor', () async {
      RequestOptions? seen;
      final backend = FakeBackend()
        ..on('GET', r'/pulse', (r) {
          seen = r;
          return {
            'items': [
              _card('joined'),
              _card('player', extra: {'player': {'device_model': 'p3a'}}),
            ],
            'next_cursor': 'abc',
          };
        });
      final page = await _api(backend)
          .cards(cursor: 'c0', kinds: {PulseKind.posts, PulseKind.remixes});
      expect(seen!.queryParameters, {'cursor': 'c0', 'limit': 20, 'kinds': 'posts,remixes'});
      expect(page.items.map((c) => c.kind), [PulseKind.player]);
      expect(page.nextCursor, 'abc');
    });

    test('no cursor and no filter send neither parameter', () async {
      RequestOptions? seen;
      final backend = FakeBackend()
        ..on('GET', r'/pulse', (r) {
          seen = r;
          return {'items': const [], 'next_cursor': null};
        });
      final page = await _api(backend).cards();
      expect(seen!.queryParameters, {'limit': 20});
      expect(page.items, isEmpty);
      expect(page.atEnd, isTrue);
    });
  });

  test('the filters cover every kind once, and "all" asks for everything', () {
    expect(PulseFilter.all.kinds, isEmpty);
    final covered = [for (final f in PulseFilter.values) ...f.kinds];
    expect(covered.toSet(), PulseKind.values.toSet());
    expect(covered, hasLength(PulseKind.values.length));
  });

  group('the look of a card', () {
    Future<void> pumpCard(WidgetTester tester, Map<String, dynamic> json) async {
      await tester.pumpWidget(ProviderScope(
        overrides: clubOverrides(backend: fixtureBackend()),
        child: MaterialApp(
          home: Scaffold(
            body: PulseCardTile(
                card: PulseCard.fromJson(json)!,
                onProfile: (_) {},
                onPost: (_, _) {},
                onComment: (_) {}),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('a liked comment wears a heart badge with its count; an unliked one wears none',
        (tester) async {
      await pumpCard(tester, _card('comments', extra: {
        'count': 2,
        'comments': [
          {'id': 'c1', 'preview': 'nice', 'like_count': 3, 'post': fixturePostJson(3)},
          {'id': 'c2', 'preview': 'plain', 'like_count': 0, 'post': fixturePostJson(4)},
        ],
      }));
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      // Screen readers get words; the tap target merges them into the comment's own node.
      expect(
          find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '3 likes'),
          findsOneWidget);
      // The badge straddles the bubble's lower border, near its right edge.
      final bubble = tester.getRect(
          find.ancestor(of: find.text('nice'), matching: find.byType(Container)).first);
      final badge = tester.getRect(
          find.ancestor(of: find.text('3'), matching: find.byType(Container)).first);
      expect(badge.top, lessThan(bubble.bottom));
      expect(badge.bottom, greaterThan(bubble.bottom));
      expect(badge.right, lessThan(bubble.right));
      expect(tester.takeException(), isNull);
    });

    test('every kind has its own chip color, and reactions wear the lightning', () {
      expect({for (final k in PulseKind.values) k.color}, hasLength(PulseKind.values.length));
      expect({for (final k in PulseKind.values) k.icon}, hasLength(PulseKind.values.length));
      expect(PulseKind.likes.icon, Icons.bolt);
    });

    testWidgets('a reactions card stacks the member\'s emoji on each artwork, in order',
        (tester) async {
      await pumpCard(tester, _card('likes', extra: {
        'count': 2,
        'posts': [fixturePostJson(1), fixturePostJson(2)],
        'reactions': [
          {'post_id': 1, 'emojis': ['👍', '❤️', '🔥', '😊', '💎']},
          {'post_id': 2, 'emojis': ['🔥']},
        ],
      }));
      expect(tester.widget<PulseKindChip>(find.byType(PulseKindChip)).kind, PulseKind.likes);
      expect(find.byIcon(Icons.bolt), findsOneWidget);
      final stacks = tester.widgetList<PulseEmojiStack>(find.byType(PulseEmojiStack)).toList();
      expect(stacks.map((s) => s.emojis), [
        ['👍', '❤️', '🔥', '😊', '💎'],
        ['🔥'],
      ]);
      // Five emoji fit the tile's height, from its top right corner down.
      final tile = tester.getRect(find
          .ancestor(of: find.byType(PulseEmojiStack).first, matching: find.byType(ClipRRect))
          .first);
      final stack = tester.getRect(find.byType(PulseEmojiStack).first);
      expect(tile.height, 72);
      expect(stack.top, greaterThanOrEqualTo(tile.top));
      expect(stack.bottom, lessThanOrEqualTo(tile.bottom));
      expect(tile.right - stack.right, lessThan(6));
    });

    testWidgets('an artwork without an entry shows no emoji', (tester) async {
      await pumpCard(tester, _card('likes', extra: {
        'posts': [fixturePostJson(1)],
      }));
      expect(find.byType(PulseEmojiStack), findsNothing);
    });

    testWidgets('reputation and player cards are one line that says it all', (tester) async {
      await pumpCard(tester, _card('reputation', extra: {
        'reputation': {'delta': 15, 'total': 240},
      }));
      expect(find.textContaining('gained +15 reputation (now 240)', findRichText: true),
          findsOneWidget);
      final slim = tester.getSize(find.byType(Card)).height;

      await pumpCard(tester, _card('reputation', extra: {
        'reputation': {'delta': 15, 'total': null},
      }));
      expect(find.textContaining('gained +15 reputation', findRichText: true), findsOneWidget);
      expect(find.textContaining('now', findRichText: true), findsNothing);

      await pumpCard(tester, _card('player', extra: {
        'player': {'device_model': 'p3a'},
      }));
      expect(find.textContaining('registered a p3a player', findRichText: true), findsOneWidget);
      expect(tester.getSize(find.byType(Card)).height, slim);

      await pumpCard(tester, _card('player', extra: {
        'player': {'device_model': null},
      }));
      expect(find.textContaining('registered a new player', findRichText: true), findsOneWidget);
    });

    testWidgets('new artworks get larger tiles than reactions, and Recommended sits between',
        (tester) async {
      double tileHeight() => tester.getSize(find.byType(ClipRRect).first).height;
      final posts = {
        'posts': [fixturePostJson(1)],
      };
      await pumpCard(tester, _card('posts', extra: posts));
      final large = tileHeight();
      await pumpCard(tester, _card('remixes', extra: posts));
      expect(tileHeight(), large);
      await pumpCard(tester, _card('promoted', extra: posts));
      final mid = tileHeight();
      await pumpCard(tester, _card('likes', extra: posts));
      final small = tileHeight();
      expect(large, greaterThan(mid));
      expect(mid, greaterThan(small));
    });
  });

  group('Club home', () {
    testWidgets('opens on Pulse, one card per known kind', (tester) async {
      await _pumpHome(tester, fixtureBackend());
      expect(find.byType(PulseView), findsOneWidget);
      expect(find.byIcon(kPulseIcon), findsOneWidget, reason: 'the selected top-bar icon');
      // The first cards are on screen; the unknown "joined" card is not among the eight.
      expect(find.byType(PulseCardTile), findsWidgets);
      final container = ProviderScope.containerOf(tester.element(find.byType(PulseView)));
      expect(container.read(pulseProvider).items.map((c) => c.kind).toSet(),
          PulseKind.values.toSet());
      expect(container.read(pulseAvailableProvider), isTrue);
    });

    testWidgets('a filter chip refetches with its kinds', (tester) async {
      final asked = <String?>[];
      final backend = fixtureBackend()
        ..on('GET', r'/pulse', (r) {
          asked.add(r.queryParameters['kinds'] as String?);
          return {'items': fixturePulseJson(), 'next_cursor': null};
        });
      await _pumpHome(tester, backend);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Comments'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(asked, [null, 'comments']);
    });

    testWidgets('a server without Pulse (404) shows the page as coming',
        (tester) async {
      final backend = fixtureBackend()..on('GET', r'/pulse', (_) => const FakeStatus(404));
      await _pumpHome(tester, backend);
      expect(find.byType(PulseCardTile), findsNothing);
      expect(find.textContaining('coming soon'), findsOneWidget);
    });

    testWidgets('a comment opens its artwork on that comment, like its notification does',
        (tester) async {
      await initializeDateFormatting(); // the artwork page prints the post's date
      final backend = fixtureBackend()
        ..on(
            'GET',
            r'/pulse',
            (_) => {
                  'items': [
                    _card('comments', extra: {
                      'comments': [
                        {'id': 'c7', 'preview': 'so cozy', 'post': fixturePostJson(3)},
                      ],
                    }),
                  ],
                  'next_cursor': null,
                });
      await _pumpHome(tester, backend);
      await tester.tap(find.text('so cozy'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final page = tester.widget<ArtworkDetailPage>(find.byType(ArtworkDetailPage));
      expect(page.focusCommentId, 'c7');
      expect(page.sqid, fixturePostJson(3)['public_sqid']);
    });

    testWidgets('coming back to Pulse refetches only once it is a minute old', (tester) async {
      var calls = 0;
      final backend = fixtureBackend()
        ..on('GET', r'/pulse', (_) {
          calls++;
          return {'items': fixturePulseJson(), 'next_cursor': null};
        });
      await _pumpHome(tester, backend);
      expect(calls, 1);
      final container = ProviderScope.containerOf(tester.element(find.byType(PulseView)));

      // Leave for Recent and come straight back: still fresh.
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(kPulseIconOutlined));
      await tester.pumpAndSettle();
      expect(calls, 1);

      // The same trip once the page is over a minute old.
      container.read(pulseFetchedAtProvider.notifier).state =
          DateTime.now().subtract(const Duration(minutes: 2));
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(kPulseIconOutlined));
      await tester.pumpAndSettle();
      expect(calls, 2);
    });
  });
}
