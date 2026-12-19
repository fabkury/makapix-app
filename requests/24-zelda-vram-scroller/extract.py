"""Request 24, step 1: cut `sheet.png` into its sprites and animations.

    python extract.py

The sheet (423 x 213, "Sprites by Mister Mike. Give credit if used.") has two halves. The left one,
"VRAM", is the raw tile memory and is not used. The right one, "Assembled", is the sprites put
together: purple cells on the green page, 16 x 16 for most, every 17 pixels from (134, 11).

Each entry of SPRITES is one thing on the sheet with its poses in playing order. Which cells belong
together was decided by eye; the doubtful calls are marked. Writes `sprites/<name>/<n>.png` (whole
cells, purple made transparent, so a pose keeps its place in its cell), `sprites.json`, and
`contact.png`, every pose on gray with one row per group of ten names.
"""
import json
from pathlib import Path
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
PAGE, CELL = (0, 128, 0), (128, 0, 128)


def c(col, y, n=1, w=16, h=16):
    """n cells in a row, from column `col` of the row at `y`."""
    return [(134 + 17 * (col + k), y, w, h) for k in range(n)]


def box(x, y, w, h):
    return [(x, y, w, h)]


SPRITES = {
    # --- creatures: the animations -----------------------------------------------------------
    "tektite-blue": c(0, 68, 2), "tektite-orange": c(2, 68, 2),
    "octo-blue": c(4, 68, 2), "moblin-blue": c(6, 68, 2), "moblin-red": c(8, 68, 2),
    "bubble-blue": c(10, 68, 4),                       # a disc that turns, four poses
    "trap-blue": c(0, 87, 3),                          # square, spikes out, diamond
    "imp-red": c(3, 87, 2),
    "fire": c(5, 87),                                  # one pose (the NES mirrors it to flicker)
    "flame-ghost": c(6, 87, 2),
    "ring-white": c(8, 87, 2),
    "dot-blue": c(10, 87),                             # doubtful: may be a third pose of ring-white
    "beetle-blue-up": c(11, 87), "beetle-blue-side": c(12, 87),
    "beetle-orange-up": c(13, 87), "beetle-orange-side": c(14, 87),
    "wizard-blue-front": c(0, 106, 2), "wizard-blue-back": c(2, 106, 2),
    "wizard-orange-front": c(4, 106, 2), "wizard-orange-back": c(6, 106, 2),
    "golem-orange": c(11, 106, 2),                     # doubtful: front and back, or two steps
    "hat-blue": box(355, 106, 16, 8) + box(355, 115, 16, 8),
    "hat-orange": box(372, 106, 16, 8) + box(372, 115, 16, 8),
    "mummy-orange": c(0, 125),
    "fuzzy-blue": c(1, 125, 2), "hand-blue": c(3, 125, 2),
    "goblin-blue": c(5, 125, 2), "goblin-orange": c(7, 125, 2),   # doubtful: front and back
    "ghost-blue": c(9, 125, 2),                                   # doubtful: front and back
    "striped-white": c(11, 125, 2),
    "eye-blue": c(13, 125, 2), "eye-red": c(15, 125, 2),          # eye open, eye hidden
    "rhino-side": box(270, 144, 32, 16) + box(270, 161, 32, 16),
    "sprout-green": box(337, 161, 16, 16) + box(320, 161, 16, 16),  # doubtful: low, then risen
    # --- large creatures, one pose each ------------------------------------------------------
    "rhino-front": box(303, 144, 16, 32),
    "dragon-small": box(354, 153, 16, 24),
    "dragon-large": box(371, 145, 32, 32),
    # --- effects -----------------------------------------------------------------------------
    "effect-rings": [(170 + 17 * k, 49, 16, 16) for k in range(4)],                # white, growing
    "effect-burst": c(8, 106, 3),                                                  # orange, growing
    "effect-puff": [(134 + 9 * k, 49, 8, 8) for k in range(3)],                    # cloud to sparks
    "effect-orb": box(161, 49, 8, 8),
    # --- blocks ------------------------------------------------------------------------------
    "block": c(0, 144, 8),                             # one block in eight palettes
    # --- items, stills -----------------------------------------------------------------------
    "orb-blue": c(0, 11), "orb-orange": c(1, 11), "arrow": c(2, 11),
    "bow": box(185, 11, 8, 16), "map-blue": box(194, 11, 16, 16), "map-orange": box(211, 11, 16, 16),
    "candle-red": box(228, 11, 8, 16), "candle-orange": box(237, 11, 8, 16), "leaf": box(246, 11, 8, 16),
    "lamp": box(255, 11, 16, 8), "fish-blue": box(272, 11, 16, 8), "fish-orange": box(272, 20, 16, 8),
    "tunic-blue": c(0, 30), "tunic-red": c(1, 30), "heart": c(2, 30),
    "potion-blue": c(3, 30), "potion-red": c(4, 30),
    "key-tall": box(219, 30, 8, 16), "key-flat": box(228, 30, 16, 8), "key-old": box(245, 30, 8, 16),
    "cage": box(254, 30, 16, 16), "wings": box(271, 30, 16, 8), "bow-tie": box(271, 39, 16, 8),
    "food": box(288, 30, 16, 8),
}


def main():
    a = np.array(Image.open(HERE / "sheet.png").convert("RGBA"))
    assert a.shape == (213, 423, 4)
    rgb = a[..., :3]
    used = np.zeros(a.shape[:2], bool)
    index, rows = {}, []
    for name, frames in SPRITES.items():
        folder = HERE / "sprites" / name
        folder.mkdir(parents=True, exist_ok=True)
        poses = []
        for j, (x, y, w, h) in enumerate(frames):
            crop = a[y:y + h, x:x + w].copy()
            assert not (crop[..., :3] == PAGE).all(-1).any(), (name, j)   # a box sits inside its cell
            for strip in (rgb[y - 1, x:x + w], rgb[y + h, x:x + w], rgb[y:y + h, x - 1], rgb[y:y + h, x + w] if x + w < 423 else rgb[y:y + h, x - 1]):
                assert (strip == PAGE).all(), (name, j)                   # and fills it
            assert not used[y:y + h, x:x + w].any(), (name, j)           # and is cut once
            used[y:y + h, x:x + w] = True
            crop[(crop[..., :3] == CELL).all(-1)] = 0
            assert crop[..., 3].any(), (name, j)
            Image.fromarray(crop).save(folder / f"{j}.png")
            poses.append(crop)
        index[name] = {"boxes": frames}
        rows.append(poses)
    # Everything in the Assembled half above the credit box must have been cut.
    rest = ~used & ~(rgb == PAGE).all(-1)
    rest[:, :133] = False; rest[:10] = False; rest[180:] = False
    assert not rest.any(), np.argwhere(rest)[:5]
    (HERE / "sprites.json").write_text(json.dumps(index, indent=1))
    per = 10
    widths = [sum(p.shape[1] + 2 for p in poses) + 6 for poses in rows]
    bands = [rows[k:k + per] for k in range(0, len(rows), per)]
    sheet = Image.new("RGBA", (max(sum(widths[k:k + per]) for k in range(0, len(rows), per)) + 4, 36 * len(bands)), "#808080")
    for b, band in enumerate(bands):
        x = 4
        for poses in band:
            for p in poses:
                sheet.alpha_composite(Image.fromarray(p), (x, 36 * b + 34 - p.shape[0]))
                x += p.shape[1] + 2
            x += 6
    sheet.resize((sheet.width * 3, sheet.height * 3), 0).save(HERE / "contact.png")
    print(len(SPRITES), "sprites,", sum(len(f) for f in SPRITES.values()), "poses")


if __name__ == "__main__":
    main()
