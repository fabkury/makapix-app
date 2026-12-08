import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/mod_report.dart';
import '../models/post.dart';
import '../models/umd.dart';
import 'api_providers.dart';
import 'auth_controller.dart';
import 'paged.dart';
import 'publish_providers.dart' show serverConfigProvider;

/// The UMD payload for one user (moderator-only; the page invalidates this
/// after every action so the UI stays server-true).
// autoDispose: released when the User Management page closes.
final umdUserProvider = FutureProvider.autoDispose.family<UmdUserData, String>((ref, sqid) {
  // Account switches must not leak one moderator session's view into another.
  ref.watch(currentUserSubProvider);
  return ref.watch(moderationApiProvider).getUserManagement(sqid);
});

/// Posts awaiting public-visibility approval (`GET /admin/pending-approval`,
/// newest first). Only instantiated for moderators (UI gate).
// autoDispose: released when the queue page closes.
final pendingApprovalProvider =
    StateNotifierProvider.autoDispose<PagedNotifier<Post>, PagedState<Post>>((ref) {
  ref.watch(currentUserSubProvider);
  final api = ref.watch(moderationApiProvider);
  final n = PagedNotifier<Post>((cursor) => api.pendingApproval(cursor: cursor));
  n.loadInitial();
  return n;
});

/// Whether this member gets the moderator queues (messages/0020-mod-queue/0001): a
/// moderator, on a server whose `GET /config` says `moderation.mod_queue: true`.
final modQueueEnabledProvider = Provider.autoDispose<bool>((ref) {
  if (!ref.watch(isModeratorProvider)) return false;
  return ref.watch(serverConfigProvider).valueOrNull?.modQueueEnabled ?? false;
});

/// The open reports (`GET /report?status=open`, newest first). Only for moderators on a
/// server with `mod_queue`. autoDispose: released when the reports page closes.
final openReportsProvider =
    StateNotifierProvider.autoDispose<PagedNotifier<ModReport>, PagedState<ModReport>>((ref) {
  ref.watch(currentUserSubProvider);
  final api = ref.watch(moderationApiProvider);
  final n = PagedNotifier<ModReport>((cursor) => api.openReports(cursor: cursor));
  n.loadInitial();
  return n;
});

/// The hub badges (`GET /admin/moderation-summary`). Null until it loads, or on failure
/// (the tiles then show no badge). Invalidate it to refetch: the hub does on open, and the
/// notifications stream does when a `post_pending` or `new_report` arrives.
final moderationSummaryProvider = FutureProvider.autoDispose<ModerationSummary?>((ref) async {
  ref.watch(currentUserSubProvider);
  if (!ref.watch(modQueueEnabledProvider)) return null;
  try {
    return await ref.read(moderationApiProvider).moderationSummary();
  } catch (_) {
    return null;
  }
});
