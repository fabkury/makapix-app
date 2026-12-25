"""Piece 1 of request 27: "Pixel tree", 64x64, 64 frames x 75 ms (4.8 s).

A Christmas tree decorated with palette swatches that cycle color, a pulsing star, gifts, snow,
and the greeting shown word by word on a ribbon: MERRY / CHRISTMAS / FROM / MAKAPIX CLUB.
"""
import math

import numpy as np

from kit import (FONT3, FONT5, blank, blit, col, glow, hline, over, paint_mask, px, rect, sprite,
                 text_mask, vgradient, vline)

W = H = 64
N = 64
MS = 75
CX = 32  # the tree's center column

P = {  # the piece's palette
    "night0": "#060A1E", "night1": "#131D4C", "night2": "#22347A",
    "g0": "#0B3A2C", "g1": "#14633E", "g2": "#1F8F4C", "g3": "#4DC460",
    "bark0": "#3A2014", "bark1": "#6B3F22",
    "snow0": "#FFFFFF", "snow1": "#D5E6FA", "snow2": "#9DB9E6", "snow3": "#6C87C4",
    "gold0": "#FFF6B0", "gold1": "#FFD23F", "gold2": "#F0981E",
    "red": "#FF4B5C", "orange": "#FF9A3C", "yellow": "#FFE14D", "cyan": "#38E1FF",
    "blue": "#4F8DFF", "violet": "#A66BFF", "pink": "#FF6BD6",
    "ribbon0": "#5E0D1A", "ribbon1": "#A81F2D", "ribbon2": "#C9303B", "cream": "#FFF3D6",
}
C = {k: col(v) for k, v in P.items()}
SWATCHES = ["red", "orange", "yellow", "snow0", "cyan", "blue", "violet", "pink"]

# (first row, last row, half-width at the first row, half-width at the last row)
TIERS = [(8, 17, 0, 7), (15, 28, 3, 12), (25, 41, 5, 18)]


def half_width(t, y):
    y0, y1, a, b = t
    return round(a + (b - a) * (y - y0) / (y1 - y0))


def tree_layer():
    img = blank(W, H)
    inside = np.zeros((H, W), dtype=bool)
    rows = {}  # y -> half width of the widest tier on that row
    for ti, t in enumerate(TIERS):
        for y in range(t[0], t[1] + 1):
            hw = half_width(t, y)
            if y == t[1]:
                hw -= 1  # round the tips of each tier
            rows[y] = max(rows.get(y, 0), hw)
            for x in range(CX - hw, CX + hw + 1):
                inside[y, x] = True
    for ti, t in enumerate(TIERS):
        for y in range(t[0], t[1] + 1):
            hw = half_width(t, y) - (1 if y == t[1] else 0)
            for x in range(CX - hw, CX + hw + 1):
                # A later (lower) tier only paints where the upper one did not.
                if ti > 0 and y <= TIERS[ti - 1][1]:
                    up = half_width(TIERS[ti - 1], y) - (1 if y == TIERS[ti - 1][1] else 0)
                    if abs(x - CX) <= up:
                        continue
                u = (x - CX) / max(1, hw)
                shade = "g2"
                if u < -0.45 or (u < -0.2 and (x + y) % 2 == 0):
                    shade = "g3"
                if u > 0.4 or (u > 0.15 and (x + y) % 2 == 0):
                    shade = "g1"
                # The shadow an upper tier casts on the one below.
                if ti > 0:
                    prev = TIERS[ti - 1]
                    below = y - prev[1]
                    if 1 <= below <= 2 and abs(x - CX) <= half_width(prev, prev[1]) - below:
                        shade = "g0" if below == 1 else "g1"
                img[y, x] = C[shade]
    # A dark rim under every tier's lower edge, and on the right flank.
    for y in range(H):
        for x in range(W):
            if inside[y, x]:
                if y + 1 < H and not inside[y + 1, x] and y in (17, 28, 41):
                    img[y, x] = C["g0"]
                elif x + 1 < W and not inside[y, x + 1]:
                    img[y, x] = C["g0"]
    # Needle texture: a few light and dark flecks.
    for (x, y, s) in [(27, 13, "g3"), (33, 11, "g1"), (24, 22, "g3"), (36, 23, "g1"), (29, 19, "g3"),
                      (38, 26, "g0"), (20, 33, "g3"), (23, 38, "g3"), (30, 32, "g3"), (41, 36, "g0"),
                      (44, 39, "g0"), (36, 34, "g1"), (17, 38, "g3"), (33, 39, "g1"), (27, 35, "g1")]:
        if inside[y, x]:
            img[y, x] = C[s]
    # Snow resting on the tiers' left tips and upper edges.
    for (x, y) in [(25, 16), (26, 16), (26, 15), (20, 27), (21, 27), (22, 26), (21, 26),
                   (14, 40), (15, 40), (16, 39), (15, 39), (17, 38),
                   (38, 16), (43, 27), (44, 27), (49, 40), (48, 40)]:
        img[y, x] = C["snow0"]
    for (x, y) in [(27, 17), (22, 28), (23, 27), (16, 41), (17, 40), (39, 17), (45, 28), (50, 41)]:
        img[y, x] = C["snow1"]
    # Trunk.
    rect(img, CX - 2, 42, CX + 2, 46, C["bark1"])
    vline(img, CX + 1, 42, 46, C["bark0"])
    vline(img, CX + 2, 42, 46, C["bark0"])
    hline(img, CX - 2, CX + 2, 42, C["bark0"])
    return img


def ground_layer():
    img = blank(W, H)
    for x in range(W):
        top = 46 - round(2.4 * math.cos((x - 31.5) / 32 * math.pi / 2))
        for y in range(top, 52):
            d = y - top
            c = "snow0" if d == 0 else "snow1" if d < 3 else "snow2"
            if d >= 3 and (x + y) % 2 == 0 and d < 5:
                c = "snow1"
            img[y, x] = C[c]
    # Blue dips for a little relief.
    for (x0, x1, y) in [(4, 9, 48), (52, 58, 49), (22, 27, 50), (38, 45, 49)]:
        hline(img, x0, x1, y, C["snow2"])
    return img


def gifts_layer():
    img = blank(W, H)
    big = sprite([
        "..yy.yy..",
        "...yyy...",
        "RRRRyRRRR",
        "rrrryrrrr",
        "rrrryrrrd",
        "yyyyyyyyy",
        "rrrryrrrd",
        "rrrryrrrd",
        "dddddddd.",
    ], {"R": col("#FF8A93"), "r": C["red"], "d": col("#B02240"), "y": C["yellow"]})
    blit(img, big, 13, 38)
    mid = sprite([
        ".ww.ww.",
        "..www..",
        "BBBwBBB",
        "bbbwbbb",
        "wwwwwww",
        "bbbwbbd",
        "ddddddd",
    ], {"B": col("#8FB6FF"), "b": C["blue"], "d": col("#2B4FB5"), "w": C["snow0"]})
    blit(img, mid, 41, 40)
    small = sprite([
        ".g.g.",
        "VVgVV",
        "vvgvv",
        "ggggg",
        "vvgvd",
    ], {"V": col("#C9A3FF"), "v": C["violet"], "d": col("#6A3FC0"), "g": C["gold1"]})
    blit(img, small, 49, 42)
    return img


ORNAMENTS = [  # (x, y) of the top-left pixel of each 3x3 swatch
    (31, 11), (27, 19), (35, 20), (31, 24), (22, 30), (29, 31), (37, 30), (42, 34),
    (21, 34), (26, 37), (33, 37), (39, 38),
]


def lights_layer(f):
    img = blank(W, H)
    for k, (x, y) in enumerate(ORNAMENTS):
        idx = (k * 3 + y // 5 + f // 4) % len(SWATCHES)
        c = C[SWATCHES[idx]]
        rect(img, x, y, x + 2, y + 2, c)
        px(img, x, y, C["snow0"])               # the glint
        px(img, x + 2, y + 2, C["g0"])          # the corner in shade
        # A swatch sparkles for two frames as it turns white.
        if SWATCHES[idx] == "snow0" and f % 4 < 2:
            for (dx, dy) in [(1, -1), (-1, 1), (3, 1), (1, 3)]:
                px(img, x + dx, y + dy, C["gold0"])
    return img


STAR = sprite([
    "...o...",
    "...y...",
    "oyyYyyo",
    ".yYYYy.",
    "..yYy..",
    ".yy.yy.",
    ".o...o.",
], {"Y": col("#FFF6B0"), "y": col("#FFD23F"), "o": col("#F0981E")})


def star_layer(f):
    img = blank(W, H)
    p = f % 16
    level = [0, 0, 1, 1, 2, 2, 3, 3, 3, 3, 2, 2, 1, 1, 0, 0][p]
    over(img, glow(W, H, CX, 5, 6 + 2 * level, P["gold1"], 70 + 25 * level))
    blit(img, STAR, CX - 3, 1)
    cx, cy = CX, 4
    if level >= 1:
        for (dx, dy) in [(-3, -3), (3, -3)]:
            px(img, cx + dx, cy + dy, C["gold0"])
    if level >= 2:
        for (dx, dy) in [(-5, 0), (5, 0), (0, 5)]:
            px(img, cx + dx, cy + dy, C["gold1"])
        px(img, cx, cy, C["snow0"])
    if level >= 3:
        for (dx, dy) in [(-6, 0), (6, 0), (-4, -4), (4, -4), (0, 6)]:
            px(img, cx + dx, cy + dy, C["gold0"])
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
            px(img, cx + dx, cy + dy, C["gold0"])
    return img


def sky_layer():
    img = vgradient(W, H, [(0, P["night0"]), (30, P["night1"]), (52, P["night2"])])
    for (x, y, c) in [(5, 4, "snow2"), (12, 14, "snow3"), (52, 6, "snow2"), (58, 18, "snow3"),
                      (45, 12, "snow3"), (8, 27, "snow3"), (20, 6, "snow3"), (56, 31, "snow3"),
                      (3, 38, "snow3"), (60, 40, "snow3"), (40, 3, "snow2")]:
        img[y, x] = C[c]
    return img


FAR = [(3, 5, 0.0), (9, 40, 1.1), (15, 22, 2.3), (22, 57, 0.4), (28, 9, 3.0), (35, 47, 1.9),
       (41, 30, 5.1), (47, 14, 4.2), (53, 52, 2.8), (59, 35, 0.9), (18, 3, 4.6), (44, 61, 3.6)]
NEAR = [(6, 18, 0.5), (14, 50, 2.0), (24, 33, 3.9), (38, 8, 1.3), (50, 44, 5.0), (57, 25, 2.9),
        (31, 60, 4.4)]


def snow_layer(f, streams, speed, color, amp):
    img = blank(W, H)
    for (x0, y0, ph) in streams:
        y = (y0 + speed * f) % 64
        x = x0 + round(amp * math.sin(2 * math.pi * y / 32 + ph))
        px(img, x % W, y, color)
    return img


WORDS = [text_mask("MERRY", FONT5), text_mask("CHRISTMAS", FONT5), text_mask("FROM", FONT5),
         text_mask("MAKAPIX CLUB", FONT3)]


def greeting_layer(f):
    img = blank(W, H)
    hline(img, 0, W - 1, 51, C["ribbon0"])
    hline(img, 0, W - 1, 52, C["gold1"])
    rect(img, 0, 53, W - 1, 62, C["ribbon1"])
    hline(img, 0, W - 1, 53, C["ribbon2"])
    hline(img, 0, W - 1, 62, C["ribbon0"])
    hline(img, 0, W - 1, 63, C["gold1"])
    for x in range(1, W, 4):  # stitches along the gold trim
        px(img, x, 52, C["gold0"])
        px(img, x + 2, 63, C["gold2"])
    p, k = (f + 3) % 16, ((f + 3) // 16) % 4
    dy = {0: 7, 1: 4, 2: 1, 14: -3, 15: -7}.get(p, 0)
    m = WORDS[k]
    mh, mw = m.shape
    x = (W - mw) // 2
    y = 54 + (7 - mh) // 2 + dy
    word = blank(W, H)
    paint_mask(word, m, x + 1, y + 1, C["ribbon0"])
    paint_mask(word, m, x, y, C["cream"])
    word[:54] = 0   # the word only shows inside the ribbon
    word[62:] = 0
    over(img, word)
    return img


def frames(count=N):
    sky, ground, tree, gifts = sky_layer(), ground_layer(), tree_layer(), gifts_layer()
    halo = glow(W, H, CX, 27, 30, "#3F6FE0", 60)
    out = []
    for f in range(count):
        out.append([
            ("Sky", sky),
            ("Halo", halo),
            ("Snow, far", snow_layer(f, FAR, 1, C["snow3"], 1.5)),
            ("Ground", ground),
            ("Tree", tree),
            ("Gifts", gifts),
            ("Swatches", lights_layer(f)),
            ("Star", star_layer(f)),
            ("Snow, near", snow_layer(f, NEAR, 2, C["snow0"], 2.0)),
            ("Greeting", greeting_layer(f)),
        ])
    return out


PALETTE = list(dict.fromkeys(P.values()))
