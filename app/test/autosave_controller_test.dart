import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/persistence/autosave_controller.dart';
import 'package:makapix_club/editor/persistence/drawing_meta.dart';
import 'package:makapix_club/editor/persistence/drawing_store.dart';

Uint8List bytesOf(String s) => Uint8List.fromList(s.codeUnits);

/// A store that counts doc writes and can be made to fail, for asserting write behavior.
class CountingStore extends DrawingStore {
  CountingStore(super.base);
  int docWrites = 0;
  bool fail = false;
  @override
  Future<void> writeDoc(String id, Uint8List bytes) async {
    if (fail) throw const FileSystemException('disk full (test)');
    docWrites++;
    await super.writeDoc(id, bytes);
  }
}

/// A store whose doc writes wait for [gate], to hold one in flight.
class GatedStore extends CountingStore {
  GatedStore(super.base);
  Completer<void>? gate;
  @override
  Future<void> writeDoc(String id, Uint8List bytes) async {
    await gate?.future;
    await super.writeDoc(id, bytes);
  }
}

/// Long enough for a future that is going to complete without the gate to have done so.
Future<void> letRun() => Future<void>.delayed(const Duration(milliseconds: 30));

DrawingMeta metaFor(String id) => DrawingMeta(
      id: id,
      title: 'T',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      width: 8,
      height: 8,
      frameCount: 1,
    );

/// A held place that records what became of it.
class FakeMarker implements SaveMarker {
  int? committed;
  bool dropped = false;
  @override
  Future<void> commit(int fnv64) async => committed = fnv64;
  @override
  void drop() => dropped = true;
}

void main() {
  late Directory base;
  late CountingStore store;
  late Uint8List current;
  late AutosaveController c;
  Object? lastError;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('mkpx_autosave_test');
    store = CountingStore(base);
    current = bytesOf('v1');
    lastError = null;
    c = AutosaveController(
      id: 'd1',
      store: store,
      serialize: () => current,
      buildMeta: () => metaFor('d1'),
      onError: (e) => lastError = e,
    );
  });
  tearDown(() async {
    await c.stop();
    if (await base.exists()) await base.delete(recursive: true);
  });

  test('a cycle writes only when there was activity', () async {
    await c.debugCycle(); // no activity → no write
    expect(store.docWrites, 0);
    c.markActivity();
    await c.debugCycle();
    expect(store.docWrites, 1);
    expect(await store.readDoc('d1'), bytesOf('v1'));
  });

  test('unchanged bytes do not write again (hash gate)', () async {
    c.markActivity();
    await c.debugCycle();
    expect(store.docWrites, 1);
    c.markActivity(); // active again, but bytes identical
    await c.debugCycle();
    expect(store.docWrites, 1, reason: 'identical content must not rewrite');
  });

  test('changed bytes trigger a new write', () async {
    c.markActivity();
    await c.debugCycle();
    current = bytesOf('v2');
    c.markActivity();
    await c.debugCycle();
    expect(store.docWrites, 2);
    expect(await store.readDoc('d1'), bytesOf('v2'));
  });

  test('flushNow skips the write when nothing changed since the last save', () async {
    // [battery F11] Android's resumed→inactive→hidden→paused walk triggers several
    // flushNow calls per backgrounding; identical bytes are already on disk.
    c.markActivity();
    await c.debugCycle();
    expect(store.docWrites, 1);
    await c.flushNow(); // same bytes → same hash → no rewrite, no fsync
    expect(store.docWrites, 1);
  });

  test('flushNow still writes changed bytes, and the first save of a document', () async {
    await c.flushNow(); // nothing saved yet → must write
    expect(store.docWrites, 1);
    current = bytesOf('v2');
    await c.flushNow();
    expect(store.docWrites, 2);
    expect(await store.readDoc('d1'), bytesOf('v2'));
  });

  test('pause cancels the timer; resume re-arms it; stop wins over resume', () async {
    // [battery F12] Backgrounding pauses the 5 s wakeups; foregrounding resumes them.
    c.start();
    expect(c.timerActive, isTrue);
    c.pause();
    expect(c.timerActive, isFalse);
    c.resume();
    expect(c.timerActive, isTrue);
    await c.stop();
    expect(c.timerActive, isFalse);
    c.resume(); // after stop() the controller is done — resume must not revive it
    expect(c.timerActive, isFalse);
  });

  test('empty serialize never writes', () async {
    current = Uint8List(0);
    c.markActivity();
    await c.debugCycle();
    await c.flushNow();
    expect(store.docWrites, 0);
  });

  test('write failure is reported, not thrown', () async {
    store.fail = true;
    c.markActivity();
    await c.debugCycle(); // must not throw
    expect(lastError, isA<FileSystemException>());
    expect(store.docWrites, 0);
  });

  group('document binding (ADR 0014 amendment)', () {
    test('once isCurrent turns false, neither flushNow nor a cycle serializes or writes', () async {
      var isCur = true;
      var serializes = 0, stale = 0;
      final bound = AutosaveController(
        id: 'd1',
        store: store,
        serialize: () {
          serializes++;
          return current;
        },
        buildMeta: () => metaFor('d1'),
        isCurrent: () => isCur,
        onStale: () => stale++,
      );
      await bound.flushNow();
      expect(store.docWrites, 1);
      // The engine now holds ANOTHER drawing's document: nothing of it may reach d1's folder.
      isCur = false;
      current = bytesOf('someone else');
      final before = serializes;
      await bound.flushNow();
      bound.markActivity();
      await bound.debugCycle();
      expect(serializes, before, reason: 'a stale controller must not even serialize');
      expect(store.docWrites, 1);
      expect(stale, 2);
      expect(await store.readDoc('d1'), bytesOf('v1'));
      await bound.stop();
    });

    test('flushNow after stop writes nothing', () async {
      await c.stop();
      current = bytesOf('late');
      await c.flushNow();
      expect(store.docWrites, 0);
    });
  });

  // Callers sequence on these futures: dispose() holds the drawing folder's lock on its final
  // flush, and a switch deletes the folder after stop(). Each must outlast a write in flight.
  group('a write already in flight', () {
    late GatedStore gated;
    late AutosaveController g;
    late Future<void> cycle;

    setUp(() {
      gated = GatedStore(base)..gate = Completer<void>();
      g = AutosaveController(
        id: 'd1',
        store: gated,
        serialize: () => current,
        buildMeta: () => metaFor('d1'),
      );
      g.markActivity();
      cycle = g.debugCycle(); // the periodic save of v1, held at the gate
    });
    tearDown(() async {
      if (!gated.gate!.isCompleted) gated.gate!.complete();
      await g.stop();
    });

    test('flushNow of newer bytes completes only once they are on disk', () async {
      current = bytesOf('v2');
      var done = false;
      final flush = g.flushNow().then((_) => done = true);
      await letRun();
      expect(done, isFalse, reason: 'flushNow returned while the write was still in flight');
      gated.gate!.complete();
      await flush;
      await cycle;
      expect(await gated.readDoc('d1'), bytesOf('v2'));
      expect(gated.docWrites, 2);
    });

    test('flushNow of the same bytes waits for the write that carries them', () async {
      var done = false;
      final flush = g.flushNow().then((_) => done = true);
      await letRun();
      expect(done, isFalse, reason: 'the bytes are not on disk yet');
      gated.gate!.complete();
      await flush;
      expect(await gated.readDoc('d1'), bytesOf('v1'));
      expect(gated.docWrites, 1, reason: 'identical content is still written once');
    });

    test('stop completes only once the write has landed', () async {
      var done = false;
      final stop = g.stop().then((_) => done = true);
      await letRun();
      expect(done, isFalse, reason: 'stop returned while the write was still in flight');
      gated.gate!.complete();
      await stop;
      expect(await gated.readDoc('d1'), bytesOf('v1'));
    });
  });

  group('preWrite (the Journal write-ahead hook)', () {
    test('receives the fnv of the exact bytes, BEFORE writeDoc', () async {
      final events = <String>[];
      final hooked = AutosaveController(
        id: 'd1',
        store: _OrderStore(base, events),
        serialize: () => current,
        buildMeta: () => metaFor('d1'),
        preWrite: (fnv) async {
          events.add('preWrite:${fnv.toRadixString(16)}');
        },
      );
      current = bytesOf('v1');
      hooked.markActivity();
      await hooked.debugCycle();
      await hooked.stop();
      final expected = AutosaveController.fnv1a64(bytesOf('v1')).toRadixString(16);
      expect(events, ['preWrite:$expected', 'writeDoc', 'writeMeta'],
          reason: 'journal marker must be durably ahead of the doc write');
    });

    test('a throwing preWrite never blocks the doc write', () async {
      final hooked = AutosaveController(
        id: 'd1',
        store: store,
        serialize: () => current,
        buildMeta: () => metaFor('d1'),
        preWrite: (_) async => throw StateError('journal broke'),
      );
      hooked.markActivity();
      await hooked.debugCycle();
      await hooked.stop();
      expect(store.docWrites, 1, reason: 'the document is authoritative');
    });

    test('fnv1a64 golden vector', () {
      // Standard FNV-1a-64 of "a" is 0xaf63dc4c8601ec8c; the controller masks to 63 bits.
      expect(AutosaveController.fnv1a64(Uint8List.fromList('a'.codeUnits)),
          0xaf63dc4c8601ec8c & 0x7FFFFFFFFFFFFFFF);
    });
  });

  group('encoding in the background (ADR 0092)', () {
    late List<FakeMarker> markers;
    late Completer<void> encoded;
    late bool ready;
    var plain = 0;

    setUp(() async {
      await c.stop();
      markers = [];
      encoded = Completer<void>();
      ready = true;
      plain = 0;
      c = AutosaveController(
        id: 'd1',
        store: store,
        serialize: () {
          plain++;
          return current;
        },
        buildMeta: () => metaFor('d1'),
        onError: (e) => lastError = e,
        encodeInBackground: () async {
          final bytes = current; // the snapshot
          await encoded.future;
          return (bytes, AutosaveController.fnv1a64(bytes));
        },
        reserveMarker: () {
          if (!ready) return null;
          markers.add(FakeMarker());
          return markers.last;
        },
      );
    });

    test('writes the snapshot, not what came after, and commits its marker', () async {
      c.markActivity();
      final cycle = c.debugCycle();
      current = bytesOf('v2');
      encoded.complete();
      await cycle;
      expect(await store.readDoc('d1'), bytesOf('v1'));
      expect(markers.single.committed, AutosaveController.fnv1a64(bytesOf('v1')));
      expect(plain, 0);
    });

    test('saveInBackground waits for an older encode, then saves what is there now', () async {
      c.markActivity();
      final cycle = c.debugCycle(); // snapshots v1
      current = bytesOf('v2');
      final saved = c.saveInBackground();
      encoded.complete();
      await saved;
      await cycle;
      expect(await store.readDoc('d1'), bytesOf('v2'));
      expect(markers, hasLength(2));
      expect(plain, 0);
    });

    test('finishInBackground reads the document at once and outlives stop', () async {
      c.markActivity();
      final older = c.debugCycle(); // snapshots v1
      current = bytesOf('v2');
      c.markActivity();
      final done = c.finishInBackground();
      current = bytesOf('gone'); // the engine is freed right after
      await c.stop.call().timeout(const Duration(seconds: 1));
      encoded.complete();
      await done;
      await older;
      expect(await store.readDoc('d1'), bytesOf('v2'));
      expect(plain, 0);
    });

    test('finishInBackground keeps a save under way that already holds everything', () async {
      c.markActivity();
      final cycle = c.debugCycle();
      final done = c.finishInBackground();
      encoded.complete();
      await Future.wait([done, cycle]);
      expect(await store.readDoc('d1'), bytesOf('v1'));
      expect(markers, hasLength(1));
    });

    test('isSettled only once the latest activity is saved', () async {
      expect(c.isSettled, isFalse);
      encoded.complete();
      await c.saveInBackground();
      expect(c.isSettled, isTrue);
      c.markActivity();
      expect(c.isSettled, isFalse);
    });

    test('saveInBackground falls back to a plain save when the encode fails', () async {
      encoded.completeError(StateError('no memory'));
      await c.saveInBackground();
      expect(await store.readDoc('d1'), bytesOf('v1'));
      expect(plain, 1);
    });

    test('a cycle during an encode waits for the next one and keeps the activity', () async {
      c.markActivity();
      final first = c.debugCycle();
      current = bytesOf('v2');
      c.markActivity();
      await c.debugCycle();
      expect(markers, hasLength(1));
      encoded.complete();
      await first;
      await c.debugCycle();
      expect(await store.readDoc('d1'), bytesOf('v2'));
    });

    test('flushNow overtakes: the newer bytes stay and the marker is let go', () async {
      c.markActivity();
      final cycle = c.debugCycle();
      current = bytesOf('v2');
      await c.flushNow();
      expect(markers.single.dropped, isTrue);
      encoded.complete();
      await cycle;
      expect(await store.readDoc('d1'), bytesOf('v2'));
      expect(store.docWrites, 1);
      expect(markers.single.committed, isNull);
    });

    test('stop lets the marker go and writes nothing', () async {
      c.markActivity();
      final cycle = c.debugCycle();
      await c.stop();
      encoded.complete();
      await cycle;
      expect(markers.single.dropped, isTrue);
      expect(store.docWrites, 0);
    });

    test('unchanged bytes let the marker go', () async {
      encoded.complete();
      c.markActivity();
      await c.debugCycle();
      c.markActivity();
      await c.debugCycle();
      expect(store.docWrites, 1);
      expect(markers.last.dropped, isTrue);
    });

    test('a failed encode reports, lets the marker go, and tries again', () async {
      c.markActivity();
      final cycle = c.debugCycle();
      encoded.completeError(StateError('no isolate'));
      await cycle;
      expect(lastError, isStateError);
      expect(markers.single.dropped, isTrue);
      encoded = Completer<void>()..complete();
      await c.debugCycle();
      expect(store.docWrites, 1);
    });

    test('a journal that is not ready means a plain save', () async {
      ready = false;
      c.markActivity();
      await c.debugCycle();
      expect(plain, 1);
      expect(store.docWrites, 1);
    });
  });
}

/// Records the relative order of preWrite/writeDoc/writeMeta for the ordering test.
class _OrderStore extends DrawingStore {
  _OrderStore(super.base, this.events);
  final List<String> events;

  @override
  Future<void> writeDoc(String id, Uint8List bytes) async {
    events.add('writeDoc');
    await super.writeDoc(id, bytes);
  }

  @override
  Future<void> writeMeta(DrawingMeta meta) async {
    events.add('writeMeta');
    await super.writeMeta(meta);
  }
}
