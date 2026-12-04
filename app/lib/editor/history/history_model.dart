// The History list's model (ADR 0063): the engine's history timeline, parsed, and its
// grouping into runs. Pure Dart, no engine and no widgets, so it is unit-tested directly.
//
// Vocabulary. A *step* is one undo record. The timeline holds every step the engine still
// keeps, oldest first, the undone (redoable) ones last; *pos* is how many are applied. A
// *state* is a position on that timeline: state 0 is the Start (nothing applied) and state k
// is "just after step k-1". Every row of the list stands for one state, and a jump is a
// move of pos to that state.
import 'dart:convert';

/// One history step: what made it and the frame it touched.
class HistoryStep {
  const HistoryStep(this.code, this.frame);

  /// The engine's operation code (`history::Op::code`), e.g. `brush`, `add_frame`.
  final String code;

  /// The 1-based position of the frame the step touched, or 0 when it is not about one frame
  /// (or that frame is not in the document right now).
  final int frame;
}

/// The engine's whole history timeline.
class HistoryList {
  const HistoryList(this.pos, this.steps);

  static const empty = HistoryList(0, []);

  /// How many of [steps] are applied; `steps.sublist(pos)` is the redo side.
  final int pos;
  final List<HistoryStep> steps;

  /// Parse `mkpx_history_json`: `{"pos":N,"steps":[["brush",2],...]}`. Anything malformed
  /// reads as an empty history: the list then shows only the Start, and nothing can be
  /// jumped to that the engine does not have.
  factory HistoryList.parse(String source) {
    try {
      final m = json.decode(source) as Map<String, dynamic>;
      final steps = <HistoryStep>[
        for (final s in m['steps'] as List) HistoryStep((s as List)[0] as String, (s[1] as num).toInt()),
      ];
      final pos = (m['pos'] as num).toInt().clamp(0, steps.length);
      return HistoryList(pos, steps);
    } catch (_) {
      return empty;
    }
  }
}

/// A maximal stretch of consecutive steps with the same operation on the same frame. Runs are
/// computed over the whole timeline and do NOT break at the position, so jumping never
/// changes which rows exist: a row never moves under the finger.
class HistoryRun {
  const HistoryRun(this.first, this.last, this.code, this.frame);

  /// Index of the run's oldest and newest step.
  final int first, last;
  final String code;
  final int frame;

  int get length => last - first + 1;

  /// The state a tap on the collapsed run jumps to: just after its newest step.
  int get state => last + 1;

  /// How many of the run's steps are applied at [pos] (0 ..= length).
  int appliedAt(int pos) => (pos - first).clamp(0, length);
}

/// [steps] grouped into runs, oldest first.
List<HistoryRun> historyRuns(List<HistoryStep> steps) {
  final runs = <HistoryRun>[];
  var start = 0;
  for (var i = 1; i <= steps.length; i++) {
    if (i == steps.length || steps[i].code != steps[start].code || steps[i].frame != steps[start].frame) {
      runs.add(HistoryRun(start, i - 1, steps[start].code, steps[start].frame));
      start = i;
    }
  }
  return runs;
}

/// One row of the list.
class HistoryRow {
  const HistoryRow({
    required this.state,
    required this.code,
    required this.frame,
    this.run,
    this.child = false,
    this.ordinal = 0,
  });

  /// The state a tap jumps to. 0 for the Start row.
  final int state;

  /// The operation code; empty for the Start row.
  final String code;
  final int frame;

  /// The run this row is the header of (a run of two or more steps), else null.
  final HistoryRun? run;

  /// A single step shown inside an expanded run.
  final bool child;

  /// For a child: its 1-based place in the run, oldest = 1.
  final int ordinal;

  bool get isStart => state == 0;
}

/// The rows to show, newest on top and the Start last. A run of two or more steps is one
/// header row; when its first index is in [expanded], its steps follow it, newest first.
List<HistoryRow> historyRows(HistoryList h, Set<int> expanded) {
  final rows = <HistoryRow>[];
  for (final run in historyRuns(h.steps).reversed) {
    if (run.length == 1) {
      rows.add(HistoryRow(state: run.state, code: run.code, frame: run.frame));
      continue;
    }
    rows.add(HistoryRow(state: run.state, code: run.code, frame: run.frame, run: run));
    if (expanded.contains(run.first)) {
      for (var i = run.last; i >= run.first; i--) {
        rows.add(HistoryRow(
          state: i + 1,
          code: run.code,
          frame: run.frame,
          child: true,
          ordinal: i - run.first + 1,
        ));
      }
    }
  }
  rows.add(const HistoryRow(state: 0, code: '', frame: 0));
  return rows;
}

/// How a row relates to the current position.
enum HistoryRowStatus {
  /// Every step the row stands for is applied, and the position is past it.
  applied,

  /// The row is where the document is now.
  current,

  /// The row's steps are undone (redoable).
  undone,
}

/// The status of [row] at position [pos]. A collapsed run is `current` when the position is
/// anywhere inside it (its header then shows how far in); an expanded run leaves `current`
/// to the child at the position, so exactly one row is ever marked.
HistoryRowStatus historyRowStatus(HistoryRow row, int pos, {required bool expanded}) {
  final run = row.run;
  if (run != null) {
    final applied = run.appliedAt(pos);
    if (applied == 0) return HistoryRowStatus.undone;
    if (pos > run.state) return HistoryRowStatus.applied;
    return expanded ? HistoryRowStatus.applied : HistoryRowStatus.current;
  }
  if (row.state == pos) return HistoryRowStatus.current;
  return row.state < pos ? HistoryRowStatus.applied : HistoryRowStatus.undone;
}

/// The DSL for a jump from [pos] to [state], or null when there is nothing to do.
String? historyJumpDsl(int pos, int state) {
  if (state == pos) return null;
  // l10n-ignore-start: engine verbs
  return state < pos ? 'UndoSteps(${pos - state})' : 'RedoSteps(${state - pos})';
  // l10n-ignore-end
}
