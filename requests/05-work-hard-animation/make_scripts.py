"""Request 05: write the action scripts of the three "work hard" animations.

    python make_scripts.py            # writes forge.txt, ant.txt and nightshift.txt next to this file

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run forge.txt      save:work-hard-forge.mkpx
    mkpx run ant.txt        save:work-hard-ant.mkpx
    mkpx run nightshift.txt save:work-hard-nightshift.mkpx

Each frame is composed here as a stack of named layers (a layer is a sparse map of opaque
pixels), and a layer that ends up empty on a frame is left out of that frame. A layer is then
written as rectangle selections filled with one color each, so the engine paints every pixel.
"""
import math
import os
import random

W = 128

# ---------------------------------------------------------------------------------------------
# Pixel layers


def hexrgb(c):
    return int(c[1:3], 16), int(c[3:5], 16), int(c[5:7], 16)


def mix(a, b, t):
    """a moved toward b by t (0..1)."""
    t = max(0.0, min(1.0, t))
    ra, ga, ba = hexrgb(a)
    rb, gb, bb = hexrgb(b)
    return "#%02X%02X%02X" % (round(ra + (rb - ra) * t), round(ga + (gb - ga) * t), round(ba + (bb - ba) * t))


class Layer(dict):
    def px(self, x, y, c):
        x, y = int(x), int(y)
        if 0 <= x < W and 0 <= y < W:
            self[(x, y)] = c

    def rect(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.px(x, y, c)

    def disc(self, cx, cy, r, c):
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r, cx + r + 1):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r + r:
                    self.px(x, y, c)

    def line(self, x0, y0, x1, y1, c, t=1):
        x0, y0, x1, y1 = int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1))
        dx, dy = abs(x1 - x0), -abs(y1 - y0)
        sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
        err = dx + dy
        o = t // 2
        while True:
            for j in range(t):
                for i in range(t):
                    self.px(x0 - o + i, y0 - o + j, c)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def sprite(self, x, y, rows, pal, flip=False):
        for j, row in enumerate(rows):
            n = len(row)
            for i, ch in enumerate(row):
                if ch in pal:
                    self.px(x + (n - 1 - i if flip else i), y + j, pal[ch])

    def stamp(self, pts, c):
        for x, y in pts:
            self.px(x, y, c)

    def clipped(self, x0, y0, x1, y1):
        out = Layer()
        for (x, y), c in self.items():
            if x0 <= x <= x1 and y0 <= y <= y1:
                out[(x, y)] = c
        return out


# ---------------------------------------------------------------------------------------------
# Chunky letters: a 5x7 face drawn at any whole scale

GLYPHS = {
    "W": ["X...X", "X...X", "X...X", "X.X.X", "X.X.X", "XX.XX", "X...X"],
    "O": [".XXX.", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."],
    "R": ["XXXX.", "X...X", "X...X", "XXXX.", "X.X..", "X..X.", "X...X"],
    "K": ["X...X", "X..X.", "X.X..", "XX...", "X.X..", "X..X.", "X...X"],
    "H": ["X...X", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "A": [".XXX.", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "D": ["XXXX.", "X...X", "X...X", "X...X", "X...X", "X...X", "XXXX."],
}
PHRASE = "WORKHARD"


def glyph(ch, x, y, k):
    """The set of pixels of letter ch with its top-left at (x, y), scale k."""
    out = set()
    for j, row in enumerate(GLYPHS[ch]):
        for i, v in enumerate(row):
            if v == "X":
                for b in range(k):
                    for a in range(k):
                        out.add((x + i * k + a, y + j * k + b))
    return out


def bevel(layer, pix, body, hi, lo, shadow=None, sd=1):
    """A letter as a raised slab: light top edges, dark bottom edges, optional drop shadow."""
    if shadow:
        for x, y in pix:
            if (x + sd, y + sd) not in pix:
                layer.px(x + sd, y + sd, shadow)
    for x, y in pix:
        c = hi if (x, y - 1) not in pix else lo if (x, y + 1) not in pix else body
        layer.px(x, y, c)


def halo(layer, pix, c):
    """A one-pixel ring around a letter."""
    for x, y in pix:
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            if (x + dx, y + dy) not in pix:
                layer.px(x + dx, y + dy, c)


# ---------------------------------------------------------------------------------------------
# DSL writer


def rects_of(pixels):
    """Greedy cover of a pixel set by rectangles: row runs, merged down while they repeat."""
    rows = {}
    for x, y in pixels:
        rows.setdefault(y, []).append(x)
    open_runs = {}   # (x0, x1) -> [y0, y1]
    done = []
    for y in sorted(rows):
        xs = sorted(rows[y])
        runs = []
        s = p = xs[0]
        for x in xs[1:]:
            if x != p + 1:
                runs.append((s, p))
                s = x
            p = x
        runs.append((s, p))
        nxt = {}
        for r in runs:
            if r in open_runs and open_runs[r][1] == y - 1:
                nxt[r] = [open_runs[r][0], y]
                del open_runs[r]
            else:
                nxt[r] = [y, y]
        for r, (a, b) in open_runs.items():
            done.append((r[0], a, r[1], b))
        open_runs = nxt
    for r, (a, b) in open_runs.items():
        done.append((r[0], a, r[1], b))
    return sorted(done, key=lambda q: (q[1], q[0]))


def write_script(title, frames):
    """frames: list of (duration_ms, [(layer name, Layer), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 05, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
    out.append(f"NewDocument({W}, {W})")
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
            out.append(f"SetActiveLayer({i}); SelectTool(SelectRect)")
            by_color = {}
            for p, c in layer.items():
                by_color.setdefault(c, []).append(p)
            for c in sorted(by_color):
                parts = []
                for n, (x0, y0, x1, y1) in enumerate(rects_of(by_color[c])):
                    parts.append(f"SetSelectionMode({'Add' if n else 'Replace'})" if n < 2 else "")
                    parts.append(f"Stroke([({x0},{y0}),({x1},{y1})])")
                parts.append(f"SetPrimaryColor({c}FF); FillSelection(); SelectNone(); SetSelectionMode(Replace)")
                out.append("; ".join(p for p in parts if p))
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------------------------
# 1. The forge: every hammer blow forges one more letter


def forge():
    G = 112                      # floor line
    HIT = (78, 88)               # where the hammer lands
    K = 3                        # letter scale: 15 x 21
    rng = random.Random(5)

    def slot(i):
        return 29 + (i % 4) * 18, 4 + (i // 4) * 24

    letters = [glyph(ch, *slot(i), K) for i, ch in enumerate(PHRASE)]

    def background():
        l = Layer()
        l.rect(0, 0, W - 1, G - 1, "#1B1622")
        for r in range(G // 8 + 1):
            l.rect(0, r * 8 + 7, W - 1, r * 8 + 7, "#261F30")
            for x in range((r % 2) * 8, W, 16):
                l.rect(x, r * 8, x, r * 8 + 6, "#261F30")
        l = l.clipped(0, 0, W - 1, G - 1)
        l.rect(0, G, W - 1, W - 1, "#3A2F2A")
        l.rect(0, G, W - 1, G, "#57463C")
        l.rect(0, 120, W - 1, 120, "#2E2521")
        for x in (22, 70, 109):
            l.rect(x, G + 1, x, 119, "#2E2521")
        for x in (46, 91):
            l.rect(x, 121, x, W - 1, "#2E2521")
        return l

    def furnace():
        l = Layer()
        l.rect(10, 0, 22, 58, "#3E3946")
        l.rect(10, 0, 10, 58, "#2A2630")
        l.rect(22, 0, 22, 58, "#2A2630")
        l.rect(2, 62, 30, G - 1, "#4A4450")
        for y in range(66, G, 8):
            l.rect(2, y, 30, y, "#3A3540")
        l.rect(2, 62, 2, G - 1, "#2A2630")
        l.rect(30, 62, 30, G - 1, "#2A2630")
        l.rect(0, 58, 32, 61, "#5A5462")
        l.rect(0, 61, 32, 61, "#2A2630")
        l.rect(7, 84, 25, 105, "#2A2630")
        l.rect(8, 85, 24, 105, "#1A0E0A")
        for x, y in ((7, 84), (25, 84), (8, 85), (24, 85)):
            l.px(x, y, "#4A4450")
        return l

    def fire(hot):
        l = Layer()
        for x in range(9, 24):
            h = 6 + rng.randrange(8) + (3 if 12 <= x <= 20 else 0) + (2 if hot else 0)
            for j in range(h):
                c = "#FFF3B0" if j < h // 4 else "#FFC233" if j < h // 2 else "#FF7A1A" if j < h * 3 // 4 else "#C8321E"
                l.px(x, 105 - j, c)
        for _ in range(3):
            l.px(10 + rng.randrange(13), 86 + rng.randrange(6), "#FF7A1A")
        return l

    def anvil():
        l = Layer()
        body, hi, lo = "#5C6470", "#8A94A2", "#3A4048"
        l.rect(62, 92, 66, 94, body)
        l.rect(66, 92, 92, 97, body)
        for i, x1 in enumerate((101, 100, 98, 96, 94)):
            l.rect(93, 92 + i, x1, 92 + i, body)
        l.rect(62, 92, 101, 92, hi)
        l.rect(73, 98, 85, 103, body)
        l.rect(73, 98, 85, 98, lo)
        l.rect(68, 104, 90, G - 1, body)
        l.rect(68, 104, 90, 104, hi)
        l.rect(68, G - 1, 90, G - 1, lo)
        l.rect(83, 99, 85, 103, lo)
        return l

    def ingot(struck):
        l = Layer()
        l.rect(72, 89, 84, 91, "#FFE9A0" if struck else "#FF8A1F")
        l.rect(72, 89, 84, 89, "#FFFFFF" if struck else "#FFC233")
        return l

    POSES = {
        # hand, end of the handle, bob
        "mid": ((67, 75), (74, 70), 0),
        "up": ((62, 65), (67, 56), 0),
        "top": ((61, 64), (66, 55), -1),
        "down": ((66, 83), (74, 85), 1),
        "rest": ((61, 97), (65, 104), 0),
    }

    def smith(pose):
        hand, tip, dy = POSES[pose]
        skin, shirt, apron, pants = "#E8B48A", "#B5482F", "#7A5A3A", "#3B4A6B"
        l = Layer()
        # back arm, holding the tongs on the ingot
        l.line(47, 84 + dy, 62, 90, shirt, 3)
        l.line(60, 90, 63, 90, skin, 3)
        l.line(63, 90, 72, 90, "#2A2A30", 1)
        l.rect(44, G - 3, 50, G - 1, "#2A1E18")
        l.rect(54, G - 3, 61, G - 1, "#2A1E18")
        l.rect(45, 98 + dy, 49, G - 4, pants)
        l.rect(54, 98 + dy, 58, G - 4, pants)
        l.rect(43, 80 + dy, 60, 98 + dy, shirt)
        l.rect(43, 80 + dy, 44, 98 + dy, mix(shirt, "#000000", 0.25))
        l.rect(48, 85 + dy, 60, 102 + dy, apron)
        l.rect(48, 85 + dy, 60, 85 + dy, mix(apron, "#000000", 0.3))
        l.rect(51, 80 + dy, 52, 85 + dy, mix(apron, "#000000", 0.3))
        hx, hy = 52, 73 + dy
        l.disc(hx, hy, 6, skin)
        for (x, y) in list(l):
            if (x - hx) ** 2 + (y - hy) ** 2 <= 42:
                if y >= hy + 2 and x >= hx - 3:
                    l[(x, y)] = "#5A3A22"          # beard
                elif y <= hy - 4:
                    l[(x, y)] = "#D8402A"          # bandana
        l.rect(45, hy - 4, 46, hy - 2, "#D8402A")
        l.px(55, hy - 1, "#1B1622")
        l.px(59, hy, skin)
        # hammer arm
        sx, sy = 56, 83 + dy
        mx, my = (sx + hand[0]) / 2, (sy + hand[1]) / 2
        l.line(sx, sy, mx, my, shirt, 4)
        l.line(mx, my, hand[0], hand[1], skin, 3)
        l.line(hand[0], hand[1], tip[0], tip[1], "#8A5A3B", 2)
        if pose == "rest":
            l.rect(tip[0] - 4, tip[1], tip[0] + 4, tip[1] + 5, "#7C8794")
            l.rect(tip[0] - 4, tip[1], tip[0] + 4, tip[1], "#AEB8C4")
        else:
            l.rect(tip[0], tip[1] - 3, tip[0] + 8, tip[1] + 3, "#7C8794")
            l.rect(tip[0], tip[1] - 3, tip[0] + 8, tip[1] - 3, "#AEB8C4")
            l.rect(tip[0], tip[1] + 3, tip[0] + 8, tip[1] + 3, "#4E5661")
        return l

    def sparks(i, s):
        r = random.Random(100 + i)
        l = Layer()
        cols = (("#FFFFFF", "#FFE27A"), ("#FFE27A", "#FF9A2E"), ("#FF9A2E", "#D8402A"))[s]
        for j in range(12):
            a = math.pi * (0.08 + 0.84 * j / 11) + r.uniform(-0.1, 0.1)
            v = r.uniform(3.5, 7.0)
            if s == 2 and j % 2:
                continue
            d = v * (s + 1) * 1.15
            x = HIT[0] + math.cos(a) * d
            y = HIT[1] - math.sin(a) * d + 1.4 * s * s
            if y < G:
                l.px(round(x), round(y), cols[j % 2])
                if s == 0:
                    l.px(round(x - math.cos(a)), round(y + math.sin(a)), cols[1])
        if s == 0:
            l.rect(HIT[0] - 3, HIT[1], HIT[0] + 3, HIT[1], "#FFFFFF")
            l.rect(HIT[0], HIT[1] - 3, HIT[0], HIT[1] + 1, "#FFFFFF")
        return l

    HEAT = [  # body, top edge, bottom edge, halo
        ("#FFF7D6", "#FFFFFF", "#FFE27A", "#FFB347"),
        ("#FFD23F", "#FFF3B0", "#FF9A2E", "#FF8A1F"),
        ("#FF8A1F", "#FFC233", "#D8402A", "#B83A22"),
        ("#FF8A1F", "#FFB347", "#D8402A", "#8E2F2A"),
        ("#D8402A", "#F0683A", "#8E2F2A", "#5A2026"),
        ("#B8342A", "#D8402A", "#6E2424", None),
        ("#8E3A38", "#B05048", "#55282C", None),
        ("#8A6A70", "#B08890", "#4E4048", None),
    ]
    STRIKE = [6 * i + 3 for i in range(8)]
    N = 48 + 8 + 9 + 4
    bg, fz, av = background(), furnace(), anvil()
    frames = []
    for f in range(N):
        if f < 48:
            i, s = divmod(f, 6)
            pose = ("mid", "up", "top", "down", "down", "mid")[s]
            dur = (90, 90, 120, 60, 80, 90)[s]
        else:
            i, s = 8, -1
            pose = "rest"
            dur = 90 if f < 56 else 70 if f < 65 else 220
        steel, hot = Layer(), Layer()
        for k, pix in enumerate(letters):
            age = f - STRIKE[k]
            if age < 0:
                continue
            if age < len(HEAT):
                body, hi, lo, glow = HEAT[age]
                if glow:
                    halo(hot, pix, glow)
                bevel(hot, pix, body, hi, lo)
            else:
                bevel(steel, pix, "#AEB8C4", "#E3EAF0", "#6C7682", "#0E0B12", 2)
        gleam = Layer()
        if 56 <= f < 65:
            off = 28 + (f - 56) * 15
            for pix in letters:
                for x, y in pix:
                    if 0 <= x + y - off < 6:
                        gleam.px(x, y, "#FFFFFF")
        sp = Layer()
        if s in (3, 4, 5):
            sp = sparks(i, s - 3)
        frames.append((dur, [
            ("Workshop", bg), ("Furnace", fz), ("Fire", fire(s == 3)), ("Steel letters", steel),
            ("Hot letters", hot), ("Gleam", gleam), ("Anvil", av), ("Ingot", ingot(s in (3, 4))),
            ("Smith", smith(pose)), ("Sparks", sp),
        ]))
    return frames


# ---------------------------------------------------------------------------------------------
# 2. The ant: one small worker pushes every letter into place


def ant():
    G = 100                       # the ground starts here; things stand on G - 1
    K = 2                         # letter scale: 10 x 14
    SLOTS = [19, 31, 43, 55, 69, 81, 93, 105]
    COLORS = ["#E84A4A", "#F28C28", "#F2C230", "#5DBB4A", "#2FB8A8", "#3A8DDE", "#7B5CD6", "#E05AA8"]
    TOP = G - 7 * K
    rng = random.Random(9)

    def sky():
        l = Layer()
        l.rect(0, 0, W - 1, 30, "#8FD0EE")
        l.rect(0, 31, W - 1, 62, "#A9DEF2")
        l.rect(0, 63, W - 1, G - 1, "#C9ECF5")
        for x in range(0, W, 2):
            l.px(x, 30, "#A9DEF2")
            l.px(x + 1, 62, "#C9ECF5")
        return l

    def sun(f):
        l = Layer()
        l.disc(104, 22, 12 if (f // 6) % 2 else 11, "#FFF1B8")
        l.disc(104, 22, 9, "#FFE27A")
        return l

    def clouds(f):
        l = Layer()
        for bx, by, s in ((20, 20, 0), (86, 44, 1)):
            x = (bx + f // (4 + s * 2)) % 160 - 16
            for dx, dy, r in ((0, 0, 5), (7, -2, 6), (14, 0, 5), (7, 2, 5)):
                l.disc(x + dx, by + dy, r, "#FFFFFF")
            l.rect(x - 4, by + 4, x + 18, by + 6, "#E4F4FA")
        return l

    def hills():
        l = Layer()
        l.disc(26, 132, 46, "#9AD67C")
        l.disc(100, 146, 58, "#86C96A")
        return l.clipped(0, 0, W - 1, G - 1)

    def ground():
        l = Layer()
        l.rect(0, G, W - 1, G + 4, "#5FAE3E")
        l.rect(0, G, W - 1, G, "#7FD05A")
        l.rect(0, G + 5, W - 1, W - 1, "#8A5A3B")
        l.rect(0, G + 5, W - 1, G + 5, "#6E452C")
        r = random.Random(3)
        for _ in range(26):
            x, y = r.randrange(W), G + 8 + r.randrange(19)
            c = r.choice(("#6E452C", "#A87450"))
            l.rect(x, y, x + r.randrange(3), y, c)
        for x in (5, 33, 58, 118, 124):
            l.px(x, G - 1, "#5FAE3E")
            l.px(x + 1, G - 2, "#5FAE3E")
            l.px(x + 2, G - 1, "#5FAE3E")
        return l

    def letter(layer, i, x, y=TOP):
        c = COLORS[i]
        bevel(layer, glyph(PHRASE[i], x, y, K), c, mix(c, "#FFFFFF", 0.55), mix(c, "#000000", 0.35),
              mix(c, "#201018", 0.72), 1)

    BODY = [
        "...............A..",
        "..............A..A",
        ".BBBB.........BBA.",
        "BBhhBB..BBB..BBBB.",
        "BBBBBBnnBBBnnBeBBB",
        "BBBBBB..BBB..BBBBM",
    ]
    LEGS = [
        [".BBBB..L.L.L..BB..", "......L..L..L.....", ".....L...L...L....", ".....L...L...L...."],
        [".BBBB..L.L.L..BB..", ".......L.L.L......", "......L...L..L....", ".......L..L.L....."],
    ]
    PAL = {"B": "#4A2A1C", "h": "#9A6240", "e": "#FFFFFF", "A": "#2A160E", "L": "#2A160E", "n": "#2A160E",
           "M": "#2A160E"}
    AW = 18

    def ant_sprite(x, step, flip=False, dy=0):
        l = Layer()
        l.sprite(x, G - 10 + dy, BODY + LEGS[step % 2], PAL, flip)
        return l

    frames = []

    def emit(dur, f, placed, carried, antl, sweat=None, dust=None, extra=None):
        pl = Layer()
        for i, y in placed:
            letter(pl, i, SLOTS[i], y)
        frames.append((dur, [
            ("Sky", SKY), ("Sun", sun(f)), ("Clouds", clouds(f)), ("Hills", HILLS), ("Ground", GROUND),
            ("Letters", pl), ("Carried letter", carried or Layer()), ("Dust", dust or Layer()),
            ("Ant", antl), ("Sweat", sweat or Layer()), ("Cheer", extra or Layer()),
        ]))

    SKY, HILLS, GROUND = sky(), hills(), ground()
    placed = []
    f = 0
    for i in range(7, -1, -1):
        x, step = -10, 0
        while True:
            x = min(x + 6, SLOTS[i])
            car = Layer()
            letter(car, i, x)
            ax = x - AW
            sw, du = Layer(), Layer()
            ph = step % 4
            if ph in (1, 2):                      # a bead of sweat flies off the head
                sw.px(ax + 12 - ph * 3, G - 13 - ph * 2, "#4AA8E8")
                sw.px(ax + 12 - ph * 3, G - 14 - ph * 2, "#BFE6FF")
            for _ in range(3):                    # dust under the sliding letter and the feet
                du.px(x - 1 - rng.randrange(4), G - 1 - rng.randrange(2), "#D9C9A6")
                du.px(ax - 1 - rng.randrange(5), G - 1 - rng.randrange(3), "#D9C9A6")
            emit(70, f, [(k, TOP) for k in placed], car, ant_sprite(ax, step, dy=-(step % 2)), sw, du)
            f += 1
            step += 1
            if x == SLOTS[i]:
                break
        placed.append(i)
        if i == 0:
            break
        ax = SLOTS[i] - AW
        while ax > -AW:                           # trot back for the next one
            ax -= 12
            emit(60, f, [(k, TOP) for k in placed], None, ant_sprite(ax, step, flip=True))
            f += 1
            step += 1

    ax = SLOTS[0] - AW
    for t in range(14):                           # the phrase does a wave; the ant jumps
        hops = []
        for i in range(8):
            d = t - i - 1
            hops.append((i, TOP - (0, 3, 5, 3)[d + 1] if -1 <= d <= 2 else TOP))
        jump = (0, 3, 5, 6, 5, 3, 0)[t - 2] if 2 <= t <= 8 else 0
        ch = Layer()
        if 3 <= t <= 12:                          # a little heart over the ant
            hx, hy = ax + 11, G - 20 - min(t - 3, 4)
            for dx, dy in ((0, 0), (1, 0), (3, 0), (4, 0), (0, 1), (1, 1), (2, 1), (3, 1), (4, 1),
                           (1, 2), (2, 2), (3, 2), (2, 3)):
                ch.px(hx + dx, hy + dy, "#E84A6A")
            ch.px(hx + 1, hy, "#FFB0C0")
        emit(90 if t < 11 else 400, f, hops, None, ant_sprite(ax, t if jump else 0, dy=-jump), extra=ch)
        f += 1
    return frames


# ---------------------------------------------------------------------------------------------
# 3. The night shift: typed through the night, done at sunrise


def nightshift():
    K = 2
    N_TYPE, N = 48, 62
    GLASS = (9, 13, 49, 53)
    rs = random.Random(12)
    STARS = [(rs.randrange(10, 49), rs.randrange(14, 40)) for _ in range(14)]
    BUILD = [(9, 15, 44), (16, 22, 38), (23, 27, 46), (28, 36, 41), (37, 41, 47), (42, 49, 36)]
    LIT = []
    for x0, x1, top in BUILD:
        for y in range(top + 2, 53, 3):
            for x in range(x0 + 1, x1, 2):
                if rs.random() < 0.55:
                    LIT.append((x, y, rs.uniform(0.1, 0.8)))

    SKYKEYS = [(0.0, "#070B24", "#141A44"), (0.55, "#0B1030", "#1D2256"), (0.75, "#2E2A5E", "#B4567A"),
               (0.88, "#5B7FC2", "#F5A65B"), (1.0, "#7CC4EE", "#CDEBF7")]

    def skycolors(t):
        for (t0, a0, b0), (t1, a1, b1) in zip(SKYKEYS, SKYKEYS[1:]):
            if t <= t1:
                u = (t - t0) / (t1 - t0)
                return mix(a0, a1, u), mix(b0, b1, u)
        return SKYKEYS[-1][1:]

    def slot(i):
        return 68 + (i % 4) * 12, 36 + (i // 4) * 16

    def wall(t):
        l = Layer()
        base = mix("#262338", "#4A4660", max(0.0, (t - 0.75) / 0.25))
        l.rect(0, 0, W - 1, 79, base)
        for x in range(0, W, 16):
            l.rect(x, 0, x, 79, mix(base, "#000000", 0.08))
        return l

    def window_sky(t):
        top, hor = skycolors(t)
        l = Layer()
        x0, y0, x1, y1 = GLASS
        bands = 7
        for b in range(bands):
            ya = y0 + (y1 - y0 + 1) * b // bands
            yb = y0 + (y1 - y0 + 1) * (b + 1) // bands - 1
            l.rect(x0, ya, x1, yb, mix(top, hor, b / (bands - 1)))
        return l

    def stars(f, t):
        l = Layer()
        if t < 0.72:
            for k, (x, y) in enumerate(STARS):
                if (f + k * 3) % 7 == 0 or (t > 0.6 and k % 2):
                    continue
                l.px(x, y, "#FFFFFF" if k % 3 else "#BFD0FF")
        return l

    def moon_sun(t):
        l = Layer()
        if t < 0.72:
            u = t / 0.7
            cx, cy = round(13 + 32 * u), round(18 + 60 * (u - 0.4) ** 2)
            l.disc(cx, cy, 5, "#F4F1D8")
            for (x, y) in list(l):
                if (x - cx - 3) ** 2 + (y - cy + 1) ** 2 <= 22:
                    del l[(x, y)]
        else:
            v = (t - 0.72) / 0.28
            cy = round(60 - 28 * v)
            l.disc(33, cy, 8, "#FFE9A8")
            l.disc(33, cy, 6, "#FFD76A")
        return l.clipped(*GLASS)

    def skyline(t):
        l = Layer()
        c = mix("#090B1A", "#2E3654", max(0.0, (t - 0.7) / 0.3))
        for x0, x1, top in BUILD:
            l.rect(x0, top, x1, 53, c)
        for x, y, off in LIT:
            if t < off:
                l.px(x, y, "#FFD76A")
        return l

    def window_frame():
        l = Layer()
        wood, dark = "#7A6650", "#54452F"
        l.rect(6, 10, 52, 12, wood)
        l.rect(6, 54, 52, 56, wood)
        l.rect(6, 10, 8, 56, wood)
        l.rect(50, 10, 52, 56, wood)
        l.rect(29, 13, 29, 53, wood)
        l.rect(9, 33, 49, 33, wood)
        l.rect(4, 57, 54, 59, "#8E7960")
        l.rect(4, 59, 54, 59, dark)
        l.rect(6, 10, 52, 10, "#9A846A")
        return l

    def clock(t):
        l = Layer()
        cx, cy = 91, 14
        l.disc(cx, cy, 10, "#8A7F6A")
        l.disc(cx, cy, 8, "#ECE8DC")
        for k in range(12):
            a = math.pi * 2 * k / 12
            l.px(round(cx + math.sin(a) * 8), round(cy - math.cos(a) * 8), "#5A5248")
        h = 22 + 8 * t
        am = math.pi * 2 * (h % 1)
        ah = math.pi * 2 * ((h % 12) / 12)
        l.line(cx, cy, cx + math.sin(am) * 7, cy - math.cos(am) * 7, "#6A6258", 1)
        l.line(cx, cy, cx + math.sin(ah) * 4, cy - math.cos(ah) * 4, "#1A1820", 1)
        l.px(cx, cy, "#D8402A")
        return l

    def desk():
        l = Layer()
        l.rect(0, 80, W - 1, W - 1, "#5C4030")
        l.rect(0, 80, W - 1, 81, "#7A5640")
        for y, x0, x1 in ((90, 4, 40), (97, 20, 60), (104, 0, 30), (112, 36, 66), (121, 8, 52), (100, 116, 127),
                          (118, 112, 127)):
            l.rect(x0, y, x1, y, "#523828")
        return l

    def lamp(t):
        on = t < 0.9
        l = Layer()
        l.rect(38, 78, 50, 80, "#34343F")
        l.rect(38, 78, 50, 78, "#4C4C5A")
        l.line(44, 77, 44, 62, "#4C4C5A", 2)
        l.line(44, 62, 51, 56, "#4C4C5A", 2)
        for j in range(6):
            l.rect(50 - j, 53 + j, 58 + j // 2, 53 + j, "#E0B040" if on else "#8E7A48")
        l.rect(50, 53, 58, 53, "#F2D070" if on else "#A08C58")
        if on:
            l.rect(49, 59, 59, 59, "#FFF3B0")
        return l

    def lamp_light(t):
        l = Layer()
        if t < 0.9:
            for y in range(82, 95):
                for x in range(34, 76):
                    d = ((x - 54) / 20) ** 2 + ((y - 87) / 6) ** 2
                    if d <= 1:
                        l.px(x, y, "#86603F" if d > 0.45 else "#9A7048")
        return l

    def mug():
        l = Layer()
        l.rect(14, 74, 22, 84, "#D85A4A")
        l.rect(14, 74, 15, 84, "#EE7C6A")
        l.rect(21, 74, 22, 84, "#A83E34")
        l.rect(15, 74, 21, 74, "#3A2218")
        l.rect(23, 76, 25, 76, "#D85A4A")
        l.rect(23, 81, 25, 81, "#D85A4A")
        l.rect(25, 76, 25, 81, "#D85A4A")
        l.rect(15, 85, 21, 85, "#A83E34")
        return l

    def steam(f, t):
        l = Layer()
        if t < 0.6:
            ph = (f // 2) % 4
            for j in range(9 if t < 0.35 else 5):
                wob = (0, 1, 0, -1)[(j + ph) % 4]
                l.px(16 + wob, 71 - j, "#8C8AA8")
                if j % 2 == 0:
                    l.px(20 - wob, 70 - j, "#6E6C8A")
        return l

    def monitor():
        l = Layer()
        l.rect(62, 30, 120, 72, "#C9C4B4")
        l.rect(62, 30, 120, 30, "#E4E0D2")
        l.rect(62, 72, 120, 72, "#8E8974")
        l.rect(120, 30, 120, 72, "#9A957F")
        l.rect(65, 33, 117, 69, "#8E8974")
        l.rect(66, 34, 116, 68, "#07130D")
        l.rect(86, 73, 96, 78, "#9A957F")
        l.rect(78, 79, 104, 82, "#B5B09E")
        l.rect(78, 82, 104, 82, "#8E8974")
        l.px(118, 70, "#4DFF88")
        return l

    def screen_text(f, done):
        l = Layer()
        for i in range(done):
            x, y = slot(i)
            fresh = (i == done - 1 and f < N_TYPE and f % 6 == 3) or (f in (48, 49, 52, 53))
            for (px_, py_) in glyph(PHRASE[i], x, y, K):
                l.px(px_, py_, "#E6FFF0" if fresh else "#4DFF88" if py_ % 2 == 0 else "#33C96C")
        return l

    def cursor(f, done):
        l = Layer()
        if done < 8 and (f // 2) % 2 == 0:
            x, y = slot(done)
            l.rect(x, y + 12, x + 9, y + 13, "#4DFF88")
        return l

    def keyboard(press):
        l = Layer()
        l.rect(68, 86, 114, 93, "#B5B09E")
        l.rect(68, 93, 114, 93, "#8E8974")
        for y in (87, 89, 91):
            for x in range(70 + (y % 4 == 1), 113, 3):
                l.rect(x, y, x + 1, y, "#E4E0D2")
        if press is not None:
            l.rect(press, 89, press + 1, 89, "#FFFFFF")
        return l

    def worker(f, left, right, stretch):
        hood, dark, skin = "#3D5A80", "#2C4463", "#E8B48A"
        l = Layer()
        bob = 1 if (left or right) else 0
        if stretch:
            up = min(stretch, 3)
            lh, rh = (64 - up, 96 - up * 5), (118 + up, 96 - up * 5)
        else:
            lh, rh = (76 - (1 if left else 0), 91 + (1 if left else 0)), (106 + (1 if right else 0), 91 + (1 if right else 0))
        for (hx, hy), sx in ((lh, 75), (rh, 107)):
            l.line(sx, 117, hx, hy + 3, hood, 5)
            l.disc(hx, hy, 2, skin)
        l.rect(76, 111, 106, 111, hood)
        l.rect(73, 112, 109, 113, hood)
        l.rect(71, 114, 111, W - 1, hood)
        l.rect(71, 114, 72, W - 1, dark)
        l.rect(110, 114, 111, W - 1, dark)
        l.rect(84, 112, 98, 116, dark)                       # the hood, down
        cy = 102 + bob - (1 if stretch else 0)
        l.disc(91, cy, 11, "#1A1A22")                        # headphone band
        l.disc(91, cy, 10, "#2B1D16")
        for a in range(-7, 8, 3):                            # a few strands of hair
            l.rect(91 + a, cy - 9 + abs(a) // 2, 91 + a, cy - 5, "#40291E")
        l.rect(79, cy - 4, 81, cy + 4, "#D83A3A")
        l.rect(101, cy - 4, 103, cy + 4, "#D83A3A")
        l.rect(79, cy - 4, 79, cy + 4, "#8E2424")
        l.rect(103, cy - 4, 103, cy + 4, "#8E2424")
        return l

    DESK, MUG, MON, WF = desk(), mug(), monitor(), window_frame()
    frames = []
    for f in range(N):
        t = f / (N - 1)
        if f < N_TYPE:
            i, s = divmod(f, 6)
            done = i + (1 if s >= 3 else 0)
            left, right = s in (1, 5), s == 3
            press = (74 + (i * 7) % 12) if left else (100 + (i * 5) % 12) if right else None
            stretch = 0
            dur = 110
        else:
            done, left, right, press = 8, False, False, None
            stretch = max(0, f - 53)
            dur = 110 if f < N - 3 else 350
        frames.append((dur, [
            ("Wall", wall(t)), ("Window sky", window_sky(t)), ("Stars", stars(f, t)), ("Moon and sun", moon_sun(t)),
            ("Skyline", skyline(t)), ("Window frame", WF), ("Clock", clock(t)), ("Desk", DESK),
            ("Lamp light", lamp_light(t)), ("Lamp", lamp(t)), ("Mug", MUG), ("Steam", steam(f, t)),
            ("Monitor", MON), ("Screen text", screen_text(f, done)), ("Cursor", cursor(f, done)),
            ("Keyboard", keyboard(press)), ("Worker", worker(f, left, right, stretch)),
        ]))
    return frames


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    for name, title, build in (("forge", "work-hard-forge", forge), ("ant", "work-hard-ant", ant),
                               ("nightshift", "work-hard-nightshift", nightshift)):
        frames = build()
        with open(os.path.join(here, name + ".txt"), "w", newline="\n") as fh:
            fh.write(write_script(title, frames))
        print(f"{name}.txt: {len(frames)} frames, {sum(d for d, _ in frames)} ms")
