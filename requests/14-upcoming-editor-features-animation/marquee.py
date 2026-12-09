"""Request 14, animation 2: the cinema marquee. A theater front at night; the feature names
roll through the letter board while the bulbs chase around it."""
import math

from kit import Px, mix

MS = 150
PER = 14  # frames a feature
FEATURES = [
    ("Frame controls", "step and play, any tool"),
    ("4-second frames", "hold a frame longer"),
    ("14 new fonts", "Latin and Cyrillic"),
    ("Grid divisions", "2, 4, 8 or 16 parts"),
    ("Straight strokes", "Constrain holds any brush"),
    ("Frames preview", "play on the Frames page"),
]
N = PER * len(FEATURES)  # 84: every period below divides it

BRICK, MORTAR, BRICK_L = "#6E2B3C", "#55202E", "#84364A"
GOLD, WARM, CREAM = "#FFC83D", "#FFD98A", "#FFF3C4"
INK, PINK, CYAN = "#1B1226", "#FF5FA2", "#5FE3F2"
BOARD = (12, 54, 115, 78)

CAT_A = ["X........X.X", "X........XXX", ".X..XXXXXXoX", ".XXXXXXXXXXX", "..XXXXXXXXX.", "..X.X...X.X."]
CAT_B = ["X........X.X", "X........XXX", ".X..XXXXXXoX", ".XXXXXXXXXXX", "..XXXXXXXXX.", "...XX...XX.."]
HEART = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."]
STAR = ["...X...", "...X...", "XXXXXXX", ".XXXXX.", ".XX.XX.", "XX...XX"]


def sky():
    p = Px()
    for y0, y1, c in ((0, 13, "#090B20"), (14, 29, "#0E1132"), (30, 47, "#161845"), (48, 127, "#211B55")):
        p.rect(0, y0, 127, y1, c)
    return p


def searchlights(f):
    p = Px()
    for ox, base, ph in ((22, -0.45, 0.0), (106, 0.45, math.pi)):
        ang = base + 0.38 * math.sin(2 * math.pi * f / 42 + ph)
        for y in range(0, 50):
            for x in range(0, 128):
                dx, dy = x - ox, 60 - y
                if abs(math.atan2(dx, dy) - ang) < 0.085:
                    p.put(x, y, "#2B3274")
    return p


def stars(f):
    p = Px()
    spots = [(5, 4, 0, 6), (17, 12, 2, 12), (25, 3, 5, 6), (9, 24, 7, 12), (104, 5, 1, 6), (117, 14, 4, 12), (123, 3, 3, 6),
             (112, 27, 9, 12), (3, 38, 6, 12), (124, 40, 10, 12), (20, 31, 4, 6), (108, 36, 0, 6)]
    for x, y, ph, per in spots:
        k = (f + ph) % per
        p.put(x, y, "#FFFFFF" if k < per // 2 else "#8088C8")
        if k == 0:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                p.put(x + dx, y + dy, "#8088C8")
    return p


def skyline():
    p = Px()
    for x0, x1, top in ((0, 8, 62), (9, 13, 74), (114, 119, 70), (120, 127, 58)):
        p.rect(x0, top, x1, 117, "#0C0E28")
    for x, y in ((2, 66), (5, 72), (2, 80), (6, 90), (122, 63), (125, 70), (122, 79), (125, 92), (116, 76)):
        p.rect(x, y, x + 1, y + 1, "#C79A3A")
    return p


def theater():
    p = Px().rect(10, 36, 117, 117, BRICK).rect(28, 2, 99, 36, BRICK)
    p.rect(26, 0, 101, 2, BRICK_L).rect(8, 34, 119, 36, BRICK_L)  # the two cornices
    for y in range(6, 118, 4):
        x0, x1 = (28, 99) if y < 36 else (10, 117)
        if y in (36,):
            continue
        p.rect(x0, y, x1, y, MORTAR)
    return p


def neon(f):
    glow = (f % 6) < 3
    tube = "#FF8FC0" if glow else PINK
    p = Px().rect(31, 4, 96, 45, "#120E26")
    p.border(32, 5, 95, 44, tube)
    for x, y in ((32, 5), (95, 5), (32, 44), (95, 44)):
        p.cut(x, y).put(x, y, "#120E26")
    return p


def neon_words(f):
    dim = f % 42 in (20, 22)  # the tube stutters twice a loop
    p = Px().text("latin_pixoid_bold", "COMING IN", 64, 8, "#2F8FA0" if dim else CYAN, "center")
    p.text("vexed_retro_future", "1.28", 64, 18, "#9C7A20" if dim else GOLD, "center", shadow=(1, 1, "#B0306A"))
    return p


def marquee_box():
    p = Px().rect(6, 47, 121, 85, "#3A1220").rect(6, 47, 121, 47, "#5A2233").rect(6, 85, 121, 85, "#22090F")
    p.rect(10, 52, 117, 80, "#1A0810")
    p.rect(BOARD[0], BOARD[1], BOARD[2], BOARD[3], CREAM)
    for y in (65, 66):
        p.rect(BOARD[0], y, BOARD[2], y, "#E6D7A0")
    p.rect(8, 86, 119, 88, "#22090F")  # the soffit
    return p


def bulbs(f):
    p = Px()
    path = [(x, 49) for x in range(8, 120, 4)] + [(119, y) for y in range(53, 82, 4)]
    path += [(x, 83) for x in range(116, 7, -4)] + [(8, y) for y in range(81, 52, -4)]
    for k, (x, y) in enumerate(path):
        on = (k - f) % 3 == 0
        p.rect(x, y, x + 1, y + 1, "#FFF6C9" if on else "#A8641E")
    for k, x in enumerate(range(12, 118, 8)):
        p.put(x, 87, "#FFF6C9" if (k + f // 2) % 2 == 0 else "#A8641E")
    return p


def feature(f):
    k, t = divmod(f, PER)
    dy = {0: 17, 1: 7, PER - 2: -7, PER - 1: -17}.get(t, 0)
    title, sub = FEATURES[k]
    p = Px().text("latin_pixoid_bold", title, 64, 56 + dy, INK, "center", clip=BOARD)
    p.text("vexed_everyday_slight", sub, 64, 70 + dy, "#9A2748", "center", clip=BOARD)
    return p


def entrance(f):
    p = Px()
    for x0, art, bg, fg in ((16, HEART, "#C2356E", "#FFFFFF"), (91, STAR, "#2A56B8", GOLD)):
        p.rect(x0, 92, x0 + 20, 114, GOLD).rect(x0 + 2, 94, x0 + 18, 112, bg)
        for j, row in enumerate(art):
            for i, ch in enumerate(row):
                if ch == "X":
                    p.rect(x0 + 4 + i * 2, 97 + j * 2, x0 + 5 + i * 2, 98 + j * 2, fg)
    p.rect(42, 91, 85, 117, GOLD).rect(44, 93, 83, 117, "#2A0C14")
    for x0 in (45, 55, 65, 75):
        p.rect(x0, 94, x0 + 7, 117, "#4A1A22").rect(x0 + 1, 96, x0 + 6, 109, WARM).rect(x0 + 1, 96, x0 + 6, 98, "#FFEBB8")
    for x in (53, 55, 73, 75):
        p.rect(x - (1 if x in (53, 73) else -1) * 0, 104, x, 107, GOLD)
    return p


def street():
    p = Px().rect(0, 118, 127, 127, "#34385A").rect(0, 118, 127, 118, "#5A6090").rect(0, 125, 127, 125, "#23264A")
    for y in range(119, 128):  # the carpet, wider toward the viewer
        d = (y - 118) // 2
        p.rect(46 - d, y, 81 + d, y, "#B3203A" if y % 3 else "#C93550")
    for x in (14, 30, 100, 116):
        p.rect(x, 119, x, 124, "#2A2E50")
    return p


def cat(f):
    x = -14 + round(f * 156 / (N - 1))
    return Px().art(x, 117, CAT_A if f % 2 == 0 else CAT_B, {"X": "#F4F4FA", "o": "#17142B"})


def frames():
    out = []
    for f in range(N):
        out.append((MS, [
            ("Sky", sky()), ("Searchlights", searchlights(f)), ("Stars", stars(f)), ("Skyline", skyline()),
            ("Theater", theater()), ("Neon sign", neon(f)), ("Neon words", neon_words(f)),
            ("Marquee", marquee_box()), ("Bulbs", bulbs(f)), ("Feature", feature(f)),
            ("Entrance", entrance(f)), ("Street", street()), ("Cat", cat(f)),
        ]))
    return out
