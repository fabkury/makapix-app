"""Request 04: write the two action scripts of the Isometric Constrain showcase.

    python make_scripts.py            # writes scene.txt and cubes.txt next to this file

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run scene.txt save:isometric-scene.mkpx
    mkpx run cubes.txt save:isometric-cubes.mkpx

Every sloped line is a Line-tool figure whose endpoints are the ones the Isometric Constrain
mode (ADR 0055) snaps to: a delta of (2n-1, n-1), which the engine draws as n even steps of two
pixels. Every vertical is a Line with equal x. Nothing is drawn pixel by pixel except the
backdrop dots.
"""
import os

W = 128

INK = "#0B0A1AFF"
NAVY = "#1A1836FF"
DOT = "#2E2A60FF"
CREAM = "#FFF1D0FF"
WHITE = "#FFFFFFFF"
GREEN = "#30A050FF"   # the Constrain pill while a constraint is on
GRAY = "#2A2D33FF"    # ... and on Free
GLYPH_OFF = "#B8BAC0FF"

# (top, left, right) face colors
TEAL = ("#7FE7DC", "#2EC4B6", "#1B8A80")
ORANGE = ("#FFD08A", "#FF9F43", "#C56A1E")
MAGENTA = ("#F9A3C4", "#E84A8A", "#A82C5E")
CREAMS = ("#FFF1D0", "#D9C6A0", "#A8946F")
VIOLET = ("#B9A8FF", "#7C66E8", "#4E3DA8")


class Script:
    def __init__(self):
        self.out = []

    def line(self, s):
        self.out.append(s)

    def text(self):
        return "\n".join(self.out) + "\n"

    def layer(self, l):
        self.line(f"SetActiveLayer({l})")

    def seg(self, a, b, color):
        """One Line-tool figure from a to b."""
        self.line(
            f"SelectNone(); SelectTool(Line); SetLineWidth(1); SetAA(false); SetPrimaryColor({color}); "
            f"ShapeSet({a[0]},{a[1]},{b[0]},{b[1]}); ShapeCommit()"
        )

    def bucket(self, p, color):
        """Bucket fill on the active layer only, 4-connected (a 2:1 line is a wall to it)."""
        self.line(
            f"SelectNone(); SelectTool(Bucket); SetContiguous(true); SetDiagonal(false); SetFillAllLayers(false); "
            f"SetThreshold(0); SetPrimaryColor({color}FF); Tap({p[0]},{p[1]})"
        )

    def disc(self, c, r, color):
        self.line(
            f"SetSelectionMode(Replace); SelectTool(SelectCircle); Stroke([({c[0]},{c[1]}),({c[0] + r},{c[1]})]); "
            f"SetPrimaryColor({color}); FillSelection(); SelectNone()"
        )

    def rect(self, r, color):
        self.line(
            f"SetSelectionMode(Replace); SelectTool(SelectRect); Stroke([({r[0]},{r[1]}),({r[2]},{r[3]})]); "
            f"SetPrimaryColor({color}); FillSelection(); SelectNone()"
        )

    def dots(self, pts, color):
        self.line(f"SelectNone(); SelectTool(Pencil); SetBrushSize(1); SetAA(false); SetPrimaryColor({color}); "
                  + "; ".join(f"Tap({x},{y})" for x, y in pts))


def slope(a, n, sx, sy):
    """The far end of an Isometric Line of n two-pixel steps from a (ADR 0055's pixelSpan delta)."""
    return (a[0] + sx * (2 * n - 1), a[1] + sy * (n - 1))


def box_edges(t, n, h):
    """The nine edges of an isometric box: top apex t, edge of n steps, walls h pixels tall.
    In drawing order; each is (from, to)."""
    r = slope(t, n, 1, 1)
    l = slope(t, n, -1, 1)
    m = slope(l, n, 1, 1)
    down = lambda p: (p[0], p[1] + h)
    return [(t, r), (t, l), (l, m), (r, m), (l, down(l)), (m, down(m)), (r, down(r)),
            (down(l), down(m)), (down(r), down(m))]


def box_seeds(t, n, h):
    """A pixel inside each face: top, left, right."""
    return [(t[0], t[1] + n - 1), (t[0] - n, t[1] + n + h // 2 + n // 2 - 1), (t[0] + n, t[1] + n + h // 2 + n // 2 - 1)]


def partial(a, b, k, of):
    """The edge a->b after k of `of` equal beats: still an Isometric Line (or a vertical)."""
    if k >= of:
        return b
    if a[0] == b[0]:
        return (a[0], a[1] + (b[1] - a[1]) * k // of)
    n = abs(b[1] - a[1]) + 1
    sx = 1 if b[0] > a[0] else -1
    sy = 1 if b[1] > a[1] else -1
    return slope(a, max(1, n * k // of), sx, sy)


def backdrop(s):
    s.line("SelectAll()")
    s.line(f"SetPrimaryColor({NAVY}); FillSelection(); SelectNone()")
    # An isometric lattice of dots: neighbors sit 8 across and 4 down from each other.
    pts = [(x, y) for y in range(1, W, 4) for x in range((2 if (y // 4) % 2 else 6), W, 8)]
    s.dots(pts, DOT)


def handle(s, p, anchor=False):
    """A Line handle: a cream ring on ink; the anchor is a filled dot."""
    s.disc(p, 3, INK)
    s.disc(p, 2, CREAM)
    if not anchor:
        s.disc(p, 1, INK)


PILL = (16, 16)


def pill(s, mode):
    """The Constrain pill, top-left as in the Editor: 'free', 'straight', 'diagonal', 'isometric'."""
    c = PILL
    on = mode != "free"
    s.disc(c, 13, INK)
    s.disc(c, 12, "#3A3D45FF")
    s.disc(c, 11, GREEN if on else GRAY)
    g = WHITE if on else GLYPH_OFF
    if mode == "free":
        s.disc(c, 6, g)
        s.disc(c, 5, GRAY)
        s.disc(c, 1, g)
        return
    s.seg((c[0], c[1] - 8), (c[0], c[1] + 8), g)
    if mode == "isometric":
        for sx in (1, -1):
            for sy in (1, -1):
                s.seg(c, slope(c, 4, sx, sy), g)
        return
    s.seg((c[0] - 8, c[1]), (c[0] + 8, c[1]), g)
    if mode == "diagonal":
        s.seg((c[0] - 5, c[1] - 5), (c[0] + 5, c[1] + 5), g)
        s.seg((c[0] - 5, c[1] + 5), (c[0] + 5, c[1] - 5), g)


def begin_frame(s, i, ms, layers):
    if i > 0:
        s.line("AddFrame()")
    s.line(f"SetActiveFrame({i}); SetFrameDuration({i},{ms})")
    for _ in layers[1:]:
        s.line("AddLayer()")
    for l, name in enumerate(layers):
        s.line(f"RenameLayer({l}, {name})")
    s.layer(0)
    backdrop(s)


# ---------------------------------------------------------------------------------------------
# Alternative 1: a scene draws itself.
# ---------------------------------------------------------------------------------------------

def scene():
    LAYERS = ["Background", "Ground", "House", "Tower", "Details", "Handles", "Constrain pill"]
    L_HANDLES, L_PILL = 5, 6
    MS = 90

    # (layer, apex, steps, wall height, face colors, beats per sloped edge, beats per vertical)
    blocks = [
        (1, (64, 56), 28, 5, CREAMS, 3, 1),
        (2, (64, 45), 15, 24, TEAL, 2, 2),
        (3, (64, 36), 8, 16, ORANGE, 2, 1),
    ]

    # The timeline: a list of beats. Each beat is (kind, payload).
    beats = []
    for mode, n in (("free", 5), ("straight", 3), ("diagonal", 3), ("isometric", 4)):
        beats += [("pill", mode)] * n
    for b, (layer, t, n, h, colors, slope_beats, vert_beats) in enumerate(blocks):
        for e, (a, z) in enumerate(box_edges(t, n, h)):
            of = vert_beats if a[0] == z[0] else slope_beats
            for k in range(1, of + 1):
                beats.append(("edge", (b, e, k, of)))
        for f in range(3):
            beats.append(("face", (b, f)))
            beats.append(("face", (b, f)))

    # Details on the house's two walls: a door on the left wall, a window on the right one.
    house_t, house_n = blocks[1][1], blocks[1][2]
    hl = slope(house_t, house_n, -1, 1)
    hm = slope(hl, house_n, 1, 1)
    hr = slope(house_t, house_n, 1, 1)
    # Door: a parallelogram on the left wall, standing on its bottom edge.
    d0 = (hl[0] + 12, hl[1] + 6 + 24)            # bottom-left, on the wall's bottom edge
    d_bl = (d0[0], d0[1] - 1)
    d_tl = (d_bl[0], d_bl[1] - 12)
    d_tr = slope(d_tl, 4, 1, 1)
    d_br = (d_tr[0], d_tr[1] + 12)
    door = [(d_bl, d_tl), (d_tl, d_tr), (d_tr, d_br), (d_bl, d_br)]
    # Window: a parallelogram on the right wall.
    w_tl = (hm[0] + 9, hm[1] + 3)
    w_tr = slope(w_tl, 6, 1, -1)
    w_bl = (w_tl[0], w_tl[1] + 9)
    w_br = (w_tr[0], w_tr[1] + 9)
    window = [(w_tl, w_tr), (w_tl, w_bl), (w_tr, w_br), (w_bl, w_br)]
    details = door + window
    for e in range(len(details)):
        beats.append(("detail", e))
        beats.append(("detail", e))
    beats += [("glass", 0)] * 2
    beats += [("hold", 0)] * 22
    assert hr[0] > w_tr[0] + 2

    s = Script()
    for i, (kind, payload) in enumerate(beats):
        begin_frame(s, i, MS, LAYERS)
        s.layer(L_PILL)
        pill(s, payload if kind == "pill" else "isometric")
        if kind == "pill":
            # The tap that changes the mode: a ring around the pill on the first beat of a mode.
            if i > 0 and beats[i - 1][1] != payload:
                s.layer(L_HANDLES)
                s.disc(PILL, 15, CREAM)
                s.line(f"SetSelectionMode(Replace); SelectTool(SelectCircle); Stroke([({PILL[0]},{PILL[1]}),({PILL[0] + 14},{PILL[1]})]); ClearSelection(); SelectNone()")
            continue

        # How far each part has come by this beat.
        done_edges = {}   # block -> list of (a, end)
        faces = {}
        live = None       # the edge being dragged right now: (a, end)
        n_details = 0
        glass = False
        for kind2, p in beats[: i + 1]:
            if kind2 == "edge":
                b, e, k, of = p
                a, z = box_edges(*blocks[b][1:4])[e]
                done_edges.setdefault(b, {})[e] = (a, partial(a, z, k, of))
            elif kind2 == "face":
                faces.setdefault(p[0], set()).add(p[1])
            elif kind2 == "detail":
                n_details = p + 1
            elif kind2 == "glass":
                glass = True
        if kind == "edge":
            b, e, k, of = payload
            live = done_edges[b][e]
        elif kind == "detail" and beats[i - 1] != (kind, payload):
            live = details[payload]

        for b, (layer, t, n, h, colors, _, _) in enumerate(blocks):
            if b not in done_edges:
                continue
            s.layer(layer)
            for e in sorted(done_edges[b]):
                a, z = done_edges[b][e]
                s.seg(a, z, INK)
            for f in sorted(faces.get(b, ())):
                s.bucket(box_seeds(t, n, h)[f], colors[f])
        if n_details:
            s.layer(4)
            for a, z in details[:n_details]:
                s.seg(a, z, INK)
            if n_details >= len(door):
                s.bucket((d_bl[0] + 3, d_bl[1] - 3), "#3B2A5A")
            if glass:
                s.bucket((w_tl[0] + 3, w_tl[1] + 2), "#FFE066")
        if live:
            s.layer(L_HANDLES)
            handle(s, live[0], anchor=True)
            handle(s, live[1])
    s.line("SelectNone(); SetSelectionMode(Replace); SetActiveFrame(0); SetActiveLayer(0)")
    return s, len(beats), MS


# ---------------------------------------------------------------------------------------------
# Alternative 2: cubes stack into a pyramid, then lift off again. A seamless loop.
# ---------------------------------------------------------------------------------------------

def cubes():
    LAYERS = ["Background", "Level 1", "Level 2", "Level 3", "In flight", "Constrain pill"]
    L_FLIGHT, L_PILL = 4, 5
    MS = 80
    N, H = 8, 15                       # edge of 8 steps (31 px across), walls 15 px
    UX, UY = 2 * N - 1, N - 1          # one cube to the right-and-down on screen
    ORIGIN = (64, 51)                  # top apex of the back cube of level 1

    def apex(i, j, k):
        return (ORIGIN[0] + (i - j) * UX, ORIGIN[1] + (i + j) * UY - k * H)

    # Level k is a (3-k) x (3-k) square standing on the back corner of the level below, so the
    # pile steps down toward the viewer on both sides.
    order = []
    palettes = [TEAL, ORANGE, MAGENTA]
    for k in range(3):
        size = 3 - k
        cells = sorted(((i, j) for i in range(size) for j in range(size)), key=lambda c: (c[0] + c[1], c[0]))
        for (i, j) in cells:
            order.append((i, j, k))
    FALL = [-56, -26, -8]              # the drop, in pixels above the landing spot
    BEAT = len(FALL) + 1               # ... then one beat at rest
    OUT = [-10, -40]                   # the lift-off, faster
    HOLD = 14

    def draw_cube(s, target, t, colors):
        """Draw one cube on the empty In-flight layer, then move it to `target` by cut and paste
        (so a cube in front covers the ones behind it)."""
        s.layer(L_FLIGHT)
        for a, z in box_edges(t, N, H):
            s.seg(a, z, INK)
        for p, c in zip(box_seeds(t, N, H), colors):
            s.bucket(p, c)
        if target != L_FLIGHT:
            s.line("SetCopySource(Layer); SelectAll(); Cut(); SelectNone()")
            s.layer(target)
            s.line("PasteDraft(); PasteCommit(); SelectNone()")

    frames = []   # (cubes at rest, flying cube or None with its dy)
    for c in range(len(order)):
        for dy in FALL:
            frames.append((c, (c, dy)))
        frames.append((c + 1, None))
    frames += [(len(order), None)] * HOLD
    for c in reversed(range(len(order))):
        for dy in OUT:
            frames.append((c, (c, dy)))
    frames += [(0, None)] * 4

    s = Script()
    for i, (rest, fly) in enumerate(frames):
        begin_frame(s, i, MS, LAYERS)
        s.layer(L_PILL)
        pill(s, "isometric")
        for (ci, cj, ck) in order[:rest]:
            draw_cube(s, 1 + ck, apex(ci, cj, ck), palettes[ck])
        if fly:
            ci, cj, ck = order[fly[0]]
            t = apex(ci, cj, ck)
            draw_cube(s, L_FLIGHT, (t[0], t[1] + fly[1]), palettes[ck])
        # Drop the layers this frame left empty (top first, so the indices below stay valid).
        levels = {ck for (_, _, ck) in order[:rest]}
        empty = ([] if fly else [L_FLIGHT]) + [1 + k for k in (2, 1, 0) if k not in levels]
        for l in empty:
            s.line(f"RemoveLayer({l})")
    s.line("SelectNone(); SetSelectionMode(Replace); SetActiveFrame(0); SetActiveLayer(0)")
    return s, len(frames), MS


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    for name, make in (("scene", scene), ("cubes", cubes)):
        s, frames, ms = make()
        with open(os.path.join(here, name + ".txt"), "w", encoding="utf-8", newline="\n") as f:
            f.write(f"# Request 04, isometric-{name}: written by make_scripts.py. {frames} frames, {frames * ms} ms loop.\n")
            f.write(f"NewDocument({W}, {W})\n")
            f.write(s.text())
        print(name, "frames", frames, "loop_ms", frames * ms)
