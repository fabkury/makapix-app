import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/artist_stats.dart';
import '../models/club_error.dart';
import '../models/pmd.dart';
import '../state/stats_providers.dart';
import 'post_stats_page.dart';
import 'widgets/common.dart';
import 'widgets/stats_widgets.dart';

/// The signed-in member's Artist Dashboard (`SPEC-CLUB.md` §16), in two tabs. **Overview**:
/// Views and Impressions of the last 30 days over one daily chart, the all-time totals, the
/// top artworks, and where the views came from. **Artworks**: every artwork with its all-time
/// figures, in the order of any of them. An artwork opens its own statistics
/// ([PostStatsPage]), and from there its page.
class ArtistDashboardPage extends ConsumerStatefulWidget {
  /// The member's own public_sqid or UUID; the dashboard endpoint accepts either. The artwork
  /// list is always the signed-in member's.
  final String userKey;
  const ArtistDashboardPage({super.key, required this.userKey});
  @override
  ConsumerState<ArtistDashboardPage> createState() => _ArtistDashboardPageState();
}

class _ArtistDashboardPageState extends ConsumerState<ArtistDashboardPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() => setState(() {})); // the filter button belongs to Overview
  bool _membersOnly = false;
  StatMetric _metric = StatMetric.views;
  ArtworkSort _sort = ArtworkSort.newest;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    // A failed list keeps the one on screen, as the figures do.
    Future<Object?> artworks() async {
      try {
        ref.invalidate(dashboardArtworksProvider);
        await ref.read(dashboardArtworksProvider.future);
        return null;
      } catch (e) {
        return e;
      }
    }

    final errors = await Future.wait([
      ref.read(artistDashboardProvider(widget.userKey).notifier).refresh(),
      artworks(),
    ]);
    final error = errors.nonNulls.firstOrNull;
    if (error == null || !mounted) return;
    messenger.showSnackBar(
        SnackBar(content: ClubMessageText(clubErrorText(error, l10n.dashboardLoadError))));
  }

  void _seeAll() {
    setState(() => _sort = switch (_metric) {
          StatMetric.views => ArtworkSort.views,
          StatMetric.impressions => ArtworkSort.impressions,
        });
    _tabs.animateTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        // Scaled down a little where the name is longer than a small phone's bar (fr, ja).
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(l10n.menuArtistDashboard),
        ),
        actions: [
          if (_tabs.index == 0)
            StatsAudienceButton(
                membersOnly: _membersOnly, onChanged: (v) => setState(() => _membersOnly = v)),
        ],
        bottom: TabBar(controller: _tabs, tabs: [
          Tab(text: l10n.dashboardTabOverview),
          Tab(text: l10n.searchTabArtworks),
        ]),
      ),
      body: TabBarView(controller: _tabs, children: [
        _KeepAlive(child: _overview()),
        _KeepAlive(
          child: _ArtworksTab(
              sort: _sort, onSort: (s) => setState(() => _sort = s), onRefresh: _refresh),
        ),
      ]),
    );
  }

  Widget _overview() {
    final provider = artistDashboardProvider(widget.userKey);
    return ref.watch(provider).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ClubErrorRetry(
            message: clubErrorText(e, context.l10n.dashboardLoadError),
            onRetry: ref.read(provider.notifier).load,
          ),
          data: (s) => RefreshIndicator(
            onRefresh: _refresh,
            child: s.totalPosts == 0
                ? ListView(children: [
                    SizedBox(
                        height: 320,
                        child: ClubEmpty(
                            message: context.l10n.dashboardEmpty,
                            icon: Icons.insights_outlined)),
                  ])
                : _cards(s),
          ),
        );
  }

  Widget _cards(ArtistStats s) {
    final l10n = context.l10n;
    final m = _membersOnly;
    final artworks = ref.watch(dashboardArtworksProvider).valueOrNull;
    return StatsCardList(cards: [
      if (m) StatsAudienceChip(onClear: () => setState(() => _membersOnly = false)),
      StatsTrend(
        views: s.views(m),
        impressions: s.impressions(m),
        daily: s.daily(m),
        metric: _metric,
        onMetric: (v) => setState(() => _metric = v),
      ),
      ?_topArtworks(artworks),
      StatsCard(
        title: l10n.statsAllTime,
        child: StatsFigures([
          // The list's own length where it is known: the server's total still counts artworks
          // the member has deleted.
          (l10n.searchTabArtworks, artworks?.length ?? s.totalPosts),
          (l10n.statReactions, s.reactions(m)),
          (l10n.statComments, s.comments(m)),
        ]),
      ),
      ...statsBreakdowns(
        context,
        views: s.views(m),
        countries: s.countries(m),
        devices: s.devices(m),
        reactions: s.reactions(m),
        emoji: s.emoji(m),
      ),
    ]);
  }

  /// The three artworks with the most of the selected figure; null when none has any, and
  /// while the list is on its way (the Artworks tab shows a failure to load it).
  Widget? _topArtworks(List<PmdPostItem>? artworks) {
    if (artworks == null) return null;
    final l10n = context.l10n;
    final (sort, figure) = switch (_metric) {
      StatMetric.views => (ArtworkSort.views, (PmdPostItem p) => p.viewCount),
      StatMetric.impressions => (ArtworkSort.impressions, (PmdPostItem p) => p.impressionCount),
    };
    final top = sortArtworks(artworks, sort).where((p) => figure(p) > 0).take(3).toList();
    if (top.isEmpty) return null;
    return StatsCard(
      title: l10n.dashboardTopArtworks,
      subtitle: _membersOnly ? l10n.statsAllTimeEveryone : l10n.statsAllTime,
      padding: const EdgeInsets.symmetric(vertical: 10),
      headingPadding: const EdgeInsetsDirectional.only(start: 14, end: 6),
      trailing: TextButton(onPressed: _seeAll, child: Text(l10n.dashboardSeeAll)),
      child: Column(children: [for (final p in top) _ArtworkRow(p, sort: sort)]),
    );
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
  bool get wantKeepAlive => true; // keep the scroll position across tab switches
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _ArtworksTab extends ConsumerStatefulWidget {
  final ArtworkSort sort;
  final ValueChanged<ArtworkSort> onSort;
  final Future<void> Function() onRefresh;
  const _ArtworksTab({required this.sort, required this.onSort, required this.onRefresh});

  @override
  ConsumerState<_ArtworksTab> createState() => _ArtworksTabState();
}

class _ArtworksTabState extends ConsumerState<_ArtworksTab> {
  final _sc = ScrollController();

  @override
  void didUpdateWidget(_ArtworksTab old) {
    super.didUpdateWidget(old);
    // A new order starts from its top.
    if (old.sort != widget.sort && _sc.hasClients) _sc.jumpTo(0);
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ref.watch(dashboardArtworksProvider).when(
          // A refresh that fails keeps the list (the page says so in a snack bar).
          skipError: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ClubErrorRetry(
            message: clubErrorText(e, context.l10n.dashboardLoadError),
            onRetry: () async => ref.invalidate(dashboardArtworksProvider),
          ),
          data: _list,
        );
  }

  Widget _list(List<PmdPostItem> items) {
    final l10n = context.l10n;
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(children: [
          SizedBox(
              height: 320,
              child: ClubEmpty(message: l10n.dashboardEmpty, icon: Icons.insights_outlined)),
        ]),
      );
    }
    final sorted = sortArtworks(items, widget.sort);
    return CenteredContent(
      child: Column(children: [
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(16) + 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final s in ArtworkSort.values)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Center(
                    child: ChoiceChip(
                      key: ValueKey('dashboard-sort-${s.name}'),
                      label: Text(switch (s) {
                        ArtworkSort.newest => l10n.sortNewest,
                        ArtworkSort.views => l10n.statViews,
                        ArtworkSort.impressions => l10n.statImpressions,
                        ArtworkSort.reactions => l10n.statReactions,
                        ArtworkSort.comments => l10n.statComments,
                      }),
                      selected: s == widget.sort,
                      onSelected: (_) => widget.onSort(s),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.onRefresh,
            child: ListView.builder(
              controller: _sc,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
              itemCount: sorted.length + 1,
              itemBuilder: (_, i) => i == 0
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                      child: Text(l10n.statsAllTime,
                          style: const TextStyle(color: Colors.white60, fontSize: 12)),
                    )
                  : _ArtworkRow(sorted[i - 1], sort: widget.sort),
            ),
          ),
        ),
      ]),
    );
  }
}

/// An artwork with its all-time figures; the one the list is ordered by stands out. Opens the
/// artwork's statistics.
class _ArtworkRow extends StatelessWidget {
  final PmdPostItem post;
  final ArtworkSort sort;
  const _ArtworkRow(this.post, {required this.sort});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final artwork = StatsArtwork.ofPmd(post);
    Widget figure(ArtworkSort which, IconData icon, int n, String name) {
      final on = which == sort;
      final color = on ? Colors.white : Colors.white60;
      return Semantics(
        label: '$name: $n',
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(statsCount(n),
              style: TextStyle(
                  fontSize: 13, color: color, fontWeight: on ? FontWeight.w700 : null)),
        ]),
      );
    }

    return InkWell(
      onTap: () => Navigator.push(context,
          MaterialPageRoute(builder: (_) => PostStatsPage(artwork: artwork))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(children: [
          Opacity(
              opacity: post.hiddenByUser ? 0.45 : 1, child: StatsThumb(artwork, size: 56)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(post.title.isEmpty ? l10n.untitledParens : post.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500)),
                ),
                if (post.hiddenByUser) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.visibility_off_outlined, size: 14, color: Colors.white38),
                ],
                const SizedBox(width: 8),
                Text(timeAgo(post.createdAt),
                    style: const TextStyle(color: Colors.white60, fontSize: 12)),
              ]),
              const SizedBox(height: 5),
              Wrap(spacing: 14, runSpacing: 2, children: [
                figure(ArtworkSort.views, StatMetric.views.icon, post.viewCount, l10n.statViews),
                figure(ArtworkSort.impressions, StatMetric.impressions.icon,
                    post.impressionCount, l10n.statImpressions),
                figure(ArtworkSort.reactions, Icons.favorite_border, post.reactionCount,
                    l10n.statReactions),
                figure(ArtworkSort.comments, Icons.mode_comment_outlined, post.commentCount,
                    l10n.statComments),
              ]),
            ]),
          ),
          const Icon(Icons.chevron_right, size: 20, color: Colors.white38),
        ]),
      ),
    );
  }
}
