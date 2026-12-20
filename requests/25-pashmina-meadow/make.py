"""Request 25, step 2: "Pashmina in the meadow", 64 x 64, from the poses `extract.py` wrote.

    python make.py            # preview.png (twelve frames, enlarged) and preview.gif
    python make.py --build    # pashmina-meadow.mkpx, checked pixel for pixel against the drawing

Pashmina walks in from the left, ducks and blinks, wiggles, cheers (hearts), washes her face
(sparkles), laughs (notes), sits down, nods off (Zzz), starts awake (!) and walks off to the right.
The meadow behind her is drawn here: sun, drifting clouds, hills, swaying sunflowers. The loop is
exact: she is off the canvas at both ends and the scenery's cycles all divide its length.

Needs the engine: `cargo build -p makapix-ffi --release` at the repository root.
"""
import ctypes as ct
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
ROOT = HERE.parent.parent
NAME = "pashmina-meadow"
SIZE = 64
TICK = 90     # ms a frame
FLOOR = 55    # the canvas row her feet stand on
MID = 32      # where she stops
CYCLE = 24    # the scenery's cycles (sun 8, sunflowers 12, flowers 24) all divide this

INK, PINK, TAN, WHITE = "#391000", "#FF639C", "#E1C958", "#FFFFFF"   # the sheet's own colors
SKY = ["#7CC8F8", "#9AD8FC", "#BCE8FF", "#DDF4FF"]
SUN, RAY = "#FFE14D", "#FFF3A0"
HILL = ["#9BE08A", "#6CCB6E"]
GRASS, BLADE, DARK = "#58B85C", "#3E9A4E", "#2F7A40"
STEM, SEED, PETAL = "#2F8A45", "#7A4A1C", "#FFC928"

HEART = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."]
NOTE = ["..XX", "..X.", "..X.", ".XX.", "XXX.", ".X.."]
ZED = ["XXXX", "..X.", ".X..", "XXXX"]
BANG = ["XX", "XX", "XX", "XX", "..", "XX", "XX"]
TWINKLE = [["..X..", "..X..", "XX.XX", "..X..", "..X.."], [".X.", "X.X", ".X."], ["X"]]


def sprite(name):
    return [np.array(Image.open(p).convert("RGBA")) for p in sorted((HERE / "sprites" / name).glob("*.png"))]


POSE = {n: sprite(n) for n in ("walk-right", "duck-blink", "wiggle", "cheer", "groom", "happy", "sit", "cross")}


# ---- the routine ------------------------------------------------------------------------------

def routine():
    """One entry a frame: (pose, x of her middle, act, frames into the act)."""
    out = []

    def act(name, poses, xs=None):
        for k, p in enumerate(poses):
            out.append((p, xs[k] if xs else MID, name, k))

    walk = POSE["walk-right"]
    steps = 25
    act("in", [walk[k // 2 % 4] for k in range(steps)], [MID - 2 * (steps - k) for k in range(steps)])
    d = POSE["duck-blink"]
    act("hello", [d[i] for i in (0, 0, 0, 0, 1, 2, 3, 3, 2, 1, 0, 0, 0, 3, 0, 0)])
    w = POSE["wiggle"]
    act("wiggle", [w[i] for i in (0, 0, 1, 1, 0, 0, 2, 2) * 2])
    c = POSE["cheer"]
    act("cheer", [c[k // 3 % 2] for k in range(24)])
    g = POSE["groom"]
    act("groom", [g[0]] * 2 + [g[1 + k // 2 % 4] for k in range(24)] + [g[0]] * 2)
    h = POSE["happy"]
    act("happy", [h[k // 2 % 5] for k in range(20)])
    s = POSE["sit"]
    act("sit", [s[i] for i in (0,) * 6 + (1, 0, 0, 0) + (2, 2, 2, 3, 3, 3) * 2])
    act("sleep", [s[1]] * 27)
    act("wake", [POSE["cross"][0]] * 6 + [d[0]] * 3 + [d[3]] + [d[0]] * 3)
    act("out", [walk[k // 2 % 4] for k in range(steps)], [MID + 2 * (k + 1) for k in range(steps)])
    assert len(out) % CYCLE == 0, len(out)
    return out


# ---- drawing ----------------------------------------------------------------------------------

def layer():
    im = Image.new("RGBA", (SIZE, SIZE))
    return im, ImageDraw.Draw(im)


def glyph(d, rows, x, y, c, rim=None):
    pts = [(x + i, y + j) for j, row in enumerate(rows) for i, ch in enumerate(row) if ch == "X"]
    if rim:
        for px, py in pts:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                d.point((px + dx, py + dy), rim)
    for p in pts:
        d.point(p, c)


def sky():
    im, d = layer()
    for k, (y0, y1) in enumerate(((0, 9), (10, 21), (22, 33), (34, 63))):
        d.rectangle((0, y0, 63, y1), SKY[k])
    for k, y in enumerate((10, 22, 34)):          # a dithered row where two bands meet
        for x in range(k % 2, 64, 2):
            d.point((x, y - 1), SKY[k + 1])
    return im


def sun(t):
    im, d = layer()
    cx, cy = 52, 10
    long = t // 4 % 2
    for k in range(8):
        dx, dy = [(0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1)][k]
        far = 8 if (k + long) % 2 else 7
        near = 7 if dx and dy else 8
        if dx and dy:
            far -= 2; near -= 2
        d.line((cx + dx * near, cy + dy * near, cx + dx * far, cy + dy * far), RAY)
    d.ellipse((cx - 5, cy - 5, cx + 5, cy + 5), SUN)
    d.point((cx - 2, cy - 3), WHITE); d.point((cx - 3, cy - 2), WHITE)
    return im


def clouds(t, loop):
    im, d = layer()
    for x0, y, w, speed in ((6, 6, 14, 1), (40, 17, 10, 2)):
        x = (x0 + t * speed * 80 // loop) % 80 - 16      # off the canvas for 16 pixels of every lap
        d.rectangle((x, y + 2, x + w, y + 4), WHITE)
        d.rectangle((x + 2, y + 1, x + w - 3, y + 1), WHITE)
        d.rectangle((x + 4, y, x + w // 2 + 1, y), WHITE)
        d.line((x + 1, y + 5, x + w - 1, y + 5), "#CFEAFA")
    return im


def hills():
    im, d = layer()
    d.ellipse((-22, 34, 34, 80), HILL[0])
    d.ellipse((24, 38, 90, 90), HILL[0])
    d.ellipse((-8, 42, 46, 90), HILL[1])
    return im


def sunflowers(t):
    im, d = layer()
    for k, (x, top) in enumerate(((7, 27), (57, 31))):
        lean = (0, 1, 0, -1)[(t // 3 + k) % 4]
        d.line((x, 52, x, top + 6), STEM)
        d.line((x, top + 6, x + lean, top + 3), STEM)
        for side in (-1, 1):                               # a leaf each way
            y = 44 + 2 * side - k
            d.line((x + side, y, x + 3 * side, y - 1), STEM)
            d.point((x + 2 * side, y - 2), STEM)
        cx, cy = x + lean, top
        d.ellipse((cx - 4, cy - 4, cx + 4, cy + 4), PETAL)
        for dx, dy in ((0, -5), (0, 5), (-5, 0), (5, 0)):
            d.point((cx + dx, cy + dy), PETAL)
        d.ellipse((cx - 2, cy - 2, cx + 2, cy + 2), SEED)
        d.point((cx - 1, cy - 1), "#A8702C")
    return im


def meadow(t):
    im, d = layer()
    d.rectangle((0, 50, 63, 63), GRASS)
    for x in range(0, 64, 2):                              # a ragged top edge
        d.point((x + (x // 2) % 2, 49), GRASS)
    for i in range(14):                                    # tufts
        x, y = (i * 23 + 5) % 64, 52 + (i * 7) % 11
        d.point((x, y), BLADE); d.point((x + 1, y - 1), BLADE); d.point((x + 2, y), BLADE)
    for i, (x, y) in enumerate(((4, 58), (14, 61), (49, 60), (60, 56), (27, 62), (39, 53))):   # flowers
        on = (t // 6 + i) % 4 != 0
        d.point((x, y), "#FFE14D")
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            d.point((x + dx, y + dy), (PINK if i % 2 else WHITE) if on else "#FFD0E0" if i % 2 else "#E8F8E0")
    return im


def shadow(x, w):
    im, d = layer()
    if -20 < x < SIZE + 20:
        d.rectangle((x - w // 2 + 2, FLOOR, x + w // 2 - 2, FLOOR + 1), DARK)
        d.rectangle((x - w // 2 + 4, FLOOR + 2, x + w // 2 - 4, FLOOR + 2), DARK)
        d.point((x - w // 2 + 1, FLOOR), DARK); d.point((x + w // 2 - 1, FLOOR), DARK)
    return im


def pashmina(pose, x):
    out = np.zeros((SIZE, SIZE, 4), np.uint8)
    h, w = pose.shape[:2]
    left, top = x - w // 2, FLOOR + 1 - h
    for j, i in zip(*pose[..., 3].nonzero()):
        if 0 <= left + i < SIZE:
            out[top + j, left + i] = pose[j, i]
    return Image.fromarray(out)


def extras(name, k):
    """What floats around her in each act."""
    im, d = layer()
    if name == "cheer":
        for born, x in ((0, 12), (5, 48), (10, 17), (15, 44)):
            age = k - born
            if 0 <= age < 12:
                sway = (0, 1, 0, -1)[age // 2 % 4]
                glyph(d, HEART, x + sway, 22 - age, PINK, INK)
                d.point((x + sway + 1, 23 - age), WHITE)
    elif name == "groom":
        for born, x, y in ((2, 11, 30), (6, 50, 24), (10, 13, 18), (14, 48, 36), (18, 10, 26), (22, 51, 30)):
            age = k - born
            if 0 <= age < 6:
                g = TWINKLE[(2, 1, 0, 0, 1, 2)[age]]
                glyph(d, g, x - len(g) // 2, y - len(g) // 2, WHITE)
    elif name == "happy":
        for born, x in ((0, 47), (5, 12), (10, 50), (14, 9)):
            age = k - born
            if 0 <= age < 9:
                glyph(d, NOTE, x + (0, 1)[age // 2 % 2], 24 - age, PINK, INK)
    elif name == "sleep":
        for born in (1, 9, 17):
            age = k - born
            if 0 <= age < 10:
                glyph(d, ZED, 42 + age // 2 + (age // 3 % 2), 26 - age * 2, WHITE, INK)
    elif name == "wake" and k < 6:
        glyph(d, BANG, 45, 16 - (k < 1), PINK, INK)
    return im


def stack(t, plan):
    """Frame t as named layers, bottom first."""
    pose, x, name, k = plan[t]
    return [
        ("Sky", sky()), ("Sun", sun(t)), ("Clouds", clouds(t, len(plan))), ("Hills", hills()),
        ("Sunflowers", sunflowers(t)), ("Meadow", meadow(t)),
        ("Shadow", shadow(x, pose.shape[1])), ("Pashmina", pashmina(pose, x)),
        ("Hearts and notes", extras(name, k)),
    ]


def flatten(layers):
    im = Image.new("RGBA", (SIZE, SIZE))
    for _, a in layers:
        im.alpha_composite(a)
    return im


def build(plan):
    lib = {"win32": "makapix_ffi.dll", "darwin": "libmakapix_ffi.dylib"}.get(sys.platform, "libmakapix_ffi.so")
    dll = ct.CDLL(str(ROOT / "target" / "release" / lib))
    P, I = ct.c_void_p, ct.c_int
    def api(name, res, *args):
        fn = getattr(dll, "mkpx_" + name); fn.restype = res; fn.argtypes = args
        return fn
    new, free = api("new", P, ct.c_uint16, ct.c_uint16), api("free", None, P)
    run = api("run", ct.c_char_p, P, P, ct.c_size_t)
    save, load = api("save", P, P, P), api("load", I, P, P, ct.c_size_t)
    release = api("free_bytes", None, P, ct.c_uint64)
    render = api("composite_frame", I, P, ct.c_uint32, P, ct.c_size_t)

    p, drawn, loop = new(SIZE, SIZE), [], len(plan)
    for t in range(loop):
        layers = stack(t, plan)
        drawn.append(flatten(layers))
        cmds = ["AddFrame()" if t else "SetAA(false)", f"SetActiveFrame({t})", f"SetFrameDuration({t},{TICK})"]
        cmds += ["AddLayer()"] * (len(layers) - 1)   # every frame has all nine, empty or not
        for k, (name, im) in enumerate(layers):
            cmds += [f"RenameLayer({k},{name})", f"SetActiveLayer({k})"]
            a = np.array(im)
            assert set(np.unique(a[..., 3])) <= {0, 255}, name
            pix = a.view(np.uint32).reshape(SIZE, SIZE)
            for value in np.unique(pix):
                if not value >> 24:
                    continue
                mask = pix == value
                ys, xs = mask.nonzero()
                x, y = xs.min(), ys.min()
                crop = mask[y:ys.max() + 1, x:xs.max() + 1]
                h, w = crop.shape
                bits = np.packbits(crop, bitorder="little").tobytes().hex()
                cmds += [f"SetPrimaryColor(#{int(value).to_bytes(4, 'little').hex()})", f"MaskStamp({x},{y},{w},{h},{bits})"]
        if t == loop - 1:
            cmds += ["SetActiveFrame(0)", "SetActiveLayer(7)"]
        script = "\n".join(cmds).encode()
        err = run(p, script, len(script))
        assert not err, err
    length = ct.c_uint64()
    raw = save(p, ct.byref(length)); assert raw
    path = HERE / (NAME + ".mkpx")
    path.write_bytes(ct.string_at(raw, length.value))
    release(raw, length); free(p)

    p, data = new(1, 1), path.read_bytes()   # read the file back and compare every frame
    assert load(p, data, len(data)) == 0
    for t in range(loop):
        buf = ct.create_string_buffer(SIZE * SIZE * 4)
        assert render(p, t, buf, len(buf)) == len(buf)
        assert buf.raw == drawn[t].tobytes(), t
    free(p)
    print(f"{path.name}: {loop} frames, {loop * TICK / 1000:.1f} s loop, {len(data)} bytes, verified")


def preview(plan):
    frames = [flatten(stack(t, plan)).convert("RGB") for t in range(len(plan))]
    first = {}
    for t, (_, _, name, k) in enumerate(plan):
        first.setdefault(name, t)
    picks = [first["in"] + 16, first["hello"] + 6, first["wiggle"] + 2, first["cheer"] + 8, first["cheer"] + 17,
             first["groom"] + 9, first["happy"] + 7, first["sit"] + 12, first["sleep"] + 6, first["sleep"] + 20,
             first["wake"] + 2, first["out"] + 10]
    sheet = Image.new("RGB", (6 * 260, 2 * 260), "#101010")
    for k, t in enumerate(picks):
        sheet.paste(frames[t].resize((256, 256), 0), (2 + 260 * (k % 6), 2 + 260 * (k // 6)))
    sheet.save(HERE / "preview.png")
    big = [f.resize((256, 256), 0) for f in frames]
    big[0].save(HERE / "preview.gif", save_all=True, append_images=big[1:], loop=0, duration=TICK)
    print("preview:", len(plan), "frames", {n: t for n, t in first.items()})


if __name__ == "__main__":
    plan = routine()
    (build if "--build" in sys.argv else preview)(plan)
