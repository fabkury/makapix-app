"""Request 18, animation 2: the onion-skin walk. Six frames of a walk are drawn one after another
over the ghost of the frame before; the film strip fills up; then the walk plays."""
import math

from common import BG, DIM, INK, LINE, PANEL, SKY, TEXT, background, caption, checker, title
from kit import Px, mix

MS = 100
G = 24                  # the sprite's grid
Z = 3                   # shown at 3x
CX, CY = 28, 19         # the canvas corner
STEPS = 6               # frames of one drawing
WALK = 6
PLAY = 24
N = WALK * STEPS + PLAY + 2


def pose(i):
    """Frame i of the walk as a {(x, y): color} map on the 24 x 24 grid."""
    p = {}
    a = 2 * math.pi * i / WALK
    bob = round(abs(math.sin(a)) * 1.4)

    def line(x0, y0, x1, y1, c):
        n = max(abs(round(x1) - round(x0)), abs(round(y1) - round(y0)), 1)
        for k in range(n + 1):
            x, y = round(x0 + (x1 - x0) * k / n), round(y0 + (y1 - y0) * k / n)
            p[(x, y)] = c
            p[(x + 1, y)] = c

    hip = 15 - bob
    for s, c in ((math.pi, "#2F6FB8"), (0.0, "#4FA8E8")):       # far leg, near leg
        fx = 11 + 4.5 * math.sin(a + s)
        fy = 22 - max(0.0, 2.2 * math.cos(a + s))
        kx = 11 + 2.5 * math.sin(a + s) + 1.2
        line(11, hip, kx, (hip + fy) / 2, c)
        line(kx, (hip + fy) / 2, fx, fy, c)
        p[(round(fx) + 2, round(fy))] = "#2A1B3D"
        p[(round(fx) + 1, round(fy))] = "#2A1B3D"
        p[(round(fx), round(fy))] = "#2A1B3D"
    for y in range(8 - bob, 16 - bob):                          # body
        for x in range(8, 16):
            p[(x, y)] = "#E0457B" if y > 9 - bob else "#FF7FA8"
    for s, c in ((0.0, "#C23A68"), (math.pi, "#FFB3C8")):       # arms swing against the legs
        hx = 12 + 4.0 * math.sin(a + s)
        line(11, 9 - bob, hx, 14 - bob, c)
    for y in range(1 - bob, 8 - bob):                           # head
        for x in range(8, 16):
            if (x in (8, 15)) and (y in (1 - bob, 7 - bob)):
                continue
            p[(x, y)] = "#FFD9A8"
    for x in range(8, 16):
        p[(x, 1 - bob)] = "#6B3FA0"
        p[(x, 2 - bob)] = "#6B3FA0"
    p[(8, 3 - bob)] = "#6B3FA0"
    p[(13, 4 - bob)] = INK
    p[(13, 5 - bob)] = INK
    p[(15, 6 - bob)] = "#E0457B"
    return {q: c for q, c in p.items() if 0 <= q[0] < G and 0 <= q[1] < G}


def big(p, pix, order=None, upto=None, fade=None):
    """Paint a grid map on the canvas at Z x; `upto` keeps the first pixels of the drawing order."""
    keys = sorted(pix, key=lambda q: (q[1], q[0])) if order is None else order
    for x, y in keys[:upto]:
        c = pix[(x, y)]
        if fade is not None:
            c = mix(c, "#DCDCE3", fade)
        p.rect(CX + x * Z, CY + y * Z, CX + x * Z + Z - 1, CY + y * Z + Z - 1, c)
    return p


def strip(filled, active, poses, playing):
    p, hi = Px(), Px()
    p.rrect(12, 94, 115, 110, PANEL)
    for i in range(WALK):
        x = 31 + i * 14
        p.rect(x, 96, x + 11, 107, "#DCDCE3" if i < filled else "#1F1F27")
        if i < filled:
            for (gx, gy), c in poses[i].items():
                p.put(x + gx // 2, 96 + gy // 2, c)
        if i == active:
            hi.border(x - 1, 95, x + 12, 108, SKY)
    if playing:                                                  # pause bars
        p.rect(17, 98, 19, 106, TEXT).rect(22, 98, 24, 106, TEXT)
    else:                                                        # play triangle
        for j in range(9):
            p.rect(17, 98 + j, 17 + min(j, 8 - j) * 2, 98 + j, DIM)
    return p, hi


def frames():
    poses = [pose(i) for i in range(WALK)]
    out = []
    for f in range(N):
        canvas = checker(Px().border(CX - 1, CY - 1, CX + G * Z, CY + G * Z, LINE), CX, CY, CX + G * Z - 1, CY + G * Z - 1, 6)
        ghost, art = Px(), Px()
        if f < WALK * STEPS:
            i, s = divmod(f, STEPS)
            if i:
                big(ghost, poses[i - 1], fade=0.62)
            if i > 1:
                big(ghost, {q: c for q, c in poses[i - 2].items() if q not in poses[i - 1]}, fade=0.84)
            big(art, poses[i], upto=round(len(poses[i]) * min(1, (s + 1) / (STEPS - 2))))
            bar, hi = strip(i + (s >= STEPS - 2), i, poses, False)
            note = "%d/%d" % (i + 1, WALK)
        elif f < WALK * STEPS + PLAY:
            i = (f - WALK * STEPS) % WALK
            big(art, poses[i])
            bar, hi = strip(WALK, i, poses, True)
            note = ""
        else:
            bar, hi = strip(0, -1, poses, False)
            note = ""
        if note:
            bar.text("latin_pixoid_sans", note, 13, 50, DIM, align="center")
        out.append((MS, [
            ("Background", background()), ("Canvas", canvas), ("Onion skin", ghost), ("Drawing", art),
            ("Film strip", bar), ("Current frame", hi), ("Title", title()),
            ("Caption", caption("Animate frame by frame")),
        ]))
    return out
