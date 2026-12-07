import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/l10n/rich.dart';
import 'package:makapix_club/ui/layout.dart';

import '../config/club_config.dart';
import '../models/badge_text.dart';
import '../models/post.dart';
import '../models/pulse_card.dart';
import '../state/live_hints.dart';
import '../state/paged.dart';
import '../state/pulse_providers.dart';
import 'artwork_detail_page.dart';
import 'profile_page.dart';
import 'widgets/common.dart';
import 'widgets/live_news.dart';
import 'widgets/pixel_scaled_image.dart';

/// The icon of the Pulse page, in the top bar and wherever the page is named.
const IconData kPulseIcon = Icons.local_fire_department;
const IconData kPulseIconOutlined = Icons.local_fire_department_outlined;

/// The Pulse page of the Club home: a timeline of what members do, one card per member, kind
/// of activity, and burst (messages/0008-pulse/). Filter chips on top narrow it by kind; pull
/// to refresh, and coming back to it after a minute refetches quietly.
class PulseView extends ConsumerStatefulWidget {
  const PulseView({super.key});
  @override
  ConsumerState<PulseView> createState() => _PulseViewState();
}

class _PulseViewState extends ConsumerState<PulseView> {
  final _sc = ScrollController();

  // Live: a `pulse` hint says there may be new activity. It is sent for anything any member
  // does, also what this reader cannot see (a blocked member, a kind the filter leaves out),
  // and a resync says only that hints may have been missed. So neither shows anything by
  // itself: it triggers one quiet look at the first page, and "New activity" appears only when
  // that page differs from the one on screen. The timeline never changes under the reader; it
  // reloads when the control is used (messages/0018-live-updates-push/).
  late final LiveHintBus _bus;
  StreamSubscription<LiveHint>? _hints;
  Timer? _look;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 600) {
        ref.read(pulseProvider.notifier).loadMore();
      }
    });
    _bus = ref.read(liveHintBusProvider);
    _hints = _bus.stream.listen((h) {
      if (h.isResync) {
        // The gap a resync reports ended now: a load that just arrived covers it.
        final last = _lastLook();
        if (last != null && DateTime.now().difference(last) < kPulseResyncCovered) return;
        _schedule();
      } else if (h.topic == LiveHint.pulse) {
        _schedule();
      }
    });
    // Back on Pulse: a hint may have come while it was not on screen.
    if (_uncovered()) _schedule();
  }

  @override
  void dispose() {
    _hints?.cancel();
    _look?.cancel();
    _sc.dispose();
    super.dispose();
  }

  /// When the timeline was last loaded or compared with the server, whichever is later.
  DateTime? _lastLook() {
    final fetched = ref.read(pulseFetchedAtProvider);
    final checked = ref.read(pulseCheckedAtProvider);
    if (fetched == null || checked == null) return fetched ?? checked;
    return checked.isAfter(fetched) ? checked : fetched;
  }

  /// Whether a hint came after the last load or look.
  bool _uncovered() {
    final hinted = _bus.pulseAt;
    final last = _lastLook();
    return hinted != null && last != null && hinted.isAfter(last);
  }

  bool get _news {
    final at = ref.read(pulseNewsGenerationProvider);
    return at != null && at == ref.read(pulseProvider).generation;
  }

  /// One look per [kPulseProbeFloor] at most: hints that come sooner wait for the floor and
  /// share the look that follows it, a random moment later like every hint refetch.
  void _schedule() {
    if (_look != null || _news) return;
    final last = _lastLook();
    var wait = last == null ? Duration.zero : kPulseProbeFloor - DateTime.now().difference(last);
    if (wait.isNegative) wait = Duration.zero;
    _look = Timer(wait + ref.read(liveHintJitterProvider)(), () {
      _look = null;
      _probe();
    });
  }

  Future<void> _probe() async {
    if (!mounted || _probing || _news) return;
    final before = ref.read(pulseProvider);
    // A load under way brings the newest page by itself, and one that ended since the hint
    // already did.
    if (!before.initialized || before.loading || !_uncovered()) return;
    _probing = true;
    try {
      final page =
          await ref.read(pulseApiProvider).cards(kinds: ref.read(pulseFilterProvider).kinds);
      if (!mounted) return;
      final now = ref.read(pulseProvider);
      if (now.generation != before.generation) return;
      ref.read(pulseCheckedAtProvider.notifier).state = DateTime.now();
      if (pulseHasNews(page.items, now.items)) {
        ref.read(pulseNewsGenerationProvider.notifier).state = now.generation;
      }
    } catch (_) {
      // Best effort, like the hint itself: the next hint or a pull to refresh catches up.
    } finally {
      _probing = false;
    }
  }

  Future<void> _showNews() async {
    ref.read(pulseNewsGenerationProvider.notifier).state = null;
    await ref.read(pulseProvider.notifier).refresh();
    if (mounted && _sc.hasClients) _sc.jumpTo(0);
  }

  /// Open a page from a card; back on Pulse, refetch if what is shown has grown old.
  Future<void> _push(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) refreshPulseIfStale(ref);
  }

  void _openProfile(String sqid) => _push(ProfilePage(sqid: sqid));

  /// An artwork of a card, swipeable through that card's other artworks.
  void _openPost(Post post, List<Post> among) => _push(ArtworkDetailPage(
        sqid: post.sqid,
        feed: among.length > 1
            ? ArtworkFeedSource.fixed(among, name: context.l10n.pulseTitle, icon: kPulseIcon)
            : null,
      ));

  /// The artwork a comment is on, landing on that comment like its notification does.
  void _openComment(PulseComment comment) => _push(ArtworkDetailPage(
        sqid: comment.post.sqid,
        focusCommentId: comment.id.isEmpty ? null : comment.id,
      ));

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(pulseProvider);
    final n = ref.read(pulseProvider.notifier);
    final l10n = context.l10n;
    // Any reload (pull to refresh, a new filter, coming back after a minute) shows the newest:
    // the control belongs to the generation it was found for.
    final news = ref.watch(pulseNewsGenerationProvider) == s.generation;

    // A server from before Pulse: say so, with nothing to filter.
    if (ref.watch(pulseAvailableProvider) == false && s.items.isEmpty) {
      return _scrollable(n, [
        SizedBox(height: 280, child: ClubEmpty(message: l10n.pulseComingSoon, icon: kPulseIconOutlined)),
      ]);
    }

    final Widget? placeholder = !s.initialized && s.loading
        ? const Center(child: CircularProgressIndicator())
        : s.error != null && s.items.isEmpty
            ? ClubErrorRetry(message: s.error!, onRetry: n.refresh)
            : s.items.isEmpty
                ? ClubEmpty(message: l10n.feedEmpty, icon: kPulseIconOutlined)
                : null;
    if (placeholder != null) {
      return _scrollable(n, [const _FilterChips(), SizedBox(height: 280, child: placeholder)]);
    }

    return NewsPillOverlay(
      show: news,
      label: l10n.pulseNewActivity,
      onTap: _showNews,
      child: _timeline(s, n),
    );
  }

  Widget _timeline(PagedState<PulseCard> s, PagedNotifier<PulseCard> n) {
    return RefreshIndicator(
      onRefresh: n.refresh,
      child: ListView.builder(
        controller: _sc,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 12),
        // Chips, then the cards, then the load-more spinner while there are more pages.
        itemCount: s.items.length + 1 + (s.atEnd ? 0 : 1),
        // Cards are matched by id, not by slot: a refresh that puts new cards on top moves
        // the old ones down with their decoded artwork.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final ix = s.items.indexWhere((c) => c.id == key.value);
          return ix >= 0 ? ix + 1 : null;
        },
        itemBuilder: (ctx, i) {
          if (i == 0) return const _FilterChips();
          final ix = i - 1;
          if (ix >= s.items.length) {
            return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                    child: SizedBox(
                        height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2))));
          }
          final card = s.items[ix];
          return CenteredContent(
            key: ValueKey<String>(card.id),
            child: PulseCardTile(
                card: card,
                onProfile: _openProfile,
                onPost: _openPost,
                onComment: _openComment),
          );
        },
      ),
    );
  }

  // The non-list states still scroll, so pull-to-refresh works on them.
  Widget _scrollable(PagedNotifier<PulseCard> n, List<Widget> children) => RefreshIndicator(
        onRefresh: n.refresh,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: children),
      );
}

/// The row of filter chips above the timeline: one choice at a time, scrolls sideways.
class _FilterChips extends ConsumerWidget {
  const _FilterChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final selected = ref.watch(pulseFilterProvider);
    String label(PulseFilter f) => switch (f) {
          PulseFilter.all => l10n.pulseFilterAll,
          PulseFilter.artworks => l10n.searchTabArtworks,
          PulseFilter.reactions => l10n.statReactions,
          PulseFilter.comments => l10n.commentsTitle,
          PulseFilter.recommended => l10n.feedRecommended,
          PulseFilter.players => l10n.pulseFilterPlayers,
          PulseFilter.badges => l10n.badgesTitle,
          PulseFilter.reputation => l10n.pulseFilterReputation,
        };
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: PulseFilter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final f = PulseFilter.values[i];
          // A filter wears the chip of its kind (Artworks: of new posts); "All" wears none.
          final kind = f.kinds.isEmpty ? null : f.kinds.first;
          return Center(
            child: ChoiceChip(
              avatar: kind == null ? null : Icon(kind.icon, size: 16, color: kind.color),
              label: Text(label(f)),
              selected: f == selected,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => ref.read(pulseFilterProvider.notifier).state = f,
            ),
          );
        },
      ),
    );
  }
}

/// How a kind of card is told apart before it is read: the color and the icon of its chip.
/// The colors are the website's (messages/0008-pulse/0005 §3), so both read as one page; the
/// lightning is the Club's symbol for reactions (0006).
extension PulseKindLook on PulseKind {
  Color get color => switch (this) {
        PulseKind.posts => const Color(0xFFB44EFF),
        PulseKind.remixes => const Color(0xFF4E9FFF),
        PulseKind.promoted => const Color(0xFFF0BF68),
        PulseKind.likes => const Color(0xFFFF6EB4),
        PulseKind.comments => const Color(0xFF00D4FF),
        PulseKind.badge => const Color(0xFF57C690),
        PulseKind.reputation => const Color(0xFF7FDBDA),
        PulseKind.player => const Color(0xFFA0A0B8),
      };

  IconData get icon => switch (this) {
        PulseKind.posts => Icons.image,
        PulseKind.remixes => Icons.alt_route,
        PulseKind.promoted => Icons.star,
        PulseKind.likes => Icons.bolt,
        PulseKind.comments => Icons.chat_bubble,
        PulseKind.badge => Icons.military_tech,
        PulseKind.reputation => Icons.trending_up,
        PulseKind.player => Icons.cast,
      };
}

/// The round chip of a card's kind, worn on the corner of the member's avatar.
class PulseKindChip extends StatelessWidget {
  final PulseKind kind;
  const PulseKindChip({super.key, required this.kind});

  static const double size = 18;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: kind.color,
        shape: BoxShape.circle,
        // A ring in the card's own color parts the chip from the avatar under it.
        border: Border.all(
            color: theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow,
            width: 1.5,
            strokeAlign: BorderSide.strokeAlignOutside),
      ),
      child: Icon(kind.icon, size: 12, color: kArtworkBackdrop),
    );
  }
}

/// One card of the timeline: who, what, when, and the kind's own content under it. Each kind
/// has its chip and its own body, so a card is recognized before it is read.
class PulseCardTile extends StatelessWidget {
  final PulseCard card;
  final void Function(String sqid) onProfile;
  final void Function(Post post, List<Post> among) onPost;
  final void Function(PulseComment comment) onComment;
  const PulseCardTile(
      {super.key,
      required this.card,
      required this.onProfile,
      required this.onPost,
      required this.onComment});

  String _sentence(AppLocalizations l10n) {
    // notifActor adds the honorific where the language wants one (Japanese さん).
    final who = l10n.notifActor(card.actor.handle);
    final model = card.playerModel ?? '';
    final total = card.reputationTotal;
    final delta = compactCount(card.reputationDelta);
    return switch (card.kind) {
      PulseKind.likes => l10n.pulseLikes(card.count, who),
      PulseKind.posts => l10n.pulsePosts(card.count, who),
      PulseKind.remixes => l10n.pulseRemixes(card.count, who),
      PulseKind.comments => l10n.pulseComments(card.count, who),
      // The device's model, when it reports one (the name its owner typed is not public).
      PulseKind.player => model.isEmpty ? l10n.pulsePlayer(who) : l10n.pulsePlayerModel(who, model),
      PulseKind.badge => l10n.pulseBadges(card.count, who),
      PulseKind.reputation => total == null
          ? l10n.pulseReputationGainOnly(who, delta)
          : l10n.pulseReputationGain(who, delta, compactCount(total)),
      PulseKind.promoted => l10n.pulsePromoted(card.count, who),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final body = _body(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Who did what, when. The whole line opens the member's profile.
          InkWell(
            onTap: () => onProfile(card.actor.sqid),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Stack(clipBehavior: Clip.none, children: [
                  HandleAvatar(url: card.actor.avatarUrl, handle: card.actor.handle, radius: 16),
                  Positioned(right: -5, bottom: -5, child: PulseKindChip(kind: card.kind)),
                ]),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text.rich(TextSpan(children: boldSpans(_sentence(l10n))),
                        style: const TextStyle(fontSize: 14, height: 1.25)),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(timeAgo(card.updatedAt),
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ),
              ]),
            ),
          ),
          if (body != null) ...[const SizedBox(height: 12), body],
        ]),
      ),
    );
  }

  // Reputation and player cards are one line: their sentence says it all.
  Widget? _body(BuildContext context) {
    final big = isTabletish(context);
    const plain = BorderRadius.all(Radius.circular(4));
    return switch (card.kind) {
      // New artworks: large tiles.
      PulseKind.posts => _tileRow(context, size: big ? 144 : 104, radius: plain),
      // Remixes: large tiles, a thin outline and two rounder corners.
      PulseKind.remixes => _tileRow(
          context,
          size: big ? 144 : 104,
          radius: const BorderRadius.only(
            topLeft: Radius.circular(14),
            topRight: Radius.circular(4),
            bottomLeft: Radius.circular(4),
            bottomRight: Radius.circular(14),
          ),
          border: Border.all(color: card.kind.color, width: 1.5),
        ),
      // Recommended: mid-size tiles in a frame.
      PulseKind.promoted => _tileRow(
          context,
          size: big ? 112 : 88,
          radius: plain,
          border: Border.all(color: card.kind.color, width: 2),
        ),
      // Reactions: small tiles, each with the member's emoji on it.
      PulseKind.likes => _tileRow(context, size: 72, radius: plain),
      PulseKind.comments => _commentList(context),
      PulseKind.badge => _badgeWrap(context),
      PulseKind.player || PulseKind.reputation => null,
    };
  }

  /// "+N more", for the events a card counts but does not carry.
  Widget _more(BuildContext context) => Text(context.l10n.pulseMore(card.more),
      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant));

  // One row of square tiles that scrolls sideways; "+N more" closes it and leads to the
  // member's profile, where the rest can be found.
  Widget _tileRow(BuildContext context,
      {required double size, required BorderRadius radius, BoxBorder? border}) {
    final posts = card.posts;
    final more = card.more;
    return SizedBox(
      height: size,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: posts.length + (more > 0 ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (ctx, i) {
          if (i >= posts.length) {
            return InkWell(
              onTap: () => onProfile(card.actor.sqid),
              child: Container(
                constraints: const BoxConstraints(minWidth: 72),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                child: _more(ctx),
              ),
            );
          }
          final p = posts[i];
          final emojis = card.reactions[p.id] ?? const <String>[];
          return GestureDetector(
            onTap: () => onPost(p, posts),
            child: Container(
              width: size,
              height: size,
              // The frame is painted over the artwork's edge, inside the tile's own size.
              foregroundDecoration:
                  border == null ? null : BoxDecoration(border: border, borderRadius: radius),
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(fit: StackFit.expand, children: [
                  ColoredBox(
                    color: kArtworkBackdrop,
                    child: PixelArtImage(
                        url: p.artUrl, frameCount: p.frameCount, width: p.width, height: p.height),
                  ),
                  if (emojis.isNotEmpty)
                    Positioned(top: 2, right: 3, child: PulseEmojiStack(emojis: emojis)),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  // Up to three comments: the artwork each is on, and what was said, in a speech bubble.
  // A row opens the artwork on its comment.
  // A comment with likes wears their count as a badge on the bubble's lower border.
  Widget _commentList(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final border = card.kind.color.withValues(alpha: 0.35);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final c in card.comments)
        InkWell(
          onTap: () => onComment(c),
          child: Padding(
            // The badge hangs below the bubble: room for it, clear of the next comment.
            padding: EdgeInsets.fromLTRB(12, 4, 12, c.likeCount > 0 ? 12 : 4),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  width: 40,
                  height: 40,
                  color: kArtworkBackdrop,
                  child: PixelArtImage(
                      url: c.post.artUrl,
                      frameCount: c.post.frameCount,
                      width: c.post.width,
                      height: c.post.height),
                ),
              ),
              const SizedBox(width: 8),
              // The bubble hugs short comments; its sharp corner points at the artwork.
              Flexible(
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        border: Border.all(color: border),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(12),
                          topRight: Radius.circular(12),
                          bottomLeft: Radius.circular(2),
                          bottomRight: Radius.circular(12),
                        ),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (c.isReply) ...[
                          Icon(Icons.subdirectory_arrow_right, size: 14, color: cs.onSurfaceVariant),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(c.preview,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, height: 1.25, color: cs.onSurface)),
                        ),
                      ]),
                    ),
                  if (c.likeCount > 0)
                    Positioned(
                      right: 10,
                      bottom: -9,
                      child: _likeBadge(context, c.likeCount, border),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      if (card.more > 0)
        Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 0), child: _more(context)),
    ]);
  }

  // A heart and the count, in a pill with the bubble's own fill and border. Not a control:
  // the comment is liked on the artwork's page.
  Widget _likeBadge(BuildContext context, int count, Color border) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: context.l10n.pulseCommentLikes(count),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.favorite, size: 10, color: Colors.redAccent),
            const SizedBox(width: 3),
            Text('$count',
                style: TextStyle(fontSize: 11, height: 1.2, color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }

  // The badge art, large and centered, its name under it.
  Widget _badgeWrap(BuildContext context) {
    const double art = 64;
    const fallback = Icon(Icons.shield_outlined, size: art);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 10, children: [
          for (final b in card.badges)
            SizedBox(
              width: 112,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (b.iconUrl64.isEmpty)
                  fallback
                else
                  SizedBox(
                    width: art,
                    height: art,
                    child: CachedNetworkImage(
                        imageUrl: resolveClubUrl(b.iconUrl64),
                        imageBuilder: (_, image) =>
                            PixelScaledImage(image: image, fit: BoxFit.contain),
                        errorWidget: (_, _, _) => fallback),
                  ),
                const SizedBox(height: 6),
                Text(badgeLabel(b.badge, b.label),
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// The emoji a member has on one artwork of a reactions card: stacked from the tile's top
/// right corner down, oldest first (messages/0008-pulse/0005 §2). A dark shadow, and no
/// plate, keeps them readable on any artwork. Five fit a 72 px tile.
class PulseEmojiStack extends StatelessWidget {
  final List<String> emojis;
  const PulseEmojiStack({super.key, required this.emojis});

  static const TextStyle _style = TextStyle(
    fontSize: 12,
    height: 1.1,
    shadows: [
      Shadow(color: Colors.black, blurRadius: 3),
      Shadow(color: Colors.black, blurRadius: 1, offset: Offset(0, 1)),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [for (final e in emojis) Text(e, style: _style)],
      );
}
