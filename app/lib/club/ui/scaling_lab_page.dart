// l10n-ignore-file: developer-only comparison screen, built in only with
// --dart-define=SCALING_LAB=true; it never reaches a store build.
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cache/artwork_cache.dart';
import '../models/post.dart';
import '../state/feed_providers.dart';
import 'widgets/common.dart';

/// Whether this build carries the scaling lab (`./build.ps1 -ScalingLab`, or
/// `--dart-define=SCALING_LAB=true`). Off in every store build.
const bool kScalingLab = bool.fromEnvironment('SCALING_LAB');

/// The scaling lab: real artworks from the Recent feed, each drawn twice in the same box,
/// once with nearest neighbor and once with a smooth filter, to judge by eye how
/// downscaled pixel art should be drawn. A decision aid, not a feature: it is where the
/// Club's rule (`pixelArtFilterFor`: bilinear below 0.95x) was chosen and can be re-checked.
class ScalingLabPage extends ConsumerStatefulWidget {
  const ScalingLabPage({super.key});

  @override
  ConsumerState<ScalingLabPage> createState() => _ScalingLabPageState();
}

class _ScalingLabPageState extends ConsumerState<ScalingLabPage> {
  /// Box sizes in logical pixels: the app's small thumbnails, then larger steps. The feed
  /// tile's own size is added per layout (it depends on the window width).
  static const _sizes = <double>[32, 40, 64, 96];

  /// Stop pulling feed pages past this many posts, however few of them qualify.
  static const _maxLoaded = 600;

  /// Keep pulling pages until this many pairs show (or the feed ends).
  static const _wantShown = 12;

  double? _box; // null = the feed tile's size
  FilterQuality _smooth = FilterQuality.low; // what the Club ships (pixelArtFilterFor)
  bool _onlyDownscaled = true;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(feedProvider(FeedKind.recent).notifier).loadInitial());
  }

  /// The feed grid's tile width for a layout [width] (the same arithmetic as `FeedGrid`).
  static double _tileWidth(double width) {
    final cols = (width / 132).floor().clamp(2, 8);
    return (width - 8 - 4 * (cols - 1)) / cols;
  }

  /// Device pixels per image pixel for [p] fitted (contain) into a square of [box] logical
  /// pixels; null when the post carries no size.
  static double? _scale(Post p, double box, double dpr) {
    if (p.width <= 0 || p.height <= 0) return null;
    return math.min(box * dpr / p.width, box * dpr / p.height);
  }

  void _maybeLoadMore(PagedStateView s, int shown) {
    if (s.loading || s.atEnd || s.error != null) return;
    if (shown >= _wantShown || s.loaded >= _maxLoaded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(feedProvider(FeedKind.recent).notifier).loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final feed = ref.watch(feedProvider(FeedKind.recent));
    return Scaffold(
      appBar: AppBar(title: const Text('Scaling lab')),
      body: LayoutBuilder(builder: (context, constraints) {
        final tile = _tileWidth(constraints.maxWidth);
        final box = _box ?? tile;
        final posts = [
          for (final p in feed.items)
            if (p.kind == 'artwork' && p.artUrl.isNotEmpty)
              if (!_onlyDownscaled || ((_scale(p, box, dpr) ?? 1) < 1)) p,
        ];
        _maybeLoadMore(
            PagedStateView(feed.loading, feed.atEnd, feed.error, feed.items.length),
            posts.length);
        return Column(children: [
          _controls(tile, box, dpr, posts.length, feed.items.length),
          const Divider(height: 1),
          Expanded(child: _grid(posts, box, dpr, feed.loading, feed.atEnd, feed.error)),
        ]);
      }),
    );
  }

  Widget _controls(double tile, double box, double dpr, int shown, int loaded) {
    const dim = TextStyle(color: Colors.white54, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final s in _sizes)
            ChoiceChip(
              label: Text('${s.round()}'),
              selected: _box == s,
              onSelected: (_) => setState(() => _box = s),
            ),
          ChoiceChip(
            label: Text('Feed tile (${tile.round()})'),
            selected: _box == null,
            onSelected: (_) => setState(() => _box = null),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SegmentedButton<FilterQuality>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: FilterQuality.low, label: Text('Low')),
              ButtonSegment(value: FilterQuality.medium, label: Text('Medium')),
              ButtonSegment(value: FilterQuality.high, label: Text('High')),
            ],
            selected: {_smooth},
            onSelectionChanged: (v) => setState(() => _smooth = v.first),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Switch(
              value: _onlyDownscaled,
              onChanged: (v) => setState(() => _onlyDownscaled = v),
            ),
            const Text('Only downscaled'),
          ]),
        ]),
        const SizedBox(height: 4),
        Text(
          'Box ${box.round()} dp = ${(box * dpr).round()} px (pixel ratio '
          '${dpr.toStringAsFixed(2)}) · showing $shown of $loaded loaded',
          style: dim,
        ),
      ]),
    );
  }

  Widget _grid(List<Post> posts, double box, double dpr, bool loading, bool atEnd, String? error) {
    if (posts.isEmpty) {
      final String message;
      if (error != null) {
        message = error;
      } else if (loading || !atEnd) {
        message = 'Loading artworks…';
      } else {
        message = 'No loaded artwork is downscaled at this size.';
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 600) {
          ref.read(feedProvider(FeedKind.recent).notifier).loadMore();
        }
        return false;
      },
      child: GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: math.max(2 * box + 24, 150),
          mainAxisExtent: box + _PairCard.chrome,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: posts.length,
        itemBuilder: (context, i) => _PairCard(
          key: ValueKey(posts[i].id),
          post: posts[i],
          box: box,
          scale: _scale(posts[i], box, dpr),
          smooth: _smooth,
        ),
      ),
    );
  }
}

/// The few fields of a `PagedState` the load-more decision reads.
class PagedStateView {
  final bool loading;
  final bool atEnd;
  final String? error;
  final int loaded;
  const PagedStateView(this.loading, this.atEnd, this.error, this.loaded);
}

/// One artwork drawn twice in boxes of [box] logical pixels: nearest neighbor on the left,
/// [smooth] on the right. Both draw from one image stream, so an animated artwork stays in
/// step with itself.
class _PairCard extends StatelessWidget {
  /// Card height beyond the box: the filter labels above and the two caption lines below.
  static const double chrome = 52;

  final Post post;
  final double box;
  final double? scale;
  final FilterQuality smooth;

  const _PairCard({
    super.key,
    required this.post,
    required this.box,
    required this.scale,
    required this.smooth,
  });

  @override
  Widget build(BuildContext context) {
    final image = CachedNetworkImageProvider(post.artUrl, cacheManager: artImageCache);
    const label = TextStyle(color: Colors.white54, fontSize: 10, height: 1.2);
    final s = scale;
    final frames = post.frameCount > 1 ? ' · ${post.frameCount} frames' : '';
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _side('NN', image, FilterQuality.none, label),
        const SizedBox(width: 8),
        _side(smooth.name, image, smooth, label),
      ]),
      const SizedBox(height: 4),
      Text(post.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: label.copyWith(color: Colors.white70)),
      Text(
        '${post.width}×${post.height} · ${s == null ? '?' : '${s.toStringAsFixed(2)}×'}$frames',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: label,
      ),
    ]);
  }

  Widget _side(String name, ImageProvider image, FilterQuality quality, TextStyle label) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(name, style: label),
      const SizedBox(height: 2),
      SizedBox(
        width: box,
        height: box,
        child: ColoredBox(
          color: kArtworkBackdrop,
          child: Image(
            image: image,
            fit: BoxFit.contain,
            filterQuality: quality,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) =>
                const Center(child: Icon(Icons.broken_image, color: Colors.white24, size: 16)),
          ),
        ),
      ),
    ]);
  }
}
