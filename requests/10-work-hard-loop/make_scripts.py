"""Request 10: write the action scripts of the two looping "work hard" animations.

    python make_scripts.py            # writes assembly-line.txt and gym-reps.txt
    python make_scripts.py --preview  # also writes preview-*.png contact sheets (needs Pillow)

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run assembly-line.txt save:work-hard-assembly-line.mkpx    # 128 x 128
    mkpx run gym-reps.txt      save:work-hard-gym-reps.mkpx         # 64 x 64

- "assembly line" (128 x 128): a worker at an indexing conveyor. The belt brings a rough block
  to the station, stops, the worker brings the hammer down, sparks fly, and the block is a gear
  that glows and cools to gold before the belt moves on. Four parts per loop; the wall clock's
  hand goes once around.
- "gym reps" (64 x 64): a lifter squats a loaded barbell in front of a rack, under a WORK HARD
  banner. One rep is one loop: a controlled descent, a grind out of the hole with the bar
  shaking, lockout, sweat flying, an exhale.

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel (rectangle selections, one `FillSelection` per rectangle of one color).
Both loops are seamless: the frame after the last one is the first one.
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, k):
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

    def rect(self, x0, y0, x1, y1, c):
        for y in range(int(y0), int(y1) + 1):
            for x in range(int(x0), int(x1) + 1):
                self.put(x, y, c)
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
        """A segment `w` pixels thick (pixel centers within w/2 of it); w=1 is a plain line."""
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

    def glyph(self, x, y, rows, c, k=1):
        for j, row in enumerate(rows):
            for i, ch in enumerate(row):
                if ch not in ". ":
                    self.rect(x + i * k, y + j * k, x + i * k + k - 1, y + j * k + k - 1, c)
        return self

    def art(self, x, y, rows, colors):
        """Stamp character art: each character maps to a color in `colors`; '.' is empty."""
        for j, row in enumerate(rows):
            for i, ch in enumerate(row):
                if ch in colors:
                    self.put(x + i, y + j, colors[ch])
        return self

    def stamp(self, other, dx=0, dy=0):
        for (x, y), c in other.items():
            self.put(x + dx, y + dy, c)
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
    out.append(f"# Request 10, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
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


# ---------------------------------------------------------------------------------------------
# Lettering

FONT5x7 = {
    "W": ["X...X", "X...X", "X...X", "X.X.X", "X.X.X", "XX.XX", "X...X"],
    "O": [".XXX.", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."],
    "R": ["XXXX.", "X...X", "X...X", "XXXX.", "X.X..", "X..X.", "X...X"],
    "K": ["X...X", "X..X.", "X.X..", "XX...", "X.X..", "X..X.", "X...X"],
    "H": ["X...X", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "A": [".XXX.", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "D": ["XXXX.", "X...X", "X...X", "X...X", "X...X", "X...X", "XXXX."],
}
FONT3x5 = {
    "W": ["X.X", "X.X", "XXX", "XXX", "X.X"],
    "O": ["XXX", "X.X", "X.X", "X.X", "XXX"],
    "R": ["XX.", "X.X", "XX.", "X.X", "X.X"],
    "K": ["X.X", "X.X", "XX.", "X.X", "X.X"],
    "H": ["X.X", "X.X", "XXX", "X.X", "X.X"],
    "A": [".X.", "X.X", "XXX", "X.X", "X.X"],
    "D": ["XX.", "X.X", "X.X", "X.X", "XX."],
}


def text_width(font, text, k, gap, space):
    w = 0
    for i, ch in enumerate(text):
        w += space if ch == " " else len(font[ch][0]) * k
        if i + 1 < len(text) and ch != " " and text[i + 1] != " ":
            w += gap
    return w


def text(layer, font, txt, x, y, k, gap, space, color):
    for i, ch in enumerate(txt):
        if ch == " ":
            x += space
            continue
        layer.glyph(x, y, font[ch], color, k)
        x += len(font[ch][0]) * k
        if i + 1 < len(txt) and txt[i + 1] != " ":
            x += gap


# =============================================================================================
# Assembly line, 128 x 128

A = 128
CYCLE = 10            # frames per part
PARTS = 4             # parts per loop
LOOP = CYCLE * PARTS  # 40 frames
SPACING = 40          # pixels between parts on the belt
STEP = 8              # belt travel per moving frame (5 moving frames per part)
STATION = 50          # x center of the part under the hammer
BELT_TOP = 92         # first row of the belt surface; parts stand on row 91
DURS = [70, 70, 70, 70, 70, 130, 90, 80, 80, 80]

WALL, WALL_SEAM, RIVET, WAINSCOT, WAIN_LINE = "#3A4252", "#2F3644", "#566173", "#2C313B", "#363C48"
BOARD, BOARD_EDGE, BULB_ON, BULB_OFF = "#24161A", "#5B3B2A", "#FFD45C", "#6A5233"
LETTER, LETTER_HOT, LETTER_SHADOW = "#F4D27A", "#FFF6D0", "#4A2A22"
PIPE, PIPE_HI, PIPE_LO = "#7B8794", "#A9B3BE", "#4F5864"
FACE, RIM, TICK, HAND_MIN, HAND_HOUR = "#EDE6D6", "#22252B", "#6A6A6A", "#D2412F", "#22252B"
STEAM = ["#EEF3F6", "#D6DEE4", "#B9C4CD", "#9CA8B2"]
FLOOR, FLOOR_LINE, FLOOR_HI, SHADOW = "#4B4A4F", "#3F3E43", "#5A595F", "#353439"
RUBBER, RUBBER_HI, RUBBER_MARK = "#24252A", "#36373D", "#46474E"
STEEL, STEEL_HI, STEEL_LO, ROLLER, HUB = "#5D6772", "#808C98", "#3D454E", "#8E98A3", "#2A2F35"
HAZ_Y, HAZ_K = "#F2B705", "#1F1F22"
HAT, HAT_HI, HAT_LO = "#F5B700", "#FFD94F", "#C38A00"
SKIN, SKIN_LO, SKIN_DK, HAIR = "#E2A67C", "#BC7F59", "#5E3523", "#4A2E1E"
SHIRT, SHIRT_LO = "#E9E5DB", "#BDB7A8"
OVER, OVER_LO, OVER_HI = "#2F6DB5", "#24538A", "#4A86CC"
GLOVE, BOOT = "#6B4A2E", "#3A2A20"
WOOD, WOOD_LO = "#A0703F", "#6E4A2A"
HEAD, HEAD_HI, HEAD_LO = "#6F7A86", "#B3BDC8", "#454E58"
RAW, RAW_HI, RAW_LO = "#7A7570", "#9A948C", "#57534E"
GOLD, GOLD_HI, GOLD_LO = "#E8B83A", "#FFE38A", "#A8761B"
SPARK = ["#FFFFFF", "#FFF3A0", "#FFC24A", "#FF8A2A", "#D2412F", "#8E2A22"]
SWEAT, SWEAT_HI = "#8FD0F2", "#E6F7FF"


def belt_travel(f):
    """Total belt travel (pixels) at loop frame f; a multiple of SPACING at each part's stop."""
    k, c = divmod(f % LOOP, CYCLE)
    return k * SPACING + STEP * min(c + 1, 5)


def hammer_angle(c):
    """The hammer's angle (degrees, screen space: 0 = right, 90 = down) at cycle frame c."""
    return [230, 266, 286, 293, 212, 152, 172, 166, 166, 192][c]


def worker_bob(c):
    return 1 if c in (5, 6) else 0


def shoulder(c):
    return 83, 62 + worker_bob(c)


HANDLE = 35  # shoulder to hammer-head center


def hammer_head_center(c):
    sx, sy = shoulder(c)
    a = math.radians(hammer_angle(c))
    return sx + HANDLE * math.cos(a), sy + HANDLE * math.sin(a)


def draw_wall(f):
    wall = Px(A)
    wall.rect(0, 0, A - 1, 111, WALL)
    for x in range(0, A, 32):
        wall.rect(x, 0, x, 83, WALL_SEAM)
        for y in range(36, 84, 12):
            wall.put(x + 3, y, RIVET).put(x + 28, y, RIVET)
    wall.rect(0, 84, A - 1, 111, WAINSCOT)
    wall.rect(0, 84, A - 1, 84, WAIN_LINE)
    for x in range(0, A, 16):
        wall.rect(x, 85, x, 111, WAIN_LINE)
    return wall


def draw_floor():
    floor = Px(A)
    floor.rect(0, 112, A - 1, A - 1, FLOOR)
    floor.rect(0, 112, A - 1, 112, FLOOR_HI)
    for y in (118, 125):
        floor.rect(0, y, A - 1, y, FLOOR_LINE)
    for x in range(8, A, 24):
        floor.rect(x, 113, x, 117, FLOOR_LINE)
        floor.rect(x + 12, 119, x + 12, 124, FLOOR_LINE)
    floor.rect(4, 112, 123, 114, SHADOW)  # the belt's shadow
    return floor


PHRASE = "WORK HARD"


def draw_sign(c, f):
    """The marquee: a board, WORK HARD in warm letters that flare on each strike, chasing bulbs."""
    board, letters, bulbs = Px(A), Px(A), Px(A)
    board.rect(6, 4, 121, 29, BOARD).border(6, 4, 121, 29, BOARD_EDGE).border(7, 5, 120, 28, mix(BOARD_EDGE, BOARD, 0.5))
    # Two brackets that hold it to the wall.
    for x in (20, 106):
        board.rect(x, 30, x + 1, 33, STEEL_LO)
    width = text_width(FONT5x7, PHRASE, 2, 2, 8)
    x0 = (A - width) // 2
    hot = c in (5, 6)
    text(letters, FONT5x7, PHRASE, x0 + 1, 11, 2, 2, 8, LETTER_SHADOW)
    text(letters, FONT5x7, PHRASE, x0, 10, 2, 2, 8, LETTER_HOT if hot else LETTER)
    # Bulbs every 5 pixels around the frame; a 2-on 2-off pattern steps one bulb every 2 frames.
    spots = [(x, 5) for x in range(10, 120, 5)] + [(120, y) for y in range(10, 28, 5)]
    spots += [(x, 28) for x in range(115, 8, -5)] + [(7, y) for y in range(25, 8, -5)]
    shift = f // 2
    for i, (x, y) in enumerate(spots):
        on = hot or (i + shift) % 4 < 2
        bulbs.put(x, y, BULB_ON if on else BULB_OFF)
    return board, letters, bulbs


def draw_clock(f):
    clock = Px(A)
    cx, cy, r = 20, 52, 10
    clock.disc(cx, cy, r + 1.4, RIM).disc(cx, cy, r - 0.2, FACE)
    for h in range(12):
        a = math.radians(h * 30)
        n = 2 if h % 3 == 0 else 1
        for d in range(n):
            clock.put(round(cx + (r - 1.5 - d) * math.sin(a)), round(cy - (r - 1.5 - d) * math.cos(a)), TICK)
    clock.line(cx, cy, cx - 4, cy + 2, HAND_HOUR, 1.8)  # the hour hand stays at eight
    a = math.radians(360 * f / LOOP)
    clock.line(cx, cy, cx + 8 * math.sin(a), cy - 8 * math.cos(a), HAND_MIN)
    clock.put(cx, cy, RIM)
    return clock


GAUGE_WIGGLE = [0, 6, -4, 9, 2, -6, 5, -2, 8, -5]


def draw_pipes(f):
    pipes = Px(A)
    # A horizontal pipe to the right of the worker, a riser up to a pressure gauge, a vent.
    pipes.rect(94, 72, A - 1, 75, PIPE).rect(94, 72, A - 1, 72, PIPE_HI).rect(94, 75, A - 1, 75, PIPE_LO)
    pipes.rect(93, 70, 95, 77, PIPE_LO).rect(94, 71, 94, 76, PIPE)  # flange
    pipes.rect(119, 58, 122, 71, PIPE).rect(119, 58, 119, 71, PIPE_HI).rect(122, 58, 122, 71, PIPE_LO)
    pipes.rect(102, 68, 105, 71, PIPE_LO).rect(103, 67, 104, 67, PIPE_LO)  # the vent nozzle
    cx, cy, r = 120.5, 50.5, 7
    pipes.disc(cx, cy, r + 1, RIM).disc(cx, cy, r - 0.5, FACE)
    pipes.rect(cx - 3, cy + 4, cx + 3, cy + 4, "#C9B9A0")
    for t in (-120, -60, 0, 60, 120):
        a = math.radians(t)
        pipes.put(round(cx + 5 * math.sin(a)), round(cy - 5 * math.cos(a)), TICK)
    a = math.radians(40 + GAUGE_WIGGLE[f % len(GAUGE_WIGGLE)] + (20 if f % CYCLE in (5, 6) else 0))
    pipes.line(cx, cy, cx + 5 * math.sin(a), cy - 5 * math.cos(a), HAND_MIN)
    return pipes


def draw_steam(f):
    """A puff from the vent every 20 frames, rising and thinning out."""
    steam = Px(A)
    for start in (0, 20):
        age = (f - start) % LOOP
        if age > 11:
            continue
        rise = age * 2.6
        for k, (ox, oy, r0) in enumerate(((0, 0, 1.6), (-3, 3, 1.2), (3, 2, 1.1))):
            r = r0 + age * 0.35
            cy = 65 - rise + oy * (1 + age * 0.15)
            cx = 103.5 + ox * (1 + age * 0.12) + math.sin(age * 0.7 + k) * 1.2
            shade = STEAM[min(3, age // 3)]
            for y in range(math.floor(cy - r), math.ceil(cy + r) + 1):
                for x in range(math.floor(cx - r), math.ceil(cx + r) + 1):
                    if math.hypot(x - cx, y - cy) <= r and (age < 7 or (x + y + age) % 2 == 0):
                        steam.put(x, y, shade)
    return steam


def draw_belt(f):
    belt = Px(A)
    p = belt_travel(f)
    # The legs and a brace, behind which the worker's boots show.
    for x in (22, 104):
        belt.rect(x, 104, x + 3, 111, STEEL_LO).rect(x, 104, x, 111, STEEL)
        belt.rect(x - 2, 110, x + 5, 111, STEEL_LO)
    belt.rect(26, 107, 103, 108, STEEL_LO)
    # The rubber surface with marks that travel.
    belt.rect(0, BELT_TOP, A - 1, BELT_TOP + 3, RUBBER).rect(0, BELT_TOP, A - 1, BELT_TOP, RUBBER_HI)
    for x in range(A):
        if (x - p) % 20 in (0, 1):
            belt.rect(x, BELT_TOP + 1, x, BELT_TOP + 2, RUBBER_MARK)
    # The steel frame with its rollers and the station's hazard plate.
    belt.rect(0, 96, A - 1, 103, STEEL).rect(0, 96, A - 1, 96, STEEL_HI).rect(0, 103, A - 1, 103, STEEL_LO)
    for x in range(44, 57):
        for y in range(97, 103):
            belt.put(x, y, HAZ_Y if (x + y) % 6 < 3 else HAZ_K)
    belt.border(43, 96, 57, 103, STEEL_LO)
    turn = 2 * math.pi * p / 20
    for rx in range(0, A + 20, 20):
        if 43 <= rx <= 57:
            continue
        belt.disc(rx - 0.5, 99.5, 3.2, HUB).disc(rx - 0.5, 99.5, 2.4, ROLLER)
        belt.rect(rx - 1, 99, rx, 100, HUB)
        belt.put(round(rx - 0.5 + 2 * math.cos(turn)), round(99.5 + 2 * math.sin(turn)), STEEL_HI)
    return belt


def gear(layer, cx, base, body, hi, lo):
    """An upright gear standing on row `base`, 13 pixels tall."""
    cy = base - 6
    for k in range(8):
        a = math.radians(k * 45 + 22.5)
        tx, ty = cx + 5.2 * math.cos(a), cy + 5.2 * math.sin(a)
        layer.rect(round(tx - 1), round(ty - 1), round(tx), round(ty), lo)
    layer.disc(cx - 0.5, cy - 0.5, 5.2, lo).disc(cx - 0.5, cy - 0.5, 4.4, body)
    layer.put(cx - 3, cy - 3, hi).put(cx - 2, cy - 4, hi).put(cx - 4, cy - 2, hi).put(cx - 3, cy - 2, hi)
    layer.rect(cx - 1, cy - 1, cx, cy, lo)


def raw_block(layer, cx, base):
    x0, x1, y0 = cx - 6, cx + 5, base - 7
    layer.rect(x0, y0, x1, base, RAW)
    layer.put(x0, y0, None).put(x1, y0, None)
    layer.rect(x0 + 1, y0, x1 - 1, y0, RAW_HI).rect(x0, y0 + 1, x0, base, RAW_HI)
    layer.rect(x1, y0 + 1, x1, base, RAW_LO).rect(x0, base, x1, base, RAW_LO)
    for dx, dy in ((2, 2), (6, 4), (3, 5), (8, 2), (5, 1)):
        layer.put(x0 + dx, y0 + dy, RAW_LO)
    return layer


def draw_parts(f):
    parts = Px(A)
    c = f % CYCLE
    q = belt_travel(f) % SPACING
    for n in range(-2, 3):
        x = STATION + SPACING * n + q
        if x < -10 or x > A + 10:
            continue
        if x < STATION or (x == STATION and c <= 4):
            raw_block(parts, x, BELT_TOP - 1)
        elif x == STATION and c == 5:
            # The moment of impact: the block is squashed flat and white-hot.
            parts.rect(x - 7, BELT_TOP - 5, x + 6, BELT_TOP - 1, "#FFE680")
            parts.rect(x - 6, BELT_TOP - 5, x + 5, BELT_TOP - 5, "#FFFFFF")
        elif x == STATION and c == 6:
            gear(parts, x, BELT_TOP - 1, "#FFB347", "#FFF6C8", "#E0602A")
        elif x == STATION and c == 7:
            gear(parts, x, BELT_TOP - 1, "#F59A3A", GOLD_HI, "#B5541F")
        else:
            gear(parts, x, BELT_TOP - 1, GOLD, GOLD_HI, GOLD_LO)
    for k in [k for k, v in parts.items() if v is None]:
        del parts[k]
    return parts


def draw_worker(c):
    w = Px(A)
    dy = worker_bob(c)
    # Legs and boots (behind the belt; they show between its legs).
    w.rect(79, 92 + dy, 88, 108, OVER).rect(86, 92 + dy, 88, 108, OVER_LO).rect(83, 99, 83, 108, OVER_LO)
    w.rect(76, 108, 88, 111, BOOT).rect(76, 108, 79, 108, "#55402F")
    # Torso: shirt, then the overalls bib with a strap and a pocket.
    w.rect(77, 59 + dy, 90, 91 + dy, SHIRT).rect(88, 59 + dy, 90, 91 + dy, SHIRT_LO)
    w.put(77, 59 + dy, None).put(90, 59 + dy, None)
    w.rect(77, 66 + dy, 89, 91 + dy, OVER).rect(87, 66 + dy, 89, 91 + dy, OVER_LO)
    w.rect(77, 66 + dy, 87, 66 + dy, OVER_HI)
    w.rect(85, 59 + dy, 86, 65 + dy, OVER).rect(85, 59 + dy, 85, 65 + dy, OVER_HI)
    w.rect(79, 72 + dy, 83, 76 + dy, OVER_LO).rect(79, 72 + dy, 83, 72 + dy, OVER_HI)
    w.rect(77, 80 + dy, 89, 81 + dy, OVER_LO)  # waist seam
    # Neck and head, in profile facing left.
    w.rect(81, 56 + dy, 85, 58 + dy, SKIN).rect(84, 56 + dy, 85, 58 + dy, SKIN_LO)
    strain = c in (4, 5, 6)
    face = [
        "..SSSSSSSHH",
        ".SSSSSSSSHH",
        ".SBBSSSSSHH",
        ".SEESSSLLHH",
        "NSEESSSLLSH",
        "NSSSSSSSLSS",
        ".SSSSSSSSSS",
        ".MMMSSSSSSS",
        ".SSSSSSSSS.",
        "..SSSSSSS..",
    ]
    if strain:
        face[3] = ".SXXSSSLLHH"
        face[4] = "NSSSSSSLLSH"
        face[7] = ".TTTSSSSSSS"
    w.art(76, 47 + dy, face, {"S": SKIN, "H": HAIR, "B": SKIN_DK, "E": SKIN_DK, "X": SKIN_DK, "L": SKIN_LO,
                               "N": SKIN, "M": SKIN_DK, "T": "#FFFFFF"})
    w.put(76, 54 + dy, SKIN_DK) if strain else None
    # The hard hat.
    w.rect(77, 42 + dy, 88, 46 + dy, HAT).put(77, 42 + dy, None).put(88, 42 + dy, None)
    w.rect(78, 41 + dy, 87, 41 + dy, HAT).rect(79, 42 + dy, 82, 43 + dy, HAT_HI)
    w.rect(74, 46 + dy, 89, 46 + dy, HAT_LO).rect(74, 46 + dy, 77, 46 + dy, HAT)
    w.rect(82, 41 + dy, 83, 46 + dy, HAT_HI)  # the ridge
    # A bead of sweat at the temple.
    w.put(80, 48 + dy, SWEAT_HI).put(80, 49 + dy, SWEAT)
    for k in [k for k, v in w.items() if v is None]:
        del w[k]
    return w


def draw_hammer(c):
    """The near arm and the sledge, pivoting at the shoulder."""
    h = Px(A)
    sx, sy = shoulder(c)
    a = math.radians(hammer_angle(c))
    ux, uy = math.cos(a), math.sin(a)
    vx, vy = -uy, ux  # across the handle
    # Handle.
    h.line(sx + 8 * ux, sy + 8 * uy, sx + (HANDLE - 2) * ux, sy + (HANDLE - 2) * uy, WOOD, 2.4)
    # Head: 6 along the handle, 11 across it, shaded on its leading face.
    hx, hy = hammer_head_center(c)
    for y in range(int(hy) - 9, int(hy) + 10):
        for x in range(int(hx) - 9, int(hx) + 10):
            along = (x - hx) * ux + (y - hy) * uy
            across = (x - hx) * vx + (y - hy) * vy
            if abs(along) <= 3 and abs(across) <= 5.5:
                col = HEAD
                if along > 2:
                    col = HEAD_LO
                elif along < -2:
                    col = HEAD_HI
                if abs(across) > 4.5:
                    col = HEAD_LO if across > 0 else HEAD_HI
                h.put(x, y, col)
    # Arm: a short sleeve, then the forearm, then the glove on the handle.
    h.line(sx, sy, sx + 4 * ux, sy + 4 * uy, SHIRT, 4.2)
    h.line(sx + 4 * ux, sy + 4 * uy, sx + 10 * ux, sy + 10 * uy, SKIN, 3.4)
    h.disc(sx + 11 * ux, sy + 11 * uy, 2.1, GLOVE)
    return h


def draw_swoosh(c):
    s = Px(A)
    if c not in (4, 5):
        return s
    sx, sy = shoulder(c)
    span = (293, 212) if c == 4 else (212, 152)
    shades = ["#DDE5EC", "#AEB9C4", "#7E8A97"]
    steps = 30
    for i in range(steps + 1):
        t = i / steps
        a = math.radians(span[0] + (span[1] - span[0]) * t)
        if c == 5 and t > 0.8:
            continue
        shade = shades[0] if t > 0.66 else shades[1] if t > 0.33 else shades[2]
        for r in ((HANDLE + 6, HANDLE + 3) if t > 0.4 else (HANDLE + 5,)):
            s.put(round(sx + r * math.cos(a)), round(sy + r * math.sin(a)), shade)
    return s


IMPACT = (STATION, BELT_TOP - 6)


def sparks_for(k):
    rnd = random.Random(1000 + k)
    out = []
    for _ in range(14):
        side = rnd.choice((-1, 1))
        vx = side * rnd.uniform(1.5, 5.5)
        vy = -rnd.uniform(2.0, 6.5)
        out.append((vx, vy, rnd.uniform(0, 1)))
    return out


def draw_sparks(f):
    fx, sp = Px(A), Px(A)
    for k in range(PARTS):
        fi = k * CYCLE + 5
        age = (f - fi) % LOOP
        if age == 0:
            # The flash: a star of rays at the point of impact.
            x0, y0 = IMPACT
            fx.ring(x0, y0, 7, "#FFE680", 0.45)
            for dx, dy, n in ((1, 0, 14), (-1, 0, 14), (0, -1, 11), (1, -1, 8), (-1, -1, 8)):
                for i in range(1, n + 1):
                    col = "#FFFFFF" if i < n * 0.5 else "#FFE680" if i < n * 0.8 else "#FFB347"
                    fx.put(x0 + dx * i, y0 + dy * i, col)
                    if i < n * 0.4 and dx and dy == 0:
                        fx.put(x0 + dx * i, y0 - 1, col)
            fx.disc(x0, y0, 3.2, "#FFFFFF")
        if age > 6:
            continue
        x0, y0 = IMPACT
        for vx, vy, j in sparks_for(k):
            life = 4 + round(j * 3)
            if age > life:
                continue
            t0, t1 = max(0, age - 0.8), age + 0.2
            pa = (x0 + vx * t0, y0 + vy * t0 + 0.55 * t0 * t0)
            pb = (x0 + vx * t1, y0 + vy * t1 + 0.55 * t1 * t1)
            if pb[1] > BELT_TOP - 1:
                continue
            col = SPARK[min(len(SPARK) - 1, age * len(SPARK) // (life + 1))]
            sp.line(pa[0], pa[1], pb[0], pb[1], col)
            sp.put(round(pb[0]), round(pb[1]), SPARK[0] if age < 2 else col)
    return fx, sp


def draw_sweat(c):
    s = Px(A)
    if c < 6:
        return s
    age = c - 6
    x = 86 + 2.5 * age
    y = 47 - 3 + 1.2 * age * age
    s.put(round(x), round(y), SWEAT_HI).put(round(x), round(y) + 1, SWEAT)
    if age >= 1:
        x2, y2 = 82 + 1.5 * age, 45 + 1.0 * age * age
        s.put(round(x2), round(y2), SWEAT)
    return s


def assembly_line():
    frames = []
    floor = draw_floor()
    for f in range(LOOP):
        c = f % CYCLE
        board, letters, bulbs = draw_sign(c, f)
        flash, sparks = draw_sparks(f)
        frames.append((DURS[c], [
            ("Wall", draw_wall(f)), ("Floor", floor), ("Sign", board), ("Bulbs", bulbs), ("Words", letters),
            ("Clock", draw_clock(f)), ("Pipes and gauge", draw_pipes(f)), ("Steam", draw_steam(f)),
            ("Worker", draw_worker(c)), ("Belt", draw_belt(f)), ("Parts", draw_parts(f)),
            ("Swoosh", draw_swoosh(c)), ("Flash", flash), ("Hammer", draw_hammer(c)), ("Sparks", sparks),
            ("Sweat", draw_sweat(c)),
        ]))
    return A, frames


# =============================================================================================
# Gym reps, 64 x 64

G = 64
FEET_Y = 52  # the soles' row; the platform starts below

G_WALL, G_WALL_LO, G_WALL_LINE = "#2C3340", "#252B36", "#353D4C"
BANNER, BANNER_LO, BANNER_TEXT, BANNER_HOT = "#B3262D", "#7E1A20", "#FFF1E0", "#FFE066"
RACK, RACK_LO, RACK_HOLE = "#4E5866", "#39414D", "#20252D"
PLATFORM, PLATFORM_LO, MAT, MAT_LINE = "#B98A55", "#8E6A40", "#2A2B30", "#34363C"
G_SKIN, G_SKIN_LO, G_SKIN_HOT, G_SKIN_DK = "#D9A07A", "#B07850", "#E8826A", "#4A2A1C"
G_HAIR, BAND, BAND_LO = "#2B1D16", "#F2F2F2", "#C9C9C9"
TANK, TANK_LO = "#1FA39A", "#167870"
SHORTS, SHORTS_LO = "#25324A", "#1A2336"
SHOE, SHOE_LO = "#F0F0F0", "#A8A8B0"
BAR, BAR_HI, BAR_LO = "#B8C0C8", "#E4E9EE", "#7C8590"
PLATE, PLATE_HI, PLATE_LO = "#C8333A", "#E8646A", "#8A1F25"
PLATE2, PLATE2_LO = "#3B6FB6", "#2A5088"
COLLAR = "#D8B23A"
G_SWEAT, G_SWEAT_HI, BREATH = "#8FD0F2", "#E6F7FF", "#C9D6E0"

# One rep: (depth 0..1, duration ms, mood). Mood: calm, strain, grind, lock, exhale.
REP = [
    (0.00, 160, "exhale"),
    (0.00, 160, "calm"),
    (0.00, 220, "calm"),
    (0.12, 90, "calm"),
    (0.32, 90, "calm"),
    (0.58, 90, "calm"),
    (0.84, 100, "strain"),
    (1.00, 160, "strain"),
    (1.00, 140, "grind"),
    (0.93, 140, "grind"),
    (0.78, 120, "grind"),
    (0.55, 90, "grind"),
    (0.30, 80, "strain"),
    (0.08, 80, "strain"),
    (0.00, 110, "lock"),
    (0.00, 150, "lock"),
]


def lerp(a, b, t):
    return a + (b - a) * t


def pose(d):
    """Joint positions for squat depth d (0 standing, 1 at the bottom). Left/right are mirrored."""
    hip_y = lerp(38, 47, d)
    sh_y = lerp(24, 35, d)  # the torso shortens a little as the lifter leans in
    return {
        "hip": (lerp(29.5, 28.5, d), hip_y),
        "knee": (lerp(27.5, 23, d), lerp(45, 44.5, d)),
        "ankle": (27.5, 50),
        "shoulder": sh_y,
    }


def g_wall(beat):
    wall, banner, rack = Px(G), Px(G), Px(G)
    wall.rect(0, 0, G - 1, FEET_Y, G_WALL)
    for y in range(13, FEET_Y, 8):
        wall.rect(0, y, G - 1, y, G_WALL_LINE)
        off = 0 if (y // 8) % 2 else 8
        for x in range(off, G, 16):
            wall.rect(x, y + 1, x, min(y + 7, FEET_Y), G_WALL_LINE)
    wall.rect(0, FEET_Y - 3, G - 1, FEET_Y, G_WALL_LO)
    # The banner, with WORK HARD in 3 x 5 letters; the letters flare at lockout.
    width = text_width(FONT3x5, PHRASE, 1, 1, 3)
    x0 = (G - width) // 2
    banner.rect(x0 - 3, 1, x0 + width + 2, 9, BANNER).rect(x0 - 3, 9, x0 + width + 2, 9, BANNER_LO)
    banner.rect(x0 - 3, 1, x0 + width + 2, 1, "#D0434A")
    banner.put(x0 - 3, 10, BANNER_LO).put(x0 + width + 2, 10, BANNER_LO)  # the hanging tails
    text(banner, FONT3x5, PHRASE, x0, 3, 1, 1, 3, BANNER_HOT if beat else BANNER_TEXT)
    # The squat rack behind the lifter: two uprights with holes and J-hooks.
    for x in (3, 58):
        rack.rect(x, 14, x + 2, FEET_Y, RACK).rect(x + 2, 14, x + 2, FEET_Y, RACK_LO)
        for y in range(17, FEET_Y - 2, 4):
            rack.put(x + 1, y, RACK_HOLE)
        rack.rect(x - 1, FEET_Y - 1, x + 3, FEET_Y, RACK_LO)
    rack.rect(2, 21, 6, 22, RACK_LO).rect(57, 21, 61, 22, RACK_LO)  # J-hooks at standing height
    rack.rect(3, 13, 60, 14, RACK_LO).rect(3, 13, 60, 13, RACK)    # the crossbar on top
    return wall, banner, rack


def g_floor():
    floor = Px(G)
    floor.rect(0, FEET_Y + 1, G - 1, G - 1, MAT)
    for y in (57, 61):
        floor.rect(0, y, G - 1, y, MAT_LINE)
    floor.rect(10, FEET_Y + 1, 53, G - 1, PLATFORM)
    floor.rect(10, FEET_Y + 1, 53, FEET_Y + 1, "#D2A774")
    for x in (24, 39):
        floor.rect(x, FEET_Y + 2, x, G - 1, PLATFORM_LO)
    floor.rect(9, FEET_Y + 1, 9, G - 1, PLATFORM_LO).rect(54, FEET_Y + 1, 54, G - 1, PLATFORM_LO)
    return floor


def mirror(x):
    return G - 1 - x


def g_lifter(d, mood, shake):
    body, face = Px(G), Px(G),
    p = pose(d)
    hot = mood in ("strain", "grind")
    skin = G_SKIN_HOT if mood == "grind" else G_SKIN
    hx, hy = p["hip"]
    kx, ky = p["knee"]
    ax, ay = p["ankle"]
    sy = p["shoulder"]
    # Legs: shins, then thighs, both sides.
    for m in (False, True):
        X = (lambda x: mirror(x)) if m else (lambda x: x)
        body.line(X(kx), ky, X(ax), ay, skin, 4.2)
        body.line(X(hx), hy, X(kx), ky, skin, 5.2)
        # Shoes.
        body.rect(X(ax) - 2.5, FEET_Y - 1, X(ax) + 2.5, FEET_Y, SHOE)
        body.rect(X(ax) - 2.5, FEET_Y, X(ax) + 2.5, FEET_Y, SHOE_LO)
    # Shorts: hips plus the top of each thigh.
    body.rect(25, hy - 5, 38, hy + 1, SHORTS)
    for m in (False, True):
        X = (lambda x: mirror(x)) if m else (lambda x: x)
        tx, ty = lerp(hx, kx, 0.45), lerp(hy, ky, 0.45)
        body.line(X(hx), hy, X(tx), ty, SHORTS, 5.6)
    body.rect(31, hy - 2, 32, hy + 1, SHORTS_LO)
    # Torso: the tank top, the arms and the shoulders.
    top = round(sy)
    waist = round(hy - 5)
    body.rect(25, top, 38, waist, skin)  # shoulders and arms' roots
    body.rect(26, top + 1, 37, waist, TANK).rect(26, top + 1, 27, waist, TANK_LO).rect(36, top + 1, 37, waist, TANK_LO)
    body.rect(29, top, 34, top + 1, skin)  # the neckline
    body.rect(26, waist - 1, 37, waist, TANK_LO)
    # Arms: from the shoulder out and down to the elbow, then up to the hands on the bar.
    bar_y = top - 1
    for m in (False, True):
        X = (lambda x: mirror(x)) if m else (lambda x: x)
        body.line(X(25), top + 1, X(20), top + 6, skin, 3.4)
        body.line(X(20), top + 6, X(19), bar_y + 1, skin, 3.0)
    # Head and neck.
    hd = top - 9
    body.rect(30, hd + 7, 33, top, skin)
    face.rect(28, hd, 35, hd + 7, skin).put(28, hd, None).put(35, hd, None).put(28, hd + 7, None).put(35, hd + 7, None)
    face.rect(28, hd - 1, 35, hd + 1, G_HAIR).put(28, hd - 1, None).put(35, hd - 1, None)
    face.rect(28, hd + 2, 35, hd + 2, BAND).rect(28, hd + 2, 29, hd + 2, BAND_LO)
    face.put(27, hd + 4, skin).put(36, hd + 4, skin)  # ears
    if mood == "calm":
        face.put(30, hd + 4, G_SKIN_DK).put(33, hd + 4, G_SKIN_DK).rect(31, hd + 6, 32, hd + 6, G_SKIN_DK)
    elif mood == "exhale":
        face.put(30, hd + 4, G_SKIN_DK).put(33, hd + 4, G_SKIN_DK).rect(31, hd + 5, 32, hd + 6, G_SKIN_DK)
    elif mood == "lock":
        face.rect(30, hd + 4, 30, hd + 4, G_SKIN_DK).put(33, hd + 4, G_SKIN_DK)
        face.rect(30, hd + 6, 33, hd + 6, "#FFFFFF").put(30, hd + 6, G_SKIN_DK).put(33, hd + 6, G_SKIN_DK)
    else:  # strain, grind: eyes squeezed shut, teeth gritted
        face.rect(29, hd + 4, 30, hd + 4, G_SKIN_DK).rect(33, hd + 4, 34, hd + 4, G_SKIN_DK)
        face.rect(30, hd + 6, 33, hd + 6, "#FFFFFF")
        if mood == "grind":
            face.put(29, hd + 3, G_SKIN_DK).put(34, hd + 3, G_SKIN_DK)
    if hot:
        face.put(29, hd + 5, G_SKIN_HOT if mood != "grind" else "#D8604E").put(34, hd + 5, G_SKIN_HOT if mood != "grind" else "#D8604E")
    for layer in (body, face):
        for k in [k for k, v in layer.items() if v is None]:
            del layer[k]
    if shake:
        face = Px(G).stamp(face, shake, 0)
    return body, face, bar_y


def g_bar(bar_y, bend, shake):
    """The barbell across the shoulders; `bend` droops (or lifts) its ends, `shake` jitters it."""
    bar = Px(G)
    y = bar_y
    for x in range(4, 60):
        off = 0
        if x < 18 or x > 45:
            off = bend
        bar.put(x + shake, y + off, BAR)
        bar.put(x + shake, y + off - 1, BAR_HI if 18 <= x <= 45 else BAR)
    for side in (False, True):
        X = (lambda x: mirror(x)) if side else (lambda x: x)
        cy = y + bend
        # Big plate, small plate, collar (inside to outside: collar, big, small).
        xs = sorted((X(13), X(16)))
        bar.rect(xs[0] + shake, cy - 8, xs[1] + shake, cy + 7, PLATE)
        bar.rect(xs[0] + shake, cy - 8, xs[1] + shake, cy - 8, PLATE_HI)
        bar.rect(xs[0] + shake, cy + 7, xs[1] + shake, cy + 7, PLATE_LO)
        xs = sorted((X(10), X(12)))
        bar.rect(xs[0] + shake, cy - 5, xs[1] + shake, cy + 4, PLATE2)
        bar.rect(xs[0] + shake, cy + 4, xs[1] + shake, cy + 4, PLATE2_LO)
        bar.rect(X(17) + shake, cy - 2, X(17) + shake, cy + 1, COLLAR)
        bar.rect(X(9) + shake, cy - 1, X(9) + shake, cy, COLLAR)
    return bar


def g_hands(bar_y, shake):
    hands = Px(G)
    for x in (19, mirror(19)):
        hands.rect(x - 1 + shake, bar_y - 1, x + 1 + shake, bar_y + 1, G_SKIN)
        hands.put(x + shake, bar_y - 1, G_SKIN_LO)
    return hands


def gym_reps():
    frames = []
    floor = g_floor()
    n = len(REP)
    for i, (d, dur, mood) in enumerate(REP):
        beat = mood == "lock"
        wall, banner, rack = g_wall(beat)
        shake = [0, 1, -1, 1][i % 4] if mood == "grind" else 0
        body, face, bar_y = g_lifter(d, mood, 0)
        # The bar whips: its ends droop at the bottom and kick up at lockout.
        bend = 1 if i in (7, 8) else -1 if i == 14 else 0
        bar = g_bar(bar_y, bend, shake)
        hands = g_hands(bar_y, shake)
        fx = Px(G)
        # Effort lines beside the plates while grinding.
        if mood == "grind":
            for side in (False, True):
                X = (lambda x: mirror(x)) if side else (lambda x: x)
                for k, (dx, dy) in enumerate(((-1, -6), (-2, 0), (-1, 6))):
                    if (i + k) % 2 == 0:
                        x = X(7 + dx)
                        fx.rect(min(x, X(8 + dx)), bar_y + dy, max(x, X(8 + dx)), bar_y + dy, "#E8EEF4")
        hd = round(pose(d)["shoulder"]) - 9
        # Sweat: beads while working, drops flung off at lockout.
        sweat = Px(G)
        if mood in ("strain", "grind"):
            sweat.put(28, hd + 3, G_SWEAT_HI).put(28, hd + 4, G_SWEAT)
            if mood == "grind":
                sweat.put(36, hd + 5, G_SWEAT_HI).put(36, hd + 6, G_SWEAT)
        age = (i - 14) % n
        if age <= 3:
            for side, (vx, vy) in (("l", (-3, -2.2)), ("r", (3.2, -1.8)), ("l2", (-2, -3.2))):
                x = (26 if side.startswith("l") else 37) + vx * age
                y = hd + 3 + vy * age + 0.9 * age * age
                sweat.put(round(x), round(y), G_SWEAT_HI).put(round(x), round(y) + 1, G_SWEAT)
        # Breath: a puff from the mouth on the exhale, drifting up and fading.
        breath = Px(G)
        age = (i - 15) % n
        if age <= 2:
            bx, by = 31.5, hd + 9 - age * 2.5
            r = 1.2 + age * 0.9
            for y in range(math.floor(by - r), math.ceil(by + r) + 1):
                for x in range(math.floor(bx - r), math.ceil(bx + r) + 1):
                    if math.hypot(x - bx, y - by) <= r and (age < 2 or (x + y) % 2 == 0):
                        breath.put(x, y + 2, BREATH if age < 2 else "#9FB0BE")
        # The shadow under the lifter grows as the bar sinks.
        shadow = Px(G)
        shadow.rect(22 - round(d * 2), FEET_Y + 1, 41 + round(d * 2), FEET_Y + 1, PLATFORM_LO)
        frames.append((dur, [
            ("Wall", wall), ("Banner", banner), ("Rack", rack), ("Floor", floor), ("Shadow", shadow),
            ("Barbell", bar), ("Lifter", body), ("Head", face), ("Hands", hands), ("Effort lines", fx),
            ("Sweat", sweat), ("Breath", breath),
        ]))
    return G, frames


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
    for name, build, scale, cols in (("assembly-line", assembly_line, 2, 5), ("gym-reps", gym_reps, 4, 4)):
        size, frames = build()
        with open(os.path.join(HERE, f"{name}.txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(write_script(name, size, frames))
        layers = sorted({len([1 for _, l in stack if l]) for _, stack in frames})
        print(f"{name}.txt: {size}x{size}, {len(frames)} frames, {sum(d for d, _ in frames)} ms, "
              f"layers per frame {layers[0]} to {layers[-1]}")
        if "--preview" in sys.argv:
            preview(name, size, frames, scale, cols)
