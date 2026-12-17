// The Artist Dashboard and an artwork's Statistics page: parsing, the weekly comparison, the
// chart's scale, the artwork orders, and how the two pages lead to each other.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/models/artist_stats.dart';
import 'package:makapix_club/club/models/country_names.dart';
import 'package:makapix_club/club/models/country_names.g.dart';
import 'package:makapix_club/club/models/pmd.dart';
import 'package:makapix_club/club/models/post_stats.dart';
import 'package:makapix_club/club/state/stats_providers.dart';
import 'package:makapix_club/club/ui/artist_dashboard_page.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/post_stats_page.dart';
import 'package:makapix_club/club/ui/widgets/stats_widgets.dart';

import 'l10n/club_fixtures.dart';
import 'l10n/l10n_test_support.dart';

PmdPostItem _art(int id, {int views = 0, int comments = 0}) => PmdPostItem.fromJson({
      'id': id,
      'public_sqid': 'p$id',
      'title': 'Art $id',
      'view_count': views,
      'comment_count': comments,
    });

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<FakeBackend> _pump(WidgetTester tester, Widget page, {FakeBackend? backend}) async {
  final b = backend ?? fixtureBackend();
  await pumpLocalized(tester, const Locale('en'), page,
      size: const Size(400, 1600), overrides: clubOverrides(backend: b));
  await _settle(tester);
  return b;
}

void main() {
  group('ArtistStats', () {
    final s = ArtistStats.fromJson(const {
      'total_posts': 12,
      'total_views': 3400,
      'total_impressions': 560,
      'views_by_country': {'US': 200, 'BR': 150},
      'daily_views': [
        {'date': '2026-12-16', 'views': 5, 'impressions': 7},
      ],
      'total_reactions': 80,
      'reactions_by_emoji': {'❤️': 50},
      'total_views_authenticated': 1200,
      'total_impressions_authenticated': 210,
      'views_by_country_authenticated': {'US': 100},
      'daily_views_authenticated': [
        {'date': '2026-12-16', 'views': 2, 'impressions': 3},
      ],
      'total_reactions_authenticated': 40,
    });

    test('every figure has its members-only twin, the daily series included', () {
      expect((s.views(false), s.views(true)), (3400, 1200));
      expect((s.impressions(false), s.impressions(true)), (560, 210));
      expect((s.reactions(false), s.reactions(true)), (80, 40));
      expect((s.countries(false)['US'], s.countries(true)['US']), (200, 100));
      expect((s.daily(false).single.views, s.daily(true).single.impressions), (5, 3));
    });

    test('tolerates missing maps and fields', () {
      final empty = ArtistStats.fromJson(const {});
      expect(empty.views(false), 0);
      expect(empty.impressions(true), 0);
      expect(empty.countries(false), isEmpty);
      expect(empty.daily(false), isEmpty); // a server before the series
    });
  });

  group('WeekChange', () {
    test('compares the last 7 full days with the 7 before, leaving today out', () {
      final c = WeekChange.of([100, for (var i = 0; i < 7; i++) 10, for (var i = 0; i < 7; i++) 12, 999])!;
      expect((c.current, c.previous), (84, 70));
      expect(c.ratio, closeTo(0.2, 1e-9));
    });

    test('nothing before: no percentage; too short a series: no comparison', () {
      expect(WeekChange.of([for (var i = 0; i < 8; i++) 0, 5, 5, 5, 5, 5, 5, 5, 1])!.ratio, isNull);
      expect(WeekChange.of(List.filled(14, 1)), isNull);
    });
  });

  test('the chart scale is round, even, and never below the largest value', () {
    expect([1, 2, 3, 7, 9, 11, 41, 100, 101, 330].map(niceChartMax),
        [2, 2, 4, 8, 10, 20, 60, 100, 200, 400]);
  });

  test('artworks sort largest first; equal ones keep the newest first', () {
    final list = [_art(4, views: 5), _art(3, views: 9), _art(2, views: 5), _art(1, comments: 1)];
    List<int> ids(ArtworkSort s) => [for (final p in sortArtworks(list, s)) p.id];
    expect(ids(ArtworkSort.newest), [4, 3, 2, 1]);
    expect(ids(ArtworkSort.views), [3, 4, 2, 1]);
    expect(ids(ArtworkSort.comments), [1, 4, 3, 2]);
  });

  test('countries: names per language, flags, and codes nobody knows', () {
    expect(countryName('BR', 'en'), 'Brazil');
    expect(countryName('de', 'pt'), 'Alemanha');
    expect(countryName('JP', 'zh'), '日本');
    expect(countryName('??', 'en'), '??');
    expect(countryFlag('BR'), '🇧🇷');
    expect(countryFlag('T1'), '');
    for (final e in kCountryNames.entries) {
      expect(e.value.split('|').length, kCountryCodes.length ~/ 2, reason: e.key);
    }
  });

  group('Artist Dashboard page', () {
    testWidgets('a headline card switches the chart and the top artworks', (tester) async {
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'));
      expect(find.text('Daily views'), findsOneWidget);
      expect(find.text('(untitled)'), findsOneWidget); // 23.4K views, no impressions
      await tester.tap(find.byKey(const ValueKey('stats-metric-impressions')));
      await _settle(tester);
      expect(find.text('Daily views'), findsNothing);
      expect(find.text('Daily impressions'), findsOneWidget);
      expect(find.text('(untitled)'), findsNothing);
    });

    testWidgets('touching the chart reads out a day; the same day again lets go', (tester) async {
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'));
      final chart = find.byKey(const ValueKey('stats-chart'));
      final firstDay = tester.getTopLeft(chart) + const Offset(3, 60);
      await tester.tapAt(firstDay);
      await _settle(tester);
      expect(find.text('Sep 1: 3'), findsOneWidget);
      await tester.tapAt(firstDay);
      await _settle(tester);
      expect(find.text('Sep 1: 3'), findsNothing);
      // A drag along it moves the day and does not turn the tab.
      await tester.dragFrom(tester.getCenter(chart), const Offset(-150, 0));
      await _settle(tester);
      expect(find.textContaining(RegExp(r'^Sep \d+: \d+$')), findsOneWidget);
      expect(find.text('Daily views'), findsOneWidget);
    });

    testWidgets('members only: a chip says so and its cross counts everyone again',
        (tester) async {
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'));
      expect(find.text('79K'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await _settle(tester);
      await tester.tap(find.byType(CheckedPopupMenuItem<bool>).last);
      await _settle(tester);
      expect(find.byType(InputChip), findsOneWidget);
      expect(find.text('79K'), findsNothing);
      expect(find.text('All time, everyone'), findsOneWidget);
      await tester.tap(find.byTooltip('Everyone'));
      await _settle(tester);
      expect(find.byType(InputChip), findsNothing);
      expect(find.text('79K'), findsOneWidget);
    });

    testWidgets('See all opens the list in the order of the selected figure', (tester) async {
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'));
      await tester.tap(find.text('See all'));
      await _settle(tester);
      final chip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('dashboard-sort-views')));
      expect(chip.selected, isTrue);
      expect(find.byIcon(Icons.filter_alt_outlined), findsNothing); // Overview's alone
      double y(String t) => tester.getTopLeft(find.text(t).hitTestable()).dy;
      final first = fixturePost(1).title;
      expect(y('(untitled)'), lessThan(y(first)));
      await tester.tap(find.byKey(const ValueKey('dashboard-sort-newest')));
      await _settle(tester);
      expect(y(first), lessThan(y('(untitled)')));
    });

    testWidgets('an artwork opens its statistics, and their header its page', (tester) async {
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'));
      await tester.tap(find.text('(untitled)'));
      await _settle(tester);
      expect(find.byType(PostStatsPage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stats-artwork')));
      await _settle(tester);
      expect(find.byType(ArtworkDetailPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('nothing published yet: one message, no empty cards', (tester) async {
      final b = fixtureBackend()
        ..on('GET', r'/user/[^/]+/artist-dashboard', (_) => {
              'artist_stats': {'total_posts': 0},
            })
        ..on('GET', r'/pmd/posts', (_) => {'items': const [], 'next_cursor': null});
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'), backend: b);
      expect(find.text('Publish an artwork and its statistics appear here.'), findsOneWidget);
      expect(find.byType(StatsCard), findsNothing);
    });

    testWidgets('the artwork list reads every page before it sorts', (tester) async {
      final b = fixtureBackend()
        ..on('GET', r'/pmd/posts', (o) => {
              'items': [
                {
                  ...fixturePostJson(o.queryParameters['cursor'] == null ? 1 : 2, mine: true),
                  'title': o.queryParameters['cursor'] == null ? 'Newest' : 'Oldest',
                  'view_count': o.queryParameters['cursor'] == null ? 1 : 500,
                }
              ],
              'next_cursor': o.queryParameters['cursor'] == null ? 'next' : null,
            });
      await _pump(tester, const ArtistDashboardPage(userKey: 't5'), backend: b);
      expect(tester.getTopLeft(find.text('Oldest')).dy,
          lessThan(tester.getTopLeft(find.text('Newest')).dy));
    });
  });

  testWidgets('statistics opened from an artwork: the header goes back to it', (tester) async {
    await _pump(
        tester,
        Builder(
            builder: (context) => TextButton(
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => PostStatsPage(
                            artwork: StatsArtwork.ofPost(fixturePost(1)), fromArtwork: true))),
                child: const Text('artwork'))));
    await tester.tap(find.text('artwork'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('stats-artwork')));
    await _settle(tester);
    expect(find.byType(PostStatsPage), findsNothing);
    expect(find.text('artwork'), findsOneWidget);
  });
}
