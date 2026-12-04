// The History list's model (ADR 0063): parsing the engine's timeline, grouping it into
// runs, the rows the sheet shows, and the verb a jump sends.
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/history/history_model.dart';

HistoryList _list(int pos, List<String> codes, {List<int>? frames}) => HistoryList(
      pos,
      [for (var i = 0; i < codes.length; i++) HistoryStep(codes[i], frames?[i] ?? 1)],
    );

void main() {
  group('HistoryList.parse', () {
    test('reads the engine format', () {
      final h = HistoryList.parse('{"pos":2,"steps":[["brush",1],["add_frame",0],["flip",2]]}');
      expect(h.pos, 2);
      expect([for (final s in h.steps) '${s.code}:${s.frame}'], ['brush:1', 'add_frame:0', 'flip:2']);
    });

    test('an empty history', () {
      final h = HistoryList.parse('{"pos":0,"steps":[]}');
      expect(h.pos, 0);
      expect(h.steps, isEmpty);
    });

    test('anything malformed reads as empty, never throws', () {
      for (final bad in ['', '{}', 'null', '{"pos":"x","steps":[]}', '{"pos":1,"steps":[["brush"]]}', '[1,2]']) {
        final h = HistoryList.parse(bad);
        expect(h.pos, 0, reason: bad);
        expect(h.steps, isEmpty, reason: bad);
      }
    });

    test('a position past the end is clamped', () {
      expect(HistoryList.parse('{"pos":9,"steps":[["brush",1]]}').pos, 1);
    });
  });

  group('historyRuns', () {
    test('groups consecutive steps of one operation on one frame', () {
      final runs = historyRuns(_list(0, ['brush', 'brush', 'brush', 'flip', 'brush']).steps);
      expect([for (final r in runs) '${r.code} ${r.first}-${r.last}'], ['brush 0-2', 'flip 3-3', 'brush 4-4']);
      expect(runs.first.length, 3);
      expect(runs.first.state, 3);
    });

    test('a change of frame breaks a run', () {
      final runs = historyRuns(_list(0, ['brush', 'brush', 'brush'], frames: [1, 2, 2]).steps);
      expect([for (final r in runs) '${r.first}-${r.last}@${r.frame}'], ['0-0@1', '1-2@2']);
    });

    test('runs do not depend on the position', () {
      final codes = ['brush', 'brush', 'brush', 'brush'];
      for (var pos = 0; pos <= 4; pos++) {
        expect(historyRuns(_list(pos, codes).steps).length, 1, reason: 'pos $pos');
      }
    });

    test('no steps, no runs', () => expect(historyRuns(const []), isEmpty));
  });

  group('historyRows', () {
    final h = _list(5, ['pencil', 'brush', 'brush', 'brush', 'flip']);

    test('newest on top, the Start last', () {
      final rows = historyRows(h, {});
      expect([for (final r in rows) r.isStart ? 'start' : '${r.code}>${r.state}'],
          ['flip>5', 'brush>4', 'pencil>1', 'start']);
      expect(rows[1].run!.length, 3);
      expect(rows[0].run, isNull, reason: 'a single step is not a run');
    });

    test('an expanded run lists its steps under the header, newest first', () {
      final rows = historyRows(h, {1}); // the brush run starts at step 1
      expect([for (final r in rows) '${r.child ? '  ' : ''}${r.code}>${r.state}'],
          ['flip>5', 'brush>4', '  brush>4', '  brush>3', '  brush>2', 'pencil>1', '>0']);
      expect([for (final r in rows.where((r) => r.child)) r.ordinal], [3, 2, 1]);
    });

    test('an empty history is the Start alone', () {
      final rows = historyRows(HistoryList.empty, {});
      expect(rows.length, 1);
      expect(rows.single.isStart, isTrue);
    });
  });

  group('historyRowStatus', () {
    final codes = ['pencil', 'brush', 'brush', 'brush', 'flip'];

    List<HistoryRowStatus> statuses(int pos, Set<int> expanded) {
      final h = _list(pos, codes);
      return [
        for (final r in historyRows(h, expanded))
          historyRowStatus(r, pos, expanded: r.run != null && expanded.contains(r.run!.first)),
      ];
    }

    const a = HistoryRowStatus.applied, c = HistoryRowStatus.current, u = HistoryRowStatus.undone;

    test('at the head, the newest row is current', () {
      expect(statuses(5, {}), [c, a, a, a]);
    });

    test('at the Start, everything is undone', () {
      expect(statuses(0, {}), [u, u, u, c]);
    });

    test('a collapsed run holding the position is current, whole or part', () {
      expect(statuses(4, {}), [u, c, a, a]);
      expect(statuses(3, {}), [u, c, a, a]);
      expect(statuses(2, {}), [u, c, a, a]);
      expect(statuses(1, {}), [u, u, c, a], reason: 'none of the run is applied');
    });

    test('an expanded run hands current to the step at the position', () {
      // rows: flip, brush header, brush>4, brush>3, brush>2, pencil, start
      expect(statuses(3, {1}), [u, a, u, c, a, a, a]);
      expect(statuses(1, {1}), [u, u, u, u, u, c, a]);
    });

    test('exactly one row is current, wherever the position is', () {
      for (var pos = 0; pos <= codes.length; pos++) {
        for (final expanded in [<int>{}, {1}]) {
          expect(statuses(pos, expanded).where((s) => s == c).length, 1, reason: 'pos $pos, $expanded');
        }
      }
    });
  });

  group('historyJumpDsl', () {
    test('back is UndoSteps, forward is RedoSteps, staying is nothing', () {
      expect(historyJumpDsl(7, 3), 'UndoSteps(4)');
      expect(historyJumpDsl(7, 0), 'UndoSteps(7)');
      expect(historyJumpDsl(3, 7), 'RedoSteps(4)');
      expect(historyJumpDsl(5, 5), isNull);
    });
  });

  test('a run reports how much of it is applied', () {
    const run = HistoryRun(2, 5, 'brush', 1);
    expect([for (var pos = 0; pos <= 8; pos++) run.appliedAt(pos)], [0, 0, 0, 1, 2, 3, 4, 4, 4]);
  });
}
