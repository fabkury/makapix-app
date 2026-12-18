import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../models/comment.dart';
import '../../models/mention_markup.dart';
import '../../models/report.dart';
import '../../state/auth_controller.dart';
import '../../state/post_providers.dart';
import '../../state/publish_providers.dart';
import '../club_account_page.dart';
import '../profile_page.dart';
import '../report_page.dart';
import 'code_point_limit.dart';
import 'common.dart';
import 'mention_field.dart';
import 'mention_text.dart';

/// Threaded comments (comment → reply → reply, depth 0–2) with a composer, likes, and reply.
/// There is one composer: it sits under the thread, and Reply moves it right under the comment
/// being answered, focused; sending or canceling the reply puts it back under the thread.
/// Tap-and-hold (or a right click) on a comment opens its sheet: who liked it, and the
/// comment's actions (messages/0013-comment-actions/).
class CommentsSection extends ConsumerStatefulWidget {
  final int postId;

  /// The comment a notification or a Pulse card is about. Once the thread has loaded, the section scrolls
  /// it into view and tints it for a moment, one time. A comment that is not in the thread
  /// (removed since, or past the loaded page) leaves the view at the top of the section.
  final String? focusCommentId;
  const CommentsSection({super.key, required this.postId, this.focusCommentId});
  @override
  ConsumerState<CommentsSection> createState() => _CommentsSectionState();
}

class _CommentsSectionState extends ConsumerState<CommentsSection> {
  final _field = TextEditingController();
  late final MentionComposer _mentions = MentionComposer(controller: _field);
  final _fieldFocus = FocusNode();
  String? _replyTo;
  String? _replyToHandle;

  /// The comment whose Reply was tapped: the composer opens right under it. Not always
  /// [_replyTo]: a reply at the deepest level goes to the comment's parent.
  String? _replyAnchor;

  /// Keeps the one composer's state (and the keyboard) as it moves between its places.
  final _composerKey = GlobalKey();
  bool _sending = false;

  /// The `@handle ` the app wrote into the composer for a sibling reply, while it may still
  /// be the whole text. Canceling the reply takes it back out only if the member added nothing.
  String? _replyPrefill;

  /// On the tile of [CommentsSection.focusCommentId], when the thread has it.
  final _focusKey = GlobalKey();
  bool _focusHandled = false;
  bool _flash = false;

  /// Only the notification's comment carries the tint widget; the id never changes, so the
  /// tile keeps its shape.
  Widget _flashIf(bool focused, Widget child) =>
      focused ? _CommentFlash(key: _focusKey, active: _flash, child: child) : child;

  /// Runs after the frame that first shows the loaded thread.
  void _revealFocus() {
    if (!mounted) return;
    final target = _focusKey.currentContext;
    if (target != null) setState(() => _flash = true);
    Scrollable.ensureVisible(target ?? context,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        // The comment a little below the top edge, with what it answers still in sight.
        alignment: target != null ? 0.2 : 0);
  }

  /// Starts a reply to [c]. The server refuses a reply below [Comment.maxDepth], so a reply to
  /// a comment at that depth goes under the same parent, next to it, and opens with a mention
  /// of its author (messages/0012-comment-sibling-reply/). No mention when the member answers
  /// their own comment, when the author has no account, or when mentions are off.
  void _startReply(Comment c, {required bool isOwn}) {
    // Reply again on the comment being answered closes the reply.
    if (_replyAnchor == c.id) {
      _cancelReply();
      return;
    }
    final sibling = c.depth >= Comment.maxDepth && c.parentId != null;
    final author = c.author;
    final sqid = author?.sqid;
    final mentionsOn = ref.read(serverConfigProvider).valueOrNull?.mentionsEnabled ?? false;
    setState(() {
      _dropUntouchedPrefill(); // from a sibling reply the member moved on from
      _replyTo = sibling ? c.parentId : c.id;
      _replyAnchor = c.id;
      _replyToHandle = author?.handle ?? context.l10n.commentsGuest;
      final mention = sibling && !isOwn && mentionsOn && sqid != null && sqid.isNotEmpty;
      // Text the member already typed is theirs: the mention never goes on top of it.
      if (mention && _field.text.trim().isEmpty) {
        _mentions.seedFromMarkup(
            '<@$sqid> ', [MentionRef(sqid: sqid, handle: author!.handle)]);
        _replyPrefill = _field.text;
        _field.selection = TextSelection.collapsed(offset: _field.text.length);
      }
    });
    // Once the composer stands under the comment: the cursor in it, the keyboard up, and the
    // composer brought into sight if it opened below the screen's edge.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fieldFocus.requestFocus();
      final box = _composerKey.currentContext;
      if (box != null) {
        Scrollable.ensureVisible(box,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  /// Ends the reply: the composer goes back under the thread. The keyboard closes, so the page
  /// does not follow the composer down and the reader stays at the comment.
  void _cancelReply() {
    _fieldFocus.unfocus();
    setState(() {
      _dropUntouchedPrefill();
      _replyTo = null;
      _replyToHandle = null;
      _replyAnchor = null;
    });
  }

  static bool _inTree(List<Comment> tree, String id) =>
      tree.any((c) => c.id == id || _inTree(c.replies, id));

  void _dropUntouchedPrefill() {
    final prefill = _replyPrefill;
    _replyPrefill = null;
    if (prefill == null || _field.text.trim() != prefill.trim()) return;
    _field.clear();
    _mentions.seedFromMarkup(null, const []);
  }

  @override
  void dispose() {
    _mentions.dispose();
    _fieldFocus.dispose();
    _field.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    // What the user sees is plain `@handle`; the wire carries `<@sqid>` for the
    // handles they actually picked from the candidates list.
    final maxMentions = ref.read(serverConfigProvider).valueOrNull?.maxMentionsPerText ??
        kMaxMentionsPerText;
    final body = _mentions.serialized(maxMentions: maxMentions).trim();
    if (body.isEmpty) return;
    setState(() => _sending = true);
    final wasInline = _replyAnchor != null;
    final picked = [
      for (final p in _mentions.picked) MentionRef(sqid: p.sqid, handle: p.handle),
    ];
    final err = await ref
        .read(commentsProvider(widget.postId).notifier)
        .add(body, parentId: _replyTo, mentions: picked);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (err == null) {
        _field.clear();
        _mentions.seedFromMarkup(null, const []); // drop the picks with the text
        _replyTo = null;
        _replyToHandle = null;
        _replyPrefill = null;
        _replyAnchor = null;
      }
    });
    // A sent reply stays in sight: the composer goes back under the thread without the page
    // following it.
    if (err == null && wasInline) _fieldFocus.unfocus();
    if (err != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(err)));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(commentsProvider(widget.postId));
    final auth = ref.watch(authControllerProvider);
    // Ownership is matched by handle: server comment payloads carry no author
    // sqid (only the optimistic local ones do), and handles are unique.
    final myHandle = auth.me?.user.handle;
    // Report affordance appears once the moderation config key is live (works
    // signed-out); ref.watch so it shows when the config future resolves.
    final canReport = ref.watch(serverConfigProvider).valueOrNull?.moderationEnabled ?? false;
    final canModerate = ref.watch(isModeratorProvider);
    final l10n = context.l10n;
    // The composer opens under the comment being answered while that comment is on screen;
    // if a reload took it away, the reply goes on from under the thread.
    final anchor = _replyAnchor;
    final inlineAt = auth.isSignedIn &&
            anchor != null &&
            _inTree(async.valueOrNull ?? const [], anchor)
        ? anchor
        : null;
    if (!_focusHandled && widget.focusCommentId != null && async.hasValue) {
      _focusHandled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealFocus());
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
              async.maybeWhen(
                  data: (tree) => l10n.commentsTitleCount(countComments(tree)),
                  orElse: () => l10n.commentsTitle),
              style: const TextStyle(fontWeight: FontWeight.bold))),
      async.when(
        loading: () => const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => Padding(
            padding: const EdgeInsets.all(8),
            child: Text(l10n.commentsLoadError, style: const TextStyle(color: Colors.white54))),
        data: (tree) => tree.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(12),
                child: Text(l10n.commentsEmpty, style: const TextStyle(color: Colors.white38)))
            : Column(children: [
                for (final c in tree)
                  _tile(c, myHandle, canReport, canModerate, depth: 0, composerAt: inlineAt)
              ]),
      ),
      const SizedBox(height: 8),
      if (!auth.isSignedIn)
        _signInRow()
      else if (inlineAt == null)
        _composer(),
    ]);
  }

  Widget _signInRow() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: OutlinedButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ClubAccountPage())),
          icon: const Icon(Icons.login),
          label: Text(context.l10n.commentsSignIn),
        ),
      );

  Widget _composer() => KeyedSubtree(
      key: _composerKey,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_replyToHandle != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Expanded(
                child: Text(context.l10n.commentsReplyingTo(_replyToHandle!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white54)),
              ),
              IconButton(
                iconSize: 16,
                onPressed: _cancelReply,
                icon: const Icon(Icons.close),
              ),
            ]),
          ),
        Row(children: [
          Expanded(
            child: MentionField(
              composer: _mentions,
              focusNode: _fieldFocus,
              postId: widget.postId,
              enabled: ref.watch(serverConfigProvider).valueOrNull?.mentionsEnabled ?? false,
              maxMentions: ref.watch(serverConfigProvider).valueOrNull?.maxMentionsPerText ??
                  kMaxMentionsPerText,
              child: TextField(
                controller: _field,
                focusNode: _fieldFocus,
                minLines: 1,
                maxLines: 4,
                inputFormatters: const [CodePointLimitFormatter(kCommentMaxCodePoints)],
                decoration: InputDecoration(
                    hintText: context.l10n.commentsHint,
                    border: const OutlineInputBorder(),
                    counterText: ''),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _sending
              ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : IconButton(onPressed: _send, icon: const Icon(Icons.send)),
        ]),
      ]));

  // Open a comment author's profile (no-op for anonymous authors, whose
  // `author_public_sqid` is null).
  void _openAuthor(CommentAuthor? author) {
    final sqid = author?.sqid;
    if (sqid == null || sqid.isEmpty) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => ProfilePage(sqid: sqid)));
  }

  Widget _tile(Comment c, String? myHandle, bool canReport, bool canModerate,
      {required int depth, String? composerAt}) {
    final isOwn = myHandle != null && c.author?.handle == myHandle;
    final notifier = ref.read(commentsProvider(widget.postId).notifier);
    final l10n = context.l10n;
    // Only moderators ever receive hidden comments — render them dimmed with a
    // "hidden" chip so the mod sees what the public does not.
    Widget dimIfHidden(Widget child) =>
        c.hiddenByMod ? Opacity(opacity: 0.45, child: child) : child;
    // The whole comment answers tap-and-hold, and a right click on desktop. A deleted comment
    // has no likers to list and nothing to copy, so only a moderator gets its sheet.
    final VoidCallback? openSheet = !c.deleted || canModerate
        ? () => _showCommentSheet(c,
            isOwn: isOwn, canReport: canReport, canModerate: canModerate)
        : null;
    final focused = c.id == widget.focusCommentId;
    return Padding(
      padding: EdgeInsets.only(left: depth * 20.0, top: 6, bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _flashIf(
          focused,
          GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: openSheet,
          onSecondaryTap: openSheet,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          dimIfHidden(GestureDetector(
            onTap: () => _openAuthor(c.author),
            child: HandleAvatar(url: c.author?.avatarUrl, handle: c.author?.handle ?? '?', radius: 12),
          )),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                // A 32-letter CJK handle is wider than a phone: it gives way, not the time.
                Flexible(
                  child: dimIfHidden(GestureDetector(
                    onTap: () => _openAuthor(c.author),
                    child: Text(c.author?.handle ?? l10n.commentsGuest,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  )),
                ),
                const SizedBox(width: 6),
                Text(timeAgo(c.createdAt), style: const TextStyle(fontSize: 11, color: Colors.white38)),
                if (c.hiddenByMod) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(l10n.commentsHiddenChip,
                        style: const TextStyle(fontSize: 10, color: Colors.redAccent)),
                  ),
                ],
              ]),
              dimIfHidden(c.deleted
                  ? Text(c.deletedByMod ? l10n.commentsDeletedByMod : l10n.commentsDeleted,
                      style: const TextStyle(fontSize: 13, color: Colors.white38))
                  : MentionText(
                      markup: c.bodyMarkup,
                      plain: c.body,
                      mentions: c.mentions,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                    )),
              // Report, Delete and the moderator actions live in the comment's sheet.
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                _miniBtn(c.likedByMe ? Icons.favorite : Icons.favorite_border,
                    c.likeCount > 0 ? '${c.likeCount}' : l10n.commentsLike,
                    onTap: () async {
                      final err = await notifier.toggleLike(c);
                      if (err != null && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(err)));
                      }
                    },
                    onLongPress: openSheet,
                    active: c.likedByMe),
                _miniBtn(Icons.reply, l10n.commentsReply,
                    onTap: () => _startReply(c, isOwn: isOwn), onLongPress: openSheet),
              ]),
            ]),
          ),
        ]))),
        // The composer, when this is the comment being answered: indented where the reply
        // will stand, or level with the comment for a sibling reply at the deepest level.
        if (composerAt == c.id)
          Padding(
            padding: EdgeInsets.only(left: _replyTo == c.id ? (depth + 1) * 20.0 : 0, top: 6),
            child: _composer(),
          ),
        for (final r in c.replies)
          _tile(r, myHandle, canReport, canModerate, depth: depth + 1, composerAt: composerAt),
      ]),
    );
  }

  // ---- moderator comment actions, opened from the comment's sheet ----

  void _toast(String? message) {
    if (message != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(message)));
    }
  }

  Future<void> _modDelete(Comment c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        // Scrolls on a small phone with a large font, where the explanation is taller than the dialog.
        scrollable: true,
        title: Text(ctx.l10n.commentsModDeleteTitle),
        content: Text(ctx.l10n.commentsModDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonDelete)),
        ],
      ),
    );
    if (yes != true) return;
    // The regular delete endpoint: the server detects the moderator case.
    await ref.read(commentsProvider(widget.postId).notifier).delete(c.id);
  }

  Future<void> _modUndelete(Comment c) async {
    _toast(await ref.read(commentsProvider(widget.postId).notifier).undelete(c.id));
  }

  Future<void> _modSetHidden(Comment c, bool hidden) async {
    _toast(await ref
        .read(commentsProvider(widget.postId).notifier)
        .setHiddenByMod(c.id, hidden));
  }

  /// Irreversible: two-step confirmation before discarding the preserved text.
  Future<void> _modPurge(Comment c) async {
    final first = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.commentsPurgeTitle),
        content: Text(ctx.l10n.commentsPurgeBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commentsPurge)),
        ],
      ),
    );
    if (first != true || !mounted) return;
    final second = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.commentsPurgeFinalTitle),
        content: Text(ctx.l10n.commentsPurgeFinalBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commentsPurgeKeep)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.commentsPurgeForever),
          ),
        ],
      ),
    );
    if (second != true || !mounted) return;
    final purged = context.l10n.commentsPurged;
    final err = await ref.read(commentsProvider(widget.postId).notifier).purgeOriginal(c.id);
    _toast(err ?? purged);
  }

  Widget _miniBtn(IconData icon, String label,
          {required VoidCallback onTap, VoidCallback? onLongPress, bool active = false}) =>
      TextButton.icon(
        onPressed: onTap,
        onLongPress: onLongPress,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(0, 30),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(icon, size: 14, color: active ? Colors.redAccent : Colors.white54),
        label: Text(label, style: TextStyle(fontSize: 11, color: active ? Colors.redAccent : Colors.white54)),
      );

  /// The comment's sheet: who liked it on top, the comment's actions under the list. The
  /// actions stay in place while the list scrolls.
  void _showCommentSheet(Comment c,
      {required bool isOwn, required bool canReport, required bool canModerate}) {
    final signedIn = ref.read(authControllerProvider).isSignedIn;
    var modOpen = false;
    showAppSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true, // a long list of likers may use the height it needs
      builder: (ctx) => SafeArea(
        child: StatefulBuilder(builder: (ctx, setSheet) {
          final l10n = ctx.l10n;
          Widget action(IconData icon, String label, VoidCallback onTap, {Color? color}) =>
              ListTile(
                dense: true,
                leading: Icon(icon, size: 20, color: color),
                title: Text(label, style: TextStyle(fontSize: 14, color: color)),
                onTap: () {
                  Navigator.pop(ctx);
                  onTap();
                },
              );
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: _likers(ctx, c, signedIn: signedIn)),
            const Divider(height: 1),
            if (!modOpen) ...[
              if (!c.deleted) action(Icons.copy, l10n.commentsCopy, () => _copyComment(c)),
              if (canReport && !isOwn && !c.deleted)
                action(
                    Icons.flag_outlined,
                    l10n.commonReport,
                    () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ReportPage(target: ReportTarget.comment(c))))),
              if (isOwn && !c.deleted)
                action(Icons.delete_outline, l10n.commonDelete,
                    () => ref.read(commentsProvider(widget.postId).notifier).delete(c.id)),
              // Role-gated; the server is the real gate.
              if (canModerate)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.shield_outlined, size: 20),
                  title: Text(l10n.commentsModChip, style: const TextStyle(fontSize: 14)),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: () => setSheet(() => modOpen = true),
                ),
            ] else ...[
              // Own comments have the plain Delete; the moderator delete is for other
              // people's comments (it writes the moderator tombstone).
              if (!c.deleted && !isOwn)
                action(Icons.delete_outline, l10n.commentsModDelete, () => _modDelete(c)),
              if (c.deleted)
                action(Icons.restore, l10n.commentsModUndelete, () => _modUndelete(c)),
              if (!c.deleted)
                action(
                    c.hiddenByMod ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    c.hiddenByMod ? l10n.commonUnhide : l10n.commonHide,
                    () => _modSetHidden(c, !c.hiddenByMod)),
              if (c.deleted)
                action(Icons.delete_forever_outlined, l10n.commentsModPurge, () => _modPurge(c),
                    color: Colors.redAccent),
            ],
          ]);
        }),
      ),
    );
  }

  /// When a like was given, as the website shows it (messages/0013-comment-actions/0004):
  /// relative for the first 24 hours, the exact date and time after that, and the exact
  /// date and time always on hover or tap-and-hold.
  Widget? _likeTime(BuildContext ctx, DateTime? at) {
    if (at == null) return null;
    final exact = DateFormat.yMMMd(ctx.l10n.localeName).add_jm().format(at.toLocal());
    final recent = DateTime.now().toUtc().difference(at.toUtc()) < const Duration(hours: 24);
    return Tooltip(
      message: exact,
      child: Text(recent ? timeAgo(at) : exact,
          style: const TextStyle(fontSize: 11, color: Colors.white38)),
    );
  }

  Future<void> _copyComment(Comment c) async {
    final copied = context.l10n.commentsCopied;
    await Clipboard.setData(ClipboardData(text: c.body));
    _toast(copied);
  }

  /// Who liked the comment (`GET /post/comments/{id}/like-users`). The server answers
  /// signed-in members only, so a signed-out visitor gets a hint and no request. The list
  /// leaves out likers the viewer has a block with, so it may be shorter than the count.
  Widget _likers(BuildContext ctx, Comment c, {required bool signedIn}) {
    Widget note(String text) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Text(text,
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54)),
        );
    if (!signedIn) return note(ctx.l10n.commentsLikesSignIn);
    // A deleted comment's payload may not carry its count: ask the server for those.
    if (c.likeCount == 0 && !c.deleted) return note(ctx.l10n.commentsLikesEmpty);
    return Consumer(builder: (ctx, ref, _) {
      final async = ref.watch(commentLikeUsersProvider(c.id));
      return async.when(
        loading: () =>
            const SizedBox(height: 96, child: Center(child: CircularProgressIndicator())),
        error: (_, _) => note(ctx.l10n.commentsLikesLoadError),
        data: (users) => users.isEmpty
            // Liked, but every liker is out of the viewer's sight: say nothing.
            ? (c.likeCount > 0 ? const SizedBox.shrink() : note(ctx.l10n.commentsLikesEmpty))
            // The header stays in place while the list scrolls under it.
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(ctx.l10n.commentsLikesTitle,
                        style: const TextStyle(fontSize: 13, color: Colors.white54)),
                  ),
                ),
                Flexible(
                    child: ListView.builder(
                shrinkWrap: true,
                itemCount: users.length,
                itemBuilder: (ctx, i) {
                  final u = users[i];
                  final canOpen = u.sqid != null && u.sqid!.isNotEmpty;
                  return ListTile(
                    leading: HandleAvatar(url: u.avatarUrl, handle: u.handle, radius: 16),
                    title: Text('@${u.handle}', style: const TextStyle(fontSize: 14)),
                    trailing: _likeTime(ctx, u.likedAt),
                    onTap: canOpen
                        ? () {
                            Navigator.pop(ctx);
                            Navigator.push(context,
                                MaterialPageRoute(builder: (_) => ProfilePage(sqid: u.sqid!)));
                          }
                        : null,
                  );
                },
              )),
              ]),
      );
    });
  }
}
/// The tint a comment gets when a notification brought the member to it: it holds for a
/// second, then fades, once. Painted past the comment's own bounds, so nothing moves.
class _CommentFlash extends StatefulWidget {
  final bool active;
  final Widget child;
  const _CommentFlash({super.key, required this.active, required this.child});
  @override
  State<_CommentFlash> createState() => _CommentFlashState();
}

class _CommentFlashState extends State<_CommentFlash> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2500));
    // Full for the first 40%, then down to nothing.
    _opacity = Tween(begin: 1.0, end: 0.0)
        .animate(CurvedAnimation(parent: _c, curve: const Interval(0.4, 1, curve: Curves.easeOut)));
  }

  @override
  void didUpdateWidget(_CommentFlash old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    final tint = Theme.of(context).colorScheme.primary.withValues(alpha: 0.22);
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: -6,
        right: -6,
        top: -3,
        bottom: -3,
        child: IgnorePointer(
          child: FadeTransition(
            opacity: _opacity,
            child: DecoratedBox(
                decoration:
                    BoxDecoration(color: tint, borderRadius: BorderRadius.circular(8))),
          ),
        ),
      ),
      widget.child,
    ]);
  }
}
