# Undo steps are billed for the pixels they keep, and share a limit with the document

**Decided 2026-12-15** (the scope, the rule for the floor, and staying silent are the user's
choices). Engine only: `crates/engine/src/history.rs` (`FrameContent::retained_bytes`,
`SHARED_LIMIT`, `Document::push_record`). Tests in `crates/engine/tests/scenarios.rs`.

Undo history has a 96 MiB byte budget, so that the drawing and its history stay under the ~1 GiB
at which Android's allocator kills the app (`docs/memlab/REPORT.md`). While measuring a larger
canvas, two ways past that budget turned up, both reachable at the current 512 cap:

- **A step that replaces a whole frame was billed as almost free.** `FrameContent` records (a Move,
  Rotate or Scale at frame scope, the frame eraser, a layer merge) counted 256 bytes per layer and
  not the old pixels they keep. 140 whole-frame moves of a fully painted 10-layer 512x512 drawing,
  10 MiB of pixels, abort the engine on a Pixel 10 Pro XL.
- **The newest eight steps were kept whatever their size.** Flipping a 200-frame fully painted
  animation nine times does the same.

Two rules close them:

- **Every record is billed for what it keeps.** `FrameContent` now stores the bytes its before-side
  holds beyond the live frame, the number `DocStructure` has stored since ADR 0031. An edit that
  replaces no pixels (a rename, an opacity) is still next to free.
- **The floor of eight holds only while the document and the history fit 512 MiB together.** Past
  that the oldest steps go, down to the newest one, which is always kept. The check runs when a step
  is recorded; Undo and Redo only move pixels between the two sides.

What an artist sees: small and medium drawings keep their depth. A fully painted 10-layer 512x512
drawing keeps 8 whole-frame moves instead of 128, a 60 MiB animation keeps 7 whole-animation flips
instead of 8, and a 200 MiB one keeps 1. Nothing announces it: the History list (ADR 0063) already
shows which steps remain.

Alternatives rejected:

- **The 96 MiB budget always wins, newest step excepted**: simplest, but a 60 MiB animation would
  drop from 8 such steps to 1 with memory to spare.
- **No step is sure to stay**: the tightest bound, but a very large edit could not be undone at all.
- **A note in the History list, or a toast, when steps are dropped**: steps were always dropped
  silently, and the list is the place that shows it.

Consequences:

- A Journal that undoes past a step that is now dropped replays to a different picture. This is the
  fork ADR 0015 accepts, and as with the billing change of ADR 0031 the epoch stays where it is.
- The bill is an upper bound: pixels that another frame shares are counted too, so a frame edit in
  an animation of duplicates can drop steps a little early.
- **Open margin.** An edit makes its new pixels before the steps it pushes out are dropped, so a
  whole-animation edit peaks at three times the document. At 310 MiB, just under the hard document
  budget, the headless harness on the Pixel survived 20 flips but peaked at 3.0 GB resident. The app
  itself was not tested there. Dropping the kept step before such an edit would lower the peak, at
  the price of losing it when the edit is then refused.
