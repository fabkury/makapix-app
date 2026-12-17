"""Version 1, "One line, one whale": a hand works the Curve tool step by step, and the drawing it
makes comes alive and swims away, which leaves the empty canvas the loop starts from."""
import math

from curve import BLUE, GREEN, Curve, add, back, ease, grip, hand, handles, inside, ring
from kit import Px

PAPER, GRID, GRID2 = "#1C3D73", "#23498A", "#2C57A0"
BODY, BELLY, SHINE = "#4FB8F2", "#DDF4FF", "#A9E4FF"
SEA1, SEA2, FOAM = "#2E86D6", "#1F63B4", "#CDEFFF"
MS = 110

START, STEM = (13, 76), (87, 74)
TAPS = [(94, 47), (104, 55), (117, 48), (108, 79), (56, 103)]
PULL = (-13, -35)
REST = (112, 100)  # where the hand waits


def paper():
    p = Px().rect(0, 0, 127, 127, PAPER)
    for k in range(7, 128, 8):
        p.rect(k, 0, k, 127, GRID).rect(0, k, 127, k, GRID)
    for k in range(31, 128, 32):
        p.rect(k, 0, k, 127, GRID2).rect(0, k, 127, k, GRID2)
    return p


BACK = paper()


def title(soon=0):
    p = Px()
    p.text("latin_pixellari", "Curve tool", 64, 5, "#FFFFFF", align="center", outline="#0E1A3A", shadow=(1, 1, "#FFB02E"))
    return p


def caption(s, color="#FFFFFF"):
    p = Px()
    if s:
        p.rrect(14, 113, 113, 125, "#0E1A3A", r=2)
        p.text("vexed_everyday_typical", s, 64, 116, color, align="center")
    return p


def body_curve():
    c = Curve([START, STEM]).pulled(0, 0.5, PULL)
    for q in TAPS:
        c = c.grown(*q)
    return c.corner(3).loop()


WHALE = body_curve()


def posed(dx=0.0, dy=0.0, tail=0.0):
    """The whale's curve with its tail turned about the stem: only points move."""
    c = WHALE.copy()
    for i, a in enumerate(c.n):
        if i in (2, 3, 4):
            x, y = a[0] - 98, a[1] - 74
            a[0], a[1] = 98 + x * math.cos(tail) - y * math.sin(tail), 74 + x * math.sin(tail) + y * math.cos(tail)
        a[0] += dx
        a[1] += dy
    return c


def off(chain, dx, dy):
    return [(x + dx, y + dy) for x, y in chain]


BELLY_LINE = Curve([(6, 80), (112, 78)]).pulled(0, 0.5, (0, 13))
SMILE = Curve([(17, 80), (37, 79)]).pulled(0, 0.5, (2, 7))
SHINE_C = Curve([(25, 55), (42, 45)]).pulled(0, 0.5, (-2, -4))
FIN = Curve([(58, 84), (70, 86), (79, 99), (64, 96)]).corner(0).corner(2).loop()


def whale_layers(c, dx, dy, pour=None, belly=True, face=1.0, blink=False, smile=SMILE, fin=0.0, line="#FFFFFF"):
    fill, lines, details = Px(), Px(), Px()
    chain = c.chain()
    px = inside(chain)
    if pour is not None:
        cx, cy, r = pour
        px = {q for q in px if math.hypot(q[0] - cx, q[1] - cy) <= r}
    lower = set()
    if belly:
        b = off(BELLY_LINE.chain(), dx, dy)
        e = b[-1]
        corner = [(e[0], e[1] + 60), (b[0][0], b[0][1] + 60), b[0]]
        poly = b + [z for a, q in zip([e] + corner, corner) for z in (a, q, q)]
        lower = inside(poly)
    for q in px:
        fill[q] = BELLY if q in lower else BODY
    if belly:
        details.curve(off(SHINE_C.chain(), dx, dy), SHINE, 3)
    if face > 0:
        ex, ey = round(40 + dx), round(69 + dy)
        if blink:
            details.rect(ex - 2, ey, ex + 2, ey, "#0E1A3A")
        else:
            details.disc(ex, ey, 3.2 * face, "#0E1A3A")
            if face > 0.8:
                details.rect(ex - 2, ey - 2, ex - 1, ey - 1, "#FFFFFF").put(ex + 1, ey + 1, "#7FA8E0")
    if smile:
        details.curve(off(smile.chain(), dx, dy), "#0E1A3A", 1)
    if face >= 1:
        details.rrect(45 + dx, 75 + dy, 49 + dx, 77 + dy, "#FF8FB0")
    if fin is not None and belly:
        f = FIN.copy()
        f.n[2][0] += 3 * fin
        f.n[2][1] -= 5 * fin
        fc = off(f.chain(), dx, dy)
        for q in inside(fc):
            details[q] = "#2F93D6"
        details.curve(fc, "#FFFFFF", 1)
    lines.curve(chain, line, 2)
    return fill, lines, details


def sea(level, t, phase, color, crest, amp):
    """A wave across the canvas: its crest is one curve through points, seven of them."""
    p = Px()
    if level > 134:
        return p
    nodes = [(-40 + 16 * i + phase, level + (amp if i % 2 else -amp)) for i in range(13)]
    c = Curve([q for q in nodes if -60 < q[0] < 190])
    top = {}
    from curve import walk
    for x, y in walk(c.chain()):
        top[round(x)] = min(top.get(round(x), 999), y)
    for x in range(128):
        if x in top:
            for y in range(max(0, math.ceil(top[x])), 128):
                p[(x, y)] = color
    p.curve(c.chain(), crest, 1)
    return p


def spout(k, dx, dy):
    """Two curves out of the blowhole, bending as they grow, and their drops."""
    p = Px()
    if k <= 0:
        return p
    x, y = 42 + dx, 37 + dy
    h = 11 * back(min(1, k * 2)) if k < 0.8 else 11 * (1 - (k - 0.8) / 0.2)
    if h > 2:
        for s in (-1, 1):
            c = Curve([(x, y), (x + s * 13, y - h * 0.45)]).pulled(0, 0.55, (-s * 1, -h * 0.9))
            p.curve(c.chain(), "#8FD8FF", 3).curve(c.chain(), "#FFFFFF", 1)
        if k > 0.25:
            f = (k * 6) % 1
            for s in (-1, 1):
                p.rect(x + s * 15, y - 4 + f * 10, x + s * 15 + 1, y - 2 + f * 10, "#8FD8FF")
    return p


def frames():
    out = []

    def shot(cap, *, curve=None, hands=None, down=False, tapped=None, w=2, extra=None, grows=True, grips=True, hold=1, sel=None):
        lines, dots, h = Px(), Px(), Px()
        if curve is not None:
            lines.curve(curve.chain(), "#FFFFFF", w)
            handles(dots, curve, grows=grows, skip_grips=not grips)
            if sel:
                grip(dots, *sel, color="#FFE27A")
        if tapped:
            dots.ring(tapped[0], tapped[1], 8, "#FFFFFF")
        if hands:
            hand(h, *hands, down=down)
        stack = [("Blueprint", BACK)] + (extra or []) + [("Curve", lines), ("Points", dots), ("Title", title()), ("Caption", caption(cap)), ("Hand", h)]
        out.append((MS * hold, stack))

    def glide(a, b, n, fn):
        for i in range(1, n + 1):
            k = ease(i / n)
            fn(a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, k)

    # 1. a drag places both ends
    shot("", hold=3)
    glide((132, 118), START, 5, lambda x, y, k: shot("Drag a line", hands=(x, y)))
    shot("Drag a line", hands=START, down=True)
    glide(START, STEM, 8, lambda x, y, k: shot("Drag a line", curve=Curve([START, (x, y)]), hands=(x, y), down=True, grows=False))
    line = Curve([START, STEM])
    shot("Drag a line", curve=line, hands=STEM, hold=2)
    # 2. a drag on the curve pulls it
    mid = line.at(0, 0.5)
    glide(STEM, mid, 3, lambda x, y, k: shot("Pull it", curve=line, hands=(x, y)))
    for i in range(1, 10):
        k = back(i / 9)
        d = (PULL[0] * k, PULL[1] * k)
        c = line.pulled(0, 0.5, d)
        shot("Pull it", curve=c, hands=add(mid, d), down=True, grows=False, sel=c.at(0, 0.5))
    shot("Pull it", curve=c, hands=add(mid, PULL), hold=2)
    # 3. a tap adds the next point
    at = add(mid, PULL)
    for q in TAPS:
        glide(at, q, 2, lambda x, y, k: shot("Tap to add points", curve=c, hands=(x, y)))
        last = c.p(len(c) - 1)
        shot("Tap to add points", curve=c.grown(*add(last, add(q, last, -1), 0.6)), hands=q, down=True)
        c = c.grown(*q)
        shot("Tap to add points", curve=c, hands=q, tapped=q)
        at = q
    # 4. a corner
    q = TAPS[1]
    glide(at, q, 3, lambda x, y, k: shot("Make a corner", curve=c, hands=(x, y)))
    shot("Make a corner", curve=c, hands=q, down=True)
    c = c.corner(3)
    shot("Make a corner", curve=c, hands=q, tapped=q)
    shot("Make a corner", curve=c, hands=q, hold=2)
    # 5. a tap on the green start closes the loop
    glide(q, START, 4, lambda x, y, k: shot("Close the loop", curve=c, hands=(x, y)))
    shot("Close the loop", curve=c, hands=START, down=True)
    c = c.loop()
    shot("Close the loop", curve=c, hands=START, tapped=START)
    shot("Close the loop", curve=c, hands=add(START, (4, 8)), hold=3)

    # 6. color, a face
    spot = (54, 72)

    def painted(cap, pour=None, belly=False, face=0.0, smile=None, fin=None, hands=None, down=False, dots=None, blink=False, hold=1):
        f, l, d = whale_layers(WHALE, 0, 0, pour, belly, face, blink, smile, fin)
        h = Px()
        if hands:
            hand(h, *hands, down=down)
        out.append((MS * hold, [("Blueprint", BACK), ("Whale color", f), ("Curve", l), ("Whale details", d), ("Points", dots or Px()),
                                ("Title", title()), ("Caption", caption(cap)), ("Hand", h)]))

    glide(add(START, (4, 8)), spot, 2, lambda x, y, k: painted("Fill it in", pour=(0, 0, -1), hands=(x, y)))
    for i in range(1, 7):
        painted("Fill it in", pour=(spot[0], spot[1], 13 * i), hands=spot, down=i < 3)
    a, b = SMILE.p(0), SMILE.p(1)
    glide(spot, a, 2, lambda x, y, k: painted("Add a smile", belly=True, hands=(x, y)))
    for i in range(1, 4):
        e = add(a, add(b, a, -1), i / 3)
        s = Curve([a, e])
        painted("Add a smile", belly=True, smile=s, hands=e, down=True, dots=handles(Px(), s, grows=False, skip_grips=True))
    s0 = Curve([a, b])
    for i in range(1, 5):
        d = (2 * back(i / 4), 7 * back(i / 4))
        s = s0.pulled(0, 0.5, d)
        m = s.at(0, 0.5)
        g = handles(Px(), s, grows=False, skip_grips=True)
        painted("Add a smile", belly=True, smile=s, hands=m, down=True, dots=grip(g, *m) or g)
    for i in range(1, 4):
        painted("", belly=True, face=[0.5, 1.15, 1.0][i - 1], smile=SMILE, fin=0.0, hands=(56 + 26 * i, 84 + 14 * i) if i < 3 else None)
    painted("", belly=True, face=1.0, smile=SMILE, fin=0.0, blink=True)
    painted("", belly=True, face=1.0, smile=SMILE, fin=0.0)

    # 7. it comes alive, and swims away
    total = 44
    for i in range(total):
        rise = ease(i / 9) * (1 - ease((i - 35) / 8))
        bob = 3 * math.sin(i * math.pi / 8) * ease(i / 6)
        tail = 0.32 * math.sin(i * math.pi / (4 if i < 18 else 3)) * ease(i / 5)
        go = max(0, i - 18) / 19
        dx = -round(132 * go ** 1.7) if go < 1 else -200
        dy = round(-2 * rise + bob)
        level = 140 - 44 * rise
        stack = [("Blueprint", BACK), ("Sea, far", sea(level - 7, i, -(i * 2) % 32, SEA2, "#4A93DC", 3))]
        if dx > -128:
            f, l, d = whale_layers(posed(dx, dy, tail), dx, dy, belly=True, face=1.0, blink=i in (14, 15), fin=math.sin(i * math.pi / 5), smile=SMILE)
            stack += [("Spout", spout((i - 5) / 14 if i < 19 else 0, dx, dy)), ("Whale color", f), ("Curve", l), ("Whale details", d)]
        stack.append(("Sea, near", sea(level + 4, i, (i * 4) % 32, SEA1, FOAM, 3)))
        stack.append(("Title", title()))
        if 5 <= i < 38:
            w = Px()
            for s, y, col in (("coming soon to", 107, "#FFFFFF"), ("Makapix Editor", 116, "#FFE27A")):
                w.text("vexed_everyday_typical", s, 64, y, col, align="center", outline="#0E1A3A")
            stack.append(("Coming soon", w))
        out.append((MS, stack))
    return out
