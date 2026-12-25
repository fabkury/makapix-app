# Request 27: three "Merry Christmas from Makapix Club" loops

Three looping animations, each a layered `.mkpx` (format v10, the one production builds read), in
`out/`. Every loop is 64 frames at 75 ms (4.8 s) and closes exactly.

| File | Canvas | Layers | How the greeting appears |
| --- | --- | --- | --- |
| `out/merry-christmas-pixel-tree.mkpx` | 64×64 | 10 | Word by word on a ribbon under the tree: MERRY, CHRISTMAS, FROM, MAKAPIX CLUB |
| `out/merry-christmas-cabin.mkpx` | 128×128 | 12 | Always on screen: MERRY CHRISTMAS in the sky, FROM MAKAPIX CLUB on a wooden sign |
| `out/merry-christmas-sleigh.mkpx` | 128×128 | 13 | Like a marquee: the sleigh tows a ribbon with the whole sentence across the moon |

Beside each `.mkpx` there is a preview made from the engine's own renders of the saved file:
`<name>.webp` (animated, lossless, native size) and `<name>-frame1-4x.png` (the first frame at 4×).

## Layers (bottom to top)

- **Pixel tree:** Sky · Halo · Snow, far · Ground · Tree · Gifts · Swatches · Star · Snow, near ·
  Greeting. The ornaments are palette swatches that cycle through eight colors.
- **Cabin in the snow:** Sky · Stars · Hills · Snow, far · Ground · Smoke · Cabin · Yard ·
  Window light · Lights · Snow, near · Greeting.
- **Sleigh over the moon:** Sky · Stars · Moon · Clouds · Village, far · Snow, far · Stardust ·
  Greeting · Sleigh · Red nose · Rooftops · Window glow · Snow, near.

Every frame has the same stack with the same names, so hiding "Greeting" (or any other layer) on
all frames is one step in the Layers page. Each document also carries its own palette (named after
the piece, and active), next to the Default one. The skies are soft gradients and the glows
(halo, window light, moon, red nose) are translucent pixels, as agreed; everything else uses the
piece's palette with hard pixels.

"MAKAPIX CLUB" is set in the letterforms of the app's wordmark (`app/assets/icons/wordmark.png`,
a 3×5 font shown at 2×). The 5×7 font of the other words was drawn for this request.

## How they were made

`tree.py`, `cabin.py` and `sleigh.py` draw every layer of every frame as pixels. `kit.py` turns a
scene into an action script (`SpriteStamp` lines, the Emoji tool's stamp verb, one per 16×16 tile
that holds pixels) and runs it through the repository's headless engine harness, `mkpx`, with a
`save:` probe. So the files are written by the engine itself, not by a second encoder.

Checks done on every build:

- `assert.roundtrip.bytes` on the built document (save, load, save again: identical bytes).
- The saved file is loaded back and the engine renders all 64 frames; each must match the design
  (the three builds differ by 0 levels).
- The loop closes: what would be drawn at frame 65 equals frame 1, layer by layer.

Not checked here: opening the files in the app's editor and posting them.

## Rebuild

```powershell
cargo build -p makapix-cli --release      # at the repository root
python requests/27-merry-christmas-loops/make.py            # or: make.py tree | cabin | sleigh
```

Needs Python with NumPy and Pillow. `work/` (scripts and per-frame renders) is not committed.

No file of an earlier request was read while making this one.
