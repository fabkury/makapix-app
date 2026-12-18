"""Request 18, animation 6: the dither sunset. A sky of two flat colors becomes a banded gradient,
then a dithered one; the sun sets into the sea, night falls, and the sky goes flat again."""
import math

from common import LINE, background, caption, ease, title
from kit import Px, mix

MS = 100
X0, Y0, W, H = 8, 21, 112, 88
SEA = 62                    # the horizon, in scene rows
FLAT, WIPE, SET, NIGHT = 8, 14, 34, 10
N = FLAT + WIPE * 2 + SET + NIGHT + WIPE
RAMP = ["#1B1B4B", "#472A6E", "#8A3672", "#D2504F", "#F58A3C", "#FFD166"]
DARK = ["#070714", "#0E0E2A", "#1B1B4B", "#2E2A66", "#472A6E", "#6A3672"]
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def sky_color(x, y, mode, night):
    """mode 0: two flat colors, 1: six bands, 2: six colors dithered into each other."""
    ramp = [mix(a, b, night) for a, b in zip(RAMP, DARK)]
    v = y / (SEA - 1) * 5                                     # 0 at the top, 5 at the horizon
    if mode == 0:
        return ramp[1] if y < SEA // 2 else ramp[4]
    if mode == 1:
        return ramp[min(5, int(v + 0.5))]
    lo = min(4, int(v))
    return ramp[lo + (1 if (v - lo) * 16 > BAYER[y % 4][x % 4] + 0.5 else 0)]


def sea_color(x, y, mode, night, sun_x, glow):
    d = (y - SEA) / (H - SEA)
    base = mix(mix("#2B3A8C", "#10143A", d), "#05050F", night * 0.8)
    lit = mix(mix("#F58A3C", "#8A3672", d), base, night)
    if mode == 0:
        return base
    k = glow * max(0.0, 1 - abs(x - sun_x) / (7 + 16 * d)) * (1 - 0.5 * d)
    if mode == 1:
        return lit if k > 0.5 else base
    wave = BAYER[(y * 2) % 4][(x + y * 3) % 4]
    return lit if k * 16 > wave + 0.5 else base


def frames():
    out = []
    stars = [(11, 6), (25, 15), (38, 4), (52, 21), (67, 9), (80, 17), (94, 5), (104, 13), (17, 30), (88, 31), (60, 34)]
    for f in range(N):
        a, b, edge, night, sun_y = 0, 0, None, 0.0, 30.0       # modes left and right of the wipe edge
        g = f - FLAT
        if g < 0:
            pass
        elif g < WIPE:
            a, b, edge = 1, 0, W * (g + 1) / WIPE
        elif g < WIPE * 2:
            a, b, edge = 2, 1, W * (g - WIPE + 1) / WIPE
        elif g < WIPE * 2 + SET + NIGHT:
            a = b = 2
            k = min(1.0, (g - WIPE * 2 + 1) / SET)
            sun_y = 30 + (SEA + 12 - 30) * ease(k)
            night = ease(max(0.0, k * 1.5 - 0.5))
        else:
            k = (g - WIPE * 2 - SET - NIGHT + 1) / WIPE
            a, b, edge = 0, 2, W * k
            sun_y, night = None, 1.0
        sky, sea, sun, star, line = Px(), Px(), Px(), Px(), Px()
        glow = 0 if sun_y is None else max(0.0, min(1.0, (SEA + 9 - sun_y) / 12))
        for x in range(W):
            mode = b if edge is None or x >= edge else a
            nn = 0.0 if (mode == 0 and a == 0 and edge is not None) else night
            for y in range(SEA):
                sky.put(X0 + x, Y0 + y, sky_color(x, y, mode, nn))
            for y in range(SEA, H):
                sea.put(X0 + x, Y0 + y, sea_color(x, y, mode, nn, 56, glow))
        if sun_y is not None or edge is not None:
            sy = 30.0 if sun_y is None else sun_y
            for y in range(SEA):
                for x in range(W):
                    if sun_y is None and x >= edge:
                        continue                                  # the sun rises behind the last wipe
                    d = math.hypot(x - 56 + 0.5, y - sy + 0.5)
                    if d <= 10:
                        sun.put(X0 + x, Y0 + y, "#FFF6C8" if d <= 6.5 else "#FFD166")
        if night > 0.55:
            for n, (x, y) in enumerate(stars):
                if (night - 0.55) * 30 > n and (edge is None or x >= edge):
                    star.put(X0 + x, Y0 + y, "#FFFFFF" if (f + n) % 5 else "#9AA0D8")
        if edge is not None and edge < W:
            line.rect(X0 + int(edge), Y0, X0 + int(edge), Y0 + H - 1, "#FFFFFF")
        word = "Two colors" if (a, b) == (0, 0) or a == 0 else "Gradient" if a == 1 else "Dither"
        tag = Px().text("latin_tiny5", word.upper(), X0 + 3, Y0 + 3, "#FFFFFF", shadow=(1, 1, "#0C0C10"))
        out.append((MS, [
            ("Background", background()),
            ("Frame", Px().border(X0 - 1, Y0 - 1, X0 + W, Y0 + H, LINE)),
            ("Sky", sky), ("Stars", star), ("Sun", sun), ("Sea", sea), ("Wipe", line), ("Step", tag),
            ("Title", title()), ("Caption", caption("Gradients and dither")),
        ]))
    return out
