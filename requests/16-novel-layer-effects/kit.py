"""Request 16, shared kit: small RGBA canvases, color ramps, and the before/after sheet writer.

These are throwaway mock-ups for a brainstorm. Nothing here is engine code: it uses floats and
numpy freely. A real Effect would be integer-exact (util::det_*), as docs/adr/0064 asks.
"""
import colorsys
import math
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "pictures")
PAPER = (30, 32, 46)
BAYER = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0


def rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) if isinstance(c, str) else tuple(int(i) for i in c)


def new(w=64, h=64, bg=None):
    a = np.zeros((h, w, 4), np.uint8)
    if bg:
        a[:] = (*rgb(bg), 255)
    return a


def put(a, x, y, c):
    x, y = int(x), int(y)
    if 0 <= x < a.shape[1] and 0 <= y < a.shape[0]:
        a[y, x] = (*rgb(c), 255)


def rect(a, x, y, w, h, c):
    a[max(y, 0):max(y + h, 0), max(x, 0):max(x + w, 0)] = (*rgb(c), 255)


def ell(a, cx, cy, rx, ry, c, half=None):
    """A filled ellipse; half='top' or 'bottom' keeps that half."""
    for y in range(a.shape[0]):
        for x in range(a.shape[1]):
            if half == "top" and y > cy or half == "bottom" and y < cy:
                continue
            if ((x - cx) / (rx + 0.35)) ** 2 + ((y - cy) / (ry + 0.35)) ** 2 <= 1:
                a[y, x] = (*rgb(c), 255)


def art(a, x, y, rows, key):
    for j, r in enumerate(rows):
        for i, ch in enumerate(r):
            if ch in key:
                put(a, x + i, y + j, key[ch])


def over(*layers):
    """Opaque-pixel stacking, bottom first."""
    out = layers[0].copy()
    for l in layers[1:]:
        m = l[..., 3] > 0
        out[m] = l[m]
    return out


def noise(x, y=0, s=0):
    n = (int(x) * 374761393 + int(y) * 668265263 + int(s) * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def step(c, k):
    """`k` steps along a hue-shifting ramp: lighter goes warm, darker goes cool."""
    c = rgb(c)
    if k == 0:
        return c
    h, s, v = colorsys.rgb_to_hsv(*[i / 255 for i in c])
    goal = 1 / 6 if k > 0 else 0.68
    d = (goal - h + 0.5) % 1 - 0.5
    n = abs(k)
    if s > 0.04:
        h = (h + max(-0.028, min(0.028, d)) * n) % 1
    if k > 0:
        v, s = v + (1 - v) * (1 - 0.62 ** n), s * 0.80 ** n
    else:
        v, s = v * 0.74 ** n, min(1, s * 1.10 ** n + 0.03 * n)
    return tuple(round(i * 255) for i in colorsys.hsv_to_rgb(h, s, v))


def mix(a, b, k):
    return tuple(round(p + (q - p) * k) for p, q in zip(rgb(a), rgb(b)))


def islands(mask, diag=True):
    """Label the connected islands of a mask: (labels, count); 0 is empty."""
    lab, n = np.zeros(mask.shape, int), 0
    near = [(i, j) for i in (-1, 0, 1) for j in (-1, 0, 1) if (i or j) and (diag or not (i and j))]
    for y, x in zip(*np.nonzero(mask)):
        if lab[y, x]:
            continue
        n += 1
        lab[y, x], todo = n, [(y, x)]
        while todo:
            cy, cx = todo.pop()
            for i, j in near:
                v, u = cy + i, cx + j
                if 0 <= v < mask.shape[0] and 0 <= u < mask.shape[1] and mask[v, u] and not lab[v, u]:
                    lab[v, u] = n
                    todo.append((v, u))
    return lab, n


def depth(mask):
    """Straight-line distance of each mask pixel to the nearest pixel outside the mask."""
    m = np.pad(mask, 1)
    oy, ox = np.nonzero(~m)
    d = np.zeros(m.shape)
    for y, x in zip(*np.nonzero(m)):
        d[y, x] = math.sqrt(((oy - y) ** 2 + (ox - x) ** 2).min())
    return d[1:-1, 1:-1]


def sheet(name, columns, scale=4, ms=90, bg=PAPER):
    """Columns side by side. A column is one canvas or a list of them; lists make a GIF."""
    n = max(len(c) if isinstance(c, list) else 1 for c in columns)
    gap, frames = 12, []
    for f in range(n):
        cells = [c[f % len(c)] if isinstance(c, list) else c for c in columns]
        h = max(c.shape[0] for c in cells) * scale + 2 * gap
        w = sum(c.shape[1] for c in cells) * scale + gap * (len(cells) + 1)
        im = np.zeros((h, w, 3), np.uint8)
        im[:] = PAPER
        x = gap
        for c in cells:
            big = c.repeat(scale, 0).repeat(scale, 1)
            spot = im[gap:gap + big.shape[0], x:x + big.shape[1]]
            spot[:] = bg
            m = big[..., 3] > 0
            spot[m] = big[..., :3][m]
            x += big.shape[1] + gap
        frames.append(Image.fromarray(im))
    os.makedirs(OUT, exist_ok=True)
    if n == 1:
        frames[0].save(os.path.join(OUT, name + ".png"), optimize=True)
    else:
        strip = Image.new("RGB", (frames[0].width, frames[0].height * n))
        for i, f in enumerate(frames):
            strip.paste(f, (0, i * f.height))
        pal = strip.quantize(255, dither=Image.Dither.NONE)
        ps = [f.quantize(palette=pal, dither=Image.Dither.NONE) for f in frames]
        ps[0].save(os.path.join(OUT, name + ".gif"), save_all=True, append_images=ps[1:],
                   duration=ms, loop=0, optimize=False, disposal=1)
    print(name, n)
    return frames


def contact(named, path):
    """A few frames of each sheet in one picture, to check by eye."""
    rows = []
    for fr in named:
        pick = [fr[i * len(fr) // 3] for i in range(3)] if len(fr) > 2 else fr
        row = Image.new("RGB", (sum(p.width for p in pick), pick[0].height))
        x = 0
        for p in pick:
            row.paste(p, (x, 0)); x += p.width
        rows.append(row)
    im = Image.new("RGB", (max(r.width for r in rows), sum(r.height for r in rows)))
    y = 0
    for r in rows:
        im.paste(r, (0, y)); y += r.height
    im.save(path)
