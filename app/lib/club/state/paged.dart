import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/club_error.dart';
import '../models/page.dart';
import 'package:makapix_club/l10n/l10n.dart';

/// Immutable state for an infinite, cursor-paginated list.
class PagedState<T> {
  final List<T> items;
  final String? cursor;
  final bool loading;
  final bool atEnd;
  final String? error;
  final bool initialized;

  /// Bumped on every successful reset load (initial load or refresh); a failed
  /// refresh keeps the old items and the old generation.
  final int generation;

  /// Item count of the most recent successful page-1 fetch (the first
  /// `firstPageCount` entries of [items] are that page).
  final int firstPageCount;

  const PagedState({
    this.items = const [],
    this.cursor,
    this.loading = false,
    this.atEnd = false,
    this.error,
    this.initialized = false,
    this.generation = 0,
    this.firstPageCount = 0,
  });

  PagedState<T> copyWith({
    List<T>? items,
    bool? loading,
    bool? atEnd,
    bool? initialized,
    String? error,
    bool clearError = false,
  }) =>
      PagedState<T>(
        items: items ?? this.items,
        cursor: cursor,
        loading: loading ?? this.loading,
        atEnd: atEnd ?? this.atEnd,
        error: clearError ? null : (error ?? this.error),
        initialized: initialized ?? this.initialized,
        generation: generation,
        firstPageCount: firstPageCount,
      );
}

typedef PageFetcher<T> = Future<Page<T>> Function(String? cursor);

/// Drives a [PagedState] from a [PageFetcher]: load-initial, refresh, load-more.
/// A null `next_cursor` (or an unimplemented server cursor) means `atEnd`.
class PagedNotifier<T> extends StateNotifier<PagedState<T>> {
  final PageFetcher<T> fetch;

  /// Called with each successfully fetched page's items (post feeds prefetch artwork here).
  final void Function(List<T> items)? onPage;

  PagedNotifier(this.fetch, {this.onPage}) : super(PagedState<T>());

  Future<void> loadInitial() async {
    if (state.initialized && state.items.isNotEmpty) return;
    state = state.copyWith(loading: true, clearError: true);
    await _load(reset: true);
  }

  Future<void> refresh() async {
    state = state.copyWith(loading: true, clearError: true);
    await _load(reset: true);
  }

  Future<void> loadMore() async {
    if (state.loading || state.atEnd) return;
    state = state.copyWith(loading: true);
    await _load(reset: false);
  }

  /// Insert [item] at the top unless [same] matches an existing item (live
  /// inserts from the SSE stream, deduped by id). Before the initial load
  /// completes this is a no-op: the fetch replaces the whole list anyway and
  /// will already contain the item.
  void prepend(T item, {required bool Function(T a, T b) same}) {
    if (!state.initialized) return;
    if (state.items.any((e) => same(e, item))) return;
    state = state.copyWith(items: [item, ...state.items]);
  }

  Future<void> _load({required bool reset}) async {
    try {
      final page = await fetch(reset ? null : state.cursor);
      // The provider was rebuilt or released while the page was on its way (a filter
      // changed, the screen closed): the answer belongs to nobody.
      if (!mounted) return;
      if (page.items.isNotEmpty) onPage?.call(page.items);
      final items = reset ? page.items : <T>[...state.items, ...page.items];
      state = PagedState<T>(
        items: items,
        cursor: page.nextCursor,
        loading: false,
        atEnd: page.nextCursor == null,
        initialized: true,
        generation: reset ? state.generation + 1 : state.generation,
        firstPageCount: reset ? page.items.length : state.firstPageCount,
      );
    } on ClubError catch (e) {
      if (!mounted) return;
      state = state.copyWith(loading: false, error: e.describe(appL10n.errLoadFailed), initialized: true);
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(loading: false, error: appL10n.errLoadFailed, initialized: true);
    }
  }
}
