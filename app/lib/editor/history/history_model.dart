// The History list's model (ADR 0063): the engine's history timeline, parsed, and its
// grouping into runs. Pure Dart, no engine and no widgets, so it is unit-tested directly.
//
// Vocabulary. A *step* is one undo record. The timeline holds every step the engine still
// keeps, oldest first, the undone (redoable) ones last; *pos* is how many are applied. A
// *state* is a position on that timeline: state 0 is the Start (nothing applied) and state k
// is "just after step k-1". Every row of the list stands for one state, and a jump is a
// move of pos to that state.
import 'dart:convert';

/// One history step: what made it, the frame it touched, and how it was used.
class HistoryStep {
  const HistoryStep(this.code, this.frame, [this.detail = const []]);

  /// The engine's operation code (`history::Op::code`), e.g. `brush`, `add_frame`.
  final String code;

  /// The 1-based position of the frame the step touched, or 0 when it is not about one frame
  /// (or that frame is not in the document right now).
  final int frame;

  /// How the operation was used (ADR 0069): the engine's detail parts, each `kind:value`
  /// (`k:h`, `deg:90`, `text:HELLO`); history_detail.dart turns them into words. Empty for a
  /// step with nothing to say beyond its name.
  final List<String> detail;
}

/// The engine's whole history timeline.
class HistoryList {
  const HistoryList(this.pos, this.steps);

  static const empty = HistoryList(0, []);

  /// How many of [steps] are applied; `steps.sublist(pos)` is the redo side.
  final int pos;
  final List<HistoryStep> steps;

  /// Parse `mkpx_history_json`: `{"pos":N,"steps":[["brush",2],["flip",2,["k:h"]],...]}`; a
  /// step's third element, when it has one, is its detail. Anything malformed
  /// reads as an empty history: the list then shows only the Start, and nothing can be
  /// jumped to that the engine does not have.
  factory HistoryList.parse(String source) {
    try {
      final m = json.decode(source) as Map<String, dynamic>;
      final steps = <HistoryStep>[
        for (final s in m['steps'] as List)
          HistoryStep(
            (s as List)[0] as String,
            (s[1] as num).toInt(),
            s.length > 2 ? [for (final p in s[2] as List) p as String] : const [],
          ),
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
    this.details = const [],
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

  /// What the row says under its name (ADR 0069): the detail of its step, or for a run's
  /// header the distinct details of its steps, newest first (one entry when they all share
  /// it). Empty when no step of the row has a detail; the row is then one line.
  final List<List<String>> details;

  bool get isStart => state == 0;
}

/// The distinct details of the steps [first] ..= [last], newest first, steps without one
/// left out.
List<List<String>> historyDetails(List<HistoryStep> steps, int first, int last) {
  final seen = <String>{};
  final out = <List<String>>[];
  for (var i = last; i >= first; i--) {
    final d = steps[i].detail;
    if (d.isNotEmpty && seen.add(d.join(''))) out.add(d);
  }
  return out;
}

/// The rows to show, newest on top and the Start last. A run of two or more steps is one
/// header row; when its first index is in [expanded], its steps follow it, newest first.
List<HistoryRow> historyRows(HistoryList h, Set<int> expanded) {
  final rows = <HistoryRow>[];
  for (final run in historyRuns(h.steps).reversed) {
    if (run.length == 1) {
      rows.add(HistoryRow(
        state: run.state,
        code: run.code,
        frame: run.frame,
        details: historyDetails(h.steps, run.first, run.last),
      ));
      continue;
    }
    rows.add(HistoryRow(
      state: run.state,
      code: run.code,
      frame: run.frame,
      run: run,
      details: historyDetails(h.steps, run.first, run.last),
    ));
    if (expanded.contains(run.first)) {
      for (var i = run.last; i >= run.first; i--) {
        rows.add(HistoryRow(
          state: i + 1,
          code: run.code,
          frame: run.frame,
          child: true,
          ordinal: i - run.first + 1,
          details: historyDetails(h.steps, i, i),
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

/// The `StepNote` line that tells the engine what the next Text or Emoji step says
/// (ADR 0069): [words] on one line, cut to 60 characters. The DSL is one statement per line
/// and `;` separates statements, so neither can pass through as it is.
String historyNoteDsl(String words) {
  var w = words.replaceAll(';', ',').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (w.runes.length > 60) w = '${String.fromCharCodes(w.runes.take(59))}…';
  return 'StepNote($w)'; // l10n-ignore: engine verb
}

/// The DSL for a jump from [pos] to [state], or null when there is nothing to do.
String? historyJumpDsl(int pos, int state) {
  if (state == pos) return null;
  // l10n-ignore-start: engine verbs
  return state < pos ? 'UndoSteps(${pos - state})' : 'RedoSteps(${state - pos})';
  // l10n-ignore-end
}
