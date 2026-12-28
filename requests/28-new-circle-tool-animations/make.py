"""Request 28: three loops about the circle that is symmetric at every size (ADR 0102).

    python make.py              # build all three: out/<name>.mkpx and a preview .webp beside it
    python make.py sweep        # or: sweep | box | tunnel
    python make.py sheet        # work/sheet-<name>.png, a few frames of each, for looking at

Needs `cargo build -p makapix-cli --release` at the repository root, NumPy and Pillow.

Every circle in the pictures is the engine's own: `circles.json` holds what the Shape tool drew at
each size from 2 to 64 px before the fix and after it (see `extract.py`). The frames are composed
here as stacks of named pixel layers and handed to the engine, which writes the `.mkpx`.
"""
import importlib.util
import json
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REQUESTS = os.path.dirname(HERE)


def _load(name, folder, file="kit.py"):
    path = os.path.join(REQUESTS, next(d for d in os.listdir(REQUESTS) if d.startswith(folder)), file)
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


fonts = _load("kit17", "17-")     # the reader of the app's bundled .mkf fonts
kit = _load("kit27", "27-")       # layers -> action script -> mkpx -> verified .mkpx
kit.HERE, kit.OUT, kit.WORK = HERE, os.path.join(HERE, "out"), os.path.join(HERE, "work")

with open(os.path.join(HERE, "circles.json")) as fh:
    _packed = json.load(fh)


def circle(engine, kind, n):
    """The n x n circle of `engine` ('old' | 'new'), `kind` ('outline' | 'fill'), as booleans."""
    rows = _packed[engine][kind][str(n)]
    return np.array([[c == "1" for c in format(int(r, 16), f"0{n}b")] for r in rows], dtype=bool)


def uneven(m):
    """The pixels of a square mask that lack one of their seven mirror images."""
    full = m.copy()
    for t in (m[::-1], m[:, ::-1], m[::-1, ::-1], m.T, m.T[::-1], m.T[:, ::-1], m.T[::-1, ::-1]):
        full &= t
    return m & ~full


def put(img, m, x, y, c, zoom=1):
    """Paint mask `m` with its top-left pixel at (x, y), each pixel `zoom` wide."""
    if m.size and m.any():
        kit.paint_mask(img, kit.mask_up(m, zoom), x, y, kit.col(c))


def text(img, s, cx, y, c, font="tiny5"):
    """One line with its ink centered on `cx` and the top of its capitals at `y`."""
    f = fonts.font("latin_" + font)
    x0, _, x1, _ = f.ink(s)
    y0 = f.ink("H")[1]
    left = cx - (x1 - x0 + 1) // 2
    for px, py in f.layout(s)[0]:
        kit.px(img, left + px - x0, y + py - y0, kit.col(c))


def frame_rect(img, x0, y0, x1, y1, c):
    kit.hline(img, x0, x1, y0, c); kit.hline(img, x0, x1, y1, c)
    kit.vline(img, x0, y0, y1, c); kit.vline(img, x1, y0, y1, c)


INK = "#10162a"; PANEL = "#1b2542"; EDGE = "#2c3a63"; FAINT = "#263357"
CREAM = "#fff1d6"; OLD = "#ffb65c"; BAD = "#ff4d6d"; NEW = "#5cf0b4"; GOLD = "#ffd84a"; DIM = "#7f8cb5"
LEFT, RIGHT, TOP, SIDE = 3, 65, 25, 60       # the two panels: x of each, y, and their side


def stage(head):
    """The layers both comparisons share: the ground with two panels, and the words above them."""
    ground = kit.blank(128, 128)
    ground[:, :] = kit.col(INK)
    for x in (LEFT, RIGHT):
        kit.rect(ground, x, TOP, x + SIDE - 1, TOP + SIDE - 1, kit.col(PANEL))
        frame_rect(ground, x - 1, TOP - 1, x + SIDE, TOP + SIDE, kit.col(EDGE))
    words = kit.blank(128, 128)
    text(words, head, 64, 3, CREAM, "pixellari")
    text(words, "Before", LEFT + SIDE // 2, 17, OLD)
    text(words, "Now", RIGHT + SIDE // 2, 17, NEW)
    return ground, words


# ---- 1. Every size, before and now: the 1 px outline ------------------------------------------

class sweep:
    SLUG = "01-circles-even-at-every-size"
    NAME = "Circles, every size"
    SIZES = list(range(5, 29)) + list(range(27, 5, -1))
    N, MS, ZOOM = len(SIZES), 140, 2
    PALETTE = [INK, PANEL, EDGE, FAINT, CREAM, OLD, BAD, NEW, DIM]

    @classmethod
    def frames(cls, count):
        ground, words = stage("Rounder circles")
        lines = kit.blank(128, 128)
        for x in (LEFT, RIGHT):
            for i in range(2, SIDE - 2):
                for px, py in ((i, SIDE // 2 - 1), (i, SIDE // 2), (SIDE // 2 - 1, i), (SIDE // 2, i)):
                    kit.px(lines, x + px, TOP + py, kit.col(FAINT))
                if i % 2 == 0:
                    kit.px(lines, x + i, TOP + i, kit.col(FAINT))
                    kit.px(lines, x + SIDE - 1 - i, TOP + i, kit.col(FAINT))
        caption = kit.blank(128, 128)
        text(caption, "The same on every side,", 64, 108, CREAM)
        text(caption, "at every size.", 64, 117, CREAM)
        out = []
        for f in range(count):
            n = cls.SIZES[f % cls.N]
            old, new = circle("old", "outline", n), circle("new", "outline", n)
            off = SIDE // 2 - n     # centers a circle of any size, even or odd, at zoom 2
            before, marks, now, notes = (kit.blank(128, 128) for _ in range(4))
            put(before, old, LEFT + off, TOP + off, OLD, cls.ZOOM)
            put(marks, uneven(old), LEFT + off, TOP + off, BAD, cls.ZOOM)
            put(now, new, RIGHT + off, TOP + off, NEW, cls.ZOOM)
            assert not uneven(new).any()
            bad = int(uneven(old).sum())
            text(notes, "lopsided" if bad else "even", LEFT + SIDE // 2, 88, BAD if bad else DIM)
            text(notes, "even", RIGHT + SIDE // 2, 88, NEW)
            text(notes, f"{n} x {n}", 64, 97, CREAM)
            out.append([("Background", ground), ("Mirror lines", lines), ("Circle, before", before),
                        ("Lopsided pixels", marks), ("Circle, now", now), ("Notes", notes),
                        ("Headline and labels", words), ("Caption", caption)])
        return out


# ---- 2. A filled circle and the box it was dragged in ------------------------------------------

class box:
    SLUG = "02-filled-circle-fills-its-box"
    NAME = "Circles, filled"
    SIZES = [n for n in range(2, 15) for _ in range(3)] + [14] * 3 + list(range(13, 2, -1))
    N, MS, ZOOM = len(SIZES), 110, 4
    PALETTE = [INK, PANEL, EDGE, FAINT, CREAM, OLD, BAD, NEW, GOLD, DIM, "#ffffff"]
    CURSOR = ["#.....", "##....", "#o#...", "#oo#..", "#ooo#.", "#oo###", "#o#...", "##...."]

    @classmethod
    def frames(cls, count):
        z = cls.ZOOM
        ground, words = stage("Fills its box")
        grid = kit.blank(128, 128)
        for x in (LEFT, RIGHT):
            for i in range(2, SIDE - 1, z):
                kit.vline(grid, x + i, TOP + 2, TOP + SIDE - 3, kit.col(FAINT))
                kit.hline(grid, x + 2, x + SIDE - 3, TOP + i, kit.col(FAINT))
        caption = kit.blank(128, 128)
        text(caption, "A filled circle touches", 64, 108, CREAM)
        text(caption, "all four sides of its box.", 64, 117, CREAM)
        arrow = kit.sprite(cls.CURSOR, {"#": kit.col(INK), "o": kit.col("#ffffff")})
        out = []
        for f in range(count):
            n = cls.SIZES[f % cls.N]
            old, new = circle("old", "fill", n), circle("new", "fill", n)
            assert not (old & ~new).any()       # the old fill never had a pixel the new one lacks
            before, missed, now, drag, hand, notes = (kit.blank(128, 128) for _ in range(6))
            ox, oy = 3, 3                         # the box's top-left cell, on the grid, in a panel
            put(before, old, LEFT + ox, TOP + oy, OLD, z)
            put(now, new, RIGHT + ox, TOP + oy, NEW, z)
            # What the old fill left empty: every other pixel, so it reads as "not there".
            gap = kit.mask_up(new & ~old, z)
            yy, xx = np.indices(gap.shape)
            put(missed, gap & ((xx + yy) % 2 == 0), LEFT + ox, TOP + oy, BAD)
            for x in (LEFT, RIGHT):
                x0, y0, x1, y1 = x + ox - 1, TOP + oy - 1, x + ox + n * z, TOP + oy + n * z
                for i in range(x0, x1 + 1):
                    if (i - x0) % 4 < 2 or i == x1:
                        kit.px(drag, i, y0, kit.col(GOLD)); kit.px(drag, i, y1, kit.col(GOLD))
                for j in range(y0, y1 + 1):
                    if (j - y0) % 4 < 2 or j == y1:
                        kit.px(drag, x0, j, kit.col(GOLD)); kit.px(drag, x1, j, kit.col(GOLD))
                kit.blit(hand, arrow, min(x1, x + SIDE - 6), min(y1, TOP + SIDE - 8))
            ys, xs = np.nonzero(old)
            got = f"{xs.max() - xs.min() + 1} x {ys.max() - ys.min() + 1}" if len(xs) else "nothing"
            text(notes, got, LEFT + SIDE // 2, 88, OLD if got == f"{n} x {n}" else BAD)
            text(notes, f"{n} x {n}", RIGHT + SIDE // 2, 88, NEW)
            text(notes, f"box: {n} x {n}", 64, 97, GOLD)
            out.append([("Background", ground), ("Pixel grid", grid), ("Circle, before", before),
                        ("Missing pixels", missed), ("Circle, now", now), ("Dragged box", drag),
                        ("Pointer", hand), ("Notes", notes), ("Headline and labels", words),
                        ("Caption", caption)])
        return out


# ---- 3. A tunnel of rings: the same drawing with the old circles, then with the new ----------

class tunnel:
    SLUG = "03-ring-tunnel-before-and-now"
    NAME = "Ring tunnel"
    N, MS, HALF = 96, 70, 48
    FILLS = ["#3b1d6e", "#5a1f8a", "#8a2387", "#c2306e", "#e8553f", "#f28c28"]
    RIMS = ["#7b5cff", "#b06cff", "#ff6ad5", "#ff8fa3", "#ffc15e", "#ffe66d"]
    PALETTE = FILLS + RIMS + [INK, BAD, NEW, "#ffffff"]

    @classmethod
    def frames(cls, count):
        out = []
        ground = kit.blank(64, 64)
        ground[:, :] = kit.col(cls.FILLS[0])
        for f in range(count):
            t = f % cls.N
            engine = "old" if t < cls.HALF else "new"
            discs, rims, plate, word = (kit.blank(64, 64) for _ in range(4))
            # A ring is born at the center every 4 frames and grows 2 px a frame, out to 64 px.
            births = [b for b in range(t - 31, t + 1) if b % 4 == 0]
            # The ring that last reached the edge stays there as the disc all the others ride on.
            put(discs, circle(engine, "fill", 64), 0, 0, cls.FILLS[(births[0] // 4 - 1) % 6])
            for b in births:                       # oldest (largest) first
                n = 2 * (t - b) + 2
                c = (b // 4) % 6
                put(discs, circle(engine, "fill", n), 32 - n // 2, 32 - n // 2, cls.FILLS[c])
                put(rims, circle(engine, "outline", n), 32 - n // 2, 32 - n // 2, cls.RIMS[c])
            label = "before" if engine == "old" else "now"
            f5 = fonts.font("latin_tiny5")
            x0, _, x1, _ = f5.ink(label)
            w = x1 - x0 + 1
            kit.rect(plate, 32 - w // 2 - 3, 54, 32 - w // 2 + w + 2, 62, kit.col(INK))
            text(word, label, 32, 56, BAD if engine == "old" else NEW)
            out.append([("Background", ground), ("Discs", discs), ("Rims", rims),
                        ("Label plate", plate), ("Label", word)])
        return out


PIECES = {"sweep": sweep, "box": box, "tunnel": tunnel}


def preview(piece, count):
    """A looping lossless WebP of the engine's own renders of the saved file, scaled up."""
    side = 512
    shots = []
    for f in range(count):
        im = Image.open(os.path.join(kit.WORK, f"{piece.SLUG}-{f:03d}.png")).convert("RGBA")
        shots.append(im.resize((side, side), Image.NEAREST))
    shots[0].save(os.path.join(kit.OUT, f"{piece.SLUG}.webp"), save_all=True, append_images=shots[1:],
                  duration=piece.MS, loop=0, lossless=True, method=6)
    os.remove(os.path.join(kit.OUT, f"{piece.SLUG}-frame1-4x.png"))


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["sheet"]:
        for key, piece in PIECES.items():
            fr = piece.frames(piece.N)
            picks = [round(i * (piece.N - 1) / 7) for i in range(8)]
            kit.sheet(fr, picks, 512 // fr[0][0][1].shape[0], os.path.join(kit.WORK, f"sheet-{key}.png"))
        sys.exit()
    for key in (args or list(PIECES)):
        piece = PIECES[key]
        fr = piece.frames(piece.N + 1)
        # The loop closes: what would be drawn one frame past the end is frame 1 again.
        for (name, a), (_, b) in zip(fr[piece.N], fr[0]):
            assert np.array_equal(a, b), f"{key}: layer '{name}' does not loop"
        kit.build(piece.SLUG, fr[:piece.N], piece.MS, palette=piece.PALETTE, palette_name=piece.NAME)
        preview(piece, piece.N)
