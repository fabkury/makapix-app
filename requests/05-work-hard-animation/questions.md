# Questions and answers

Asked 2026-12-03, after studying the `mkpx` harness, the DSL verb catalog and request 04.

## 1. Concept

**Q.** What should the "work hard" animation show?

- Blacksmith forge (recommended): a smith hammers at an anvil, sparks fly on each strike, and
  every blow forges one more letter of WORK HARD in glowing metal that cools to steel.
- Ant hauling the words: a tiny ant pushes the giant letters across the ground one by one until
  the phrase is assembled.
- Night-shift desk: a figure typing at a desk by a window while the moon crosses the sky and the
  sun rises; WORK HARD is typed out on the monitor letter by letter.
- Pickaxe miner: a miner chips at a rock wall to reveal WORK HARD in gold ore.

**A.** "All 1, 2 and 3, separately." Three files: the forge, the ant, the night shift.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256, 128x64.

**A.** 128x128.

## 3. Layers

**Q.** How should the layers be organized?

- Named, no empties (recommended): one named layer per element; a frame carries only the layers
  that hold pixels.
- Same stack every frame, even when some layers are empty.

**A.** Named, no empties.

## 4. Lettering

**Q.** How should the words be lettered?

- Custom chunky pixel letters (recommended), drawn with engine tools. The DSL has no text verb,
  so the Text tool's fonts are not reachable from `mkpx`.
- A bundled bitmap font, rasterized by the generator and stamped with Pencil taps.

**A.** Custom chunky pixel letters.

## How it is built

    python make_scripts.py                                   # writes forge.txt, ant.txt, nightshift.txt
    mkpx run forge.txt      save:work-hard-forge.mkpx
    mkpx run ant.txt        save:work-hard-ant.mkpx
    mkpx run nightshift.txt save:work-hard-nightshift.mkpx

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel (rectangle selections, one `FillSelection` per color). All three
scripts pass `assert.roundtrip`, and no frame of any file carries an empty layer.

## Decided without asking

- **Lettering.** One 5x7 face for the seven letters the phrase needs, drawn at scale 3 in the
  forge (two lines) and scale 2 in the other two. The words always read WORK HARD.
- **Forge** (`work-hard-forge.mkpx`, 69 frames, 6.47 s, 6 to 9 layers a frame). A smith strikes
  an ingot eight times; each blow throws sparks and one more letter appears white-hot, then
  cools through yellow, orange and red to beveled steel. A gleam crosses the finished phrase
  and the loop restarts. Layers: Workshop, Furnace, Fire, Steel letters, Hot letters, Gleam,
  Anvil, Ingot, Smith, Sparks.
- **Ant** (`work-hard-ant.mkpx`, 156 frames, 11.71 s, 6 to 10 layers). An ant pushes the letters
  in from the left one at a time, D first so the row fills right to left, sweating and raising
  dust, and trots back for the next. At the end the phrase does a wave and the ant jumps.
  Layers: Sky, Sun, Clouds, Hills, Ground, Letters, Carried letter, Dust, Ant, Sweat, Cheer.
- **Night shift** (`work-hard-nightshift.mkpx`, 62 frames, 7.54 s, 13 to 17 layers). Seen from
  behind, a worker types WORK HARD on a CRT, one letter every six frames, while in the window
  the moon crosses, the city lights go out and the sun rises; the wall clock runs from 22:00 to
  06:00, the coffee stops steaming, the lamp goes off, and the worker stretches. Layers: Wall,
  Window sky, Stars, Moon and sun, Skyline, Window frame, Clock, Desk, Lamp light, Lamp, Mug,
  Steam, Monitor, Screen text, Cursor, Keyboard, Worker.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
