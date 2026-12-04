import 'mention_markup.dart';

/// Author of a comment (null for anonymous comments, which the server attributes
/// to an IP rather than a user).
class CommentAuthor {
  final String handle;

  /// From `author_public_sqid` (live on prod since 2026-07-11, server PR #230 —
  /// docs/comment-author-sqid in the server repo); also set on optimistic
  /// local comments. Drives tap-to-profile and block-from-report.
  final String? sqid;
  final String? avatarUrl;
  const CommentAuthor({required this.handle, this.sqid, this.avatarUrl});

  /// From the flat `author_*` fields of a comment payload. A null
  /// `author_handle` means anonymous (attributed to an IP).
  static CommentAuthor? fromCommentJson(Map<String, dynamic> j) {
    final h = j['author_handle'];
    if (h == null) return null;
    return CommentAuthor(
      handle: h.toString(),
      sqid: j['author_public_sqid'] as String?,
      avatarUrl: j['author_avatar_url'] as String?,
    );
  }
}

/// One row of `GET /post/comments/{id}/like-users` (authenticated likers,
/// newest first, server-capped at 200, unpaginated).
class CommentLikeUser {
  final String handle;
  final String? sqid; // user_public_sqid (nullable for legacy users)
  final String? avatarUrl;
  final DateTime? likedAt;
  const CommentLikeUser({required this.handle, this.sqid, this.avatarUrl, this.likedAt});

  factory CommentLikeUser.fromJson(Map<String, dynamic> j) => CommentLikeUser(
        handle: (j['user_handle'] ?? 'unknown').toString(),
        sqid: j['user_public_sqid'] as String?,
        avatarUrl: j['user_avatar_url'] as String?,
        likedAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
      );
}

/// A comment on a post. Threads are at most 2 deep (top-level + replies).
class Comment {
  final String id;
  final String? parentId;
  final int depth;

  /// The **plain** rendering: every `<@sqid>` already replaced by `@handle` by
  /// the server. Safe to print anywhere; carries no markup.
  final String body;

  /// The source with `<@sqid>` markup, for the span builder. The server always
  /// sends it (equal to [body] when there are no mentions); it is null only on
  /// a server that predates mentions, or on an optimistic local comment.
  final String? bodyMarkup;

  /// The sqids [bodyMarkup] contains, resolved to current handles at read time.
  final List<MentionRef> mentions;

  final DateTime? createdAt;
  final CommentAuthor? author;
  final int likeCount;
  final bool likedByMe;
  final bool deleted;

  /// Moderator take-down (`deleted_by_mod`, live on prod since 2026-07-13,
  /// server PR #234 — server repo docs/ugc-safety msg 0008). Mod-deleted tombstones no
  /// longer set `deleted_by_owner`, so [deleted] must OR both flags.
  final bool deletedByMod;

  /// `hidden_by_mod` — the server omits hidden comments from the list for
  /// regular viewers, so a true value only ever reaches moderators.
  final bool hiddenByMod;
  final List<Comment> replies;

  const Comment({
    required this.id,
    required this.parentId,
    required this.depth,
    required this.body,
    required this.createdAt,
    this.bodyMarkup,
    this.mentions = const [],
    required this.author,
    required this.likeCount,
    required this.likedByMe,
    required this.deleted,
    this.deletedByMod = false,
    this.hiddenByMod = false,
    this.replies = const [],
  });

  bool get isAnonymous => author == null;

  factory Comment.fromJson(Map<String, dynamic> j) => Comment(
        id: (j['id'] ?? '').toString(),
        parentId: j['parent_id']?.toString(),
        depth: (j['depth'] as num?)?.toInt() ?? 0,
        body: (j['body'] ?? '').toString(),
        bodyMarkup: j['body_markup'] as String?,
        mentions: MentionRef.listFromJson(j['mentions']),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
        author: CommentAuthor.fromCommentJson(j),
        likeCount: (j['like_count'] as num?)?.toInt() ?? 0,
        likedByMe: j['liked_by_me'] == true,
        deleted: j['deleted'] == true ||
            j['deleted_by_owner'] == true ||
            j['deleted_by_mod'] == true,
        deletedByMod: j['deleted_by_mod'] == true,
        hiddenByMod: j['hidden_by_mod'] == true,
      );

  /// A soft-deleted copy (keeps replies visible, as the server does). Used for optimistic deletes.
  Comment markDeleted() => Comment(
        id: id,
        parentId: parentId,
        depth: depth,
        body: body,
        bodyMarkup: bodyMarkup,
        mentions: mentions,
        createdAt: createdAt,
        author: author,
        likeCount: likeCount,
        likedByMe: likedByMe,
        deleted: true,
        deletedByMod: deletedByMod,
        hiddenByMod: hiddenByMod,
        replies: replies,
      );

  /// A copy with the viewer's like flipped and the count moved with it. Used for the
  /// optimistic like, and to take it back.
  Comment withLike(bool liked) => Comment(
        id: id,
        parentId: parentId,
        depth: depth,
        body: body,
        bodyMarkup: bodyMarkup,
        mentions: mentions,
        createdAt: createdAt,
        author: author,
        likeCount: liked == likedByMe
            ? likeCount
            : liked
                ? likeCount + 1
                : (likeCount > 0 ? likeCount - 1 : 0),
        likedByMe: liked,
        deleted: deleted,
        deletedByMod: deletedByMod,
        hiddenByMod: hiddenByMod,
        replies: replies,
      );

  Comment withReplies(List<Comment> r) => Comment(
        id: id,
        parentId: parentId,
        depth: depth,
        body: body,
        bodyMarkup: bodyMarkup,
        mentions: mentions,
        createdAt: createdAt,
        author: author,
        likeCount: likeCount,
        likedByMe: likedByMe,
        deleted: deleted,
        deletedByMod: deletedByMod,
        hiddenByMod: hiddenByMod,
        replies: r,
      );

  /// Deepest level the server accepts: a top-level comment is depth 0, so a
  /// thread is comment → reply → reply-to-the-reply, and nothing below that.
  static const int maxDepth = 2;

  /// Assemble a flat list (each with `parentId`) into a tree: top-level comments
  /// in order, each carrying its replies, which carry theirs (the server caps
  /// depth at [maxDepth]). Replies whose parent is missing are promoted to
  /// top-level so nothing is dropped.
  static List<Comment> assembleTree(List<Comment> flat) {
    final ids = {for (final c in flat) c.id};
    final childrenOf = <String, List<Comment>>{};
    final roots = <Comment>[];
    for (final c in flat) {
      final p = c.parentId;
      if (p != null && ids.contains(p)) {
        (childrenOf[p] ??= []).add(c);
      } else {
        roots.add(c);
      }
    }
    // `remove` rather than a lookup: each comment is attached exactly once, so
    // a malformed parent cycle cannot recurse forever.
    Comment attach(Comment c) =>
        c.withReplies([for (final r in childrenOf.remove(c.id) ?? const <Comment>[]) attach(r)]);
    return [for (final r in roots) attach(r)];
  }
}
