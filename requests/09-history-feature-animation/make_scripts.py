"""Request 09: write the action scripts of the two History animations (64x64).

    python make_scripts.py     # writes rewind.txt and time-machine.txt

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run rewind.txt       save:history-rewind.mkpx
    mkpx run time-machine.txt save:history-time-machine.mkpx

Two concepts, offered as alternatives:

- "rewind": the feature itself. A small scene is drawn in six steps. A finger holds the Undo
  tile, the History list opens beside the canvas with one row per step, and taps on its rows
  move the drawing back four steps, forward again, back two, and to the Start.
- "time machine": no interface. An artist walks back along a gallery wall past earlier states
  of the same picture (flat colors, line art, sketch), then leaps forward to the finished one.

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel (rectangle selections, one `FillSelection` per rectangle of one color).

Both loops are seamless: the frame after the last one is the first one.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
W = 64


def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, k):
    return "#%02X%02X%02X" % tuple(round(p + (q - p) * k) for p, q in zip(hex_rgb(a), hex_rgb(b)))


class Px(dict):
    """One layer: a {(x, y): '#RRGGBB'} map of the 64 x 64 canvas."""

    def put(self, x, y, c):
        if 0 <= x < W and 0 <= y < W:
            self[(x, y)] = c

    def rect(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.put(x, y, c)
        return self

    def border(self, x0, y0, x1, y1, c):
        return self.rect(x0, y0, x1, y0, c).rect(x0, y1, x1, y1, c).rect(x0, y0, x0, y1, c).rect(x1, y0, x1, y1, c)

    def ring(self, cx, cy, r, c):
        for y in range(math.floor(cy - r) - 1, math.ceil(cy + r) + 2):
            for x in range(math.floor(cx - r) - 1, math.ceil(cx + r) + 2):
                if abs(math.hypot(x - cx, y - cy) - r) <= 0.5:
                    self.put(x, y, c)
        return self

    def glyph(self, x, y, rows, c):
        for j, row in enumerate(rows):
            for i, ch in enumerate(row):
                if ch == "#":
                    self.put(x + i, y + j, c)
        return self

    def stamp(self, pixels, dx=0, dy=0):
        for (x, y), c in pixels.items():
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


def write_script(title, frames):
    """frames: list of (duration_ms, [(layer name, Px), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 09, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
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
# The picture both animations are about: a house under a sun, in six steps.

SKY, SUN, GRASS, WALL, ROOF, WOOD, GLASS = "#7CC8F8", "#FFD23F", "#5DBB63", "#F2E2C4", "#C8553D", "#7A4B2A", "#3D6FB0"
STEP_NAMES = ["Sky", "Sun", "Ground", "House", "Roof", "Door and windows"]
STEP_COLORS = [SKY, SUN, GRASS, WALL, ROOF, WOOD]


def scene_steps(size):
    """The six steps as pixel maps in a size x size square (designed on a 37 grid)."""
    k = size / 37

    def r(v):
        return int(round(v * k))

    def box(x0, y0, x1, y1, c):
        return {(x, y): c for y in range(r(y0), r(y1 + 1)) for x in range(r(x0), r(x1 + 1))
                if 0 <= x < size and 0 <= y < size}

    sky = box(0, 0, 36, 36, SKY)
    sun = {(x, y): SUN for y in range(size) for x in range(size)
           if math.hypot((x + 0.5) / k - 28.5, (y + 0.5) / k - 8.5) <= 4.6}
    ground = box(0, 27, 36, 36, GRASS)
    house = box(8, 16, 22, 29, WALL)
    roof = {}
    for y in range(r(6), r(16)):
        t = (y + 0.5) / k
        half = (t - 6) * 10 / 10 + 0.5  # the roof widens one unit per unit down from its tip
        for x in range(size):
            if abs((x + 0.5) / k - 15.5) <= half:
                roof[(x, y)] = ROOF
    details = box(14, 23, 16, 29, WOOD)
    details.update(box(10, 19, 12, 21, GLASS))
    details.update(box(18, 19, 20, 21, GLASS))
    return [sky, sun, ground, house, roof, details]


def edge(shape):
    """The pixels of a shape that touch something outside it."""
    return {p for p in shape if any((p[0] + dx, p[1] + dy) not in shape for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))}


# ---------------------------------------------------------------------------------------------
# Rewind: the History list itself

BACK, CARD_EDGE, PAPER = "#1B1D22", "#3A3E47", "#F4F4F0"
PANEL, PANEL_HEAD, ROW_NOW, MARK = "#262A31", "#323843", "#2E4A66", "#6EA8E0"
TILE, TILE_EDGE, TILE_ON, INK = "#2A2E36", "#3A3E47", "#FFC107", "#D8DCE4"
SKIN, SKIN_EDGE, RING = "#FFFFFF", "#15171B", "#FFFFFF"

GLYPHS = {
    "fill": ["###", "###", "###"],
    "circle": [".#.", "#.#", ".#."],
    "square": ["###", "#.#", "###"],
    "triangle": ["..#", ".##", "###"],
    "pencil": ["..#", ".#.", "#.."],
    "start": ["...", ".#.", "..."],
}
STEP_TOOLS = ["fill", "circle", "fill", "square", "triangle", "pencil"]
UNDO = ["..#..", ".##..", "#####", ".##.#", "..#.#"]
REDO = [row[::-1] for row in UNDO]
TOOL_TILES = ["undo", "redo", "fill", "circle", "square", "triangle", "pencil"]
FINGER = [".DD...", "DWWD..", "DWWD..", "DWWDD.", "DWWWWD", "DWWWWD", "DWWWWD", ".DWWD.", "..DD.."]

DRAWING = 37  # the drawing is 37 x 37 inside a 39 x 39 card
CARD_Y = 3
TILE_Y = 50


def tile_x(i):
    return 4 + 8 * i


def tile_center(name):
    return tile_x(TOOL_TILES.index(name)) + 3, TILE_Y + 4


def row_top(slot):
    """Slot 0 is the Start, at the bottom; slot k is step k."""
    return 36 - 5 * slot


def rewind_frame(dur, state, card_x, tool=None, wipe=1.0, panel_x=None, finger=None, ring=0.0, held=False):
    """state: steps applied. wipe: how much of the newest step is drawn yet. panel_x: the list's
    left edge when it is on screen. finger: its hot spot. ring: the tap ring's radius."""
    backdrop = Px().rect(0, 0, W - 1, W - 1, BACK)

    canvas = Px().border(card_x, CARD_Y, card_x + 38, CARD_Y + 38, CARD_EDGE)
    canvas.rect(card_x + 1, CARD_Y + 1, card_x + 37, CARD_Y + 37, PAPER)

    steps = scene_steps(DRAWING)
    drawn = []
    for k in range(state):
        layer = Px()
        shape = steps[k]
        if k == state - 1 and wipe < 1:
            ys = sorted({y for _, y in shape})
            cut = ys[0] + (ys[-1] - ys[0] + 1) * wipe
            shape = {p: c for p, c in shape.items() if p[1] < cut}
        layer.stamp(shape, card_x + 1, CARD_Y + 1)
        drawn.append((STEP_NAMES[k], layer))

    toolbar = Px()
    for i, name in enumerate(TOOL_TILES):
        x = tile_x(i)
        on = name == tool or (held and name == "undo")
        toolbar.rect(x, TILE_Y, x + 6, TILE_Y + 8, TILE).border(x, TILE_Y, x + 6, TILE_Y + 8, TILE_ON if on else TILE_EDGE)
        if name in ("undo", "redo"):
            # Redo wakes up once steps have been undone (the list is open by then).
            can = state > 0 if name == "undo" else (panel_x is not None and state < 6)
            toolbar.glyph(x + 1, TILE_Y + 2, UNDO if name == "undo" else REDO, INK if can or on else mix(INK, TILE, 0.6))
        else:
            toolbar.glyph(x + 2, TILE_Y + 3, GLYPHS[name], INK)

    panel, rows, marker = Px(), Px(), Px()
    if panel_x is not None:
        x = panel_x
        panel.rect(x, CARD_Y, x + 18, CARD_Y + 38, PANEL).rect(x, CARD_Y, x + 18, CARD_Y + 2, PANEL_HEAD)
        panel.rect(x + 7, CARD_Y + 1, x + 11, CARD_Y + 1, mix(INK, PANEL_HEAD, 0.5))  # the sheet's handle
        for slot in range(7):
            y = row_top(slot)
            undone = slot > state
            if slot == state:
                rows.rect(x, y, x + 18, y + 4, ROW_NOW)
                marker.glyph(x + 1, y + 1, ["#.", "##", "#."], MARK)
            fade = 0.68 if undone else 0.0
            tool_name = "start" if slot == 0 else STEP_TOOLS[slot - 1]
            color = "#8A909C" if slot == 0 else STEP_COLORS[slot - 1]
            rows.glyph(x + 4, y + 1, GLYPHS[tool_name], mix(INK, PANEL, fade))
            rows.rect(x + 9, y + 1, x + 16, y + 3, mix(color, PANEL, fade))

    hand, tap = Px(), Px()
    if finger is not None:
        fx, fy = finger
        for j, row in enumerate(FINGER):
            for i, ch in enumerate(row):
                if ch != ".":
                    hand.put(fx - 1 + i, fy - 1 + j, SKIN if ch == "W" else SKIN_EDGE)
        if ring:
            tap.ring(fx + 0.5, fy + 0.5, ring, RING)

    stack = [("Backdrop", backdrop), ("Canvas", canvas)] + drawn + [
        ("Toolbar", toolbar), ("History", panel), ("Steps", rows), ("Marker", marker), ("Tap", tap), ("Finger", hand)]
    return dur, stack


def lerp(a, b, t):
    return (round(a[0] + (b[0] - a[0]) * t), round(a[1] + (b[1] - a[1]) * t))


def rewind():
    frames = []
    centered, left, shown = 12, 2, 43

    frames.append(rewind_frame(600, 0, centered))

    # The drawing is made, one step at a time.
    for k in range(1, 7):
        for wipe, dur in ((0.34, 110), (0.67, 110), (1.0, 320)):
            frames.append(rewind_frame(dur, k, centered, tool=STEP_TOOLS[k - 1], wipe=wipe))
    frames.append(rewind_frame(500, 6, centered))

    # A finger holds the Undo tile; the list opens beside the canvas.
    undo = tile_center("undo")
    away = (34, 66)
    for t in (0.4, 0.75, 1.0):
        frames.append(rewind_frame(100, 6, centered, finger=lerp(away, undo, t)))
    for ring in (2.0, 3.5, 5.0):
        frames.append(rewind_frame(140, 6, centered, finger=undo, ring=ring, held=True))
    for t in (1 / 3, 2 / 3, 1.0):
        frames.append(rewind_frame(90 if t < 1 else 500, 6, round(centered + (left - centered) * t),
                                   panel_x=round(W + (shown - W) * t), finger=undo))

    # Taps on its rows: back four steps, forward again, back two, and to the Start.
    at, state = undo, 6
    for target in (2, 6, 4, 0):
        spot = (shown + 12, row_top(target) + 2)
        for t in (0.35, 0.7, 1.0):
            frames.append(rewind_frame(100, state, left, panel_x=shown, finger=lerp(at, spot, t)))
        frames.append(rewind_frame(120, state, left, panel_x=shown, finger=spot, ring=1.6))
        frames.append(rewind_frame(130, target, left, panel_x=shown, finger=spot, ring=3.6))
        frames.append(rewind_frame(750, target, left, panel_x=shown, finger=spot))
        at, state = spot, target

    # The list closes; the next loop draws again from the Start.
    for t in (1 / 3, 2 / 3):
        frames.append(rewind_frame(90, 0, round(left + (centered - left) * t),
                                   panel_x=round(shown + (W - shown) * t), finger=lerp(at, (66, 60), t)))
    return frames


# ---------------------------------------------------------------------------------------------
# Time machine: an artist walks back along the earlier states of the picture

WALLPAPER, STRIPE, SKIRT, FLOOR, FLOOR_LINE = "#3B2F4A", "#44375A", "#241C2E", "#6B4A3A", "#5A3D30"
GOLD, GOLD_DARK, PAPER2, LINE, PENCIL = "#D9A441", "#9C7225", "#F4F0E6", "#2B2B33", "#B9B4AA"
BERET, FACE, SMOCK, LEGS, TRAIL = "#B03A48", "#F2C9A0", "#3F7FBF", "#2B2B33", "#8FD3FF"

PICTURE = 20          # each picture is 20 x 20 in a 24 x 24 frame
SPACING = 44          # between picture centers, in world pixels
LAST = 3              # index of the finished picture; 0 is the sketch
FLOOR_Y = 48


def picture(stage):
    """The picture at one stage of its making, as a 20 x 20 pixel map."""
    steps = scene_steps(PICTURE)
    out = {(x, y): PAPER2 for y in range(PICTURE) for x in range(PICTURE)}
    if stage == 3:
        for s in steps:
            out.update(s)
    elif stage == 2:  # flat colors: no sun, no door, no windows yet
        for i in (0, 2, 3, 4):
            out.update(steps[i])
    elif stage == 1:  # line art
        for i in (1, 3, 4):
            for p in edge(steps[i]):
                out[p] = LINE
        for x in range(PICTURE):
            out[(x, min(y for _, y in steps[2]))] = LINE
    else:  # the first sketch: a few broken pencil strokes
        for i in (3, 4):
            for (x, y) in edge(steps[i]):
                if (x + y) % 3:
                    out[(x, y)] = PENCIL
    return out


ARTIST = {
    # facing right; '.' empty, B beret, F face, S smock, L legs
    "stand": [".BBB.", "BBBB.", ".FFF.", ".FFF.", ".SSS.", "SSSSS", ".SSS.", ".SSS.", ".L.L.", ".L.L."],
    "step": [".BBB.", "BBBB.", ".FFF.", ".FFF.", ".SSS.", "SSSSS", ".SSS.", ".SSS.", "L...L", "L...L"],
    "jump": [".BBB.", "BBBB.", ".FFF.", "SFFFS", "SSSSS", ".SSS.", ".SSS.", ".SSS.", "L...L", "....."],
}
ARTIST_COLORS = {"B": BERET, "F": FACE, "S": SMOCK, "L": LEGS}


def artist(layer, x, feet_y, pose, left, tint=None):
    rows = ARTIST[pose]
    for j, row in enumerate(rows):
        if left:
            row = row[::-1]
        for i, ch in enumerate(row):
            if ch != ".":
                layer.put(x + i, feet_y - len(rows) + 1 + j, tint or ARTIST_COLORS[ch])


def gallery_frame(dur, cam, pose="stand", left=False, lift=0, glow=None, trail=(), dust=0):
    """cam: the world x at the left edge of the screen. lift: how high the artist is off the floor."""
    wall, floor, pictures, plaques, ghosts, hero, puff = (Px() for _ in range(7))
    for x in range(W):
        wx = x + cam
        wall.rect(x, 0, x, FLOOR_Y - 3, STRIPE if wx % 11 in (0, 1) else WALLPAPER)
        wall.rect(x, FLOOR_Y - 2, x, FLOOR_Y - 1, SKIRT)
        floor.rect(x, FLOOR_Y, x, W - 1, FLOOR)
        for y in range(FLOOR_Y, W):
            if (wx + (y - FLOOR_Y) * 2) % 16 == 0 or (y - FLOOR_Y) % 8 == 7:
                floor.put(x, y, FLOOR_LINE)

    for i in range(LAST + 1):
        cx = 32 + SPACING * i - cam
        x0, y0 = cx - 12, 6
        if x0 > W or x0 + 23 < 0:
            continue
        lit = glow == i
        pictures.rect(x0, y0, x0 + 23, y0 + 23, "#FFE08A" if lit else GOLD)
        pictures.border(x0, y0, x0 + 23, y0 + 23, GOLD_DARK).border(x0 + 1, y0 + 1, x0 + 22, y0 + 22, "#FFE08A" if lit else GOLD)
        pictures.stamp(picture(i), x0 + 2, y0 + 2)
        # A plaque under each picture: one pip per stage reached, like steps in a list.
        for n in range(LAST + 1):
            plaques.rect(cx - 7 + 4 * n, 33, cx - 5 + 4 * n, 34, GOLD if n <= i else SKIRT)

    for dx, lift_then, strength in trail:
        artist(ghosts, 29 + dx, FLOOR_Y - 1 - lift_then, "jump", False, tint=mix(TRAIL, WALLPAPER, strength))
    artist(hero, 29, FLOOR_Y - 1 - lift, pose, left)
    if dust:
        for dx in (-3 - dust, 7 + dust):
            puff.rect(29 + dx, FLOOR_Y - 1, 29 + dx + 1, FLOOR_Y - 1, "#D8CFC4")

    return dur, [("Wall", wall), ("Floor", floor), ("Pictures", pictures), ("Plaques", plaques),
                 ("Trail", ghosts), ("Artist", hero), ("Dust", puff)]


def time_machine():
    frames = []
    home = SPACING * LAST  # the camera position that centers the finished picture

    frames.append(gallery_frame(700, home, glow=LAST))
    frames.append(gallery_frame(250, home, left=True))

    # Walk back, one picture at a time, with a look at each.
    cam, n = home, 0
    for stop in range(LAST - 1, -1, -1):
        while cam > SPACING * stop:
            cam -= 4
            n += 1
            frames.append(gallery_frame(90, cam, pose="step" if n % 2 else "stand", left=True))
        frames.append(gallery_frame(450, cam, left=True, glow=stop))
    frames.append(gallery_frame(300, cam))  # turns around at the first sketch

    # One leap forward, all the way to the finished picture.
    hops = 9
    prev = []
    for i in range(1, hops + 1):
        t = i / hops
        ease = t * t * (3 - 2 * t)
        now = round(home * ease / 4) * 4 if i < hops else home
        lift = round(14 * math.sin(math.pi * t))
        trail = [(-(now - c), l, 0.25 + 0.3 * age) for age, (c, l) in enumerate(reversed(prev[-3:]))]
        trail = [g for g in trail if -40 < g[0] < 0]
        frames.append(gallery_frame(70, now, pose="jump" if i < hops else "stand", lift=lift if i < hops else 0, trail=trail,
                                    dust=1 if i == hops else 0))
        prev.append((now, lift))
    frames.append(gallery_frame(120, home, dust=2))
    return frames


if __name__ == "__main__":
    for name, build in (("rewind", rewind), ("time-machine", time_machine)):
        frames = build()
        with open(os.path.join(HERE, f"{name}.txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(write_script(f"history-{name}", frames))
        layers = sorted({len([1 for _, l in stack if l]) for _, stack in frames})
        print(f"{name}.txt: {len(frames)} frames, {sum(d for d, _ in frames)} ms, layers per frame {layers[0]} to {layers[-1]}")
