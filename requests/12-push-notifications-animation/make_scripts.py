"""Request 12: write the action scripts of the four push-notification animations.

    python make_scripts.py            # writes the four .txt scripts
    python make_scripts.py --preview  # also writes preview-*.png contact sheets (needs Pillow)

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run pocket-buzz.txt       save:push-pocket-buzz.mkpx        assert.roundtrip   # 64 x 64
    mkpx run screen-to-screen.txt  save:push-screen-to-screen.mkpx   assert.roundtrip   # 128 x 128
    mkpx run ringing-bell.txt      save:push-ringing-bell.mkpx       assert.roundtrip   # 64 x 64
    mkpx run while-away.txt        save:push-while-you-were-away.mkpx assert.roundtrip  # 64 x 64

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel (rectangle selections, one `FillSelection` per rectangle of one color).
All four loops are seamless: the frame after the last one is the first one.
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, k):
    k = max(0.0, min(1.0, k))
    return "#%02X%02X%02X" % tuple(round(p + (q - p) * k) for p, q in zip(hex_rgb(a), hex_rgb(b)))


class Px(dict):
    """One layer: a {(x, y): '#RRGGBB'} map of a size x size canvas."""

    def __init__(self, size):
        super().__init__()
        self.size = size

    def put(self, x, y, c):
        x, y = int(x), int(y)
        if 0 <= x < self.size and 0 <= y < self.size:
            self[(x, y)] = c
        return self

    def cut(self, x, y):
        self.pop((int(x), int(y)), None)
        return self

    def rect(self, x0, y0, x1, y1, c):
        for y in range(int(y0), int(y1) + 1):
            for x in range(int(x0), int(x1) + 1):
                self.put(x, y, c)
        return self

    def rrect(self, x0, y0, x1, y1, c):
        """A rectangle with its four corner pixels cut."""
        self.rect(x0, y0, x1, y1, c)
        for x, y in ((x0, y0), (x1, y0), (x0, y1), (x1, y1)):
            self.cut(x, y)
        return self

    def border(self, x0, y0, x1, y1, c):
        return self.rect(x0, y0, x1, y0, c).rect(x0, y1, x1, y1, c).rect(x0, y0, x0, y1, c).rect(x1, y0, x1, y1, c)

    def disc(self, cx, cy, r, c):
        for y in range(math.floor(cy - r) - 1, math.ceil(cy + r) + 2):
            for x in range(math.floor(cx - r) - 1, math.ceil(cx + r) + 2):
                if math.hypot(x - cx, y - cy) <= r:
                    self.put(x, y, c)
        return self

    def ring(self, cx, cy, r, c, w=0.5):
        for y in range(math.floor(cy - r) - 2, math.ceil(cy + r) + 3):
            for x in range(math.floor(cx - r) - 2, math.ceil(cx + r) + 3):
                if abs(math.hypot(x - cx, y - cy) - r) <= w:
                    self.put(x, y, c)
        return self

    def line(self, x0, y0, x1, y1, c, w=1.0):
        if w <= 1.0:
            n = max(abs(round(x1) - round(x0)), abs(round(y1) - round(y0)), 1)
            for i in range(n + 1):
                self.put(round(x0 + (x1 - x0) * i / n), round(y0 + (y1 - y0) * i / n), c)
            return self
        r = w / 2
        dx, dy = x1 - x0, y1 - y0
        ll = dx * dx + dy * dy or 1
        for y in range(math.floor(min(y0, y1) - r) - 1, math.ceil(max(y0, y1) + r) + 2):
            for x in range(math.floor(min(x0, x1) - r) - 1, math.ceil(max(x0, x1) + r) + 2):
                t = max(0, min(1, ((x - x0) * dx + (y - y0) * dy) / ll))
                if math.hypot(x - (x0 + t * dx), y - (y0 + t * dy)) <= r:
                    self.put(x, y, c)
        return self

    def art(self, x, y, rows, colors, flip=False):
        """Stamp character art: each character maps to a color in `colors`; others are empty."""
        for j, row in enumerate(rows):
            if flip:
                row = row[::-1]
            for i, ch in enumerate(row):
                if ch in colors:
                    self.put(x + i, y + j, colors[ch])
        return self

    def stamp(self, other, dx=0, dy=0, clip=None):
        for (x, y), c in other.items():
            x, y = x + dx, y + dy
            if clip is None or (clip[0] <= x <= clip[2] and clip[1] <= y <= clip[3]):
                self.put(x, y, c)
        return self

    def outline(self, c):
        """Add a one-pixel border of color `c` around everything on the layer."""
        edge = set()
        for (x, y) in self:
            for d in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                q = (x + d[0], y + d[1])
                if q not in self:
                    edge.add(q)
        for x, y in edge:
            self.put(x, y, c)
        return self

    def tint(self, c, k):
        for q in list(self):
            self[q] = mix(self[q], c, k)
        return self

    def sieve(self):
        """Drop every other pixel (a checker), for something fading out."""
        for (x, y) in list(self):
            if (x + y) % 2:
                del self[(x, y)]
        return self


def runs(pix):
    rows = {}
    for (x, y), c in pix.items():
        rows.setdefault(y, []).append(x)
    out = []
    for y in sorted(rows):
        xs = sorted(rows[y])
        s = xs[0]
        for i, x in enumerate(xs):
            last = i + 1 == len(xs)
            if last or xs[i + 1] != x + 1 or pix[(xs[i + 1], y)] != pix[(s, y)]:
                out.append((s, y, x, pix[(s, y)]))
                if not last:
                    s = xs[i + 1]
    return out


def rects(pix):
    """A pixel map as (x0, y0, x1, y1, color) rectangles: runs that repeat down rows are merged."""
    out, open_ = [], {}
    for x0, y, x1, c in runs(pix):
        key = (x0, x1, c)
        if key in open_ and open_[key][1] == y - 1:
            open_[key][1] = y
        else:
            if key in open_:
                out.append((x0, open_[key][0], x1, open_[key][1], c))
            open_[key] = [y, y]
    out += [(x0, a, x1, b, c) for (x0, x1, c), (a, b) in open_.items()]
    return sorted(out, key=lambda q: (q[4], q[1], q[0]))


def write_script(title, size, frames):
    """frames: list of (duration_ms, [(layer name, Px), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 12, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
    out.append(f"NewDocument({size}, {size})")
    out.append("SetAA(false)")
    for f, (dur, stack) in enumerate(frames):
        stack = [(n, l) for n, l in stack if l]
        if f:
            out.append("AddFrame()")
        out.append(f"SetActiveFrame({f}); SetFrameDuration({f},{dur})")
        for _ in stack[1:]:
            out.append("AddLayer()")
        for i, (name, _) in enumerate(stack):
            out.append(f"RenameLayer({i}, {name})")
        for i, (_, layer) in enumerate(stack):
            out.append(f"SetActiveLayer({i})")
            out.append("SelectTool(SelectRect)")
            color = None
            for x0, y0, x1, y1, c in rects(layer):
                if c != color:
                    out.append(f"SetPrimaryColor({c}FF)")
                    color = c
                out.append(f"Stroke([({x0},{y0}),({x1},{y1})]); FillSelection(); SelectNone()")
    return "\n".join(out) + "\n"


# =============================================================================================
# Shared art: the notification icons, avatars, the two small artworks, a phone, a finger.

HEART, BOLT, BUBBLE, FOLLOW, BELL = "#FF4D5E", "#FFD23F", "#35C8F5", "#6FE08A", "#FFC83D"
INK = "#10131A"
WHITE = "#FFFFFF"

ICON7 = {
    "heart": [".XX.XX.", "XXXXXXX", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."],
    "bolt": ["...XXX.", "..XXX..", ".XXX...", "XXXXXX.", "..XXX..", ".XXX...", ".X....."],
    "bubble": [".XXXXX.", "XXXXXXX", "XoXoXoX", "XXXXXXX", ".XXXXX.", ".XX....", ".X....."],
    "follow": [".XX....", ".XX..+.", "....+++", "XXXX.+.", "XXXX...", "XXXX...", "......."],
    "bell": ["...X...", "..XXX..", ".XXXXX.", ".XXXXX.", ".XXXXX.", "XXXXXXX", "...o..."],
}
ICON5 = {
    "heart": [".X.X.", "XXXXX", "XXXXX", ".XXX.", "..X.."],
    "bolt": ["..XX.", ".XX..", "XXXX.", "..XX.", ".XX.."],
    "bubble": ["XXXXX", "XXXXX", "XXXXX", ".XX..", ".X..."],
    "follow": ["XX...", "XX.+.", "..+++", "XXX+.", "XXX.."],
}
ICON_COLOR = {"heart": HEART, "bolt": BOLT, "bubble": BUBBLE, "follow": FOLLOW, "bell": BELL}


def icon(layer, kind, x, y, big=True, color=None, accent=None):
    c = color or ICON_COLOR[kind]
    rows = (ICON7 if big else ICON5)[kind]
    second = accent or {"bubble": WHITE, "follow": WHITE, "bell": "#B8741A"}.get(kind, c)
    return layer.art(x, y, rows, {"X": c, "o": second, "+": second})


def sunset(layer, x, y, s):
    """Artwork A: a sun going down behind hills."""
    hz = round(s * 0.64)
    for j in range(s):
        for i in range(s):
            if j < hz:
                c = mix("#4A2C7A", "#FF9A4D", (j / hz) ** 1.3)
                if math.hypot(i + 0.5 - s * 0.5, j + 0.5 - s * 0.62) <= s * 0.24:
                    c = "#FFE27A"
            else:
                hill = hz + s * 0.10 * (1 + math.sin(i / s * 7.0 + 1.0)) * 0.5
                c = "#3A2A66" if j < hill else "#231A3F"
                if j >= hill and (j - hz) % 3 == 1 and abs(i + 0.5 - s * 0.5) < s * 0.16:
                    c = "#FF9A4D"
            layer.put(x + i, y + j, c)
    return layer


def sailboat(layer, x, y, s):
    """Artwork B: a small boat under sail."""
    sea = round(s * 0.70)
    for j in range(s):
        for i in range(s):
            if j < sea:
                c = mix("#59C3EE", "#D5F4FF", j / sea)
                if math.hypot(i + 0.5 - s * 0.2, j + 0.5 - s * 0.2) <= s * 0.11:
                    c = "#FFE27A"
            else:
                c = "#2460B8" if ((j - sea) % 3 != 1 or (i + j) % 4 < 2) else "#5C9BE8"
            layer.put(x + i, y + j, c)
    mx = x + round(s * 0.5)
    top, base = y + round(s * 0.14), y + sea
    for j in range(top, base - round(s * 0.10)):
        layer.put(mx, j, "#5A3A22")
        w = round((j - top) * 0.62)
        for i in range(1, w + 1):
            layer.put(mx + i, j, WHITE if i < w else "#D0D8E8")
        w2 = round((j - top - s * 0.12) * 0.34)
        for i in range(1, w2 + 1):
            layer.put(mx - 1 - i, j, "#FF6B5E")
    hull_t = base - round(s * 0.10)
    for j in range(hull_t, base + 1):
        inset = (j - hull_t)
        layer.rect(x + round(s * 0.22) + inset, j, x + round(s * 0.80) - inset, j, "#8A4B2A" if j > hull_t else "#C27A4A")
    return layer


def avatar(layer, cx, cy, r, color):
    layer.disc(cx, cy, r, color)
    if r >= 3:
        layer.put(cx - 1.5, cy - 0.5, INK).put(cx + 1.5, cy - 0.5, INK)
    return layer


def finger(size, tx, ty, fx, fy, w):
    """A pointing finger whose tip is at (tx, ty), coming from (fx, fy)."""
    f = Px(size)
    f.line(fx, fy, tx, ty, "#F2C49A", w)
    d = math.hypot(tx - fx, ty - fy) or 1
    ux, uy = (tx - fx) / d, (ty - fy) / d
    f.line(tx - ux * w * 0.1, ty - uy * w * 0.1, tx + ux * 0.3, ty + uy * 0.3, "#FFE6CF", max(1.0, w * 0.5))
    return f.outline("#6B3F22")


def tap_ring(size, x, y, r):
    return Px(size).ring(x, y, r, WHITE, 0.6)


# =============================================================================================
# 1. Pocket buzz (64 x 64)

P = 64
PB_SCREEN = (19, 8, 44, 55)
BODY, BODY_EDGE = "#0B0D12", "#454E60"
DARK_SCREEN = "#05070A"
PAGE_BG, PAGE_BAR = "#12151B", "#1C2129"
BANNER_BG = "#F2F4F8"
KIND_AVATAR = {"bolt": "#FF8A5C", "bubble": "#B58CFF", "follow": "#4FD0C0"}


def pb_backdrop(lit):
    b = Px(P).rect(0, 0, 63, 63, "#1B2142")
    for y in range(P):
        for x in range(P):
            d = math.hypot(x - 31.5, y - 31.5)
            if d < 30:
                b.put(x, y, mix("#2B3568" if not lit else "#3D4E9A", "#1B2142", (d / 30) ** 1.5))
    b.rect(0, 58, 63, 63, "#141833")
    return b


def pb_phone():
    L = Px(P).rect(17, 4, 46, 59, BODY)
    L.border(17, 4, 46, 59, BODY_EDGE)
    for x, y in ((17, 4), (46, 4), (17, 59), (46, 59)):
        L.cut(x, y)
    for x, y in ((18, 5), (45, 5), (18, 58), (45, 58)):
        L.put(x, y, BODY_EDGE)
    L.rect(29, 6, 34, 6, BODY_EDGE)
    return L


def pb_lock():
    x0, y0, x1, y1 = PB_SCREEN
    L = Px(P)
    for y in range(y0, y1 + 1):
        L.rect(x0, y, x1, y, mix("#27306B", "#5B3C8C", (y - y0) / (y1 - y0)))
    L.rect(40, 9, 41, 9, "#C9D2F0").put(43, 9, "#C9D2F0")
    L.rect(27, 53, 36, 53, "#C9D2F0")
    return L


def pb_banner(kind, y):
    """One 24 x 9 notification banner whose top edge is at y, clipped to the screen."""
    b = Px(P).rrect(20, y, 43, y + 8, BANNER_BG)
    avatar(b, 24, y + 4, 2.5, KIND_AVATAR[kind])
    icon(b, {"bolt": "bolt", "bubble": "bubble", "follow": "follow"}[kind], 28, y + 2, big=False,
         color={"bolt": "#E89B00", "bubble": "#1B9BD0", "follow": "#2FA85A"}[kind], accent="#2FA85A")
    b.rect(35, y + 2, 41, y + 2, "#4A5368").rect(35, y + 4, 40, y + 4, "#A3ABBD").rect(35, y + 6, 38, y + 6, "#A3ABBD")
    return Px(P).stamp(b, clip=PB_SCREEN)


def pb_page(hl):
    """The artwork page the tap opens; `hl` (0..1) lights the row of the new comment."""
    x0, y0, x1, y1 = PB_SCREEN
    L = Px(P).rect(x0, y0, x1, y1, PAGE_BG)
    L.rect(x0, y0, x1, y0 + 3, PAGE_BAR).rect(21, 10, 23, 10, "#C9D2F0").put(21, 9, "#C9D2F0").put(21, 11, "#C9D2F0")
    art = Px(P)
    sunset(art, 21, 13, 22)
    chips = Px(P)
    chips.rrect(21, 37, 29, 43, "#FF5CA8")
    icon(chips, "bolt", 23, 38, big=False, color=WHITE)
    chips.rrect(31, 37, 39, 43, "#232A36")
    icon(chips, "heart", 33, 38, big=False, color="#8A93A6")
    rows = Px(P)
    rows.rect(x0, 46, x1, 54, mix(PAGE_BG, "#3A4E8C", hl))
    avatar(rows, 23, 50, 2.5, KIND_AVATAR["bubble"])
    rows.rect(27, 48, 40, 48, "#DDE3F0").rect(27, 50, 37, 50, "#8A93A6").rect(27, 52, 33, 52, "#8A93A6")
    return L, art, chips, rows


def pocket_buzz():
    steps = []

    def add(dur, **kw):
        steps.append(dict(dur=dur, **kw))

    add(800)
    banners = []
    for kind in ("bolt", "bubble", "follow"):
        old = [(k, y) for k, y in banners]
        for j, (dx, ny, shift) in enumerate(((-1, 3, 3), (1, 8, 7), (-1, 12, 10), (0, 11, 10))):
            add(80, dx=dx, lit=True, banners=[(kind, ny)] + [(k, y + shift) for k, y in old], buzz=j < 3)
        banners = [(kind, 11)] + [(k, y + 10) for k, y in old]
        add(520, lit=True, banners=list(banners))
    for tip in ((56, 60), (48, 44), (41, 31)):
        add(90, lit=True, banners=list(banners), tip=tip)
    add(150, lit=True, banners=list(banners), tip=(39, 28), tap=3)
    add(90, lit=True, banners=list(banners), tip=(39, 28), tap=5, grow=0.34)
    add(90, lit=True, tip=(42, 34), grow=0.72)
    add(110, page=1.0, tip=(50, 48))
    add(320, page=1.0)
    add(320, page=0.5)
    add(900, page=0.0)
    add(120, page=0.0, dim=0.4)
    add(120, page=0.0, dim=0.75)

    frames = []
    phone = pb_phone()
    for s in steps:
        dx = s.get("dx", 0)
        lit = s.get("lit") or "page" in s
        sh = lambda L: Px(P).stamp(L, dx, 0)
        x0, y0, x1, y1 = PB_SCREEN
        screen = pb_lock() if s.get("lit") else Px(P).rect(x0, y0, x1, y1, DARK_SCREEN).line(36, 9, 43, 16, "#0B0F16")
        stack = [("Backdrop", pb_backdrop(lit and not s.get("dim"))), ("Phone", sh(phone)), ("Screen", sh(screen))]
        names = {"bolt": "Reaction banner", "bubble": "Comment banner", "follow": "Follower banner"}
        for kind, y in reversed(s.get("banners", [])):
            stack.append((names[kind], sh(pb_banner(kind, y))))
        if "grow" in s:
            g = s["grow"]
            a, b = (20, 21, 43, 29), PB_SCREEN
            r = [round(p + (q - p) * g) for p, q in zip(a, b)]
            stack.append(("Opening", Px(P).rect(*r, mix(BANNER_BG, PAGE_BG, g))))
        if "page" in s:
            page, art, chips, rows = pb_page(s["page"])
            d = s.get("dim", 0)
            for name, L in (("Artwork page", page), ("Artwork", art), ("Reactions", chips), ("New comment", rows)):
                stack.append((name, L.tint(DARK_SCREEN, d) if d else L))
        if s.get("buzz"):
            z = Px(P)
            for side in (-1, 1):
                cx = 31.5 + side * 19.5
                for k, (o, h) in enumerate(((0, 4), (3, 7))):
                    if k == 0 or dx:
                        x = round(cx + side * o)
                        z.rect(x, 31 - h, x, 31 + h, "#FFE27A")
                        z.put(x - side, 31 - h - 1, "#FFE27A").put(x - side, 31 + h + 1, "#FFE27A")
            stack.append(("Buzz", z))
        if s.get("tap"):
            stack.append(("Tap", tap_ring(P, s["tip"][0] - 2, s["tip"][1] - 2, s["tap"])))
        if "tip" in s:
            stack.append(("Finger", finger(P, s["tip"][0], s["tip"][1], 62, 74, 5.5)))
        frames.append((s["dur"], stack))
    return P, frames


# =============================================================================================
# 2. From their screen to yours (128 x 128)

S = 128
L_SCREEN = (9, 26, 46, 107)
R_SCREEN = (81, 26, 118, 107)
L_VIEW = (9, 32, 46, 95)
FAN = "#4FD0C0"  # the member who reacts and comments


def ss_backdrop(f):
    b = Px(S)
    for y in range(S):
        b.rect(0, y, S - 1, y, mix("#101530", "#27306A", y / (S - 1)))
    rnd = random.Random(12)
    for i in range(46):
        x, y = rnd.randrange(S), rnd.randrange(S)
        if (f + i) % 5:
            b.put(x, y, "#C9D2F0" if i % 3 else "#7E8BC4")
    return b


def ss_arc(u):
    return 28 + 72 * u, 19 - 4 * 13 * u * (1 - u)


def ss_path():
    p = Px(S)
    for i in range(0, 37):
        if i % 2 == 0:
            x, y = ss_arc(i / 36)
            p.put(round(x), round(y), "#46508A")
    return p


def ss_phone(x0):
    L = Px(S).rect(x0, 20, x0 + 43, 113, BODY)
    L.border(x0, 20, x0 + 43, 113, BODY_EDGE).border(x0 + 1, 21, x0 + 42, 112, BODY_EDGE)
    for x, y in ((x0, 20), (x0 + 43, 20), (x0, 113), (x0 + 43, 113), (x0 + 1, 20), (x0, 21), (x0 + 42, 20),
                 (x0 + 43, 21), (x0, 112), (x0 + 1, 113), (x0 + 43, 112), (x0 + 42, 113)):
        L.cut(x, y)
    L.rect(x0 + 17, 23, x0 + 26, 23, BODY_EDGE)
    return L


def ss_post(which, top, lit, comment):
    """One post of the feed: artwork, reaction chips, a comment row. Returns (art, chips, rows)."""
    art, chips, rows = Px(S), Px(S), Px(S)
    (sunset if which == "A" else sailboat)(art, 11, top + 2, 34)
    for i, kind in enumerate(("bolt", "heart", "bell")):
        x = 11 + i * 12
        on = lit and kind == "bolt"
        chips.rrect(x, top + 39, x + 9, top + 47, "#FF5CA8" if on else "#232A36")
        if kind == "bell":
            chips.art(x + 2, top + 41, ["..X..", ".XXX.", "XX.XX", ".XXX.", "..X.."], {"X": "#8A93A6"})
        else:
            icon(chips, kind, x + (1 if kind == "bolt" else 1), top + 40, color=WHITE if on else "#8A93A6")
    if which == "A" or comment:
        rows.rrect(11, top + 51, 44, top + 60, "#2A3550" if comment else "#1A1F29")
        avatar(rows, 15.5, top + 55.5, 3, FAN if comment else "#8C7BD8")
        rows.rect(21, top + 53, 40, top + 53, "#DDE3F0").rect(21, top + 55, 36, top + 55, "#8A93A6").rect(21, top + 57, 30, top + 57, "#8A93A6")
    return art, chips, rows


def ss_left(a, b, off, lit, comment, typed):
    """The fan's phone: post `a` scrolled up by `off` pixels with post `b` coming in below it."""
    x0, y0, x1, y1 = L_SCREEN
    screen = Px(S).rect(x0, y0, x1, y1, PAGE_BG).rect(x0, y0, x1, y0 + 5, PAGE_BAR)
    screen.rect(12, 28, 16, 28, "#C9D2F0").put(12, 27, "#C9D2F0").put(12, 29, "#C9D2F0")
    avatar(screen, 41.5, 28.5, 2, FAN)
    art, chips, rows = Px(S), Px(S), Px(S)
    for which, top, l, c in ((a, 32 - off, lit, comment), (b, 32 - off + 64, False, False)):
        if which and top < 96:
            pa, pc, pr = ss_post(which, top, l, c)
            art.stamp(pa, clip=L_VIEW)
            chips.stamp(pc, clip=L_VIEW)
            rows.stamp(pr, clip=L_VIEW)
    field = Px(S).rect(x0, 96, x1, y1, PAGE_BAR).rrect(11, 98, 37, 105, "#0C0F14")
    for i in range(typed):
        field.rect(14 + i * 4, 101, 15 + i * 4, 102, "#DDE3F0")
    field.art(40, 99, ["X....", "XXX..", "XXXXX", "XXX..", "X...."], {"X": FAN if typed else "#4A5368"})
    return screen, art, chips, rows, field


def ss_right(lit, banner, dimk):
    """The artist's phone: asleep, or lit with a banner ((kind, y) or None)."""
    x0, y0, x1, y1 = R_SCREEN
    L = Px(S)
    if not lit:
        return L.rect(x0, y0, x1, y1, DARK_SCREEN).line(108, 28, 116, 36, "#0B0F16"), Px(S)
    for y in range(y0, y1 + 1):
        L.rect(x0, y, x1, y, mix("#27306B", "#5B3C8C", (y - y0) / (y1 - y0)))
    L.rect(110, 28, 112, 28, "#C9D2F0").rect(114, 28, 115, 28, "#C9D2F0").rect(93, 104, 106, 104, "#C9D2F0")
    B = Px(S)
    if banner:
        kind, y = banner
        b = Px(S).rrect(83, y, 116, y + 14, BANNER_BG)
        avatar(b, 90, y + 7, 4, FAN)
        icon(b, kind, 97, y + 4, color={"bolt": "#E89B00", "bubble": "#1B9BD0"}[kind])
        b.rect(106, y + 4, 113, y + 4, "#4A5368").rect(106, y + 7, 112, y + 7, "#A3ABBD").rect(106, y + 10, 110, y + 10, "#A3ABBD")
        B.stamp(b, clip=R_SCREEN)
    if dimk:
        L.tint(DARK_SCREEN, dimk)
        B.tint(DARK_SCREEN, dimk)
    return L, B


def ss_buzz(dx, strong):
    z = Px(S)
    for side in (-1, 1):
        cx = 99.5 + side * 24.5
        for k, (o, h) in enumerate(((0, 8), (3, 13))):
            if k == 0 or strong:
                x = round(cx + side * o)
                z.rect(x, 66 - h, x, 66 + h, "#FFE27A")
                z.rect(x - side, 66 - h - 2, x - side, 66 - h - 1, "#FFE27A").rect(x - side, 66 + h + 1, x - side, 66 + h + 2, "#FFE27A")
    return z


def screen_to_screen():
    steps = []

    def add(dur, **kw):
        steps.append(dict(dur=dur, **kw))

    def half(a, b, kind, target, press):
        """One exchange on post `a`, then the feed scrolls on to post `b`."""
        st = dict(a=a)
        add(600, **st)
        for tip in ((10, 118), ((target[0] + 2), (target[1] + 22))):
            add(90, tip=tip, **st)
        add(140, tip=target, tap=4, **st)
        if kind == "bolt":
            st["lit"] = True
            add(110, tip=target, tap=7, **st)
        else:
            for n in (1, 2, 3):
                add(130, typed=n, tip=(target[0] - 2, target[1] + 6), **st)
            add(140, typed=3, tip=(42, 103), tap=4, **st)
            st["comment"] = True
            add(110, tip=(42, 103), tap=7, **st)
        for i in range(7):
            add(80, fly=(kind, i / 6), tip=(8 - i * 6, 112 + i * 6) if i < 2 else None, **st)
        for j, (dx, y) in enumerate(((-1, 18), (1, 26), (-1, 33), (0, 32))):
            add(80, rdx=dx, rlit=True, banner=(kind, y), buzz=j < 3, **st)
        add(280, rlit=True, banner=(kind, 32), glow=True, **st)
        add(620, rlit=True, banner=(kind, 32), **st)
        for off, dk in ((21, 0.35), (43, 0.7), (58, 0.9)):
            add(90, b=b, off=off, rlit=True, banner=(kind, 32), rdim=dk, **st)

    half("A", "B", "bolt", (16, 76), None)
    half("B", "A", "bubble", (24, 102), None)

    frames = []
    lphone, rphone, path = ss_phone(6), ss_phone(78), ss_path()
    for f, s in enumerate(steps):
        screen, art, chips, rows, field = ss_left(s["a"], s.get("b"), s.get("off", 0), s.get("lit"), s.get("comment"), s.get("typed", 0))
        rdx = s.get("rdx", 0)
        rs, rb = ss_right(s.get("rlit"), s.get("banner"), s.get("rdim", 0))
        sh = lambda L: Px(S).stamp(L, rdx, 0)
        stack = [("Night sky", ss_backdrop(f)), ("Path", path), ("Fan's phone", lphone), ("Feed", screen),
                 ("Artwork", art), ("Reactions", chips), ("Comments", rows), ("Comment field", field),
                 ("Artist's phone", sh(rphone)), ("Lock screen", sh(rs)), ("Banner", sh(rb))]
        if s.get("glow"):
            g = Px(S)
            for x, y in ((74, 40), (125, 44), (73, 92), (124, 88)):
                g.rect(x - 1, y, x + 1, y, "#FFE27A").rect(x, y - 1, x, y + 1, "#FFE27A")
            stack.append(("Sparkles", g))
        if "fly" in s:
            kind, u = s["fly"]
            trail = Px(S)
            for k in (1, 2, 3):
                uu = u - k * 0.07
                if uu > 0:
                    x, y = ss_arc(uu)
                    trail.disc(x, y, 1.6 - k * 0.4, mix(ICON_COLOR[kind], "#27306A", k * 0.22))
            x, y = ss_arc(u)
            spark = Px(S)
            icon(spark, kind, round(x) - 3, round(y) - 3)
            spark.outline(INK)
            stack += [("Trail", trail), ("Spark", spark)]
        if s.get("buzz"):
            stack.append(("Buzz", ss_buzz(rdx, True)))
        if s.get("tap"):
            stack.append(("Tap", tap_ring(S, s["tip"][0] - 2, s["tip"][1] - 3, s["tap"])))
        if s.get("tip"):
            stack.append(("Finger", finger(S, s["tip"][0], s["tip"][1], -6, 140, 8)))
        frames.append((s["dur"], stack))
    return S, frames


# =============================================================================================
# 3. Ringing bell (64 x 64)

B = 64
PIVOT = (31.5, 9.5)
DIGITS = {
    1: [".X.", "XX.", ".X.", ".X.", "XXX"],
    2: ["XX.", "..X", ".X.", "X..", "XXX"],
    3: ["XX.", "..X", ".X.", "..X", "XX."],
    4: ["X.X", "X.X", "XXX", "..X", "..X"],
}


def bell_half_width(ly):
    if 4 <= ly <= 24:
        return 5 + 7 * ((ly - 4) / 20) ** 0.6
    if 24 < ly <= 30:
        return 12 + (ly - 24) * 1.2
    if 30 < ly <= 33:
        return 20
    return None


def bell_layers(ang, clap):
    bell, clapper = Px(B), Px(B)
    ca, sa = math.cos(ang), math.sin(ang)
    cc, cs = math.cos(clap), math.sin(clap)
    for y in range(B):
        for x in range(B):
            dx, dy = x - PIVOT[0], y - PIVOT[1]
            lx, ly = dx * ca + dy * sa, -dx * sa + dy * ca
            w = bell_half_width(ly)
            if w is not None and abs(lx) <= w:
                k = lx / w
                c = "#FFC83D"
                if ly > 30:
                    c = "#C9801A" if k < 0.5 else "#9A5E12"
                elif k < -0.55:
                    c = "#FFE99A"
                elif k < -0.35:
                    c = "#FFDA66"
                elif k > 0.55:
                    c = "#D9931E"
                bell.put(x, y, c)
            elif abs(math.hypot(lx, ly - 1.5) - 2.2) <= 0.9 and ly < 4:
                bell.put(x, y, "#C9801A")
            qx, qy = dx * cc + dy * cs, -dx * cs + dy * cc
            if math.hypot(qx, qy - 36) <= 3.3:
                clapper.put(x, y, "#9A5E12" if qx > 1 else "#C9801A")
    return bell.outline("#4A2A0C"), clapper.outline("#4A2A0C")


def bell_backdrop(f, n):
    b, rays = Px(B).rect(0, 0, 63, 63, "#2A1E4A"), Px(B)
    rot = (math.pi / 4) * f / n
    for y in range(B):
        for x in range(B):
            th = math.atan2(y - 26.5, x - 31.5) + rot
            if int(math.floor(th / (math.pi / 8))) % 2 == 0:
                rays.put(x, y, "#35275C")
    return b, rays


def ringing_bell():
    n, cyc = 40, 8
    # Each icon: the frame it leaves the bell on, where it starts, where it ends.
    spawn = {"heart": (2, ((20, 17), (7, 8))), "bolt": (10, ((46, 45), (55, 56))),
             "bubble": (18, ((17, 45), (8, 56))), "follow": (26, ((20, 17), (7, 8)))}
    names = {"heart": "Heart", "bolt": "Bolt", "bubble": "Comment", "follow": "Follower"}
    frames = []
    for f in range(n):
        ph = 2 * math.pi * f / cyc
        ang = math.radians(15) * math.sin(ph)
        clap = math.radians(24) * math.sin(ph - 1.1)
        back, rays = bell_backdrop(f, n)
        bell, clapper = bell_layers(ang, clap)
        lines = Px(B)
        s = math.sin(ph)
        if abs(s) > 0.6:
            side = -1 if s > 0 else 1  # the bell's mouth swings to the opposite side of the angle
            cx = 31.5 + side * 25
            for o, h in ((0, 5), (3, 8)):
                x = round(cx + side * o)
                lines.rect(x, 34 - h, x, 34 + h, "#FFE27A")
                lines.put(x - side, 34 - h - 1, "#FFE27A").put(x - side, 34 + h + 1, "#FFE27A")
        stack = [("Backdrop", back), ("Rays", rays), ("Ring lines", lines), ("Clapper", clapper), ("Bell", bell)]
        for kind, (t0, ((ax, ay), (bx, by))) in spawn.items():
            age = f - t0
            if 0 <= age < 12:
                e = 1 - (1 - age / 11) ** 2
                cx, cy = ax + (bx - ax) * e, ay + (by - ay) * e
                L = Px(B)
                if age == 0:
                    icon(L, kind, round(cx) - 2, round(cy) - 2, big=False)
                else:
                    icon(L, kind, round(cx) - 3, round(cy) - 3)
                L.outline(INK)
                if age >= 10:
                    L.sieve()
                stack.append((names[kind], L))
        count = sum(1 for t0, _ in spawn.values() if f >= t0 + 2)
        if count and f < n - 1:
            fresh = any(f == t0 + 2 for t0, _ in spawn.values())
            r = 7.2 if fresh else 5.6
            if f == n - 3:
                r = 4.2
            if f == n - 2:
                r = 2.2
            badge = Px(B).disc(50.5, 13.5, r, "#FF3B4E")
            if r > 5:
                badge.art(49, 11, DIGITS[count], {"X": WHITE})
            badge.outline("#5A0F1C")
            stack.append(("Badge", badge))
        frames.append((70, stack))
    return B, frames


# =============================================================================================
# 4. While you were away (64 x 64)

W = 64
FLOOR_Y = 50
HAIR, SKIN, SHIRT, PANTS, SHOE = "#2FB5A8", "#F2C49A", "#FFC83D", "#3A4E8C", "#231A3F"
HEAD = ["..HHHH..", ".HHHHHH.", ".HHSSSS.", ".HSSESE.", ".HSSSSS.", "..SSSS.."]
TORSO = ["..TTTT..", ".TTTTTT.", ".TTTTTT.", ".TTTTTT."]
LEGS = {
    "stand": ["..PPPP..", "..PPPP..", "..P..P..", "..P..P..", "..BB.BB."],
    "walk1": ["..PPPP..", ".PP..PP.", ".P....P.", ".P....P.", ".BB...BB"],
    "walk2": ["..PPPP..", "...PP...", "...PP...", "...PP...", "...BBB.."],
    "sit": ["..PPPPPP", "..PPPPPP", "......PP", "......PP", "......BBB"],
}


def artist(x, pose, facing, eyes=True, smile=False, hop=0):
    """The artist, 8 wide and 15 tall, feet on the floor; x is the sprite's left edge."""
    L = Px(W)
    top = FLOOR_Y - 15 - hop
    colors = {"H": HAIR, "S": SKIN, "E": INK if eyes else "#C98E66", "T": SHIRT, "P": PANTS, "B": SHOE}
    flip = facing < 0
    L.art(x, top, HEAD, colors, flip)
    L.art(x, top + 6, TORSO, colors, flip)
    legs = LEGS[pose]
    L.art(x - (1 if flip and pose == "sit" else 0), top + 10, legs, colors, flip)
    if smile:
        mx = x + (2 if flip else 4)
        L.rect(mx, top + 5, mx + 1, top + 5, "#B5483A")
    return L


def wa_sky(t):
    """Window sky at time t in 0..1 around the clock: day, dusk, night, dawn, day."""
    keys = [(0.0, "#7FD0F5"), (0.16, "#7FD0F5"), (0.30, "#FF9A6B"), (0.42, "#1B2150"), (0.66, "#1B2150"),
            (0.78, "#FFB07A"), (0.90, "#7FD0F5"), (1.0, "#7FD0F5")]
    for (a, ca), (b, cb) in zip(keys, keys[1:]):
        if a <= t <= b:
            return mix(ca, cb, (t - a) / (b - a))
    return keys[0][1]


def wa_room(t, published):
    wall = Px(W).rect(0, 0, 63, FLOOR_Y - 1, "#5B4A78")
    for x in range(0, 64, 8):
        wall.rect(x, 0, x, FLOOR_Y - 1, "#554470")
    wall.rect(0, FLOOR_Y - 3, 63, FLOOR_Y - 1, "#463760")
    floor = Px(W).rect(0, FLOOR_Y, 63, 63, "#9A6540")
    for y in (FLOOR_Y, 55, 60):
        floor.rect(0, y, 63, y, "#7C4E30")
    floor.rect(14, 57, 15, 59, "#7C4E30").rect(40, 51, 41, 54, "#7C4E30").rect(52, 61, 53, 63, "#7C4E30")
    win = Px(W)
    sky = wa_sky(t)
    night = 0.36 < t < 0.72
    win.rect(25, 9, 40, 26, sky)
    if night:
        for sx, sy in ((27, 12), (37, 11), (30, 20), (38, 22), (34, 15)):
            win.put(sx, sy, "#C9D2F0")
        u = (t - 0.36) / 0.36
        mx, my = 27 + u * 11, 21 - math.sin(u * math.pi) * 8
        win.disc(mx, my, 2.2, "#F5F0C8").disc(mx + 1.2, my - 0.8, 1.6, sky)
    else:
        u = (t + 0.28) % 1.0 / 0.56
        if 0 <= u <= 1:
            win.disc(27 + u * 11, 23 - math.sin(u * math.pi) * 10, 2.4, "#FFE27A")
    for q in [q for q in win if not (25 <= q[0] <= 40 and 9 <= q[1] <= 26)]:
        del win[q]
    frame = Px(W).border(24, 8, 41, 27, "#E8DCC8").rect(32, 9, 33, 26, "#E8DCC8").rect(25, 17, 40, 18, "#E8DCC8")
    frame.rect(23, 28, 42, 28, "#C9B79A")
    easel = Px(W)
    easel.line(6, 49, 10, 34, "#7C4E30").line(18, 49, 14, 34, "#7C4E30").line(12, 49, 12, 36, "#6A4126")
    easel.rect(4, 35, 20, 35, "#6A4126")
    easel.rect(5, 20, 19, 34, "#F4EEDD")
    canvas = Px(W)
    sunset(canvas, 6, 21, 13)
    chair_back = Px(W).rrect(47, 30, 60, 49, "#B5483A").rect(49, 32, 58, 40, "#C95A48")
    chair_front = Px(W).rrect(44, 41, 62, 49, "#B5483A").rect(44, 41, 62, 42, "#C95A48")
    chair_front.rect(46, 50, 47, 51, "#231A3F").rect(59, 50, 60, 51, "#231A3F")
    for q in [q for q in chair_front if 48 <= q[0] <= 58 and q[1] <= 44]:
        del chair_front[q]
    return wall, floor, win, frame, easel, canvas, chair_back, chair_front


def wa_bubble(x, y, kind):
    """A speech bubble with one icon, its tail pointing down to (x, y)."""
    L = Px(W).rrect(x - 6, y - 15, x + 5, y - 4, WHITE)
    L.put(x - 1, y - 3, WHITE).put(x, y - 3, WHITE).put(x, y - 2, WHITE)
    icon(L, kind, x - 4, y - 13, color={"bell": "#E89B00", "bolt": "#E89B00", "bubble": "#1B9BD0"}.get(kind))
    return L.outline(INK)


def while_away():
    steps = []

    def add(dur, **kw):
        steps.append(dict(dur=dur, **kw))

    ex, cx = 21, 49  # the artist's x at the easel and in the armchair
    for i in range(4):
        add(160, x=ex, pose="stand", face=-1, paint=i % 2)
    add(200, x=ex, pose="stand", face=-1, publish=1)
    add(200, x=ex, pose="stand", face=-1, publish=2, smile=True)
    add(160, x=ex, pose="stand", face=1, publish=3)
    walk = ["walk1", "walk2", "walk1", "stand", "walk1", "walk2", "walk1"]
    for i, p in enumerate(walk):
        add(110, x=ex + round((cx - ex) * (i + 1) / (len(walk) + 1)), pose=p, face=1)
    add(260, x=cx, pose="sit", face=-1)
    for i in range(6):
        add(300, x=cx, pose="sit", face=-1, eyes=False, zzz=i)
    for i in range(4):
        add(80, x=cx, pose="sit", face=-1, eyes=False, buzz=i, bubble="bell" if i >= 2 else None, jolt=[-1, 1, -1, 0][i])
    add(300, x=cx, pose="sit", face=-1, bubble="bell", phone=True)
    add(340, x=cx, pose="sit", face=-1, bubble="heart", phone=True, smile=True, hop=1)
    add(340, x=cx, pose="sit", face=-1, bubble="bolt", phone=True, smile=True)
    add(340, x=cx, pose="sit", face=-1, bubble="bubble", phone=True, smile=True, hop=1)
    run = ["walk1", "walk2", "walk1", "stand", "walk1", "walk2"]
    for i, p in enumerate(run):
        add(80, x=cx - round((cx - ex) * (i + 1) / (len(run) + 1)), pose=p, face=-1, smile=True, dust=i)

    n = len(steps)
    total = sum(s["dur"] for s in steps)
    frames, clock = [], 0
    for f, s in enumerate(steps):
        t = clock / total
        clock += s["dur"]
        wall, floor, win, frame, easel, canvas, chair_back, chair_front = wa_room(t, True)
        hop = s.get("hop", 0)
        body = artist(s["x"] + s.get("jolt", 0), s["pose"], s["face"], s.get("eyes", True), s.get("smile"), hop)
        top = FLOOR_Y - 15 - hop
        arm = Px(W)
        x = s["x"]
        if "paint" in s:
            hy = top + 5 + s["paint"] * 3
            arm.line(x + 1, top + 8, x - 2, hy, SKIN).line(x - 3, hy - 1, x - 5, hy - 3, "#6A4126").put(x - 5, hy - 3, "#FF9A4D")
        elif s.get("phone"):
            arm.line(x + 1, top + 8, x - 1, top + 7, SKIN).rect(x - 3, top + 5, x - 2, top + 8, "#10131A").rect(x - 3, top + 6, x - 3, top + 7, "#9BD0FF")
        fx = Px(W)
        if s.get("publish"):
            k = s["publish"]
            ay = 16 - k * 3
            fx.art(10, ay, ["..X..", ".XXX.", "X.X.X", "..X..", "..X.."], {"X": "#9BD0FF"})
            for sx, sy in ((5, 18), (20, 15), (3, 28), (22, 26)):
                if (sx + k) % 2:
                    fx.rect(sx - 1, sy, sx + 1, sy, "#FFE27A").rect(sx, sy - 1, sx, sy + 1, "#FFE27A")
        if "zzz" in s:
            i = s["zzz"]
            for k in range(3):
                a = (i + k * 2) % 6
                zx, zy = 47 - a, 30 - a * 3
                fx.art(zx, zy, ["XXXX", "..X.", ".X..", "XXXX"], {"X": mix("#C9D2F0", "#5B4A78", a / 7)})
        if "buzz" in s and s.get("jolt"):
            for yy in (44, 47):
                fx.rect(45, yy, 46, yy, "#FFE27A").rect(60, yy - 1, 61, yy - 1, "#FFE27A")
        if "dust" in s:
            d = s["dust"]
            fx.disc(s["x"] + 11, FLOOR_Y - 1 - d % 2, 1.2, "#C9B79A").put(s["x"] + 14, FLOOR_Y - 3, "#C9B79A")
        bubble = wa_bubble(x + 2, top - 1, s["bubble"]) if s.get("bubble") else Px(W)
        sitting = s["pose"] == "sit"
        stack = [("Wall", wall), ("Floor", floor), ("Window", win), ("Window frame", frame), ("Easel", easel),
                 ("Painting", canvas), ("Armchair", chair_back)]
        if sitting:
            stack += [("Artist", body), ("Arm", arm), ("Armchair front", chair_front)]
        else:
            stack += [("Armchair front", chair_front), ("Artist", body), ("Arm", arm)]
        stack += [("Effects", fx), ("Bubble", bubble)]
        frames.append((s["dur"], stack))
    return W, frames


# =============================================================================================

def preview(name, size, frames, scale, cols):
    from PIL import Image
    rows = (len(frames) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (size * scale + 4), rows * (size * scale + 4)), (255, 0, 255))
    for i, (_, stack) in enumerate(frames):
        img = Image.new("RGB", (size, size), (255, 0, 255))
        px = img.load()
        for _, layer in stack:
            for (x, y), c in layer.items():
                px[x, y] = hex_rgb(c)
        img = img.resize((size * scale, size * scale), Image.NEAREST)
        sheet.paste(img, ((i % cols) * (size * scale + 4), (i // cols) * (size * scale + 4)))
    sheet.save(os.path.join(HERE, f"preview-{name}.png"))


if __name__ == "__main__":
    for name, build, scale, cols in (("pocket-buzz", pocket_buzz, 4, 7), ("screen-to-screen", screen_to_screen, 2, 7),
                                     ("ringing-bell", ringing_bell, 4, 8), ("while-away", while_away, 4, 7)):
        size, frames = build()
        with open(os.path.join(HERE, f"{name}.txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(write_script(name, size, frames))
        layers = sorted({len([1 for _, l in stack if l]) for _, stack in frames})
        print(f"{name}.txt: {size}x{size}, {len(frames)} frames, {sum(d for d, _ in frames)} ms, "
              f"layers per frame {layers[0]} to {layers[-1]}")
        if "--preview" in sys.argv:
            preview(name, size, frames, scale, cols)
