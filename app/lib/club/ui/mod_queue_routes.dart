import 'package:flutter/widgets.dart';

import 'pending_approval_page.dart';
import 'reports_queue_page.dart';

/// Where a tap on a moderator notification goes, in the inbox and from a push
/// (messages/0020-mod-queue/0001 §6.5): `post_pending` opens the pending-approval queue and
/// `new_report` the reports queue. Null for every other type, and for `new_report` on a
/// server without the mod queue (the tap then opens the reported post, as before).
/// `post_pending` itself only exists on a server with the queue.
Widget? modQueueDestination(String? type, {required bool isModerator, required bool modQueue}) {
  if (!isModerator) return null;
  if (type == 'post_pending') return const PendingApprovalPage();
  if (type == 'new_report' && modQueue) return const ReportsQueuePage();
  return null;
}
