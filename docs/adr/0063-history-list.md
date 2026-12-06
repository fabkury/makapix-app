# The History list: named steps, and many undone or redone in one tap

*ADR 0069 (2026-12-06) added a detail line and a tool icon to each row, and replaced the ▶
mark of the current row with the row's own blue icon.*

**Decided and implemented 2026-12-04** (user request; two design discussions and a two-round
interview). Engine: `history::Op` on every `Record`, `Document::history_json`, the verbs
`UndoSteps` / `RedoSteps` (`crates/engine/src/history.rs`, `session/parse.rs`), FFI
`mkpx_history_json`, CLI probe `history`. Shell: `app/lib/editor/history/` (model, names,
sheet) and `_openHistory` in `editor_page.toolgrid.dart`.

**What.** Holding the Undo or the Redo tile (right-click on desktop) opens **History**: a bottom
sheet that lists every step the engine still keeps, newest on top, the **Start** last. A tap on
a row moves the document there, undoing or redoing as many steps as it takes, and the sheet
stays open. The canvas above the sheet is the preview, so the sheet's scrim is transparent.
Steps that were undone stay in the list, dimmed, until a new edit drops them.

**User decisions.**

- The name is **History**.
- A **bottom sheet**, not a page: the canvas must stay in view.
- **Newest on top.**
- **Runs collapse.** Consecutive steps of the same operation on the same frame are one row
  (`Brush ×12`). A tap on it takes the whole run; its arrow opens it to one row per step.
- Entry points: the hold on either tile, a **☰ → History** item, and a keyboard command
  (`edit.history`, Primary+Alt+Z).
- **About 45 grouped names**, not one per verb: one per tool, one per adjustment, a handful for
  layer and frame operations.
- **A repeated or echoed step reads as the operation it re-executed**, never as "Repeat".

**How a step gets its name.** `Session::history_op` maps every `Action` to an `Op` in one
exhaustive `match`: a new verb does not compile until it is named. `exec` stores it in
`Session::op` before the verb runs. An edit keeps the name it BEGAN with (`EditScope::op`), so a
stroke that another verb's settle commits is still the stroke. Three places set the name
themselves, because the verb that commits is not the operation: a Stroke Draft commit (the
Draft's tool), `run_op` (the operation a Repeat or an Echo re-executes), and import (not a DSL
verb). The Move, Rotate and Scale draft commits pass their own name directly.

`Op::code()` is a stable string. The shell maps it to a translated name
(`history_l10n.dart`), mostly the tool's or the command's existing string; a code the shell does
not know reads as the generic "Edit". `test/history_l10n_test.dart` reads the engine's list from
its source and fails when the two sides differ.

**The list.** `history_json` is `{"pos":N,"steps":[["brush",2],...]}`: oldest first, the undone
steps last, `pos` of them applied. The number is the 1-based position of the frame the step
touched, in the document as it stands now, or 0. The sheet shows it only in an animation.

Runs are computed over the whole timeline and do not break at the position, so a jump never
changes which rows exist: no row moves under the finger. A collapsed run that holds the position
shows how far in it is (`2 / 5`).

**The jump.** `UndoSteps(n)` and `RedoSteps(n)` are exactly n `Undo()` or `Redo()`, with one
memory census for the whole jump, and stop at either end of the history. The shell sends one
through `_act`, the funnel a tap on the Undo tile takes, so the Journal records one line per
jump. The verbs are new, so the journal epoch does not move (the ADR 0040 rule). They are
replay-visible, and timelapse pacing sees one event per jump.

**Rules.**

- The list is what the engine keeps, not a log of the session: the per-frame cap, the byte
  budget, and an editor unmount all shorten it. The Start is the state before the oldest kept
  step, not the blank canvas.
- Inside a Move draft or a Stroke Draft the hold does nothing. There the Undo tile does not step
  the history (it discards the draft, or takes back the Draft's last stroke).
- The hold works on a disabled tile and on the Redo tile's Repeat face.
- History is not in `.mkpx`, and neither is `Op`.

**Declined.** Thumbnails per row (memory and time for little gain over the live canvas). Two
lists, one per button. Hold-to-auto-repeat on the tiles, which would have taken the same
gesture. A name per verb.

**Mine, not asked.**

- `FillSelection` is a Bucket step: two rows both named "Fill" would say nothing.
- The Scale image command has its own name, apart from Resize canvas.
- Changes to a layer's opacity, visibility, lock, blend mode and name share one name, the
  existing "Layer options".
- No control tip: Undo and Redo are action tiles and have no tool tip either.
- German calls the list "Protokoll": the glossary reserves "Verlauf" for the gradient.

**Not verified.** The sheet on a tablet or in landscape, and the keyboard shortcut on a physical
keyboard. `flutter test test_engine/editor_history_test.dart` covers the portrait phone flow
against the real engine.
