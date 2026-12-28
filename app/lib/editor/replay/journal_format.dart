/// The Journal's on-disk grammar (ADR 0003) — pure: no dart:io, no engine.
///
/// A Journal is plain UTF-8 text, one record per line:
///
/// ```
/// #mkpxj 1
/// # chapter 1 t=2026-08-11T14:03:22.418Z base=none reason=fresh
/// +0 NewDocument(64,64)
/// +0 SetSeed(1754921002418)
/// +1234 PointerDown(10,12)
/// +16 PointerMove(11,12)
/// # marker 1a2b3c4d5e6f0718
/// # chapter 2 t=... base=chapter-0002.mkpx reason=import
/// ...
/// ```
///
/// Every directive is `#`-prefixed, which the engine's `run_script` skips — so a chapter's
/// action tail with the `+<delta-ms> ` prefixes stripped is a directly valid mkpx script
/// (the on-device validation path). Deltas are milliseconds since the previous action line
/// in the same chapter (the chapter header's `t` for the first). Chapter headers tolerate
/// unknown trailing `key=value` fields (forward compatibility).
library;

import 'dart:convert';
import 'dart:typed_data';

/// The Journal epoch this build RECORDS under (ADR 0015). Epoch 2 is the interaction-policy
/// semantics of ADRs 0010-0014: structural verbs preserve the active target by identity, so a
/// journal recorded under epoch 1 can replay to a different result than the session that produced
/// it. Epoch 3 (ADR 0024): a Bucket tap arms the Repeat record, so a `Repeat()` that follows a
/// fill re-fills rather than re-running the earlier adjustment or transform. Epoch 4 (ADR 0036):
/// brush stamps are exactly `size` wide — even sizes used to collapse onto the odd size below, so
/// a pre-fix journal's even-size Pencil/Brush/Eraser/Dodge/Burn strokes replay one pixel
/// narrower than they were recorded. Epoch 5 (ADR 0042): a Move tool commit arms the Repeat
/// record, so a `Repeat()` that follows a move moves again rather than re-running the earlier op.
/// Epoch 6 (ADR 0044): an Eraser step arms the Repeat record, so a `Repeat()` that follows an
/// erase erases that shape again rather than re-running the earlier op. Epoch 7 (ADR 0049):
/// Invert, the Gradient commit and the figure commits arm the Repeat record, so a `Repeat()`
/// that follows one of them runs it again rather than re-running the earlier op. Epoch 8
/// (ADR 0070): with no selection, `RotateDraftBegin` / `RotateDraftBeginFrame`, the quarter turns
/// `RotateLayer` / `RotateFrame` and a `Repeat()` of either pivot on the center of what is drawn
/// rather than on the canvas center, so an older journal's rotation of off-center art replays to
/// a different place. The same holds for the Resize tool's `ScaleDraftBegin` /
/// `ScaleDraftBeginFrame`, `ScaleLayer` / `ScaleFrame` and their `Repeat()`. Epoch 9 (ADR 0072):
/// on a Shape or Line layer those same Rotate and Resize verbs change the figure's settings where
/// they used to be refused, and a Transform effect there draws the figure afresh instead of
/// resampling its pixels (only builds with Live layers switched on ever recorded such a journal).
/// Epoch 10 (ADR 0079): with no selection, the Rotate, Resize and Flip verbs do nothing on an
/// empty layer (Frame scope: a frame of empty layers) where they used to record a step and arm
/// the Repeat record, so an older journal's `Undo()` or `Repeat()` after one of them replays to a
/// different result. Epoch 11 (ADR 0085): a frame may last up to 4 s where the ceiling was 1 s,
/// so an older journal's `SetFrameDurations` / `ScaleFrameDurations` (the Frames page sends what
/// was asked and lets the engine pin it) that was pinned at 1 s replays to the longer duration.
/// Only timing differs, never pixels. Epoch 12 (ADR 0088): `CopyLayerToFrames` /
/// `CopyLayersToFrames` make the copy (of several, the topmost) the active layer of every frame
/// that receives one, where each frame's active layer used to stay the layer it was, so an older
/// journal's strokes on such a frame after the copy replay onto the copy.
/// Epoch 13 (ADR 0094): the Line tool sweeps a round brush where it swept a square one, so in an
/// older journal a line wider than one pixel, or an anti-aliased one, replays rounder and, off the
/// axes, thinner than it was recorded. Epoch 14 (ADR 0096): Dodge and Burn honor `SetAA`, so an
/// older journal's round stroke of either, made while AA was on for another tool, replays with a
/// soft edge where it was recorded hard. Epoch 15 (ADR 0101): `FlipH` / `FlipV` and their
/// `Repeat()` mirror the settings of a Shape, Line, Gradient or Curve layer where they used to be
/// refused, and `FlipFrameH` / `FlipFrameV` take such a layer along where they used to leave it
/// in place (only builds with Live layers switched on ever recorded such a journal).
/// Epoch 16 (ADR 0102): an Ellipse along the canvas axes is the midpoint ellipse of its box, so
/// in an older journal a hard-edged circle or oval (Shape, Select Oval) replays a few pixels
/// different at its rim: symmetric where it was lopsided, and a filled or thick one of an even
/// size 2 px larger, the box it was dragged in. A turned ellipse's fill and thick outline reach
/// half a pixel further, one on a quarter turn is the unturned one, and a Live circle that the
/// Rotate tool turns keeps angle 0.
/// Nothing branches on the epoch — it exists so the artifact says which semantics made it, and so
/// the next fork has a boundary to point at.
const int kJournalEpoch = 16;

/// The version header — always the Journal's first line. This is what new Journals are WRITTEN
/// with; [journalEpochOf] decides what is READ, and it accepts every past epoch.
const String kJournalVersionHeader = '#mkpxj $kJournalEpoch';

/// The epoch named by a Journal's first line, or null when the line is not a version header at
/// all. Every epoch ever written must stay readable here: a header this function rejects makes
/// [JournalRecorder.attachResume] treat the file as foreign and rename it aside, which would
/// discard the artist's entire replay history.
int? journalEpochOf(String firstLine) {
  final t = firstLine.trim();
  if (!t.startsWith('#mkpxj ')) return null;
  final e = int.tryParse(t.substring('#mkpxj '.length).trim());
  if (e == null || e < 1 || e > kJournalEpoch) return null;
  return e;
}

/// The Journal's file name inside a drawing's folder.
const String kJournalFileName = 'journal.mkpxj';

/// The immutable chapter-base file name for chapter [seq] (compact `.mkpx` bytes).
String chapterBaseFileName(int seq) => 'chapter-${seq.toString().padLeft(4, '0')}.mkpx'; // l10n-ignore: file name

/// Render one action line: `+<delta-ms> <verbatim dsl>`.
String actionLine(int deltaMs, String dsl) => '+$deltaMs $dsl';

/// Render a marker line for the autosave byte-hash (16 lowercase hex digits of FNV-1a-64).
String markerLine(int fnv64) =>
    '# marker ${(fnv64 & 0x7FFFFFFFFFFFFFFF).toRadixString(16).padLeft(16, '0')}'; // l10n-ignore: journal wire format

/// Render a chapter header. [t] is stamped in UTC; [base] is a chapter-base file name or
/// null for a from-empty chapter; [reason] is diagnostic (fresh/open/club/import/reanchor).
String chapterHeaderLine(int seq, DateTime t, String? base, String reason) =>
    '# chapter $seq t=${t.toUtc().toIso8601String()} base=${base ?? 'none'} reason=$reason'; // l10n-ignore: journal wire format

/// One parsed action: the delta and the verbatim DSL text (which may itself contain
/// `;`-separated statements — recorded and replayed as one line).
class JournalAction {
  const JournalAction(this.deltaMs, this.dsl);
  final int deltaMs;
  final String dsl;
}

/// One parsed chapter: its header fields plus the action lines in order. [base] is null for
/// a from-empty chapter (guaranteed by the recorder to begin with a `NewDocument` action).
class JournalChapter {
  JournalChapter({required this.seq, required this.t, required this.base, required this.reason});
  final int seq;
  final DateTime t;
  final String? base;
  final String reason;
  final List<JournalAction> actions = [];
}

/// A fully parsed Journal (the replay driver's model — offsets and markers are the
/// scanner's business, not this one's).
class ParsedJournal {
  ParsedJournal(this.chapters, {this.epoch = kJournalEpoch});
  final List<JournalChapter> chapters;

  /// The epoch its version header named (ADR 0015). Below [kJournalEpoch] means the actions were
  /// recorded under older engine semantics, so this replay may diverge from the original session.
  final int epoch;
  int get actionCount => chapters.fold(0, (n, c) => n + c.actions.length);
}

/// Parse a marker line; null when [line] is not one.
int? parseMarkerLine(String line) {
  if (!line.startsWith('# marker ')) return null;
  return int.tryParse(line.substring('# marker '.length).trim(), radix: 16); // l10n-ignore: journal wire format
}

/// Parse a chapter header; null when [line] is not one. Unknown trailing `key=value`
/// fields are ignored.
JournalChapter? parseChapterHeaderLine(String line) {
  if (!line.startsWith('# chapter ')) return null;
  final parts = line.substring('# chapter '.length).trim().split(RegExp(r'\s+')); // l10n-ignore: journal wire format
  if (parts.isEmpty) return null;
  final seq = int.tryParse(parts.first);
  if (seq == null) return null;
  DateTime? t;
  String? base;
  var reason = '';
  for (final kv in parts.skip(1)) {
    final eq = kv.indexOf('=');
    if (eq <= 0) continue;
    final key = kv.substring(0, eq), value = kv.substring(eq + 1);
    switch (key) {
      case 't':
        t = DateTime.tryParse(value);
      case 'base':
        base = value == 'none' ? null : value;
      case 'reason':
        reason = value;
      default: // unknown field — forward compatible
    }
  }
  if (t == null) return null;
  return JournalChapter(seq: seq, t: t, base: base, reason: reason);
}

/// Parse an action line (`+<delta-ms> <dsl>`); null when [line] is not one.
JournalAction? parseActionLine(String line) {
  if (!line.startsWith('+')) return null;
  final sp = line.indexOf(' ');
  if (sp <= 1) return null;
  final delta = int.tryParse(line.substring(1, sp));
  if (delta == null || delta < 0) return null;
  return JournalAction(delta, line.substring(sp + 1));
}

/// Parse a whole Journal text into chapters for the replay driver. Returns null when the
/// version header is missing/unsupported. Directive lines it doesn't recognize (and marker
/// lines) are skipped — the format is additive.
ParsedJournal? parseJournal(String text) {
  final lines = const LineSplitter().convert(text);
  if (lines.isEmpty) return null;
  final epoch = journalEpochOf(lines.first);
  if (epoch == null) return null;
  final chapters = <JournalChapter>[];
  for (final raw in lines.skip(1)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final chapter = parseChapterHeaderLine(line);
    if (chapter != null) {
      chapters.add(chapter);
      continue;
    }
    final action = parseActionLine(line);
    if (action != null && chapters.isNotEmpty) {
      chapters.last.actions.add(action);
    }
    // Anything else (markers, future directives) is skipped.
  }
  return ParsedJournal(chapters, epoch: epoch);
}

/// A [ParsedJournal] flattened for sequential execution: the actions in journal order, the
/// chapter-base file to load BEFORE the action at each boundary index, and each action's
/// recorded delta (the pacing signal — `visible_index.dart`'s working time). Shared by the
/// Replay viewer's host and the Timelapse export pipeline so the two can never disagree
/// about what a position means.
class FlatJournal {
  FlatJournal._(this.actions, this.chapterBaseAt, this.deltasMs);

  final List<String> actions; // verbatim DSL, prefix-stripped
  final Map<int, String> chapterBaseAt; // action index -> base file name

  /// `deltasMs[i]` = milliseconds between action `i` and the previous line of its chapter (the
  /// chapter header's `t` for a chapter's first action). Saturated at the Int32 maximum (~24.8
  /// days): every consumer clamps gaps far below that, and a month-long pause must not wrap
  /// into a negative delta.
  final Int32List deltasMs;

  static FlatJournal from(ParsedJournal parsed) {
    final actions = <String>[];
    final baseAt = <int, String>{};
    final deltas = Int32List(parsed.actionCount);
    for (final c in parsed.chapters) {
      if (c.base != null) baseAt[actions.length] = c.base!;
      for (final a in c.actions) {
        deltas[actions.length] = a.deltaMs > 0x7FFFFFFF ? 0x7FFFFFFF : a.deltaMs;
        actions.add(a.dsl);
      }
    }
    return FlatJournal._(actions, baseAt, deltas);
  }
}

/// One physical line of a journal file with its BYTE extent — the trim/repair unit.
/// [end] is exclusive and includes the trailing newline byte(s).
class ScannedLine {
  const ScannedLine(this.start, this.end, this.text);
  final int start;
  final int end;
  final String text;
}

/// The scanner's result: complete lines (each ending in `\n` in the file) plus whether a
/// torn trailing fragment (no final newline — a crash mid-append) follows them.
class JournalScan {
  const JournalScan(this.lines, this.tornTailStart);

  final List<ScannedLine> lines;

  /// Byte offset where a torn (newline-less) trailing fragment begins, or null when the
  /// file ends cleanly. Repair = truncate to this offset.
  final int? tornTailStart;
}

/// Scan raw journal bytes into complete lines with byte offsets (UTF-8 decoded per line,
/// malformed sequences replaced). Works on bytes — layer/palette names in DSL text can be
/// multi-byte, so string indices would lie about file offsets.
JournalScan scanJournalBytes(Uint8List bytes) {
  final lines = <ScannedLine>[];
  var start = 0;
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] == 0x0A) {
      var textEnd = i;
      if (textEnd > start && bytes[textEnd - 1] == 0x0D) textEnd--; // tolerate CRLF
      lines.add(ScannedLine(start, i + 1, utf8.decode(bytes.sublist(start, textEnd), allowMalformed: true)));
      start = i + 1;
    }
  }
  return JournalScan(lines, start < bytes.length ? start : null);
}
