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
