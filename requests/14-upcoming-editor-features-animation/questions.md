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
