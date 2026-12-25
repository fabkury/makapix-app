"""Piece 2 of request 27: "Cabin in the snow", 128x128, 64 frames x 75 ms (4.8 s).

A log cabin at night: lit windows, chimney smoke, blinking lights along the eaves, a small lit
tree, a snowman, snow in two depths. The greeting is always on screen: MERRY CHRISTMAS in the
sky, FROM MAKAPIX CLUB on a wooden sign in the snow.
"""
import math
import random

import numpy as np

from kit import (FONT3, FONT5, blank, blit, col, disc, glow, hline, mask_up, over, paint_mask, px,
                 rect, sprite, text_mask, vgradient, vline)

W = H = 128
N = 64
MS = 75

P = {
    "night0": "#070B22", "night1": "#101B4A", "night2": "#24457F", "night3": "#3A6A9A",
    "mount": "#1A2E63", "pine0": "#0B1634", "pine1": "#13244E",
    "snow0": "#FFFFFF", "snow1": "#D5E6FA", "snow2": "#9DB9E6", "snow3": "#6C87C4",
    "wood0": "#2E1A10", "wood1": "#3E2415", "wood2": "#5A3620", "wood3": "#6B4226",
    "wood4": "#8A5A36", "wood5": "#A8744A",
    "stone0": "#4B5068", "stone1": "#6E7388", "stone2": "#9CA3B8",
    "warm0": "#FFE9A6", "warm1": "#FFD15C", "warm2": "#FFA838",
    "red": "#E23B4E", "red0": "#8E1B2E",
    "g0": "#0B3A2C", "g1": "#14633E", "g2": "#1F8F4C", "g3": "#4DC460",
    "cyan": "#38E1FF", "pink": "#FF6BD6", "cream": "#FFF3D6", "carrot": "#FF8A2B", "coal": "#14131F",
}
C = {k: col(v) for k, v in P.items()}
AX, AY = 64, 56   # the roof's apex; both slopes run at 45 degrees from here


def sky_layer():
    return vgradient(W, H, [(0, P["night0"]), (38, P["night1"]), (74, P["night2"]), (86, P["night3"])])


_rng = random.Random(27)
STARS = [(_rng.randrange(2, 126), _rng.randrange(2, 62), _rng.choice([16, 32, 32, 64]), _rng.randrange(64),
          _rng.random() < 0.18) for _ in range(46)]


def stars_layer(f):
    img = blank(W, H)
    for (x, y, period, phase, big) in STARS:
        t = ((f + phase) % period) / period
        b = 0.5 + 0.5 * math.cos(2 * math.pi * t)       # 1 = brightest
        c = "snow0" if b > 0.8 else "snow2" if b > 0.35 else "snow3"
        px(img, x, y, C[c])
        if big and b > 0.8:
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
                px(img, x + dx, y + dy, C["snow3"])
    return img


def hills_layer():
    img = blank(W, H)
    # A far range with moonlit caps.
    ridge = [(0, 70), (10, 64), (20, 58), (28, 63), (36, 68), (46, 74), (84, 74), (94, 66),
             (104, 59), (112, 62), (120, 67), (127, 64)]
    tops = {}
    for (x0, y0), (x1, y1) in zip(ridge, ridge[1:]):
        for x in range(x0, x1 + 1):
            tops[x] = round(y0 + (y1 - y0) * (x - x0) / max(1, x1 - x0))
    for x, top in tops.items():
        vline(img, x, top, 86, C["mount"])
        cap = 5 if top < 62 else 3 if top < 66 else 1
        for d in range(cap):
            if d < cap - 1 or (x % 3 != 0):
                px(img, x, top + d, C["snow3"])
    # A line of pines in front of it.
    r = random.Random(5)
    x = -3
    while x < W + 4:
        h = r.randrange(9, 17)
        base = 84
        half = max(2, h // 3)
        shade = C["pine0"] if r.random() < 0.65 else C["pine1"]
        for i in range(h):
            hw = round(half * i / (h - 1))
            if i % 4 == 3:
                hw = max(0, hw - 1)           # notches make the boughs
            hline(img, x - hw, x + hw, base - h + i, shade)
        if r.random() < 0.5:
            px(img, x, base - h, C["snow3"])
            px(img, x - 1, base - h + 2, C["snow3"])
        x += r.randrange(4, 8)
    return img


def ground_layer():
    img = blank(W, H)
    for x in range(W):
        top = 83 + round(1.6 * math.sin(x / 19.0) + 1.2 * math.sin(x / 7.0 + 1.0))
        for y in range(top, H):
            d = y - top
            c = "snow0" if d == 0 else "snow1" if d <= 2 else "snow2"
            if d in (3, 4) and (x + y) % 2 == 0:
                c = "snow1"
            img[y, x] = C[c]
    # Moonlit swells and blue hollows.
    for (x0, x1, y) in [(3, 12, 92), (94, 99, 91), (112, 124, 95), (26, 36, 108), (112, 122, 106)]:
        hline(img, x0, x1, y, C["snow1"])
        hline(img, x0 + 2, x1 - 2, y - 1, C["snow1"])
    for (x0, x1, y) in [(4, 14, 99), (93, 100, 100), (114, 126, 101), (72, 90, 109), (30, 50, 110)]:
        hline(img, x0, x1, y, C["snow3"])
    # The shade at the foot of the cabin and footprints leading away from the door.
    hline(img, 37, 91, 104, C["snow3"])
    hline(img, 39, 93, 105, C["snow3"])
    for (x, y) in [(72, 107), (76, 106), (81, 108), (85, 107), (90, 108), (94, 106)]:
        hline(img, x, x + 1, y, C["snow3"])
    return img


def cabin_layer():
    img = blank(W, H)
    # Chimney, behind the roof.
    rect(img, 74, 50, 81, 74, C["stone1"])
    vline(img, 74, 50, 74, C["stone2"])
    vline(img, 81, 50, 74, C["stone0"])
    for (x0, x1, y) in [(74, 77, 53), (78, 81, 53), (74, 75, 57), (76, 81, 57), (74, 78, 61),
                        (79, 81, 61), (74, 76, 65), (77, 81, 65)]:
        hline(img, x0, x1, y, C["stone0"])
    rect(img, 73, 48, 82, 49, C["snow0"])
    hline(img, 74, 81, 47, C["snow0"])
    hline(img, 73, 82, 50, C["snow2"])
    # Gable: vertical planks.
    for y in range(AY + 1, 80):
        for x in range(AX - (y - AY), AX + (y - AY) + 1):
            img[y, x] = C["wood1"] if (x - AX) % 5 == 2 else C["wood2"]
    # Wall: six logs, four rows each.
    for i in range(6):
        y = 80 + 4 * i
        rect(img, 40, y, 88, y + 3, C["wood3"])
        hline(img, 40, 88, y, C["wood4"])
        hline(img, 40, 88, y + 3, C["wood1"])
        for x in (40, 86):                     # the logs' cut ends at the corners
            rect(img, x, y, x + 2, y + 3, C["wood5"])
            hline(img, x, x + 2, y + 3, C["wood1"])
            px(img, x + 1, y + 1, C["wood3"])
    rect(img, 43, 80, 85, 81, C["wood1"])      # the eaves' shade on the top log
    # Roof: a board edge under a thick blanket of snow, at 45 degrees, overhanging the walls.
    for d in range(0, 31):
        thick = 4 + (1 if d % 7 in (2, 3) else 0) + (1 if d % 11 == 5 else 0)
        for sx in (AX - d, AX + d):
            y = AY + d
            px(img, sx, y, C["wood0"])
            px(img, sx, y + 1, C["wood0"])
            px(img, sx, y - 1, C["snow2"])
            px(img, sx, y - 2, C["snow1"])
            for k in range(3, thick + 1):
                px(img, sx, y - k, C["snow0"])
    for (x, y) in [(AX - 1, AY - 6), (AX, AY - 6), (AX + 1, AY - 6), (AX, AY - 7)]:
        px(img, x, y, C["snow0"])
    for (sx, n) in [(AX - 30, 4), (AX + 30, 4), (AX - 29, 2), (AX + 29, 2)]:   # icicles
        vline(img, sx, AY + (abs(sx - AX)) + 2, AY + abs(sx - AX) + 1 + n, C["snow1"])
    # Attic window.
    rect(img, 61, 67, 67, 73, C["wood0"])
    rect(img, 62, 68, 66, 72, C["warm1"])
    vline(img, 64, 68, 72, C["wood2"])
    hline(img, 62, 66, 70, C["wood2"])
    hline(img, 60, 68, 74, C["snow0"])
    # Windows.
    for wx in (45, 74):
        rect(img, wx - 1, 85, wx + 10, 96, C["wood0"])
        rect(img, wx, 86, wx + 9, 95, C["warm1"])
        rect(img, wx + 1, 87, wx + 8, 93, C["warm0"])
        hline(img, wx, wx + 9, 95, C["warm2"])
        hline(img, wx, wx + 9, 94, C["warm2"])
        vline(img, wx + 4, 86, 95, C["wood2"])
        vline(img, wx + 5, 86, 95, C["wood2"])
        hline(img, wx, wx + 9, 90, C["wood2"])
        hline(img, wx - 2, wx + 11, 97, C["snow0"])     # snow on the sill
        hline(img, wx - 1, wx + 10, 98, C["snow2"])
    # A candle in the left window, a little tree in the right one.
    vline(img, 47, 92, 93, C["red"]); px(img, 47, 91, C["snow0"])
    px(img, 81, 91, C["g2"]); hline(img, 80, 82, 92, C["g2"]); hline(img, 80, 82, 93, C["g1"])
    # Door.
    rect(img, 58, 85, 69, 103, C["wood0"])
    rect(img, 59, 86, 68, 103, C["red0"])
    for x in (62, 65):
        vline(img, x, 86, 103, col("#6E1424"))
    hline(img, 59, 68, 86, C["red"])
    px(img, 67, 96, C["warm1"])
    # Wreath on the door.
    ring = sprite([
        ".gGGg.",
        "gG..Gg",
        "G....g",
        "G....g",
        "gG..gg",
        ".rRrg.",
    ], {"G": C["g3"], "g": C["g2"], "r": C["red"], "R": col("#FF8A93")})
    blit(img, ring, 61, 88)
    # Doorstep.
    rect(img, 56, 104, 71, 105, C["stone1"])
    hline(img, 56, 71, 104, C["snow0"])
    hline(img, 56, 71, 106, C["stone0"])
    return img


def window_light_layer(f):
    level = [1.0, 0.9, 1.0, 0.82, 0.94, 1.0, 0.88, 0.96][f % 8]
    img = blank(W, H)
    for (cx, cy, r, peak) in [(50, 91, 19, 120), (79, 91, 19, 120), (64, 70, 9, 80)]:
        over(img, glow(W, H, cx, cy, r, P["warm1"], round(peak * level)))
    # Light falling on the snow in front of each window.
    spill = blank(W, H)
    for wx in (45, 74):
        for i in range(5):
            a = round((190 - 34 * i) * level)
            hline(spill, wx - 1 - 2 * i, wx + 10 + 2 * i, 105 + i, (255, 236, 170, max(0, a)))
    over(img, spill)
    return img


def smoke_layer(f):
    img = blank(W, H)
    for j in range(4):
        age = (f + 8 * j) % 32
        t = age / 32
        x = round(78 + 9 * t + 2.0 * math.sin(2 * math.pi * (t * 1.25 + j * 0.25)))
        y = round(45 - 13 * t)
        r = 1.5 + 2.6 * t
        a = round(210 * (1 - t) ** 1.6)
        puff = blank(W, H)
        disc(puff, x, y, r, (157, 185, 230, a))
        disc(puff, x - 1, y - 1, max(0.8, r - 1.4), (213, 230, 250, a))
        over(img, puff)
    return img


def yard_layer():
    img = blank(W, H)
    # The little tree on the right.
    cx = 106
    tiers = [(85, 91, 0, 4), (89, 97, 2, 6), (95, 103, 3, 8)]
    for (y0, y1, a, b) in tiers:
        for y in range(y0, y1 + 1):
            hw = round(a + (b - a) * (y - y0) / (y1 - y0)) - (1 if y == y1 else 0)
            for x in range(cx - hw, cx + hw + 1):
                u = (x - cx) / max(1, hw)
                c = "g3" if u < -0.4 else "g1" if u > 0.35 else "g2"
                if y == y1 or x == cx + hw:
                    c = "g0"
                img[y, x] = C[c]
    rect(img, cx - 1, 104, cx, 106, C["wood1"])
    for (x, y) in [(cx - 4, 91), (cx - 3, 90), (cx - 6, 97), (cx - 5, 96), (cx - 8, 103), (cx - 7, 102),
                   (cx + 4, 91), (cx + 6, 97), (cx + 8, 103), (cx - 1, 86)]:
        px(img, x, y, C["snow0"])
    # Its star.
    for (dx, dy) in [(0, -1), (-1, 0), (0, 0), (1, 0), (0, 1)]:
        px(img, cx + dx, 83 + dy, C["warm1"])
    px(img, cx, 83, C["warm0"])
    hline(img, cx - 5, cx + 5, 107, C["snow3"])
    # The snowman on the left.
    sx = 21
    disc(img, sx, 101, 6.3, C["snow1"])
    disc(img, sx, 92, 4.4, C["snow1"])
    disc(img, sx, 85, 3.3, C["snow1"])
    disc(img, sx - 1, 100, 4.6, C["snow0"])
    disc(img, sx - 1, 91, 3.0, C["snow0"])
    disc(img, sx - 1, 84, 2.1, C["snow0"])
    for (cy, r) in [(101, 6.3), (92, 4.4), (85, 3.3)]:      # the shaded right rim
        for y in range(int(cy - r), int(cy + r) + 1):
            for x in range(sx + 2, int(sx + r) + 1):
                if (x - sx) ** 2 + (y - cy) ** 2 <= r * r and (x + 1 - sx) ** 2 + (y - cy) ** 2 > r * r - 2:
                    px(img, x, y, C["snow2"])
    hline(img, sx - 5, sx + 6, 108, C["snow3"])
    # Hat, eyes, carrot, scarf, buttons, arms.
    rect(img, sx - 2, 77, sx + 2, 81, C["coal"])
    hline(img, sx - 4, sx + 4, 82, C["coal"])
    hline(img, sx - 2, sx + 2, 80, C["red"])
    px(img, sx - 1, 84, C["coal"]); px(img, sx + 2, 84, C["coal"])
    hline(img, sx + 1, sx + 4, 86, C["carrot"]); px(img, sx + 1, 85, C["carrot"])
    hline(img, sx - 3, sx + 3, 88, C["red"])
    hline(img, sx - 2, sx + 3, 89, C["red0"])
    vline(img, sx + 3, 89, 93, C["red"]); vline(img, sx + 4, 90, 92, C["red0"])
    for y in (92, 95, 99, 102):
        px(img, sx, y, C["coal"])
    for (x, y) in [(sx - 5, 91), (sx - 6, 90), (sx - 7, 89), (sx - 8, 88), (sx - 8, 90), (sx - 9, 87),
                   (sx + 5, 92), (sx + 6, 91), (sx + 7, 90), (sx + 8, 89), (sx + 9, 88), (sx + 8, 91)]:
        px(img, x, y, C["wood2"])
    return img


EAVE_BULBS = [(sx, AY + d + 2, i) for i, d in enumerate(range(4, 30, 4)) for sx in (AX - d, AX + d)]
TREE_BULBS = [(104, 89), (108, 93), (103, 95), (107, 99), (101, 101), (111, 101), (105, 103)]
BULB_COLORS = ["red", "warm1", "cyan", "pink"]


def lights_layer(f):
    img = blank(W, H)
    step = f // 8
    for (x, y, i) in EAVE_BULBS:
        name = BULB_COLORS[i % 4]
        on = (i + step) % 2 == 0
        if on:
            over(img, glow(W, H, x, y, 4, P[name], 120))
            px(img, x, y, C[name])
            px(img, x, y + 1, C[name])
        else:
            r, g, b, _ = C[name]
            px(img, x, y, (r // 3, g // 3, b // 3 + 20, 255))
    for k, (x, y) in enumerate(TREE_BULBS):
        name = BULB_COLORS[(k + step) % 4]
        if (k + f // 4) % 4 != 0:
            over(img, glow(W, H, x, y, 3, P[name], 110))
            px(img, x, y, C[name])
    return img


_r2 = random.Random(64)
FAR = [(_r2.randrange(W), _r2.randrange(64), _r2.random() * 6.28) for _ in range(26)]
NEAR = [(_r2.randrange(W), _r2.randrange(128), _r2.random() * 6.28, _r2.random() < 0.3) for _ in range(20)]


def snow_far_layer(f):
    img = blank(W, H)
    for (x0, y0, ph) in FAR:
        for twin in (0, 64):
            y = (y0 + f) % 64 + twin
            x = x0 + round(3 * math.sin(2 * math.pi * 3 * y / 128 + ph))
            px(img, x % W, y, C["snow2"])
    return img


def snow_near_layer(f):
    img = blank(W, H)
    for (x0, y0, ph, big) in NEAR:
        y = (y0 + 2 * f) % 128
        x = (x0 + round(4 * math.sin(2 * math.pi * y / 128 + ph))) % W
        px(img, x, y, C["snow0"])
        if big:
            px(img, (x + 1) % W, y, C["snow0"])
            px(img, x, y + 1, C["snow0"])
            px(img, (x + 1) % W, y + 1, C["snow1"])
    return img


def greeting_layer():
    img = blank(W, H)
    # MERRY / CHRISTMAS: red letters at 2x, capped with snow, over a dark shadow.
    for (word, y) in [("MERRY", 5), ("CHRISTMAS", 22)]:
        m = mask_up(text_mask(word, FONT5), 2)
        mh, mw = m.shape
        x = (W - mw) // 2
        paint_mask(img, m, x + 2, y + 2, C["night0"])
        paint_mask(img, m, x + 1, y + 1, C["red0"])
        paint_mask(img, m, x, y, C["red"])
        for my in range(mh):
            for mx in range(mw):
                if m[my, mx]:
                    up1 = my >= 1 and m[my - 1, mx]
                    up2 = my >= 2 and m[my - 2, mx]
                    if not up1:
                        img[y + my, x + mx] = C["snow0"]
                    elif not up2:
                        img[y + my, x + mx] = C["snow1"]
        # A few lumps so the snow is not a ruler line.
        for mx in range(0, mw, 5):
            if m[0, mx] and (mx // 5) % 2 == 0:
                px(img, x + mx, y - 1, C["snow0"])
                px(img, x + mx + 1, y - 1, C["snow0"])
    # The sign: FROM + the app's wordmark at 2x, cream on wood.
    rect(img, 2, 112, 125, 125, C["wood3"])
    hline(img, 2, 125, 112, C["wood4"])
    hline(img, 2, 125, 125, C["wood1"])
    vline(img, 2, 112, 125, C["wood4"])
    vline(img, 125, 112, 125, C["wood1"])
    for x in (12, 13, 114, 115):
        vline(img, x, 126, 127, C["wood1"])
    # Snow resting on the sign.
    hline(img, 1, 126, 111, C["snow0"])
    for (x0, x1) in [(3, 20), (30, 52), (60, 70), (78, 104), (112, 124)]:
        hline(img, x0, x1, 110, C["snow0"])
    for (x0, x1) in [(8, 14), (36, 44), (84, 96)]:
        hline(img, x0, x1, 109, C["snow0"])
    hline(img, 2, 125, 112, C["snow2"])
    frm = text_mask("FROM", FONT5)
    paint_mask(img, frm, 6, 117, C["wood0"])
    paint_mask(img, frm, 5, 116, C["cream"])
    x = 33
    for word in ("MAKAPIX", "CLUB"):
        mark = mask_up(text_mask(word, FONT3), 2)
        paint_mask(img, mark, x + 1, 115, C["wood0"])
        paint_mask(img, mark, x, 114, C["cream"])
        x += mark.shape[1] + 6
    return img


def frames(count=N):
    sky, hills, ground, cabin, yard, greet = (sky_layer(), hills_layer(), ground_layer(), cabin_layer(),
                                              yard_layer(), greeting_layer())
    out = []
    for f in range(count):
        out.append([
            ("Sky", sky),
            ("Stars", stars_layer(f)),
            ("Hills", hills),
            ("Snow, far", snow_far_layer(f)),
            ("Ground", ground),
            ("Smoke", smoke_layer(f)),
            ("Cabin", cabin),
            ("Yard", yard),
            ("Window light", window_light_layer(f)),
            ("Lights", lights_layer(f)),
            ("Snow, near", snow_near_layer(f)),
            ("Greeting", greet),
        ])
    return out


PALETTE = list(dict.fromkeys(P.values()))
