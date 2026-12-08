import 'mention_markup.dart';
import 'page.dart';

/// An artwork post. Mirrors `GET /p/{sqid}` / feed items.
///
/// **An artwork is the only kind of post.** The server's `kind` field is always
/// `"artwork"`; the second kind it was designed for, the playlist, was never built
/// and is decided against until further notice, on the server and in the app
/// (docs/adr/0077). Do not build for it. What the app does keep is a guard, so an
/// install in the field survives a server that one day sends another kind: lists
/// are parsed with [artworksFromJson] / [pageFromJson], which leave such posts
/// out, and the post page shows a notice instead of one ([isArtwork]).
class Post {
  final int id;
  final String sqid; // public_sqid
  final String storageKey;
  /// Always `"artwork"` today. Read only through [isArtwork].
  final String kind;
  final String title;

  /// The **plain** rendering: every `<@sqid>` already replaced by `@handle` by
  /// the server. Safe to print anywhere; carries no markup.
  final String? description;

  /// The source with `<@sqid>` markup, for the span builder. Null when the post
  /// has no description, and on a server that predates mentions.
  final String? descriptionMarkup;

  /// The sqids [descriptionMarkup] contains, resolved to current handles at
  /// read time.
  final List<MentionRef> mentions;

  final List<String> hashtags;
  final List<String> modHashtags; // moderator-owned subset of [hashtags] (server invariant)
  final String artUrl; // full display URL (animated webp/gif render directly)
  final int width;
  final int height;
  final int frameCount;
  final int? uniqueColors;

  /// The whole loop's length in milliseconds, as the viewer plays it (the server clamps it
  /// the same way as `AnimationTimeline`): set on animated posts, null on static ones
  /// (messages/0019-post-duration).
  final int? totalDurationMs;
  final bool transparencyActual;
  final bool alphaActual;
  final DateTime? createdAt;

  /// When the post was last placed at the top of the date-sorted feeds (the key they sort
  /// on): `created_at` until a replace or a first approval moves it up (feed bump,
  /// messages/0006-feed-bump/0004). Null from a server before it.
  final DateTime? listedAt;
  final bool promoted;
  final String? promotedCategory;
  final PostOwner owner;
  final int reactionCount;
  final int commentCount;
  final int viewCount;

  /// Lifetime Impressions: passive playback exposure on a player or the web player, undeduped
  /// (`impression_count`, server artwork-views D17). Never summed with [viewCount]; shown
  /// beside it. Zero from a server before 2026-10-29.
  final int impressionCount;
  final bool userHasLiked;
  final List<PostFile> files;
  final License? license;
  final bool hasMkpx; // attached layers (.mkpx) file — drives the golden Edit button
  final int? mkpxFileBytes;
  final DateTime? mkpxAttachedAt; // changes on attach AND replace (cache stamp)
  final bool hiddenByUser; // owner chose to hide it (only they can see it)
  final bool hiddenByMod; // taken down by a moderator (owner cannot self-clear)
  // Approved for Recent Artworks / search. The server serializes it for every
  // viewer, but only moderator UI acts on it (pending-approval queue, approve).
  final bool publicVisibility;
  // A moderator declined it for the public feeds (messages/0020-mod-queue/0001 §2.1): off
  // feeds and search like a pending post, but out of the queue. Shown to moderators and the
  // author only. False from a server before mod_queue.
  final bool publicDeclined;
  // ---- public lineage (artwork-provenance 0002) ----
  // Whether the owner allows remixes. Gates the remix/edit-in-editor path for
  // non-owners (owners may always remix their own work). Default true: a server
  // predating the field must not lock down every post client-side.
  final bool remixable;
  // Lineage links where this post is the child (incl. tombstones) — the "is a
  // Remix" fact; the badge shows when > 0.
  final int parentCount;
  // Publicly visible remixes of this post.
  final int childCount;

  Post({
    required this.id,
    required this.sqid,
    required this.storageKey,
    required this.kind,
    required this.title,
    required this.description,
    this.descriptionMarkup,
    this.mentions = const [],
    required this.hashtags,
    this.modHashtags = const [],
    required this.artUrl,
    required this.width,
    required this.height,
    required this.frameCount,
    required this.uniqueColors,
    this.totalDurationMs,
    required this.transparencyActual,
    required this.alphaActual,
    required this.createdAt,
    this.listedAt,
    required this.promoted,
    required this.promotedCategory,
    required this.owner,
    required this.reactionCount,
    required this.commentCount,
    this.viewCount = 0,
    this.impressionCount = 0,
    required this.userHasLiked,
    required this.files,
    required this.license,
    this.hasMkpx = false,
    this.mkpxFileBytes,
    this.mkpxAttachedAt,
    this.hiddenByUser = false,
    this.hiddenByMod = false,
    this.publicVisibility = false,
    this.publicDeclined = false,
    this.remixable = true,
    this.parentCount = 0,
    this.childCount = 0,
  });

  bool get isAnimated => frameCount > 1;
  /// False for a kind of post this version of the app does not know (docs/adr/0077).
  /// No such post exists today; a payload without `kind` counts as an artwork.
  bool get isArtwork => kind == 'artwork';

  /// The artworks in a JSON list of posts. Anything that is not an artwork post is
  /// left out, so no list in the app can hold a post it cannot show.
  static List<Post> artworksFromJson(Object? raw) {
    final out = <Post>[];
    if (raw is! List) return out;
    for (final e in raw) {
      if (e is! Map) continue;
      final post = Post.fromJson(e.cast<String, dynamic>());
      if (post.isArtwork) out.add(post);
    }
    return out;
  }

  /// A page of posts (`{items, next_cursor}`), parsed with [artworksFromJson]. A page
  /// may come out shorter than the server sent it, or empty with a cursor still set.
  static Page<Post> pageFromJson(Map<String, dynamic> j) =>
      Page(items: artworksFromJson(j['items']), nextCursor: j['next_cursor'] as String?);
  bool isModTag(String tag) => modHashtags.contains(tag);

  /// The native-format file (falls back to the first file; null when the server sent none).
  PostFile? get nativeFile {
    for (final f in files) {
      if (f.isNative) return f;
    }
    return files.isNotEmpty ? files.first : null;
  }

  factory Post.fromJson(Map<String, dynamic> j) => Post(
        id: (j['id'] as num?)?.toInt() ?? 0,
        sqid: (j['public_sqid'] ?? '').toString(),
        storageKey: (j['storage_key'] ?? '').toString(),
        kind: (j['kind'] ?? 'artwork').toString(),
        title: (j['title'] ?? '').toString(),
        description: j['description'] as String?,
        descriptionMarkup: j['description_markup'] as String?,
        mentions: MentionRef.listFromJson(j['mentions']),
        hashtags: (j['hashtags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        modHashtags:
            (j['mod_hashtags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        artUrl: (j['art_url'] ?? '').toString(),
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
        frameCount: (j['frame_count'] as num?)?.toInt() ?? 1,
        uniqueColors: (j['unique_colors'] as num?)?.toInt(),
        totalDurationMs: (j['total_duration_ms'] as num?)?.toInt(),
        transparencyActual: j['transparency_actual'] == true,
        alphaActual: j['alpha_actual'] == true,
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
        listedAt: DateTime.tryParse((j['listed_at'] ?? '').toString()),
        promoted: j['promoted'] == true,
        promotedCategory: j['promoted_category'] as String?,
        owner: PostOwner.fromJson(((j['owner'] as Map?) ?? const {}).cast<String, dynamic>()),
        reactionCount: (j['reaction_count'] as num?)?.toInt() ?? 0,
        commentCount: (j['comment_count'] as num?)?.toInt() ?? 0,
        viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
        impressionCount: (j['impression_count'] as num?)?.toInt() ?? 0,
        userHasLiked: j['user_has_liked'] == true,
        files: (j['files'] as List?)
                ?.map((e) => PostFile.fromJson((e as Map).cast<String, dynamic>()))
                .toList() ??
            const [],
        license: j['license'] is Map
            ? License.fromJson((j['license'] as Map).cast<String, dynamic>())
            : null,
        hasMkpx: j['has_mkpx'] == true,
        mkpxFileBytes: (j['mkpx_file_bytes'] as num?)?.toInt(),
        mkpxAttachedAt: DateTime.tryParse((j['mkpx_attached_at'] ?? '').toString()),
        hiddenByUser: j['hidden_by_user'] == true,
        hiddenByMod: j['hidden_by_mod'] == true,
        publicVisibility: j['public_visibility'] == true,
        publicDeclined: j['public_declined'] == true,
        // Absent (older server) → true, so nothing gets locked down spuriously.
        remixable: j['remixable'] != false,
        parentCount: (j['parent_count'] as num?)?.toInt() ?? 0,
        childCount: (j['child_count'] as num?)?.toInt() ?? 0,
      );
}

class PostOwner {
  final String userKey; // UUID (used as owner_id filter for the gallery)
  final String sqid; // public_sqid (social endpoints)
  final String handle;
  final String? avatarUrl;
  final String? tagline;
  final int reputation;

  PostOwner({
    required this.userKey,
    required this.sqid,
    required this.handle,
    required this.avatarUrl,
    required this.tagline,
    required this.reputation,
  });

  factory PostOwner.fromJson(Map<String, dynamic> j) => PostOwner(
        userKey: (j['user_key'] ?? '').toString(),
        sqid: (j['public_sqid'] ?? '').toString(),
        handle: (j['handle'] ?? 'unknown').toString(),
        avatarUrl: j['avatar_url'] as String?,
        tagline: j['tagline'] as String?,
        reputation: (j['reputation'] as num?)?.toInt() ?? 0,
      );
}

class PostFile {
  final String format;
  final int fileBytes;
  final bool isNative;
  PostFile({required this.format, required this.fileBytes, required this.isNative});

  factory PostFile.fromJson(Map<String, dynamic> j) => PostFile(
        format: (j['format'] ?? '').toString(),
        fileBytes: (j['file_bytes'] as num?)?.toInt() ?? 0,
        isNative: j['is_native'] == true,
      );
}

class License {
  final String identifier;
  final String title;
  final String? canonicalUrl;
  final String? badgePath;
  License({required this.identifier, required this.title, this.canonicalUrl, this.badgePath});

  factory License.fromJson(Map<String, dynamic> j) => License(
        identifier: (j['identifier'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        canonicalUrl: j['canonical_url'] as String?,
        badgePath: j['badge_path'] as String?,
      );
}
