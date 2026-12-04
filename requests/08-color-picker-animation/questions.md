# Questions and answers

Asked 2026-12-04, after studying the `mkpx` harness, requests 06 and 07, and the color picker
page (`app/lib/editor/color_picker_page.dart`, `color_derive.dart`).

## 1. Concept

**Q.** What should the color picker animation show? (Several may be chosen.)

- The page, alive (recommended): a miniature of the color picker page. The marker roams the
  color square as the hue goes once around, the sliders follow, and the Shades and Harmonies
  strips recolor live, with the harmony chip stepping Analogous, Complement, Triad, Square.
  Colors come from the real picker math.
- One color in, many out: a single drop of color falls into the picker and fans out into a
  shade ramp and its harmonies, which then paint a small pixel scene (a gem or potion). The
  drop's hue changes each cycle.
- Harmony wheel: a perceptual color wheel with spokes that turn around it, morphing between
  the four harmony kinds, with the resulting swatches lined up below.
- Sprite recolored by the ramp: a small pixel-art character shaded with the nine-step ramp.

**A.** "The page, alive" and "One color in, many out", as separate alternatives.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256, 96x128 (portrait).

**A.** Both 128x128 and 64x64 each: four separate animations in total.

## 3. Caption

**Q.** Should the animation carry words? No words (recommended), a live hex code, or the word
COLOR.

**A.** No words.

## 4. Layers

**Q.** How should the layers be organized?

- Named, no empties (recommended): one named layer per element; a frame carries only the layers
  that hold pixels.
- Same stack every frame.

**A.** Named, no empties.
