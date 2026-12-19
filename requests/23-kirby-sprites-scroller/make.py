"""Request 23, step 2: the 64 x 64 scroller, from the frames `extract.py` wrote to `sprites/`.

    python make.py            # preview.png (six frames, enlarged) and preview.gif
    python make.py --build    # kirby-sprites-scroller.mkpx, checked pixel for pixel against the drawing

Layout: the window is the center 32 x 32. Two 16-pixel lines of characters cross it, the upper one to
the left and the lower one to the right, one pixel a frame. Around it a 16-pixel border: candy stripes
that slide, a trim, and stars that march clockwise. Everything repeats exactly after LOOP frames.

Needs the engine: `cargo build -p makapix-ffi --release` at the repository root.
"""
import ctypes as ct
import math
import sys
from pathlib import Path
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
ROOT = HERE.parent.parent
NAME = "kirby-sprites-scroller"
SIZE, RING, WIN = 64, 16, 32
TICK = 60       # ms a frame
HOLD = 5        # frames each sprite pose is held, about
SPACE = 6       # least empty pixels between two characters
STEP = 24       # the border repeats every STEP frames, so the loop is a multiple of it

# The sprites use all sixteen PICO-8 colors, so the window keeps the sheet's own purples, the one
# backdrop every character was drawn to be read against. The border is PICO-8.
INK, CREAM = "#1D2B53", "#FFF1E8"
STRIPES = ("#FF77A8", "#FFCCAA")
GOLD, GLOW, AMBER = "#FFEC27", "#FFF1E8", "#FFA300"
SKY, CLOUD = "#6C00B8", "#7E12CC"
FLOOR = ("#9600FF", "#4A0080")
PUFF = ["..XXX...", ".XXXXXX.", "XXXXXXXX"]
STAR = ["...X...", "..XXX..", "XXXXXXX", ".XXXXX.", ".XXXXX.", ".XX.XX.", ".X...X."]


def rgba(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) + (255,)


def blank():
    return np.zeros((SIZE, SIZE, 4), np.uint8)


def in_ring():
    y, x = np.mgrid[:SIZE, :SIZE]
    return (x < RING) | (x >= SIZE - RING) | (y < RING) | (y >= SIZE - RING)


# ---- the characters ---------------------------------------------------------------------------

def load_animations():
    import json
    out = []
    left = [a["faces_left"] for a in json.loads((HERE / "sprites.json").read_text())]
    for folder in sorted(p for p in (HERE / "sprites").iterdir() if p.is_dir()):
        frames = [np.array(Image.open(p).convert("RGBA")) for p in sorted(folder.glob("*.png"))]
        if frames:
            for f in frames:
                f[f[..., 3] < 128] = 0   # the editor's pixels are whole: no soft edges
                f[..., 3][f[..., 3] > 0] = 255
            if left[int(folder.name)]:
                frames = [f[:, ::-1] for f in frames]   # in memory every character looks right
            out.append(frames)
    return out


def lines(anims):
    """Deal the animations onto the two lines and space each line out over the loop length."""
    rows = [anims[0::2], anims[1::2] or anims[:1]]
    need = max(sum(a[0].shape[1] + SPACE for a in row) for row in rows)
    need = max(need, WIN + max(a[0].shape[1] for a in anims) + 1)
    loop = math.ceil(need / STEP) * STEP
    placed = []
    for row in rows:
        spare = loop - sum(a[0].shape[1] for a in row)
        x, out = 0, []
        for i, a in enumerate(row):
            out.append((x, a))
            x += a[0].shape[1] + (spare * (i + 1)) // len(row) - (spare * i) // len(row)
        placed.append(out)
    return loop, placed


def draw_line(row, t, loop, direction, floor):
    """One line at frame t. `floor` is the canvas row its characters stand on."""
    im = blank()
    for x0, frames in row:
        n = len(frames)
        cycles = max(1, round(loop / (n * HOLD)))
        f = frames[(t * cycles * n // loop) % n]
        if direction < 0:
            f = f[:, ::-1]
        h, w = f.shape[:2]
        for x in {(x0 + direction * t) % loop, (x0 + direction * t) % loop - loop}:
            left, top = RING + x, floor + 1 - h
            for j in range(h):
                for i in range(w):
                    px, py = left + i, top + j
                    if RING <= px < RING + WIN and RING <= py < RING + WIN and f[j, i, 3]:
                        im[py, px] = f[j, i]
    return im


# ---- the border -------------------------------------------------------------------------------

def sky():
    im = blank()
    for k in range(2):
        top = RING + 16 * k
        im[top:top + 16, RING:RING + WIN] = rgba(SKY)
        im[top + 14, RING:RING + WIN] = rgba(FLOOR[0])
        im[top + 15, RING:RING + WIN] = rgba(FLOOR[1])
    return im


def clouds(t, loop):
    """Two puffs a line, drifting the characters' way at a crawl: once around the window a loop."""
    im = blank()
    shift = t * WIN // loop
    for k, (direction, spots) in enumerate(((-1, ((3, 1), (19, 3))), (+1, ((10, 3), (25, 1))))):
        for x0, y0 in spots:
            for j, line in enumerate(PUFF):
                for i, ch in enumerate(line):
                    if ch == "X":
                        im[RING + 16 * k + y0 + j, RING + (x0 + i + direction * shift) % WIN] = rgba(CLOUD)
    return im


def stripes(t):
    y, x = np.mgrid[:SIZE, :SIZE]
    im = blank()
    band = ((x + y + t) // 4) % 2
    for k in range(2):
        im[in_ring() & (band == k)] = rgba(STRIPES[k])
    return im


def trim():
    im = blank()
    def frame(inset, c):
        a, b = inset, SIZE - 1 - inset
        im[a, a:b + 1] = im[b, a:b + 1] = im[a:b + 1, a] = im[a:b + 1, b] = rgba(c)
    frame(0, INK); frame(1, CREAM); frame(2, INK)
    frame(RING - 1, INK); frame(RING - 2, CREAM); frame(RING - 3, INK)
    for cx in (1, SIZE - 2):          # a gold stud on each corner
        for cy in (1, SIZE - 2):
            im[cy - 1:cy + 2, cx - 1:cx + 2] = rgba(INK)
            im[cy, cx] = rgba(GOLD)
    return im


def track(d):
    """The point d pixels along the square the stars walk, clockwise from the top left."""
    a, side = RING // 2, SIZE - RING
    d %= 4 * side
    k, r = divmod(d, side)
    return [(a + r, a), (a + side, a + r), (a + side - r, a + side), (a, a + side - r)][k]


def stars(t):
    im = blank()
    for s in range(8):
        cx, cy = track(s * 24 + t)
        lit = (s + t // 6) % 2
        for j, line in enumerate(STAR):
            for i, ch in enumerate(line):
                if ch == "X":
                    x, y = cx - 3 + i, cy - 3 + j
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        if not im[y + dy, x + dx, 3]:
                            im[y + dy, x + dx] = rgba(INK)
        for j, line in enumerate(STAR):
            for i, ch in enumerate(line):
                if ch == "X":
                    im[cy - 3 + j, cx - 3 + i] = rgba((GLOW if lit else GOLD) if j < 4 else (GOLD if lit else AMBER))
    return im


# ---- frames -----------------------------------------------------------------------------------

def stack(t, loop, placed):
    """Frame t as named layers, bottom first."""
    return [
        ("Backdrop", sky()),
        ("Clouds", clouds(t, loop)),
        ("Lower line", draw_line(placed[1], t, loop, +1, RING + 29)),
        ("Upper line", draw_line(placed[0], t, loop, -1, RING + 13)),
        ("Border stripes", stripes(t)),
        ("Border trim", trim()),
        ("Border stars", stars(t)),
    ]


def flatten(layers):
    im = Image.new("RGBA", (SIZE, SIZE))
    for _, a in layers:
        im.alpha_composite(Image.fromarray(a))
    return im


def build(loop, placed):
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

    p, drawn = new(SIZE, SIZE), []
    for t in range(loop):
        layers = stack(t, loop, placed)
        drawn.append(flatten(layers))
        cmds = ["AddFrame()" if t else "SetAA(false)", f"SetActiveFrame({t})", f"SetFrameDuration({t},{TICK})"]
        cmds += ["AddLayer()"] * (len(layers) - 1)
        for k, (name, a) in enumerate(layers):
            cmds += [f"RenameLayer({k},{name})", f"SetActiveLayer({k})"]
            pix = a.view(np.uint32).reshape(SIZE, SIZE)
            for value in np.unique(pix):
                if not value:
                    continue
                mask = pix == value
                ys, xs = mask.nonzero()
                x, y = xs.min(), ys.min()
                crop = mask[y:ys.max() + 1, x:xs.max() + 1]
                h, w = crop.shape
                bits = np.packbits(crop, bitorder="little").tobytes().hex()
                cmds += [f"SetPrimaryColor(#{int(value).to_bytes(4, 'little').hex()})", f"MaskStamp({x},{y},{w},{h},{bits})"]
        if t == loop - 1:
            cmds += ["SetActiveFrame(0)", "SetActiveLayer(0)"]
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


def preview(loop, placed):
    frames = [flatten(stack(t, loop, placed)).convert("RGB") for t in range(loop)]
    picks = [frames[loop * k // 6] for k in range(6)]
    sheet = Image.new("RGB", (6 * 260, 260), "#101010")
    for k, f in enumerate(picks):
        sheet.paste(f.resize((256, 256), 0), (2 + 260 * k, 2))
    sheet.save(HERE / "preview.png")
    big = [f.resize((256, 256), 0) for f in frames]
    big[0].save(HERE / "preview.gif", save_all=True, append_images=big[1:], loop=0, duration=TICK)
    print("preview:", loop, "frames")


if __name__ == "__main__":
    loop, placed = lines(load_animations())
    (build if "--build" in sys.argv else preview)(loop, placed)
