import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/l10n/rich.dart';

import '../../models/live_impression.dart';
import '../../state/api_providers.dart';
import '../../state/auth_controller.dart' show currentUserSubProvider;
import '../../state/live_hints.dart';
import '../../state/live_impressions.dart';
import '../artwork_detail_page.dart';
import 'common.dart';

/// "Live on players": a short feed of what players are showing right now, under the two
/// options of the Contribute page (messages/0021-live-impressions/). Newest on top, one row
/// per showing: the artwork, and a sentence naming the device's model, the artwork and its
/// artist. Tapping a row opens the artwork.
///
/// **A row never names the member who owns the device**, and nothing here links to a profile.
///
/// The section takes no space when there is nothing to show: for a signed-out visitor, on a
/// server without the feature, before the first answer, and when no player showed anything in
/// the last hour.
///
/// It asks the server only while it is on screen ([active], its route on top, the app in the
/// foreground): once on arrival, then on each `live.impressions` hint. While the hinted stream
/// is down it polls every 30 seconds instead.
class LiveOnPlayers extends ConsumerStatefulWidget {
  /// Whether the page holding the section is the one showing (the Contribute page is one page
  /// of a pager, and stays built while a neighbor shows).
  final bool active;

  /// The most rows to show. The list held may be longer.
  final int maxRows;

  const LiveOnPlayers({super.key, this.active = true, this.maxRows = kLiveImpressionsLimit});

  /// The height of one row, for a page that fits the row count to its free space.
  static const double rowHeight = 60;

  /// The height of the section's title line, with the space above it.
  static const double headerHeight = 64;

  @override
  ConsumerState<LiveOnPlayers> createState() => _LiveOnPlayersState();
}

class _LiveOnPlayersState extends ConsumerState<LiveOnPlayers> with WidgetsBindingObserver {
  List<LiveImpression> _rows = const [];

  /// Rows that arrived after the first answer: they fade in.
  Set<String> _arrived = const {};

  /// Rows the server was asked about once because they reached the end of the window, as
  /// "id@time": a second time they are simply dropped (see [_onTick]).
  final Set<String> _askedAtWindowEnd = {};

  bool _answered = false;
  bool _fetching = false;
  bool _again = false;
  DateTime? _fetchedAt;

  /// Bumped when the signed-in member changes: an answer asked for by the member before is
  /// dropped.
  int _epoch = 0;

  bool _onScreen = false;
  bool _foreground = true;
  bool _routeOnTop = true;
  Timer? _tick;
  StreamSubscription<LiveHint>? _hints;
  late final HintDebouncer _debouncer;

  static const _fetchKey = 'live.impressions';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);
    _debouncer = HintDebouncer(ref.read(liveHintJitterProvider));
    _hints = ref.read(liveHintBusProvider).stream.listen(_onHint);
    ref.listenManual(liveImpressionsEnabledProvider, (_, enabled) {
      if (!enabled) _clear();
      _evaluate();
    });
    ref.listenManual(currentUserSubProvider, (_, _) {
      // Another member sees other artworks (blocks, monitored hashtags): start over.
      _clear();
      _fetchedAt = null;
      if (_onScreen) _fetch();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeOnTop = ModalRoute.of(context)?.isCurrent ?? true;
    _evaluate();
  }

  @override
  void didUpdateWidget(LiveOnPlayers old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _evaluate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = _isForeground(state);
    _evaluate();
  }

  // The same meaning as the notification stream's: `inactive` is mere focus loss on desktop.
  static bool _isForeground(AppLifecycleState? s) =>
      s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hints?.cancel();
    _tick?.cancel();
    _debouncer.dispose();
    super.dispose();
  }

  /// Starts or stops asking, as the section comes on screen or leaves it.
  void _evaluate() {
    final on = widget.active &&
        _routeOnTop &&
        _foreground &&
        ref.read(liveImpressionsEnabledProvider);
    if (on == _onScreen) return;
    _onScreen = on;
    _tick?.cancel();
    _tick = null;
    if (!on) {
      _debouncer.dispose(); // a refetch that was waiting is not owed any more
      return;
    }
    _tick = Timer.periodic(kLiveImpressionsTick, (_) => _onTick());
    final at = _fetchedAt;
    if (at == null || DateTime.now().difference(at) >= kLiveImpressionsFresh) _fetch();
  }

  void _onHint(LiveHint h) {
    if (!_onScreen) return;
    // A resync follows a gap in the stream: showings may have been missed.
    if (h.isResync || h.topic == LiveHint.liveImpressions) _debouncer.run(_fetchKey, _fetch);
  }

  void _onTick() {
    if (!mounted || !_onScreen) return;
    if (!ref.read(liveStreamUpProvider)) {
      _fetch();
      return;
    }
    // Bring the "2m" labels up to date, and see to the rows that reached the end of the
    // server's window. Such a row may still be live: a device that keeps showing one artwork
    // holds one row, and the server sends no hint for a repeat (thread 0021, message 0004), so
    // the time this row carries is only as new as the last answer. The server is asked once,
    // and its answer says whether the row stays. A row it was already asked about, at that
    // same time, is dropped without asking: a phone whose clock runs ahead must not ask every
    // 30 seconds.
    final cutoff = DateTime.now().toUtc().subtract(kLiveImpressionsWindow);
    bool ended(LiveImpression r) => r.shownAt != null && !r.shownAt!.isAfter(cutoff);
    String key(LiveImpression r) => '${r.id}@${r.shownAt!.millisecondsSinceEpoch}';
    final ask = _rows.any((r) => ended(r) && !_askedAtWindowEnd.contains(key(r)));
    setState(() {
      _rows = [
        for (final r in _rows)
          if (!ended(r) || _askedAtWindowEnd.add(key(r))) r,
      ];
    });
    if (ask) _fetch();
  }

  void _clear() {
    _epoch++;
    _answered = false;
    _askedAtWindowEnd.clear();
    if (_rows.isEmpty || !mounted) {
      _rows = const [];
      return;
    }
    setState(() => _rows = const []);
  }

  /// Replaces the list with the server's: its answer is the whole window, already without
  /// what this member may not see any more. The ids tell which rows are new.
  Future<void> _fetch() async {
    if (!mounted || !_onScreen) return;
    if (_fetching) {
      _again = true;
      return;
    }
    _fetching = true;
    final epoch = _epoch;
    try {
      final rows = await ref.read(liveApiProvider).impressions(limit: kLiveImpressionsLimit);
      if (!mounted || epoch != _epoch) return;
      final known = {for (final r in _rows) r.id};
      setState(() {
        _arrived = _answered
            ? {
                for (final r in rows)
                  if (!known.contains(r.id) || _arrived.contains(r.id)) r.id,
              }
            : const {};
        _rows = rows;
        _answered = true;
        _fetchedAt = DateTime.now();
      });
    } catch (_) {
      // Best effort: the rows on screen stay, and the next hint or tick asks again.
    } finally {
      _fetching = false;
      if (_again) {
        _again = false;
        unawaited(_fetch());
      }
    }
  }

  void _open(LiveImpression row) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => ArtworkDetailPage(sqid: row.post.sqid)));

  @override
  Widget build(BuildContext context) {
    // Rebuilds when the switch flips; the listeners above do the work.
    final enabled = ref.watch(liveImpressionsEnabledProvider);
    if (!enabled || _rows.isEmpty || widget.maxRows <= 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: LiveOnPlayers.headerHeight,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Row(children: [
                Flexible(
                  child: Text(context.l10n.liveOnPlayersTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                const _LiveDot(),
              ]),
            ),
          ),
        ),
        for (final row in _rows.take(widget.maxRows))
          _ShowingRow(
            key: ValueKey(row.id),
            row: row,
            fadeIn: _arrived.contains(row.id),
            onTap: () => _open(row),
          ),
      ],
    );
  }
}

/// The small "live" mark beside the title.
class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) => Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: Color(0xFF3DDC84),
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x803DDC84), blurRadius: 6)],
        ),
      );
}

/// The sentence of one row: "A p3a is showing **Sunset over the bay** by @ana". A Web Player
/// and a player that reported no model have their own sentences.
List<InlineSpan> liveShowingSpans(LiveImpression row) {
  final l10n = appL10n;
  // The names go in after the emphasis is read, so none of them can be taken for a tag.
  const model = '', title = '', handle = '';
  final message = row.webPlayer
      ? l10n.liveShowingWebPlayer(title, handle)
      : row.deviceModel != null
          ? l10n.liveShowingModel(model, title, handle)
          : l10n.liveShowingPlayer(title, handle);
  final postTitle = row.post.title.trim().isEmpty ? l10n.untitled : row.post.title.trim();
  String fill(String s) => s
      .replaceAll(model, row.deviceModel ?? '')
      .replaceAll(title, postTitle)
      .replaceAll(handle, row.post.owner.handle);
  return [
    for (final span in boldSpans(message))
      if (span is TextSpan) TextSpan(text: fill(span.text ?? ''), style: span.style) else span,
  ];
}

class _ShowingRow extends StatelessWidget {
  final LiveImpression row;
  final bool fadeIn;
  final VoidCallback onTap;
  const _ShowingRow({super.key, required this.row, required this.fadeIn, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final post = row.post;
    final content = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: LiveOnPlayers.rowHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: 48,
                height: 48,
                color: const Color(0xFF15171A),
                child: PixelArtImage(
                    url: post.artUrl,
                    frameCount: post.frameCount,
                    width: post.width,
                    height: post.height),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(children: liveShowingSpans(row)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: Colors.white70, height: 1.3),
              ),
            ),
            const SizedBox(width: 10),
            Text(timeAgo(row.shownAt),
                style: const TextStyle(fontSize: 11, color: Colors.white38)),
          ]),
        ),
      ),
    );
    // The tween runs once, when the row first appears; a row already on screen stays as it is.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: fadeIn ? 0 : 1, end: 1),
      duration: const Duration(milliseconds: 400),
      builder: (_, t, child) => Opacity(opacity: t, child: child),
      child: content,
    );
  }
}
