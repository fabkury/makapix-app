# A file too large to Open is offered as a smaller copy, and may be tried anyway

**Accepted 2026-12-15 in the interview for ADR 0092; built the same day, shipped in 1.30.0.** Every choice is the user's.

Open preserves or refuses (CONTEXT.md). Over the canvas limit it refused and pointed to Import, but
Import fits a picture to the *current* canvas: a phone photo imported into a 64x64 drawing is 64x64.
Nothing turned a large photo into a large drawing, and the limit of ADR 0092 is still below a
12-megapixel photo. An animation could also be within the canvas limit and over the memory budget,
which was a refusal after the wait.

## Decision

**1. A raster that cannot Open at its own size gets a dialog, whatever the reason.** It names the limit
that was hit and offers a **smaller copy**: the whole picture, all frames, proportions locked. The
artist picks the size and how it is shrunk: **Smooth** (averages, for photos, preselected) or **Sharp**
(nearest pixel, for pixel art). Nothing is ever shrunk without that yes.

**2. Memory is estimated, never measured ahead.** The estimate is width x height x 4 bytes x frames. It
is an upper bound: transparent areas cost nothing and repeated ones are stored once. The size starts at
the largest whose estimate fits and can be raised to the canvas limit. Above the estimate the button
reads **Try anyway**. The canvas limit itself cannot be passed.

**3. A try that fails costs nothing.** Loading stops as soon as the real memory passes the budget, the
current drawing is untouched, and the dialog comes back with a note.

**4. Frames are loaded one at a time, and an area identical to the same spot in the previous frame is
stored once.** Open and Import share this. The decoder used to hold every full-size frame and refuse
above 384 MiB, however repetitive the file. For 40 frames at 1024x1024 on the workstation the
comparison took 30 ms beside 1.4 s of loading when 99% repeated, and 1 ms when nothing did.

## Alternatives rejected

- **Reading the whole file first** to know its real cost before asking: too slow on large files.
- **Searching all earlier frames for repeats**: the same objection. Repeats further apart are still
  merged when the drawing is saved and opened again.
- **Keeping the refusal**, or an Import that makes a new canvas: the first leaves people stuck, the
  second blurs Open and Import.
- **Opening only the frames that fit**: Open would no longer mean the whole file.

## Consequences

- The frame count has to be known before the frames are decoded.
- Without the 384 MiB total, the guard against files built to exhaust memory is the document budget,
  checked after every frame, with the 1024-frame and 4096-per-side limits of the decoder.
- A picture over 4096 on a side, such as a 50-megapixel photo, is still refused.

## As built

- The shell prepares the frames on a background isolate (`mkpx_import_prepare`) and hands them to the
  drawing in one step (`mkpx_import_apply`). Open, Import and Club edits share this.
- The "Importing…" sign has a Cancel button, which stops before the next frame.
- Photos that carry a rotation note open upright. The engine's decoder used to ignore it.

Measured in the app on the Pixel 10 Pro XL, 2026-12-15:

| File | Estimate | Result |
|---|---|---|
| 200 frames at 2048x2048, a small sprite over a still picture | 3,200 MB | opens in 5.7 s, 37 MB |
| 30 frames at 2048x2048, nothing repeated | 480 MB | refused after 0.8 s, the open drawing unchanged |
| The same, over a 289 MB drawing with undo history | 480 MB | refused after 1.0 s, unchanged, 1,540 MB resident at the peak |
| A 12-megapixel photo as a 2364x1773 copy | 16 MB | 0.2 s |
