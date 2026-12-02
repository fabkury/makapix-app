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

## Follow-up (2026-12-02, after delivery)

**User:** "In the part where a ball is progressively dithered-flood-filled, after the ball has
been completely painted hold the ball's image for a bit, and without the black lines. The black
lines can be on a separate layer that is then turned off (hid) [...] this
source-layer-A-but-paint-in-layer-B behavior of the flood fill can be easily achieved by using
the "All layers" option."

Done that way. The cream ball is on Paint A and the ink rings are on a new **Outlines** layer
above it (every frame now has eight layers). The Bucket runs with `SetFillAllLayers(true)`: it
reads the composite, so the outlines bound each flood, and paints on Paint A. For the hold, the
Outlines layer is hidden with `SetLayerVisible`, not deleted: it can be switched back on in the
app.

Decided without asking:

- The floods stop at the outlines, so under each one Paint A keeps a 1 px cream seam, which
  would show as cream circles once the outlines are hidden. On the hold frames each seam takes
  the tile of the ring it encloses (a non-contiguous Bucket fill clipped to the seam by a
  selection) before the layer is hidden.
- Act 3 grows from 32 to 48 frames to make room: one ring every 4 frames (was 3), a short
  beat with the outlines still on, then 14 frames (1.68 s) of the bare ball. The document is
  160 frames, a 19.2 s loop (was 144 frames, 17.28 s); the title and backdrop still loop
  exactly.

## Follow-up 2 (2026-12-02)

**User:** "I changed my mind. Let's delete the entire section of the animation devoted to the
flood fill. Remove the flood fill depictions from the animation."

The Bucket act (the ball, its Outlines layer, and the hold from the follow-up above) is gone,
and so is the bucket icon: the row is three tiles now (gradient, brush, eraser), re-centered.
Three acts: Gradient + Dither, Brush + Pattern with Invert, Eraser + Pattern. Every frame is
back to seven layers. The document is 112 frames, a 13.44 s loop (was 160 frames, 19.2 s); the
title and backdrop still loop exactly.

Kept without asking: the drifting backdrop is still produced by a Bucket fill through a Pattern
tile. It is how the pixels are made, not a depiction of the tool (no cursor, no icon, no act).
