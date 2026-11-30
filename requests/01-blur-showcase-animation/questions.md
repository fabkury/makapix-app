# Questions and answers

Asked 2026-11-30, after studying the request, the Blur tool (ADR 0047) and the `mkpx` harness.

## 1. Peak blur

**Q.** The image is 160×160. How strong should the "fully blurred" hold frame be? (Blur radius =
32 × (Intensity/255)², and ADR 0047 notes a small canvas turns nearly uniform at the top.)

- **Intensity 255 (recommended)**: the tool's true maximum, a 32 px radius.
- Intensity 180: about a 16 px radius.
- Intensity 128: about an 8 px radius.
- Render candidates first, then pick.

**A.** Intensity 255.

## 2. Ramp curve

**Q.** How should the 8 ramp frames be spaced between sharp and the peak? Each frame is one
`BlurLayer()` coat over the original image at its own Intensity (not blur stacked on blur).

- **Even slider steps (recommended)**: Intensity rises in 9 equal steps (28, 57, 85 ... 227, then
  255), so the radius eases in: 0.4, 1.6, 3.6, 6.3, 9.9, 14, 19, 25, 32 px.
- Even radius steps: about 3.6 px per frame.

**A.** Even slider steps.

## 3. Generator

**Q.** The `mkpx` CLI can run `BlurLayer()` but cannot write a `.mkpx` from a script (only `gen`
saves). How should the file be produced?

- **Tiny generator in the request folder (recommended)**: a standalone Rust program that
  path-depends on `crates/engine` and `crates/codec`; no change to the shipped crates.
- Add a `save:OUT.mkpx` probe to `mkpx`.

**A.** Tiny generator in the request folder.

## 4. Extra output

**Q.** Besides the `.mkpx`, do you want ready-to-share renders of the animation?

- **.mkpx + animated WebP (recommended)**
- .mkpx + WebP + GIF
- .mkpx only

**A.** .mkpx + animated WebP.

## Decided without asking

- Canvas is the image's native 160×160, one layer per frame.
- Timing: the two holds are 3000 ms; each of the 16 ramp frames is 375 ms (8 × 375 ms = 3 s).
  Total loop: 12 s.
- The ramp down mirrors the ramp up (Intensity 227 down to 28), so the loop closes back onto the
  unmodified frame.

## 5. The 3 s holds (second round, asked after the first run)

**Q.** The engine caps a frame's duration at 1000 ms (`MAX_DURATION_US`), so a single frame cannot
hold for 3 seconds: the first run came out with 1 s holds. How should the two holds be built?

- **3 identical frames each (recommended)**: exact timing (12 s loop), 22 frames instead of 18.
- Keep 18 frames, 1 s holds (8 s loop).
- 18 frames, 1 s holds, ramp frames 125 ms (4 s loop).

**A.** 3 identical frames each. This supersedes "the two holds are 3000 ms" above: the document
has 22 frames (3 + 8 + 3 + 8).

## Follow-up (2026-11-30, after delivery)

**User:** "Make the still-image holds (blurred and unblurred) be 2 seconds, reducing frame count
to 20."

Each hold is now two identical 1000 ms frames: 20 frames (2 + 8 + 2 + 8), a 10 s loop.
