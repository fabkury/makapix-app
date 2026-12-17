// Artist dashboard models (`GET /user/{key}/artist-dashboard`, SPEC-CLUB §16).
// Views, impressions, countries, and devices cover the last 30 days; posts, reactions, and
// comments are all-time. Every metric has an "all" value and an authenticated-only twin; the
// UI switches between them. The response also carries a paged per-post table, which the app
// does not read: it has no pictures and one fixed order (the Artworks tab uses `/pmd/posts`).
import 'post_stats.dart';

Map<String, int> _intMap(dynamic v) {
  if (v is! Map) return const {};
  final out = <String, int>{};
  v.forEach((k, val) => out[k.toString()] = (val as num?)?.toInt() ?? 0);
  return out;
}

class ArtistStats {
  final int totalPosts;
  // All viewers
  final int totalViews;
  final int totalImpressions; // playback exposure (never summed with views; server D17)
  final Map<String, int> viewsByCountry; // ISO 3166-1 alpha-2 → count (top 10)
  final Map<String, int> viewsByDevice; // desktop/mobile/tablet/player
  final List<DailyViews> dailyViews; // last 30 UTC days, oldest first, today included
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
  final DateTime? firstPostAt;
  final DateTime? latestPostAt;
  final DateTime? computedAt;

  const ArtistStats({
    required this.totalPosts,
    required this.totalViews,
    this.totalImpressions = 0,
    required this.viewsByCountry,
    required this.viewsByDevice,
    this.dailyViews = const [],
    required this.totalReactions,
    required this.reactionsByEmoji,
    required this.totalComments,
    required this.totalViewsAuthenticated,
    this.totalImpressionsAuthenticated = 0,
    required this.viewsByCountryAuthenticated,
    required this.viewsByDeviceAuthenticated,
    this.dailyViewsAuthenticated = const [],
    required this.totalReactionsAuthenticated,
    required this.reactionsByEmojiAuthenticated,
    required this.totalCommentsAuthenticated,
    this.firstPostAt,
    this.latestPostAt,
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
  List<DailyViews> daily(bool authedOnly) => authedOnly ? dailyViewsAuthenticated : dailyViews;

  factory ArtistStats.fromJson(Map<String, dynamic> j) => ArtistStats(
        totalPosts: (j['total_posts'] as num?)?.toInt() ?? 0,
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
        firstPostAt: DateTime.tryParse((j['first_post_at'] ?? '').toString()),
        latestPostAt: DateTime.tryParse((j['latest_post_at'] ?? '').toString()),
        computedAt: DateTime.tryParse((j['computed_at'] ?? '').toString()),
      );
}
