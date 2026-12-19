"""Request 23, step 1: cut `sheet.png` into its animations.

    python extract.py

The sheet (104 x 60, by Arabico) is a grid: 8 x 8 cells every 10 pixels, starting at (1, 1), each a
darker purple square on the lighter purple page. Every character has two poses, one under the other.
There are 22 of them:

    00-09  rows 0 and 1, the ten columns
    10-18  rows 2 and 3, columns 0 to 8
    19     the large one (12 x 12) to the right of rows 2 and 3
    20-21  rows 4 and 5, columns 7 and 8 (beside the credit text)

Writes `sprites/<NN>/<F>.png`, each pose as its whole cell with both purples made transparent (so a
pose keeps its place in the cell: the hops and bobs the artist drew survive), `sprites.json`, and
`contact.png`, every pose side by side on gray for checking by eye.
"""
import json
from pathlib import Path
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
PAGE, CELL = (0x96, 0x00, 0xFF), (0x6C, 0x00, 0xB8)
FACES_LEFT = {7, 11, 13, 16, 19}  # the rest look right or straight out


def cell(col, row):
    return (1 + 10 * col, 1 + 10 * row, 8, 8)


ANIMATIONS = (
    [[cell(c, 0), cell(c, 1)] for c in range(10)]
    + [[cell(c, 2), cell(c, 3)] for c in range(9)]
    + [[(91, 21, 12, 12), (91, 35, 12, 12)]]
    + [[cell(c, 4), cell(c, 5)] for c in (7, 8)]
)


def main():
    a = np.array(Image.open(HERE / "sheet.png").convert("RGBA"))
    assert a.shape == (60, 104, 4)
    used = np.zeros(a.shape[:2], bool)
    index, poses = [], []
    for i, frames in enumerate(ANIMATIONS):
        folder = HERE / "sprites" / f"{i:02d}"
        folder.mkdir(parents=True, exist_ok=True)
        for j, (x, y, w, h) in enumerate(frames):
            crop = a[y:y + h, x:x + w].copy()
            rgb = crop[..., :3]
            assert not (rgb == PAGE).all(-1).any(), (i, j)       # a box must sit inside its cell
            ring = a[y - 1:y + h + 1, x - 1:x + w + 1, :3]
            edge = np.ones(ring.shape[:2], bool); edge[1:-1, 1:-1] = False
            assert (ring[edge] == PAGE).all(), (i, j)            # and fill it: page color all around
            crop[(rgb == CELL).all(-1)] = 0
            assert crop[..., 3].any(), (i, j)
            used[y:y + h, x:x + w] = True
            Image.fromarray(crop).save(folder / f"{j}.png")
            poses.append((i, j, crop))
        index.append({"animation": i, "boxes": frames, "faces_left": i in FACES_LEFT})
    # Nothing but the credit text may be left on the sheet outside the boxes.
    rest = ~used & ~(a[..., :3] == PAGE).all(-1) & ~(a[..., :3] == CELL).all(-1)
    ys, xs = rest.nonzero()
    assert xs.max() < 70 and ys.min() >= 41, "sprite pixels outside the boxes"
    (HERE / "sprites.json").write_text(json.dumps(index, indent=1))
    sheet = Image.new("RGBA", (11 * 30, 4 * 16), "#808080")
    for i, j, crop in poses:
        sheet.alpha_composite(Image.fromarray(crop), (2 + (i % 11) * 30 + j * 14, 2 + (i // 11) * 32 + (12 - crop.shape[0])))
    sheet.resize((sheet.width * 6, sheet.height * 6), 0).save(HERE / "contact.png")
    print(len(ANIMATIONS), "animations,", len(poses), "poses")


if __name__ == "__main__":
    main()
