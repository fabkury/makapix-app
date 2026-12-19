import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/mod_dashboard.dart';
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

/// The optional server parts of the moderator dashboard (messages/0023-mod-dashboard/0001):
/// `author_context`, `pulse_filters`, `metric_ranges`. Empty for a member who is not a
/// moderator and on a server without the list.
final modDashboardCapsProvider = Provider.autoDispose<Set<String>>((ref) {
  if (!ref.watch(isModeratorProvider)) return const {};
  return ref.watch(serverConfigProvider).valueOrNull?.modDashboard ?? const {};
});

const kModCapPulseFilters = 'pulse_filters';
const kModCapMetricRanges = 'metric_ranges';

/// The pending queue with what a decision rests on (`GET /admin/pending-approval`).
/// autoDispose: released when the dashboard and the review page are closed.
final pendingQueueProvider =
    StateNotifierProvider.autoDispose<PagedNotifier<PendingPost>, PagedState<PendingPost>>(
        (ref) {
  ref.watch(currentUserSubProvider);
  final api = ref.watch(moderationApiProvider);
  final n = PagedNotifier<PendingPost>((cursor) => api.pendingQueue(cursor: cursor));
  n.loadInitial();
  return n;
});

/// The posts decided in this visit of the dashboard: they leave the queue on screen at once,
/// without a refetch. A refresh of the queue clears it.
final pendingHandledProvider = StateProvider.autoDispose<Set<int>>((ref) {
  ref.watch(currentUserSubProvider);
  return const {};
});

/// What the activity log is narrowed to.
final modActivityFilterProvider = StateProvider.autoDispose<ModActivityFilter>((ref) {
  ref.watch(currentUserSubProvider);
  return const ModActivityFilter();
});

/// The moderator activity log under the current filter (`GET /admin/pulse`).
final modActivityProvider = StateNotifierProvider.autoDispose<PagedNotifier<ModActivityItem>,
    PagedState<ModActivityItem>>((ref) {
  ref.watch(currentUserSubProvider);
  final api = ref.watch(moderationApiProvider);
  final filter = ref.watch(modActivityFilterProvider);
  final filters = ref.watch(modDashboardCapsProvider).contains(kModCapPulseFilters);
  final n = PagedNotifier<ModActivityItem>(
      (cursor) => api.activity(filter, filters: filters, cursor: cursor));
  n.loadInitial();
  return n;
});

/// The newest activity, unfiltered, for the Overview tab.
final modLatestActivityProvider =
    FutureProvider.autoDispose<List<ModActivityItem>>((ref) async {
  ref.watch(currentUserSubProvider);
  final page = await ref
      .watch(moderationApiProvider)
      .activity(const ModActivityFilter(), filters: false, limit: 50);
  return page.items;
});

/// The window of the Metrics tab, in days. Only 14 on a server without `metric_ranges`.
final metricsDaysProvider = StateProvider.autoDispose<int>((ref) => 14);

const kMetricRanges = [7, 14, 30, 90];

/// Set to true before invalidating [siteMetricsProvider] to make the next load drop the
/// server's cache (the tab's own refresh); the load resets it.
final metricsForceRefreshProvider = StateProvider.autoDispose<bool>((ref) => false);

/// The site metrics of the chosen window (`GET /admin/sitewide-stats`).
final siteMetricsProvider = FutureProvider.autoDispose<SiteMetrics>((ref) async {
  ref.watch(currentUserSubProvider);
  final ranges = ref.watch(modDashboardCapsProvider).contains(kModCapMetricRanges);
  final days = ref.watch(metricsDaysProvider);
  final force = ref.read(metricsForceRefreshProvider);
  if (force) {
    Future.microtask(() => ref.read(metricsForceRefreshProvider.notifier).state = false);
  }
  return ref
      .watch(moderationApiProvider)
      .siteMetrics(days: ranges ? days : null, refresh: force);
});

/// Players online now and seen lately (`GET /admin/online-players`).
final modPlayersProvider = FutureProvider.autoDispose<ModPlayers>((ref) {
  ref.watch(currentUserSubProvider);
  return ref.watch(moderationApiProvider).players();
});
