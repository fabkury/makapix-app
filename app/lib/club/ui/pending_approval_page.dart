import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../api/moderation_api.dart';
import '../models/club_error.dart';
import '../models/mod_dashboard.dart';
import '../state/api_providers.dart';
import '../state/moderation_providers.dart';
import 'pending_review_page.dart';
import 'widgets/common.dart';

/// The pending-approval queue as its own page: where a `post_pending` notification lands.
/// The same list is the first part of the moderator dashboard's Queue tab.
class PendingApprovalPage extends StatelessWidget {
  const PendingApprovalPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.l10n.pendingTitle)),
        body: const PendingQueueView(),
      );
}

/// What a moderator decides about a pending artwork.
enum PendingAction {
  approve,

  /// Keep it off the public feeds for good (a server with the mod queue).
  decline,

  /// The older second action of a server without the mod queue.
  reject,
}

/// Sends the decisions made in the queue and in the review page. A decision takes its
/// artwork off the screen at once but is sent a few seconds later, so that Undo can take it
/// back; the next decision, or leaving the dashboard, sends it right away.
class PendingDecisions {
  PendingDecisions(this._ref, this._api);
  final Ref _ref;
  final ModerationApi _api;

  static const undoWindow = Duration(seconds: 4);

  _Held? _held;
  bool _disposed = false;

  void _setHandled(int id, bool handled) {
    if (_disposed) return;
    final n = _ref.read(pendingHandledProvider.notifier);
    n.state = handled ? {...n.state, id} : ({...n.state}..remove(id));
  }

  /// Decide [p]. Returns at once; the snack bar offers Undo.
  void decide(BuildContext context, PendingPost p, PendingAction action) {
    flush();
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final title = p.post.title.isEmpty ? l10n.untitled : p.post.title;
    _setHandled(p.id, true);
    final held = _Held(p, action, messenger, l10n);
    _held = held;
    held.timer = Timer(undoWindow, () => _send(held));
    messenger.hideCurrentSnackBar();
    held.snack = messenger.showSnackBar(SnackBar(
      duration: undoWindow,
      content: Text(switch (action) {
        PendingAction.approve => l10n.pendingApproved(title),
        PendingAction.decline => l10n.pendingDeclined(title),
        PendingAction.reject => l10n.pendingRejected,
      }),
      action: SnackBarAction(label: l10n.commonUndo, onPressed: () => _undo(held)),
    ));
  }

  void _undo(_Held held) {
    if (_held != held) return; // already sent
    held.timer?.cancel();
    _held = null;
    _setHandled(held.post.id, false);
  }

  /// Send the decision that is still waiting for its Undo, now.
  void flush() {
    final held = _held;
    if (held == null) return;
    held.timer?.cancel();
    _send(held);
  }

  Future<void> _send(_Held held) async {
    if (_held == held) _held = null;
    // The Undo of a decision that was sent can no longer do anything.
    try {
      held.snack?.close();
    } catch (_) {/* the messenger is gone */}
    final l10n = held.l10n;
    final id = held.post.id;
    try {
      switch (held.action) {
        case PendingAction.approve:
          await _api.setPublicVisibility(id, true);
        case PendingAction.decline:
          await _api.declinePublic(id);
        case PendingAction.reject:
          await _api.setPublicVisibility(id, false);
      }
    } on ClubError catch (e) {
      // Someone else already handled it: it is gone from the queue, which is what was asked.
      final gone = e.status == 404 ||
          e.status == 409 ||
          e.code == 'post_already_public' ||
          e.code == 'post_not_found';
      if (gone && held.action != PendingAction.reject) {
        _say(held, Text(l10n.pendingAlreadyHandled));
      } else {
        _setHandled(id, false);
        _say(held, ClubMessageText(e.describe(_failed(held))));
      }
    } catch (_) {
      _setHandled(id, false);
      _say(held, Text(_failed(held)));
    }
    if (!_disposed) _ref.invalidate(moderationSummaryProvider);
  }

  String _failed(_Held h) => switch (h.action) {
        PendingAction.approve => h.l10n.modApproveFailed,
        PendingAction.decline => h.l10n.pendingDeclineFailed,
        PendingAction.reject => h.l10n.pendingRejectFailed,
      };

  void _say(_Held held, Widget content) {
    try {
      held.messenger.showSnackBar(SnackBar(content: content));
    } catch (_) {/* the messenger is gone */}
  }

  void _dispose() {
    flush();
    _disposed = true;
  }
}

class _Held {
  _Held(this.post, this.action, this.messenger, this.l10n);
  final PendingPost post;
  final PendingAction action;
  final ScaffoldMessengerState messenger;
  final AppLocalizations l10n;
  Timer? timer;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? snack;
}

/// Alive while a queue list or the review page is on screen.
final pendingDecisionsProvider = Provider.autoDispose<PendingDecisions>((ref) {
  final d = PendingDecisions(ref, ref.watch(moderationApiProvider));
  ref.onDispose(d._dispose);
  return d;
});

/// The artworks still to decide: the loaded queue without those decided in this visit.
List<PendingPost> pendingOpenItems(WidgetRef ref) {
  final handled = ref.watch(pendingHandledProvider);
  return [
    for (final p in ref.watch(pendingQueueProvider).items)
      if (!handled.contains(p.id)) p,
  ];
}

/// The pending queue: a summary with the way into the review page, then one card per
/// artwork with what a decision rests on.
class PendingQueueView extends ConsumerWidget {
  const PendingQueueView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(pendingQueueProvider);
    final notifier = ref.read(pendingQueueProvider.notifier);
    final decisions = ref.watch(pendingDecisionsProvider);
    final items = pendingOpenItems(ref);
    final decline = ref.watch(modQueueEnabledProvider);

    Future<void> refresh() async {
      decisions.flush();
      await notifier.refresh();
      ref.read(pendingHandledProvider.notifier).state = const {};
      ref.invalidate(moderationSummaryProvider);
    }

    void review(PendingPost? from) => Navigator.push(context,
        MaterialPageRoute(builder: (_) => PendingReviewPage(startId: from?.id)));

    if (!state.initialized && state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null && items.isEmpty) {
      return ClubErrorRetry(message: state.error!, onRetry: notifier.refresh);
    }
    if (items.isEmpty && state.atEnd) {
      return RefreshIndicator(
        onRefresh: refresh,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
          const SizedBox(height: 120),
          ClubEmpty(message: l10n.pendingEmpty, icon: Icons.fact_check_outlined),
        ]),
      );
    }

    final oldest = state.atEnd && items.isNotEmpty ? items.last.waitingSince : null;
    final count = state.atEnd ? '${items.length}' : '${items.length}+';
    return CenteredContent(
      child: RefreshIndicator(
        onRefresh: refresh,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(12, 10, 12, 16 + MediaQuery.paddingOf(context).bottom),
          itemCount: items.length + 1 + (state.atEnd ? 0 : 1),
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.pendingWaitingCount(count),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (oldest != null)
                        Text(l10n.pendingOldest(timeAgo(oldest)),
                            style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('pending-review'),
                    onPressed: items.isEmpty ? null : () => review(null),
                    icon: const Icon(Icons.rate_review_outlined, size: 18),
                    label: Text(l10n.pendingReviewStart),
                  ),
                ]),
              );
            }
            if (i == items.length + 1) {
              // Also covers "everything loaded was decided but the server has more".
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: OutlinedButton(
                  onPressed: state.loading ? null : notifier.loadMore,
                  child: Text(state.loading ? l10n.commonLoading : l10n.commonLoadMore),
                ),
              );
            }
            final p = items[i - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: PendingCard(
                key: ValueKey('pending-${p.id}'),
                item: p,
                declineLabel: decline ? l10n.pendingDecline : l10n.pendingReject,
                onOpen: () => review(p),
                onApprove: () => decisions.decide(context, p, PendingAction.approve),
                onDecline: () => decisions.decide(
                    context, p, decline ? PendingAction.decline : PendingAction.reject),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// How an artwork reached the server, in words ("Editor, hand-drawn · app"). Null when the
/// server sent nothing about it.
String? modSourceLabel(AppLocalizations l10n, {String? method, String? channel}) {
  if (method == null && channel == null) return null;
  final label = switch (method) {
    'editor_hand_drawn' => l10n.modSourceHandDrawn,
    'editor_import' => l10n.modSourceImport,
    'editor' => l10n.modSourceEditor,
    'external_file' => l10n.modSourceUpload,
    _ => l10n.modSourceUnknown,
  };
  return channel == null ? label : '$label · $channel';
}

enum ModTone { neutral, good, caution, alert, info }

/// A small labeled mark on a moderator row.
class ModChip extends StatelessWidget {
  final String label;
  final ModTone tone;
  final IconData? icon;
  const ModChip(this.label, {super.key, this.tone = ModTone.neutral, this.icon});

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      ModTone.neutral => Colors.white70,
      ModTone.good => const Color(0xFF5BC98C),
      ModTone.caution => const Color(0xFFE0A23B),
      ModTone.alert => const Color(0xFFEF7A70),
      ModTone.info => const Color(0xFF6FB1F5),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 4)],
        // A long mark in a narrow card takes a second line instead of being cut.
        Flexible(
          child: Text(label, style: TextStyle(fontSize: 11.5, color: color, height: 1.3)),
        ),
      ]),
    );
  }
}

/// The marks that tell a moderator who the author is and what is unusual about the post.
List<Widget> pendingSignals(BuildContext context, PendingPost p) {
  final l10n = context.l10n;
  final a = p.author;
  final first = a != null && a.postsPublic == 0 && (a.postsDeclined ?? 0) == 0;
  return [
    if (a?.bannedUntil != null)
      ModChip(l10n.pendingChipBanned, tone: ModTone.alert, icon: Icons.block),
    if (p.newAccount())
      ModChip(l10n.pendingChipNewAccount, tone: ModTone.caution, icon: Icons.fiber_new_outlined),
    if (first) ModChip(l10n.pendingChipFirst, tone: ModTone.caution),
    if (p.replaced)
      ModChip(l10n.pendingChipReplaced, tone: ModTone.info, icon: Icons.swap_horiz),
    if (a?.postsPublic case final n? when n > 0)
      ModChip(l10n.pendingChipApproved(n), tone: ModTone.good, icon: Icons.check),
    if (a?.postsDeclined case final n? when n > 0)
      ModChip(l10n.pendingChipDeclined(n), tone: ModTone.caution),
    if (a?.postsHiddenByMod case final n? when n > 0)
      ModChip(l10n.pendingChipHidden(n), tone: ModTone.alert),
    if (a?.openReports case final n? when n > 0)
      ModChip(l10n.pendingChipReports(n), tone: ModTone.alert, icon: Icons.flag_outlined),
    if (a?.postsPending case final n? when n > 1) ModChip(l10n.pendingChipInQueue(n)),
    if (modSourceLabel(l10n, method: p.creationMethod, channel: p.uploadChannel)
        case final source?)
      ModChip(source),
  ];
}

/// "64×64 · 8 frames · 24 colors".
String pendingFacts(AppLocalizations l10n, PendingPost p) {
  final post = p.post;
  return [
    '${post.width}×${post.height}',
    if (post.frameCount > 1) l10n.historyFrames(post.frameCount),
    if (post.uniqueColors case final c?) l10n.modColors(c),
  ].join(' · ');
}

/// The artwork of a moderator row on the dark ground pixel art is judged on.
class PendingArt extends StatelessWidget {
  final PendingPost item;
  final double size;
  const PendingArt(this.item, {super.key, required this.size});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: size,
          height: size,
          color: Colors.black,
          child: PixelArtImage(
              url: item.post.artUrl,
              frameCount: item.post.frameCount,
              width: item.post.width,
              height: item.post.height),
        ),
      );
}

class PendingCard extends StatelessWidget {
  final PendingPost item;
  final String declineLabel;
  final VoidCallback onOpen;
  final VoidCallback onApprove;
  final VoidCallback onDecline;
  const PendingCard({
    super.key,
    required this.item,
    required this.declineLabel,
    required this.onOpen,
    required this.onApprove,
    required this.onDecline,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final post = item.post;
    final signals = pendingSignals(context, item);
    const muted = TextStyle(fontSize: 12, color: Colors.white60);
    return Material(
      color: const Color(0xFF1B1E22),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PendingArt(item, size: 92),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(post.title.isEmpty ? l10n.untitled : post.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text('@${post.owner.handle}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                  const SizedBox(height: 2),
                  Text(pendingFacts(l10n, item),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                  if (signals.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: signals),
                  ],
                ]),
              ),
              const SizedBox(width: 4),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              const Icon(Icons.schedule, size: 14, color: Colors.white38),
              const SizedBox(width: 4),
              Expanded(
                child: Text(timeAgo(item.waitingSince),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              ),
              TextButton(
                onPressed: onDecline,
                style: TextButton.styleFrom(foregroundColor: const Color(0xFFEF7A70)),
                child: Text(declineLabel),
              ),
              const SizedBox(width: 4),
              FilledButton.tonal(onPressed: onApprove, child: Text(l10n.pendingApprove)),
            ]),
          ]),
        ),
      ),
    );
  }
}
