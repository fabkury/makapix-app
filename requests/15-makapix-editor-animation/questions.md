# Questions and answers

Asked 2026-12-14, after reading requests 11 and 14 (how a layered animation is generated as DSL
and built with `mkpx`).

## 1. Concept

**Q.** What should the animation about the Makapix Editor show? Each concept you pick becomes
its own layered `.mkpx` file.

- A drawing draws itself (recommended): a miniature of the editor screen (canvas, palette row,
  tool row, film strip). A pointer picks tools and colors and builds a small sprite step by
  step, then plays the result. An undo sweep rewinds it to blank, so it loops.
- Layers pulled apart: a finished pixel scene splits into its layers, which float apart as a
  tilted stack, each one labeled, then slide back into one picture.
- Tool parade: the editor's tools march across a stage one after another, each doing its trick
  on the way.
- Pocket studio: a phone in a hand; the screen shows the editor, and what is drawn on it grows
  out of the phone into the world around. Loops by the art folding back in.

**A.** A drawing draws itself, Tool parade, and Pocket studio. Three files.

## 2. Size

**Q.** Which canvas size? 128 x 128 (recommended), 64 x 64, or 256 x 256.

**A.** 128 x 128.

## 3. Words

**Q.** Should it carry words? A few words (recommended: the name "Makapix Editor" plus short
labels where they help, set in the app's bundled fonts), name only, or no words.

**A.** A few words.

## 4. Fidelity

**Q.** How faithful to the real editor screen should any miniature UI be? Recognizable,
simplified (recommended), stylized, or as close as possible.

**A.** Recognizable, simplified.
