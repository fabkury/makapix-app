import 'page.dart';
import 'post.dart';

/// Models of the moderator dashboard (messages/0023-mod-dashboard/): the pending queue's
/// items with what the server tells about their author, the moderator activity log
/// (`GET /admin/pulse`), and the site metrics (`GET /admin/sitewide-stats`,
/// `GET /admin/online-players`). Everything the server may not send yet is nullable.

int? _int(Object? v) => (v as num?)?.toInt();
DateTime? _time(Object? v) => v == null ? null : DateTime.tryParse(v.toString());
String? _str(Object? v) {
  final s = v?.toString();
  return s == null || s.isEmpty ? null : s;
}

/// What the server knows about a pending post's author (`author_context`, ask A). Each
/// figure is null when the server did not send it.
class AuthorContext {
  final int? postsPublic;
  final int? postsPending;
  final int? postsDeclined;
  final int? postsHiddenByMod;
  final int? openReports;
  final DateTime? bannedUntil;
  final bool? requeued;

  const AuthorContext({
    this.postsPublic,
    this.postsPending,
    this.postsDeclined,
    this.postsHiddenByMod,
    this.openReports,
    this.bannedUntil,
    this.requeued,
  });

  factory AuthorContext.fromJson(Map<String, dynamic> j) => AuthorContext(
        postsPublic: _int(j['posts_public']),
        postsPending: _int(j['posts_pending']),
        postsDeclined: _int(j['posts_declined']),
        postsHiddenByMod: _int(j['posts_hidden_by_mod']),
        openReports: _int(j['open_reports']),
        bannedUntil: _time(j['banned_until']),
        requeued: j['requeued'] is bool ? j['requeued'] as bool : null,
      );
}

/// An artwork waiting for approval, with the facts a decision rests on.
class PendingPost {
  final Post post;

  /// When the author's account was made (`owner.created_at`).
  final DateTime? authorSince;

  /// When the artwork entered the queue (`artwork_modified_at`: a replaced artwork is
  /// queued again at the time of the replacement).
  final DateTime? queuedAt;
  final String? uploadChannel;
  final String? creationMethod;
  final AuthorContext? author;

  const PendingPost({
    required this.post,
    this.authorSince,
    this.queuedAt,
    this.uploadChannel,
    this.creationMethod,
    this.author,
  });

  int get id => post.id;

  /// How long it has waited.
  DateTime? get waitingSince => queuedAt ?? post.createdAt;

  /// The artwork was replaced after the post was made. The server says so when it sends
  /// `author_context`; before that it is read from the two times.
  bool get replaced {
    final told = author?.requeued;
    if (told != null) return told;
    final q = queuedAt, c = post.createdAt;
    return q != null && c != null && q.difference(c) > const Duration(minutes: 2);
  }

  /// The author's account is younger than a week.
  bool newAccount({DateTime? now}) {
    final since = authorSince;
    if (since == null) return false;
    return (now ?? DateTime.now()).toUtc().difference(since.toUtc()) < const Duration(days: 7);
  }

  static PendingPost? fromJson(Map<String, dynamic> j) {
    final post = Post.fromJson(j);
    if (!post.isArtwork) return null;
    final owner = j['owner'];
    final prov = j['provenance'];
    final ctx = j['author_context'];
    return PendingPost(
      post: post,
      authorSince: owner is Map ? _time(owner['created_at']) : null,
      queuedAt: _time(j['artwork_modified_at']),
      uploadChannel: prov is Map ? _str(prov['upload_channel']) : null,
      creationMethod: prov is Map ? _str(prov['creation_method']) : null,
      author: ctx is Map ? AuthorContext.fromJson(ctx.cast<String, dynamic>()) : null,
    );
  }

  static Page<PendingPost> pageFromJson(Map<String, dynamic> j) {
    final out = <PendingPost>[];
    final raw = j['items'];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final p = fromJson(e.cast<String, dynamic>());
        if (p != null) out.add(p);
      }
    }
    return Page(items: out, nextCursor: j['next_cursor'] as String?);
  }
}

/// The kinds of the moderator activity log, in the order of the filter chips.
enum ModActivityType {
  post('post'),
  comment('comment'),
  reaction('post_reaction'),
  commentLike('comment_like'),
  player('player'),
  profile('profile');

  const ModActivityType(this.wire);
  final String wire;

  static ModActivityType? of(String wire) {
    for (final t in values) {
      if (t.wire == wire) return t;
    }
    return null;
  }
}

/// One event of the moderator activity log (`GET /admin/pulse`).
class ModActivityItem {
  /// The server's type as sent; [kind] is null for one this build does not know.
  final String type;
  final String id;
  final DateTime? createdAt;
  final String? actorHandle;
  final String? actorSqid;
  final String? actorAvatarUrl;
  final DateTime? actorSince;

  /// A truncated address that tells anonymous visitors apart; null for a member.
  final String? anonymousId;
  final int? postId;
  final String? postSqid;
  final String? postTitle;
  final String? postArtUrl;
  final String? uploadChannel;
  final String? creationMethod;
  final String? emoji;
  final String? commentPreview;
  final bool isReply;
  final String? playerName;
  final String? playerModel;
  final List<String> flags;
  final bool hasOriginalBody;

  const ModActivityItem({
    required this.type,
    required this.id,
    this.createdAt,
    this.actorHandle,
    this.actorSqid,
    this.actorAvatarUrl,
    this.actorSince,
    this.anonymousId,
    this.postId,
    this.postSqid,
    this.postTitle,
    this.postArtUrl,
    this.uploadChannel,
    this.creationMethod,
    this.emoji,
    this.commentPreview,
    this.isReply = false,
    this.playerName,
    this.playerModel,
    this.flags = const [],
    this.hasOriginalBody = false,
  });

  ModActivityType? get kind => ModActivityType.of(type);
  bool get isGuest => actorHandle == null;
  String get key => '$type-$id';

  factory ModActivityItem.fromJson(Map<String, dynamic> j) => ModActivityItem(
        type: (j['type'] ?? '').toString(),
        id: (j['id'] ?? '').toString(),
        createdAt: _time(j['created_at']),
        actorHandle: _str(j['actor_handle']),
        actorSqid: _str(j['actor_public_sqid']),
        actorAvatarUrl: _str(j['actor_avatar_url']),
        actorSince: _time(j['actor_created_at']),
        anonymousId: _str(j['anonymous_id']),
        postId: _int(j['post_id']),
        postSqid: _str(j['post_public_sqid']),
        postTitle: _str(j['post_title']),
        postArtUrl: _str(j['post_art_url']),
        uploadChannel: _str(j['upload_channel']),
        creationMethod: _str(j['creation_method']),
        emoji: _str(j['emoji']),
        commentPreview: _str(j['comment_preview']),
        isReply: j['is_reply'] == true,
        playerName: _str(j['player_name']),
        playerModel: _str(j['player_model']),
        flags: (j['flags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        hasOriginalBody: j['has_original_body'] == true,
      );
}

/// What the activity log is narrowed to. The member and `flaggedOnly` need the server's
/// `pulse_filters`; the page offers them only then. There is no filter by guest: the
/// server's `anonymous_id` is the tail of an address, neither unique nor stable
/// (messages/0023-mod-dashboard/0002 §4).
class ModActivityFilter {
  /// Empty = every kind.
  final Set<ModActivityType> types;
  final bool includeGuests;
  final bool flaggedOnly;
  final String? actorSqid;
  final String? actorHandle; // for the chip that names the filter

  const ModActivityFilter({
    this.types = const {},
    this.includeGuests = true,
    this.flaggedOnly = false,
    this.actorSqid,
    this.actorHandle,
  });

  bool get byActor => actorSqid != null;

  ModActivityFilter copyWith({
    Set<ModActivityType>? types,
    bool? includeGuests,
    bool? flaggedOnly,
  }) =>
      ModActivityFilter(
        types: types ?? this.types,
        includeGuests: includeGuests ?? this.includeGuests,
        flaggedOnly: flaggedOnly ?? this.flaggedOnly,
        actorSqid: actorSqid,
        actorHandle: actorHandle,
      );

  ModActivityFilter withMember(String sqid, String handle) => ModActivityFilter(
      types: types, flaggedOnly: flaggedOnly, actorSqid: sqid, actorHandle: handle);

  ModActivityFilter withoutActor() =>
      ModActivityFilter(types: types, includeGuests: includeGuests, flaggedOnly: flaggedOnly);

  String get _typesKey => (types.map((t) => t.wire).toList()..sort()).join(',');

  @override
  bool operator ==(Object other) =>
      other is ModActivityFilter &&
      other._typesKey == _typesKey &&
      other.includeGuests == includeGuests &&
      other.flaggedOnly == flaggedOnly &&
      other.actorSqid == actorSqid;

  @override
  int get hashCode => Object.hash(_typesKey, includeGuests, flaggedOnly, actorSqid);
}

/// One day of a series. [date] is the server's UTC calendar day, `YYYY-MM-DD`, shown as sent.
class DayCount {
  final String date;
  final int count;
  const DayCount(this.date, this.count);

  /// Two series of the same days added up, day by day ([b] may be shorter or empty).
  static List<DayCount> sum(List<DayCount> a, List<DayCount> b) {
    final other = {for (final d in b) d.date: d.count};
    return [for (final d in a) DayCount(d.date, d.count + (other[d.date] ?? 0))];
  }

  static List<DayCount> list(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (e is Map) DayCount((e['date'] ?? '').toString(), _int(e['count']) ?? 0),
      ];
}

/// One hour of a series; [hour] is the start of the hour.
class HourCount {
  final DateTime? hour;
  final int count;
  const HourCount(this.hour, this.count);

  static List<HourCount> list(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (e is Map) HourCount(_utc(e['hour']), _int(e['count']) ?? 0),
      ];

  // The server's hours are UTC and may come without a zone.
  static DateTime? _utc(Object? v) {
    final t = _time(v);
    if (t == null || t.isUtc) return t;
    return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute);
  }
}

Map<String, int> _counts(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (e.value is num) e.key.toString(): (e.value as num).toInt(),
    };

/// The traffic figures, for everyone or for signed-in members only.
class TrafficMetrics {
  final int pageViews;
  final int visitorDays;
  final List<DayCount> dailyViews;
  final List<DayCount> dailyVisitors;
  final List<HourCount> hourlyViews;
  final List<HourCount> hourlyVisitors;
  final Map<String, int> byPage;
  final Map<String, int> byCountry;
  final Map<String, int> byDevice;
  final Map<String, int> referrers;

  const TrafficMetrics({
    this.pageViews = 0,
    this.visitorDays = 0,
    this.dailyViews = const [],
    this.dailyVisitors = const [],
    this.hourlyViews = const [],
    this.hourlyVisitors = const [],
    this.byPage = const {},
    this.byCountry = const {},
    this.byDevice = const {},
    this.referrers = const {},
  });

  factory TrafficMetrics.fromJson(Map<String, dynamic> j, {required bool members}) {
    final s = members ? '_authenticated' : '';
    // `totals` (a server with `metric_ranges`) over the old `_14d` keys: there the visitors
    // are each day's unique visitors summed, the same way as in `previous`.
    final t = j['totals'] is Map ? j['totals'] as Map : const {};
    return TrafficMetrics(
      pageViews: _int(t['page_views$s']) ?? _int(j['total_page_views_14d$s']) ?? 0,
      visitorDays: _int(t['unique_visitors$s']) ?? _int(j['unique_visitors_14d$s']) ?? 0,
      dailyViews: DayCount.list(j['daily_views$s']),
      dailyVisitors: DayCount.list(j['daily_unique_visitors$s']),
      hourlyViews: HourCount.list(j['hourly_views$s']),
      hourlyVisitors: HourCount.list(j['hourly_unique_visitors$s']),
      byPage: _counts(j['views_by_page$s']),
      byCountry: _counts(j['views_by_country$s']),
      byDevice: _counts(j['views_by_device$s']),
      referrers: _counts(j['top_referrers$s']),
    );
  }
}

/// `GET /admin/sitewide-stats`. The server's `_14d` keys hold the totals of the window it
/// answered with ([windowDays]; 14 on a server without `metric_ranges`).
class SiteMetrics {
  final int windowDays;

  /// Fewer than [windowDays] when the server's history does not reach that far back.
  final int availableDays;
  final TrafficMetrics everyone;
  final TrafficMetrics members;
  final int signups;
  final int posts;
  final List<DayCount> dailySignups;
  final List<DayCount> dailyPosts;

  /// Null until the server sends `community`. Reactions are reactions to artworks plus
  /// likes on comments, which the server counts apart.
  final int? reactions;
  final int? comments;
  final int? activeMembers;
  final List<DayCount> dailyReactions;
  final List<DayCount> dailyComments;
  final List<DayCount> dailyActiveMembers;
  final int apiCalls;
  final int errors;
  final Map<String, int> errorsByType;
  final int playerImpressions;
  final int activePlayers;
  final List<DayCount> dailyPlayerImpressions;
  final Map<String, int> byPlayer;

  /// The totals of the period right before the window, by the server's key (`previous`,
  /// ask C). Empty on a server that does not send it; a missing key = no comparison.
  final Map<String, int> previous;
  final DateTime? computedAt;

  const SiteMetrics({
    this.windowDays = 14,
    this.availableDays = 14,
    this.everyone = const TrafficMetrics(),
    this.members = const TrafficMetrics(),
    this.signups = 0,
    this.posts = 0,
    this.dailySignups = const [],
    this.dailyPosts = const [],
    this.reactions,
    this.comments,
    this.activeMembers,
    this.dailyReactions = const [],
    this.dailyComments = const [],
    this.dailyActiveMembers = const [],
    this.apiCalls = 0,
    this.errors = 0,
    this.errorsByType = const {},
    this.playerImpressions = 0,
    this.activePlayers = 0,
    this.dailyPlayerImpressions = const [],
    this.byPlayer = const {},
    this.previous = const {},
    this.computedAt,
  });

  TrafficMetrics traffic({required bool membersOnly}) => membersOnly ? members : everyone;

  factory SiteMetrics.fromJson(Map<String, dynamic> j) {
    final window = _int(j['window_days']) ?? 14;
    final c = j['community'];
    final community = c is Map ? c : const {};
    final t = j['totals'] is Map ? j['totals'] as Map : const {};
    final postReactions = _int(community['post_reactions']);
    final commentLikes = _int(community['comment_likes']);
    final before = _counts(j['previous']);
    // One figure for both kinds of reaction, in the window and in the period before.
    if (before['post_reactions'] != null && before['comment_likes'] != null) {
      before['reactions'] = before['post_reactions']! + before['comment_likes']!;
    }
    return SiteMetrics(
      windowDays: window,
      availableDays: _int(j['available_days']) ?? window,
      everyone: TrafficMetrics.fromJson(j, members: false),
      members: TrafficMetrics.fromJson(j, members: true),
      signups: _int(t['new_signups']) ?? _int(j['new_signups_14d']) ?? 0,
      posts: _int(t['new_posts']) ?? _int(j['new_posts_14d']) ?? 0,
      dailySignups: DayCount.list(j['daily_signups']),
      dailyPosts: DayCount.list(j['daily_posts']),
      reactions: postReactions == null && commentLikes == null
          ? null
          : (postReactions ?? 0) + (commentLikes ?? 0),
      comments: _int(community['comments']),
      activeMembers: _int(community['active_members']),
      dailyReactions: DayCount.sum(DayCount.list(community['daily_post_reactions']),
          DayCount.list(community['daily_comment_likes'])),
      dailyComments: DayCount.list(community['daily_comments']),
      dailyActiveMembers: DayCount.list(community['daily_active_members']),
      apiCalls: _int(j['total_api_calls_14d']) ?? 0,
      errors: _int(j['total_errors_14d']) ?? 0,
      errorsByType: _counts(j['errors_by_type']),
      playerImpressions:
          _int(t['player_impressions']) ?? _int(j['total_player_artwork_views_14d']) ?? 0,
      activePlayers: _int(t['active_players']) ?? _int(j['active_players_14d']) ?? 0,
      dailyPlayerImpressions: DayCount.list(j['daily_player_views']),
      byPlayer: _counts(j['views_by_player']),
      previous: before,
      computedAt: _time(j['computed_at']),
    );
  }
}

/// How a figure moved against the period before.
class MetricChange {
  final int current;
  final int previous;

  /// True when the two halves of the window are compared because the server sent no
  /// earlier period: the label then says so.
  final bool withinWindow;
  const MetricChange(this.current, this.previous, {this.withinWindow = false});

  /// 0.18 = up 18%; null when there is nothing to compare with.
  double? get ratio => previous == 0 ? null : (current - previous) / previous;

  /// The server's total of the period before when it sent one; otherwise the later half
  /// of [daily] against the earlier half, today left out (it is not over yet).
  static MetricChange? of(int total, int? before, List<DayCount> daily) {
    if (before != null) return MetricChange(total, before);
    final full = daily.length - 1;
    final half = full ~/ 2;
    if (half < 3) return null;
    int sum(int from, int to) => daily.sublist(from, to).fold(0, (a, d) => a + d.count);
    return MetricChange(sum(full - half, full), sum(full - 2 * half, full - half),
        withinWindow: true);
  }
}

/// A player that is connected or was seen lately (`GET /admin/online-players`).
class ModPlayer {
  final String id;
  final String? name;
  final String? model;
  final String? firmware;
  final DateTime? lastSeenAt;
  final String? ownerHandle;

  /// `mqtt` (a live session), `https` (its token was used lately), or null for a player
  /// that is not online.
  final String? transport;

  const ModPlayer({
    required this.id,
    this.name,
    this.model,
    this.firmware,
    this.lastSeenAt,
    this.ownerHandle,
    this.transport,
  });

  factory ModPlayer.fromJson(Map<String, dynamic> j, {required bool online}) => ModPlayer(
        id: (j['id'] ?? '').toString(),
        name: _str(j['name']),
        model: _str(j['device_model']),
        firmware: _str(j['firmware_version']),
        lastSeenAt: _time(j['last_seen_at']),
        ownerHandle: _str(j['owner_handle']),
        transport: online ? (_str(j['transport']) ?? 'mqtt') : null,
      );
}

class ModPlayers {
  final List<ModPlayer> online;
  final List<ModPlayer> recent;
  final int recentWindowDays;
  const ModPlayers({this.online = const [], this.recent = const [], this.recentWindowDays = 7});

  factory ModPlayers.fromJson(Map<String, dynamic> j) {
    List<ModPlayer> list(Object? raw, bool online) => [
          if (raw is List)
            for (final e in raw)
              if (e is Map) ModPlayer.fromJson(e.cast<String, dynamic>(), online: online),
        ];
    return ModPlayers(
      online: list(j['online_players'], true),
      recent: list(j['recent_players'], false),
      recentWindowDays: _int(j['recent_window_days']) ?? 7,
    );
  }
}
