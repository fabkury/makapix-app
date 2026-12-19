// "Live on players" on the Contribute page (messages/0021-live-impressions/): the row model,
// the `live_impressions` switch, the hint topic, and the section itself: when it shows, what
// a row says, and when it asks the server. No engine, no network: a fake backend answers
// underneath the real API client.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/models/live_impression.dart';
import 'package:makapix_club/club/models/server_config.dart';
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/live_hints.dart';
import 'package:makapix_club/club/state/live_impressions.dart';
import 'package:makapix_club/club/state/publish_providers.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/contribute_page.dart';
import 'package:makapix_club/club/ui/widgets/live_on_players.dart';

import 'l10n/club_fixtures.dart';

Map<String, dynamic> _showing(String id, int post,
        {String title = 'Sunset over the bay',
        String? model = 'p3a',
        bool web = false,
        Duration ago = const Duration(seconds: 10)}) =>
    {
      'id': id,
      'shown_at': DateTime.now().toUtc().subtract(ago).toIso8601String(),
      'device_model': model,
      'web_player': web,
      'post': fixturePostJson(post, title: title),
      'a_field_from_the_future': 1,
    };

/// A backend whose `GET /live/impressions` answers with [items] (changed between calls by the
/// test) and counts the requests.
class _Live {
  final backend = FakeBackend();
  List<Map<String, dynamic>> items;
  int calls = 0;
  int? lastLimit;

  _Live(this.items) {
    backend.on('GET', '/live/impressions', (o) {
      calls++;
      lastLimit = int.tryParse('${o.uri.queryParameters['limit']}');
      return {'items': items};
    });
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Live live, {
  bool signedIn = true,
  bool gate = true,
  bool streamUp = true,
  bool active = true,
}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authControllerProvider.overrideWith((ref) => FakeAuth(
          signedIn ? AuthState.signedIn(fixtureMe()) : const AuthState.signedOut())),
      serverConfigProvider
          .overrideWith((ref) async => ClubServerConfig.fromJson({'live_impressions': gate})),
      clubApiClientProvider.overrideWith((ref) {
        final client = ClubApiClient(ref.watch(clubSessionProvider));
        client.dio.httpClientAdapter = live.backend;
        client.dioRoot.httpClientAdapter = live.backend;
        return client;
      }),
      liveStreamUpProvider.overrideWithValue(streamUp),
      liveHintJitterProvider.overrideWithValue(() => Duration.zero),
    ],
    child: MaterialApp(home: Scaffold(body: ContributePage(active: active))),
  ));
  await _settle(tester);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ContributePage)));

String _rowText(WidgetTester tester, int index) {
  final texts = tester
      .widgetList<RichText>(find.descendant(
          of: find.byType(LiveOnPlayers), matching: find.byType(RichText)))
      .map((t) => t.text.toPlainText())
      .where((t) => t.contains('@'))
      .toList();
  return texts[index];
}

void main() {
  group('LiveImpression', () {
    test('reads the row the server documents', () {
      final row = LiveImpression.fromJson(_showing('a1', 7))!;
      expect(row.id, 'a1');
      expect(row.deviceModel, 'p3a');
      expect(row.webPlayer, isFalse);
      expect(row.post.sqid, 'p7');
      expect(row.shownAt!.isUtc, isTrue);
    });

    test('a model can be null or blank, and a time unreadable', () {
      final row = LiveImpression.fromJson(
          {..._showing('a1', 7, model: '  '), 'shown_at': 'soon'})!;
      expect(row.deviceModel, isNull);
      expect(row.shownAt, isNull);
      expect(LiveImpression.fromJson(_showing('a2', 7, model: null))!.deviceModel, isNull);
    });

    test('leaves out rows it cannot show, and a repeated id', () {
      final notArtwork = _showing('b1', 8);
      (notArtwork['post'] as Map)['kind'] = 'something_new';
      final rows = LiveImpression.listFromJson([
        _showing('a1', 7),
        notArtwork,
        {'id': 'c1', 'post': null},
        {'id': '', 'post': fixturePostJson(9)},
        'not a row',
        _showing('a1', 7),
        _showing('d1', 7), // the same artwork on another device is its own row
      ]);
      expect([for (final r in rows) r.id], ['a1', 'd1']);
      expect(LiveImpression.listFromJson(null), isEmpty);
    });
  });

  test('the switch is top-level `live_impressions: true`, off when absent', () {
    expect(ClubServerConfig.fromJson({'live_impressions': true}).liveImpressions, isTrue);
    expect(ClubServerConfig.fromJson({}).liveImpressions, isFalse);
    expect(ClubServerConfig.fromJson({'live_impressions': 'yes'}).liveImpressions, isFalse);
    expect(ClubServerConfig.fallback.liveImpressions, isFalse);
  });

  test('the hint topic is read', () {
    final hint = LiveHint.fromJson({'topic': 'live.impressions'})!;
    expect(hint.topic, LiveHint.liveImpressions);
  });

  group('the section', () {
    testWidgets('lists what players show, newest first, and names only the device',
        (tester) async {
      final live = _Live([
        _showing('a', 1, title: 'Sunset over the bay'),
        _showing('b', 2, title: 'Tiny frog', web: true, model: null),
        _showing('c', 3, title: '', model: null),
      ]);
      await _pump(tester, live);

      expect(find.text('Live on players'), findsOneWidget);
      expect(live.calls, 1);
      expect(live.lastLimit, kLiveImpressionsLimit);
      expect(_rowText(tester, 0), 'A p3a is showing Sunset over the bay by @pixel_bob');
      expect(_rowText(tester, 1), 'A Web Player is showing Tiny frog by @pixel_bob');
      expect(_rowText(tester, 2), 'A player is showing Untitled by @pixel_bob');
      // The two options are still there, above it.
      expect(find.text('Upload a file'), findsOneWidget);
    });

    testWidgets('a title cannot pose as emphasis or as a placeholder', (tester) async {
      final live = _Live([_showing('a', 1, title: '</b>{handle}<b>')]);
      await _pump(tester, live);
      expect(_rowText(tester, 0), 'A p3a is showing </b>{handle}<b> by @pixel_bob');
    });

    testWidgets('takes no space when nothing is showing', (tester) async {
      final live = _Live([]);
      await _pump(tester, live);
      expect(live.calls, 1);
      expect(find.text('Live on players'), findsNothing);
      expect(tester.getSize(find.byType(LiveOnPlayers)).height, 0);
    });

    testWidgets('is not shown, and nothing is asked, without the switch', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live, gate: false);
      expect(live.calls, 0);
      expect(find.text('Live on players'), findsNothing);
    });

    testWidgets('is not shown, and nothing is asked, for a signed-out visitor',
        (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live, signedIn: false);
      expect(live.calls, 0);
      expect(find.text('Live on players'), findsNothing);
    });

    testWidgets('a hint refetches, and the new showing goes on top', (tester) async {
      final live = _Live([_showing('a', 1, title: 'First')]);
      await _pump(tester, live);
      expect(live.calls, 1);

      live.items = [_showing('b', 2, title: 'Second'), ...live.items];
      _container(tester).read(liveHintBusProvider).add(const LiveHint(LiveHint.liveImpressions));
      await _settle(tester);

      expect(live.calls, 2);
      expect(_rowText(tester, 0), contains('Second'));
      expect(_rowText(tester, 1), contains('First'));
    });

    testWidgets('a showing the server no longer lists goes away', (tester) async {
      final live = _Live([_showing('a', 1, title: 'First'), _showing('b', 2, title: 'Gone')]);
      await _pump(tester, live);
      live.items = [live.items.first];
      _container(tester).read(liveHintBusProvider).add(const LiveHint(LiveHint.liveImpressions));
      await _settle(tester);
      expect(find.textContaining('Gone', findRichText: true), findsNothing);
      expect(find.textContaining('First', findRichText: true), findsOneWidget);
    });

    testWidgets('a resync after a gap in the stream refetches once', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live);
      _container(tester).read(liveHintBusProvider).add(LiveHint.resync);
      await _settle(tester);
      expect(live.calls, 2);
    });

    testWidgets('other hints do not refetch', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live);
      _container(tester).read(liveHintBusProvider)
        ..add(const LiveHint(LiveHint.pulse))
        ..add(const LiveHint(LiveHint.feedRecent, post: 'p1'));
      await _settle(tester);
      expect(live.calls, 1);
    });

    testWidgets('asks nothing while the Contribute page is not the one showing',
        (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live, active: false);
      _container(tester).read(liveHintBusProvider).add(const LiveHint(LiveHint.liveImpressions));
      await _settle(tester);
      await tester.pump(kLiveImpressionsTick);
      expect(live.calls, 0);
      expect(find.text('Live on players'), findsNothing);
    });

    testWidgets('asks nothing while the app is in the background, and catches up after',
        (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live, streamUp: false);
      expect(live.calls, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      _container(tester).read(liveHintBusProvider).add(const LiveHint(LiveHint.liveImpressions));
      await tester.pump(kLiveImpressionsTick * 3);
      expect(live.calls, 1);

      // Coming back within a few seconds of a fetch asks nothing; that is measured on the
      // real clock, so let it pass for real.
      await tester.runAsync(
          () => Future<void>.delayed(kLiveImpressionsFresh + const Duration(milliseconds: 200)));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester);
      expect(live.calls, 2);
    });

    testWidgets('does not poll while the hinted stream is up', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live);
      await tester.pump(kLiveImpressionsTick * 4);
      expect(live.calls, 1);
    });

    testWidgets('polls every 30 seconds while the stream is down', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live, streamUp: false);
      expect(live.calls, 1);
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      expect(live.calls, 2);
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      expect(live.calls, 3);
    });

    testWidgets('a row that reaches the end of the window is asked about once, then dropped',
        (tester) async {
      final live = _Live([
        _showing('a', 1, title: 'Recent'),
        _showing('b', 2, title: 'Old', ago: const Duration(minutes: 59, seconds: 56)),
      ]);
      await _pump(tester, live);
      expect(find.textContaining('Old', findRichText: true), findsOneWidget);
      // The test clock moves `timeAgo` and the window together only in real time, so wait
      // for real: the row is four seconds from the edge.
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      // The server still lists it with the same time (a phone whose clock runs ahead): the
      // row stays for now, and is not asked about again.
      expect(live.calls, 2);
      expect(find.textContaining('Old', findRichText: true), findsOneWidget);
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      expect(live.calls, 2, reason: 'one question per row and time, not one every 30 seconds');
      expect(find.textContaining('Old', findRichText: true), findsNothing);
      expect(find.textContaining('Recent', findRichText: true), findsOneWidget);
    });

    testWidgets('a device that keeps showing one artwork keeps its row past the hour',
        (tester) async {
      // Thread 0021, message 0004: one row per device and artwork, no hint for a repeat.
      final live = _Live([
        _showing('loop', 2, title: 'Looping', ago: const Duration(minutes: 59, seconds: 56)),
      ]);
      await _pump(tester, live);
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
      // The device showed it again meanwhile: same id, a later time.
      live.items = [_showing('loop', 2, title: 'Looping')];
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      expect(live.calls, 2);
      expect(find.textContaining('Looping', findRichText: true), findsOneWidget);
      await tester.pump(kLiveImpressionsTick);
      await _settle(tester);
      expect(live.calls, 2, reason: 'the row is fresh again: nothing to ask');
      expect(find.textContaining('Looping', findRichText: true), findsOneWidget);
    });

    testWidgets('a row that only moves to the top keeps its id and does not fade in again',
        (tester) async {
      final live = _Live([_showing('a', 1, title: 'First'), _showing('b', 2, title: 'Second')]);
      await _pump(tester, live);
      live.items = [_showing('b', 2, title: 'Second'), _showing('a', 1, title: 'First')];
      _container(tester).read(liveHintBusProvider).add(const LiveHint(LiveHint.liveImpressions));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(_rowText(tester, 0), contains('Second'));
      // Both rows were on screen already: none starts transparent.
      for (final o in tester.widgetList<Opacity>(find.byType(Opacity))) {
        expect(o.opacity, 1);
      }
      await _settle(tester);
    });

    testWidgets('shows only the rows that fit, and at least three', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final live = _Live([for (var i = 0; i < 20; i++) _showing('s$i', i + 1, title: 'Art $i')]);
      await _pump(tester, live);
      int shown() => find.textContaining('is showing', findRichText: true).evaluate().length;
      expect(shown(), greaterThan(3));
      expect(shown(), lessThan(20));
      // Everything shown fits the page: nothing to scroll.
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.maxScrollExtent, 0);

      // A screen too short for three rows shows three all the same, and scrolls.
      tester.view.physicalSize = const Size(400, 420);
      await _settle(tester);
      expect(shown(), 3);
    });

    testWidgets('tapping a row opens the artwork', (tester) async {
      final live = _Live([_showing('a', 1)]);
      await _pump(tester, live);
      await tester.tap(find.textContaining('is showing', findRichText: true));
      await _settle(tester);
      expect(find.byType(ArtworkDetailPage), findsOneWidget);
    });
  });
}
