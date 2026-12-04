"""Request 08: write the action scripts of the four color-picker-page animations.

    python make_scripts.py     # writes page-128.txt, page-64.txt, drop-128.txt, drop-64.txt

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run page-128.txt save:picker-page-128.mkpx
    mkpx run page-64.txt  save:picker-page-64.mkpx
    mkpx run drop-128.txt save:picker-drop-128.mkpx
    mkpx run drop-64.txt  save:picker-drop-64.mkpx

Two concepts, each at 128x128 and at 64x64:

- "page": a miniature of the color picker page. The hue goes once around while the marker roams
  the color square; the sliders follow, and the Shades and Harmonies strips recolor on every
  frame. The harmony chip steps Analogous, Complement, Triad, Square.
- "drop": one color in, many out. A drop of color lands, fans out into its nine-step shade ramp
  and its triad, and those colors paint three gems. Four drops, four colors, four seconds each.

Every derived color comes from a Python port of the app's own math (`shade_ramp` and
`harmonies` below mirror `app/lib/editor/color_derive.dart`), so the strips show what the real
page shows for the same color.

Everything is laid out on a 64-unit grid and drawn at the canvas's own resolution: the 128
files are not the 64 files scaled up (gradients, discs and facets use every pixel).

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel (rectangle selections, one `FillSelection` per rectangle of one color).

Both loops are seamless: every moving part of "page" has a period that divides its 48 frames,
and every "drop" cycle starts and ends on the bare backdrop.
"""
import colorsys
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))


# ---------------------------------------------------------------------------------------------
# Color math: a port of app/lib/editor/color_derive.dart

def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) / 255 for i in (1, 3, 5))


def rgb_hex(r, g, b):
    return "#%02X%02X%02X" % tuple(min(255, max(0, round(v * 255))) for v in (r, g, b))


def hsv_hex(h, s, v):
    return rgb_hex(*colorsys.hsv_to_rgb((h % 360) / 360, s, v))


def mix(a, b, k):
    return rgb_hex(*(p + (q - p) * k for p, q in zip(hex_rgb(a), hex_rgb(b))))


def _to_linear(x):
    return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4


def _from_linear(x):
    return x * 12.92 if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055


def _cbrt(x):
    return -((-x) ** (1 / 3)) if x < 0 else x ** (1 / 3)


def oklch(c):
    r, g, b = (_to_linear(v) for v in hex_rgb(c))
    l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    ll = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    aa = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return ll, math.hypot(aa, bb), math.degrees(math.atan2(bb, aa)) % 360


def _linear(l, c, h):
    aa, bb = c * math.cos(math.radians(h)), c * math.sin(math.radians(h))
    l3 = (l + 0.3963377774 * aa + 0.2158037573 * bb) ** 3
    m3 = (l - 0.1055613458 * aa - 0.0638541728 * bb) ** 3
    s3 = (l - 0.0894841775 * aa - 1.2914855480 * bb) ** 3
    return (4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)


GRAY_CHROMA = 0.004


def from_oklch(l, c, h):
    """The nearest sRGB color with this lightness and hue: chroma gives way, nothing else."""
    l = min(1.0, max(0.0, l))
    if c < GRAY_CHROMA:
        y = _from_linear(l ** 3)
        return rgb_hex(y, y, y)
    fits = lambda ch: all(-1e-4 <= v <= 1 + 1e-4 for v in _linear(l, ch, h))
    if not fits(c):
        lo, hi = 0.0, c
        for _ in range(24):
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if fits(mid) else (lo, mid)
        c = lo
    return rgb_hex(*(_from_linear(min(1.0, max(0.0, v))) for v in _linear(l, c, h)))


def shift_hue_toward(hue, target, by):
    diff = ((target - hue + 540) % 360) - 180
    step = diff if abs(diff) <= by else math.copysign(by, diff)
    return (hue + step) % 360


SHADE_STEPS = 4


def shade_ramp(base):
    """Nine colors, darkest first, the base in the middle (color_derive.dart `shadeRamp`)."""
    l, c, h = oklch(base)
    gray = c < GRAY_CHROMA
    dark_l, light_l = l * 0.3, l + (1 - l) * 0.85
    out = []
    for i in range(-SHADE_STEPS, SHADE_STEPS + 1):
        if i == 0:
            out.append(base)
            continue
        t, dark = abs(i) / SHADE_STEPS, i < 0
        hh = h if gray else shift_hue_toward(h, 264 if dark else 110, 30 * t)
        cc = c if dark else c + (c * 0.35 - c) * t
        out.append(from_oklch(l + ((dark_l if dark else light_l) - l) * t, cc, hh))
    return out


KINDS = [("analogous", [0, 30, 60, -30, -60]), ("complement", [0, 180]), ("triad", [0, 120, 240]),
         ("square", [0, 90, 180, 270])]


def harmonies(base, offsets):
    l, c, h = oklch(base)
    return [base if off == 0 else from_oklch(l, c, (h + off) % 360) for off in offsets]


# ---------------------------------------------------------------------------------------------
# Drawing: layers laid out on a 64-unit grid, painted at the canvas's own resolution

class Px(dict):
    """One layer of a W x W canvas: a {(x, y): '#RRGGBB'} map. Shapes take 64-grid units."""

    def __init__(self, w):
        super().__init__()
        self.w, self.s = w, w // 64

    def put(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.w:
            self[(x, y)] = c

    def rect(self, x0, y0, x1, y1, c):
        """Units, inclusive: unit (x, y) covers s x s pixels."""
        s = self.s
        for y in range(round(y0 * s), round((y1 + 1) * s)):
            for x in range(round(x0 * s), round((x1 + 1) * s)):
                self.put(x, y, c)
        return self

    def frame(self, x0, y0, x1, y1, c, t=1):
        """A t-unit border just inside the rectangle."""
        self.rect(x0, y0, x1, y0 + t - 1, c).rect(x0, y1 - t + 1, x1, y1, c)
        return self.rect(x0, y0, x0 + t - 1, y1, c).rect(x1 - t + 1, y0, x1, y1, c)

    def paint(self, x0, y0, x1, y1, fn):
        """Every pixel of the unit rectangle gets fn(u, v), u and v running 0..1 across it."""
        s = self.s
        ax, ay, bx, by = round(x0 * s), round(y0 * s), round((x1 + 1) * s), round((y1 + 1) * s)
        for y in range(ay, by):
            for x in range(ax, bx):
                self.put(x, y, fn((x - ax) / max(1, bx - ax - 1), (y - ay) / max(1, by - ay - 1)))
        return self

    def poly(self, pts, c):
        """A filled polygon; vertices in continuous units (24 is the left edge of unit 24)."""
        s = self.s
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        for y in range(math.floor(min(ys) * s), math.ceil(max(ys) * s) + 1):
            for x in range(math.floor(min(xs) * s), math.ceil(max(xs) * s) + 1):
                ux, uy, inside = (x + 0.5) / s, (y + 0.5) / s, False
                for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
                    if (y0 > uy) != (y1 > uy) and ux < x0 + (uy - y0) * (x1 - x0) / (y1 - y0):
                        inside = not inside
                if inside:
                    self.put(x, y, c)
        return self

    def disc(self, cx, cy, r, c, hollow=0.0):
        """Center and radius in continuous units; `hollow` is the inner radius of a ring."""
        s = self.s
        for y in range(math.floor((cy - r) * s), math.ceil((cy + r) * s) + 1):
            for x in range(math.floor((cx - r) * s), math.ceil((cx + r) * s) + 1):
                d = math.hypot((x + 0.5) / s - cx, (y + 0.5) / s - cy)
                if hollow <= d <= r:
                    self.put(x, y, c)
        return self

    def outline(self, c):
        """Every empty pixel that touches a painted one, in color c."""
        edge = {(x + dx, y + dy) for (x, y) in self for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))}
        for x, y in edge - set(self):
            self.put(x, y, c)
        return self


def runs(pix):
    """A pixel map as (x0, y, x1, color) horizontal runs."""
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


def write_script(title, w, frames):
    """frames: list of (duration_ms, [(layer name, Px), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 08, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
    out.append(f"NewDocument({w}, {w})")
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


def strip(layer, x0, y0, x1, y1, colors, gap=1):
    """Swatches sharing the unit span x0..x1 equally, as the page's derived strips do.
    Returns each swatch's (x0, x1)."""
    n, spans = len(colors), []
    width = (x1 - x0 + 1 - gap * (n - 1)) / n
    for i, c in enumerate(colors):
        a = round(x0 + i * (width + gap))
        b = round(x0 + i * (width + gap) + width) - 1
        layer.rect(a, y0, b, y1, c)
        spans.append((a, b))
    return spans


# ---------------------------------------------------------------------------------------------
# "page": the color picker page in miniature

PAGE_FRAMES, PAGE_MS = 48, 125
BG, BAR, PANEL, GREEN, WHITE, INK = "#17171B", "#25252B", "#34343C", "#30A050", "#FFFFFF", "#0B0B0D"
CHECK_A, CHECK_B = "#9A9AA2", "#62626A"


def page_color(f):
    """The working color of frame f as (hue, saturation, value): the hue goes once around while
    the marker draws a closed curve in the color square."""
    t = 2 * math.pi * f / PAGE_FRAMES
    return 360 * f / PAGE_FRAMES, 0.70 + 0.24 * math.cos(2 * t), 0.76 + 0.20 * math.sin(3 * t)


def page(w):
    frames = []
    original = hsv_hex(*page_color(0))

    backdrop = Px(w).rect(0, 0, 63, 63, BG)
    bar = Px(w).rect(0, 0, 63, 6, BAR)
    for x, y in ((4, 2), (3, 3), (4, 4)):  # the Back arrow
        bar.rect(x, y, x, y, WHITE)
    bar.rect(5, 3, 7, 3, WHITE)
    bar.rect(51, 1, 61, 5, GREEN)  # the OK button and its check mark
    for x, y in ((54, 3), (55, 4), (56, 3), (57, 2), (58, 1)):
        bar.rect(x, y + 0, x, y + 0, WHITE)
    hue_ramp = Px(w).paint(32, 9, 35, 36, lambda u, v: hsv_hex(360 * v, 1, 1))

    for f in range(PAGE_FRAMES):
        h, s, v = page_color(f)
        color = hsv_hex(h, s, v)
        kind = f * len(KINDS) // PAGE_FRAMES
        since = f % (PAGE_FRAMES // len(KINDS))  # frames since the chip was tapped

        square = Px(w).paint(2, 9, 29, 36, lambda u, vv: hsv_hex(h, u, 1 - vv))

        markers = Px(w)
        mx, my = 2 + s * 28, 9 + (1 - v) * 28
        if w >= 128:
            markers.disc(mx, my, 2.6, INK, hollow=1.0).disc(mx, my, 2.1, WHITE, hollow=1.5)
        else:  # too few pixels for a round ring: a 5 x 5 one with its corners cut
            ix, iy = int(mx), int(my)
            markers.rect(ix - 1, iy - 2, ix + 1, iy - 2, WHITE).rect(ix - 1, iy + 2, ix + 1, iy + 2, WHITE)
            markers.rect(ix - 2, iy - 1, ix - 2, iy + 1, WHITE).rect(ix + 2, iy - 1, ix + 2, iy + 1, WHITE)
        hy = min(36, 9 + int(h / 360 * 28))
        markers.rect(31, hy - 1, 36, hy + 1, INK).rect(31, hy, 36, hy, WHITE)

        # The right pane: before / after, then one slider per number (hue, saturation, value,
        # alpha), each track painted with the colors it would produce.
        swatch = Px(w).rect(39, 9, 49, 15, original).rect(50, 9, 61, 15, color)
        sliders = Px(w)
        sliders.paint(39, 20, 61, 21, lambda u, _: hsv_hex(360 * u, s, v))
        sliders.paint(39, 25, 61, 26, lambda u, _: hsv_hex(h, u, v))
        sliders.paint(39, 30, 61, 31, lambda u, _: hsv_hex(h, s, u))
        for x in range(39, 62):  # alpha: the color over the transparency checker
            for y in (35, 36):
                sliders.rect(x, y, x, y, mix(CHECK_A if (x + y) % 2 else CHECK_B, color, (x - 39) / 22))
        knobs = Px(w)
        for row, value in ((20, h / 360), (25, s), (30, v), (35, 1.0)):
            kx = 39 + round(value * 21)
            knobs.rect(kx - 1, row - 2, kx + 2, row + 3, INK).rect(kx, row - 1, kx + 1, row + 2, WHITE)

        # Shades: nine steps, the working color in the middle (ringed).
        shades = Px(w)
        spans = strip(shades, 1, 39, 62, 46, shade_ramp(color))
        rings = Px(w).frame(spans[4][0], 39, spans[4][1], 46, WHITE)

        # The harmony chips: one dot per color of the kind; the chosen chip is green, and
        # flashes when it is tapped.
        chips = Px(w)
        for i, (_, offsets) in enumerate(KINDS):
            x0 = 3 + i * 15
            on = i == kind
            chips.rect(x0, 48, x0 + 12, 51, ("#7BE09A" if since == 0 else GREEN) if on else PANEL)
            n = len(offsets)
            for d in range(n):
                dx = x0 + 6 - (n - 1) + 2 * d
                chips.rect(dx, 49, dx, 50, WHITE if on else "#8C8C96")

        harm = Px(w)
        spans = strip(harm, 1, 53, 62, 61, harmonies(color, KINDS[kind][1]))
        rings.frame(spans[0][0], 53, spans[0][1], 61, WHITE)

        frames.append((PAGE_MS, [("Backdrop", backdrop), ("App bar", bar), ("Color square", square),
                                 ("Hue ramp", hue_ramp), ("Markers", markers), ("Before and after", swatch),
                                 ("Sliders", sliders), ("Slider knobs", knobs), ("Shades", shades),
                                 ("Harmony chips", chips), ("Harmonies", harm), ("Rings", rings)]))
    return frames


# ---------------------------------------------------------------------------------------------
# "drop": one color in, many out

DROP_MS, CYCLE = 125, 32
DROPS = ["#E8475F", "#F2A62B", "#22A98B", "#6C63E6"]  # coral, amber, teal, violet
SKY_TOP, SKY_BOTTOM = "#141428", "#23203F"

# The big gem's facets, in the order they are painted: (ramp index, polygon). The ramp has
# nine steps, 0 darkest, 4 the drop's own color, 8 lightest. Light comes from the upper left.
T0, T1 = (24, 37), (40, 37)
G0, G1, GM, G2, G3 = (17, 44), (26, 44), (32, 44), (38, 44), (47, 44)
TIP = (32, 61)
FACETS = [(1, [G2, G3, TIP]), (2, [GM, G2, TIP]), (3, [G0, G1, TIP]), (4, [G1, GM, TIP]),
          (5, [T1, G3, G2]), (6, [G0, T0, G1]), (7, [T0, T1, G2, G1])]


def sky(w, y):
    return mix(SKY_TOP, SKY_BOTTOM, (y * 16 // w) / 15)


def small_gem(layer, cx, cy, color, parts):
    """A diamond shaded with three steps of its own ramp; `parts` of its 3 facets are painted."""
    ramp = shade_ramp(color)
    top, left, right, bottom = (cx, cy - 6), (cx - 5, cy), (cx + 5, cy), (cx, cy + 6)
    for idx, pts in [(2, [(cx, cy), right, bottom]), (4, [left, (cx, cy), bottom]), (6, [top, right, left])][:parts]:
        layer.poly(pts, ramp[idx])


def drop(w):
    frames = []
    backdrop = Px(w)
    for y in range(w):
        for x in range(w):
            backdrop.put(x, y, sky(w, y))

    for base in DROPS:
        ramp, triad = shade_ramp(base), harmonies(base, KINDS[2][1])
        for f in range(CYCLE):
            falling, shades, harm, gem, small, sparks = (Px(w) for _ in range(6))

            if f <= 4:  # the drop falls, faster and faster
                y = -3 + 20 * (f / 4) ** 2
                falling.disc(32, y, 2.6, base).poly([(30.4, y - 1.2), (33.6, y - 1.2), (32, y - 5.5)], base)
                falling.disc(31, y - 0.8, 0.8, ramp[7])
            elif f <= 7:  # the splash
                k = f - 4
                for dx, dy in ((-3, -2), (3, -2), (-5, 0), (5, 0)):
                    px, py = 32 + dx * k * 0.9, 13 + dy * k - 1.5 + 0.9 * k * k
                    if py < 14:
                        falling.disc(px, py, 0.9, ramp[4 + k])

            # The ramp fans out from the drop's own color, one pair of steps a frame.
            reach = min(4, f - 5)
            if reach >= 0:
                xs = [1 + i * 7 for i in range(9)]
                for i in range(4 - reach, 5 + reach):
                    grow = 1 if abs(i - 4) == reach and f - 5 <= 4 else 0  # a step pops in small
                    shades.rect(xs[i] + grow, 14 + grow, xs[i] + 5 - grow, 20 - grow, ramp[i])

            # Then the triad, one color a frame.
            for i in range(min(3, f - 9)):
                grow = 1 if i == f - 10 else 0
                x0 = 14 + i * 13
                harm.rect(x0 + grow, 24 + grow, x0 + 9 - grow, 29 - grow, triad[i])

            # The big gem is painted facet by facet, dark to light, with the ramp.
            for idx, pts in FACETS[:max(0, f - 11)]:
                gem.poly(pts, ramp[idx])
            if f >= 19:
                gem.poly([(26.5, 38.5), (31, 38.5), (29, 42.5), (25.5, 42.5)], ramp[8])
            if gem:
                gem.outline(ramp[0])

            # The two other colors of the triad make the small gems.
            parts = max(0, min(3, f - 14))
            if parts:
                small_gem(small, 8, 52, triad[1], parts)
                small_gem(small, 56, 52, triad[2], parts)
                small.outline(INK)

            # Sparkles twinkle on the finished gems.
            for i, (sx, sy) in enumerate(((21, 39), (44, 49), (8, 46), (56, 58), (36, 36))):
                age = (f - 18 - 2 * i) % 6
                if 18 <= f <= 28 and age in (0, 1, 2):
                    arm = (0, 1, 0)[age]
                    sparks.rect(sx, sy, sx, sy, WHITE)
                    if arm:
                        sparks.rect(sx - 1, sy, sx + 1, sy, WHITE).rect(sx, sy - 1, sx, sy + 1, WHITE)

            fade = max(0, f - 27) / 5  # the last four frames dissolve into the backdrop
            stack = [("Shades", shades), ("Harmonies", harm), ("Gem", gem), ("Small gems", small),
                     ("Sparkles", sparks), ("Drop", falling)]
            if fade:
                for _, layer in stack:
                    for (x, y), c in list(layer.items()):
                        layer[(x, y)] = mix(c, sky(w, y), fade)
            frames.append((DROP_MS, [("Backdrop", backdrop)] + stack))
    return frames


if __name__ == "__main__":
    for name, build in (("page", page), ("drop", drop)):
        for w in (128, 64):
            frames = build(w)
            with open(os.path.join(HERE, f"{name}-{w}.txt"), "w", encoding="utf-8", newline="\n") as fh:
                fh.write(write_script(f"picker-{name}-{w}", w, frames))
            print(f"{name}-{w}.txt: {len(frames)} frames, {sum(d for d, _ in frames)} ms")
