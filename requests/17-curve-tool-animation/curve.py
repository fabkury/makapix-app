"""Request 17: the Curve tool's own geometry (a port of `app/lib/editor/curve_shape.dart`), its
handles as pixel art, and the hand that works them.

A `Curve` is a list of nodes joined by cubic Bezier stretches, open or closed. A node is
[x, y, join, into, out]: join is "flow" (smooth, arms worked out from the neighbors), "smooth"
(smooth, arms set by a pull) or "corner". Every edit returns a new curve.
"""
import math

BLUE, GREEN, AMBER, INK, WHITE = "#4DA3FF", "#3CC468", "#FFB02E", "#0E1020", "#FFFFFF"


def add(a, b, k=1.0):
    return (a[0] + b[0] * k, a[1] + b[1] * k)


def unit(v):
    d = math.hypot(*v)
    return None if d < 1e-6 else (v[0] / d, v[1] / d)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1]


def reach(u, chord):
    d = math.hypot(*chord)
    c = dot(u, chord) / d if d else 1.0
    k = 2 * d / (3 * max(0.6, 1 + c))
    return (u[0] * k, u[1] * k)


def bez(b, t):
    u = 1 - t
    w = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
    return (sum(k * p[0] for k, p in zip(w, b)), sum(k * p[1] for k, p in zip(w, b)))


class Curve:
    def __init__(self, nodes, closed=False):
        self.n = [list(a) + ["flow", None, None][len(a) - 2:] if len(a) < 5 else list(a) for a in nodes]
        self.closed = closed

    def __len__(self):
        return len(self.n)

    @property
    def stretches(self):
        return len(self.n) if self.closed else len(self.n) - 1

    def p(self, i):
        return (self.n[i][0], self.n[i][1])

    def nb(self, i, side):
        j = i + side
        if self.closed and len(self.n) > 1:
            return j % len(self.n)
        return j if 0 <= j < len(self.n) else None

    def arm(self, i, side):
        j = self.nb(i, side)
        if j is None:
            return None
        a, join = self.p(i), self.n[i][2]
        chord = add(self.p(j), a, -1)
        third = (chord[0] / 3, chord[1] / 3)
        if join != "flow":
            own, other = (self.n[i][3], self.n[i][4]) if side < 0 else (self.n[i][4], self.n[i][3])
            if own is not None:
                return own
            u = unit(other) if other is not None else None
            return reach((-u[0], -u[1]), chord) if join == "smooth" and u else third
        k = self.nb(i, -side)
        if k is None:
            if self.n[j][2] == "flow" and self.nb(j, side) is None:
                return third
            h = self.arm(j, -side)
            c, u = unit(chord), unit(h) if h else None
            if c is None or u is None:
                return third
            return reach(add(u, c, -2 * dot(u, c)), chord)
        f, g = unit(chord), unit(add(a, self.p(k), -1))
        if f is None or g is None:
            return third
        return reach(unit(add(f, g)) or (-f[1] * side, f[0] * side), chord)

    def stretch(self, i):
        j = (i + 1) % len(self.n)
        a, b = self.p(i), self.p(j)
        return [a, add(a, self.arm(i, 1)), add(b, self.arm(j, -1)), b]

    def at(self, i, t):
        return bez(self.stretch(i), t)

    def chain(self):
        out = [self.p(0)]
        for i in range(self.stretches):
            out += self.stretch(i)[1:]
        return out

    def copy(self):
        return Curve([list(a) for a in self.n], self.closed)

    def _pin(self, i):
        into, out = self.arm(i, -1), self.arm(i, 1)
        self.n[i][2:] = ["smooth" if self.n[i][2] == "flow" else self.n[i][2], into, out]

    def _set(self, i, side, v):
        a = self.n[i]
        other, u = (a[4] if side < 0 else a[3]), unit(v)
        if a[2] == "smooth" and other is not None and u:
            d = math.hypot(*other)
            other = (-u[0] * d, -u[1] * d)
        a[3], a[4] = (v, other) if side < 0 else (other, v)

    def pulled(self, i, t, d):
        """Stretch i pulled by d at t, the way the app does it under a finger."""
        c, u, j = self.copy(), 1 - t, (i + 1) % len(self.n)
        w = (0.0 if t <= 1 / 6 else ((6 * t - 1) / 2) ** 3 / 2 if t <= 0.5
             else (1 - ((6 * u - 1) / 2) ** 3) / 2 + 0.5 if t <= 5 / 6 else 1.0)
        a = add(self.arm(i, 1), d, (1 - w) / (3 * t * u * u))
        b = add(self.arm(j, -1), d, w / (3 * t * t * u))
        c._pin(i), c._set(i, 1, a), c._pin(j), c._set(j, -1, b)
        return c

    def grown(self, x, y):
        c = self.copy()
        c.n.append([x, y, "flow", None, None])
        return c

    def moved(self, i, x, y):
        c = self.copy()
        c.n[i][:2] = [x, y]
        return c

    def corner(self, i):
        c = self.copy()
        c.n[i][2:] = ["corner", None, None]
        return c

    def loop(self):
        c = self.copy()
        c.closed = True
        return c


def lerp_chain(a, b, k):
    return [(p[0] + (q[0] - p[0]) * k, p[1] + (q[1] - p[1]) * k) for p, q in zip(a, b)]


def walk(chain, per=24):
    """Points along a chain."""
    out = [chain[0]]
    for i in range(0, len(chain) - 1, 3):
        out += [bez(chain[i:i + 4], t / per) for t in range(1, per + 1)]
    return out


def inside(chain, size=128):
    """The pixels whose centers a closed chain holds (even-odd)."""
    pts = walk(chain)
    out = set()
    for y in range(size):
        xs = []
        for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
            if (y0 <= y) != (y1 <= y):
                xs.append(x0 + (y - y0) * (x1 - x0) / (y1 - y0))
        xs.sort()
        for a, b in zip(xs[::2], xs[1::2]):
            out.update((x, y) for x in range(max(0, math.ceil(a)), min(size - 1, math.floor(b)) + 1))
    return out


# ---- the Draft's handles, as the app colors them ------------------------------------------------

RING = {
    "smooth": ["..KKK..", ".KCCCK.", "KCKKKCK", "KCKWKCK", "KCKKKCK", ".KCCCK.", "..KKK.."],
    "corner": ["..KKK..", ".KCCCK.", "KCWWWCK", "KCWWWCK", "KCWWWCK", ".KCCCK.", "..KKK.."],
    "plus": ["..KKK..", ".KCCCK.", "KCKWKCK", "KCWWWCK", "KCKWKCK", ".KCCCK.", "..KKK.."],
}
GRIP = [".KKK.", "KAAAK", "KAAAK", "KAAAK", ".KKK."]
DOT = [".K.", "KCK", ".K."]


def ring(px, x, y, color=BLUE, kind="smooth"):
    px.art(round(x) - 3, round(y) - 3, RING[kind], {"K": INK, "W": WHITE, "C": color})


def grip(px, x, y, color=AMBER):
    px.art(round(x) - 2, round(y) - 2, GRIP, {"K": INK, "A": color})


def handles(px, c, grows=True, skip_grips=False, green=True, beyond=-99):
    """Rings on the points, an amber grip on every stretch with room, a plus on the end that
    grows, and a green start once a tap on it would close the loop. Only past x = `beyond`."""
    n = len(c)
    if not skip_grips:
        for i in range(c.stretches):
            g = c.at(i, 0.5)
            if g[0] > beyond and all(math.hypot(*add(g, c.p(j), -1)) >= 8 for j in (i, (i + 1) % n)):
                grip(px, *g)
    for i in range(n):
        if c.p(i)[0] <= beyond:
            continue
        last = not c.closed and i == n - 1
        kind = "plus" if grows and last else "corner" if c.n[i][2] == "corner" else "smooth"
        ring(px, *c.p(i), GREEN if green and i == 0 and n > 2 and not c.closed else BLUE, kind)
    return px


HAND = [
    "...KK......",
    "..KWWK.....",
    "..KWWK.....",
    "..KWWK.....",
    "..KWWKKK...",
    "..KWWKWWKK.",
    ".KKWWKWWKWK",
    "KWKWWWWWWWK",
    "KWWWWWWWWWK",
    ".KWWWWWWWWK",
    "..KWWWWWWSK",
    "...KWWWWSK.",
    "...KBBBBBK.",
    "...KBBBBBK.",
]


def hand(px, x, y, down=False, cuff="#FF5C8A"):
    """A pointing hand whose fingertip is at (x, y); pressed, the touch shows as a ring."""
    x, y = round(x), round(y)
    if down:
        px.ring(x, y, 5.2, WHITE)
    px.art(x - 3, y + (1 if down else 3), HAND, {"K": INK, "W": "#FFFFFF", "S": "#C9D2E8", "B": cuff})
    return px


def ease(k):
    k = max(0.0, min(1.0, k))
    return k * k * (3 - 2 * k)


def back(k, s=1.9):
    """Ease out with a little overshoot."""
    k = max(0.0, min(1.0, k)) - 1
    return 1 + (s + 1) * k ** 3 + s * k * k
