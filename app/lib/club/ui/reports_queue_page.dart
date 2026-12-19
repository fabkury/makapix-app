import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/club_error.dart';
import '../models/mod_report.dart';
import '../models/safety_copy.dart';
import '../models/server_config.dart' show ReportReason;
import '../state/api_providers.dart';
import '../state/moderation_providers.dart';
import '../state/publish_providers.dart' show serverConfigProvider;
import 'artwork_detail_page.dart';
import 'profile_page.dart';
import 'widgets/common.dart';

/// The open reports (messages/0020-mod-queue/0001 §3), one row per report as the server
/// lists them. Each row shows what was reported, the reason, the reporter and their note,
/// and the actions valid for its target type; resolving a row applies its action on the
/// server and drops the row. Reached from the moderation hub, a `new_report` notification,
/// or its push. Only shown when the server has `mod_queue`.
class ReportsQueuePage extends StatelessWidget {
  const ReportsQueuePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.l10n.reportsTitle)),
        body: const ReportsQueueView(),
      );
}

/// The reports list without a page around it: the body of [ReportsQueuePage] and the second
/// part of the moderator dashboard's Queue tab.
class ReportsQueueView extends ConsumerStatefulWidget {
  const ReportsQueueView({super.key});

  @override
  ConsumerState<ReportsQueueView> createState() => _ReportsQueueViewState();
}

class _ReportsQueueViewState extends ConsumerState<ReportsQueueView> {
  /// Reports resolved (by us or, per a 409, by someone else) this visit: dropped from the
  /// display without refetching, as the pending-approval page does.
  final Set<String> _handled = {};

  /// The report whose action is on its way to the server: its buttons are disabled.
  String? _busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(openReportsProvider);
    final notifier = ref.read(openReportsProvider.notifier);
    final reasons = ref.watch(serverConfigProvider).valueOrNull?.moderation?.reportReasons;
    final items = [for (final r in state.items) if (!_handled.contains(r.id)) r];

    final Widget body;
    if (!state.initialized && state.loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (state.error != null && items.isEmpty) {
      body = ClubErrorRetry(message: state.error!, onRetry: notifier.refresh);
    } else if (items.isEmpty && state.atEnd) {
      body = RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
          const SizedBox(height: 120),
          ClubEmpty(message: l10n.reportsEmpty, icon: Icons.flag_outlined),
        ]),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _refresh,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: items.length + (state.atEnd ? 0 : 1),
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) {
            if (i == items.length) {
              return Padding(
                padding: const EdgeInsets.all(12),
                child: OutlinedButton(
                  onPressed: state.loading ? null : notifier.loadMore,
                  child: Text(state.loading ? l10n.commonLoading : l10n.commonLoadMore),
                ),
              );
            }
            return _ReportRow(
              report: items[i],
              reasons: reasons,
              busy: _busy == items[i].id,
              onAction: (a) => _resolve(items[i], a),
            );
          },
        ),
      );
    }

    return CenteredContent(child: body);
  }

  Future<void> _refresh() async {
    _handled.clear();
    ref.invalidate(moderationSummaryProvider);
    await ref.read(openReportsProvider.notifier).refresh();
  }

  void _drop(ModReport r) {
    if (!mounted) return;
    setState(() => _handled.add(r.id));
    ref.invalidate(moderationSummaryProvider);
  }

  Future<void> _resolve(ModReport r, ReportAction action) async {
    if (_busy != null) return;
    if (action.confirms && !await _confirm(r, action)) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _busy = r.id);
    try {
      await ref.read(moderationApiProvider).resolveReport(r.id, action);
      _drop(r);
      messenger.showSnackBar(SnackBar(
          content: Text(action == ReportAction.none
              ? l10n.reportDismissedToast
              : l10n.reportResolvedToast)));
    } on ClubError catch (e) {
      if (e.status == 409 || e.code == 'report_already_resolved') {
        _drop(r);
        messenger.showSnackBar(SnackBar(content: Text(l10n.reportAlreadyResolved)));
      } else if (e.status == 404 && action != ReportAction.none) {
        // The target is gone (§3.2): only a dismissal can close this report now.
        messenger.showSnackBar(SnackBar(content: Text(l10n.reportTargetGoneDismiss)));
      } else {
        messenger.showSnackBar(
            SnackBar(content: ClubMessageText(e.describe(l10n.reportResolveFailed))));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.reportResolveFailed)));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<bool> _confirm(ModReport r, ReportAction action) async {
    final l10n = context.l10n;
    final String body;
    if (action == ReportAction.ban) {
      body = l10n.reportConfirmBan(r.target?.userHandle ?? r.targetId);
    } else if (r.targetType == 'comment') {
      body = l10n.reportConfirmTakeDownComment;
    } else {
      body = l10n.reportConfirmTakeDownPost;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(reportActionLabel(l10n, action, r.targetType)),
          ),
        ],
      ),
    );
    return ok == true;
  }
}

/// A report action's button label: Hide reads "Hide profile" on a member.
String reportActionLabel(AppLocalizations l10n, ReportAction a, String targetType) => switch (a) {
      ReportAction.none => l10n.reportActionDismiss,
      ReportAction.hide =>
        targetType == 'user' ? l10n.reportActionHideProfile : l10n.reportActionHide,
      ReportAction.takeDown => l10n.reportActionTakeDown,
      ReportAction.ban => l10n.reportActionBan,
    };

class _ReportRow extends StatelessWidget {
  final ModReport report;
  final List<ReportReason>? reasons;
  final bool busy;
  final ValueChanged<ReportAction> onAction;

  const _ReportRow({
    required this.report,
    required this.reasons,
    required this.busy,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = report;
    final t = r.target;
    final muted = Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60);

    // What was reported: a thumbnail, a headline and a line under it. Tapping opens it.
    Widget? thumb;
    String headline;
    String? subline;
    VoidCallback? open;
    final kind = switch (r.targetType) {
      'post' => l10n.reportKindPost,
      'comment' => l10n.reportKindComment,
      'user' => l10n.reportKindMember,
      _ => r.targetType,
    };
    if (t == null) {
      headline = l10n.reportTargetGone;
    } else if (r.targetType == 'user') {
      final handle = t.userHandle ?? r.targetId;
      thumb = HandleAvatar(url: t.userAvatarUrl, handle: handle, radius: 24);
      headline = '@$handle';
      final sqid = t.userSqid ?? r.targetId;
      open = () => Navigator.push(
          context, MaterialPageRoute(builder: (_) => ProfilePage(sqid: sqid)));
    } else {
      final title = (t.postTitle ?? '').isEmpty ? l10n.untitled : t.postTitle!;
      if (t.postArtUrl != null) {
        thumb = ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(width: 48, height: 48, child: PixelArtImage(url: t.postArtUrl!)),
        );
      }
      if (r.targetType == 'comment') {
        headline = t.commentBody ?? l10n.reportKindComment;
        subline = l10n.reportOnArtwork(title);
      } else {
        headline = title;
        subline = t.postOwnerHandle == null ? null : '@${t.postOwnerHandle}';
      }
      final sqid = t.postSqid;
      if (sqid != null) {
        final commentId = r.targetType == 'comment' ? r.targetId : null;
        open = () => Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => ArtworkDetailPage(sqid: sqid, focusCommentId: commentId)));
      }
    }

    final reason = reportReasonLabel(r.reasonCode, reasons: reasons) ?? r.reasonCode;
    final reporter = r.reporterHandle == null
        ? l10n.reportReportedByGuest
        : l10n.reportReportedBy(r.reporterHandle!);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: open,
          borderRadius: BorderRadius.circular(6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (thumb != null) ...[thumb, const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(kind.toUpperCase(),
                    style: muted?.copyWith(fontSize: 10, letterSpacing: 0.8)),
                const SizedBox(height: 2),
                Text(headline,
                    maxLines: r.targetType == 'comment' || t == null ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontStyle: r.targetType == 'comment' && t != null
                            ? FontStyle.italic
                            : FontStyle.normal)),
                if (subline != null)
                  Text(subline, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(reason, style: const TextStyle(fontSize: 12, color: Colors.redAccent)),
          ),
          Text('$reporter  ·  ${timeAgo(r.createdAt)}', style: muted),
        ]),
        if (r.notes != null) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(r.notes!, style: const TextStyle(fontSize: 13)),
          ),
        ],
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final a in r.actions)
            a == ReportAction.none
                ? OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 14)),
                    onPressed: busy ? null : () => onAction(a),
                    child: Text(reportActionLabel(l10n, a, r.targetType)),
                  )
                : FilledButton.tonal(
                    style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        foregroundColor: a.confirms ? Colors.redAccent : null,
                        backgroundColor:
                            a.confirms ? Colors.redAccent.withValues(alpha: 0.14) : null),
                    onPressed: busy ? null : () => onAction(a),
                    child: Text(reportActionLabel(l10n, a, r.targetType)),
                  ),
        ]),
      ]),
    );
  }
}
