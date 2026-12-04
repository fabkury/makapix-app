# Questions and answers

Asked 2026-12-04, after studying the `mkpx` harness, requests 06 to 08, and the History list
(ADR 0063, `app/lib/editor/history/`).

## 1. Concept

**Q.** What should the History animation show? (Several may be chosen; each becomes a file.)

- Rewind the drawing (recommended): a small scene is drawn step by step while a History list
  grows beside it, one row per step. A finger taps an old row: the drawing jumps back several
  steps at once and the rows above dim. It taps the newest row: everything returns. Then it
  undoes all the way to the Start, which is also frame one, so the loop is seamless.
- Hold the Undo tile: close-up of the toolbar; a finger holds the Undo tile and the History
  sheet slides up.
- Time machine: no interface. A pixel character walks back along its own past drawings (the
  sketch, the line art, the colors), then leaps forward to the finished piece.

**A.** "Rewind the drawing" and "Time machine", separately, as alternatives. Two files.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, both.

**A.** 64x64.

## 3. Rows

**Q.** How do the list's rows stand for step names? Icons and color bars, no words
(recommended), or English words.

**A.** Icons and color bars, no words.

## 4. Layers

**Q.** How should the layers be organized? Named, no empties (recommended), or the same stack
every frame.

**A.** Named, no empties.
