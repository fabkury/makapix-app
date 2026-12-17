"""Version 3, "Neon loop": one closed curve of twelve points on a brick wall at night. It bends
from shape to shape and back to the first one, and lights the wall as it goes. Seamless."""
import math

import numpy as np

from curve import Curve, back, handles, lerp_chain, walk
from kit import Px, mix

CX, CY, MS = 64, 62, 80
HOLD, MORPH = 13, 11


def both(half, joins):
    """Twelve nodes from the seven of the right half, top to bottom."""
    n = [(x, y, j) for (x, y), j in zip(half, joins)]
    return n + [(-x, y, j) for x, y, j in reversed(n[1:-1])]


def wheel(r1, r2, join):
    return [((r1, r2)[i % 2] * math.sin(i * math.pi / 6), -(r1, r2)[i % 2] * math.cos(i * math.pi / 6), join) for i in range(12)]


F, C = "flow", "corner"
SHAPES = [
    ("heart", "#FF3D81", both([(0, -20), (13, -34), (31, -31), (38, -13), (28, 9), (14, 24), (0, 37)], [C, F, F, F, F, F, C])),
    ("cat", "#FF9A2E", both([(0, -21), (15, -23), (31, -38), (37, -6), (33, 16), (18, 31), (0, 35)], [F, C, C, F, F, F, F])),
    ("fish", "#2ED3FF", [(-6, -24, F), (10, -17, F), (22, -5, F), (39, -23, C), (32, 0, F), (39, 23, C), (22, 5, F), (10, 17, F),
                         (-6, 24, F), (-27, 17, F), (-39, 2, F), (-27, -15, F)]),
    ("star", "#FFE23D", wheel(40, 20, C)),
    ("flower", "#B678FF", wheel(38, 24, F)),
]


def shape(i):
    return Curve([(CX + x, CY + y, j) for x, y, j in SHAPES[i % len(SHAPES)][2]], closed=True)


CURVES = [shape(i) for i in range(len(SHAPES))]


def open_arc(a, b, pull):
    c = Curve([(CX + a[0], CY + a[1]), (CX + b[0], CY + b[1])])
    return c.pulled(0, 0.5, pull)


def ringed(x, y, r):
    return Curve([(CX + x + r * math.sin(k * math.pi / 2), CY + y - r * math.cos(k * math.pi / 2)) for k in range(4)], closed=True)


# The second tubes, which come on once the shape is there.
EXTRAS = [
    [open_arc((-28, -12), (-17, -25), (-4, -5))],
    [open_arc((-20, -1), (-9, -1), (0, -6)), open_arc((20, -1), (9, -1), (0, -6)), open_arc((-9, 13), (0, 12), (1, 7)), open_arc((9, 13), (0, 12), (-1, 7))],
    [ringed(-24, -3, 2.5), open_arc((-13, -14), (-13, 15), (8, 0)), open_arc((3, -3), (3, 7), (9, 0))],
    [open_arc((-8, -3), (-4, -3), (0, -4)), open_arc((8, -3), (4, -3), (0, -4)), open_arc((-5, 5), (5, 5), (0, 6))],
    [ringed(0, 0, 9)],
]

# ---- the wall -----------------------------------------------------------------------------------

BRICK, GROUT = "#1D1730", "#110D20"
YY, XX = np.mgrid[0:128, 0:128]
JOINT = (YY % 8 == 7) | ((XX + 8 * ((YY // 8) % 2)) % 16 == 15)
TONE = np.array([[((by * 7 + bx * 5 + by * bx) % 5) for bx in range(9)] for by in range(16)])[YY // 8, (XX + 8 * ((YY // 8) % 2)) // 16]


def wall(chain, color, power):
    """Bricks lit by the tube: the closer, the brighter, in steps."""
    pts = np.array(walk(chain, 8))
    d = np.full((128, 128), 999.0)
    for x, y in pts:
        d = np.minimum(d, np.hypot(XX - x, YY - y))
    level = np.clip((34 - d) / 34, 0, 1) ** 1.5 * power
    step = np.floor(level * 7 + 0.35).astype(int)
    p, memo = Px(), {}
    for y in range(128):
        for x in range(128):
            key = (bool(JOINT[y, x]), int(TONE[y, x]) // 2, int(step[y, x]))
            if key not in memo:
                base = GROUT if key[0] else mix(BRICK, "#2A2142", key[1] / 2)
                memo[key] = mix(base, color, key[2] * (0.035 if key[0] else 0.072))
            p[(x, y)] = memo[key]
    return p


def tube(glow, line, core, chain, color, power=1.0, thin=False):
    a = lambda v: "%02X" % max(0, min(255, round(v * power)))
    if not thin:
        glow.curve(chain, color + a(34), 13, True)
    glow.curve(chain, color + a(62), 5 if thin else 8, True)
    line.curve(chain, mix("#4A4460", color, power), 2 if thin else 4, True)
    core.curve(chain, mix("#7A7490", mix(color, "#FFFFFF", 0.8), power), 1 if thin else 2, not thin)


def frames():
    out, n = [], len(SHAPES)
    total = n * (HOLD + MORPH)

    def state(f):
        """The chain, the color, and where in its turn the curve is."""
        i, t = divmod(f % total, HOLD + MORPH)
        if t < HOLD:
            return CURVES[i].chain(), SHAPES[i][1], i, t
        k = (t - HOLD + 1) / (MORPH + 1)
        e = back(k, 1.5) if k > 0 else 0
        j = (i + 1) % n
        return lerp_chain(CURVES[i].chain(), CURVES[j].chain(), e), mix(SHAPES[i][1], SHAPES[j][1], k), i, t

    for f in range(total):
        chain, color, i, t = state(f)
        moving = t >= HOLD
        glow, trail, line, core, more, dots = Px(), Px(), Px(), Px(), Px(), Px()
        power = 1.0 if not moving else 0.85
        if t == 1:
            power = 0.45  # it flickers once as it settles
        if moving or t < 3:
            for back_by, alpha in ((6, "38"), (4, "58"), (2, "88")):
                old, oc, _, ot = state(f - back_by)
                if old != chain and (ot >= HOLD or moving):
                    trail.curve(old, oc + alpha, 1)
        tube(glow, line, core, chain, color, power)
        if 3 <= t < HOLD - 1:
            lit = {3: 1.0, 4: 0.3}.get(t, 1.0)
            for c in EXTRAS[i]:
                tube(glow, more, more, c.chain(), mix(color, "#FFFFFF", 0.25), lit, thin=True)
        if moving or t < 3 or t >= HOLD - 2:
            c = Curve([(x, y, "smooth") for x, y in chain[:-1:3]], closed=True)
            src = CURVES[i if t < HOLD + MORPH // 2 else (i + 1) % n]
            for a, b in zip(c.n, src.n):
                a[2] = b[2]
            for k in range(len(c)):
                c.n[k][3], c.n[k][4] = (tuple(np.subtract(chain[(3 * k - 1) % (len(chain) - 1)], chain[3 * k])),
                                        tuple(np.subtract(chain[3 * k + 1], chain[3 * k])))
            handles(dots, c, grows=False, skip_grips=True)
        title, words = Px(), Px()
        title.text("latin_pixellari", "Curve tool", 64, 5, "#FFFFFF", align="center", outline="#0B0818", shadow=(1, 1, color))
        words.text("vexed_everyday_typical", "one curve, any shape", 64, 106, color, align="center", outline="#0B0818")
        words.text("vexed_everyday_typical", "coming soon to Makapix", 64, 117, "#FFFFFF", align="center", outline="#0B0818")
        out.append((MS, [("Wall", wall(chain, color, power)), ("Trail", trail), ("Glow", glow), ("Tube", line), ("Tube light", core),
                         ("Inner tubes", more), ("Points", dots), ("Title", title), ("Words", words)]))
    return out
