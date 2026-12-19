import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/club_error.dart';
import '../models/mod_dashboard.dart';
import '../state/api_providers.dart';
import '../state/moderation_providers.dart';
import 'artwork_detail_page.dart';
import 'pending_approval_page.dart';
import 'profile_page.dart';
import 'user_management_page.dart';
import 'widgets/common.dart';

/// The pending queue one artwork at a time: the artwork large, its author and facts under
/// it, and two buttons. A decision brings the next artwork; Undo takes the last one back.
class PendingReviewPage extends ConsumerStatefulWidget {
  /// The artwork to start at; the newest when null or no longer in the queue.
  final int? startId;
  const PendingReviewPage({super.key, this.startId});

  @override
  ConsumerState<PendingReviewPage> createState() => _PendingReviewPageState();
}

enum _Menu { artwork, profile, manage, trust }

class _PendingReviewPageState extends ConsumerState<PendingReviewPage> {
  /// The artwork on screen, kept by id: the list under it changes with every decision.
  int? _id;
  int _index = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _id = widget.startId;
  }

  /// Where the artwork on screen is in [items]; when it left the list (decided, undone
  /// elsewhere), the one that took its place.
  int _locate(List<PendingPost> items) {
    final at = items.indexWhere((p) => p.id == _id);
    if (at >= 0) return _index = at;
    return _index = items.isEmpty ? 0 : math.min(_index, items.length - 1);
  }

  void _go(List<PendingPost> items, int to) {
    if (to < 0 || to >= items.length) return;
    setState(() {
      _index = to;
      _id = items[to].id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(pendingQueueProvider);
    final decisions = ref.watch(pendingDecisionsProvider);
    final items = pendingOpenItems(ref);
    final decline = ref.watch(modQueueEnabledProvider);

    final at = _locate(items);
    final current = items.isEmpty ? null : items[at];
    _id = current?.id;
    // Near the end of what is loaded: fetch the next page before it is needed.
    if (!state.atEnd && !state.loading && at >= items.length - 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(pendingQueueProvider.notifier).loadMore();
      });
    }

    final Widget body;
    if (current == null) {
      body = state.loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.task_alt, size: 56, color: Color(0xFF5BC98C)),
                const SizedBox(height: 12),
                Text(l10n.reviewAllDone, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: () => Navigator.pop(context), child: Text(l10n.commonDone)),
              ]),
            );
    } else {
      body = AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: _ReviewBody(key: ValueKey(current.id), item: current),
      );
    }

    final left = state.atEnd ? '${items.length}' : '${items.length}+';
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n.reviewTitle),
          if (current != null)
            Text(l10n.pendingWaitingCount(left),
                style: const TextStyle(fontSize: 12, color: Colors.white60)),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.navigate_before),
            tooltip: l10n.reviewPrevious,
            onPressed: current != null && at > 0 ? () => _go(items, at - 1) : null,
          ),
          IconButton(
            icon: const Icon(Icons.navigate_next),
            tooltip: l10n.commonSkip,
            onPressed:
                current != null && at < items.length - 1 ? () => _go(items, at + 1) : null,
          ),
          if (current != null)
            PopupMenuButton<_Menu>(
              tooltip: l10n.commonMoreActions,
              onSelected: (m) => _menu(m, current),
              itemBuilder: (_) => [
                PopupMenuItem(value: _Menu.artwork, child: Text(l10n.reviewOpenArtwork)),
                PopupMenuItem(value: _Menu.profile, child: Text(l10n.reviewOpenProfile)),
                PopupMenuItem(value: _Menu.manage, child: Text(l10n.profileMenuManage)),
                const PopupMenuDivider(),
                PopupMenuItem(value: _Menu.trust, child: Text(l10n.reviewApproveTrust)),
              ],
            ),
        ],
      ),
      body: body,
      bottomNavigationBar: current == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: CenteredContent(
                  child: Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('review-decline'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFEF7A70),
                          minimumSize: const Size.fromHeight(52),
                        ),
                        onPressed: _busy
                            ? null
                            : () => decisions.decide(context, current,
                                decline ? PendingAction.decline : PendingAction.reject),
                        icon: Icon(decline ? Icons.public_off_outlined : Icons.cancel_outlined),
                        label: Text(decline ? l10n.pendingDecline : l10n.pendingReject),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('review-approve'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: _busy
                            ? null
                            : () => decisions.decide(context, current, PendingAction.approve),
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(l10n.pendingApprove),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }

  void _menu(_Menu m, PendingPost p) {
    final owner = p.post.owner;
    switch (m) {
      case _Menu.artwork:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => ArtworkDetailPage(sqid: p.post.sqid)));
      case _Menu.profile:
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => ProfilePage(sqid: owner.sqid)));
      case _Menu.manage:
        Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => UserManagementPage(sqid: owner.sqid, handle: owner.handle)));
      case _Menu.trust:
        _approveAndTrust(p);
    }
  }

  /// Approve this artwork and let the author's later ones skip the queue. Confirmed first
  /// and sent at once: there is no Undo for it (trust is revoked in User Management).
  Future<void> _approveAndTrust(PendingPost p) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final handle = p.post.owner.handle;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.reviewTrustTitle(handle)),
        content: Text(l10n.reviewTrustBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.reviewTrustConfirm)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    ref.read(pendingDecisionsProvider).flush();
    setState(() => _busy = true);
    final api = ref.read(moderationApiProvider);
    try {
      await api.setUserTrusted(p.post.owner.sqid, true);
      try {
        await api.setPublicVisibility(p.id, true);
      } on ClubError catch (e) {
        if (e.status != 404 && e.status != 409) rethrow; // already public: fine
      }
      if (!mounted) return;
      final handled = ref.read(pendingHandledProvider.notifier);
      handled.state = {...handled.state, p.id};
      ref.invalidate(moderationSummaryProvider);
      messenger.showSnackBar(SnackBar(content: Text(l10n.umdTrustGranted(handle))));
    } on ClubError catch (e) {
      messenger
          .showSnackBar(SnackBar(content: ClubMessageText(e.describe(l10n.umdTrustFailed))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.umdTrustFailed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _ReviewBody extends StatelessWidget {
  final PendingPost item;
  const _ReviewBody({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final post = item.post;
    final owner = post.owner;
    final signals = pendingSignals(context, item);
    final description = post.description?.trim() ?? '';
    final file = post.nativeFile;
    const muted = TextStyle(fontSize: 12.5, color: Colors.white60);
    final facts = [
      pendingFacts(l10n, item),
      if (post.totalDurationMs case final ms? when post.frameCount > 1)
        formatDurationSeconds(ms),
      if (file != null) '${file.format.toUpperCase()} ${formatFileSize(file.fileBytes)}',
    ].join(' · ');
    return LayoutBuilder(builder: (context, box) {
      // The artwork gets a square as wide as the page, but never more than half its height.
      final side = math.min(math.min(box.maxWidth, kContentMaxWidth) - 24, box.maxHeight * 0.5);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
        child: CenteredContent(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Semantics(
                button: true,
                label: l10n.reviewOpenArtwork,
                child: GestureDetector(
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => ArtworkDetailPage(sqid: post.sqid))),
                  child: PendingArt(item, size: math.max(120, side)),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(post.title.isEmpty ? l10n.untitled : post.title,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(facts, style: muted),
            const SizedBox(height: 2),
            Row(children: [
              const Icon(Icons.schedule, size: 14, color: Colors.white38),
              const SizedBox(width: 4),
              Expanded(
                  child: Text(l10n.reviewWaiting(timeAgo(item.waitingSince)), style: muted)),
            ]),
            const SizedBox(height: 12),
            Material(
              color: const Color(0xFF1B1E22),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => ProfilePage(sqid: owner.sqid))),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      HandleAvatar(url: owner.avatarUrl, handle: owner.handle, radius: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('@${owner.handle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                              [
                                if (item.authorSince != null)
                                  l10n.reviewAccountAge(timeAgo(item.authorSince)),
                                l10n.searchUserReputation(owner.reputation),
                              ].join(' · '),
                              style: muted),
                        ]),
                      ),
                      const Icon(Icons.chevron_right, size: 20, color: Colors.white38),
                    ]),
                    if (signals.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(spacing: 6, runSpacing: 6, children: signals),
                    ],
                  ]),
                ),
              ),
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(description),
            ],
            if (post.hashtags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text([for (final t in post.hashtags) '#$t'].join('  '),
                  style: TextStyle(color: Theme.of(context).colorScheme.primary)),
            ],
          ]),
        ),
      );
    });
  }
}
