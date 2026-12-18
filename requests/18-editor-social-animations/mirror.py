"""Request 18, animation 3: the mirror mandala. A pen draws in one wedge and symmetry repeats
every stroke eight times around the center; the finished mandala then folds back to nothing."""
import math

from common import BG, TEXT, background, caption, ease, title
from kit import Px, mix

MS = 100
C = 63.5                    # the center, both ways
CY = 66.5
R = 44
PER = 9                     # frames a stroke takes
HOLD, FOLD = 12, 10
STROKES = [                 # color, thickness radius, t -> (r, angle within the wedge 0..pi/4)
    ("#FF7FA8", 0.9, lambda t: (5 + 27 * t, math.pi / 4 * 0.95 * math.sin(math.pi * t))),
    ("#FFB36B", 0.9, lambda t: (36, math.pi / 4 * t)),
    ("#FFE08A", 0.8, lambda t: (36 + 8 * math.sin(math.pi * t), math.pi / 4 * t)),
    ("#6FE08A", 0.8, lambda t: (21 + 3.2 * math.cos(2 * math.pi * t), math.pi / 8 + 3.2 * math.sin(2 * math.pi * t) / 21)),
    ("#4FD6E8", 0.9, lambda t: (12 + 6 * t, math.pi / 4)),
    ("#9B6BFF", 1.4, lambda t: (3.2 * t, 0.0)),
]
N = len(STROKES) * PER + HOLD + FOLD


def copies(r, a):
    for k in range(4):
        for s in (1, -1):
            b = s * a + k * math.pi / 2
            yield C + r * math.cos(b), CY + r * math.sin(b)


def stroke(spec, upto, rmax=1e9):
    color, rad, fn = spec
    p, tip = Px(), None
    steps = 90
    for n in range(round(steps * upto) + 1):
        r, a = fn(n / steps)
        if r > rmax:
            continue
        for x, y in copies(r, a):
            p.disc(x, y, rad, color)
        tip = (C + r * math.cos(a), CY + r * math.sin(a))
    return p, tip


def frames():
    out = []
    axes = Px()
    for k in range(4):
        b = k * math.pi / 4
        for d in range(-R, R + 1):
            if d % 4 < 2:
                axes.put(round(C + d * math.cos(b)), round(CY + d * math.sin(b)), "#3B3357")
    for f in range(N):
        board = Px().disc(C, CY, R + 3, "#0F0F16").ring(C, CY, R + 3, "#3A3A46", 0.6)
        stack = [("Background", background()), ("Canvas", board), ("Symmetry axes", axes)]
        pen = Px()
        drawing = f < len(STROKES) * PER
        rmax = 1e9 if f < N - FOLD else (R + 2) * (1 - ease((f - (N - FOLD) + 1) / FOLD))
        for i, spec in enumerate(STROKES):
            if drawing and f < i * PER:
                continue
            upto = min(1.0, (f - i * PER + 1) / (PER - 2)) if drawing else 1.0
            layer, tip = stroke(spec, upto, rmax)
            stack.append(("Stroke %d" % (i + 1), layer))
            if drawing and i == f // PER and tip and upto < 1:
                pen.disc(tip[0], tip[1], 1.6, "#FFFFFF").ring(tip[0], tip[1], 3.4, "#FFFFFF", 0.5)
        if not drawing and f < N - FOLD:                         # a glint runs round the finished ring
            b = 2 * math.pi * (f - len(STROKES) * PER) / HOLD
            pen.disc(C + 36 * math.cos(b), CY + 36 * math.sin(b), 1.5, "#FFFFFF")
            pen.disc(C - 36 * math.cos(b), CY - 36 * math.sin(b), 1.5, "#FFFFFF")
        stack += [("Pen", pen), ("Title", title()), ("Caption", caption("Mirror every stroke"))]
        out.append((MS, stack))
    return out
