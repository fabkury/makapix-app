import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/artist_stats.dart';
import '../models/pmd.dart';
import '../models/post_stats.dart';
import 'api_providers.dart';

/// Loads one set of statistics and keeps it on screen while it is fetched again.
abstract class StatsController<T> extends StateNotifier<AsyncValue<T>> {
  StatsController() : super(const AsyncValue.loading()) {
    load();
  }

  /// [fresh] asks the server to recompute what it keeps cached, where it can.
  Future<T> fetch({required bool fresh});

  /// The first load, and Retry after it failed: shows the spinner, then the result.
  Future<void> load() async {
    state = const AsyncValue.loading();
    try {
      final data = await fetch(fresh: false);
      if (mounted) state = AsyncValue.data(data);
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Fetches again with the current figures left on screen. Returns the error, if any; the
  /// figures then stay as they were.
  Future<Object?> refresh() async {
    try {
      final data = await fetch(fresh: true);
      if (mounted) state = AsyncValue.data(data);
      return null;
    } catch (e) {
      return e;
    }
  }
}

/// The artist dashboard's totals, daily series, and breakdowns for one member.
class ArtistDashboardController extends StatsController<ArtistStats> {
  final Ref ref;
  final String userKey;
  ArtistDashboardController(this.ref, this.userKey);

  @override
  Future<ArtistStats> fetch({required bool fresh}) =>
      ref.read(statsApiProvider).artistDashboard(userKey);
}

final artistDashboardProvider = StateNotifierProvider.autoDispose
    .family<ArtistDashboardController, AsyncValue<ArtistStats>, String>(
        (ref, userKey) => ArtistDashboardController(ref, userKey));

/// Per-post statistics (`GET /post/{id}/stats`, owner/moderator only).
class PostStatsController extends StatsController<PostStats> {
  final Ref ref;
  final int postId;
  PostStatsController(this.ref, this.postId);

  @override
  Future<PostStats> fetch({required bool fresh}) =>
      ref.read(statsApiProvider).postStats(postId, refresh: fresh);
}

final postStatsProvider = StateNotifierProvider.autoDispose
    .family<PostStatsController, AsyncValue<PostStats>, int>(
        (ref, postId) => PostStatsController(ref, postId)); // [audit F-19]

/// Every artwork of the signed-in member with its picture and all-time figures, newest first:
/// the dashboard's Artworks tab and its Top artworks. All pages are read before anything is
/// shown, because sorting by a figure is only right over the whole list.
final dashboardArtworksProvider = FutureProvider.autoDispose<List<PmdPostItem>>((ref) async {
  final api = ref.watch(pmdApiProvider);
  final out = <PmdPostItem>[];
  String? cursor;
  do {
    final page = await api.listPosts(limit: 512, cursor: cursor);
    out.addAll(page.items);
    // A page with nothing on it ends the list whatever its cursor says.
    cursor = page.items.isEmpty ? null : page.nextCursor;
  } while (cursor != null);
  return out;
});

/// The orders of the dashboard's Artworks tab.
enum ArtworkSort { newest, views, impressions, reactions, comments }

/// [items] (newest first, as the server lists them) in the order [sort] asks for, largest
/// first. Artworks with the same figure stay newest first.
List<PmdPostItem> sortArtworks(List<PmdPostItem> items, ArtworkSort sort) {
  if (sort == ArtworkSort.newest) return items;
  int figure(PmdPostItem p) => switch (sort) {
        ArtworkSort.views => p.viewCount,
        ArtworkSort.impressions => p.impressionCount,
        ArtworkSort.reactions => p.reactionCount,
        ArtworkSort.comments => p.commentCount,
        ArtworkSort.newest => 0,
      };
  // List.sort is not stable: the position breaks ties.
  final order = [for (var i = 0; i < items.length; i++) i]..sort((a, b) {
      final byFigure = figure(items[b]).compareTo(figure(items[a]));
      return byFigure != 0 ? byFigure : a.compareTo(b);
    });
  return [for (final i in order) items[i]];
}
