import 'dart:async';

import 'package:flutter/material.dart' hide Page;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../../models/page.dart';
import '../../models/post.dart';
import '../../state/live_hints.dart';
import '../../state/paged.dart';

/// The small control that says a list has something new: it sits over the top of the list and
/// reloads it only when the reader uses it. A list never changes under a reader by itself
/// (messages/0018-live-updates-push/).
class NewsPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const NewsPill({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primary,
      elevation: 3,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.arrow_upward, size: 16, color: cs.onPrimary),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: cs.onPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

/// [child] with a [NewsPill] over its top while [show] is true.
class NewsPillOverlay extends StatelessWidget {
  final bool show;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  const NewsPillOverlay(
      {super.key,
      required this.show,
      required this.label,
      required this.onTap,
      required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      child,
      if (show)
        Positioned(
          top: 8,
          left: 0,
          right: 0,
          child: Center(child: NewsPill(label: label, onTap: onTap)),
        ),
    ]);
  }
}

/// How a first page fetched now is compared with the one on screen.
enum FeedNewsRule {
  /// A date-ordered feed: something new is on top (published, approved, or bumped).
  newestFirst,

  /// Recommended: the page holds an artwork the loaded list does not.
  anyNewItem,
}

/// True when [fresh], a first page fetched now, shows that the loaded [shown] list is behind.
bool feedHasNews(List<Post> fresh, List<Post> shown, FeedNewsRule rule) {
  if (fresh.isEmpty) return shown.isNotEmpty;
  if (shown.isEmpty) return true;
  switch (rule) {
    case FeedNewsRule.newestFirst:
      return fresh.first.id != shown.first.id;
    case FeedNewsRule.anyNewItem:
      final have = {for (final p in shown) p.id};
      return fresh.any((p) => !have.contains(p.id));
  }
}

/// Wraps a feed and shows "New artworks" over it when the server hinted that the feed may
/// have changed and a look at its first page confirms it.
///
/// A `feed.recent` hint does not say which feeds the artwork lands in: not which hashtags it
/// has, not whether the viewer follows its author, not whether it passes the feed's filters.
/// So a hint only triggers one quiet fetch of the feed's first page ([probe]), a random 0–2 s
/// later; the control appears only when that page differs from the one on screen.
class LiveFeedNews extends ConsumerStatefulWidget {
  /// The feed's identity, as in `feedFiltersProvider`: `recent`, `tag:<tag>`, `owner:<key>`…
  final String feedKey;
  final PagedState<Post> state;

  /// Fetches the feed's first page, with the filters the feed has now.
  final Future<Page<Post>> Function() probe;

  /// Whether a server hint is about this feed. A resync always is.
  final bool Function(LiveHint hint) concerns;
  final FeedNewsRule rule;

  /// Reloads the feed (the reader used the control).
  final Future<void> Function() onShow;

  /// Builds the feed around the scroll controller the control uses to go back to the top;
  /// null when [nested], where the feed scrolls with the page's primary controller.
  final Widget Function(ScrollController? controller) builder;
  final bool nested;

  const LiveFeedNews({
    super.key,
    required this.feedKey,
    required this.state,
    required this.probe,
    required this.concerns,
    required this.onShow,
    required this.builder,
    this.rule = FeedNewsRule.newestFirst,
    this.nested = false,
  });

  @override
  ConsumerState<LiveFeedNews> createState() => _LiveFeedNewsState();
}

class _LiveFeedNewsState extends ConsumerState<LiveFeedNews> {
  late final LiveHintBus _bus;
  late final HintDebouncer _debounce;
  StreamSubscription<LiveHint>? _sub;
  ScrollController? _sc;
  bool _news = false;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _bus = ref.read(liveHintBusProvider);
    _debounce = HintDebouncer(ref.read(liveHintJitterProvider));
    if (!widget.nested) _sc = ScrollController();
    _sub = _bus.stream.listen((h) {
      if (h.isResync || widget.concerns(h)) _schedule();
    });
    // Back on screen: a hint may have come while this feed was not shown.
    final checked = _bus.checkedAt(widget.feedKey);
    final mark = widget.rule == FeedNewsRule.anyNewItem ? _bus.promotedAt : _bus.recentAt;
    if (checked == null) {
      _bus.markChecked(widget.feedKey);
    } else if (mark != null && mark.isAfter(checked)) {
      _schedule();
    }
  }

  @override
  void didUpdateWidget(LiveFeedNews old) {
    super.didUpdateWidget(old);
    // Any reload (pull to refresh, new filters, the control itself) shows the newest page.
    if (widget.state.generation != old.state.generation) {
      _bus.markChecked(widget.feedKey);
      _news = false;
    }
  }

  void _schedule() => _debounce.run('probe', _probe);

  Future<void> _probe() async {
    if (!mounted || _probing || _news) return;
    final before = widget.state;
    // A load under way will bring the newest page by itself.
    if (!before.initialized || before.loading) return;
    _probing = true;
    try {
      final page = await widget.probe();
      if (!mounted || widget.state.generation != before.generation) return;
      _bus.markChecked(widget.feedKey);
      if (feedHasNews(page.items, widget.state.items, widget.rule)) {
        setState(() => _news = true);
      }
    } catch (_) {
      // Best effort, like the hint itself: the next hint or a pull to refresh catches up.
    } finally {
      _probing = false;
    }
  }

  Future<void> _show() async {
    setState(() => _news = false);
    final sc = _sc ?? PrimaryScrollController.maybeOf(context);
    await widget.onShow();
    if (!mounted || sc == null || !sc.hasClients) return;
    sc.jumpTo(0);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _debounce.dispose();
    _sc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NewsPillOverlay(
      show: _news,
      label: context.l10n.feedNewArtworks,
      onTap: _show,
      child: widget.builder(_sc),
    );
  }
}
