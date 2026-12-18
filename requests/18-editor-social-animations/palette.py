"""Request 18, animation 4: the palette swap. One landscape, three palettes: its eight colors are
replaced one swatch at a time, from day to sunset to night and back to day."""
import math

from common import DIM, LINE, PANEL, TEXT, background, caption, title
from kit import Px

MS = 100
W, H = 104, 62
X0, Y0 = 12, 21
PARTS = ["Sky", "Horizon glow", "Sun", "Clouds", "Mountains", "Hills", "Trees", "Lake"]
PALETTES = [
    ("Day", ["#5CB8F0", "#A8DCF8", "#FFE45C", "#FFFFFF", "#7C8FC8", "#5FBF6A", "#2E8B57", "#3E8FD8"]),
    ("Sunset", ["#5B3A8C", "#F0884A", "#FFD166", "#FFB0A0", "#7A3B78", "#B5503C", "#5A2A3A", "#C8587A"]),
    ("Night", ["#10143A", "#27306B", "#E8ECFF", "#3A4478", "#1B2250", "#173A4A", "#0C2030", "#1D2C66"]),
]
SWAP, HOLD = 2, 9           # frames a swatch takes; frames a finished palette rests
PER = 8 * SWAP + HOLD
N = PER * 3


def scene():
    """Eight {(x, y)} sets, one per palette entry, in scene coordinates."""
    part = [set() for _ in range(8)]
    for y in range(H):
        for x in range(W):
            m = 34 - 11 * abs(math.sin(x / 17 + 0.4)) - 4 * math.sin(x / 6.0)
            hill = 43 + 4 * math.sin(x / 13 + 2)
            if y >= 50:
                i = 7
            elif y >= hill:
                i = 5
            elif y >= m:
                i = 4
            elif math.hypot(x - 76, y - 15) <= 7.5:
                i = 2
            elif y >= 27:
                i = 1
            else:
                i = 0
            part[i].add((x, y))
    for cx, cy, r in ((20, 10, 4), (26, 9, 5), (32, 11, 3.5), (54, 18, 3), (59, 17, 4), (92, 8, 3.5), (97, 9, 3)):
        for y in range(H):
            for x in range(W):
                if math.hypot(x - cx, (y - cy) * 1.5) <= r and y <= cy + 1:
                    for s in part:
                        s.discard((x, y))
                    part[3].add((x, y))
    for cx, h in ((8, 14), (17, 10), (41, 12), (64, 9), (88, 15), (97, 11)):
        base = 50
        for j in range(h):
            half = min(1 + j * 4 // h + j % 3, 5)
            for i in range(-half, half + 1):
                q = (cx + i, base - h + j)
                if 0 <= q[0] < W:
                    for s in part:
                        s.discard(q)
                    part[6].add(q)
    for y in range(51, H):                                       # ripples: sky shows in the lake
        for x in range(W):
            if (y % 3 == 0) and ((x + y * 5) % 11 < 5):
                part[7].discard((x, y))
                part[1].add((x, y))
    return part


def frames():
    part = scene()
    out = []
    for f in range(N):
        stage, s = divmod(f, PER)
        old, new = PALETTES[stage][1], PALETTES[(stage + 1) % 3][1]
        done = min(8, (s + 1) // SWAP) if s < 8 * SWAP else 8     # swatches already replaced
        hot = s // SWAP if s < 8 * SWAP else -1
        cols = [new[i] if i < done else old[i] for i in range(8)]
        name = PALETTES[(stage + 1) % 3][0] if done == 8 else PALETTES[stage][0]
        stack = [("Background", background()),
                 ("Frame", Px().border(X0 - 2, Y0 - 2, X0 + W + 1, Y0 + H + 1, LINE).border(X0 - 1, Y0 - 1, X0 + W, Y0 + H, "#0C0C10"))]
        for i in range(8):
            layer = Px()
            for x, y in part[i]:
                layer.put(X0 + x, Y0 + y, cols[i])
            stack.append((PARTS[i], layer))
        row, hi = Px().rrect(11, 88, 116, 103, PANEL), Px()
        for i in range(8):
            x = 14 + i * 13
            row.rrect(x, 90, x + 9, 101, cols[i])
            if i == hot:
                hi.border(x - 1, 89, x + 10, 102, "#FFFFFF")
        row.text("latin_tiny5", name, 64, 106, DIM, align="center")
        stack += [("Palette", row), ("Swatch being replaced", hi), ("Title", title()),
                  ("Caption", caption("One drawing, any palette"))]
        out.append((MS, stack))
    return out
