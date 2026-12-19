import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../models/mod_dashboard.dart';
import '../models/mod_report.dart' show ModerationSummary;
import '../state/moderation_providers.dart';
import 'mod_activity_tab.dart';
import 'mod_metrics_tab.dart';
import 'pending_approval_page.dart';
import 'reports_queue_page.dart';
import 'widgets/common.dart';
import 'widgets/mod_charts.dart';
import 'widgets/stats_widgets.dart';

/// The moderator dashboard, reached from the home menu (moderators only). Four tabs:
/// Overview (what needs attention and how the site is doing), Queue (pending approval and,
/// on a server with the mod queue, reports), Activity (the moderator log of everything
/// members and guests do) and Metrics. messages/0023-mod-dashboard/.
class ModerationHubPage extends ConsumerStatefulWidget {
  /// The tab to open on: 0 Overview, 1 Queue, 2 Activity, 3 Metrics.
  final int initialTab;
  const ModerationHubPage({super.key, this.initialTab = 0});

  @override
  ConsumerState<ModerationHubPage> createState() => _ModerationHubPageState();
}

enum _Tab { overview, queue, activity, metrics }

class _ModerationHubPageState extends ConsumerState<ModerationHubPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
      length: _Tab.values.length,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, _Tab.values.length - 1));
  bool _reports = false; // which part of the Queue tab is shown

  @override
  void initState() {
    super.initState();
    // Fresh counts every time the dashboard opens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(moderationSummaryProvider);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _show(_Tab tab, {bool? reports}) {
    if (reports != null) setState(() => _reports = reports);
    _tabs.animateTo(tab.index);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final queue = ref.watch(modQueueEnabledProvider);
    final summary = queue ? ref.watch(moderationSummaryProvider).valueOrNull : null;
    // Keeps decisions that wait for their Undo alive across the tabs.
    ref.watch(pendingDecisionsProvider);
    final waiting = summary?.total ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.menuModeration),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.center,
          tabs: [
            Tab(text: l10n.modTabOverview),
            Tab(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(l10n.modTabQueue),
                if (waiting > 0) ...[
                  const SizedBox(width: 6),
                  Badge(label: Text(waiting > 99 ? '99+' : '$waiting')),
                ],
              ]),
            ),
            Tab(text: l10n.modTabActivity),
            Tab(text: l10n.modTabMetrics),
          ],
        ),
      ),
      body: TabBarView(controller: _tabs, children: [
        _KeepAlive(
          child: _OverviewTab(
            onQueue: (reports) => _show(_Tab.queue, reports: reports),
            onActivity: () => _show(_Tab.activity),
            onMetrics: () => _show(_Tab.metrics),
          ),
        ),
        _KeepAlive(child: _queueTab(queue, summary)),
        const _KeepAlive(child: ModActivityTab()),
        const _KeepAlive(child: ModMetricsTab()),
      ]),
    );
  }

  Widget _queueTab(bool queue, ModerationSummary? summary) {
    if (!queue) return const PendingQueueView();
    final l10n = context.l10n;
    String counted(String label, int? n) => n == null || n <= 0 ? label : '$label ($n)';
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
                value: false,
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: Text(counted(l10n.pendingTitle, summary?.pendingPosts))),
            ButtonSegment(
                value: true,
                icon: const Icon(Icons.flag_outlined, size: 18),
                label: Text(counted(l10n.reportsTitle, summary?.openReports))),
          ],
          selected: {_reports},
          onSelectionChanged: (s) => setState(() => _reports = s.first),
        ),
      ),
      Expanded(child: _reports ? const ReportsQueueView() : const PendingQueueView()),
    ]);
  }
}

class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive({required this.child});
  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true; // a tab keeps its scroll position and its loaded pages
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// What needs a moderator now, how the site moved lately, and the newest activity. Every
/// card leads to the tab that has the whole of it.
class _OverviewTab extends ConsumerWidget {
  final ValueChanged<bool> onQueue;
  final VoidCallback onActivity;
  final VoidCallback onMetrics;
  const _OverviewTab({required this.onQueue, required this.onActivity, required this.onMetrics});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final queue = ref.watch(modQueueEnabledProvider);
    final summary = queue ? ref.watch(moderationSummaryProvider).valueOrNull : null;
    final pending = ref.watch(pendingQueueProvider);
    final open = pendingOpenItems(ref);
    final metrics = ref.watch(siteMetricsProvider).valueOrNull;
    final players = ref.watch(modPlayersProvider).valueOrNull;
    final latest = ref.watch(modLatestActivityProvider);

    // The server's count when it has one; otherwise what is loaded of the queue.
    final pendingCount = summary?.pendingPosts ?? open.length;
    final more = summary == null && !pending.atEnd;
    final oldest = pending.atEnd && open.isNotEmpty ? open.last.waitingSince : null;
    final reports = summary?.openReports ?? 0;
    final clear = pendingCount == 0 && reports == 0 && !more;

    Future<void> refresh() async {
      ref.invalidate(moderationSummaryProvider);
      ref.invalidate(modLatestActivityProvider);
      ref.invalidate(siteMetricsProvider);
      ref.invalidate(modPlayersProvider);
      await ref.read(pendingQueueProvider.notifier).refresh();
      ref.read(pendingHandledProvider.notifier).state = const {};
    }

    final events = latest.valueOrNull ?? const <ModActivityItem>[];
    final t = metrics?.everyone;
    return RefreshIndicator(
      onRefresh: refresh,
      child: StatsCardList(cards: [
        StatsCard(
          title: l10n.overviewAttention,
          child: !pending.initialized && summary == null
              ? const SizedBox(height: 64, child: Center(child: CircularProgressIndicator()))
              : clear
                  ? Row(children: [
                      const Icon(Icons.task_alt, color: kUpColor),
                      const SizedBox(width: 10),
                      Expanded(child: Text(l10n.overviewAllClear)),
                    ])
                  : IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(
                          child: _QueueTile(
                            key: const ValueKey('overview-pending'),
                            icon: Icons.fact_check_outlined,
                            label: l10n.pendingTitle,
                            count: more ? '$pendingCount+' : '$pendingCount',
                            note: oldest == null ? null : l10n.pendingOldest(timeAgo(oldest)),
                            active: pendingCount > 0,
                            onTap: () => onQueue(false),
                          ),
                        ),
                        if (queue) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: _QueueTile(
                              key: const ValueKey('overview-reports'),
                              icon: Icons.flag_outlined,
                              label: l10n.reportsTitle,
                              count: '$reports',
                              active: reports > 0,
                              onTap: () => onQueue(true),
                            ),
                          ),
                        ],
                      ]),
                    ),
        ),
        if (metrics != null && t != null)
          ModTileGrid(tiles: [
            ModKpiTile(
              label: l10n.metricPosts,
              icon: Icons.image_outlined,
              color: kPostsColor,
              value: metrics.posts,
              change: MetricChange.of(
                  metrics.posts, metrics.previous['new_posts'], metrics.dailyPosts),
              spark: [for (final d in metrics.dailyPosts) d.count],
              onTap: onMetrics,
            ),
            ModKpiTile(
              label: l10n.metricSignups,
              icon: Icons.person_add_alt,
              color: kSignupsColor,
              value: metrics.signups,
              change: MetricChange.of(
                  metrics.signups, metrics.previous['new_signups'], metrics.dailySignups),
              spark: [for (final d in metrics.dailySignups) d.count],
              onTap: onMetrics,
            ),
            ModKpiTile(
              label: l10n.metricPageViews,
              icon: Icons.visibility_outlined,
              color: kViewsColor,
              value: t.pageViews,
              change: MetricChange.of(t.pageViews, metrics.previous['page_views'], t.dailyViews),
              spark: [for (final d in t.dailyViews) d.count],
              onTap: onMetrics,
            ),
            ModKpiTile(
              label: l10n.metricPlayerImpressions,
              icon: Icons.tv_outlined,
              color: kImpressionsColor,
              value: metrics.playerImpressions,
              change: MetricChange.of(metrics.playerImpressions,
                  metrics.previous['player_impressions'], metrics.dailyPlayerImpressions),
              spark: [for (final d in metrics.dailyPlayerImpressions) d.count],
              onTap: onMetrics,
            ),
          ]),
        if (metrics != null)
          Text(
              [
                l10n.metricsLastDays(metrics.availableDays),
                if (players != null) l10n.overviewPlayersOnline(players.online.length),
              ].join(' · '),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white60)),
        StatsCard(
          title: l10n.overviewLatest,
          subtitle: events.isEmpty
              ? null
              : l10n.overviewLatestSub(events.length, timeAgo(events.last.createdAt)),
          padding: const EdgeInsets.symmetric(vertical: 12),
          headingPadding: const EdgeInsetsDirectional.only(start: 14, end: 6),
          trailing: TextButton(onPressed: onActivity, child: Text(l10n.dashboardSeeAll)),
          child: latest.isLoading && events.isEmpty
              ? const SizedBox(height: 64, child: Center(child: CircularProgressIndicator()))
              : events.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child:
                          Text(l10n.actEmpty, style: const TextStyle(color: Colors.white60)),
                    )
                  : Column(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                        child: ModMixBar(activityMix(l10n, events)),
                      ),
                      for (final e in events.take(5))
                        ModActivityRow(
                          item: e,
                          compact: true,
                          onTap: () => showActivityActions(context, e,
                              filter: const ModActivityFilter()),
                        ),
                    ]),
        ),
      ]),
    );
  }
}

/// One queue on the Overview: its size, large, and how long its oldest entry has waited.
class _QueueTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String count;
  final String? note;
  final bool active;
  final VoidCallback onTap;
  const _QueueTile({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    this.note,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? const Color(0xFFE0A23B) : Colors.white38;
    return Semantics(
      button: true,
      child: Material(
        color: color.withValues(alpha: active ? 0.12 : 0.06),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: color.withValues(alpha: 0.4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(count,
                      style: const TextStyle(
                          fontSize: 28, fontWeight: FontWeight.w700, height: 1.15)),
                ),
                const Icon(Icons.chevron_right, size: 20, color: Colors.white38),
              ]),
              const SizedBox(height: 2),
              // The whole width of the tile: the longest name takes two lines on a small phone.
              Text(label, style: const TextStyle(fontSize: 12, height: 1.2)),
              if (note != null)
                Text(note!, style: const TextStyle(fontSize: 12, color: Colors.white60)),
            ]),
          ),
        ),
      ),
    );
  }
}
