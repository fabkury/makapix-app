import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/moderation_providers.dart';
import 'pending_approval_page.dart';
import 'reports_queue_page.dart';

/// The moderator hub reached from the home hamburger menu (moderator-only
/// entry). It hosts the pending-approval queue and, on a server with the mod queue
/// (messages/0020-mod-queue/0001), the reports queue, each with a badge from
/// `moderation-summary`. Future moderation surfaces get tiles here rather than more
/// hamburger entries.
class ModerationHubPage extends ConsumerStatefulWidget {
  const ModerationHubPage({super.key});

  @override
  ConsumerState<ModerationHubPage> createState() => _ModerationHubPageState();
}

class _ModerationHubPageState extends ConsumerState<ModerationHubPage> {
  @override
  void initState() {
    super.initState();
    // Fresh counts every time the hub opens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(moderationSummaryProvider);
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    // Back from a queue: its work changed the counts.
    if (mounted) ref.invalidate(moderationSummaryProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final queue = ref.watch(modQueueEnabledProvider);
    final summary = queue ? ref.watch(moderationSummaryProvider).valueOrNull : null;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.menuModeration)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: _badged(Icons.fact_check_outlined, summary?.pendingPosts),
            title: Text(l10n.pendingTitle),
            subtitle: Text(l10n.modHubPendingSubtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const PendingApprovalPage()),
          ),
          if (queue)
            ListTile(
              leading: _badged(Icons.flag_outlined, summary?.openReports),
              title: Text(l10n.reportsTitle),
              subtitle: Text(l10n.modHubReportsSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(const ReportsQueuePage()),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Text(
              queue ? l10n.modHubNoteQueue : l10n.modHubNote,
              style: const TextStyle(fontSize: 12, color: Colors.white38),
            ),
          ),
        ],
      ),
    );
  }

  Widget _badged(IconData icon, int? count) {
    final ic = Icon(icon);
    if (count == null || count <= 0) return ic;
    return Badge(label: Text(count > 99 ? '99+' : '$count'), child: ic);
  }
}
