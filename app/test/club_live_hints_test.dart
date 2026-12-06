// Live hints (messages/0018-live-updates-push/): the stream's `hint` events, and what an open
// artwork page, a feed and Pulse do with them. No engine, no network: a fake backend answers
// underneath the real API client, and hints are put on the bus the stream feeds.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/models/club_notification.dart';
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/live_hints.dart';
import 'package:makapix_club/club/models/pulse_card.dart';
import 'package:makapix_club/club/state/notifications_sse.dart';
import 'package:makapix_club/club/state/pulse_providers.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/club_home_page.dart';
import 'package:makapix_club/club/ui/widgets/live_news.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/club_fixtures.dart';

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

List<Override> _overrides(FakeBackend backend) => [
      ...clubOverrides(backend: backend),
      liveHintJitterProvider.overrideWithValue(() => Duration.zero),
    ];

LiveHintBus _bus(WidgetTester tester, Type page) =>
    ProviderScope.containerOf(tester.element(find.byType(page))).read(liveHintBusProvider);

/// Counts the requests a [FakeBackend] route answers.
class _Counter {
  int n = 0;
}

/// A backend whose notification stream is scripted: each connection gets the next body and
/// then closes. Records the query of every connection.
class _StreamBackend implements HttpClientAdapter {
  final List<String> bodies;
  final queries = <Map<String, String>>[];
  _StreamBackend(this.bodies);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream,
      Future<void>? cancelFuture) async {
    if (options.uri.path.endsWith('/realtime/notifications')) {
      final i = queries.length;
      queries.add(options.uri.queryParameters);
      if (i >= bodies.length) {
        return ResponseBody.fromString('{}', 503);
      }
      return ResponseBody(
          Stream.value(Uint8List.fromList(utf8.encode(bodies[i]))), 200,
          headers: {
            Headers.contentTypeHeader: ['text/event-stream'],
          });
    }
    return ResponseBody.fromString(jsonEncode({'unread_count': 0, 'items': const []}), 200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() => initializeDateFormatting());

  group('LiveHint.fromJson', () {
    test('reads the topic and the fields that come with it', () {
      final h = LiveHint.fromJson({'topic': 'feed.recent', 'author': 'Zq1', 'post': 'k3Xa'})!;
      expect(h.topic, LiveHint.feedRecent);
      expect(h.author, 'Zq1');
      expect(h.post, 'k3Xa');
      expect(h.isResync, isFalse);
    });

    test('keeps a topic it does not know and ignores unknown fields', () {
      final h = LiveHint.fromJson({'topic': 'playlist.items', 'playlist': 'x', 'n': 3})!;
      expect(h.topic, 'playlist.items');
      expect(h.post, isNull);
    });

    test('drops an event without a topic, and one that poses as the resync', () {
      expect(LiveHint.fromJson({'post': 'k3Xa'}), isNull);
      expect(LiveHint.fromJson({'topic': ''}), isNull);
      expect(LiveHint.fromJson({'topic': LiveHint.resyncTopic}), isNull);
    });
  });

  group('feedHasNews', () {
    List<Post> posts(List<int> ids) => [for (final i in ids) fixturePost(i)];

    test('a date-ordered feed has news when its newest artwork changed', () {
      expect(feedHasNews(posts([2, 1]), posts([1]), FeedNewsRule.newestFirst), isTrue);
      expect(feedHasNews(posts([1]), posts([1]), FeedNewsRule.newestFirst), isFalse);
      // A bump moves an artwork already in the list to the top.
      expect(feedHasNews(posts([1, 2]), posts([2, 1]), FeedNewsRule.newestFirst), isTrue);
    });

    test('Recommended has news when the page holds an artwork the list does not', () {
      expect(feedHasNews(posts([3, 1, 2]), posts([1, 2]), FeedNewsRule.anyNewItem), isTrue);
      // The same set in another order is not news.
      expect(feedHasNews(posts([2, 1]), posts([1, 2]), FeedNewsRule.anyNewItem), isFalse);
    });

    test('an emptied feed is news; two empty ones are not', () {
      expect(feedHasNews(const [], posts([1]), FeedNewsRule.newestFirst), isTrue);
      expect(feedHasNews(const [], const [], FeedNewsRule.newestFirst), isFalse);
      expect(feedHasNews(posts([1]), const [], FeedNewsRule.anyNewItem), isTrue);
    });
  });

  testWidgets('HintDebouncer runs one refetch for hints that arrive together', (tester) async {
    var runs = 0;
    final d = HintDebouncer(() => const Duration(milliseconds: 500));
    d.run('reactions', () => runs++);
    d.run('reactions', () => runs++);
    d.run('comments', () => runs++);
    await tester.pump(const Duration(milliseconds: 600));
    expect(runs, 2);
    d.run('reactions', () => runs++);
    await tester.pump(const Duration(milliseconds: 600));
    expect(runs, 3);
    d.dispose();
  });

  group('the notification stream', () {
    Future<ProviderContainer> start(WidgetTester tester, _StreamBackend backend) async {
      final container = ProviderContainer(overrides: [
        authControllerProvider
            .overrideWith((ref) => FakeAuth(AuthState.signedIn(fixtureMe()))),
        clubApiClientProvider.overrideWith((ref) {
          final client = ClubApiClient(ref.watch(clubSessionProvider));
          client.dio.httpClientAdapter = backend;
          return client;
        }),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    testWidgets('asks for hints and hands them to the bus', (tester) async {
      final backend = _StreamBackend([
        'event: connected\ndata: {"unread_count": 4}\n\n'
            'event: hint\ndata: {"topic": "post.reactions", "post": "zNdL"}\n\n'
            'event: hint\ndata: not json\n\n'
            'event: hint\ndata: {"topic": "pulse"}\n\n',
      ]);
      final container = await start(tester, backend);
      final seen = <LiveHint>[];
      container.read(liveHintBusProvider).stream.listen(seen.add);
      await tester.runAsync(() async {
        container.read(notificationsSseProvider);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      expect(backend.queries.first['hints'], '1');
      expect(seen.map((h) => h.topic), [LiveHint.postReactions, LiveHint.pulse]);
      expect(seen.first.post, 'zNdL');
    });

    testWidgets('resyncs after an unexpected gap, not after the routine timeout',
        (tester) async {
      const greeting = 'event: connected\ndata: {"unread_count": 0}\n\n';
      final backend = _StreamBackend([
        // 1: the first greeting of the session, then the routine bounded-lifetime close.
        '${greeting}event: timeout\ndata: {}\n\n',
        // 2: reconnected at once after `timeout`; then the link drops without a word.
        greeting,
        // 3: back after the backoff: this one follows a real gap.
        greeting,
      ]);
      final container = await start(tester, backend);
      final seen = <LiveHint>[];
      container.read(liveHintBusProvider).stream.listen(seen.add);
      await tester.runAsync(() async {
        container.read(notificationsSseProvider);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      expect(backend.queries.length, 2, reason: 'the timeout reconnect is immediate');
      expect(seen, isEmpty);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 1300)); // the 1 s backoff
      });
      expect(backend.queries.length, greaterThanOrEqualTo(3));
      expect(seen.where((h) => h.isResync).length, 1);
    });
  });

  group('an open artwork page', () {
    Future<(FakeBackend, _Counter, _Counter, _Counter, _Counter)> open(
        WidgetTester tester) async {
      final post = _Counter(), reactions = _Counter(), comments = _Counter(), views = _Counter();
      final backend = fixtureBackend()
        ..on('GET', r'/p/p1', (_) {
          post.n++;
          return fixturePostJson(1);
        })
        ..on('GET', r'/post/\d+/reactions', (_) {
          reactions.n++;
          return {'totals': const <String, int>{}, 'mine': const <String>[]};
        })
        ..on('GET', r'/post/\d+/comments', (_) {
          comments.n++;
          return {'items': fixtureCommentsJson()};
        })
        ..on('POST', r'/post/\d+/view', (_) {
          views.n++;
          return const <String, dynamic>{};
        });
      await tester.pumpWidget(ProviderScope(
        overrides: _overrides(backend),
        child: const MaterialApp(home: ArtworkDetailPage(sqid: 'p1')),
      ));
      await _settle(tester);
      return (backend, post, reactions, comments, views);
    }

    testWidgets('refetches only the part a hint names, and only for this artwork',
        (tester) async {
      final (_, post, reactions, comments, views) = await open(tester);
      expect((post.n, reactions.n, comments.n, views.n), (1, 1, 1, 1));
      final bus = _bus(tester, ArtworkDetailPage);

      bus.add(const LiveHint(LiveHint.postReactions, post: 'p1'));
      await _settle(tester);
      expect((post.n, reactions.n, comments.n), (1, 2, 1));

      bus.add(const LiveHint(LiveHint.postComments, post: 'p1'));
      await _settle(tester);
      expect((post.n, reactions.n, comments.n), (1, 2, 2));

      // Another artwork's hints, and topics this build does not know, are dropped.
      bus.add(const LiveHint(LiveHint.postReactions, post: 'other'));
      bus.add(const LiveHint(LiveHint.postComments, post: 'other'));
      bus.add(const LiveHint('post.future', post: 'p1'));
      await _settle(tester);
      expect((post.n, reactions.n, comments.n), (1, 2, 2));
    });

    testWidgets('a `post` hint reloads the artwork without counting a view', (tester) async {
      final (_, post, _, _, views) = await open(tester);
      _bus(tester, ArtworkDetailPage).add(const LiveHint(LiveHint.postChanged, post: 'p1'));
      await _settle(tester);
      expect(post.n, 2);
      expect(views.n, 1, reason: 'nobody opened anything');
      expect(find.text('Sunset Tower'), findsOneWidget);
    });

    testWidgets('a resync checks every part once', (tester) async {
      final (_, post, reactions, comments, views) = await open(tester);
      _bus(tester, ArtworkDetailPage).add(LiveHint.resync);
      await _settle(tester);
      expect((post.n, reactions.n, comments.n, views.n), (2, 2, 2, 1));
    });

    testWidgets('an artwork that is gone leaves the screen', (tester) async {
      final (backend, _, _, _, _) = await open(tester);
      backend.on('GET', r'/p/p1', (_) => const FakeStatus(404, 'Not found'));
      _bus(tester, ArtworkDetailPage).add(const LiveHint(LiveHint.postChanged, post: 'p1'));
      await _settle(tester);
      expect(find.text('This artwork is no longer available.'), findsOneWidget);
      expect(find.text('Sunset Tower'), findsNothing);
    });

    testWidgets('a refetch that fails for another reason keeps the page', (tester) async {
      final (backend, _, _, _, _) = await open(tester);
      backend.on('GET', r'/p/p1', (_) => const FakeStatus(503));
      _bus(tester, ArtworkDetailPage).add(const LiveHint(LiveHint.postChanged, post: 'p1'));
      await _settle(tester);
      expect(find.text('Sunset Tower'), findsOneWidget);
    });
  });

  group('a feed', () {
    Future<(FakeBackend, _Counter)> home(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({kRulesPrefKey: kRulesVersion});
      final fetches = _Counter();
      final backend = fixtureBackend()
        ..on('GET', r'/post/recent', (_) {
          fetches.n++;
          return {
            'items': [fixturePostJson(1)]
          };
        });
      await tester.pumpWidget(ProviderScope(
        overrides: _overrides(backend),
        child: const MaterialApp(home: ClubHomePage()),
      ));
      await _settle(tester);
      // The home opens on Pulse; these are about the Recent feed.
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await _settle(tester);
      return (backend, fetches);
    }

    testWidgets('shows "New artworks" when a hinted change is really there, and reloads on tap',
        (tester) async {
      final (backend, fetches) = await home(tester);
      expect(fetches.n, 1);
      expect(find.text('New artworks'), findsNothing);

      backend.on('GET', r'/post/recent', (_) {
        fetches.n++;
        return {
          'items': [fixturePostJson(2, title: 'Night Market'), fixturePostJson(1)]
        };
      });
      _bus(tester, ClubHomePage).add(const LiveHint(LiveHint.feedRecent, author: 'b7', post: 'p2'));
      await _settle(tester);
      expect(fetches.n, 2, reason: 'one quiet look at the first page');
      expect(find.text('New artworks'), findsOneWidget);
      // The feed itself did not change under the reader.
      expect(find.text('Night Market'), findsNothing);

      await tester.tap(find.text('New artworks'));
      await _settle(tester);
      expect(fetches.n, 3);
      expect(find.text('New artworks'), findsNothing);
    });

    testWidgets('stays quiet when the hinted artwork does not land in this feed',
        (tester) async {
      final (_, fetches) = await home(tester);
      final bus = _bus(tester, ClubHomePage);
      bus.add(const LiveHint(LiveHint.feedRecent, author: 'b7', post: 'p9'));
      await _settle(tester);
      expect(fetches.n, 2);
      expect(find.text('New artworks'), findsNothing);
      // Recommended's topic is not Recent's.
      bus.add(const LiveHint(LiveHint.feedPromoted));
      await _settle(tester);
      expect(fetches.n, 2);
    });
  });

  group('Pulse', () {
    // One list for every answer: the fixture dates its cards from the moment it is called.
    Future<(FakeBackend, _Counter, List<Map<String, dynamic>>)> home(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({kRulesPrefKey: kRulesVersion});
      final fetches = _Counter();
      final cards = fixturePulseJson();
      final backend = fixtureBackend()
        ..on('GET', r'/pulse', (_) {
          fetches.n++;
          return {'items': cards, 'next_cursor': null};
        });
      await tester.pumpWidget(ProviderScope(
        overrides: _overrides(backend),
        child: const MaterialApp(home: ClubHomePage()),
      ));
      await _settle(tester);
      expect(fetches.n, 1);
      expect(find.text('New activity'), findsNothing);
      return (backend, fetches, cards);
    }

    /// The first card with one more event in it, as the server sends a card that grew.
    void grow(FakeBackend backend, _Counter fetches, List<Map<String, dynamic>> cards) {
      final grown = [
        {...cards.first, 'count': (cards.first['count'] as int) + 1},
        ...cards.skip(1),
      ];
      backend.on('GET', r'/pulse', (_) {
        fetches.n++;
        return {'items': grown, 'next_cursor': null};
      });
    }

    // The timeline on screen is a minute old: a hint is looked into right away.
    void age(WidgetTester tester) {
      ProviderScope.containerOf(tester.element(find.byType(ClubHomePage)))
          .read(pulseFetchedAtProvider.notifier)
          .state = DateTime.now().subtract(const Duration(minutes: 2));
    }

    testWidgets('shows "New activity" when a hinted change is really there, and reloads on tap',
        (tester) async {
      final (backend, fetches, cards) = await home(tester);
      age(tester);
      grow(backend, fetches, cards);
      _bus(tester, ClubHomePage).add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      expect(fetches.n, 2, reason: 'one quiet look at the first page');
      expect(find.text('New activity'), findsOneWidget);

      // More hints while the control is up ask nothing.
      _bus(tester, ClubHomePage).add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      expect(fetches.n, 2);

      await tester.tap(find.text('New activity'));
      await _settle(tester);
      expect(fetches.n, 3);
      expect(find.text('New activity'), findsNothing);
    });

    testWidgets('stays quiet when the hinted activity is not in this timeline', (tester) async {
      final (_, fetches, _) = await home(tester);
      age(tester);
      _bus(tester, ClubHomePage).add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      expect(fetches.n, 2);
      expect(find.text('New activity'), findsNothing);
    });

    testWidgets('a resync with nothing new shows nothing', (tester) async {
      final (_, fetches, _) = await home(tester);
      final bus = _bus(tester, ClubHomePage);
      // Right after a load, the load covers the gap: no request at all.
      bus.add(LiveHint.resync);
      await tester.pump(kPulseProbeFloor + const Duration(seconds: 1));
      await _settle(tester);
      expect(fetches.n, 1);
      // On an older timeline it is looked into, and finds the same page.
      age(tester);
      bus.add(LiveHint.resync);
      await _settle(tester);
      expect(fetches.n, 2);
      expect(find.text('New activity'), findsNothing);
    });

    testWidgets('looks at most once a minute, however many hints come', (tester) async {
      final (backend, fetches, cards) = await home(tester);
      grow(backend, fetches, cards);
      final bus = _bus(tester, ClubHomePage);
      // The timeline was just loaded: the hints wait for the floor and share one look.
      bus.add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      bus.add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      expect(fetches.n, 1);
      expect(find.text('New activity'), findsNothing);

      await tester.pump(kPulseProbeFloor);
      await _settle(tester);
      expect(fetches.n, 2);
      expect(find.text('New activity'), findsOneWidget);
    });

    testWidgets('a reload that comes after the hint needs no look', (tester) async {
      final (_, fetches, _) = await home(tester);
      _bus(tester, ClubHomePage).add(const LiveHint(LiveHint.pulse));
      await _settle(tester);
      // Pull to refresh while the look is still waiting for the floor.
      await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(fetches.n, 2);
      await tester.pump(kPulseProbeFloor + const Duration(seconds: 1));
      await _settle(tester);
      expect(fetches.n, 2);
      expect(find.text('New activity'), findsNothing);
    });
  });

  group('pulseHasNews', () {
    final cards = [for (final j in fixturePulseJson()) ?PulseCard.fromJson(j)];

    test('the same first page is no news, also under more loaded pages', () {
      expect(pulseHasNews(cards, cards), isFalse);
      expect(pulseHasNews(cards.take(2).toList(), cards), isFalse);
    });

    test('a new card on top, a card that left, and a card that grew are news', () {
      expect(pulseHasNews([cards[1], cards[0], ...cards.skip(2)], cards), isTrue);
      expect(pulseHasNews(cards, cards.skip(1).toList()), isTrue);
      expect(pulseHasNews(const [], cards), isTrue);
      expect(pulseHasNews(const [], const []), isFalse);
    });
  });

  group('followed_post', () {
    ClubNotification item(int? count) => ClubNotification.fromJson({
          'id': 'n1',
          'notification_type': 'followed_post',
          'is_read': false,
          'created_at': '2026-12-04T10:00:00Z',
          'actor_handle': 'pixel_bob',
          'actor_public_sqid': 'b7',
          'content_title': 'Sunset Tower',
          'content_sqid': 'p1',
          'content_count': count,
        });

    test('one artwork opens the artwork', () {
      final n = item(1);
      expect(n.contentCount, 1);
      expect(n.link!.isPost, isTrue);
      expect(n.link!.sqid, 'p1');
    });

    test('a batch opens the artist', () {
      final n = item(3);
      expect(n.link!.isProfile, isTrue);
      expect(n.link!.sqid, 'b7');
      expect(n.asRead().contentCount, 3);
    });

    test('other types carry no count and keep their link', () {
      final n = ClubNotification.fromJson({
        'id': 'n2',
        'notification_type': 'reaction',
        'content_sqid': 'p1',
        'content_count': null,
      });
      expect(n.contentCount, isNull);
      expect(n.link!.isPost, isTrue);
    });
  });
}
