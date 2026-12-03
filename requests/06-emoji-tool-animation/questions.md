# Questions and answers

Asked 2026-12-03, after studying the `mkpx` harness and requests 04 and 05. The new
`SpriteStamp` verb (ADR 0059) makes the bundled emoji reachable from a DSL script.

## 1. Concept

**Q.** What should the Emoji tool animation show? (Several may be chosen.)

- Emoji party scene (recommended): a night scene builds itself one emoji at a time, then
  fireworks and confetti emoji loop above it.
- Size showcase: one emoji grows from 1x to 8x while small emoji orbit it.
- Emoji rain: dozens of different emoji fall like rain and pile up at the bottom.
- Mirror kaleidoscope: emoji stamped under four-way Symmetry.

**A.** Emoji party scene and Emoji rain. Two files.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256.

**A.** 128x128.

## 3. Layers

**Q.** How should the layers be organized?

- Named, no empties (recommended): one named layer per element; a frame carries only the layers
  that hold pixels.
- Same stack every frame.

**A.** Named, no empties.

## 4. Caption

**Q.** Should the animation carry a caption? No words (recommended), or the word EMOJI.

**A.** No words.
