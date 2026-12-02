import 'post.dart';

/// A badge granted to a user (the profile payload's `badges` list).
class BadgeGrant {
  final String badge;
  final DateTime? grantedAt;
  const BadgeGrant({required this.badge, this.grantedAt});

  factory BadgeGrant.fromJson(Map<String, dynamic> j) => BadgeGrant(
        badge: (j['badge'] ?? '').toString(),
        grantedAt: DateTime.tryParse((j['granted_at'] ?? '').toString()),
      );
}

/// One entry of the `GET /badge` catalog — full badge metadata used to enrich
/// a profile's [BadgeGrant]s for display.
class BadgeDefinition {
  final String badge;
  final String label;
  final String? description;
  final String iconUrl64;
  final String? iconUrl16;
  final bool isTagBadge;
  const BadgeDefinition({
    required this.badge,
    required this.label,
    this.description,
    required this.iconUrl64,
    this.iconUrl16,
    this.isTagBadge = false,
  });

  factory BadgeDefinition.fromJson(Map<String, dynamic> j) => BadgeDefinition(
        badge: (j['badge'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        description: j['description'] as String?,
        iconUrl64: (j['icon_url_64'] ?? '').toString(),
        iconUrl16: j['icon_url_16'] as String?,
        isTagBadge: j['is_tag_badge'] == true,
      );
}

/// A small badge shown under a user's handle (`tag_badges`).
class TagBadge {
  final String badge;
  final String label;
  final String? iconUrl16;
  const TagBadge({required this.badge, required this.label, this.iconUrl16});

  factory TagBadge.fromJson(Map<String, dynamic> j) => TagBadge(
        badge: (j['badge'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        iconUrl16: j['icon_url_16'] as String?,
      );
}

class ProfileStats {
  final int totalPosts;
  final int totalReactionsReceived;
  final int totalViews;

  /// Lifetime Impressions summed over the visible posts (`total_impressions`, server
  /// artwork-views D17). A separate figure from [totalViews], never summed with it.
  final int totalImpressions;
  final int followerCount;

  /// What the member gave to other artists (server `messages/0015-given-stats/`), the
  /// counterparts of the four received figures above. Null when the server did not send them
  /// (an older server): the profile then has no given side to show.
  final GivenStats? given;

  const ProfileStats({
    this.totalPosts = 0,
    this.totalReactionsReceived = 0,
    this.totalViews = 0,
    this.totalImpressions = 0,
    this.followerCount = 0,
    this.given,
  });

  factory ProfileStats.fromJson(Map<String, dynamic> j) => ProfileStats(
        totalPosts: (j['total_posts'] as num?)?.toInt() ?? 0,
        totalReactionsReceived: (j['total_reactions_received'] as num?)?.toInt() ?? 0,
        totalViews: (j['total_views'] as num?)?.toInt() ?? 0,
        totalImpressions: (j['total_impressions'] as num?)?.toInt() ?? 0,
        followerCount: (j['follower_count'] as num?)?.toInt() ?? 0,
        given: GivenStats.fromJson(j),
      );

  ProfileStats copyWith({int? followerCount}) => ProfileStats(
        totalPosts: totalPosts,
        totalReactionsReceived: totalReactionsReceived,
        totalViews: totalViews,
        totalImpressions: totalImpressions,
        followerCount: followerCount ?? this.followerCount,
        given: given,
      );
}

/// The "given" half of a profile's `stats` (server `messages/0015-given-stats/`): what the
/// member gave to other members' artworks. Their own artworks never count.
class GivenStats {
  /// Members this member follows (`following_count`).
  final int followingCount;

  /// Reactions on other members' currently visible artworks (`total_reactions_given`).
  final int reactionsGiven;

  /// Artwork Views given (`total_views_given`). Null = hidden by the member (their
  /// "Displayed on" switch is off); drawn as a dash, never as 0, which is a real value.
  final int? viewsGiven;

  /// Impressions the member's screens gave (`total_impressions_given`). Null as [viewsGiven].
  final int? impressionsGiven;

  const GivenStats({
    this.followingCount = 0,
    this.reactionsGiven = 0,
    this.viewsGiven,
    this.impressionsGiven,
  });

  /// Null when the payload has no given fields at all. `following_count` is the marker: an
  /// updated server always sends it, as a number.
  static GivenStats? fromJson(Map<String, dynamic> stats) {
    final following = stats['following_count'];
    if (following is! num) return null;
    return GivenStats(
      followingCount: following.toInt(),
      reactionsGiven: (stats['total_reactions_given'] as num?)?.toInt() ?? 0,
      viewsGiven: (stats['total_views_given'] as num?)?.toInt(),
      impressionsGiven: (stats['total_impressions_given'] as num?)?.toInt(),
    );
  }
}

/// The artwork a member chose as their profile banner (`profile.banner`, server
/// `messages/0011-profile-banner/`). A live reference, not a copy: the server decides on every
/// profile read whether it shows, so a banner is never kept beyond the profile payload it came
/// in.
class ProfileBanner {
  /// The artwork's page; tapping the banner opens it.
  final String postSqid;
  final String artUrl;
  final int width;
  final int height;

  /// More than 1 = animated; the banner plays it.
  final int frameCount;
  final String title;

  /// Vertical focus of the cover crop: 0 = top edge, 50 = center, 100 = bottom edge.
  /// Horizontal is always centered.
  final int position;

  /// The artwork's author, who may be the profile's own member.
  final String ownerHandle;
  final String? ownerSqid;

  const ProfileBanner({
    required this.postSqid,
    required this.artUrl,
    this.width = 0,
    this.height = 0,
    this.frameCount = 1,
    this.title = '',
    this.position = 50,
    this.ownerHandle = '',
    this.ownerSqid,
  });

  /// Null for anything that cannot be drawn or opened (no artwork URL, no sqid).
  static ProfileBanner? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final sqid = (j['post_sqid'] ?? '').toString();
    final url = (j['art_url'] ?? '').toString();
    if (sqid.isEmpty || url.isEmpty) return null;
    return ProfileBanner(
      postSqid: sqid,
      artUrl: url,
      width: (j['width'] as num?)?.toInt() ?? 0,
      height: (j['height'] as num?)?.toInt() ?? 0,
      frameCount: (j['frame_count'] as num?)?.toInt() ?? 1,
      title: (j['title'] ?? '').toString(),
      position: ((j['position'] as num?)?.toInt() ?? 50).clamp(0, 100),
      ownerHandle: (j['owner_handle'] ?? '').toString(),
      ownerSqid: j['owner_public_sqid'] as String?,
    );
  }
}

/// `GET /user/u/{sqid}/profile` (UserProfileEnhanced).
class UserProfile {
  final String userKey;
  final String sqid;
  final String handle;
  final String? bio;
  final String? tagline;
  final String? website;
  final String? avatarUrl;
  final int reputation;
  final List<TagBadge> tagBadges;
  final List<BadgeGrant> badges; // all granted badges (tag badges included)
  final ProfileStats stats;
  final bool isFollowing;
  final bool isOwnProfile;

  /// `is_blocked_by_viewer` — true when the signed-in viewer has blocked this
  /// user (ugc-safety §4). Always present on full profile responses; absent
  /// (old server) or logged out → false, so pre-flip behavior is unchanged.
  final bool isBlockedByViewer;
  final List<Post> highlights;

  /// The member's chosen banner, or null: none chosen, or the artwork is not showable to this
  /// viewer right now.
  final ProfileBanner? banner;

  UserProfile({
    required this.userKey,
    required this.sqid,
    required this.handle,
    required this.bio,
    required this.tagline,
    required this.website,
    required this.avatarUrl,
    required this.reputation,
    required this.tagBadges,
    this.badges = const [],
    required this.stats,
    required this.isFollowing,
    required this.isOwnProfile,
    required this.isBlockedByViewer,
    required this.highlights,
    this.banner,
  });

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
        userKey: (j['user_key'] ?? '').toString(),
        sqid: (j['public_sqid'] ?? '').toString(),
        handle: (j['handle'] ?? 'unknown').toString(),
        bio: j['bio'] as String?,
        tagline: j['tagline'] as String?,
        website: j['website'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        reputation: (j['reputation'] as num?)?.toInt() ?? 0,
        tagBadges: (j['tag_badges'] as List?)
                ?.map((e) => TagBadge.fromJson((e as Map).cast<String, dynamic>()))
                .toList() ??
            const [],
        badges: (j['badges'] as List?)
                ?.map((e) => BadgeGrant.fromJson((e as Map).cast<String, dynamic>()))
                .toList() ??
            const [],
        stats: ProfileStats.fromJson((j['stats'] as Map?)?.cast<String, dynamic>() ?? const {}),
        isFollowing: j['is_following'] == true,
        isOwnProfile: j['is_own_profile'] == true,
        isBlockedByViewer: j['is_blocked_by_viewer'] == true,
        highlights: (j['highlights'] as List?)
                ?.map((e) => Post.fromJson((e as Map).cast<String, dynamic>()))
                .toList() ??
            const [],
        banner: ProfileBanner.fromJson(j['banner']),
      );

  /// This profile with [banner] in place of its own (null removes it).
  UserProfile withBanner(ProfileBanner? banner) => _copy(banner: banner, keepBanner: false);

  UserProfile copyWith({bool? isFollowing, ProfileStats? stats, bool? isBlockedByViewer}) =>
      _copy(isFollowing: isFollowing, stats: stats, isBlockedByViewer: isBlockedByViewer);

  UserProfile _copy(
          {bool? isFollowing,
          ProfileStats? stats,
          bool? isBlockedByViewer,
          ProfileBanner? banner,
          bool keepBanner = true}) =>
      UserProfile(
        userKey: userKey,
        sqid: sqid,
        handle: handle,
        bio: bio,
        tagline: tagline,
        website: website,
        avatarUrl: avatarUrl,
        reputation: reputation,
        tagBadges: tagBadges,
        badges: badges,
        stats: stats ?? this.stats,
        isFollowing: isFollowing ?? this.isFollowing,
        isOwnProfile: isOwnProfile,
        isBlockedByViewer: isBlockedByViewer ?? this.isBlockedByViewer,
        highlights: highlights,
        banner: keepBanner ? this.banner : banner,
      );
}
