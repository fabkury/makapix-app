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
