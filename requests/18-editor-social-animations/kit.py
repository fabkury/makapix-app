"""Request 18, shared kit: pixel layers, curves, the app's bundled bitmap fonts, the script writer.

Taken from request 17 unchanged but for this header and the script title. A layer (`Px`) is a {(x, y): '#RRGGBB'} map, then a list of
curves, then a list of text stamps. The script paints the map with rectangle fills, each curve with
one `CurveStamp` (the verb the Curve tool commits with) and each text with one `MaskStamp` (the Text
tool's).
"""
import math
import os
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
FONT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "app", "assets", "pixel_fonts"))
SIZE = 128


def hex_rgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, k):
    k = max(0.0, min(1.0, k))
    return "#%02X%02X%02X" % tuple(round(p + (q - p) * k) for p, q in zip(hex_rgb(a), hex_rgb(b)))


# ---- fonts ------------------------------------------------------------------------------------

class Font:
    """One `.mkf` file of the app (format: the header of tools/fonts/build_fonts.py)."""

    def __init__(self, file):
        b = open(os.path.join(FONT_DIR, file), "rb").read()
        assert b[:4] == b"MKPF" and b[4] == 1, file
        self.px, self.ascent, self.descent, self.gap = struct.unpack_from("<Hhhh", b, 6)
        n, k, _ = struct.unpack_from("<III", b, 16)
        o = 28
        cps = struct.unpack_from(f"<{n}I", b, o); o += 4 * n
        adv = b[o:o + n]; o += n
        xoff = struct.unpack_from(f"<{n}b", b, o); o += n
        top = struct.unpack_from(f"<{n}b", b, o); o += n
        w = b[o:o + n]; o += n
        h = b[o:o + n]; o += n
        left = struct.unpack_from(f"<{k}I", b, o); o += 4 * k
        right = struct.unpack_from(f"<{k}I", b, o); o += 4 * k
        adj = struct.unpack_from(f"<{k}b", b, o); o += k
        self.kern = {(left[i], right[i]): adj[i] for i in range(k)}
        self.glyphs = {}
        for i in range(n):
            size = (w[i] * h[i] + 7) >> 3
            bits = b[o:o + size]; o += size
            on = [(q % w[i], q // w[i]) for q in range(w[i] * h[i]) if bits[q >> 3] >> (q & 7) & 1]
            self.glyphs[cps[i]] = (adv[i], xoff[i], top[i], on)

    def layout(self, s, spacing=0):
        """The pixels of one line: (set of (x, y) with y = 0 at the top of the line box, width)."""
        out, x, prev = set(), 0, None
        for ch in s:
            cp = ord(ch)
            g = self.glyphs.get(cp)
            if g is None:
                assert ch == " ", f"font has no {ch!r}"
                x += math.ceil(self.px / 2) + spacing
                prev = None
                continue
            if prev is not None:
                x += self.kern.get((prev, cp), 0)
            adv, xoff, top, on = g
            for gx, gy in on:
                out.add((x + xoff + gx, self.ascent - top + gy))
            x += adv + spacing
            prev = cp
        return out, x - spacing

    def ink(self, s, spacing=0):
        """(x0, y0, x1, y1) of the ink of one line, in line-box coordinates."""
        on, _ = self.layout(s, spacing)
        xs, ys = [p[0] for p in on], [p[1] for p in on]
        return min(xs), min(ys), max(xs), max(ys)


_fonts = {}


def font(name):
    if name not in _fonts:
        _fonts[name] = Font(name + ".mkf")
    return _fonts[name]


# ---- layers -----------------------------------------------------------------------------------

class Px(dict):
    def __init__(self):
        super().__init__()
        self.stamps = []  # (color, set of canvas (x, y))
        self.curves = []  # (color with alpha, width, aa, chain of (x, y) control points)

    def curve(self, chain, c, w=1, aa=False):
        """A finished Bezier chain (see curve.py), painted by the engine's Curve tool."""
        self.curves.append((c if len(c) == 9 else c + "FF", w, aa, list(chain)))
        return self

    def put(self, x, y, c):
        x, y = int(x), int(y)
        if 0 <= x < SIZE and 0 <= y < SIZE:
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

    def rrect(self, x0, y0, x1, y1, c, r=1):
        """A rectangle with rounded corners (r = 1: the corner pixel cut; r = 2: three cut)."""
        self.rect(x0, y0, x1, y1, c)
        for sx, cx in ((1, x0), (-1, x1)):
            for sy, cy in ((1, y0), (-1, y1)):
                for i in range(r):
                    for j in range(r - i):
                        self.cut(cx + sx * i, cy + sy * j)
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

    def outline(self, c):
        edge = set()
        for (x, y) in self:
            for d in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                q = (x + d[0], y + d[1])
                if q not in self:
                    edge.add(q)
        for x, y in edge:
            self.put(x, y, c)
        return self

    def text(self, fname, s, x, y, c, align="left", clip=None, spacing=0, shadow=None, outline=None):
        """Write one line with a bundled font. (x, y) is the top of the INK (not of the line
        box), x the left edge, the center or the right edge by `align`. `clip` is a canvas
        rectangle (x0, y0, x1, y1) outside which nothing lands. `shadow` is (dx, dy, color);
        `outline` a color for a one-pixel rim. Each becomes its own stamp, under the words."""
        f = font(fname)
        on, _ = f.layout(s, spacing)
        if not on:
            return self
        x0, y0 = min(p[0] for p in on), min(p[1] for p in on)
        w = max(p[0] for p in on) - x0 + 1
        left = x if align == "left" else x - w // 2 if align == "center" else x - w + 1
        pts = {(left + px - x0, y + py - y0) for px, py in on}

        def add(points, color):
            if clip:
                points = {p for p in points if clip[0] <= p[0] <= clip[2] and clip[1] <= p[1] <= clip[3]}
            points = {p for p in points if 0 <= p[0] < SIZE and 0 <= p[1] < SIZE}
            if points:
                self.stamps.append((color, points))

        if outline:
            rim = {(px + dx, py + dy) for px, py in pts for dx in (-1, 0, 1) for dy in (-1, 0, 1)} - pts
            add(rim, outline)
        if shadow:
            add({(px + shadow[0], py + shadow[1]) for px, py in pts} - pts, shadow[2])
        add(pts, c)
        return self

    def flat(self):
        """Everything on the layer as one {(x, y): color} map (for the previews)."""
        out = dict(self)
        for c, pts in self.stamps:
            for p in pts:
                out[p] = c
        return out

    def __bool__(self):
        return len(self) > 0 or bool(self.stamps) or bool(self.curves)


def text_width(fname, s, spacing=0):
    x0, _, x1, _ = font(fname).ink(s, spacing)
    return x1 - x0 + 1


def text_height(fname, s):
    _, y0, _, y1 = font(fname).ink(s)
    return y1 - y0 + 1


# ---- the script -------------------------------------------------------------------------------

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


def mask_args(points):
    """`x, y, w, h, hex` of a MaskStamp for a set of canvas points."""
    x0, y0 = min(p[0] for p in points), min(p[1] for p in points)
    w = max(p[0] for p in points) - x0 + 1
    h = max(p[1] for p in points) - y0 + 1
    bits = bytearray((w * h + 7) // 8)
    for px, py in points:
        i = (py - y0) * w + (px - x0)
        bits[i >> 3] |= 1 << (i & 7)
    return f"{x0}, {y0}, {w}, {h}, {bits.hex()}"


def write_script(title, frames):
    """frames: list of (duration_ms, [(layer name, Px), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 18, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
    out.append(f"NewDocument({SIZE}, {SIZE})")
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
            color = None
            # A color in many small pieces (a dither, a brick wall) is shorter as one MaskStamp.
            boxes, by = rects(layer), {}
            for q in boxes:
                by[q[4]] = by.get(q[4], 0) + 1
            for c in [c for c, n in by.items() if n > 60]:
                out.append(f"SetPrimaryColor({c}FF); MaskStamp({mask_args([q for q, v in layer.items() if v == c])})")
            boxes = [q for q in boxes if by[q[4]] <= 60]
            if boxes:
                out.append("SelectTool(SelectRect)")
            for x0, y0, x1, y1, c in boxes:
                if c != color:
                    out.append(f"SetPrimaryColor({c}FF)")
                    color = c
                out.append(f"Stroke([({x0},{y0}),({x1},{y1})]); FillSelection(); SelectNone()")
            for c, w, aa, chain in layer.curves:
                args = ",".join(f"{round(x * 16)},{round(y * 16)}" for x, y in chain)
                out.append(f"SetPrimaryColor({c}); SetLineWidth({w}); SetAA({str(aa).lower()}); CurveStamp({args})")
                color = None
            for c, pts in layer.stamps:
                if c != color:
                    out.append(f"SetPrimaryColor({c}FF)")
                    color = c
                out.append(f"MaskStamp({mask_args(pts)})")
    out.append("SetActiveFrame(0); SetActiveLayer(0)")  # the file opens on its first frame
    return "\n".join(out) + "\n"
