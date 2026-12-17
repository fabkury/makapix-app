import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../models/club_error.dart';
import '../models/post_stats.dart';
import '../state/stats_providers.dart';
import 'artwork_detail_page.dart';
import 'widgets/common.dart';
import 'widgets/stats_widgets.dart';

/// The statistics of one artwork (`GET /post/{id}/stats`): the same cards as the Artist
/// Dashboard, for this artwork alone. Opened from the dashboard's lists and from the owner's
/// ⋮ menu on the artwork page (the server also allows moderators).
class PostStatsPage extends ConsumerStatefulWidget {
  final StatsArtwork artwork;

  /// Opened from the artwork's own page: its header then goes back there instead of opening
  /// that page a second time.
  final bool fromArtwork;
  const PostStatsPage({super.key, required this.artwork, this.fromArtwork = false});

  @override
  ConsumerState<PostStatsPage> createState() => _PostStatsPageState();
}

class _PostStatsPageState extends ConsumerState<PostStatsPage> {
  bool _membersOnly = false;
  StatMetric _metric = StatMetric.views;
  bool _refreshing = false;

  Future<void> _refresh() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _refreshing = true);
    final error = await ref.read(postStatsProvider(widget.artwork.id).notifier).refresh();
    if (!mounted) return;
    setState(() => _refreshing = false);
    if (error != null) {
      messenger.showSnackBar(
          SnackBar(content: ClubMessageText(clubErrorText(error, l10n.statsLoadError))));
    }
  }

  void _openArtwork() {
    if (widget.fromArtwork) {
      Navigator.pop(context);
    } else {
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => ArtworkDetailPage(sqid: widget.artwork.sqid)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = postStatsProvider(widget.artwork.id);
    final async = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statsTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: l10n.statsRecompute,
            onPressed: async.hasValue && !_refreshing ? _refresh : null,
          ),
          StatsAudienceButton(
              membersOnly: _membersOnly, onChanged: (v) => setState(() => _membersOnly = v)),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ClubErrorRetry(
          message: clubErrorText(e, l10n.statsLoadError),
          onRetry: ref.read(provider.notifier).load,
        ),
        data: (s) => RefreshIndicator(onRefresh: _refresh, child: _cards(s)),
      ),
    );
  }

  Widget _cards(PostStats s) {
    final l10n = context.l10n;
    final m = _membersOnly;
    return StatsCardList(cards: [
      _header(),
      if (m) StatsAudienceChip(onClear: () => setState(() => _membersOnly = false)),
      StatsTrend(
        views: s.views(m),
        impressions: s.impressions(m),
        daily: s.daily(m),
        metric: _metric,
        onMetric: (v) => setState(() => _metric = v),
      ),
      StatsCard(
        title: l10n.statsAllTime,
        child: StatsFigures([
          // The all-time views and impressions count everyone: left out when only members count.
          if (!m) (l10n.statViews, widget.artwork.viewCount),
          if (!m) (l10n.statImpressions, widget.artwork.impressionCount),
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
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(children: [
          if (s.firstViewAt != null) _footerLine(l10n.statsFirstView, timeAgo(s.firstViewAt)),
          if (s.lastViewAt != null) _footerLine(l10n.statsLastView, timeAgo(s.lastViewAt)),
          if (s.computedAt != null) _footerLine(l10n.statsComputed, timeAgo(s.computedAt)),
        ]),
      ),
    ]);
  }

  Widget _header() {
    final a = widget.artwork;
    final l10n = context.l10n;
    return Tooltip(
      message: l10n.statsOpenArtwork,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('stats-artwork'),
          borderRadius: BorderRadius.circular(12),
          onTap: _openArtwork,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(children: [
              StatsThumb(a, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.title.isEmpty ? l10n.untitled : a.title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(timeAgo(a.createdAt),
                      style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: Colors.white38),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _footerLine(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: [
          Expanded(
              child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.white60))),
          Text(value, style: const TextStyle(fontSize: 12, color: Colors.white60)),
        ]),
      );
}
