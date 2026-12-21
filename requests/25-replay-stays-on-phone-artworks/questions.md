# Questions and answers

Asked 2026-12-21, after reading requests 15 to 19 (how layered animations are built through the
engine), the Replay vocabulary in `CONTEXT.md`, the Android backup rules and the Club publish path.

## 1. Wording of the promise

**Q.** Two ways the Replay data can leave the phone exist today: Android backup / device transfer
carries replay journals to the artist's new phone (on purpose, `AndroidManifest.xml` and
`res/xml/data_extraction_rules.xml`), and the artist can export it with Share timelapse. How should
the artworks word the promise? Private by default (recommended) / Literal "never leaves" / "Only you
can share it".

**A.** Private by default: "Your Replay stays on your phone. Posting never shares it." No "never
leaves" absolute.

## 2. Motion

**Q.** Animated loops 128x128 (recommended), stills 128x128, or stills 256x256?

**A.** Animated loops, 128x128, like requests 18 and 19.

## 3. Concepts

**Q.** Which three of: The post flies, the reel stays / Two parcels / Cozy desk at night / The
vault phone?

**A.** "You choose."

## 4. Words and files

**Q.** English lines + WebP (recommended), English lines and .mkpx only, or no words + WebP?

**A.** English lines + WebP: "Makapix Editor" plus one or two short lines in the app's bundled pixel
fonts, and an 8x lossless `.webp` next to each `.mkpx`.

## How it is built

    cargo build -p makapix-ffi --release
    python make.py            # preview.png
    python make.py 0 1 2      # the three .mkpx and .webp

`make.py` composes each frame as a stack of named layers and has the engine paint every pixel
(`MaskStamp`, one per color per layer), then saves the `.mkpx`. Fonts are the app's bundled ones,
read with `kit.py` of request 17. Each `.webp` is the engine's composite of every frame at 8x
(1024 x 1024, lossless, looping), written with Pillow.

| Files (`.mkpx` + `.webp`) | Picture | Layers a frame |
|---|---|---|
| `01-the-post-flies-the-reel-stays` | The artwork flies from the phone to the Club cloud; the reel stays in the phone under a padlock | 12 |
| `02-cozy-desk-at-night` | A phone on a desk replays the drawing to itself; the posted artwork hangs in the night sky | 13 |
| `03-the-vault-phone` | The phone as a safe with the reel behind its door; winged artworks fly off to the Club | 12 |

All three: 128 x 128, 48 frames at 90 ms (4.3 s loop), plain v10 `.mkpx`.

Checked: the engine's composite of every frame of each reloaded `.mkpx` equals the picture composed
in Python; every WebP frame was read back and compared; `assert.roundtrip` passes on all three. One
frame of each was looked at (`preview.png`). Not opened in the app or on a device.

## Decided without asking

- **The three concepts** ("You choose"): the three above. "Two parcels" was left out as the most
  static of the four.
- **Words**: "Makapix Editor", "Your Replay stays on your phone.", "Posting never shares it."
  (Pixellari and Tiny5).
- The Replay is pictured as a film reel, the Club as a cloud or a signpost; these are pictures of
  the idea, not of the app's screens.
