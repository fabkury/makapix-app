# Questions and answers

Asked 2026-12-02, after studying the request, the two halves of dithering in the Editor (the
Gradient's Dither, ADR 0028: `SetGradientDither(token)`, 16 families plus Off; and the Pattern
gate on Pencil/Brush/Eraser/Bucket, ADR 0025: `SetPattern(w,h,hex)`, with the Patterns page's
Invert switch), and request 02's generator.

## 1. Concept

**Q.** "Dithering as a whole" in the Editor is two things: the Gradient's Dither and the Pattern
gate on Pencil/Brush/Eraser/Bucket (with Invert). What should the animation show?

- Dithered scene (recommended): one landscape built only with dither features.
- **Feature tour in acts**: like request 02, separate acts on one stage. A ramp morphing through
  the dither families, a Brush stroke painted through a Pattern, a two-color dither made with a
  tile and its Invert, Bucket and Eraser gated.
- Sampler grid: a reference chart of swatches.

**A.** Feature tour in acts.

## 2. Canvas

**Q.** Canvas size?

- **128x128 (recommended)**
- 64x64
- 256x256

**A.** 128x128.

## 3. Text

**Q.** Text in the artwork?

- **Title only (recommended)**: an outlined "dithering" title in request 02's hand-made pixel
  font, with the even 2 px wobble approved there.
- Title + family names.
- No text.

**A.** Title only.

## 4. Palette

**Q.** Palette?

- **Few flat colors (recommended)**: about 6 colors; every in-between shade is made by dithering
  two of them.
- 1-bit.
- Rich palette.

**A.** Few flat colors.

## Decided without asking

Carried over from request 02, where the user asked for each of these after delivery:

- Every frame has the same duration, and the loop is exact (title wobble and backdrop drift both
  divide the frame count; the generator asserts it).
- Real named layers on every frame, not one flattened layer.
- A backdrop with a looping pattern rather than a flat color.
- `.mkpx` only, plus the generator and the script it ran for the audit trail.
- The file comes from a standalone generator in this folder that path-depends on `crates/engine`
  (the `mkpx` CLI cannot write a `.mkpx` from a script). No change to the shipped crates.

New in this request:

- Four acts, one per place dithering lives in the Editor:
  1. **Gradient + Dither**: one Linear gradient whose drag turns a full circle while the Dither
     walks all 16 families (Bayer 2/4/8, blue noise, halftone 4/8, horizontal, vertical and
     diagonal lines, white noise, interleaved gradient noise).
  2. **Brush + Pattern, then Invert**: a stroke through a checker tile, then a second stroke in
     another color through the inverted tile. Where they cross, the two interleave exactly.
  3. **Bucket + Pattern**: a ball of nested outlined rings, each ring Bucket-filled through a
     sparser Bayer tile than the one around it: seven shades out of two colors.
  4. **Eraser + Pattern**: a solid block erased in bands through denser and denser Bayer
     tiles, so it fades into the backdrop.
- Smooth (Dither Off) gradients are left out: they would add dozens of in-between colors and
  break the "few flat colors" answer.
- Act labels are pixel icons in a row of four tiles (the choice made for request 02), no words.
- The backdrop is a Bucket fill through a small Pattern tile that shifts 1 px every 2 frames.
