"""Request 25, step 1: cut `sheet.png` (Pashmina, 199 x 347, signed "Jayman") into its animations.

    python extract.py

The page is transparent, so every pose is found as a group of touching pixels; the script checks
that the boxes below are exactly those groups, credit box aside. Poses of one row stand on one
floor line on the sheet, so each is saved bottom-aligned and centered in a cell of its animation's
largest size. The names and the split of each row are mine. Writes `sprites/<name>/<n>.png`,
`sprites.json` and `contact.png`.
"""
import json
from pathlib import Path
import numpy as np
from PIL import Image

HERE = Path(__file__).parent

SPRITES = {
    "walk-front": [(1, 24, 27, 29), (29, 24, 27, 29), (57, 24, 27, 29), (85, 24, 27, 29)],
    "walk-right": [(1, 56, 27, 28), (29, 57, 27, 27), (57, 56, 27, 28), (85, 57, 27, 27)],
    "walk-left": [(1, 87, 27, 28), (29, 88, 27, 27), (57, 87, 27, 28), (85, 88, 27, 27)],
    "walk-back": [(1, 117, 27, 29), (29, 117, 27, 29), (57, 117, 27, 29), (85, 117, 27, 29)],
    "duck-blink": [(1, 149, 27, 29), (29, 150, 27, 28), (58, 151, 27, 27), (86, 151, 27, 27)],
    "cheer": [(114, 150, 29, 28), (144, 151, 29, 27)],
    "wiggle": [(1, 181, 27, 30), (29, 182, 27, 29), (57, 181, 26, 30)],
    "sit": [(84, 185, 28, 26), (113, 185, 28, 26), (142, 185, 28, 26), (171, 185, 28, 26)],  # open, shut, drowsy x 2
    "groom": [(1, 217, 27, 29), (29, 215, 26, 31), (56, 214, 27, 32), (84, 215, 26, 31), (111, 214, 27, 32)],
    "happy": [(1, 251, 27, 29), (29, 251, 27, 29), (57, 251, 27, 29), (85, 251, 27, 29), (113, 251, 27, 29)],
    "turn": [(1, 286, 28, 29), (30, 286, 27, 29), (58, 286, 27, 29), (86, 286, 28, 29)],
    "bow": [(1, 321, 27, 26)],
    "cross": [(29, 318, 27, 29)],
}


def groups(mask):
    h, w = mask.shape
    seen, out = np.zeros_like(mask), set()
    for y0, x0 in zip(*mask.nonzero()):
        if seen[y0, x0]:
            continue
        seen[y0, x0] = True
        stack, ys, xs = [(y0, x0)], [], []
        while stack:
            y, x = stack.pop()
            ys.append(y); xs.append(x)
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    q, p = y + dy, x + dx
                    if 0 <= q < h and 0 <= p < w and mask[q, p] and not seen[q, p]:
                        seen[q, p] = True
                        stack.append((q, p))
        out.add((min(xs), min(ys), max(xs) - min(xs) + 1, max(ys) - min(ys) + 1))
    return out


def main():
    a = np.array(Image.open(HERE / "sheet.png").convert("RGBA"))
    assert a.shape == (347, 199, 4) and set(np.unique(a[..., 3])) == {0, 255}
    found = groups(a[..., 3] > 0) - {(0, 0, 90, 22)}
    listed = {b for frames in SPRITES.values() for b in frames}
    assert found == listed, found ^ listed
    index, rows = {}, []
    for name, frames in SPRITES.items():
        folder = HERE / "sprites" / name
        folder.mkdir(parents=True, exist_ok=True)
        w, h = max(b[2] for b in frames), max(b[3] for b in frames)
        floor = {y + bh for _, y, _, bh in frames}
        poses = []
        for j, (x, y, bw, bh) in enumerate(frames):
            cell = np.zeros((h, w, 4), np.uint8)
            left = (w - bw) // 2
            cell[h - bh:, left:left + bw] = a[y:y + bh, x:x + bw]
            Image.fromarray(cell).save(folder / f"{j}.png")
            poses.append(cell)
        index[name] = {"boxes": frames, "one_floor_line": len(floor) == 1}
        rows.append(poses)
    (HERE / "sprites.json").write_text(json.dumps(index, indent=1))
    sheet = Image.new("RGBA", (5 * 32 + 4, 34 * len(rows)), "#6FA8DC")
    for r, poses in enumerate(rows):
        for j, p in enumerate(poses):
            sheet.alpha_composite(Image.fromarray(p), (4 + 32 * j, 34 * r + 33 - p.shape[0]))
    sheet.resize((sheet.width * 3, sheet.height * 3), 0).save(HERE / "contact.png")
    print(len(SPRITES), "animations,", len(listed), "poses")
    print({n: v["one_floor_line"] for n, v in index.items() if not v["one_floor_line"]})


if __name__ == "__main__":
    main()
