"""Request 24, step 2: the 64 x 64 scroller, from the sprites `extract.py` wrote to `sprites/`.

    python make.py            # preview.png (twelve frames, enlarged) and preview.gif
    python make.py --build    # zelda-vram-scroller.mkpx, checked pixel for pixel against the drawing

The window is the center 32 x 32: two 16-pixel lines of creatures, the upper one walking left and the
lower one right, one pixel a frame. When both lines have passed, the window is empty for a while and
the three creatures too tall for a line appear in it, called in by the sheet's white rings and sent
off by its orange burst. The border is twelve of the sheet's blocks. White rings pop on every third
block and step clockwise; a block takes its next palette when a ring pops on it.

Everything repeats exactly after the loop. Needs the engine: `cargo build -p makapix-ffi --release`.
"""
import ctypes as ct
import math
import sys
from pathlib import Path
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
ROOT = HERE.parent.parent
NAME = "zelda-vram-scroller"
SIZE, RING, WIN = 64, 16, 32
TICK = 50        # ms a frame
SPACE = 6        # least empty pixels between two creatures
STEP = 6         # frames between two ring pops on the border
PERIOD = 12 * STEP   # the border repeats after twelve pops
SHOW = 116       # least frames the window stays empty for the large creatures
PURPLE = ((0x80, 0x00, 0x80, 255), (0x70, 0x00, 0x74, 255))  # the sheet's cell color and a shade of it

# (sprite, frames a pose is held). The rhino looks left and the beetles right on the sheet, so they
# go on the line that walks their way; nothing is mirrored except the fire, which the NES itself
# animates by mirroring its one pose.
UPPER = [("rhino-side", 8), ("tektite-blue", 6), ("octo-blue", 6), ("moblin-blue", 6), ("trap-blue", 4),
         ("wizard-blue-front", 6), ("wizard-orange-back", 6), ("flame-ghost", 5), ("hat-blue", 8),
         ("fuzzy-blue", 5), ("goblin-blue", 10), ("ghost-blue", 10), ("eye-blue", 10), ("golem-orange", 8),
         ("ring-white", 5)]
LOWER = [("beetle-blue-side", 1), ("tektite-orange", 6), ("moblin-red", 6), ("bubble-blue", 3),
         ("imp-red", 6), ("fire", 3), ("wizard-orange-front", 6), ("wizard-blue-back", 6), ("hat-orange", 8),
         ("hand-blue", 6), ("goblin-orange", 10), ("striped-white", 5), ("eye-red", 10), ("sprout-green", 10),
         ("mummy-orange", 1), ("beetle-orange-side", 1)]


def blank():
    return np.zeros((SIZE, SIZE, 4), np.uint8)


def sprite(name):
    out = [np.array(Image.open(p).convert("RGBA")) for p in sorted((HERE / "sprites" / name).glob("*.png"))]
    assert out, name
    return out


def paste(im, f, x, y, clip=True):
    """Lay sprite f with its top left at canvas (x, y); `clip` keeps it inside the window."""
    lo, hi = (RING, RING + WIN) if clip else (0, SIZE)
    for j, i in zip(*f[..., 3].nonzero()):
        if lo <= x + i < hi and lo <= y + j < hi:
            im[y + j, x + i] = f[j, i]


# ---- the two lines ----------------------------------------------------------------------------

def lines():
    rows = []
    for row in (UPPER, LOWER):
        out = []
        for name, hold in row:
            frames = sprite(name)
            if name == "fire":
                frames = [frames[0], frames[0][:, ::-1]]
            out.append((frames, hold))
        rows.append(out)
    width = max(sum(f[0].shape[1] for f, _ in row) + SPACE * (len(row) - 1) for row in rows)
    loop = math.ceil((width + WIN + SHOW) / PERIOD) * PERIOD
    placed = []
    for row in rows:
        spare = width - sum(f[0].shape[1] for f, _ in row)
        x, out = 0, []
        for i, (frames, hold) in enumerate(row):
            out.append((x, frames, hold))
            if i + 1 < len(row):
                x += frames[0].shape[1] + spare * (i + 1) // (len(row) - 1) - spare * i // (len(row) - 1)
        placed.append(out)
    return loop, width, placed


def draw_line(row, t, loop, direction, floor):
    """One line at frame t. A creature at p comes in at the window's edge at frame p."""
    im = blank()
    for p, frames, hold in row:
        n = len(frames)
        cycles = max(1, round(loop / (n * hold)))
        f = frames[(t * cycles * n // loop) % n]
        h, w = f.shape[:2]
        x = p + WIN - t if direction < 0 else t - w - p
        if -w < x < WIN:
            paste(im, f, RING + x, floor + 1 - h)
    return im


# ---- the large creatures ----------------------------------------------------------------------

def show(t, start, length):
    """The window while it is empty: (creatures layer, effects layer). Two acts of equal length."""
    big, fx = blank(), blank()
    rings, burst = sprite("effect-rings"), sprite("effect-burst")
    act = length // 2
    k, u = divmod(t - start, act)
    if not 0 <= t - start < 2 * act:
        return big, fx
    cast = [[("dragon-large", 0, 0)], [("rhino-front", 0, 0), ("dragon-small", 16, 8)]][k]
    arrive, leave = 4, act - 4 - 9          # rings for 12 frames, then the creature, then the burst for 9
    effect = None
    if arrive <= u < arrive + 12:
        effect = rings[(u - arrive) // 3]
    elif leave <= u < leave + 9:
        effect = burst[(u - leave) // 3]
    if arrive + 9 <= u < leave + 3:       # in under the last ring, out under the first burst
        for name, x, y in cast:
            paste(big, sprite(name)[0], RING + x, RING + y)
    if effect is not None:
        for x in (0, 16):
            for y in (0, 16):
                paste(fx, effect, RING + x, RING + y)
    return big, fx


# ---- the border -------------------------------------------------------------------------------

CELLS = [(0, 0), (16, 0), (32, 0), (48, 0), (48, 16), (48, 32), (48, 48), (32, 48), (16, 48), (0, 48), (0, 32), (0, 16)]
POP = [0, 1, 2, 3, 3]   # the ring's pose on each frame of a pop; the block changes with pose 2


def border(t):
    blocks, rings = blank(), blank()
    tiles, pops = sprite("block"), sprite("effect-rings")
    step, u = divmod(t, STEP)
    for i, (x, y) in enumerate(CELLS):
        first = i % 3                       # block i is popped at steps first, first + 3, ...
        done = (step - first) // 3 + 1      # pops begun so far
        mine = (step - first) % 3 == 0
        if mine and u < 2:
            done -= 1                       # this pop has not changed the block yet
        paste(blocks, tiles[(i + 2 * done) % 8], x, y, clip=False)
        if mine and u < len(POP):
            paste(rings, pops[POP[u]], x, y, clip=False)
    return blocks, rings


def backdrop():
    im = blank()
    for y in range(WIN):
        for x in range(WIN):
            im[RING + y, RING + x] = PURPLE[(x // 8 + y // 8) % 2]
    return im


# ---- frames -----------------------------------------------------------------------------------

def stack(t, loop, width, placed):
    """Frame t as named layers, bottom first."""
    big, fx = show(t, width + WIN, loop - width - WIN)
    blocks, rings = border(t)
    return [
        ("Backdrop", backdrop()),
        ("Lower line", draw_line(placed[1], t, loop, +1, RING + 31)),
        ("Upper line", draw_line(placed[0], t, loop, -1, RING + 15)),
        ("Large creatures", big),
        ("Effects", fx),
        ("Border blocks", blocks),
        ("Border rings", rings),
    ]


def flatten(layers):
    im = Image.new("RGBA", (SIZE, SIZE))
    for _, a in layers:
        im.alpha_composite(Image.fromarray(a))
    return im


def build(loop, width, placed):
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
        layers = stack(t, loop, width, placed)
        drawn.append(flatten(layers))
        cmds = ["AddFrame()" if t else "SetAA(false)", f"SetActiveFrame({t})", f"SetFrameDuration({t},{TICK})"]
        cmds += ["AddLayer()"] * (len(layers) - 1)   # every frame has all seven, empty or not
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


def preview(loop, width, placed):
    frames = [flatten(stack(t, loop, width, placed)).convert("RGB") for t in range(loop)]
    assert frames[0].tobytes() != frames[1].tobytes()
    start, act = width + WIN, (loop - width - WIN) // 2
    picks = [loop * k // 9 for k in range(1, 7)] + [start + 8, start + 13, start + 40, start + act - 9, start + act + 13, start + act + 40]
    sheet = Image.new("RGB", (6 * 260, 2 * 260), "#101010")
    for k, t in enumerate(picks):
        sheet.paste(frames[t].resize((256, 256), 0), (2 + 260 * (k % 6), 2 + 260 * (k // 6)))
    sheet.save(HERE / "preview.png")
    big = [f.resize((256, 256), 0) for f in frames]
    big[0].save(HERE / "preview.gif", save_all=True, append_images=big[1:], loop=0, duration=TICK)
    print("preview:", loop, "frames, lines", width, "px, window empty from", start)


if __name__ == "__main__":
    loop, width, placed = lines()
    (build if "--build" in sys.argv else preview)(loop, width, placed)
