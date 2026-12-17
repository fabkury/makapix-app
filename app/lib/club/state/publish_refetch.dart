// After a publish or a replace succeeds, the lists that can show the result refetch on their
// own, so the member sees their own post without pulling to refresh.
//
// Only lists that are already loaded are asked again: one that was never opened fetches fresh
// when it is first read, and asking here would fetch it twice. The home feeds and Pulse use
// `refresh()`, which keeps their items on screen while the new page loads.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/post.dart';
import 'auth_controller.dart' show authControllerProvider;
import 'feed_providers.dart';
import 'pmd_providers.dart';
import 'post_providers.dart';
import 'profile_providers.dart';
import 'pulse_providers.dart';
import 'stats_providers.dart';

/// How long after a publish Pulse is asked a second time. The server may answer `GET /pulse`
/// from data up to 60 seconds old (messages/0008-pulse, 0002), so the refetch right after the
/// upload can come back without the new card; this one, past that window, cannot.
const Duration kPulseFollowUpAfter = Duration(seconds: 65);

class PublishRefetch {
  PublishRefetch(this._ref);

  final Ref _ref;
  Timer? _followUp;

  /// A new post went up. It can appear in Recent, Pulse, the member's own gallery, and hashtag
  /// feeds; Recommended and Following cannot contain it and keep their place. A post the
  /// member hid is listed nowhere but their own gallery.
  void afterPublish(Post post) {
    if (!post.hiddenByUser) {
      _refreshFeed(FeedKind.recent);
      _ref.invalidate(hashtagFeedProvider);
      _refreshPulse(post);
    }
    _refreshOwn();
  }

  /// An existing post got new artwork. It can sit in any list, so every loaded one refetches.
  void afterReplace(Post post) {
    for (final kind in FeedKind.values) {
      _refreshFeed(kind);
    }
    _ref.invalidate(hashtagFeedProvider);
    _ref.invalidate(reactedFeedProvider);
    final detail = postDetailProvider(post.sqid);
    if (_ref.exists(detail)) _ref.invalidate(detail);
    _refreshPulse(post);
    _refreshOwn();
  }

  void _refreshFeed(FeedKind kind) {
    final feed = feedProvider(kind);
    if (_ref.exists(feed)) _ref.read(feed.notifier).refresh();
  }

  /// The member's own gallery and their post management list.
  void _refreshOwn() {
    if (_ref.exists(pmdListProvider)) _ref.invalidate(pmdListProvider);
    if (_ref.exists(dashboardArtworksProvider)) _ref.invalidate(dashboardArtworksProvider);
    final userKey = _ref.read(authControllerProvider).me?.user.userKey ?? '';
    if (userKey.isEmpty) return;
    final gallery = ownerFeedProvider(userKey);
    if (_ref.exists(gallery)) _ref.read(gallery.notifier).refresh();
  }

  void _refreshPulse(Post post) {
    _followUp?.cancel();
    _followUp = null;
    if (!_ref.exists(pulseProvider)) return;
    _ref.read(pulseProvider.notifier).refresh();
    _followUp = Timer(kPulseFollowUpAfter, () => _pulseFollowUp(post));
  }

  /// The second, late ask. Skipped when it would cost more than it gives: the card is already
  /// there, a load is under way, or the member has paged deeper into the timeline (a refetch
  /// would collapse the list under them; coming back to Pulse later refetches it anyway).
  void _pulseFollowUp(Post post) {
    _followUp = null;
    if (!_ref.exists(pulseProvider)) return;
    final s = _ref.read(pulseProvider);
    if (s.loading || s.items.length > s.firstPageCount) return;
    // Same artwork URL too: after a replace the old card is there, with the old artwork.
    if (s.items.any((c) => c.posts.any((p) => p.id == post.id && p.artUrl == post.artUrl))) return;
    _ref.read(pulseProvider.notifier).refresh();
  }

  void dispose() => _followUp?.cancel();
}

final publishRefetchProvider = Provider<PublishRefetch>((ref) {
  final r = PublishRefetch(ref);
  ref.onDispose(r.dispose);
  return r;
});
