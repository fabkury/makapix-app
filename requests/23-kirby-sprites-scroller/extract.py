"""Request 23, step 1: cut a sprite sheet into its animations.

    python extract.py SHEET.png

Writes `sprites/<NN>/<FF>.png` (one folder per animation, frames padded to one size and standing on
one baseline) and `contact.png`, the sheet with every found frame boxed and numbered `animation.frame`
for checking by eye.

How: the background is the sheet's transparency, or else its most common color. Pixels that are not
background are grouped into sprites (touching, or closer than GAP pixels). Sprites whose boxes overlap
vertically form a row; a row is split into animations at horizontal gaps wider than SPLIT times the
row's usual gap. `MANUAL` overrides the guess for a sheet where it is wrong.
"""
import json
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

GAP = 2      # parts of one sprite may be this many background pixels apart
SPLIT = 2.5  # a gap this many times the row's median gap starts a new animation
MIN = 6      # ignore specks smaller than this on both sides (stray pixels, punctuation)
MANUAL = None  # or [[(x0, y0, x1, y1), ...], ...]: one list of frame boxes per animation

HERE = Path(__file__).parent


def background(a):
    if (a[..., 3] == 0).mean() > 0.2:
        return a[..., 3] == 0
    flat = a.reshape(-1, 4).view(np.uint32).ravel()
    values, counts = np.unique(flat, return_counts=True)
    return (flat == values[counts.argmax()]).reshape(a.shape[:2]) | (a[..., 3] == 0)


def boxes(mask):
    """Bounding boxes of the groups of set pixels, joined across gaps of up to GAP."""
    h, w = mask.shape
    grown = mask.copy()
    for _ in range((GAP + 1) // 2):  # growing both sides by one bridges two
        g = grown.copy()
        g[1:] |= grown[:-1]; g[:-1] |= grown[1:]; g[:, 1:] |= grown[:, :-1]; g[:, :-1] |= grown[:, 1:]
        grown = g
    seen = np.zeros_like(grown)
    out = []
    for y0, x0 in zip(*grown.nonzero()):
        if seen[y0, x0]:
            continue
        seen[y0, x0] = True
        stack, pts = [(y0, x0)], []
        while stack:
            y, x = stack.pop()
            pts.append((y, x))
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    q, p = y + dy, x + dx
                    if 0 <= q < h and 0 <= p < w and grown[q, p] and not seen[q, p]:
                        seen[q, p] = True
                        stack.append((q, p))
        ys, xs = np.array(pts).T
        real = mask[ys, xs]
        if real.any():
            ys, xs = ys[real], xs[real]
            out.append((int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())))
    return [b for b in out if b[2] - b[0] + 1 >= MIN or b[3] - b[1] + 1 >= MIN]


def animations(found):
    rows = []
    for b in sorted(found, key=lambda b: b[1]):
        if rows and b[1] <= rows[-1][1]:
            rows[-1][0].append(b); rows[-1][1] = max(rows[-1][1], b[3])
        else:
            rows.append([[b], b[3]])
    out = []
    for row, _ in rows:
        row.sort()
        gaps = [b[0] - a[2] for a, b in zip(row, row[1:])]
        limit = SPLIT * max(float(np.median(gaps)), 1) if gaps else 0
        out.append([row[0]])
        for g, b in zip(gaps, row[1:]):
            if g > limit:
                out.append([])
            out[-1].append(b)
    return out


def main(path):
    sheet = Image.open(path).convert("RGBA")
    a = np.array(sheet)
    bg = background(a)
    groups = MANUAL or animations(boxes(~bg))
    a[bg] = 0
    clean = Image.fromarray(a)
    contact = Image.alpha_composite(Image.new("RGBA", sheet.size, "#202020"), sheet)
    draw = ImageDraw.Draw(contact)
    out = HERE / "sprites"
    index = []
    for i, frames in enumerate(groups):
        w = max(b[2] - b[0] + 1 for b in frames)
        h = max(b[3] - b[1] + 1 for b in frames)
        folder = out / f"{i:02d}"
        folder.mkdir(parents=True, exist_ok=True)
        for j, (x0, y0, x1, y1) in enumerate(frames):
            cell = Image.new("RGBA", (w, h))
            crop = clean.crop((x0, y0, x1 + 1, y1 + 1))
            cell.paste(crop, ((w - crop.width) // 2, h - crop.height))  # centered, feet on the floor
            cell.save(folder / f"{j:02d}.png")
            draw.rectangle((x0 - 1, y0 - 1, x1 + 1, y1 + 1), outline="#00FF66")
            draw.text((x0, y0 - 11), f"{i}.{j}", fill="#FFFF00")
        index.append({"animation": i, "frames": len(frames), "width": w, "height": h, "boxes": frames})
    contact.save(HERE / "contact.png")
    (HERE / "sprites.json").write_text(json.dumps(index, indent=1))
    print(len(groups), "animations,", sum(len(g) for g in groups), "frames")


if __name__ == "__main__":
    main(sys.argv[1])
