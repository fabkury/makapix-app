import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:makapix_club/l10n/l10n.dart';

import '../models/club_error.dart';
import '../models/country_names.dart';
import '../models/mod_dashboard.dart';
import '../state/moderation_providers.dart';
import 'widgets/common.dart';
import 'widgets/mod_charts.dart';
import 'widgets/stats_widgets.dart';

/// The site's figures for moderators (`GET /admin/sitewide-stats`,
/// `GET /admin/online-players`), in three groups: Community, Traffic, Players. A headline
/// tile selects the figure its group's chart shows. With the server's `metric_ranges` the
/// window can be changed and every figure is compared with the period before.
class ModMetricsTab extends ConsumerStatefulWidget {
  const ModMetricsTab({super.key});

  @override
  ConsumerState<ModMetricsTab> createState() => _ModMetricsTabState();
}

enum _Community { signups, posts, reactions, comments, active }

enum _Traffic { views, visitors }

class _ModMetricsTabState extends ConsumerState<ModMetricsTab> {
  bool _membersOnly = false;
  _Community _community = _Community.posts;
  _Traffic _traffic = _Traffic.views;
  bool _allPlayers = false;

  Future<void> _refresh() async {
    ref.read(metricsForceRefreshProvider.notifier).state = true;
    ref.invalidate(siteMetricsProvider);
    ref.invalidate(modPlayersProvider);
    try {
      await ref.read(siteMetricsProvider.future);
    } catch (_) {/* the page shows the failure */}
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(siteMetricsProvider);
    final metrics = async.valueOrNull;
    if (metrics == null) {
      return async.hasError
          ? ClubErrorRetry(
              message: clubErrorText(async.error!, l10n.metricsLoadError),
              onRetry: () async => ref.invalidate(siteMetricsProvider))
          : const Center(child: CircularProgressIndicator());
    }
    final ranges = ref.watch(modDashboardCapsProvider).contains(kModCapMetricRanges);
    final days = ref.watch(metricsDaysProvider);
    final players = ref.watch(modPlayersProvider).valueOrNull;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: StatsCardList(cards: [
        _controls(ranges, days, async.isLoading),
        if (metrics.availableDays < metrics.windowDays)
          Text(l10n.metricsPartial(metrics.availableDays),
              style: const TextStyle(fontSize: 12, color: Colors.white60)),
        ModSectionHeader(l10n.metricsCommunity, Icons.groups_outlined),
        ..._communitySection(metrics),
        ModSectionHeader(l10n.metricsTraffic, Icons.travel_explore_outlined),
        ..._trafficSection(metrics),
        ModSectionHeader(l10n.pulseFilterPlayers, Icons.tv_outlined),
        ..._playersSection(metrics, players),
        ModSectionHeader(l10n.metricsSystem, Icons.dns_outlined),
        _systemCard(metrics),
        if (metrics.computedAt case final t?)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
                l10n.metricsUpdated(DateFormat.Hm(l10n.localeName).format(t.toLocal())),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.white38)),
          ),
      ]),
    );
  }

  Widget _controls(bool ranges, int days, bool loading) {
    final l10n = context.l10n;
    return Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (ranges)
        for (final d in kMetricRanges)
          ChoiceChip(
            key: ValueKey('metrics-range-$d'),
            label: Text(l10n.metricsDays(d)),
            selected: d == days,
            onSelected: (_) => ref.read(metricsDaysProvider.notifier).state = d,
          ),
      FilterChip(
        avatar: _membersOnly ? null : const Icon(Icons.filter_alt_outlined, size: 16),
        label: Text(l10n.statsMembersOnly),
        selected: _membersOnly,
        onSelected: (on) => setState(() => _membersOnly = on),
      ),
      if (loading)
        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
    ]);
  }

  String _period(SiteMetrics m) => context.l10n.metricsLastDays(m.availableDays);

  /// "+18% against the 14 days before", or the two halves of the window on a server that
  /// sends no earlier period.
  Widget? _changeLine(MetricChange? c, SiteMetrics m, List<DayCount> daily) {
    final ratio = c?.ratio;
    if (c == null || ratio == null) return null;
    final l10n = context.l10n;
    final percent = modPercent(context, ratio);
    final up = (ratio * 100).round() > 0;
    final rest = c.withinWindow
        ? l10n.metricsVsHalf((daily.length - 1) ~/ 2)
        : l10n.metricsVsBefore(m.windowDays);
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: percent,
            style: TextStyle(
                fontWeight: FontWeight.w600, color: up ? kUpColor : Colors.white)),
        TextSpan(text: '  $rest'),
      ]),
      style: const TextStyle(fontSize: 12, color: Colors.white60),
    );
  }

  Widget _seriesCard(String title, Color color, SiteMetrics m, List<DayCount> daily,
          MetricChange? change, {String? hint}) =>
      ModSeriesCard(
        key: ValueKey(title),
        title: title,
        period: _period(m),
        labels: [for (final d in daily) modDayLabel(context, d.date)],
        values: [for (final d in daily) d.count],
        color: color,
        emptyText: context.l10n.metricsEmpty,
        lead: _changeLine(change, m, daily),
        hint: hint,
      );

  List<Widget> _communitySection(SiteMetrics m) {
    final l10n = context.l10n;
    final defs = <_Community, (String, IconData, Color, int, List<DayCount>, String)>{
      _Community.posts: (
        l10n.metricPosts, Icons.image_outlined, kPostsColor, m.posts, m.dailyPosts, 'new_posts'
      ),
      _Community.signups: (
        l10n.metricSignups, Icons.person_add_alt, kSignupsColor, m.signups, m.dailySignups,
        'new_signups'
      ),
      if (m.reactions case final n?)
        _Community.reactions: (
          l10n.statReactions, Icons.favorite_border, kReactionsColor, n, m.dailyReactions,
          'reactions'
        ),
      if (m.comments case final n?)
        _Community.comments: (
          l10n.statComments, Icons.mode_comment_outlined, kCommentsColor, n, m.dailyComments,
          'comments'
        ),
      if (m.activeMembers case final n?)
        _Community.active: (
          l10n.metricActive, Icons.bolt_outlined, kActiveColor, n, m.dailyActiveMembers,
          'active_members'
        ),
    };
    final selected = defs.containsKey(_community) ? _community : _Community.posts;
    MetricChange? change(_Community k) {
      final d = defs[k]!;
      // Active members are distinct over the window: the halves of the days do not add up
      // to that, so only the server's own earlier total is compared.
      if (k == _Community.active) {
        final before = m.previous[d.$6];
        return before == null ? null : MetricChange(d.$4, before);
      }
      return MetricChange.of(d.$4, m.previous[d.$6], d.$5);
    }

    final sel = defs[selected]!;
    return [
      ModTileGrid(tiles: [
        for (final e in defs.entries)
          ModKpiTile(
            key: ValueKey('metric-${e.key.name}'),
            label: e.value.$1,
            icon: e.value.$2,
            color: e.value.$3,
            value: e.value.$4,
            change: change(e.key),
            selected: e.key == selected,
            onTap: () => setState(() => _community = e.key),
          ),
      ]),
      _seriesCard(sel.$1, sel.$3, m, sel.$5, change(selected)),
    ];
  }

  List<Widget> _trafficSection(SiteMetrics m) {
    final l10n = context.l10n;
    final t = m.traffic(membersOnly: _membersOnly);
    final s = _membersOnly ? '_authenticated' : '';
    final views = MetricChange.of(t.pageViews, m.previous['page_views$s'], t.dailyViews);
    final visitors =
        MetricChange.of(t.visitorDays, m.previous['unique_visitors$s'], t.dailyVisitors);
    final language = l10n.localeName.split('_').first;
    List<MapEntry<String, int>> top(Map<String, int> map, [int n = 8]) =>
        (map.entries.where((e) => e.value > 0).toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .take(n)
            .toList();
    Widget bars(String title, Map<String, int> map, StatsBar Function(MapEntry<String, int>) bar) =>
        StatsCard(
          title: title,
          subtitle: _period(m),
          child: StatsBars(
              bars: [for (final e in top(map)) bar(e)], total: t.pageViews, color: kViewsColor),
        );
    StatsBar plain(MapEntry<String, int> e) => StatsBar(label: e.key, count: e.value);
    final hourly = t.hourlyViews;
    return [
      ModTileGrid(tiles: [
        ModKpiTile(
          label: l10n.metricPageViews,
          icon: Icons.visibility_outlined,
          color: kViewsColor,
          value: t.pageViews,
          change: views,
          selected: _traffic == _Traffic.views,
          onTap: () => setState(() => _traffic = _Traffic.views),
        ),
        ModKpiTile(
          label: l10n.metricVisitorDays,
          icon: Icons.people_outline,
          color: kVisitorsColor,
          value: t.visitorDays,
          change: visitors,
          selected: _traffic == _Traffic.visitors,
          onTap: () => setState(() => _traffic = _Traffic.visitors),
        ),
      ]),
      if (_traffic == _Traffic.views)
        _seriesCard(l10n.metricPageViews, kViewsColor, m, t.dailyViews, views)
      else
        _seriesCard(l10n.metricVisitorDays, kVisitorsColor, m, t.dailyVisitors, visitors,
            hint: l10n.metricsVisitorDaysHint),
      if (hourly.isNotEmpty)
        ModSeriesCard(
          title: l10n.metricsHourlyTitle,
          period: l10n.metricsLast24h,
          labels: [
            for (final h in hourly)
              h.hour == null ? '' : DateFormat.Hm(l10n.localeName).format(h.hour!.toLocal()),
          ],
          values: [for (final h in hourly) h.count],
          color: kViewsColor,
          emptyText: l10n.metricsEmpty,
        ),
      if (t.byPage.isNotEmpty) bars(l10n.metricsTopPages, t.byPage, plain),
      if (t.byCountry.isNotEmpty)
        bars(
            l10n.statsByCountry,
            t.byCountry,
            (e) => StatsBar(
                mark: countryFlag(e.key), label: countryName(e.key, language), count: e.value)),
      if (t.referrers.isNotEmpty) bars(l10n.metricsReferrers, t.referrers, plain),
      if (t.byDevice.isNotEmpty)
        bars(l10n.statsByDevice, t.byDevice,
            (e) => StatsBar(label: statsBucketLabel(e.key), count: e.value)),
    ];
  }

  List<Widget> _playersSection(SiteMetrics m, ModPlayers? players) {
    final l10n = context.l10n;
    final ranked = (m.byPlayer.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value)));
    const few = 6;
    final shown = _allPlayers ? ranked : ranked.take(few).toList();
    final change = MetricChange.of(
        m.playerImpressions, m.previous['player_impressions'], m.dailyPlayerImpressions);
    final before = m.previous['active_players'];
    return [
      ModTileGrid(tiles: [
        ModKpiTile(
          label: l10n.metricPlayerImpressions,
          icon: Icons.tv_outlined,
          color: kImpressionsColor,
          value: m.playerImpressions,
          change: change,
        ),
        ModKpiTile(
          label: l10n.metricActivePlayers,
          icon: Icons.devices_other_outlined,
          color: kImpressionsColor,
          value: m.activePlayers,
          change: before == null ? null : MetricChange(m.activePlayers, before),
        ),
      ]),
      _seriesCard(l10n.metricPlayerImpressions, kImpressionsColor, m, m.dailyPlayerImpressions,
          change),
      if (ranked.isNotEmpty)
        StatsCard(
          title: l10n.metricsTopPlayers,
          subtitle: _period(m),
          trailing: ranked.length > few
              ? TextButton(
                  onPressed: () => setState(() => _allPlayers = !_allPlayers),
                  child: Text(_allPlayers ? l10n.metricsShowFewer : l10n.dashboardSeeAll))
              : null,
          child: StatsBars(
            bars: [for (final e in shown) StatsBar(label: e.key, count: e.value)],
            total: m.playerImpressions,
            color: kImpressionsColor,
          ),
        ),
      if (players != null) ...[
        StatsCard(
          title: l10n.metricsOnlinePlayers(players.online.length),
          padding: const EdgeInsets.symmetric(vertical: 12),
          headingPadding: const EdgeInsets.symmetric(horizontal: 14),
          child: players.online.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(l10n.metricsNoPlayersOnline,
                      style: const TextStyle(color: Colors.white60)),
                )
              : Column(children: [for (final p in players.online) ModPlayerRow(p)]),
        ),
        if (players.recent.isNotEmpty)
          StatsCard(
            title: l10n.metricsRecentPlayers(players.recentWindowDays),
            padding: const EdgeInsets.symmetric(vertical: 12),
            headingPadding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [for (final p in players.recent) ModPlayerRow(p)]),
          ),
      ],
    ];
  }

  Widget _systemCard(SiteMetrics m) {
    final l10n = context.l10n;
    final errors = (m.errorsByType.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value)));
    return StatsCard(
      title: l10n.metricsSystemTitle,
      subtitle: _period(m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        StatsFigures([(l10n.metricApiCalls, m.apiCalls), (l10n.metricErrors, m.errors)]),
        if (errors.isNotEmpty) ...[
          const SizedBox(height: 14),
          StatsBars(
            bars: [for (final e in errors.take(8)) StatsBar(label: e.key, count: e.value)],
            total: m.errors,
            color: kErrorsColor,
          ),
        ],
      ]),
    );
  }
}

/// A player in the moderator lists: name, what it is and whose, and when it was last seen.
class ModPlayerRow extends StatelessWidget {
  final ModPlayer player;
  const ModPlayerRow(this.player, {super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = player;
    final online = p.transport != null;
    final details = [
      ?p.model,
      ?p.firmware,
      if (p.ownerHandle != null) '@${p.ownerHandle}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
              color: online ? kUpColor : Colors.white24, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name ?? l10n.actUnnamedPlayer, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (details.isNotEmpty)
              Text(details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white60)),
          ]),
        ),
        const SizedBox(width: 8),
        Text(online ? p.transport!.toUpperCase() : timeAgo(p.lastSeenAt),
            style: const TextStyle(fontSize: 12, color: Colors.white60)),
      ]),
    );
  }
}
