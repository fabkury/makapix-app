# Questions and answers

Asked 2026-12-09, after listing the commits since the last production release (1.27.0+63),
reading `STATUS.md`, and reading requests 09 to 12 (how a layered animation is generated as DSL
and built with `mkpx`).

## 1. Concept

**Q.** What kind of animation should announce the Editor updates? Each concept you pick becomes
its own 128x128 layered `.mkpx` file.

- Feature reel (recommended): one card per feature inside a decorated, animated border: the
  feature's name written with the Text tool's fonts, plus a small moving pixel illustration of
  it. Cards change with a wipe; the last one loops back to the title.
- Cinema marquee: a pixel-art theater front at night: bulbs chase around a marquee sign,
  "COMING SOON" glows on top, and the feature names roll through the sign one at a time. Words
  only; the scene is the decoration.
- Rocket delivery: a small rocket crosses a starry sky towing banners; each banner carries one
  feature name, and stars and planets drift by in parallax. Words only, playful.

**A.** All three. Three files.

## 2. Features

**Q.** Which Editor updates go in? (The Live layers items stay out unless you pick the last
option, since Live layers are still beta-only.)

- Headline six (recommended): Frame controls pill, frames up to 4 seconds, 14 new fonts, grid
  divisions, straight freehand strokes with Constrain, and the Frames page preview.
- All ten public ones: the six above plus Follow while playing, Clear layer, bigger nudge
  arrows and layer eye, and missing-character boxes in the font picker.
- All, with Live layers items.

**A.** Headline six.

## 3. Heading

**Q.** What should the heading say? "Coming soon" (recommended), "Coming in 1.28", or "What's
new".

**A.** "Coming in 1.28".

## 4. Mood

**Q.** Which mood and colors? You decide (recommended), neon night, or warm and soft.

**A.** You decide.

## While it was being made

**User:** "To be clear, the app fix regarding the 'tofu' cropping needn't be in the animation."
(It was not among the six; nothing changed.)

## How it is built

    python make_scripts.py            # writes reel.txt, marquee.txt, rocket.txt
    mkpx run reel.txt     save:coming-in-1.28-feature-reel.mkpx     assert.roundtrip
    mkpx run marquee.txt  save:coming-in-1.28-cinema-marquee.mkpx   assert.roundtrip
    mkpx run rocket.txt   save:coming-in-1.28-rocket-delivery.mkpx  assert.roundtrip

`kit.py` holds the shared parts (pixel layers, the reader of the app's `.mkf` fonts, the script
writer); `reel.py`, `marquee.py` and `rocket.py` each compose one animation frame by frame as a
stack of named layers. The scripts are DSL only and the engine paints every pixel: rectangle
fills for the art, and one `MaskStamp` for each piece of writing, which is the verb the Text
tool commits with. The words are set in the app's bundled fonts, read from
`app/assets/pixel_fonts/`. All three pass `assert.roundtrip`, no frame carries an empty layer,
and each file opens on its first frame. They are plain v10 `.mkpx` (no Live layers) with no
frame over 1 s, so every released app opens them unchanged.

| File | Frames | Loop | Layers a frame |
|---|---|---|---|
| `coming-in-1.28-feature-reel.mkpx` | 140 | 17.5 s | 9 to 12 |
| `coming-in-1.28-cinema-marquee.mkpx` | 84 | 12.6 s | 12 to 13 |
| `coming-in-1.28-rocket-delivery.mkpx` | 84 | 12.6 s | 14 to 15 |

Checked: frames rendered by the engine from the saved files were compared by eye with the
generator's own previews. Nothing was opened in the app or on a device.

## Decided without asking

- **The six names and their second lines**, the same in all three files: Frame controls (step
  and play under any tool), 4-second frames (hold a frame longer), 14 new fonts (Latin and
  Cyrillic), Grid divisions (2, 4, 8 or 16 parts), Straight strokes (Constrain holds any
  brush), Frames preview (play on the Frames page). The marquee shortens the first second line
  to fit its board; the rocket's banner carries the names only, in capitals.
- **Fonts.** The heading and the feature names are set in two of the fourteen new fonts,
  Pixellari and Pixoid Sans Bold; the small lines in Everyday Slight. The big "1.28" of the reel's
  first card is Disco Party and the one on the neon sign is Retro Future.
- **Feature reel.** A border of chasing bulbs, a pink ribbon with the heading, a stage, the
  name under it and six progress dots. It opens on a "1.28" card, then one card per feature,
  each with a small moving picture: a pointer steps a bouncing ball with the Frame pill and
  then plays it; a stopwatch fills up to 4 s over a film strip; "Makapix" and "Пиксель" set in
  each of the fourteen fonts in turn, with the font's name; a mushroom under the grid at Off,
  2, 4, 8 and 16; a wobbly free stroke, then the same hand path held to a line once the
  Constrain pill is on; the Frames page with its preview bar unfolding and playing. Cards cut
  through a one-frame checker.
- **Cinema marquee.** A brick theater at night: a neon sign with the heading, searchlights,
  twinkling stars, bulbs chasing around the letter board, the names rolling through it from
  below, two poster cases, lit doors, a carpet, and a white cat that crosses the sidewalk once
  a loop.
- **Rocket delivery.** A rocket bobs in place while stars drift at three speeds over a
  scrolling moon surface; it tows a banner that rolls up and unrolls in a new color with each
  name. A ringed planet, a moon, a comet once a loop.
- **Loops.** The marquee and the rocket are seamless (every cycle divides the 84 frames). The
  reel returns to its "1.28" card.
- **Not shown anywhere:** the Live layers items, the Club updates, and the four smaller public
  changes (Follow, Clear layer, bigger nudge arrows and layer eye, missing-character boxes).
- **The 4-second card says what `main` does today.** If 1.28 ships without ADR 0085, that card
  would be wrong.
