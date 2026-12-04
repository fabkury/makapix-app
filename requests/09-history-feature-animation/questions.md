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

## How it is built

    python make_scripts.py                                        # writes the two .txt scripts
    mkpx run rewind.txt       save:history-rewind.mkpx
    mkpx run time-machine.txt save:history-time-machine.mkpx

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel. Both scripts pass `assert.roundtrip`, and no frame carries an empty
layer.

## Decided without asking

- **One picture in both files.** A house under a sun, made in six steps: sky, sun, ground,
  house, roof, door and windows.
- **Rewind** (`history-rewind.mkpx`; 55 frames, 11.1 s, 3 to 14 layers a frame). The picture is
  drawn step by step, the tile of the tool in use lit. A finger holds the Undo tile; the canvas
  slides aside and the History list opens with one row per step, newest on top, the Start
  last. Each row is the step's tool glyph and a bar in the color it painted. Four taps: back
  four steps, forward to the newest, back two, and to the Start. Undone rows dim, the current
  row carries the marker, and the Redo tile wakes while steps are undone. The list closes on
  the empty canvas, which is the first frame. Each step of the picture is its own layer (Sky,
  Sun, Ground, House, Roof, Door and windows), under Backdrop and Canvas and below Toolbar,
  History, Steps, Marker, Tap, Finger.
- **The list sits beside the canvas**, not under it as the real bottom sheet does: seven rows
  do not fit under a canvas at 64 pixels.
- **Time machine** (`history-time-machine.mkpx`; 49 frames, 6.3 s, 5 to 7 layers a frame). A
  gallery wall with the picture at four stages, left to right: sketch, line art, flat colors,
  finished. A plaque under each shows one pip per stage reached. The artist starts at the
  finished picture, walks left past each earlier one (its frame lights up as they stop), then
  leaps back to the finished one in a single jump with a trail. Layers: Wall, Floor, Pictures,
  Plaques, Trail, Artist, Dust.
- **Frame durations vary**: short while something moves, long on each state worth reading.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
