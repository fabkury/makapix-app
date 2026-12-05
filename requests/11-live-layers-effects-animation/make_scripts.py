"""Request 11: write the action scripts of three animations about Live layers and Effects.

    python make_scripts.py            # writes six scripts: three animations, two builds of each

The scripts are plain Makapix Editor DSL. Each animation is written twice:

    NAME.txt          built with real Live layers (Shape, Line) and real Effects; saved as v11
    NAME-pixels.txt   the same script, then every Effect applied and every Live layer
                      rasterized, frame by frame; saved as v10, which shipped apps open

    MKPX_LIVE=1 mkpx run NAME.txt        save:NAME.mkpx assert.roundtrip
    mkpx run NAME-pixels.txt             save:NAME-pixels.mkpx assert.roundtrip

- "look follows the art" (64 x 64): a slime hops in a loop on one Pixel layer while Effects
  are added to that layer one hop at a time: Outline, Drop shadow, Gradient overlay, HSV (the
  hue turns once per hop), then Palettize and a second Outline with the HSV switched off.
- "keep live" (128 x 128): a triangle Draft, a tap on the Commit pill's third button, and the
  Draft is a Shape layer. It takes an Outline and a Drop shadow, then is reopened and resized,
  skewed, turned and recolored while both keep up.
- "neon sign" (128 x 128): a sign made only of Shape and Line layers with Effects: stacked
  translucent Outlines for the glow, an HSV Effect that turns the hue once per loop, a
  Transform that spins the twinkles, a Drop shadow under the board.

A layer is either a pixel map (the engine paints it as rectangle fills) or one figure kept
live with `ShapeKeepLive()`. Effects are added with `AddEffect` and switched with `SetEffectOn`.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))


def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, k):
    return "#%02X%02X%02X" % tuple(round(p + (q - p) * k) for p, q in zip(hex_rgb(a), hex_rgb(b)))


def lerp(a, b, k):
    return a + (b - a) * k


class Px(dict):
    """A Pixel layer's content: a {(x, y): '#RRGGBB'} map of a size x size canvas."""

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

    def round_rect(self, x0, y0, x1, y1, r, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                cx = min(max(x, x0 + r), x1 - r)
                cy = min(max(y, y0 + r), y1 - r)
                if math.hypot(x - cx, y - cy) <= r + 0.3:
                    self.put(x, y, c)
        return self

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

    def line(self, x0, y0, x1, y1, c, dash=None, phase=0):
        n = max(abs(round(x1) - round(x0)), abs(round(y1) - round(y0)), 1)
        for i in range(n + 1):
            if dash and (i + phase) % dash >= dash // 2:
                continue
            self.put(round(x0 + (x1 - x0) * i / n), round(y0 + (y1 - y0) * i / n), c)
        return self

    def art(self, x, y, rows, colors):
        """Stamp character art: each character maps to a color in `colors`; others are empty."""
        for j, row in enumerate(rows):
            for i, ch in enumerate(row):
                if ch in colors:
                    self.put(x + i, y + j, colors[ch])
        return self


class Shape:
    """One figure of the Rectangle, Ellipse, Triangle or Line tool, kept live."""

    def __init__(self, kind, x0, y0, x1, y1, color, fill=True, width=1, rot=0, tip=0):
        self.kind, self.box, self.color = kind, (int(x0), int(y0), int(x1), int(y1)), color
        self.fill, self.width, self.rot, self.tip = fill, width, int(rot), int(tip)

    def draft(self):
        x0, y0, x1, y1 = self.box
        color = self.color if len(self.color) == 9 else self.color + "FF"
        return (f"SelectTool({self.kind}); SetShapeFill({'true' if self.fill else 'false'}); "
                f"SetLineWidth({self.width}); SetPrimaryColor({color}); ShapeSet({x0},{y0},{x1},{y1}); "
                f"SetShapeRotation({self.rot}); SetTriangleTip({self.tip})")


class Layer:
    """content: a Px (Pixel layer) or a Shape (Live layer). fx: a list of Effect specs; a spec
    that starts with '-' is added and then switched off. stamp: a Shape committed the plain
    way onto a Pixel layer (a Draft that is not live yet)."""

    def __init__(self, name, content, fx=(), blend=None, opacity=None, stamp=None):
        self.name, self.content, self.fx, self.blend, self.opacity, self.stamp = name, content, list(fx), blend, opacity, stamp

    @property
    def live(self):
        return isinstance(self.content, Shape)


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


def write_script(title, size, frames, flat):
    """frames: list of (duration_ms, [Layer, ...]) bottom layer first. The bottom layer of
    every frame is a Pixel layer. With `flat`, each frame ends by turning its Effects and Live
    layers into pixels, so the drawing can be saved in the v10 format."""
    out = []
    total = sum(d for d, _ in frames)
    kind = "applied to pixels (v10)" if flat else "Live layers and Effects (v11, MKPX_LIVE=1)"
    out.append(f"# Request 11, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop, {kind}.")
    out.append(f"NewDocument({size}, {size})")
    out.append("SetAA(false)")
    for f, (dur, stack) in enumerate(frames):
        stack = [l for l in stack if l.live or l.content or l.stamp]
        assert stack and not stack[0].live, "the bottom layer must be a Pixel layer"
        if f:
            out.append("AddFrame()")
        out.append(f"SetActiveFrame({f}); SetFrameDuration({f},{dur})")
        # Layers, bottom up. Keep live puts the new layer just above the active layer and
        # leaves the active layer alone, so a run of Live layers is made from its top down,
        # all above the Pixel layer under the run.
        i = 0
        while i < len(stack):
            if not stack[i].live:
                if i:
                    out.append(f"SetActiveLayer({i - 1}); AddLayer()")
                i += 1
                continue
            j = i
            while j < len(stack) and stack[j].live:
                j += 1
            out.append(f"SetActiveLayer({i - 1})")
            for k in range(j - 1, i - 1, -1):
                out.append(stack[k].content.draft() + "; ShapeKeepLive()")
            i = j
        for i, layer in enumerate(stack):
            out.append(f"RenameLayer({i}, {layer.name})")
            if layer.live:
                continue
            out.append(f"SetActiveLayer({i})")
            if layer.content:
                out.append("SelectTool(SelectRect)")
                color = None
                for x0, y0, x1, y1, c in rects(layer.content):
                    if c != color:
                        out.append(f"SetPrimaryColor({c}FF)")
                        color = c
                    out.append(f"Stroke([({x0},{y0}),({x1},{y1})]); FillSelection(); SelectNone()")
            if layer.stamp:
                out.append(layer.stamp.draft() + "; ShapeCommit()")
        for i, layer in enumerate(stack):
            for k, spec in enumerate(layer.fx):
                out.append(f"AddEffect({i},{spec.lstrip('-')})")
                if spec.startswith("-"):
                    out.append(f"SetEffectOn({i},{k},false)")
            if layer.blend:
                out.append(f"SetLayerBlend({i},{layer.blend})")
            if layer.opacity is not None:
                out.append(f"SetLayerOpacity({i},{layer.opacity})")
        if flat:
            for i, layer in enumerate(stack):
                if layer.fx:
                    out.append(f"ApplyEffects({i})")
                elif layer.live:
                    out.append(f"RasterizeLayer({i})")
    out.append("SetActiveFrame(0)")
    return "\n".join(out) + "\n"


FONT3x5 = {
    "f": [".XX", "X..", "XX.", "X..", "X.."],
    "x": ["...", "X.X", ".X.", "X.X", "..."],
}


def text3x5(px, x, y, s, c):
    for ch in s:
        px.art(x, y, FONT3x5[ch], {"X": c})
        x += 4
    return px


# ---------------------------------------------------------------------------------------------
# 1. The look follows the art (64 x 64)

S_BODY, S_DARK, S_LIGHT, S_INK = "#E4F3EA", "#A7C4BC", "#FFFFFF", "#16162E"
HOP = [  # width, height, lift, eye height, drops (dx, dy)
    (22, 11, 0, 2, [(15, 1)]),
    (14, 18, 3, 3, []),
    (15, 17, 11, 3, []),
    (18, 14, 16, 3, []),
    (18, 14, 15, 3, []),
    (15, 17, 8, 3, []),
    (26, 8, 0, 1, [(15, 3), (11, 6)]),
    (20, 13, 0, 2, [(19, 6), (14, 9), (17, 2)]),
]


def slime(k):
    w, h, lift, eye, drops = HOP[k]
    px = Px(64)
    cx, base = 32, 47 - lift
    for dy in range(h):
        t = dy / max(h - 1, 1)
        hw = (w / 2) * (1 - t ** 2.4) ** 0.5
        xa, xb = round(cx - hw), round(cx + hw) - 1
        for x in range(xa, xb + 1):
            c = S_BODY
            if dy < 2 or x > xb - 2:
                c = S_DARK
            px.put(x, base - dy, c)
    hy = base - round(h * 0.72)
    hx = cx - round(w * 0.24)
    px.rect(hx, hy, hx + 1, hy, S_LIGHT).put(hx - 1, hy + 1, S_LIGHT)
    ey = base - round(h * 0.52)
    for ex in (cx - 5, cx + 2):
        px.rect(ex, ey, ex + 1, ey + eye - 1, S_INK)
        if eye > 1:
            px.put(ex, ey, "#FFFFFF")
    if h >= 12:
        px.rect(cx - 1, ey + eye + 1, cx, ey + eye + 1, S_INK)
    for dx, dy in drops:
        for s in (-1, 1):
            x = cx + s * dx
            px.put(x, 47 - dy, S_BODY)
            if dy > 2:
                px.put(x, 46 - dy, S_BODY)
    return px


def backdrop_look():
    px = Px(64)
    px.rect(0, 0, 63, 63, "#2B2858")
    px.disc(32, 30, 23, "#343169")
    px.disc(32, 30, 15, "#3D3A7A")
    px.rect(0, 49, 63, 63, "#1C1A3C")
    px.rect(0, 49, 63, 49, "#4E4B96")
    return px


CHIP_ICONS = {
    "outline": ["XXXXX", "X...X", "X.o.X", "X...X", "XXXXX"],
    "shadow": ["XXX..", "XXXo.", "XXXo.", ".ooo.", "....."],
    "gradient": ["XXooa", "XXooa", "XXooa", "XXooa", "XXooa"],
    "hsv": ["rrggb", "rrggb", "yyccm", "yyccm", "....."],
    "palettize": ["11.22", "11.22", ".....", "33.44", "33.44"],
}
CHIP_ORDER = ["outline", "shadow", "gradient", "hsv", "palettize"]


def chips(state, pop):
    """state: {name: 'on' | 'off' | None}. pop: the chip that was just switched on."""
    px = Px(64)
    for i, name in enumerate(CHIP_ORDER):
        x = 4 + i * 12
        st = state.get(name)
        if st == "on":
            bg, edge, ink, soft, faint = "#F2F2FA", "#FFFFFF", "#22224A", "#8A8AB8", "#C8C8E0"
        else:
            bg, edge, ink, soft, faint = "#2A2854", "#3A3870", "#55538E", "#45437A", "#3A3870"
        if name == pop:
            edge = "#FFD23F"
        px.rect(x, 53, x + 8, 61, bg).border(x, 53, x + 8, 61, edge)
        colors = {"X": ink, "o": soft, "a": faint}
        if st == "on":
            colors.update({"r": "#E8443A", "g": "#3FBF5F", "b": "#3A6FE0", "y": "#F2C12E", "c": "#35C4D8", "m": "#D04FC0",
                           "1": "#0F380F", "2": "#306230", "3": "#8BAC0F", "4": "#C4DC4A"})
        else:
            colors.update({ch: ink for ch in "rgbycm1234"})
        px.art(x + 2, 55, CHIP_ICONS[name], colors)
        if st == "off":  # in the list, switched off
            px.line(x + 1, 60, x + 7, 54, "#E8443A")
    return px


def fx_badge(lit):
    px = Px(64)
    bg, ink = ("#FFD23F", "#22224A") if lit else ("#2A2854", "#55538E")
    px.round_rect(50, 3, 60, 11, 2, bg)
    text3x5(px, 52, 5, "fx", ink)
    return px


def look_follows_art():
    outline = "outline,#16162EFF,outside,round,1"
    shadow = "shadow,#0A0A2080,3,3"
    gradient = "gradient,Linear,0,12,0,47,255,Multiply,linear,4,#FFE45CFF@0,#FF8A3CFF@500,#F0468CFF@1000"
    gameboy = "palettize,-1,dither,#0F380F,#306230,#8BAC0F,#C4DC4A"
    white = "outline,#FFFFFFFF,outside,round,1"
    phases = [
        ({}, lambda k: []),
        ({"outline": "on"}, lambda k: [outline]),
        ({"outline": "on", "shadow": "on"}, lambda k: [outline, shadow]),
        ({"outline": "on", "shadow": "on", "gradient": "on"}, lambda k: [gradient, outline, shadow]),
        ({"outline": "on", "shadow": "on", "gradient": "on", "hsv": "on"},
         lambda k: [gradient, f"hsv,{hue_of(k, 8)},0,0", outline, shadow]),
        ({"outline": "on", "shadow": "on", "gradient": "on", "hsv": "off", "palettize": "on"},
         lambda k: [gradient, "-hsv,900,0,0", gameboy, outline, white, shadow]),
    ]
    order = [None, "outline", "shadow", "gradient", "hsv", "palettize"]
    frames = []
    back = backdrop_look()
    for p, (state, fx) in enumerate(phases):
        for k in range(8):
            pop = order[p] if k == 0 else None
            frames.append((90 if k not in (3, 4) else 110, [
                Layer("Backdrop", back),
                Layer("Slime", slime(k), fx=fx(k)),
                Layer("Effect chips", chips(state, pop)),
                Layer("fx mark", fx_badge(bool(state))),
            ]))
    return frames


def hue_of(k, n):
    """The HSV Effect's hue for step k of n: one whole turn per n steps, in tenths of a degree
    inside the Effect's range of -1800 to 1800."""
    h = round(3600 * k / n)
    return h if h <= 1800 else h - 3600


# ---------------------------------------------------------------------------------------------
# 2. Keep live (128 x 128)

PAPER_A, PAPER_B = "#ECECF4", "#DCDCE8"


def screen_kl():
    px = Px(128)
    px.rect(0, 0, 127, 127, "#15151F")
    px.rect(6, 6, 97, 121, "#0C0C14")
    for y in range(8, 120):
        for x in range(8, 96):
            px.put(x, y, PAPER_A if ((x - 8) // 8 + (y - 8) // 8) % 2 == 0 else PAPER_B)
    return px


def mini_triangle(px, x, y, c):
    for j in range(9):
        hw = j // 2
        px.rect(x + 5 - hw, y + j, x + 5 + hw, y + j, c)


def layer_strip(shape_color=None, pop=False, fx=False, fx_pop=False, editing=False):
    """The layer strip at the right: the Background chip, and the Shape layer's chip above it
    with its kind badge and, once it has Effects, the fx mark."""
    px = Px(128)
    px.rect(101, 6, 123, 121, "#1E1E2C")
    # Background chip
    px.rect(103, 34, 121, 52, PAPER_B).border(103, 34, 121, 52, "#50506E" if shape_color else "#FFFFFF")
    for y in range(35, 52):
        for x in range(104, 121):
            if ((x - 104) // 4 + (y - 35) // 4) % 2 == 0:
                px.put(x, y, PAPER_A)
    if shape_color:
        edge = "#FFD23F" if pop else ("#6FA8FF" if editing else "#FFFFFF")
        px.rect(103, 10, 121, 28, "#FFFFFF" if pop else PAPER_A).border(103, 10, 121, 28, edge)
        if not pop:
            mini_triangle(px, 107, 13, shape_color)
            # kind badge: a small figure mark
            px.rect(104, 22, 110, 27, "#3A6FB0")
            px.art(105, 23, [".X.X.", "X.X.X", "XXX.X", ".....", ], {"X": "#FFFFFF"})
            if fx:
                px.rect(112, 22, 120, 27, "#FFFFFF" if fx_pop else "#FFD23F")
                px.art(113, 22, [".XX....", "X......", "XX.X.X.", "X...X..", "X..X.X."], {"X": "#22224A"})
    return px


def pill(dy=0, lit=None):
    """The Commit pill over the canvas's bottom-left corner: cancel, commit, Keep live."""
    px = Px(128)
    y = 100 + dy
    px.round_rect(11, y, 71, y + 17, 6, "#26263A")
    buttons = [("cancel", 22, "#B03A3A"), ("commit", 41, "#30A050"), ("keep", 60, "#3A6FB0")]
    for name, cx, color in buttons:
        cy = y + 8
        on = lit == name
        px.disc(cx + 0.5, cy + 0.5, 7.2, "#FFFFFF" if on else color)
        ink = color if on else "#FFFFFF"
        if name == "cancel":
            px.line(cx - 3, cy - 3, cx + 4, cy + 4, ink).line(cx - 2, cy - 3, cx + 4, cy + 3, ink)
            px.line(cx + 4, cy - 3, cx - 3, cy + 4, ink).line(cx + 3, cy - 3, cx - 3, cy + 3, ink)
        elif name == "commit":
            px.line(cx - 4, cy, cx - 1, cy + 3, ink).line(cx - 4, cy + 1, cx - 1, cy + 4, ink)
            px.line(cx - 1, cy + 3, cx + 4, cy - 2, ink).line(cx - 1, cy + 4, cx + 4, cy - 1, ink)
        else:  # the sparkles of Keep live
            px.art(cx - 4, cy - 5, [
                "...X......",
                "...X......",
                "..XXX.....",
                "XXXXXXX...",
                "..XXX...X.",
                "...X...XXX",
                "...X....X.",
                "..........",
                ".....X....",
                "....XXX...",
                ".....X....",
            ], {"X": ink})
    return px


def touch(cx, cy, r):
    px = Px(128)
    px.ring(cx, cy, r, "#FFFFFF", 0.7)
    px.ring(cx, cy, r + 1.2, "#3A6FB0", 0.5)
    return px


def rot_pt(x, y, cx, cy, a):
    dx, dy = x - cx, y - cy
    return cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a)


def handles(box, rot_mrad, phase, grab=None):
    """The Draft's frame: a marching dashed box, four corner handles, and the rotation knob."""
    x0, y0, x1, y1 = box
    a = rot_mrad / 1000.0
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    px = Px(128)
    m = 3
    cs = [(x0 - m, y0 - m), (x1 + m, y0 - m), (x1 + m, y1 + m), (x0 - m, y1 + m)]
    cs = [rot_pt(x, y, cx, cy, a) for x, y in cs]
    for i in range(4):
        (ax, ay), (bx, by) = cs[i], cs[(i + 1) % 4]
        px.line(ax, ay, bx, by, "#FFFFFF")
        px.line(ax, ay, bx, by, "#2A5FD0", dash=6, phase=phase * 2)
    kx, ky = rot_pt(cx, y0 - m - 9, cx, cy, a)
    tx, ty = rot_pt(cx, y0 - m, cx, cy, a)
    px.line(tx, ty, kx, ky, "#2A5FD0")
    px.disc(kx + 0.5, ky + 0.5, 2.6, "#FFD23F" if grab == "knob" else "#FFFFFF")
    px.ring(kx + 0.5, ky + 0.5, 2.9, "#2A5FD0", 0.55)
    for i, (hx, hy) in enumerate(cs):
        hx, hy = round(hx), round(hy)
        px.rect(hx - 2, hy - 2, hx + 2, hy + 2, "#FFD23F" if grab == i else "#FFFFFF")
        px.border(hx - 2, hy - 2, hx + 2, hy + 2, "#2A5FD0")
    return px


def sparkles(cx, cy, k):
    px = Px(128)
    pts = [(-26, -18), (27, -12), (-22, 20), (24, 22), (2, -30)]
    for i, (dx, dy) in enumerate(pts):
        r = (2, 1)[(i + k) % 2] if k < 2 else 0
        x, y = cx + dx, cy + dy
        px.line(x - r, y, x + r, y, "#FFD23F").line(x, y - r, x, y + r, "#FFD23F")
        px.put(x, y, "#FFFFFF")
    return px


def keep_live():
    g0, g1 = (32, 38, 58, 64), (26, 30, 70, 74)
    c0, c1, c2 = "#FF9F1C", "#2EC4B6", "#E8438F"
    outline = "outline,#1B1B3AFF,outside,round,2"
    shadow = "shadow,#14143060,5,5"
    back = screen_kl()
    cx0, cy0 = 45, 51
    frames = []

    def frame(dur, box=g0, color=c0, rot=0, tip=0, live=True, fx=(), hand=None, grab=None, pill_dy=None, lit=None,
              tap=None, strip=None, spark=None, shape=True):
        # The engine takes a turned figure as its two turned corners: the box's corners,
        # carried around its center by the rotation.
        bx, by = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
        (ax0, ay0), (ax1, ay1) = (rot_pt(x, y, bx, by, rot / 1000.0) for x, y in ((box[0], box[1]), (box[2], box[3])))
        tri = Shape("Triangle", round(ax0), round(ay0), round(ax1), round(ay1), color, rot=rot, tip=tip)
        stack = [Layer("Screen", back)]
        if shape and live:
            stack.append(Layer("Shape", tri, fx=fx))
        elif shape:
            stack.append(Layer("Draft", Px(128), stamp=tri))
        if hand is not None:
            stack.append(Layer("Draft handles", handles(box, rot, hand, grab)))
        if spark is not None:
            stack.append(Layer("Sparkles", sparkles(cx0, cy0, spark)))
        stack.append(Layer("Layer strip", layer_strip(**(strip or {}))))
        if pill_dy is not None:
            stack.append(Layer("Commit pill", pill(pill_dy, lit)))
        if tap:
            stack.append(Layer("Touch", touch(*tap)))
        frames.append((dur, stack))

    live_strip = dict(shape_color=c0)
    # The Draft, and the tap on Keep live.
    for k in range(3):
        frame(170, live=False, hand=k, pill_dy=0)
    frame(110, live=False, hand=3, pill_dy=0, tap=(60.5, 108.5, 5))
    frame(110, live=False, hand=4, pill_dy=0, lit="keep", tap=(60.5, 108.5, 10))
    # It is a Shape layer now.
    frame(110, pill_dy=7, strip=dict(shape_color=c0, pop=True), spark=0)
    frame(150, strip=live_strip, spark=1)
    frame(420, strip=live_strip)
    # Effects.
    fxs = dict(shape_color=c0, fx=True)
    frame(110, fx=[outline], strip=dict(shape_color=c0, fx=True, fx_pop=True))
    frame(260, fx=[outline], strip=fxs)
    frame(110, fx=[outline, shadow], strip=dict(shape_color=c0, fx=True, fx_pop=True))
    frame(520, fx=[outline, shadow], strip=fxs)
    # Reopened by its tool: the same layer, a Draft again, the Effects still on.
    both = [outline, shadow]
    ed = dict(shape_color=c0, fx=True, editing=True)
    frame(160, fx=both, hand=0, pill_dy=7, strip=ed)
    frame(160, fx=both, hand=1, pill_dy=0, strip=ed)
    n = 5
    for k in range(1, n + 1):  # resize: the lower right corner is dragged out
        t = k / n
        box = tuple(round(lerp(a, b, t)) for a, b in zip(g0, g1))
        frame(100, box=box, fx=both, hand=k + 1, grab=2, pill_dy=0, strip=ed)
    for k in range(1, 5):  # the tip leans
        frame(100, box=g1, tip=k * 150, fx=both, hand=k, pill_dy=0, strip=ed)
    for k in range(1, 6):  # it turns
        frame(100, box=g1, tip=600, rot=k * 105, fx=both, hand=k, grab="knob", pill_dy=0, strip=ed)
    rot = 525
    for color, mid in ((c1, mix(c0, c1, 0.5)), (c2, mix(c1, c2, 0.5))):  # recolored
        frame(90, box=g1, tip=600, rot=rot, color=mid, fx=both, hand=0, pill_dy=0, strip=dict(ed, shape_color=mid))
        frame(330, box=g1, tip=600, rot=rot, color=color, fx=both, hand=1, pill_dy=0, strip=dict(ed, shape_color=color))
    done = dict(shape_color=c2, fx=True)
    frame(110, box=g1, tip=600, rot=rot, color=c2, fx=both, hand=2, pill_dy=0, strip=dict(ed, shape_color=c2), tap=(41.5, 108.5, 5))
    frame(110, box=g1, tip=600, rot=rot, color=c2, fx=both, hand=3, pill_dy=0, lit="commit", strip=dict(ed, shape_color=c2),
          tap=(41.5, 108.5, 10))
    frame(110, box=g1, tip=600, rot=rot, color=c2, fx=both, pill_dy=7, strip=done)
    frame(1100, box=g1, tip=600, rot=rot, color=c2, fx=both, strip=done)
    # Start over: an empty canvas for a beat.
    frame(260, shape=False)
    return frames


# ---------------------------------------------------------------------------------------------
# 3. Neon sign (128 x 128)

def wall():
    px = Px(128)
    px.rect(0, 0, 127, 127, "#0E0B16")
    row = 0
    for y in range(0, 128, 8):
        off = 0 if row % 2 == 0 else 8
        for x in range(-16, 128, 16):
            bx = x + off
            seed = (bx * 7 + y * 13) % 11
            c = ("#1D1728", "#1A1524", "#211A2E", "#1B1626")[seed % 4]
            px.rect(bx, y, bx + 14, y + 6, c)
            if seed in (2, 7):
                px.rect(bx, y, bx + 14, y, "#261E34")
        row += 1
    return px


def glow(color, hue, lit=True):
    """A tube's Effects: unlit glass (a Color overlay, off while lit), two stacked translucent
    Outlines for the glow, and the HSV that turns the hue."""
    on = "" if lit else "-"
    return [
        ("-" if lit else "") + "color,#3B3550FF,Normal",
        f"{on}outline,{color}78,outside,round,1",
        f"{on}outline,{color}34,outside,round,2",
        f"{on}hsv,{hue},0,0",
    ]


PINK, YELLOW, CYAN, ORANGE, MINT, RED, WHITE = "#FF4FA3", "#FFD23F", "#4DE8FF", "#FF9F1C", "#7DFFB0", "#FF3B5C", "#FFFFFF"


def neon_sign():
    n = 24
    frames = []
    back = wall()
    letters = [  # name, x0, y0, x1, y1
        ("L stem", 30, 20, 30, 40), ("L foot", 30, 40, 41, 40),
        ("I", 51, 20, 51, 40),
        ("V left", 61, 20, 68, 40), ("V right", 75, 20, 68, 40),
        ("E stem", 86, 20, 86, 40), ("E top", 86, 20, 97, 20), ("E middle", 86, 30, 94, 30), ("E foot", 86, 40, 97, 40),
    ]
    v_off = {3, 5, 6, 17}  # the V stutters
    for k in range(n):
        hue = hue_of(k, n)
        stack = [Layer("Wall", back)]
        stack.append(Layer("Board", Shape("Rectangle", 12, 9, 115, 118, "#0B0914"),
                           fx=["outline,#2C2542FF,outside,square,2", "shadow,#00000090,5,6"]))
        stack.append(Layer("Border tube", Shape("Rectangle", 18, 14, 109, 113, YELLOW, fill=False, width=2), fx=glow(YELLOW, hue)))
        for name, x0, y0, x1, y1 in letters:
            lit = not (name.startswith("V") and k in v_off)
            stack.append(Layer(name, Shape("Line", x0, y0, x1, y1, PINK, width=3), fx=glow(PINK, hue, lit)))
        # The ice cream: a cone, two scoops, a cherry on its stem.
        stack.append(Layer("Cone", Shape("Triangle", 50, 80, 78, 108, ORANGE, fill=False, width=2, rot=3142), fx=glow(ORANGE, hue)))
        stack.append(Layer("Cone line 1", Shape("Line", 64, 84, 58, 95, ORANGE), fx=glow(ORANGE, hue)))
        stack.append(Layer("Cone line 2", Shape("Line", 64, 84, 70, 95, ORANGE), fx=glow(ORANGE, hue)))
        stack.append(Layer("Scoop", Shape("Ellipse", 48, 63, 80, 81, CYAN, fill=False, width=2), fx=glow(CYAN, hue)))
        stack.append(Layer("Top scoop", Shape("Ellipse", 54, 51, 74, 66, MINT, fill=False, width=2), fx=glow(MINT, hue)))
        stack.append(Layer("Cherry stem", Shape("Line", 64, 50, 67, 47, RED), fx=glow(RED, hue)))
        stack.append(Layer("Cherry", Shape("Ellipse", 61, 47, 66, 52, RED), fx=glow(RED, hue)))
        # Twinkles: two crossed Lines each, spun and pulsed by a Transform.
        for i, (tx, ty) in enumerate([(30, 66), (98, 60), (34, 98), (96, 96)]):
            phase = (k + i * 6) % n
            scale = (1000, 1250, 1000, 700, 400, 700)[phase % 6]
            rot = round(phase * 6283 / n)
            tf = f"transform,{2 * tx + 1},{2 * ty + 1},0,0,{scale},{scale},{rot},0,0,none,plain,1000"
            if (phase // 6) % 2 == 0 or i % 2 == 0:
                stack.append(Layer(f"Twinkle {i + 1} a", Shape("Line", tx - 4, ty, tx + 4, ty, WHITE), fx=[tf] + glow(WHITE, hue)[1:3]))
                stack.append(Layer(f"Twinkle {i + 1} b", Shape("Line", tx, ty - 4, tx, ty + 4, WHITE), fx=[tf] + glow(WHITE, hue)[1:3]))
        frames.append((100, stack))
    return frames


# ---------------------------------------------------------------------------------------------

ANIMATIONS = [
    ("look-follows-art", "the look follows the art", 64, look_follows_art),
    ("keep-live", "keep live", 128, keep_live),
    ("neon-sign", "neon sign", 128, neon_sign),
]


def main():
    for name, title, size, build in ANIMATIONS:
        frames = build()
        for suffix, flat in (("", False), ("-pixels", True)):
            path = os.path.join(HERE, f"{name}{suffix}.txt")
            with open(path, "w", newline="\n") as fh:
                fh.write(write_script(title, size, frames, flat))
        print(f"{name}: {len(frames)} frames, {sum(d for d, _ in frames)} ms, up to {max(len(s) for _, s in frames)} layers")


if __name__ == "__main__":
    main()
