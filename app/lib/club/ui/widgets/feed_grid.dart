import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../../models/post.dart';
import '../../state/auth_controller.dart';
import '../../state/paged.dart';
import '../../state/post_providers.dart';
import '../club_account_page.dart';
import '../comments_page.dart';
import 'common.dart';
import 'super_post_grid_layout.dart';

/// Reusable infinite-scroll square grid of posts.
///
/// [nested] mounts the grid as the inner scrollable of a `NestedScrollView`
/// (the profile tabs): the grid uses the inner `PrimaryScrollController`
/// instead of its own, load-more triggers off scroll notifications, and the
/// internal `RefreshIndicator` is skipped — the host page owns refresh
/// (so `onRefresh` goes unused there; pass a no-op).
class FeedGrid extends StatefulWidget {
  final PagedState<Post> state;
  final Future<void> Function() onLoadMore;
  final Future<void> Function() onRefresh;
  final void Function(Post) onTap;
  final String? emptyMessage;

  /// Custom empty-state widget (e.g. a call-to-action); falls back to a plain
  /// `ClubEmpty` with [emptyMessage].
  final Widget? empty;
  final bool nested;

  /// Post id displayed as a 2×2 "super post" tile (home feeds only); null —
  /// or an id absent from [state] — keeps the grid uniform.
  final int? superPostId;

  /// The grid's scroll controller when the host needs one (to go back to the top); the grid
  /// makes its own otherwise. Unused when [nested]. The host disposes it.
  final ScrollController? controller;
  const FeedGrid({
    super.key,
    required this.state,
    required this.onLoadMore,
    required this.onRefresh,
    required this.onTap,
    this.emptyMessage,
    this.empty,
    this.nested = false,
    this.superPostId,
    this.controller,
  });

  @override
  State<FeedGrid> createState() => _FeedGridState();
}

class _FeedGridState extends State<FeedGrid> {
  ScrollController? _sc;

  @override
  void initState() {
    super.initState();
    if (!widget.nested) {
      final sc = widget.controller ?? ScrollController();
      sc.addListener(_nearEnd);
      _sc = sc;
    }
  }

  void _nearEnd() {
    final sc = _sc;
    if (sc == null || !sc.hasClients) return;
    if (sc.position.pixels > sc.position.maxScrollExtent - 600) widget.onLoadMore();
  }

  @override
  void dispose() {
    if (widget.controller == null) {
      _sc?.dispose();
    } else {
      _sc?.removeListener(_nearEnd);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    if (!s.initialized && s.loading) return const Center(child: CircularProgressIndicator());
    if (s.error != null && s.items.isEmpty) {
      return ClubErrorRetry(message: s.error!, onRetry: widget.onRefresh);
    }
    if (s.items.isEmpty) {
      final empty = ListView(
          primary: widget.nested ? true : null,
          children: [
            SizedBox(
                height: 240,
                child: widget.empty ??
                    ClubEmpty(message: widget.emptyMessage ?? context.l10n.feedEmpty))
          ]);
      if (widget.nested) return empty;
      return RefreshIndicator(onRefresh: widget.onRefresh, child: empty);
    }
    return LayoutBuilder(builder: (context, constraints) {
      final cols = (constraints.maxWidth / 132).floor().clamp(2, 8);
      // Tile width the delegate will produce: layout width minus the grid's own
      // padding (4+4) and the inter-column spacing, split across columns. The cell
      // is that width plus the info bar, so the artwork area is an exact square.
      final tileW = (constraints.maxWidth - 8 - 4 * (cols - 1)) / cols;
      // Resolve the super post to its list index; a stale/absent id degrades to
      // the plain uniform grid.
      int? superIndex;
      if (widget.superPostId != null) {
        final ix = s.items.indexWhere((p) => p.id == widget.superPostId);
        if (ix >= 0) superIndex = ix;
      }
      final grid = GridView.builder(
        controller: _sc,
        primary: widget.nested ? true : null,
        padding: const EdgeInsets.all(4),
        gridDelegate: superIndex == null
            ? SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                mainAxisExtent: tileW + _PostTile.infoBarHeight)
            : SuperPostGridDelegate(
                crossAxisCount: cols,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                infoBarExtent: _PostTile.infoBarHeight,
                superIndex: superIndex),
        itemCount: s.items.length + (s.atEnd ? 0 : 1),
        // Match tiles to posts by identity, not by grid slot: when a refresh
        // inserts new posts at the front, shifted tiles carry their decoded
        // artwork with them and the new posts get fresh tiles (loading spinner)
        // instead of inheriting the previous occupant's frames.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<int>) return null;
          final ix = s.items.indexWhere((p) => p.id == key.value);
          return ix >= 0 ? ix : null;
        },
        itemBuilder: (ctx, i) {
          if (i >= s.items.length) {
            return const Center(
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2))));
          }
          return _PostTile(
              key: ValueKey<int>(s.items[i].id),
              post: s.items[i],
              superSize: i == superIndex,
              onTap: () => widget.onTap(s.items[i]));
        },
      );
      if (widget.nested) {
        // Wraps ONLY the grid, so notifications from the outer NestedScrollView /
        // TabBarView never pass through here (they bubble from ancestors).
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0 &&
                n.metrics.axis == Axis.vertical &&
                n.metrics.pixels > n.metrics.maxScrollExtent - 600) {
              widget.onLoadMore();
            }
            return false;
          },
          child: grid,
        );
      }
      return RefreshIndicator(onRefresh: widget.onRefresh, child: grid);
    });
  }
}

class _PostTile extends ConsumerWidget {
  /// Fixed height of the likes/comments bar below the artwork. The grid's
  /// mainAxisExtent adds this to the tile width, keeping the artwork square.
  static const double infoBarHeight = 24;

  final Post post;
  final VoidCallback onTap;

  /// True for the 2×2 super tile: its cell is exactly [infoBarHeight] taller
  /// below the square artwork, which becomes a title/author line above the
  /// regular likes/comments bar.
  final bool superSize;
  const _PostTile({super.key, required this.post, required this.onTap, this.superSize = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Animated and static artworks are displayed alike (no GIF badge).
    final like = ref.watch(gridLikesProvider.select((m) => m[post.id])) ??
        GridLikeState(post.userHasLiked, post.reactionCount);
    final likeColor = like.liked ? const Color(0xFF4DA3FF) : Colors.white60;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The cell is sized tileWidth + infoBarHeight, so this square holds the
            // artwork, letterboxed/pillarboxed over the backdrop when non-square.
            Expanded(
              child: ColoredBox(
                color: kArtworkBackdrop,
                child: Stack(fit: StackFit.expand, children: [
                  PixelArtImage(
                      url: post.artUrl,
                      frameCount: post.frameCount,
                      width: post.width,
                      height: post.height),
                ]),
              ),
            ),
            if (superSize)
              Container(
                height: infoBarHeight,
                color: const Color(0xFF2A2D31),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.centerLeft,
                // Not clipped: the bar is tight around its line, and a clip there cuts
                // legitimate Thai and Vietnamese marks. Stacked marks are capped at 4 when
                // they arrive (capMarksDeep), which keeps them off the controls around it
                // (messages/0022-international-text/0002 §2).
                child: Text.rich(
                  TextSpan(children: [
                    if (post.title.isNotEmpty)
                      TextSpan(
                          text: '${post.title}  ',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    TextSpan(
                        text: '@${post.owner.handle}',
                        style: const TextStyle(color: Colors.white54)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            // Solid info bar directly below the artwork: likes (left, tappable) · comments (right).
            Container(
              height: infoBarHeight,
              color: const Color(0xFF2A2D31),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggleLike(context, ref),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(like.liked ? Icons.thumb_up : Icons.thumb_up_outlined, size: 14, color: likeColor),
                    const SizedBox(width: 4),
                    Text('${like.count}', style: TextStyle(fontSize: 11, color: likeColor)),
                  ]),
                ),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => CommentsPage(post: post))),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.mode_comment_outlined, size: 13, color: Colors.white60),
                    const SizedBox(width: 4),
                    Text('${post.commentCount}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                  ]),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleLike(BuildContext context, WidgetRef ref) async {
    if (!ref.read(authControllerProvider).isSignedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const ClubAccountPage()));
      return;
    }
    final err = await ref.read(gridLikesProvider.notifier).toggle(post);
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(err)));
    }
  }
}
