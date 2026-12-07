import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/club_error.dart';
import '../models/comment.dart';
import '../models/impression_user.dart';
import '../models/mention_markup.dart';
import '../models/post.dart';
import '../models/reactions.dart';
import 'api_providers.dart';
import 'auth_controller.dart';
import 'paged.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// Sqids whose next [postDetailProvider] fetch is a live-hint refetch, not a visit: it must
/// not count as a view. Filled by [refetchPostQuietly], emptied by the fetch it causes.
final _quietPostFetches = <String>{};

/// Full post by sqid; also fires a (debounced, server-side) view registration.
// autoDispose: one entry per opened post; released when the detail page closes. [audit F-19]
final postDetailProvider = FutureProvider.autoDispose.family<Post, String>((ref, sqid) async {
  final quiet = _quietPostFetches.remove(sqid);
  final api = ref.watch(postApiProvider);
  final post = await api.getBySqid(sqid);
  if (!quiet && post.isArtwork) api.registerView(post.id, channel: 'artwork', intent: 'view');
  return post;
});

/// Refetch an open artwork because the server hinted that it changed (`post` hint,
/// messages/0018-live-updates-push/). The page keeps showing what it has while the fresh copy
/// loads, and no view is registered: nobody opened anything.
void refetchPostQuietly(WidgetRef ref, String sqid) {
  _quietPostFetches.add(sqid);
  ref.invalidate(postDetailProvider(sqid));
}

// ---- Reactions (optimistic add/remove, ≤5/user) ----

class ReactionsController extends StateNotifier<AsyncValue<ReactionTotals>> {
  final Ref ref;
  final int postId;
  ReactionsController(this.ref, this.postId) : super(const AsyncValue.loading()) {
    _load();
  }

  // Writes of the viewer's own in flight, and a count of all of them so far. A live refetch
  // that overlaps one would put back totals from before it, so it waits for the last to land.
  int _writes = 0;
  int _epoch = 0;
  bool _reloadWanted = false;

  Future<ReactionTotals> _fetch() async {
    var totals = await ref.read(postApiProvider).reactions(postId);
    // If the viewer just liked/unliked this post on the grid, reflect that 👍 here even when the
    // server read raced ahead of that still-in-flight write — the grid override is the intent.
    final override = ref.read(gridLikesProvider)[postId];
    if (override != null && override.liked != totals.hasMine('👍')) {
      totals = totals.withLocal(emoji: '👍', add: override.liked);
    }
    return totals;
  }

  Future<void> _load() async {
    try {
      final totals = await _fetch();
      if (mounted) state = AsyncValue.data(totals);
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Refetch because someone, anywhere, reacted (a `post.reactions` hint). What is shown stays
  /// until the fresh totals arrive, and stays if the fetch fails.
  Future<void> reloadQuietly() async {
    if (!mounted) return;
    if (_writes > 0) {
      _reloadWanted = true;
      return;
    }
    if (!state.hasValue) return _load();
    final epoch = _epoch;
    final ReactionTotals totals;
    try {
      totals = await _fetch();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (_writes > 0) {
      _reloadWanted = true;
    } else if (epoch != _epoch) {
      await reloadQuietly(); // a write came and went meanwhile: these totals may predate it
    } else {
      state = AsyncValue.data(totals);
    }
  }

  void _writeDone() {
    _writes--;
    if (_writes == 0 && _reloadWanted) {
      _reloadWanted = false;
      reloadQuietly();
    }
  }

  /// Toggle one emoji. Returns a user-facing message on failure (else null).
  Future<String?> toggle(String emoji) async {
    final cur = state.value;
    if (cur == null) return null;
    final add = !cur.hasMine(emoji);
    if (add && cur.mineCount >= 5) return appL10n.reactionsLimit;
    state = AsyncValue.data(cur.withLocal(emoji: emoji, add: add));
    _writes++;
    _epoch++;
    try {
      final api = ref.read(postApiProvider);
      if (add) {
        await api.addReaction(postId, emoji);
      } else {
        await api.removeReaction(postId, emoji);
      }
      _syncGrid(); // keep the grid tile's 👍 like + count in step with the detail
      return null;
    } on ClubError catch (e) {
      if (mounted) state = AsyncValue.data(cur); // rollback
      return e.isBlocked ? blockedInteractionMessage : e.describe(appL10n.reactionUpdateFailed);
    } catch (_) {
      if (mounted) state = AsyncValue.data(cur);
      return appL10n.reactionUpdateFailed;
    } finally {
      _writeDone();
    }
  }

  /// Push the current 👍 state and total reaction count into the grid override so the feed tile
  /// stays consistent with what the user just did on the detail page.
  void _syncGrid() {
    if (!mounted) return;
    final t = state.value;
    if (t == null) return;
    final total = t.totals.values.fold<int>(0, (a, b) => a + b);
    ref.read(gridLikesProvider.notifier).set(postId, GridLikeState(t.hasMine('👍'), total));
  }
}

final reactionsProvider =
    StateNotifierProvider.autoDispose.family<ReactionsController, AsyncValue<ReactionTotals>, int>(
        (ref, postId) => ReactionsController(ref, postId)); // [audit F-19]

/// Who reacted to a post (member rows + guest counts), backing the Reactions page. One-shot fetch
/// (the endpoint is capped at 200, unpaginated), so a plain FutureProvider suffices.
// autoDispose: released when the Reactions page closes. [audit F-19]
final reactionUsersProvider = FutureProvider.autoDispose.family<PostReactors, int>(
    (ref, postId) => ref.read(postApiProvider).reactionUsers(postId));

/// Members whose screens showed a post, backing the Displayed on page: cursor-paged, most
/// recently shown first. Signed-in only, so the page builds it only for a signed-in viewer.
// autoDispose: released when the page closes; a reopen refetches.
final impressionUsersProvider = StateNotifierProvider.autoDispose
    .family<PagedNotifier<ImpressionUser>, PagedState<ImpressionUser>, int>((ref, postId) {
  ref.watch(currentUserSubProvider); // the list is filtered per viewer (blocks)
  final api = ref.watch(postApiProvider);
  final n = PagedNotifier<ImpressionUser>((cursor) => api.impressionUsers(postId, cursor: cursor));
  n.loadInitial();
  return n;
});

// ---- Grid "like" (👍) toggle ----
//
// The feed grid shows a single 👍 like affordance per tile. Fetching per-tile reaction totals
// would be a request storm while scrolling, so tiles display the post's own `userHasLiked` /
// `reactionCount` from the feed payload, and this controller keeps an optimistic per-post override
// for likes the user toggles on the grid. Keyed by post id so it survives tile recycling on scroll.

/// Displayed like-state of a grid tile: whether the viewer likes it, and the reaction count shown.
class GridLikeState {
  final bool liked;
  final int count;
  const GridLikeState(this.liked, this.count);
}

class GridLikesController extends StateNotifier<Map<int, GridLikeState>> {
  final Ref ref;
  GridLikesController(this.ref) : super(const {});

  /// The state to show for [post]: a local override if the user toggled it, else the feed values.
  GridLikeState resolve(Post post) => state[post.id] ?? GridLikeState(post.userHasLiked, post.reactionCount);

  /// Set the override for a post (used by the detail page to keep the grid in step).
  void set(int postId, GridLikeState s) => state = {...state, postId: s};

  /// Toggle the 👍 like for [post]. Optimistic; rolls back and returns a message on failure.
  Future<String?> toggle(Post post) async {
    final cur = resolve(post);
    final add = !cur.liked;
    final raw = cur.count + (add ? 1 : -1);
    state = {...state, post.id: GridLikeState(add, raw < 0 ? 0 : raw)};
    try {
      final api = ref.read(postApiProvider);
      if (add) {
        await api.addReaction(post.id, '👍');
      } else {
        await api.removeReaction(post.id, '👍');
      }
      // Drop any cached detail reactions for this post so it reloads (and reconciles with this
      // override) next time it's opened, instead of showing a pre-like snapshot.
      ref.invalidate(reactionsProvider(post.id));
      return null;
    } on ClubError catch (e) {
      state = {...state, post.id: cur}; // rollback
      return e.isBlocked ? blockedInteractionMessage : e.describe(appL10n.reactionUpdateFailed);
    } catch (_) {
      state = {...state, post.id: cur};
      return appL10n.reactionUpdateFailed;
    }
  }
}

final gridLikesProvider =
    StateNotifierProvider<GridLikesController, Map<int, GridLikeState>>((ref) {
  // Like overrides are the viewer's own; drop them all when the signed-in account changes.
  ref.watch(currentUserSubProvider);
  return GridLikesController(ref);
});

/// Authenticated likers of one comment (like-users sheet). One-shot fetch —
/// the endpoint is capped at 200, unpaginated.
// autoDispose: released when the sheet closes. [audit F-19]
final commentLikeUsersProvider = FutureProvider.autoDispose.family<List<CommentLikeUser>, String>(
    (ref, commentId) => ref.read(postApiProvider).commentLikeUsers(commentId));

// ---- Comments ----

/// Live comment count for a thread: non-deleted comments across all depths (top-level + replies).
/// Mirrors what the server reports in `comment_count`, and tracks the optimistic add/delete edits
/// the controller applies so the detail header and the "Comments (N)" label stay in step.
int countComments(List<Comment> tree) {
  var n = 0;
  for (final c in tree) {
    if (!c.deleted) n++;
    n += countComments(c.replies);
  }
  return n;
}

class CommentsController extends StateNotifier<AsyncValue<List<Comment>>> {
  final Ref ref;
  final int postId;
  CommentsController(this.ref, this.postId) : super(const AsyncValue.loading()) {
    load();
  }

  /// Fetches the thread. Once a thread is on screen it stays there while the fresh copy is
  /// on its way, and stays if the fetch fails: swapping it for a spinner or an error would
  /// shorten the page and throw the reader back up it. Only the first load shows either.
  Future<void> load() async {
    final shown = state.hasValue;
    if (!shown) state = const AsyncValue.loading();
    try {
      final fresh = await ref.read(postApiProvider).comments(postId);
      if (mounted) state = AsyncValue.data(fresh);
    } catch (e, st) {
      if (mounted && !shown) state = AsyncValue.error(e, st);
    }
  }

  // The viewer's own writes in flight, and a count of all of them so far (see
  // [ReactionsController]): a live refetch never overwrites an optimistic edit.
  int _writes = 0;
  int _epoch = 0;
  bool _reloadWanted = false;

  /// Refetch because the thread changed for someone, anywhere (a `post.comments` hint). While
  /// one of the viewer's own writes is in flight it waits: that write's optimistic edit is on
  /// screen, and a copy fetched now might not have it yet.
  Future<void> reloadQuietly() async {
    if (!mounted) return;
    if (_writes > 0) {
      _reloadWanted = true;
      return;
    }
    if (!state.hasValue) return load();
    final epoch = _epoch;
    final List<Comment> fresh;
    try {
      fresh = await ref.read(postApiProvider).comments(postId);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (_writes > 0) {
      _reloadWanted = true;
    } else if (epoch != _epoch) {
      await reloadQuietly();
    } else {
      state = AsyncValue.data(fresh);
    }
  }

  Future<T> _write<T>(Future<T> Function() body) async {
    _writes++;
    _epoch++;
    try {
      return await body();
    } finally {
      _writes--;
      if (_writes == 0 && _reloadWanted) {
        _reloadWanted = false;
        reloadQuietly();
      }
    }
  }

  /// Puts [tree] back after an optimistic edit the server refused, in case the reload that
  /// follows fails too.
  void _restore(List<Comment>? tree) {
    if (tree != null && mounted) state = AsyncValue.data(tree);
  }

  /// Posts a comment. [body] is the wire text, which may carry `<@sqid>` mention
  /// markup; [mentions] are the pairs the composer picked, used only to render
  /// the optimistic copy correctly — without them the tile would flash raw
  /// markup until the reload lands.
  Future<String?> add(String body,
          {String? parentId, List<MentionRef> mentions = const []}) =>
      _write(() => _add(body, parentId: parentId, mentions: mentions));

  Future<String?> _add(String body,
      {String? parentId, List<MentionRef> mentions = const []}) async {
    // Optimistically show the new comment (and bump the count) before the round-trip; `load()`
    // reconciles with the server copy afterwards.
    final cur = state.value;
    if (cur != null) {
      final me = ref.read(authControllerProvider).me?.user;
      final optimistic = Comment(
        id: 'pending-${DateTime.now().microsecondsSinceEpoch}',
        parentId: parentId,
        depth: parentId == null ? 0 : (_depthOf(cur, parentId) ?? 0) + 1,
        // The plain rendering is what every other reader gets; the markup rides
        // alongside so the optimistic tile links exactly like the reloaded one.
        body: plainFromMarkup(body, handles: MentionRef.handlesOf(mentions)),
        bodyMarkup: body,
        mentions: mentions,
        createdAt: DateTime.now(),
        author: me == null ? null : CommentAuthor(handle: me.handle, sqid: me.sub, avatarUrl: me.avatarUrl),
        likeCount: 0,
        likedByMe: false,
        deleted: false,
      );
      state = AsyncValue.data(_withAppended(cur, optimistic, parentId));
    }
    try {
      await ref.read(postApiProvider).addComment(postId, body, parentId: parentId);
      await load();
      return null;
    } on ClubError catch (e) {
      _restore(cur); // drop the optimistic comment
      await load();
      return e.isBlocked ? blockedInteractionMessage : e.describe(appL10n.commentPostFailed);
    } catch (_) {
      _restore(cur);
      await load();
      return appL10n.commentPostFailed;
    }
  }

  Future<void> delete(String commentId) => _write(() => _delete(commentId));

  Future<void> _delete(String commentId) async {
    // Optimistically mark it deleted so the count drops at once; reconcile on reload.
    final cur = state.value;
    if (cur != null) state = AsyncValue.data(_withDeleted(cur, commentId));
    try {
      await ref.read(postApiProvider).deleteComment(commentId);
      await load();
    } catch (_) {
      _restore(cur);
      await load();
    }
  }

  // ---- moderator actions (role-gated UI; the server is the real gate) ----
  // No optimistic edits here: each is a rare, deliberate act — a reload after
  // the round-trip keeps the tombstone/hidden rendering exactly server-true.

  /// Restore a deleted comment. Returns a user-facing message on failure.
  Future<String?> undelete(String commentId) => _modAction(
      () => ref.read(moderationApiProvider).undeleteComment(commentId),
      appL10n.commentRestoreFailed);

  /// Hide/unhide a comment (visible to moderators only while hidden).
  Future<String?> setHiddenByMod(String commentId, bool hidden) => _modAction(
      () => ref.read(moderationApiProvider).setCommentHidden(commentId, hidden),
      hidden ? appL10n.commentHideFailed : appL10n.commentUnhideFailed);

  /// Permanently purge a deleted comment's preserved original text.
  Future<String?> purgeOriginal(String commentId) => _modAction(
      () => ref.read(moderationApiProvider).purgeCommentOriginal(commentId),
      appL10n.commentPurgeFailed);

  Future<String?> _modAction(Future<void> Function() call, String fallback) =>
      _write(() => _runModAction(call, fallback));

  Future<String?> _runModAction(Future<void> Function() call, String fallback) async {
    try {
      await call();
      await load();
      return null;
    } on ClubError catch (e) {
      await load();
      return e.describe(fallback);
    } catch (_) {
      await load();
      return fallback;
    }
  }

  static List<Comment> _withAppended(List<Comment> tree, Comment c, String? parentId) {
    if (parentId == null) return [...tree, c];
    return [
      for (final t in tree)
        t.id == parentId
            ? t.withReplies([...t.replies, c])
            : t.replies.isEmpty
                ? t
                : t.withReplies(_withAppended(t.replies, c, parentId)),
    ];
  }

  /// Depth of the comment with [id] in [tree], or null when it is not there.
  static int? _depthOf(List<Comment> tree, String id, [int depth = 0]) {
    for (final c in tree) {
      if (c.id == id) return depth;
      final d = _depthOf(c.replies, id, depth + 1);
      if (d != null) return d;
    }
    return null;
  }

  static List<Comment> _withDeleted(List<Comment> tree, String id) =>
      [for (final c in tree) c.id == id ? c.markDeleted() : c.withReplies(_withDeleted(c.replies, id))];

  static List<Comment> _withLike(List<Comment> tree, String id, bool liked) => [
        for (final c in tree)
          c.id == id ? c.withLike(liked) : c.withReplies(_withLike(c.replies, id, liked))
      ];

  void _setLike(String id, bool liked) {
    final cur = state.value;
    if (cur != null && mounted) state = AsyncValue.data(_withLike(cur, id, liked));
  }

  /// Flips the viewer's like on [c] at once and tells the server; a refusal flips it back.
  /// The thread is not reloaded. Returns [blockedInteractionMessage] when refused by a
  /// block, else null: other errors stay silent.
  Future<String?> toggleLike(Comment c) => _write(() => _toggleLike(c));

  Future<String?> _toggleLike(Comment c) async {
    final liked = !c.likedByMe;
    _setLike(c.id, liked);
    try {
      final api = ref.read(postApiProvider);
      if (liked) {
        await api.likeComment(c.id);
      } else {
        await api.unlikeComment(c.id);
      }
      return null;
    } on ClubError catch (e) {
      _setLike(c.id, !liked);
      return e.isBlocked ? blockedInteractionMessage : null;
    } catch (_) {
      _setLike(c.id, !liked);
      return null;
    }
  }
}

final commentsProvider =
    StateNotifierProvider.autoDispose.family<CommentsController, AsyncValue<List<Comment>>, int>(
        (ref, postId) => CommentsController(ref, postId)); // [audit F-19]
