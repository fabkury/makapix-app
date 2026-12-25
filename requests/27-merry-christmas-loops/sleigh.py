"""Piece 3 of request 27: "Sleigh over the moon", 128x128, 64 frames x 75 ms (4.8 s).

Santa's sleigh and two reindeer cross a big moon in silhouette, towing a ribbon that carries the
whole greeting like a marquee: MERRY CHRISTMAS FROM MAKAPIX CLUB. Snowy rooftops scroll below in
two depths.
"""
import math
import random

import numpy as np

from kit import (FONT3, blank, blit, col, disc, glow, hline, over, px, rect, sprite, text_mask,
                 vgradient, vline)

W = H = 128
N = 64
MS = 75
STEP = 5            # the sleigh's pixels per frame, right to left
TRAIN = 192         # nose of the lead reindeer to the ribbon's tail: STEP * N - W
K0 = 25             # the loop starts with the sleigh at the left and the ribbon across the moon

P = {
    "sky0": "#15113F", "sky1": "#38297E", "sky2": "#7A3B8E", "sky3": "#D0628A",
    "ink": "#0E0920", "rim": "#7C69C4",
    "far": "#2A1A55", "far1": "#7E6CC0", "near": "#170F30", "near1": "#241848",
    "moon0": "#FFF8E0", "moon1": "#F6E7B8", "moon2": "#E3CE98",
    "snow0": "#FFFFFF", "snow1": "#E9E4FB", "snow2": "#B9ACE6", "snow3": "#8576C4",
    "warm0": "#FFE9A6", "warm1": "#FFC65C", "warm2": "#F0981E",
    "red": "#D8334A", "red0": "#A32036", "red1": "#F0606E", "red2": "#6A1222", "cream": "#FFF3D6",
    "gold": "#FFD15C", "skin": "#F2C6A0", "sack": "#6B4226", "sack1": "#8A5A36",
    "nose": "#FF3B4E",
}
C = {k: col(v) for k, v in P.items()}


def sky_layer():
    return vgradient(W, H, [(0, P["sky0"]), (48, P["sky1"]), (92, P["sky2"]), (116, P["sky3"])])


_rng = random.Random(1225)
STARS = [(_rng.randrange(2, 126), _rng.randrange(2, 88), _rng.choice([16, 32, 32, 64]), _rng.randrange(64),
          _rng.random() < 0.2) for _ in range(54)]
MOON = (66, 44, 28)


def stars_layer(f):
    img = blank(W, H)
    mx, my, mr = MOON
    for (x, y, period, phase, big) in STARS:
        if (x - mx) ** 2 + (y - my) ** 2 <= (mr + 3) ** 2:
            continue
        t = ((f + phase) % period) / period
        b = 0.5 + 0.5 * math.cos(2 * math.pi * t)
        c = "snow0" if b > 0.8 else "snow2" if b > 0.35 else "snow3"
        px(img, x, y, C[c])
        if big and b > 0.8:
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
                px(img, x + dx, y + dy, C["snow3"])
    return img


def moon_layer():
    img = blank(W, H)
    mx, my, mr = MOON
    over(img, glow(W, H, mx, my, 50, P["warm0"], 95))
    disc(img, mx, my, mr, C["moon1"])
    disc(img, mx - 2, my - 2, mr - 3, C["moon0"])
    # Craters.
    for (cx, cy, r) in [(56, 34, 4.2), (76, 38, 2.6), (60, 54, 3.2), (80, 56, 5.0), (70, 26, 1.8),
                        (48, 46, 1.8), (72, 64, 2.0), (86, 44, 1.6)]:
        disc(img, cx, cy, r, C["moon1"])
        for a in range(-40, 140, 6):      # a darker lip on the lower right of each crater
            x = round(cx + r * math.cos(math.radians(a)))
            y = round(cy + r * math.sin(math.radians(a)))
            if (x - mx) ** 2 + (y - my) ** 2 <= mr * mr:
                px(img, x, y, C["moon2"])
    # The limb in shade, lower right.
    for y in range(my - mr, my + mr + 1):
        for x in range(mx - mr, mx + mr + 1):
            d2 = (x - mx) ** 2 + (y - my) ** 2
            if d2 <= mr * mr and d2 > (mr - 1.6) ** 2 and (x - mx) + (y - my) > 6:
                px(img, x, y, C["moon2"])
    return img


def clouds_layer():
    img = blank(W, H)
    for (x0, x1, y, c) in [(0, 30, 84, "sky2"), (6, 22, 83, "sky2"), (84, 127, 78, "sky2"),
                           (96, 120, 77, "sky2"), (30, 70, 92, "sky3"), (40, 60, 91, "sky3"),
                           (100, 127, 96, "sky3"), (0, 12, 96, "sky3")]:
        r, g, b, _ = C[c]
        hline(img, x0, x1, y, (r, g, b, 110))
    return img


def far_strip():
    """The far village: one 64-px-wide silhouette that tiles."""
    s = blank(64, H)
    F, L = C["far"], C["far1"]
    for x in range(64):
        top = 107 + round(2 * math.sin(2 * math.pi * x / 64))
        vline(s, x, top, H - 1, F)
    def house(x0, x1, wall_top, apex):
        rect(s, x0, wall_top, x1, 110, F)
        mid = (x0 + x1) / 2
        for y in range(apex, wall_top + 1):
            hw = (y - apex) * ((x1 - x0) / 2 + 1) / max(1, wall_top - apex)
            hline(s, round(mid - hw), round(mid + hw), y, F)
            px(s, round(mid - hw), y, L)          # moonlit snow on the left slope
        px(s, round(mid), apex, L)
    house(5, 14, 101, 96)
    house(48, 58, 102, 97)
    # A church with a steeple.
    rect(s, 27, 99, 36, 110, F)
    rect(s, 30, 90, 33, 99, F)
    for i, y in enumerate(range(85, 90)):
        hline(s, 32 - (i + 1) // 2, 31 + (i + 1) // 2, y, F)
    px(s, 31, 84, L); px(s, 30, 90, L); px(s, 27, 99, L); px(s, 28, 99, L)
    for (cx, h) in [(20, 10), (23, 7), (42, 11), (45, 8), (62, 9), (1, 8)]:
        for i in range(h):
            hw = (i * 3) // h
            hline(s, cx - hw, cx + hw, 108 - h + i, F)
        px(s, cx, 108 - h, L)
    for (x, y) in [(8, 104), (11, 104), (31, 103), (32, 103), (31, 94), (51, 105), (55, 105)]:
        px(s, x, y, C["warm1"])
    return s


def near_strip():
    """The near rooftops: one 128-px-wide strip that tiles."""
    s = blank(128, H)
    K, K1 = C["near"], C["near1"]
    rect(s, 0, 121, 127, 127, K)

    def roof(x0, x1, eave_y, apex_y, windows, chimney=None):
        mid = (x0 + x1) // 2
        if chimney:
            cx, top = chimney
            rect(s, cx, top, cx + 4, eave_y, K1)
            vline(s, cx + 4, top, eave_y, K)
            rect(s, cx - 1, top - 2, cx + 5, top - 1, C["snow1"])
            hline(s, cx - 1, cx + 5, top, C["snow2"])
        rect(s, x0 + 3, eave_y, x1 - 3, 127, K)
        for x in range(x0, x1 + 1):
            t = abs(x - mid) / max(1, (x1 - x0) / 2)
            y = round(apex_y + (eave_y - apex_y) * t)
            vline(s, x, y, eave_y, K1)
            px(s, x, y - 3, C["snow0"])
            px(s, x, y - 2, C["snow0"] if x <= mid else C["snow1"])
            px(s, x, y - 1, C["snow1"] if x <= mid else C["snow2"])
            px(s, x, y, C["snow2"] if x <= mid else C["snow3"])
        hline(s, x0, x1, eave_y + 1, K)
        for (wx, wy) in windows:
            rect(s, wx, wy, wx + 4, wy + 5, C["warm1"])
            rect(s, wx + 1, wy + 1, wx + 3, wy + 3, C["warm0"])
            vline(s, wx + 2, wy, wy + 5, K)
            hline(s, wx, wx + 4, wy + 3, K)

    roof(2, 42, 113, 103, [(10, 117), (28, 117)], chimney=(30, 100))
    roof(52, 84, 116, 109, [(65, 120)], chimney=(58, 106))
    roof(92, 126, 112, 101, [(98, 116), (114, 116)], chimney=(114, 98))
    # A snowy pine between the first two houses.
    for i in range(20):
        hw = (i * 5) // 20 - (1 if i % 5 == 4 else 0)
        hline(s, 47 - hw, 47 + hw, 105 + i, K1 if i % 5 else K)
    for (x0, x1, y) in [(46, 47, 108), (45, 47, 113), (44, 46, 118), (43, 46, 123)]:
        hline(s, x0, x1, y, C["snow1"])
        px(s, x0, y + 1, C["snow2"])
    px(s, 47, 105, C["snow0"])
    return s


def scrolled(strip, dx):
    """`strip` tiled across the canvas, shifted right by `dx`."""
    sw = strip.shape[1]
    idx = [(x - dx) % sw for x in range(W)]
    return strip[:, idx].copy()


def near_glow(strip_img):
    """A warm halo around every lit window of the near strip."""
    img = blank(W, H)
    warm = C["warm0"]
    ys, xs = np.nonzero(np.all(strip_img == np.array(warm, dtype=np.uint8), axis=-1))
    seen = set()
    for y, x in zip(ys, xs):
        key = (int(x) // 4, int(y) // 4)
        if key in seen:
            continue
        seen.add(key)
        over(img, glow(W, H, int(x) + 1, int(y) + 1, 8, P["warm1"], 70))
    return img


INK = {"k": C["ink"], "r": C["rim"], "N": C["nose"], "g": C["gold"], "w": C["snow0"], "R": C["red"],
       "c": C["skin"], "D": C["red0"], "d": C["red2"], "b": C["sack"], "B": C["sack1"]}

DEER_BODY = [
    "...r.r..........",
    "..rk.kr.........",
    "..k.kk..........",
    "...kk...........",
    ".rrkk...........",
    "rkkkk...........",
    "kkkkkk.......r..",
    ".kkkkkrrrrrrrkk.",
    "...kkkkkkkkkkkk.",
    "...kkkkkkkkkkkk.",
    "...kkkkkkkkkkk..",
]
DEER_LEGS = [
    [   # stretched out
        "..kkk......kkk..",
        ".kk..........kk.",
        "kk............kk",
        "k..............k",
    ],
    [   # passing
        "...kkk....kkk...",
        "...kk......kk...",
        "..kk........kk..",
        "..k..........k..",
    ],
    [   # gathered under the body
        "....kkk..kkk....",
        ".....kkkkkk.....",
        "......kkkk......",
        "................",
    ],
    [   # passing
        "...kkk....kkk...",
        "...kk......kk...",
        "..kk........kk..",
        "..k..........k..",
    ],
]
SLEIGH = [
    ".............RRR.........",
    "............RRRRRw.......",
    "...........wwwww....BB...",
    "...........cccR....Bbbb..",
    "...........wwcR...Bbbbbb.",
    "..........RwwRRR..Bbbbbb.",
    "dd.......kRRRRRRR.bbbbbb.",
    "d.d......DDDDDDDDDDDDDDDD",
    "d..d.ddddDDDDDDDDDDDDDDDD",
    ".d.dDDDDDDDDDDDDDDDDDDDDD",
    ".ddgggggggggggggggggggggd",
    "..dDDDDDDDDDDDDDDDDDDDDD.",
    "...ddddddddddddddddddd...",
    "......k............k.....",
    ".k....k............k...k.",
    "..kkkkkkkkkkkkkkkkkkkkk..",
]
F3 = dict(FONT3)
F3[" "] = ["."] * 5                    # a narrow space, so the whole train fits one loop
GREETING = "MERRY CHRISTMAS FROM MAKAPIX CLUB"
RIBBON_W = text_mask(GREETING, F3).shape[1] + 6     # 2 px margin each side and a 2 px swallowtail
assert 62 + RIBBON_W <= TRAIN, (RIBBON_W, TRAIN)


def train_x(f):
    return W - STEP * ((f + K0) % N)


def train_y(f):
    return 34 + round(2 * math.sin(2 * math.pi * f / 32))


def sleigh_layer(f):
    img = blank(W, H)
    L, y = train_x(f), train_y(f)
    for i, dx in enumerate((0, 15)):
        pose = ((f + 4 * i) // 2) % 4
        bob = [0, -1, -1, 0][pose]
        spr = sprite(DEER_BODY + DEER_LEGS[pose], INK)
        blit(img, spr, L + dx, y + bob)
        px(img, L + dx + 6, y + bob + 8, C["gold"])            # a bell on the collar
    px(img, L - 1, y + 6, C["nose"])                            # the lead reindeer's red nose
    px(img, L, y + 6, C["nose"])
    hline(img, L + 12, L + 42, y + 7, C["ink"])                 # the reins, to Santa's glove
    blit(img, sprite(SLEIGH, INK), L + 33, y)
    return img


def nose_glow_layer(f):
    L, y = train_x(f), train_y(f)
    pulse = [120, 150, 180, 150][(f // 2) % 4]
    return glow(W, H, L - 0.5, y + 6, 5, P["nose"], pulse)


def ribbon_layer(f):
    """The greeting: a red ribbon with gold edges and cream letters, rippling as it is towed."""
    img = blank(W, H)
    L, y = train_x(f), train_y(f)
    x0 = L + 62
    top = y + 5

    def wave(i):
        # Still where it is tied to the sleigh, freer toward the tail.
        amp = min(1.5, 0.3 + i / 40)
        return round(amp * math.sin(2 * math.pi * (i / 52 - f / 16)))

    # The two cords from the sleigh's back to the ribbon's corners.
    for i in range(1, 5):
        px(img, x0 - i, top + 2 + i // 2, C["ink"])
        px(img, x0 - i, top + 6 - i // 2, C["ink"])
    for i in range(RIBBON_W):
        o = wave(i)
        crease = i > 0 and wave(i) != wave(i - 1)
        rows = range(0, 9)
        if i >= RIBBON_W - 2:                      # the swallowtail: a notch in the last columns
            rows = [r for r in range(0, 9) if abs(r - 4) > (i - (RIBBON_W - 3))]
        for r in rows:
            c = C["gold"] if r in (0, 8) else C["red0"] if (crease or r == 7) else C["red"]
            if r == 1 and not crease:
                c = C["red1"]
            px(img, x0 + i, top + o + r, c)
    # Letters ride on the wave one whole glyph at a time, so none is ever sheared.
    gx = 2
    for ch in GREETING:
        g = F3[ch]
        o = wave(gx + len(g[0]) // 2)
        for ry, row in enumerate(g):
            for rx, bit in enumerate(row):
                if bit == "#":
                    px(img, x0 + gx + rx, top + o + 2 + ry, C["cream"])
        gx += len(g[0]) + 1
    return img


def dust_layer(f):
    """Sparkling dust shed by the sleigh's runners; each mote falls and fades over 12 frames."""
    img = blank(W, H)
    for age in range(0, 12):
        e = (f - age) % N
        if (e + K0) % N > (f + K0) % N:
            continue                                 # shed before this pass began
        r = random.Random(e * 7919)
        for _ in range(2):
            x = train_x(e) + 36 + r.randrange(0, 20)
            y = train_y(e) + 16 + r.randrange(0, 4) + round(age * (0.7 + r.random() * 0.6))
            c = "snow0" if age < 3 else "warm0" if age < 6 else "warm1" if age < 9 else "warm2"
            if age < 2 and r.random() < 0.4:
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
                    px(img, x + dx, y + dy, C["warm1"])
            px(img, x, y, C[c])
    return img


_r2 = random.Random(2026)
FAR_SNOW = [(_r2.randrange(32), _r2.randrange(64)) for _ in range(9)]
NEAR_SNOW = [(_r2.randrange(64), _r2.randrange(128), _r2.random() < 0.3) for _ in range(11)]


def snow_far_layer(f):
    img = blank(W, H)
    for (x0, y0) in FAR_SNOW:
        for j in range(4):       # the set repeats under a shift of (32, 64), which is one loop
            px(img, (x0 + 32 * j + f // 2) % W, (y0 + 64 * j + f) % H, C["snow2"])
    return img


def snow_near_layer(f):
    img = blank(W, H)
    for (x0, y0, big) in NEAR_SNOW:
        for j in range(2):       # one loop moves a flake by (64, 128)
            x, y = (x0 + 64 * j + f) % W, (y0 + 2 * f) % H
            px(img, x, y, C["snow0"])
            if big:
                px(img, (x + 1) % W, y, C["snow0"])
                px(img, x, (y + 1) % H, C["snow1"])
    return img


def frames(count=N):
    sky, moon, clouds = sky_layer(), moon_layer(), clouds_layer()
    far, near = far_strip(), near_strip()
    out = []
    for f in range(count):
        roofs = scrolled(near, 2 * f)
        out.append([
            ("Sky", sky),
            ("Stars", stars_layer(f)),
            ("Moon", moon),
            ("Clouds", clouds),
            ("Village, far", scrolled(far, f)),
            ("Snow, far", snow_far_layer(f)),
            ("Stardust", dust_layer(f)),
            ("Greeting", ribbon_layer(f)),
            ("Sleigh", sleigh_layer(f)),
            ("Red nose", nose_glow_layer(f)),
            ("Rooftops", roofs),
            ("Window glow", near_glow(roofs)),
            ("Snow, near", snow_near_layer(f)),
        ])
    return out


PALETTE = list(dict.fromkeys(P.values()))
