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

## How it is built

    python make_scripts.py            # writes draw.txt, parade.txt, pocket.txt
    mkpx run draw.txt    save:makapix-editor-a-drawing-draws-itself.mkpx  assert.roundtrip
    mkpx run parade.txt  save:makapix-editor-tool-parade.mkpx             assert.roundtrip
    mkpx run pocket.txt  save:makapix-editor-pocket-studio.mkpx           assert.roundtrip

`kit.py` (taken from request 14) holds the pixel layers, the reader of the app's `.mkf` fonts
and the script writer; `parts.py` the miniature editor's colors, tool icons and pointer;
`draw.py`, `parade.py` and `pocket.py` each compose one animation frame by frame as a stack of
named layers. The scripts are DSL only and the engine paints every pixel: rectangle fills for
the art, and one `MaskStamp` (the Text tool's verb) for each piece of writing, set in the app's
bundled fonts. All three pass `assert.roundtrip`, no frame carries an empty layer, and each
file opens on its first frame. They are plain v10 `.mkpx` (no Live layers) with no frame over
1 s, so every released app opens them unchanged.

| File | Frames | Loop | Layers a frame |
|---|---|---|---|
| `makapix-editor-a-drawing-draws-itself.mkpx` | 117 | 14.0 s | 10 to 11 |
| `makapix-editor-tool-parade.mkpx` | 84 | 8.4 s | 11 to 12 |
| `makapix-editor-pocket-studio.mkpx` | 72 | 7.9 s | 5 to 12 |

Checked: frames rendered by the engine from the saved files were compared by eye with the
generator's own previews. Nothing was opened in the app or on a device.

## Decided without asking

- **A drawing draws itself.** The screen: a top bar with the name and undo/redo, a 16 x 16
  canvas at 4x over a checker, a film strip with a + and a play button, a line with the tool's
  name and "Frame 1 of 2", a 12-color palette row and a row of eight tool icons. A pointer
  picks Pencil and traces a chick's outline, fills it with Bucket, pencils the beak, feet, eye
  and wing, adds a second frame, nudges it up with Move, and plays the two frames (the chick
  hops). Then it holds Undo and everything rewinds to an empty canvas, which is also the first
  frame, so the loop is seamless.
- **Tool parade.** Pencil, Eraser, Bucket, Gradient, Select, Mirror and Text walk left to right
  on two legs over a floor of palette swatches that light up under them. Each carries a small
  canvas on a stick that shows its trick in a 12-frame cycle: a zigzag being drawn, a patch
  being erased, a circle flooding, a turning gradient, marching ants around a heart, a
  butterfly drawn on both sides of an axis, "Abc" being typed. The heading names the tool at
  the center. Seamless (every cycle divides the 84 frames).
- **Pocket studio.** A hand holds a phone with the editor on it at night. A stem is drawn on
  the phone's canvas and keeps growing out of the top of the phone into a flower; a butterfly
  drawn on the canvas flies out; stars come on, the sky warms up, and "Makapix Editor, a
  studio in your pocket" appears. Then everything folds back into the phone and the canvas is
  empty again, as on the first frame.
- **Words.** "Makapix Editor" in all three (Pixoid Sans in the small screen, Pixellari as a
  heading), tool names, the frame counter, and the one line "a studio in your pocket". English
  only.
- **The miniature is not a copy of the app.** It keeps the dark look and the order of the
  parts (canvas, film strip, tool options, palette, tools), but the icons are redrawn at
  10 x 10, undo/redo sit in a top bar, and a mouse-style arrow stands in for a finger.
- **Tools shown** are ones the app has; Move stands in the first file's tool row where the
  parade has no Move walker (seven walkers divide the loop evenly).
