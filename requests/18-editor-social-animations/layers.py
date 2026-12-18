"""Request 18, animation 1: layers pulled apart. A small scene tips over into a stack of five
sheets, one per layer, each named; then the sheets fall back into one picture."""
import math

from common import DIM, TEXT, background, caption, ease, title
from kit import Px, mix

MS = 100
S = 64                      # the scene is S x S
HOLD, APART, SHOW, BACK = 8, 14, 22, 14
N = HOLD + APART + SHOW + BACK
NAMES = ["Sky", "Sun", "Hills", "Trees", "Cat"]
EDGE = ["#6C7BD8", "#FFD23F", "#B58BE8", "#6FE08A", "#FF9A6B"]


def scene():
    """The five layers as {(x, y): color} maps in scene coordinates."""
    sky, sun, hills, trees, cat = {}, {}, {}, {}, {}
    bands = ["#2B2F77", "#4A3C93", "#7B4BA6", "#B95C9E", "#E8798B", "#FFA27A", "#FFC98A"]
    for y in range(S):
        for x in range(S):
            sky[(x, y)] = bands[min(6, y * 7 // 46)]
    for x, y in ((6, 5), (17, 11), (30, 4), (52, 8), (58, 17), (9, 20), (40, 13)):
        sky[(x, y)] = "#FFF4C9"
    for y in range(S):
        for x in range(S):
            d = math.hypot(x - 43.5, y - 27.5)
            if d <= 9.5:
                sun[(x, y)] = "#FFF2A8" if d <= 6.5 else "#FFD23F"
    for x in range(S):
        top = 40 - 9 * math.sin(x / 9 + 0.6) - 5 * math.sin(x / 4.3 + 2)
        for y in range(max(0, round(top)), S):
            hills[(x, y)] = "#5A3E8C" if y - top < 3 else "#47307A"
    for x in range(S):
        top = 52 - 2.5 * math.sin(x / 7 + 1)
        for y in range(round(top), S):
            trees[(x, y)] = "#3FA35A" if y - top < 2 else "#2E7D4A"
    for cx, h in ((7, 17), (16, 12), (54, 19), (60, 11)):
        base = round(52 - 2.5 * math.sin(cx / 7 + 1)) + 1
        for j in range(h):
            half = 1 + (j % 5) + j // 5
            half = min(half, 5)
            for i in range(-half, half + 1):
                if 0 <= cx + i < S:
                    trees[(cx + i, base - h + j)] = "#1F5E3D" if i < 0 else "#2A7A4C"
        for j in range(3):
            trees[(cx, base + j)] = "#5B3A2A"
    art = [
        "..K.....K...",
        ".KOK...KOK..",
        ".KOOKKKOOK..",
        ".KOOOOOOOK..",
        ".KOWKOKWOK..",
        ".KOOOPOOOK..",
        "..KOOOOOK...",
        ".KOOOOOOOK.K",
        ".KOOWWWOOKKO",
        ".KOOWWWOOKOK",
        ".KOOWWWOOKK.",
        "..KKKKKKK...",
    ]
    colors = {"K": "#2A1B3D", "O": "#FF9A4A", "W": "#FFF1DC", "P": "#FF7FA8"}
    for j, row in enumerate(art):
        for i, ch in enumerate(row):
            if ch in colors:
                cat[(27 + i, 44 + j)] = colors[ch]
    return [sky, sun, hills, trees, cat]


def sheet(pix, k, i, edge):
    """Layer i at openness k (0 = flat in the picture, 1 = a tilted sheet in the stack)."""
    p = Px()
    sy = 1 - k * (1 - 22 / 64)           # the sheet's height shrinks to 22
    shear = 0.28 * k                      # and its top slides right
    h = S * sy
    x0 = 32 + (6 - 32) * k
    y0 = 26 + ((86 - 15 * i) - 26) * k
    for yy in range(math.floor(y0), math.ceil(y0 + h) + 1):
        v = (yy - y0) / sy
        if not 0 <= v < S:
            continue
        off = x0 + shear * (y0 + h - yy)
        for xx in range(math.floor(off), math.ceil(off + S) + 1):
            u = xx - off
            if not 0 <= u < S:
                continue
            c = pix.get((int(u), int(v)))
            rim = k > 0.15 and (u < 1 or u >= S - 1 or v < 1 / sy or v >= S - 1 / sy)
            if rim:
                p.put(xx, yy, mix(c or "#17171C", edge, 0.35 + 0.65 * k))
            elif c:
                p.put(xx, yy, c)
    return p


def frames():
    parts = scene()
    out = []
    for f in range(N):
        if f < HOLD:
            k, shown = 0.0, 0
        elif f < HOLD + APART:
            k, shown = ease((f - HOLD + 1) / APART), 0
        elif f < HOLD + APART + SHOW:
            k, shown = 1.0, min(5, (f - HOLD - APART) // 2 + 1)
        else:
            k, shown = 1 - ease((f - HOLD - APART - SHOW + 1) / BACK), 0
        stack = [("Background", background())]
        if k == 0:
            stack.append(("Frame", Px().border(30, 24, 97, 91, "#3A3A46").border(31, 25, 96, 90, "#0C0C10")))
        for i, name in enumerate(NAMES):
            stack.append((name, sheet(parts[i], k, i, EDGE[i])))
        labels = Px()
        for i in range(shown):
            y = 86 - 15 * i + 8
            labels.rect(83, y + 3, 87, y + 3, EDGE[i])
            labels.text("latin_pixoid_sans", NAMES[i], 91, y, TEXT)
        stack.append(("Labels", labels))
        stack.append(("Title", title()))
        stack.append(("Caption", caption("Every drawing has layers")))
        out.append((MS, stack))
    return out
