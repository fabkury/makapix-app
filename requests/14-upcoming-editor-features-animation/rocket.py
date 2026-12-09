"""Request 14, animation 3: the rocket delivery. A rocket tows a banner over a moon; the banner
rolls up and unrolls with the next feature while stars drift by at three speeds."""
import math
import random

from kit import Px, mix

MS = 150
PER = 14
FEATURES = [
    ("FRAME", "CONTROLS", "#E0457B", "#FFFFFF"),
    ("4-SECOND", "FRAMES", "#FF9A4D", "#2A1408"),
    ("14 NEW", "FONTS", "#6FE08A", "#0E2A16"),
    ("GRID", "DIVISIONS", "#4FD6E8", "#0A2630"),
    ("STRAIGHT", "STROKES", "#FFC83D", "#2A1F04"),
    ("FRAMES", "PREVIEW", "#B58CFF", "#1B0E33"),
]
N = PER * len(FEATURES)  # 84

INK = "#0B0820"
ROCKET = [
    "....RRR.................",
    "....RRRR................",
    ".....RRRWWWWWWWW........",
    "..DDWWWWWWWWWWWWWWRR....",
    ".DDDWWWWWWBBWWWWWWRRRR..",
    ".DDDWWWWWBLBBWWWWWRRRRRR",
    ".DDDWWWWWBBBBWWWWWRRRRRR",
    ".DDDGGGGGGBBGGGGGGRRRR..",
    "..DDGGGGGGGGGGGGGGRR....",
    ".....RRRGGGGGGGG........",
    "....RRRR................",
    "....RRR.................",
]
FLAMES = [
    ["...YYO", ".YYYWO", "YYWWWO", ".YYYWO", "...YYO"],
    ["....YO", "..YYWO", ".YYWWO", "..YYWO", "....YO"],
    ["..YYYO", "YYYWWO", ".YWWWO", "YYYWWO", "..YYYO"],
]


def bob(f, lag=0):
    return round(2 * math.sin(2 * math.pi * (f - lag) / 14))


def space():
    p = Px()
    for y0, y1, c in ((0, 34, "#0C0924"), (35, 76, "#120D31"), (77, 127, "#19113D")):
        p.rect(0, y0, 127, y1, c)
    for cx, cy, r, c in ((30, 44, 17, "#1A1344"), (37, 40, 10, "#231955"), (98, 92, 19, "#1E1548"), (103, 88, 10, "#281C5C")):
        p.disc(cx, cy, r, c)
    return p


def starfield(f, seed, period, speed, count, color, big=False):
    rnd = random.Random(seed)
    spots = [(rnd.randrange(period), rnd.randrange(2, 110)) for _ in range(count)]
    p = Px()
    shift = round(f * speed)
    for sx, sy in spots:
        for rep in range(-1, 128 // period + 2):
            x = sx + rep * period - shift % period
            p.put(x, sy, color)
            if big and (sx + sy) % 3 == 0:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    p.put(x + dx, sy + dy, "#8D90D0")
    return p


def planet():
    cx, cy, r = 19, 101, 10
    p = Px().disc(cx, cy, r, "#2FA8A0")
    for (x, y) in list(p):
        if (y - cy) in (-6, -5, 1, 2, 7):
            p[(x, y)] = "#5ED4C4"
        if x - cx + (y - cy) > 9:
            p[(x, y)] = "#1D7C82"
    for y in range(cy - 7, cy + 8):
        for x in range(cx - 21, cx + 22):
            v = ((x - cx) / 20.0) ** 2 + ((y - cy) / 5.0) ** 2
            if 0.72 <= v <= 1.0 and (y > cy or (x, y) not in p):
                p.put(x, y, "#FFD98A" if v > 0.86 else "#C99A4A")
    return p


def moon():
    p = Px().disc(112, 31, 5.4, "#C9CBE0")
    return p.put(110, 29, "#9A9CBC").put(111, 29, "#9A9CBC").put(114, 33, "#9A9CBC").put(113, 30, "#9A9CBC").put(110, 33, "#9A9CBC")


def comet(f):
    p = Px()
    k = f - 44
    if 0 <= k < 7:
        hx, hy = 124 - 11 * k, 24 + 4 * k
        for i in range(7):
            p.put(hx + i * 2, hy - i * 0.7, "#FFFFFF" if i < 2 else "#9AD8FF" if i < 4 else "#4B5CC0")
            p.put(hx + i * 2 + 1, hy - i * 0.7, "#9AD8FF" if i < 3 else "#4B5CC0")
    return p


def surface(f):
    p = Px()
    shift = (2 * f) % 84
    for x in range(128):
        u = (x + shift) % 84
        top = round(117 + 2.5 * math.sin(2 * math.pi * u / 84) + 1.5 * math.sin(4 * math.pi * u / 84 + 1))
        p.rect(x, top, x, 127, "#3A3468")
        p.put(x, top, "#7D76BE")
        p.put(x, top + 1, "#5650A0")
        for c0, w, d in ((8, 9, 4), (37, 6, 7), (60, 11, 5)):
            if c0 <= u < c0 + w:
                p.rect(x, top + d, x, top + d + (1 if c0 < u < c0 + w - 1 else 0), "#262150")
        if u == 50:  # a flag someone left
            p.rect(x, top - 7, x, top - 1, "#C9CBE0")
        if u in (51, 52, 53):
            p.rect(x, top - 7, x, top - 5, "#FF4D5E")
    return p


def heading():
    p = Px().text("latin_pixellari", "COMING IN 1.28", 64, 6, "#FFC83D", "center", outline=INK)
    return p.text("vexed_everyday_slight", "Makapix Editor", 64, 22, "#8FE9F5", "center")


def banner_geometry(f):
    k, t = divmod(f, PER)
    part = {0: 0.25, 1: 0.65, PER - 2: 0.65, PER - 1: 0.25}.get(t, 1.0)
    by = 66 + bob(f, 3)
    x1 = 79
    x0 = x1 - round(73 * part)
    return k, part, x0, x1, by


def banner(f):
    k, part, x0, x1, by = banner_geometry(f)
    _, _, bg, fg = FEATURES[k]
    p = Px().rect(x0, by, x1, by + 24, bg)
    p.rect(x0, by, x1, by, "#FFFFFF").rect(x0, by + 24, x1, by + 24, INK)
    for s in range(2):  # two soft folds travelling toward the tail
        fx = x1 - 6 - ((f * 4 + s * 37) % 74)
        if fx > x0 + 2:
            p.rect(fx, by + 1, fx, by + 23, mix(bg, "#FFFFFF", 0.35))
    if part < 1:  # the rolled-up end
        p.rect(x0 - 2, by - 1, x0, by + 25, INK).rect(x0 - 1, by, x0 - 1, by + 24, fg if fg != "#FFFFFF" else "#F0C0D0")
    else:  # a swallowtail that flutters
        for y in range(by, by + 25):
            d = 5 - abs(by + 12 - y) // 2 + (1 if (f + y // 6) % 2 else 0)
            for x in range(x0, x0 + max(0, d)):
                p.cut(x, y)
    p.rect(x1, by - 2, x1 + 1, by + 26, "#C9CBE0")  # the pole
    return p


def banner_words(f):
    k, part, x0, x1, by = banner_geometry(f)
    a, b, _, fg = FEATURES[k]
    clip = (x0 + 2, by + 1, x1 - 1, by + 23)
    p = Px().text("latin_pixoid_bold", a, 44, by + 4, fg, "center", clip=clip)
    return p.text("latin_pixoid_bold", b, 44, by + 14, fg, "center", clip=clip)


def rope(f):
    _, _, _, x1, by = banner_geometry(f)
    ry = 54 + bob(f)
    p = Px()
    p.line(x1 + 2, by, 86, by + 9, "#9A9CBC").line(x1 + 2, by + 24, 86, by + 12, "#9A9CBC")
    p.line(86, by + 10, 93, ry + 6, "#9A9CBC")
    return p


def exhaust(f):
    ry = 54 + bob(f)
    p = Px()
    for j, dy in enumerate((-3, 1, 4, -1)):
        d = (f * 3 + j * 4) % 16
        c = "#FFE27A" if d < 5 else "#FF9A4D" if d < 10 else "#7A4A6A"
        p.put(82 - d, ry + dy + (d // 6) * (1 if j % 2 else -1), c)
    return p


def flame(f):
    ry = 54 + bob(f)
    rows = FLAMES[f % 3]
    return Px().art(83, ry - 2, rows, {"Y": "#FF9A4D", "W": "#FFE27A", "O": "#FFF6C9"})


def rocket(f):
    ry = 54 + bob(f)
    p = Px().art(88, ry - 6, ROCKET, {"R": "#FF4D5E", "W": "#F4F4FA", "G": "#C3C5DA", "B": "#2F6BFF", "L": "#9AD8FF", "D": "#5A5C7A"})
    return p.outline(INK)


def frames():
    out = []
    for f in range(N):
        out.append((MS, [
            ("Space", space()),
            ("Far stars", starfield(f, 11, 42, 0.5, 9, "#5C5F9A")),
            ("Stars", starfield(f, 23, 84, 1, 12, "#B9BCE8")),
            ("Near stars", starfield(f, 37, 84, 2, 5, "#FFFFFF", big=True)),
            ("Moon", moon()), ("Planet", planet()), ("Comet", comet(f)), ("Surface", surface(f)),
            ("Heading", heading()), ("Rope", rope(f)), ("Banner", banner(f)), ("Banner words", banner_words(f)),
            ("Exhaust", exhaust(f)), ("Flame", flame(f)), ("Rocket", rocket(f)),
        ]))
    return out
