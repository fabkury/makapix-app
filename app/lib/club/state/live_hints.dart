// Live hints: the server says WHAT changed, never the new data, and the app refetches through
// the endpoints it already uses (messages/0018-live-updates-push/). They ride the notification
// stream (`?hints=1`, state/notifications_sse.dart) and fan out from here to whatever is on
// screen: an open artwork page, a feed, Pulse.
import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One `hint` event, or the app's own [resync] after the stream came back from a gap.
class LiveHint {
  /// `post.reactions` · `post.comments` · `post` · `feed.recent` · `feed.promoted` · `pulse` ·
  /// `live.impressions`.
  /// Topics this build does not know are passed on and match nothing.
  final String topic;

  /// The artwork's sqid, on the `post*` topics and `feed.recent`.
  final String? post;

  /// The author's member sqid, on `feed.recent`.
  final String? author;

  const LiveHint(this.topic, {this.post, this.author});

  static const String postReactions = 'post.reactions';
  static const String postComments = 'post.comments';
  static const String postChanged = 'post';
  static const String feedRecent = 'feed.recent';
  static const String feedPromoted = 'feed.promoted';
  static const String pulse = 'pulse';

  /// At least one new showing on a player exists (messages/0021-live-impressions/0001).
  static const String liveImpressions = 'live.impressions';

  /// Not a server topic: hints are not replayed, so after an unexpected gap in the stream
  /// everything on screen checks itself once.
  static const String resyncTopic = '*';
  static const LiveHint resync = LiveHint(resyncTopic);

  bool get isResync => topic == resyncTopic;

  /// Null when the event carries no topic. Unknown fields are ignored.
  static LiveHint? fromJson(Map<String, dynamic> j) {
    final topic = j['topic'];
    if (topic is! String || topic.isEmpty || topic == resyncTopic) return null;
    final post = j['post'];
    final author = j['author'];
    return LiveHint(topic,
        post: post is String && post.isNotEmpty ? post : null,
        author: author is String && author.isNotEmpty ? author : null);
  }

  @override
  String toString() => 'LiveHint($topic, post: $post, author: $author)';
}

/// Where hints are handed from the stream to the pages. Also remembers when the feed topics
/// last fired, for a page that was not on screen at the time and checks when it comes back.
class LiveHintBus {
  final _controller = StreamController<LiveHint>.broadcast();
  final DateTime Function() _now;

  LiveHintBus({DateTime Function()? now}) : _now = now ?? DateTime.now;

  Stream<LiveHint> get stream => _controller.stream;

  DateTime? _recentAt;
  DateTime? _promotedAt;
  DateTime? _pulseAt;
  final Map<String, DateTime> _checkedAt = {};

  /// When a date-ordered feed last may have changed (`feed.recent`, or a resync).
  DateTime? get recentAt => _recentAt;

  /// When Recommended last may have changed (`feed.promoted`, or a resync).
  DateTime? get promotedAt => _promotedAt;

  /// When Pulse last may have had new activity (`pulse`, or a resync).
  DateTime? get pulseAt => _pulseAt;

  void add(LiveHint hint) {
    if (_controller.isClosed) return;
    final now = _now();
    if (hint.isResync || hint.topic == LiveHint.feedRecent) _recentAt = now;
    if (hint.isResync || hint.topic == LiveHint.feedPromoted) _promotedAt = now;
    if (hint.isResync || hint.topic == LiveHint.pulse) _pulseAt = now;
    _controller.add(hint);
  }

  /// When the feed [key] was last loaded or compared with the server.
  DateTime? checkedAt(String key) => _checkedAt[key];

  void markChecked(String key) => _checkedAt[key] = _now();

  void dispose() => _controller.close();
}

/// One bus for the session. It holds no member data, only "something changed" marks, so an
/// account switch needs no reset: the pages that listen are rebuilt by their own providers.
final liveHintBusProvider = Provider<LiveHintBus>((ref) {
  final bus = LiveHintBus();
  ref.onDispose(bus.dispose);
  return bus;
});

/// How long to wait before a refetch that a hint caused. Every open app gets the same hint at
/// the same instant and the server is small, so each waits a random time up to two seconds.
/// Tests override it with zero.
final liveHintJitterProvider = Provider<Duration Function()>((ref) {
  final rng = Random();
  return () => Duration(milliseconds: rng.nextInt(2000));
});

/// Runs one delayed refetch per key at a time: a second hint for the same thing while the first
/// is still waiting adds nothing, because the refetch that is coming will see both changes.
class HintDebouncer {
  final Duration Function() jitter;
  final Map<String, Timer> _pending = {};

  HintDebouncer(this.jitter);

  void run(String key, void Function() action) {
    if (_pending.containsKey(key)) return;
    _pending[key] = Timer(jitter(), () {
      _pending.remove(key);
      action();
    });
  }

  void dispose() {
    for (final t in _pending.values) {
      t.cancel();
    }
    _pending.clear();
  }
}
