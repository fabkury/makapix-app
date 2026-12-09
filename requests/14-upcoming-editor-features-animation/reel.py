"""Request 14, animation 1: the feature reel. One card per feature inside a border of lights."""
import json
import math
import os

from kit import FONT_DIR, Px, font, mix

MS = 125
NAVY, NAVY2, PANEL = "#171B36", "#1E2447", "#20264A"
GOLD, GOLD_D = "#FFC83D", "#B8741A"
PINK, PINK_D = "#E0457B", "#A42A5B"
PAPER, INK = "#F6EEDC", "#23233A"
CYAN, RED, BLUE, WHITE = "#4FD6E8", "#FF4D5E", "#2F6BFF", "#FFFFFF"

X0, Y0, X1, Y1 = 14, 30, 113, 91  # the stage
HEAD, NAME, SUB = "latin_pixellari", "latin_pixoid_bold", "vexed_everyday_slight"

POINTER = ["X.......", "XX......", "XoX.....", "XooX....", "XoooX...", "XooooX..", "XoooooX.", "XooXXXX.", "XoX.....", "XX......"]
PREV = ["X....X", "X...XX", "X..XXX", "X.XXXX", "X..XXX", "X...XX", "X....X"]
PLAY = ["X....", "XX...", "XXX..", "XXXX.", "XXX..", "XX...", "X...."]
PAUSE = ["XX.XX"] * 7


def pointer(x, y):
    return Px().art(round(x), round(y), POINTER, {"X": INK, "o": WHITE})


def lerp(a, b, t):
    t = max(0.0, min(1.0, t))
    return a + (b - a) * t


# ---- the parts every frame has ----------------------------------------------------------------

def backdrop(f):
    p = Px().rect(0, 0, 127, 127, NAVY)
    for y0, y1 in ((0, 7), (26, 29), (92, 95), (120, 127)):
        p.rect(0, y0, 127, y1, NAVY2)
    spots = [(9, 34, 0), (119, 47, 2), (8, 62, 5), (120, 75, 7), (9, 88, 3), (119, 101, 9), (8, 108, 6), (120, 27, 4)]
    for x, y, ph in spots:
        k = (f + ph) % 10
        if k < 2:
            p.put(x, y, WHITE)
        elif k < 4:
            p.put(x, y, WHITE)
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                p.put(x + dx, y + dy, CYAN)
        elif k < 5:
            p.put(x, y, CYAN)
    return p


def lights(f):
    """The border: a gold rim and a chain of bulbs, one in four lit, moving clockwise."""
    p = Px().border(1, 1, 126, 126, GOLD_D).border(2, 2, 125, 125, GOLD)
    for x, y in ((1, 1), (126, 1), (1, 126), (126, 126)):
        p.cut(x, y)
    path = [(x, 5) for x in range(5, 123, 3)] + [(122, y) for y in range(5, 123, 3)]
    path += [(x, 122) for x in range(122, 5, -3)] + [(5, y) for y in range(122, 5, -3)]
    for k, (x, y) in enumerate(path):
        p.put(x, y, "#FFF6C9" if (k - f) % 4 == 0 else "#8A5B1F")
    return p


def ribbon():
    p = Px().rect(6, 9, 121, 25, PINK)
    p.rect(6, 24, 121, 25, PINK_D).rect(6, 9, 121, 9, "#FF7FA8")
    for y in range(9, 26):  # swallowtail ends
        d = 3 - abs(17 - y) // 2
        if d > 0:
            p.rect(6, y, 6 + d - 1, y, NAVY)
            p.rect(121 - d + 1, y, 121, y, NAVY)
    return p


def heading():
    return Px().text(HEAD, "COMING IN 1.28", 64, 12, WHITE, "center", shadow=(1, 1, PINK_D))


def stage(color):
    return Px().rect(X0 - 2, Y0 - 2, X1 + 2, Y1 + 2, "#0B0E20").rect(X0 - 1, Y0 - 1, X1 + 1, Y1 + 1, "#3A4274").rect(X0, Y0, X1, Y1, color)


def caption(title, sub):
    return Px().text(NAME, title, 64, 96, WHITE, "center", shadow=(1, 1, "#0B0E20")).text(SUB, sub, 64, 108, CYAN, "center")


def dots(i):
    p = Px()
    for k in range(6):
        x = 43 + k * 8
        p.rect(x, 116, x + 2, 118, GOLD if k == i else "#3A4274")
    return p


def sieve(layer):
    for (x, y) in list(layer):
        if (x + y) % 2:
            del layer[(x, y)]
    layer.stamps = [(c, {q for q in pts if (q[0] + q[1]) % 2 == 0}) for c, pts in layer.stamps]
    layer.stamps = [(c, pts) for c, pts in layer.stamps if pts]
    return layer


# ---- the cards: each returns (stage color, [(layer name, Px), ...]) for frame f of n -----------

def card_intro(f, n):
    art = Px()
    art.text("vexed_disco_party", "1.28", 64, 49, mix(GOLD, WHITE, 0.5 + 0.5 * math.sin(f * math.pi / 3)), "center", shadow=(2, 2, PINK))
    stars = Px()
    for x, y, ph in ((24, 38, 0), (101, 42, 3), (30, 80, 5), (96, 82, 2), (62, 36, 4), (19, 60, 1), (107, 63, 6)):
        k = (f + ph) % 6
        c = WHITE if k < 2 else CYAN
        if k < 4:
            stars.put(x, y, c)
        if k < 2:
            for d in (1, 2):
                for dx, dy in ((d, 0), (-d, 0), (0, d), (0, -d)):
                    stars.put(x + dx, y + dy, c if d == 1 else GOLD)
    return PANEL, [("Sparkles", stars), ("1.28", art)]


def card_controls(f, n):
    hop = [0, 12, 19, 22, 19, 12]
    lit, playing = None, False
    if f < 3:
        a, tip = 0, (lerp(100, 81, f / 2), lerp(58, 84, f / 2))
    elif f < 11:
        a = (f - 3) // 3 + 1
        lit = "next" if (f - 3) % 3 == 0 else None
        tip = (81, 84)
    elif f < 13:
        a, tip = 3, (lerp(81, 65, (f - 10) / 2), 84)
    else:
        a, tip, playing = (3 + f - 13) % 6, (65, 84), True
        lit = "play" if f == 13 else None
    scene = Px().rect(X0, 71, X1, 71, "#D9CDB4")
    w = 7 - hop[a] // 5
    scene.rect(64 - w, 72, 64 + w, 73, "#D9CDB4")
    ball = Px().disc(64, 64.5 - hop[a], 6.4, RED)
    ball.put(62, 61 - hop[a], "#FFB3BC").put(61, 62 - hop[a], "#FFB3BC")
    pill = Px().rrect(40, 76, 87, 88, INK, 2)
    for name, cx, rows, flip in (("prev", 48, PREV, False), ("play", 64, PAUSE if playing else PLAY, False), ("next", 80, PREV, True)):
        on = lit == name
        if on:
            pill.rrect(cx - 7, 77, cx + 7, 87, GOLD, 1)
        pill.art(cx - len(rows[0]) // 2, 79, rows, {"X": INK if on else WHITE}, flip)
    return PAPER, [("Ground", scene), ("Ball", ball), ("Frame pill", pill), ("Pointer", pointer(*tip))]


def card_four_seconds(f, n):
    frac = min(1.0, (f + 1) / 16)
    cx, cy = 39, 56
    watch = Px().rect(37, 31, 41, 35, "#C9D1E8").disc(cx, cy, 21, "#C9D1E8").disc(cx, cy, 19, PAPER)
    for q in range(4):  # the four second marks
        ang = q * math.pi / 2
        watch.line(cx + 15 * math.sin(ang), cy - 15 * math.cos(ang), cx + 18 * math.sin(ang), cy - 18 * math.cos(ang), INK)
    pie = Px()
    for y in range(cy - 14, cy + 15):
        for x in range(cx - 14, cx + 15):
            if math.hypot(x - cx, y - cy) <= 13.5:
                ang = math.atan2(x - cx, -(y - cy)) % (2 * math.pi)
                if ang <= frac * 2 * math.pi and (frac >= 1 or ang < 2 * math.pi - 1e-9):
                    pie.put(x, y, "#FF9A4D")
    hand = Px()
    ang = frac * 2 * math.pi
    hand.line(cx, cy, cx + 15 * math.sin(ang), cy - 15 * math.cos(ang), INK, 2).disc(cx, cy, 1.6, INK)
    secs = max(1, math.ceil(frac * 4 - 1e-9))
    done = f >= 16
    words = Px().text("vexed_party_pack", f"{secs}s", 90, 36, GOLD if not done or f % 2 == 0 else WHITE, "center", shadow=(1, 1, "#0B0E20"))
    words.text(NAME, f"{round(frac * 40) * 100} ms", 90, 63, CYAN, "center")
    strip = Px().rect(X0, 78, X1, Y1, "#0B0E20")
    for x in range(X0 + 2, X1, 6):
        strip.rect(x, 79, x + 1, 80, "#59618F").rect(x, 89, x + 1, 90, "#59618F")
    for k in range(5):
        x = X0 + 4 + k * 19
        strip.rect(x, 82, x + 15, 87, GOLD if k == 2 else "#3A4274")
    return PANEL, [("Film strip", strip), ("Stopwatch", watch), ("Elapsed", pie), ("Hand", hand), ("Seconds", words)]


NEW_FONTS = ["latin_tiny5", "latin_startscreen_8", "latin_pixoid_sans", "latin_pixoid_mono", "latin_pixoid_bold",
             "latin_minipixel", "latin_terminal_12", "latin_cozette", "latin_kirsch", "latin_monogram",
             "latin_monogram_italic", "latin_pixellari", "latin_terminal_16", "latin_terminal_22"]


def font_names():
    cat = json.load(open(os.path.join(FONT_DIR, "fonts.json"), encoding="utf-8"))["fonts"]
    return {e["files"][0][:-4]: e["name"] for e in cat}


def card_fonts(f, n):
    k = min(len(NEW_FONTS) - 1, f // 2)
    name = NEW_FONTS[k]
    fo = font(name)
    lines = ["Makapix", "Пиксель"]  # "Pixel" in Russian
    lines = [s for s in lines if all(ord(ch) in fo.glyphs for ch in s)]
    hs = [fo.ink(s)[3] - fo.ink(s)[1] + 1 for s in lines]
    total = sum(hs) + 4 * (len(lines) - 1)
    y = 32 + (47 - total) // 2
    words = Px()
    for s, h, c in zip(lines, hs, (INK, BLUE)):
        words.text(name, s, 64, y, c, "center")
        y += h + 4
    label = Px().rect(X0, 82, X1, Y1, "#E6DAC0")
    label.text(SUB, font_names()[name], X0 + 4, 85, "#6B5E45")
    label.text(SUB, f"{k + 1}/14", X1 - 3, 85, "#6B5E45", "right")
    return PAPER, [("Font name", label), ("Sample", words)]


MUSHROOM = [
    "................", ".....RRRRRR.....", "...RRRWWRRRRR...", "..RRRRWWRRRWWR..", ".RRWRRRRRRRWWRR.", ".RWWWRRRRRRRRRR.",
    ".RWWWRRRWWRRRRR.", ".RRWRRRRWWRRRRR.", "..RRRRRRRRRRRR..", "...CCCCCCCCCC...", "....CCKCCKCC....", "....CCKCCKCC....",
    "....CCCCCCCC....", "....CCCCCCCC....", ".....CCCCCC.....", "................",
]


def card_grid(f, n):
    level = [0, 2, 4, 8, 16][min(4, f // 4)]
    gx, gy = 22, 37
    art = Px().rect(gx, gy, gx + 47, gy + 47, "#BFE6FF")
    colors = {"R": RED, "W": WHITE, "C": "#FFE9C2", "K": INK}
    for j, row in enumerate(MUSHROOM):
        for i, ch in enumerate(row):
            if ch in colors:
                art.rect(gx + i * 3, gy + j * 3, gx + i * 3 + 2, gy + j * 3 + 2, colors[ch])
    grid = Px()
    for lv, c in ((16, "#9CC4FF"), (8, "#6FA5FF"), (4, "#3F82FF"), (2, "#0B4FE0")):
        if lv <= level:
            step = 48 // lv
            for k in range(1, lv):
                grid.rect(gx + k * step, gy, gx + k * step, gy + 47, c).rect(gx, gy + k * step, gx + 47, gy + k * step, c)
    chips = Px()
    words = Px()
    for k, (lv, text) in enumerate(((0, "Off"), (2, "2"), (4, "4"), (8, "8"), (16, "16"))):
        y = 34 + k * 11
        on = lv == level
        chips.rrect(82, y, 106, y + 8, CYAN if on else "#2C3566", 1)
        words.text(SUB, text, 94, y + 2, INK if on else "#AEB7E0", "center")
    return PANEL, [("Artwork", art), ("Divisions", grid), ("Chips", chips), ("Chip words", words)]


PENCIL = ["......PP", ".....PPP", "....OOP.", "...OOO..", "..OOO...", ".WOO....", "KW......"]


def card_strokes(f, n):
    pts = [(24 + 2 * i, 58 - 0.2 * i + 4 * math.sin(i * 0.55) + 2 * math.sin(i * 1.3)) for i in range(41)]
    straight = f >= 9
    ka = 40 if straight else round((f + 1) * 40 / 9)
    kb = min(40, round((f - 9) * 40 / 9)) if straight else 0
    free = Px()
    for i in range(ka):
        free.line(pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], INK, 2)
    hand, held = Px(), Px()
    for i in range(0, kb + 1, 2):
        hand.put(pts[i][0], pts[i][1] + 22, "#B9AC8F")
    if kb:
        held.line(24, 80, 24 + 2 * kb, 80 - 0.2 * kb, BLUE, 2)
    pill = Px().rrect(17, 33, 34, 44, GOLD if straight else INK, 2)
    c = INK if straight else WHITE
    if straight:
        pill.line(21, 41, 30, 36, c)
    else:
        for i in range(10):
            pill.put(21 + i, 38.5 + 2 * math.sin(i * 1.1), c)
    tip = (pts[kb][0], pts[kb][1] + 22) if straight else pts[ka]
    pencil = Px().art(round(tip[0]), round(tip[1]) - 6, PENCIL, {"P": "#FF8FA3", "O": "#FFB03A", "W": "#F3D9A4", "K": INK})
    return PAPER, [("Free stroke", free), ("Hand path", hand), ("Held stroke", held), ("Constrain pill", pill), ("Pencil", pencil)]


def card_preview(f, n):
    hop = [0, 2, 4, 5, 6, 6, 5, 4, 2, 1]
    opened = 0 if f < 3 else 1 if f < 4 else 2
    p = (f - 4) % 10 if opened == 2 else 0
    bar = Px().rrect(16, 32, 111, (39, 49, 61)[opened], "#2C3566", 1)
    view = Px()
    if opened < 2:
        for d in range(3):  # a chevron
            bar.put(62 + d, 35 + d, WHITE).put(66 - d, 35 + d, WHITE)
    else:
        view.rect(22, 34, 47, 59, PAPER).rect(22, 56, 47, 56, "#D9CDB4")
        view.disc(35, 51.5 - 2.5 * hop[p], 3.6, RED)
        bar.art(60, 43, PREV, {"X": WHITE}).art(92, 43, PREV, {"X": WHITE}, True).art(77, 43, PAUSE, {"X": GOLD})
    tiles, marker = Px(), Px()
    for k in range(10):
        x, y = 18 + (k % 5) * 19, 65 + (k // 5) * 14
        tiles.rect(x, y, x + 15, y + 11, PAPER).rect(x, y + 10, x + 15, y + 10, "#D9CDB4")
        tiles.disc(x + 7.5, y + 8 - hop[k], 1.6, RED)
        if opened == 2 and k == p:
            marker.border(x - 1, y - 1, x + 16, y + 12, "#3B9BFF")
    return "#181C36", [("Frame tiles", tiles), ("Playing frame", marker), ("Preview bar", bar), ("Preview", view)]


CARDS = [
    (12, card_intro, "Makapix Editor", "six new things to try", None),
    (20, card_controls, "Frame controls", "step and play under any tool", 0),
    (20, card_four_seconds, "4-second frames", "hold a frame longer", 1),
    (28, card_fonts, "14 new fonts", "Latin and Cyrillic", 2),
    (20, card_grid, "Grid divisions", "2, 4, 8 or 16 parts", 3),
    (20, card_strokes, "Straight strokes", "Constrain holds any brush", 4),
    (20, card_preview, "Frames preview", "play on the Frames page", 5),
]


def frames():
    out, g = [], 0
    for n, fn, title, sub, dot in CARDS:
        for f in range(n):
            color, layers = fn(f, n)
            if f == 0 or f == n - 1:  # the cut between cards: a one-frame checker
                layers = [(name, sieve(l)) for name, l in layers]
            stack = [("Backdrop", backdrop(g)), ("Lights", lights(g)), ("Ribbon", ribbon()), ("Heading", heading()), ("Stage", stage(color))]
            stack += layers
            stack += [("Caption", caption(title, sub)), ("Progress", dots(dot))]
            out.append((MS, stack))
            g += 1
    return out
