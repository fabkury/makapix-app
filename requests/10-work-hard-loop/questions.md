# Questions and answers

Asked 2026-12-04, after reading requests 05 (work hard, three non-looping clips) and 09 (how a
layered animation is generated as DSL and built with `mkpx`).

## Round 1

### 1. Concept

**Q.** What should the looping "work hard" animation show? Pick one; it will be made at both
128x128 and 64x64.

- Assembly line (recommended): a worker at an endless conveyor hammers each part as it passes,
  rough block in, one strike with sparks, a finished gear out; the belt scrolls seamlessly,
  sweat drips, a tally counter ticks.
- Gym reps: a lifter squats with a loaded barbell; one rep is one loop.
- Endless run: a runner jogs past a parallax city at dawn.
- Rock pusher: a tiny figure pushes a huge boulder up an endlessly scrolling hill.

**A.** Assembly line AND gym reps.

### 2. Words

**Q.** Should the words WORK HARD appear? Yes, as a sign (recommended), or no words.

**A.** "You decide."

### 3. The 64x64 file

**Q.** How should the 64x64 relate to the 128x128? Redrawn natively for 64 (recommended),
downscaled, or a different scene.

**A.** Different scene.

### 4. Layers

**Q.** Named, no empties (recommended), or the same stack every frame?

**A.** Named, no empties.

## Round 2

### 5. Mapping

**Q.** With two concepts and the 64x64 a different scene, which goes where? Assembly line at
128 and gym reps at 64 (recommended), the reverse, or both concepts at both sizes (four files).

**A.** Assembly line at 128x128, gym reps at 64x64.

## How it is built

    python make_scripts.py                # writes assembly-line.txt and gym-reps.txt
    python make_scripts.py --preview      # also writes preview-*.png contact sheets (Pillow)
    mkpx run assembly-line.txt save:work-hard-assembly-line.mkpx
    mkpx run gym-reps.txt      save:work-hard-gym-reps.mkpx

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel (rectangle selections, one `FillSelection` per rectangle of one
color). Both scripts pass `assert.roundtrip`, no frame carries an empty layer, and every frame
the engine renders from the saved files matches the generator's pixels exactly.

## Decided without asking

- **The words are in both.** WORK HARD sits on a marquee sign (128, 5x7 letters at scale 2)
  and on a hanging banner (64, 3x5 letters); the letters flare on the beat, at each hammer
  strike and at each lockout.
- **Assembly line** (`work-hard-assembly-line.mkpx`; 128x128, 40 frames, 3.24 s, 11 to 15
  layers a frame). An indexing conveyor: the belt carries a rough block to a hazard-marked
  station in five steps and stops; the worker (hard hat, overalls, seen in profile) swings
  the sledge up and brings it down; a flash, a spray of sparks, and the block is a gear that
  glows white, orange, then gold before the belt carries it off. Four parts per loop. Around
  it: the marquee's bulbs chase, the wall clock's minute hand goes once around per loop, a
  pressure gauge twitches (harder on each strike), a vent puffs steam twice, the worker grits
  their teeth on the swing and flings sweat after it. The belt's marks and rollers turn with
  the travel. Layers: Wall, Floor, Sign, Bulbs, Words, Clock, Pipes and gauge, Steam, Worker,
  Belt, Parts, Swoosh, Flash, Hammer, Sparks, Sweat.
- **Gym reps** (`work-hard-gym-reps.mkpx`; 64x64, 16 frames, 1.98 s, 9 to 11 layers a
  frame). Front view of a back squat in a rack, on a wooden platform: a calm breath at the
  top, a controlled descent, the bar ends dipping at the bottom, a slow grind up with the bar
  shaking, effort lines, the face flushed and the teeth gritted, then lockout: the bar ends
  kick up, sweat flies off, the banner flares, and an exhale puff leads into the next rep.
  Layers: Wall, Banner, Rack, Floor, Shadow, Barbell, Lifter, Head, Hands, Effort lines,
  Sweat, Breath.
- **Frame durations vary**: fast while things move, longer on the impact, the bottom of the
  squat and the lockout.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
