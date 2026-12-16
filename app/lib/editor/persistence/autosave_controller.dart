import 'dart:async';

import 'package:flutter/foundation.dart';

import 'drawing_meta.dart';
import 'drawing_store.dart';

/// A place held in the Journal for the marker of a save that is still being encoded.
abstract interface class SaveMarker {
  /// The save is about to be written and hashes to [fnv64]: resolves once the marker, and every
  /// line before it, is on disk.
  Future<void> commit(int fnv64);

  /// There will be no such save. Later calls of either kind do nothing.
  void drop();
}

/// Drives autosave for ONE library drawing. Owns the periodic timer, change-detection, a coalescing
/// single-flight writer, and the immediate "flush now" used on app-background / leaving the editor.
///
/// Engine-agnostic: it pulls bytes through the injected [serialize] callback and metadata through
/// [buildMeta]. **Both are invoked synchronously** at request time (before any `await`), so they are
/// safe to call right up to `engine.dispose()` and the async write never touches a freed engine.
/// This also keeps the controller unit-testable with fakes.
///
/// Cadence: every [interval] (default 5 s, comfortably under the 10 s loss budget), if there has
/// been activity, it serializes and writes the doc **only if the bytes actually changed** (FNV-1a
/// hash). Thumbnails are not handled here (the gallery generates/caches them) to keep all engine
/// access on the synchronous path.
class AutosaveController {
  final String id;
  final DrawingStore store;

  /// Current document as `.mkpx` bytes (engine.save). Returns empty when not serializable; the
  /// controller then writes nothing (never clobbers a good file).
  final Uint8List Function() serialize;

  /// Current metadata for this drawing (the caller stamps `updatedAt`). Invoked synchronously.
  final DrawingMeta Function() buildMeta;

  /// Called (non-fatally) when a write fails — e.g. to show a throttled "couldn't autosave" toast.
  final void Function(Object error)? onError;

  /// Invoked from the drain immediately BEFORE each physical `writeDoc`, with the FNV-1a-64
  /// of the exact bytes about to be written. The Journal's write-ahead hook: the recorder
  /// flushes its buffer and appends a marker for these bytes, so the journal is durably on
  /// disk before the document that supersedes it. Failures are swallowed — the document is
  /// authoritative; a missed marker merely re-anchors the journal on the next attach.
  final Future<void> Function(int fnv64)? preWrite;

  /// [serialize] off the UI thread, with the bytes' [fnv1a64] (ADR 0092). Reads the engine before
  /// its first await, so the result is the document as of the call. The periodic cycle uses it
  /// when [reserveMarker] gives it a place; [flushNow] never does, because it may be the last
  /// call before the engine is freed. Null = always [serialize].
  final Future<(Uint8List, int)> Function()? encodeInBackground;

  /// Holds the marker's place in the Journal at the moment of the snapshot. Null from the call
  /// means the Journal is not ready, and that cycle saves the plain way.
  final SaveMarker? Function()? reserveMarker;

  /// True while whatever [serialize] reads (the engine) still holds the document this controller
  /// was started for. Checked synchronously before every serialize: once it turns false, every
  /// write is refused, so another drawing's content can never land in [id]'s folder (ADR 0014,
  /// amended 2026-09-22). Null = always current.
  final bool Function()? isCurrent;

  /// Called (non-fatally) when a write is refused because [isCurrent] turned false — a bug in the
  /// caller's switch sequencing, never a user-facing condition.
  final void Function()? onStale;

  final Duration interval;

  AutosaveController({
    required this.id,
    required this.store,
    required this.serialize,
    required this.buildMeta,
    this.onError,
    this.preWrite,
    this.encodeInBackground,
    this.reserveMarker,
    this.isCurrent,
    this.onStale,
    this.interval = const Duration(seconds: 5),
  });

  Timer? _timer;
  bool _activity = false; // coarse "something happened" gate for the cheap serialize
  int _lastHash = 0;
  bool _hasSaved = false;
  ({Uint8List bytes, DrawingMeta meta, int fnv, SaveMarker? marker})? _pending; // latest write waiting (latest-wins)
  SaveMarker? _encoding; // the marker of the save being encoded in the background, if any
  Future<void>? _backgroundSave; // the last save that was encoded in the background
  bool _draining = false;
  Future<void> _drainDone = Future<void>.value(); // the drain in flight (or the last one)
  bool _stopped = false;

  void start() {
    _timer ??= Timer.periodic(interval, (_) => _runCycle());
  }

  /// Mark that the user did something. Cheap; only gates the periodic serialize. The hash is the
  /// real arbiter of whether a write happens, so over-marking (e.g. from a query) is harmless.
  void markActivity() => _activity = true;

  Future<void> _runCycle() async {
    // A save still being encoded leaves the activity standing for the next cycle.
    if (_stopped || !_activity || _encoding != null) return;
    _activity = false;
    if (_refuseStale()) return;
    final marker = encodeInBackground == null ? null : reserveMarker?.call();
    if (marker != null) return _backgroundSave = _saveInBackground(marker);
    final bytes = serialize();
    if (bytes.isEmpty) return;
    final h = fnv1a64(bytes);
    if (_hasSaved && h == _lastHash) return; // nothing changed since last save
    _lastHash = h;
    _hasSaved = true;
    await _enqueue(bytes, buildMeta(), h);
  }

  Future<void> _saveInBackground(SaveMarker marker) async {
    _encoding = marker;
    try {
      final encoding = encodeInBackground!(); // sync up to the snapshot
      final meta = buildMeta();
      final (bytes, h) = await encoding;
      // A flushNow or a stop since then took the place: what it wrote is newer.
      if (!identical(_encoding, marker)) return;
      _encoding = null;
      if (bytes.isEmpty || (_hasSaved && h == _lastHash) || _refuseStale()) {
        marker.drop();
        return;
      }
      _lastHash = h;
      _hasSaved = true;
      await _enqueue(bytes, meta, h, marker);
    } catch (e) {
      if (identical(_encoding, marker)) _encoding = null;
      marker.drop();
      _activity = true; // try again next cycle
      onError?.call(e);
    }
  }

  /// [flushNow] for a document so large that encoding it here would freeze the screen: the same cycle
  /// the timer runs, now. Resolves once the document as of this call, or a newer one, is on disk.
  /// The engine must stay alive and keep this document until then. Falls back to [flushNow] when the
  /// background encode fails.
  Future<void> saveInBackground() async {
    while (_encoding != null) {
      await _backgroundSave; // that one may predate the latest edit
    }
    _activity = true;
    await _runCycle();
    if (_activity && !_stopped) await flushNow();
  }

  /// Nothing has happened since the last save, and none is under way: leaving needs no work.
  bool get isSettled => _hasSaved && !_activity && _encoding == null;

  /// The last save of a document too large for [flushNow], when the engine is about to be freed. The
  /// engine is read before this returns and never again. Ends the controller like [stop], and
  /// resolves once the document is on disk.
  Future<void> finishInBackground() {
    if (_stopped) return _drain();
    Future<void>? save;
    if (_encoding != null && !_activity) {
      save = _backgroundSave; // it already holds everything
    } else if (_activity || !_hasSaved) {
      _abandonEncoding(); // older than what is there now
      final marker = _refuseStale() || encodeInBackground == null ? null : reserveMarker?.call();
      if (marker == null) {
        save = flushNow(); // the Journal is not ready: the plain way, or nothing when stale
      } else {
        _activity = false;
        save = _backgroundSave = _saveInBackground(marker);
      }
    }
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    return Future.wait([?save, _drain()]);
  }

  void _abandonEncoding() {
    _encoding?.drop();
    _encoding = null;
  }

  /// Force the latest state to disk immediately (background / leave / switch / create). Serializes
  /// AND builds metadata synchronously (before any `await`), so it is safe to call right before
  /// `engine.dispose()` without awaiting. Returns once the write completes (callers that can await
  /// — e.g. switching drawings — should). Byte-identical state skips the write — the same hash
  /// short-circuit as the periodic cycle, so lifecycle-transition bursts don't rewrite (and
  /// re-fsync) an unchanged document. [battery F11] If a write is already in flight, the returned
  /// future completes only when it has landed, whether or not this call added one: dispose()
  /// holds the drawing folder's lock on this future, and a mount that got in before the document
  /// reached disk would find no drawing to restore.
  /// A no-op once [stop] has been called or once [isCurrent] turns false.
  Future<void> flushNow() {
    if (_stopped || _refuseStale()) return Future<void>.value();
    _abandonEncoding(); // what is saved here is newer, and its marker must not wait for that one
    final bytes = serialize(); // sync: captured before the first await / engine free
    if (bytes.isEmpty) return Future<void>.value();
    final h = fnv1a64(bytes);
    if (_hasSaved && h == _lastHash) return _drain(); // on disk already, or on its way there
    final meta = buildMeta(); // sync: also captured before any engine free
    _lastHash = h;
    _hasSaved = true;
    return _enqueue(bytes, meta, _lastHash);
  }

  bool _refuseStale() {
    if (isCurrent == null || isCurrent!()) return false;
    onStale?.call();
    return true;
  }

  /// Stop the periodic timer without tearing the controller down — the app went to
  /// background and the pre-pause [flushNow] already captured the state, so ~12 isolate
  /// wakeups/min would buy nothing. [resume] re-arms it. [battery F12]
  void pause() {
    _timer?.cancel();
    _timer = null;
  }

  /// Restart the periodic timer after [pause]. No-op once [stop] has been called.
  void resume() {
    if (_stopped) return;
    start();
  }

  @visibleForTesting
  bool get timerActive => _timer != null;

  Future<void> _enqueue(Uint8List bytes, DrawingMeta meta, int fnv, [SaveMarker? marker]) {
    _pending?.marker?.drop(); // a job replaced before its turn is never written
    _pending = (bytes: bytes, meta: meta, fnv: fnv, marker: marker);
    return _drain();
  }

  // Single-flight, latest-wins: only one writer runs; bursts coalesce to the newest bytes. No engine
  // access here — bytes and meta were captured synchronously by the caller.
  //
  // A caller that arrives while the writer is running gets THAT run's future. Its loop takes the
  // newest pending job before it ends, so the future completes only once the caller's bytes (or
  // newer ones) are on disk. Returning early here instead let a folder delete, or the next
  // editor mount, overtake the write.
  Future<void> _drain() {
    if (_draining) return _drainDone;
    _draining = true; // cleared by the loop itself, synchronously, as it ends
    return _drainDone = _drainLoop();
  }

  Future<void> _drainLoop() async {
    try {
      while (_pending != null) {
        final job = _pending!;
        _pending = null;
        try {
          // Journal write-ahead; never blocks the doc write.
          if (job.marker != null) {
            await job.marker!.commit(job.fnv);
          } else {
            await preWrite?.call(job.fnv);
          }
        } catch (_) {}
        try {
          await store.writeDoc(id, job.bytes);
          await store.writeMeta(job.meta);
        } catch (e) {
          onError?.call(e);
        }
      }
    } finally {
      _draining = false;
    }
  }

  /// Stop the timer and let any pending write finish; later [flushNow] calls write nothing.
  /// Idempotent.
  Future<void> stop() async {
    if (!_stopped) _abandonEncoding(); // one that [finishInBackground] left running is the last word
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    await _drain();
  }

  @visibleForTesting
  Future<void> debugCycle() => _runCycle();

  // 64-bit FNV-1a over the bytes (native Dart ints wrap at 64-bit). Change-detection only — not a
  // cryptographic hash; collisions are irrelevant beyond an astronomically-unlikely missed save
  // that the next real change would catch anyway. Public: the Journal hashes loaded doc bytes
  // with the IDENTICAL function (mask included) to match its crash-sync markers.
  static int fnv1a64(Uint8List b) {
    var h = 0xcbf29ce484222325;
    const prime = 0x100000001b3;
    for (var i = 0; i < b.length; i++) {
      h = (h ^ b[i]) * prime;
    }
    return h & 0x7FFFFFFFFFFFFFFF;
  }
}
