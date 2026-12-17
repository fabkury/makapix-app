"""Version 2, "Curve coaster": a hand bends the track into hills, and one loop-the-loop, just
ahead of the train that rides it. The world repeats every W pixels, so the loop is seamless."""
import bisect
import math

from curve import Curve, add, back, ease, hand, handles, unit, walk
from kit import Px, mix

W, N, MS = 364, 136, 80
FLAT = 92          # the height of the track before anyone bends it
GROUND = 112
TRAIN = 38         # where on the screen the train's middle car rides

# The track: (flat x, flat y), (final x, final y), and the group that is bent in one pull.
R, LX, LY = 21, 246, 70  # the loop-the-loop: its radius and center
NODES = [
    ((10, FLAT), (10, 94), 0), ((42, FLAT), (42, 48), 1), ((74, FLAT), (74, 96), 2), ((104, FLAT), (104, 62), 3),
    ((134, FLAT), (134, 97), 4), ((168, FLAT), (168, 95), 5),
    ((218, FLAT), (LX + 4, LY + R + 3), 6), ((230, FLAT), (LX + R, LY), 6), ((241, FLAT), (LX, LY - R), 6),
    ((252, FLAT), (LX - R, LY), 6), ((266, FLAT), (LX - 4, LY + R + 3), 6),
    ((296, FLAT), (290, 95), 7), ((328, FLAT), (326, 58), 8),
]
GRAB = {1: 1, 2: 2, 3: 3, 4: 4, 6: 8, 7: 11, 8: 12}  # the point the hand holds for each group

SKY = ["#2B1B55", "#45246B", "#6B2D7B", "#973A80", "#C64F7C", "#EC6F6E", "#FB9A62", "#FFC56B"]


def final(shift=0):
    return [(q[0] + shift, q[1]) for _, q, _ in NODES]


# ---- the ride: distance along the final track for every frame -----------------------------------

_loop = [q for s in (-1, 0, 1, 2) for q in final(s * W)]
_full = Curve(_loop)


def _table():
    n = len(NODES)
    pts = []
    for i in range(n, 2 * n):  # one period, from its first point
        b = _full.stretch(i)
        pts += walk(b, 60)[:-1]
    pts.append(_full.p(2 * n))
    d = [0.0]
    for a, b in zip(pts, pts[1:]):
        d.append(d[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    return pts, d


PTS, DIST = _table()
LEN = DIST[-1]


def ride(s):
    """The point and the direction at distance s along the endless final track."""
    laps, s = divmod(s, LEN)
    i = min(bisect.bisect_right(DIST, s) - 1, len(PTS) - 2)
    k = (s - DIST[i]) / ((DIST[i + 1] - DIST[i]) or 1)
    a, b = PTS[i], PTS[i + 1]
    lo, hi = PTS[max(0, i - 4)], PTS[min(len(PTS) - 1, i + 5)]
    return (a[0] + (b[0] - a[0]) * k + laps * W, a[1] + (b[1] - a[1]) * k), unit(add(hi, lo, -1))


def _speeds():
    """Distance after each frame: fast in the valleys, slow on the crests, one lap in N frames."""
    sub, t, times = 4000, 0.0, [0.0]
    for j in range(sub):
        y = ride(LEN * (j + 0.5) / sub)[0][1]
        t += 1 / math.sqrt(1 + 0.055 * max(0, y - 46))
        times.append(t)
    out = []
    for f in range(N):
        i = bisect.bisect_right(times, t * f / N) - 1
        out.append(LEN * i / sub)
    return out


RIDE = _speeds()


def ride_at(f):
    laps, f = divmod(f, N)
    return RIDE[f] + laps * LEN


def _camera():
    """The train's x, smoothed over the lap so the loop-the-loop does not shake the view."""
    raw = [ride(ride_at(f))[0][0] - f * W / N for f in range(N)]
    for _ in range(5):
        raw = [sum(raw[(f + j) % N] for j in range(-6, 7)) / 13 for f in range(N)]
    return raw


_cam = _camera()


def cam(f):
    laps, g = divmod(f, N)
    return _cam[g] + g * W / N + laps * W - TRAIN


# ---- the bending: when each group is pulled -------------------------------------------------------

def _pulls():
    """(first frame, last frame, group, lap), in order: a pull starts as the point comes into view."""
    out = []
    for g, i in GRAB.items():
        x = NODES[i][0][0] - {6: 7, 1: 8}.get(g, 0)  # the two long pulls start a little earlier
        f = next(f for f in range(-N, 2 * N) if cam(f) + 117 >= x)
        out.append((f, g))
    out.sort()
    span = []
    for k, (f, g) in enumerate(out):
        nxt = out[k + 1][0] if k + 1 < len(out) else out[0][0] + N
        span.append((f, min(f + (13 if g == 6 else 9), nxt - 5), g))
    return span


PULLS = _pulls()


def bend(g, f, lap):
    """How far group g of lap `lap` is bent at frame f: 0 flat, 1 done, a touch over on the way."""
    if g in (0, 5):
        g = {0: 1, 5: 4}[g]
    a, b, _ = next(p for p in PULLS if p[2] == g)
    k = (f - lap * N - a) / (b - a)
    return 0.0 if k <= 0 else 1.0 if k >= 1 else back(k, 1.2)


def track(f):
    """The nodes near the screen as a Curve in screen coordinates, and their world info."""
    c, info = [], []
    x0 = cam(f)
    for lap in range(-2, 4):
        for (fx, fy), (qx, qy), g in NODES:
            k = bend(g, f, lap)
            x = fx + (qx - fx) * k + lap * W - x0
            if not -100 < x < 236:
                continue
            y = fy + (qy - fy) * k
            if g == 6 and 0 < k < 1:  # the loop rolls up instead of crossing itself straight away
                a = 1 - k
                y -= 10 * math.sin(math.pi * k) * (1 if qy < LY + 5 else 0) * a
            c.append((x, y))
            info.append((g, lap, k))
    return Curve(c), info


def hand_at(f):
    """The fingertip, and whether it is pressed: on its point during a pull, gliding between."""
    best = None
    seq = []
    for lap in (-1, 0, 1):
        seq += [(a + lap * N, b + lap * N, g, lap) for a, b, g in PULLS]

    def spot(t, g, lap):
        (fx, fy), (qx, qy), _ = NODES[GRAB[g]]
        k = bend(g, t, lap)
        c, info = track(t)
        want = fx + (qx - fx) * k + lap * W - cam(t)
        i = min(range(len(c)), key=lambda j: abs(c.n[j][0] - want) + (0 if info[j][0] == g else 999))
        return c.p(i)

    for (a, b, g, lap), (a2, _, g2, lap2) in zip(seq, seq[1:]):
        if a <= f <= b:
            return spot(f, g, lap), True
        if b < f < a2:
            k = ease((f - b) / (a2 - b))
            p, q = spot(b, g, lap), spot(a2, g2, lap2)
            m = add(p, add(q, p, -1), k)
            return (m[0], m[1] - 6 * math.sin(math.pi * k)), False
    return (110, FLAT), False


# ---- the scenery --------------------------------------------------------------------------------

def sky():
    p = Px()
    for y in range(128):
        v = y / 100 * (len(SKY) - 1)
        i = min(int(v), len(SKY) - 1)
        frac = v - i
        for x in range(128):
            # A dithered step between the bands.
            t = ((x & 1) * 2 + (y & 1) * 3) % 4 / 4 + 0.12
            p[(x, y)] = SKY[min(i + (1 if frac > 0.5 and frac - 0.5 > t * 0.5 else 0), len(SKY) - 1)]
    return p


SKY_L = sky()


def sun():
    p = Px().disc(92, 66, 25, "#FFE08A")
    for k, y in enumerate((62, 68, 74, 80, 86)):
        for dy in range(1 + k // 2):
            for x in range(128):
                p.cut(x, y + dy)
    return p


SUN = sun()


def stars(f):
    p = Px()
    for i, (x, y) in enumerate([(9, 26), (25, 10), (37, 33), (58, 24), (77, 31), (101, 9), (118, 27), (14, 45), (122, 44), (4, 8), (50, 40)]):
        on = (f * 16 // N + i * 3) % 8
        p.put(x, y, "#FFFFFF" if on < 5 else "#B88CC8")
        if on == 2:
            for d in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                p.put(x + d[0], y + d[1], "#D9A8D8")
    return p


def ridge(shift, period, ys, color, crest):
    """Hills whose skyline is a curve too."""
    p = Px()
    step = period / len(ys)
    pts = [(i * step - shift % period - period, ys[i % len(ys)]) for i in range(int((128 + 3 * period) / step))]
    c = Curve([q for q in pts if -60 < q[0] < 200])
    top = {}
    for x, y in walk(c.chain(), 80):
        top[round(x)] = min(top.get(round(x), 999), y)
    for x in range(128):
        if x in top:
            for y in range(math.ceil(top[x]), 128):
                p[(x, y)] = color
    p.curve(c.chain(), crest, 1)
    return p


def ground(x0):
    p = Px().rect(0, GROUND, 127, 127, "#2A1640").rect(0, GROUND, 127, GROUND, "#7A3C86").rect(0, GROUND + 1, 127, GROUND + 1, "#4A2560")
    return p


def fair(x0):
    """What stands on the ground: tents, lamps and trees, at the speed of the track."""
    p = Px()
    for wx, kind in [(26, "tree"), (58, "tent"), (90, "tree"), (120, "lamp"), (150, "tree"), (176, "lamp"), (212, "tree"), (262, "tent"), (296, "tree"), (338, "lamp")]:
        for lap in (-1, 0, 1, 2):
            x = round(wx + lap * W - x0)
            if not -20 < x < 148:
                continue
            g = GROUND - 1
            if kind == "tree":
                p.rect(x, g - 3, x + 1, g, "#3B1D4D")
                for r, (w, c) in enumerate([(0, "#3F8F78"), (1, "#3F8F78"), (2, "#2F7468"), (3, "#2F7468"), (2, "#3F8F78"), (4, "#2F7468"), (5, "#255B58")]):
                    p.rect(x - w, g - 11 + r, x + 1 + w, g - 11 + r, c)
            elif kind == "lamp":
                p.rect(x, g - 10, x, g, "#1C0F30").disc(x, g - 12, 1.5, "#FFE9A8").put(x, g - 12, "#FFFFFF")
            else:
                for r in range(6):
                    for i in range(-r - 2, r + 3):
                        p.put(x + i, g - 12 + r, "#FF5C8A" if (i // 3) % 2 else "#FFF3E0")
                for r in range(6):
                    for i in range(-6, 7):
                        p.put(x + i, g - 6 + r + 1, "#E04478" if (i // 3) % 2 else "#E8D3D0")
                p.rect(x - 1, g - 3, x + 1, g, "#2A1640").put(x, g - 13, "#FFD23F").put(x, g - 14, "#FFD23F").put(x + 1, g - 14, "#FFD23F")
    return p


# ---- the train ----------------------------------------------------------------------------------

CAR = [  # 13 wide; the wheels' foot is the last row
    "RRR.......RRR",
    "RRRRRRRRRRRRR",
    "RHHHHHHHHHHRR",
    "DRRRRRRRRRRRD",
    ".DDDDDDDDDDD.",
    "..KK.....KK..",
]
CAT = ["O...O..", "OO.OO..", "OOOOO..", "OKOKO..", "OPOPO..", ".OWO..."]
CHICK = ["..Y....", ".YYY...", "YYYYY..", "YKYKY..", "YYNYY..", ".YYY..."]
FROG = [".G.G...", "GKGKG..", "GGGGG..", "GGGGG..", "GDDDG..", ".GGG..."]
PEOPLE = [(CAT, {"O": "#FF9F45", "K": "#1C0F30", "P": "#FF7FA8", "W": "#FFE9D0"}, "#FF9F45"),
          (CHICK, {"Y": "#FFE14D", "K": "#1C0F30", "N": "#FF8A2B"}, "#FFE14D"),
          (FROG, {"G": "#6FDB6B", "K": "#1C0F30", "D": "#2E8A4A"}, "#6FDB6B")]
CARS = [("#FF4D6D", "#FF9CAF", "#B32450"), ("#3FB8FF", "#A6E2FF", "#1E6FB8"), ("#FFB02E", "#FFE08A", "#C0701A")]


def car_art(k, up):
    """Car k as {(x, y): color}: x 0 at the middle, y 0 at the rail, upward negative."""
    art = {}
    base, hi, dark = CARS[k]
    who, colors, skin = PEOPLE[k]
    for j, row in enumerate(who):
        for i, ch in enumerate(row):
            if ch in colors:
                art[(i - 2, j - 12 - (1 if up else 0))] = colors[ch]
    if up:
        for dy in range(4):
            art[(-4, -9 - dy)] = skin
            art[(4, -9 - dy)] = skin
    for j, row in enumerate(CAR):
        for i, ch in enumerate(row):
            c = {"R": base, "H": hi, "D": dark, "K": "#1C0F30"}.get(ch)
            if c:
                art[(i - 6, j - 7)] = c
    return art


def put_rotated(p, art, at, u):
    """Draw `art` standing on the track at `at`, whose direction is u."""
    cx, cy = at
    seen = {}
    for y in range(math.floor(cy) - 17, math.ceil(cy) + 18):
        for x in range(math.floor(cx) - 17, math.ceil(cx) + 18):
            dx, dy = x - cx, y - cy
            a, b = dx * u[0] + dy * u[1], -dx * u[1] + dy * u[0]
            c = art.get((math.floor(a + 0.5), math.floor(b + 0.5)))
            if c:
                seen[(x, y)] = c
    for x, y in list(seen):
        for d in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            q = (x + d[0], y + d[1])
            if q not in seen:
                p.put(*q, "#1C0F30")
    for q, c in seen.items():
        p.put(*q, c)


def frames():
    out = []
    for f in range(N):
        x0 = cam(f)
        c, info = track(f)
        s = ride_at(f)

        posts, rail, ties, dots, train, h = Px(), Px(), Px(), Px(), Px(), Px()
        low = {}
        pts = walk(c.chain())
        for x, y in pts:
            low[round(x)] = max(low.get(round(x), 0), y)
        for wx in range(0, W * 4, 14):
            x = round(wx - W - x0)
            if 0 <= x < 128 and x in low:
                y = round(low[x])
                posts.rect(x, y, x, GROUND - 1, "#5A2F78")
                if GROUND - y > 22:
                    for j in range(min(14, GROUND - y - 4)):  # a brace
                        posts.put(x + j, y + 3 + j, "#4A2566")

        # The rail: the curve itself, over a wider dark one, with ties on its inner side.
        chain = c.chain()
        rail.curve(chain, "#1C0F30", 5)
        rail.curve(chain, "#FFF1D6", 3)
        rail.curve([(x, y + 0.9) for x, y in chain], "#E58AA0", 1)

        # Ahead of the train only: behind it the curve is done.
        handles(dots, c, grows=False, green=False, beyond=TRAIN + 30)

        for k in (2, 1, 0):
            at, u = ride(s + 16 * (1 - k))
            down = u[1] > 0.25 or u[0] < 0
            put_rotated(train, car_art(k, down), (at[0] - x0, at[1] - 1.5), u)

        (hx, hy), press = hand_at(f)
        hand(h, hx, hy, down=press, cuff="#3FB8FF")

        title = Px()
        title.text("latin_pixellari", "Curve tool", 64, 4, "#FFFFFF", align="center", outline="#1C0F30", shadow=(1, 1, "#FF4D6D"))
        soon = Px()
        soon.text("vexed_everyday_typical", "coming soon to Makapix", 64, 118, "#FFE9A8", align="center")
        out.append((MS, [
            ("Sky", SKY_L), ("Stars", stars(f)), ("Sun", SUN),
            ("Far hills", ridge(f * 84 / N, 84, [84, 72, 80, 66], "#8A3A80", "#B85088")),
            ("Near hills", ridge(f * 168 / N, 84, [100, 88, 96, 84, 98, 90], "#552A6C", "#7A3C86")),
            ("Fairground", fair(x0)), ("Ground", ground(x0)), ("Posts", posts), ("Track", rail),
            ("Train", train), ("Points", dots), ("Hand", h), ("Title", title), ("Coming soon", soon),
        ]))
    return out
