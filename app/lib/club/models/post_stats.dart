// Per-post statistics (`GET /post/{id}/stats`, SPEC-CLUB §16 drill-in).
// Same dual-metric convention as the artist dashboard: every metric has an
// "all" value and an authenticated-only twin; the UI switches between them.
//
// The server's `unique_viewers` is not read, here or on the dashboard: since views count each
// visitor once per artwork per day, it always equals the views (server artwork-views I9).

Map<String, int> _intMap(dynamic v) {
  if (v is! Map) return const {};
  final out = <String, int>{};
  v.forEach((k, val) => out[k.toString()] = (val as num?)?.toInt() ?? 0);
  return out;
}

/// One day of the 30-day trend: deduped Views and, since the server's artwork-views D17
/// (2026-10-29), undeduped Impressions — two series, never summed.
class DailyViews {
  final String date; // ISO YYYY-MM-DD
  final int views;
  final int impressions;
  const DailyViews(
      {required this.date,
      required this.views,
      this.impressions = 0});

  factory DailyViews.fromJson(Map<String, dynamic> j) => DailyViews(
        date: (j['date'] ?? '').toString(),
        views: (j['views'] as num?)?.toInt() ?? 0,
        impressions: (j['impressions'] as num?)?.toInt() ?? 0,
      );

  static List<DailyViews> listFromJson(dynamic v) => (v as List?)
          ?.map((e) => DailyViews.fromJson((e as Map).cast<String, dynamic>()))
          .toList() ??
      const [];
}

/// How a daily figure moved: the last 7 full days against the 7 days before them.
///
/// Today is left out. It is still running, so counting it would make every comparison look
/// like a fall.
class WeekChange {
  final int current;
  final int previous;
  const WeekChange(this.current, this.previous);

  /// The change as a fraction (0.18 = up 18%); null when there is nothing to compare with.
  double? get ratio => previous == 0 ? null : (current - previous) / previous;

  /// From a daily series that ends with today; null when it is too short to hold two weeks.
  static WeekChange? of(List<int> daily) {
    if (daily.length < 15) return null;
    int sum(int from, int to) => daily.sublist(from, to).fold(0, (a, b) => a + b);
    final end = daily.length - 1;
    return WeekChange(sum(end - 7, end), sum(end - 14, end - 7));
  }
}

class PostStats {
  final int postId;
  // All viewers
  final int totalViews;
  final int totalImpressions; // playback exposure (never summed with views; server D17)
  final Map<String, int> viewsByCountry;
  final Map<String, int> viewsByDevice;
  final List<DailyViews> dailyViews; // last 30 days
  final int totalReactions;
  final Map<String, int> reactionsByEmoji;
  final int totalComments;
  // Authenticated-only twins
  final int totalViewsAuthenticated;
  final int totalImpressionsAuthenticated;
  final Map<String, int> viewsByCountryAuthenticated;
  final Map<String, int> viewsByDeviceAuthenticated;
  final List<DailyViews> dailyViewsAuthenticated;
  final int totalReactionsAuthenticated;
  final Map<String, int> reactionsByEmojiAuthenticated;
  final int totalCommentsAuthenticated;
  // Timestamps
  final DateTime? firstViewAt;
  final DateTime? lastViewAt;
  final DateTime? computedAt;

  const PostStats({
    required this.postId,
    required this.totalViews,
    this.totalImpressions = 0,
    required this.viewsByCountry,
    required this.viewsByDevice,
    required this.dailyViews,
    required this.totalReactions,
    required this.reactionsByEmoji,
    required this.totalComments,
    required this.totalViewsAuthenticated,
    this.totalImpressionsAuthenticated = 0,
    required this.viewsByCountryAuthenticated,
    required this.viewsByDeviceAuthenticated,
    required this.dailyViewsAuthenticated,
    required this.totalReactionsAuthenticated,
    required this.reactionsByEmojiAuthenticated,
    required this.totalCommentsAuthenticated,
    this.firstViewAt,
    this.lastViewAt,
    this.computedAt,
  });

  int views(bool authedOnly) => authedOnly ? totalViewsAuthenticated : totalViews;
  int impressions(bool authedOnly) =>
      authedOnly ? totalImpressionsAuthenticated : totalImpressions;
  int reactions(bool authedOnly) => authedOnly ? totalReactionsAuthenticated : totalReactions;
  int comments(bool authedOnly) => authedOnly ? totalCommentsAuthenticated : totalComments;
  Map<String, int> countries(bool authedOnly) =>
      authedOnly ? viewsByCountryAuthenticated : viewsByCountry;
  Map<String, int> devices(bool authedOnly) =>
      authedOnly ? viewsByDeviceAuthenticated : viewsByDevice;
  Map<String, int> emoji(bool authedOnly) =>
      authedOnly ? reactionsByEmojiAuthenticated : reactionsByEmoji;
  List<DailyViews> daily(bool authedOnly) =>
      authedOnly ? dailyViewsAuthenticated : dailyViews;

  factory PostStats.fromJson(Map<String, dynamic> j) => PostStats(
        postId: (j['post_id'] as num?)?.toInt() ?? 0,
        totalViews: (j['total_views'] as num?)?.toInt() ?? 0,
        totalImpressions: (j['total_impressions'] as num?)?.toInt() ?? 0,
        viewsByCountry: _intMap(j['views_by_country']),
        viewsByDevice: _intMap(j['views_by_device']),
        dailyViews: DailyViews.listFromJson(j['daily_views']),
        totalReactions: (j['total_reactions'] as num?)?.toInt() ?? 0,
        reactionsByEmoji: _intMap(j['reactions_by_emoji']),
        totalComments: (j['total_comments'] as num?)?.toInt() ?? 0,
        totalViewsAuthenticated: (j['total_views_authenticated'] as num?)?.toInt() ?? 0,
        totalImpressionsAuthenticated:
            (j['total_impressions_authenticated'] as num?)?.toInt() ?? 0,
        viewsByCountryAuthenticated: _intMap(j['views_by_country_authenticated']),
        viewsByDeviceAuthenticated: _intMap(j['views_by_device_authenticated']),
        dailyViewsAuthenticated: DailyViews.listFromJson(j['daily_views_authenticated']),
        totalReactionsAuthenticated: (j['total_reactions_authenticated'] as num?)?.toInt() ?? 0,
        reactionsByEmojiAuthenticated: _intMap(j['reactions_by_emoji_authenticated']),
        totalCommentsAuthenticated: (j['total_comments_authenticated'] as num?)?.toInt() ?? 0,
        firstViewAt: DateTime.tryParse((j['first_view_at'] ?? '').toString()),
        lastViewAt: DateTime.tryParse((j['last_view_at'] ?? '').toString()),
        computedAt: DateTime.tryParse((j['computed_at'] ?? '').toString()),
      );
}
