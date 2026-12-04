# Questions and answers

Asked 2026-12-04, after studying the `mkpx` harness, requests 04 to 06, and the Club's
wall-clock playback (`app/lib/club/anim/animation_timeline.dart`: the displayed frame is a pure
function of the wall clock, so two devices with synchronized clocks show the same frame).

## 1. Concept

**Q.** What should the synchronized-playback animation show? (Several may be chosen.)

- Two phones, one clock (recommended): two phones side by side play the same little animation
  (a dancing pixel character) in exact lockstep, while a clock between them ticks and sends a
  pulse to both on every beat.
- Far apart, same frame: a small globe with two people on opposite sides (one in daylight, one
  at night), each holding a phone. Enlarged screens above them show the identical frame at
  every moment.
- A crowd in sync: a grid of many small phones, all showing the same animation at once. One
  phone joins late and is instantly on the same frame as the rest.
- Late joiner: one phone is already playing. A second phone switches on mid-loop and lands on
  the very frame the first is showing.

**A.** "Two phones, one clock" and "Far apart, same frame": both, separately, as alternatives
to be chosen between. Two files.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256, 128x64.

**A.** 128x128.

## 3. Caption

**Q.** Should the animation carry words? No words (recommended), the word SYNC, or a digital
clock readout.

**A.** No words.

## 4. Layers

**Q.** How should the layers be organized?

- Named, no empties (recommended): one named layer per element; a frame carries only the layers
  that hold pixels.
- Same stack every frame.

**A.** Named, no empties.

## How it is built

    python make_scripts.py                       # writes clock.txt and globe.txt
    mkpx run clock.txt save:sync-two-phones.mkpx
    mkpx run globe.txt save:sync-far-apart.mkpx

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel (rectangle selections, one `FillSelection` per rectangle). Both
scripts pass `assert.roundtrip`, and no frame of either file carries an empty layer.

## Decided without asking

- **The post on the screens.** Both files show the same little "post": a yellow hopper that
  jumps once every two clock ticks, in a world whose colors change on every landing (noon,
  sunset, dusk, night, beach, candy), with a progress bar along the bottom of the screen. One
  function draws it and its output is copied onto both screens, so the two always match.
- **Seamless loop.** 48 frames of 125 ms (6 s) = 12 clock ticks = 6 hops = one full turn of the
  clock hand = one fill of the progress bar. Every moving part has a period that divides 48, so
  the last frame flows into the first.
- **Two phones, one clock** (`sync-two-phones.mkpx`, 12 to 13 layers a frame). A teal phone and
  a coral phone stand either side of a pocket clock, with an equals sign under it. On every
  tick the hand steps, a ring leaves the clock and fades as it grows, and when it reaches the
  phones their outlines and LEDs flash. Layers: Backdrop, Grid, Stars, Pulse, Phones, Screens,
  Shadows, Hoppers, Sparkles, Progress bars, Clock, Clock hand, Equals.
- **Far apart, same frame** (`sync-far-apart.mkpx`, 14 to 16 layers). Two people stand on
  opposite sides of a small globe, one in daylight by the sun and one at night by the moon,
  each looking at a phone. A speech bubble above each shows their screen enlarged, with the
  clock ticking between the bubbles; both people nod on the tick. Layers: Sky, Stars, Sun,
  Moon, Globe, City lights, People, Bubbles, Screens, Shadows, Hoppers, Sparkles, Progress
  bars, Clock, Clock hand, Tick.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
