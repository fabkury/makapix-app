# Notes

Made 2026-12-20, after requests 23 and 24. No questions were asked.

The sheet was attached by the user: `sheet.png`, 199 x 347, Pashmina from "Hamtaro Customs", signed
"Jayman". **Credit Jayman when this is posted.**

## How it is built

    python extract.py         # sheet.png -> sprites/, sprites.json, contact.png
    python make.py            # preview.png, preview.gif
    python make.py --build    # pashmina-meadow.mkpx (needs cargo build -p makapix-ffi --release)

`extract.py` cuts 45 poses in 13 animations and checks that its boxes are exactly the groups of
touching pixels on the sheet (the credit box aside). The names and the split of rows into
animations are mine. `make.py` draws the meadow itself and plays the poses over it.

| File | Size | Frames | Loop | Layers a frame |
|---|---|---|---|---|
| `pashmina-meadow.mkpx` | 64 x 64 | 216 | 19.4 s | 9 |

Layers, bottom first: Sky, Sun, Clouds, Hills, Sunflowers, Meadow, Shadow, Pashmina, Hearts and
notes.

Checked: the engine read the file back identical to the drawing on all 216 frames, and the contact
sheet and twelve preview frames were looked over. Not opened in the app or on a device.

## Decided without asking

- **64 x 64**: she is 27 x 30 and reads large there; at 128 x 128 she would be a small figure or
  would have to be doubled.
- The routine: walk in, duck and blink, wiggle, cheer with hearts, wash her face with sparkles,
  laugh with notes, sit, nod off with Zzz, start awake with a "!", walk off. The "!" pose is the
  sheet's cross face.
- The scenery (sun, clouds, hills, two sunflowers, meadow) and the hearts, notes, Zzz and sparkles
  are drawn by the script, not taken from the sheet. Her sprite is untouched: own size, own colors.

## Not used

Walk front, walk left, walk back, the four turn poses and the bow pose.
