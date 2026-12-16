# The canvas is limited by side (4096) and by area (4 megapixels), not by 512x512

**Accepted 2026-12-15 after a design interview; partly built (see Progress).** Every choice below is the user's
unless it says otherwise. Supersedes the cap of ADR 0021 and amends ADR 0091 (item 5). How a file
that is too large Opens is ADR 0093.

People want room for large stills, sprite sheets, tall comics, and big animations of a few frames. A
512x512 cap forbids all of them, although memory does not: the document budget counts painted tiles,
so a large canvas with few layers costs the same as a small one with many.

## Decision

**1. Two limits replace one.** Each side is 1 to 4096, and width x height is at most 4,194,304
pixels. So 2048x2048 and 4096x1024 are allowed, and 4096x4096 is not. The byte budgets (320 MiB
document, 96 MiB history, 512 MiB shared, 48 MiB checkpoints) do not change.

| Canvas | One painted layer | Painted layers that fit, over all frames |
|---|---|---|
| 512x512 | 1 MiB | 314 |
| 1024x1024 | 4 MiB | 78 |
| 2048x2048 or 4096x1024 | 16 MiB | 19 |
| 4096x4096 (not allowed) | 64 MiB | 4 |

**2. A size over the area is refused, not clamped.** Each side still clamps to its range, but there is
no one right way to shrink two sides to an area. `NewDocument`, `ResizeCanvas` and `ScaleImage` change
nothing and report why; the loader refuses such a file before it allocates. The New, Resize and Scale
dialogs explain ("at this width, the height can be up to 1024"), keep the numbers as typed, and
disable their button. Above 512 they also say how many painted layers there is room for. They get no
new size shortcuts.

**3. The off-canvas area is at most 512 pixels wide per side.** It is one full canvas up to 512, as
today, so nothing changes for canvases that exist now. At 2048x2048 the Overscan picture falls from
144 to 36 MiB. Files store this width and the loader compares it, so it must not change once larger
canvases have shipped.

**4. Cutting art off is said out loud.** Art pushed past the off-canvas area is lost, which a narrower
area makes likely. Every action that cuts painted pixels says so, at every canvas size: move, rotate,
resize, paste, canvas resize, image scaling. Undo brings the art back. Import keeps the warning on its
Place page.

**5. A whole-animation edit makes room first.** ADR 0091 left a gap: such an edit holds the old step,
the old pixels and the new ones at once, about three times the document. If that would pass 768 MiB,
old steps are dropped before the edit starts, the last one included. Only documents above 256 MiB are
affected. The new step is always kept; if the edit is then refused, the dropped steps are lost.

**6. The limit waits for the work that makes it usable.** Times are for one fully painted 2048x2048
layer.

| Area | Before | Required |
|---|---|---|
| Canvas refresh while drawing | about 250 ms on the Pixel | 100 ms on the Pixel |
| Rotate layer | 3.0 s on the Pixel | under 1 s, with a busy sign from 300 ms |
| Autosave | 180 ms per layer on the workstation, on the UI thread | no pause while drawing |
| Closest zoom | 32x fit, about 6 dp per pixel on a phone | at least 32 dp per pixel |
| Zoomed out | nearest pixel, which shimmers | smooth below one screen pixel per canvas pixel |
| Timelapse | fails when the art is wider than the video | scales the art down |

If the refresh target is missed, the area limit is 1 megapixel (1024x1024, 4096x256) instead. The zoom
rules hold at every canvas size. Results must stay byte-identical to today's.

**7. The same limits on every device.** The Pixel and the user's small phone are the test devices. A
crash on the small phone blocks the release; being slow at the largest size there does not. iOS is not
checked separately. Everything ships in one release.

## Why 4 megapixels and not 16

Some buffers grow with the canvas area and are outside every budget. For one painted layer, measured
on the workstation with today's engine:

| Extra memory | 2048x2048 | 4096x4096 |
|---|---|---|
| Canvas refresh | 33 MiB | 131 MiB |
| Moving a layer | 51 MiB | 199 MiB |
| Bucket fill | 136 MiB | 544 MiB |
| Overscan view | 289 MiB | 1,155 MiB |

At 4 megapixels these fit beside the 512 MiB that document and history may share, once item 3 is in.
At 16 they do not, and Android kills the app at about 1 GiB of tiles. Raising the area later needs
tiled presentation and background processing, and gets its own ADR.

## What does not change

- **Makapix Club stays at 256x256**, with the existing scale-to-fit offer when publishing.
- **The file format keeps its version.** Sizes are already 16-bit fields, and files up to 512 are
  byte-identical.
- **1024 frames, 128 layers**, the brush sizes, and the largest text and emoji stamp.

## Alternatives rejected

- **4096x4096 at once**: the table above, and a refresh of 1.1 s on the workstation.
- **1 megapixel only**: no sprite sheets or tall comics, and a second migration later.
- **Only an area limit, or only the byte budget**: a 1 x 4,194,304 canvas would be legal, or an empty
  4096x4096 one that then fails on buffers the budget does not count.
- **A limit that depends on the phone's memory**: a drawing made on one device would not open on
  another.
- **A lower-resolution off-canvas area at full width**: keeps the room, but was passed over for a
  narrower, sharp one. Switching Overscan off on large canvases would hide parked art.
- **Stopping a move at the edge instead of cutting**: art could not be moved fully off a large canvas.

## Consequences

- Older app versions refuse files over 512 as corrupt. ADR 0021 accepted the same at 256.
- Scaling a drawing up can cut parked art, since the off-canvas area no longer grows with the canvas.
- One painted layer is up to 16 MiB on disk, rewritten by autosave while drawing.
- A 4096-wide canvas needs a graphics chip that takes 4096-pixel images, 5120 with Overscan on.
- iOS stops apps by memory rules that were never measured here. The user accepted that risk.

## Progress

Built 2026-12-15, first with the cap still at 512: the canvas refresh, the transforms, the background
autosave, and item 5. On the Pixel 10 Pro XL, engine alone, one painted 2048x2048 layer:

| | Before | After |
|---|---|---|
| Refresh during a stroke | 215 ms (2026-09-18) | 7 ms, and 8 ms with five layers |
| Rotate 90 | 1,539 ms | 409 ms |
| Resize 150% | 1,929 ms | 861 ms |

**The refresh target is met, so the area limit is 4 megapixels.** Measured inside the app, in a release
build with the cap raised, over 60 refreshes of a diagonal stroke with a 16-pixel brush:

| Canvas | One painted layer, median / slowest | Five painted layers |
|---|---|---|
| 512x512 | 16 / 23 ms | 16 / 28 ms |
| 1024x1024 | 25 / 54 ms | 25 / 43 ms |
| 2048x2048 | 50 / 72 ms | 50 / 76 ms |
| 4096x1024 | 50 / 91 ms | 51 / 70 ms |

At 2048x2048 the engine takes 15 ms of that and making the image 27 ms. The strokes were scripted; real
touches were checked by eye only.

**The rest is built too, shipped in 1.30.0** (built 2026-12-15, released 2026-12-16): zoom, timelapse, the busy sign, the
off-canvas area, the cut-off message, the limits and their dialogs, and ADR 0093. Image scaling now maps
canvas to canvas; up to 512 it is byte-identical to the engine before it (9,600 random operations).
Small choices made while building, not from the interview:

- The size sliders span 1 to 512 until a side is larger, then 1 to 4096. Typing reaches every size.
- Above 512, export offers only the factors whose picture stays within 64 million pixels.
- The busy sign goes by size (3 megapixels of rewritten layers), not by a clock: the engine works on
  the UI thread, so the sign has to be up before the work starts.

**The small phone** (Galaxy A15 5G, 3.6 GB of memory, 2026-12-15) runs all of it without a crash:

| | |
|---|---|
| Refresh while drawing at 2048x2048, median / slowest | 56 / 77 ms |
| Rotate layer, blur layer, fill at 2048x2048 | 1.1 s, 1.5 s, 0.5 s |
| Whole-animation rotate and flips, 70 painted frames at 1024x1024 | 1.4 to 3.7 s |
| Highest memory, a 289 MB drawing open and a file that does not fit | 1.3 GB resident |

It also found a real fault: **leaving the app with a 317 MB drawing got it killed.** The save on the way
to the background encoded the whole document on the UI thread, and Android ends an app that does not
answer for ten seconds. Opening such a file froze for 15 seconds for the same reason. Documents above
8 MiB are now never encoded on the UI thread: the first save after Open and Import, the save on leaving
the app or the editor, and the anchor of the Journal, whose place in the file is taken at once so that
drawing can go on. Opening now takes under two seconds.

The full test suites ran on 2026-12-16: 873 Rust tests, and about 10,000 app and editor tests. Two
expectations were out of date and were corrected; nothing was wrong in the app.
