"""Request 26: three looping announcements of what is new between 1.31.0 and 1.32.1.

    python make.py            # preview.png, three frames of each
    python make.py 0 1 2      # build the .mkpx and the .webp of each (needs target/release/makapix_ffi.dll)

Each frame is composed here as a stack of named, opaque-pixel layers; the engine then paints every
pixel itself (one MaskStamp per color per layer), saves the .mkpx, and its composite of every frame
is checked against the picture composed here. No Live layers: every layer is plain pixels.
"""
from math import cos, pi, sin, tau
from pathlib import Path
import ctypes as ct
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(next((ROOT / 'requests').glob('17-*'))))
import kit  # noqa: E402  (the reader of the app's bundled .mkf fonts)

MS = 90         # milliseconds a frame


def layer(name, bg=None):
    global d
    im = Image.new('RGBA', (128, 128), bg)
    stack.append((name, im))
    d = ImageDraw.Draw(im)


def box(x, y, w, h, c, r=0):
    if w < 1 or h < 1:
        return
    if r:
        d.rounded_rectangle((x, y, x + w - 1, y + h - 1), r, c)
    else:
        d.rectangle((x, y, x + w - 1, y + h - 1), c)


def frame(x, y, w, h, c):
    box(x, y, w, 1, c); box(x, y + h - 1, w, 1, c); box(x, y, 1, h, c); box(x + w - 1, y, 1, h, c)


def oval(x, y, w, h, c):
    d.ellipse((x - w, y - h, x + w, y + h), c)


def ring(x, y, r, c):
    d.ellipse((x - r, y - r, x + r, y + r), None, c)


def poly(p, c):
    d.polygon(p, c)


def line(p, c, w=1):
    d.line(p, c, w)


def dot(x, y, c):
    d.point((x, y), c)


def star(x, y, r, c):
    if r < 1:
        return dot(x, y, c)
    line([x - r, y, x + r, y], c)
    line([x, y - r, x, y + r], c)


def label(s, y, c, f='pixellari', x=64):
    font = kit.font('latin_' + f)
    a, b, u, _ = font.ink(s)
    assert u - a + 1 <= 126, (s, u - a + 1)
    for i, j in font.layout(s)[0]:
        dot(x - (u - a + 1) // 2 + i - a, y + j - b, c)


def words(head, line1, line2, fg, accent, shade, ground, top=None):
    layer('Caption ground')
    box(0, 99, 128, 29, ground)
    layer('Headline')
    label(head, 8, shade)
    label(head, 6, top or fg)
    layer('Caption, first line')
    label(line1, 104, fg, 'tiny5')
    layer('Caption, second line')
    label(line2, 115, accent, 'tiny5')


def ease(u):
    u = min(1, max(0, u))
    return u * u * (3 - 2 * u)


# ---- 1. Import frames, layers come along ------------------------------------------------------

SKY = '#7fd0ff'; GRASS = '#3fae5a'; BALL = '#ff5c5c'; BALL_HI = '#ffd0c0'
HEIGHTS = [6, 6, 3, 0, 3]     # the ball's height above the grass in each frame of the finished loop


def thumb_back(x, y, z=1):
    """The background layer of a 12 x 12 thumbnail: sky, a cloud and grass."""
    box(x, y, 12 * z, 12 * z, SKY)
    box(x + 7 * z, y + 2 * z, 4 * z, z, '#ffffff'); box(x + 8 * z, y + z, 2 * z, z, '#ffffff')
    box(x, y + 10 * z, 12 * z, 2 * z, GRASS)


def thumb_ball(x, y, k, z=1):
    """The ball layer of frame k."""
    h = HEIGHTS[k]
    box(x + 4 * z, y + (7 - h) * z, 3 * z, 3 * z, BALL)
    box(x + 4 * z, y + (7 - h) * z, z, z, BALL_HI)


def frames():
    ink = '#101a33'; cream = '#fff3e0'; gold = '#ffd166'; panel = '#26365f'; slot = '#1a2747'
    layer('Background', '#1b2a4a')
    for y in range(26, 96, 8):
        for x in range(2 + y % 16 // 2, 128, 8):
            dot(x, y, '#223459')
    # When each of the three imported frames leaves the source and lands in the strip.
    starts = [6, 18, 30]
    landed = [f >= s + 10 for s in starts]
    count = 2 + sum(landed)

    layer('Source drawing')
    box(5, 30, 50, 60, ink, 4)
    box(6, 31, 48, 58, panel, 3)
    box(6, 31, 48, 11, '#34487c', 3)
    label('My Drawings', 34, cream, 'tiny5', 30)
    for k in range(3):
        box(8 + k * 15, 60, 14, 14, ink)
    layer('Source frames, background layer')
    for k in range(3):
        thumb_back(9 + k * 15, 61)
    layer('Source frames, ball layer')
    for k in range(3):
        thumb_ball(9 + k * 15, 61, k + 2)
    layer('Source picks')
    for k in range(3):
        if f >= starts[k] - 4:
            frame(8 + k * 15, 60, 14, 14, gold)
            box(17 + k * 15, 70, 5, 4, gold); dot(18 + k * 15, 72, ink); dot(19 + k * 15, 73, ink)
            dot(20 + k * 15, 72, ink); dot(21 + k * 15, 71, ink)
        label(str(k + 1), 78, '#8ea0d0', 'tiny5', 15 + k * 15)

    layer('Your drawing')
    box(66, 26, 58, 68, ink, 4)
    box(67, 27, 56, 66, panel, 3)
    box(76, 30, 38, 38, ink)
    box(68, 73, 54, 16, slot, 2)
    for k in range(5):
        box(69 + k * 11, 75, 10, 12, ink if k < count else '#223459', 1)
    layer('Canvas, background layer')
    thumb_back(77, 31, 3)
    layer('Canvas, ball layer')
    thumb_ball(77, 31, (f // 3) % count, 3)
    layer('Frame strip, background layer')
    for k in range(count):
        box(70 + k * 11, 76, 8, 10, SKY); box(70 + k * 11, 84, 8, 2, GRASS)
    layer('Frame strip, ball layer')
    for k in range(count):
        box(73 + k * 11, 81 - HEIGHTS[k] * 5 // 6, 2, 2, BALL)
    layer('Frame strip, playhead')
    frame(69 + (f // 3) % count * 11, 75, 10, 12, cream)

    # The frame in flight: its two layers travel as two sheets, a little apart.
    fx = fy = None
    for k in range(3):
        g = f - starts[k]
        if 0 <= g < 10:
            u = ease(g / 9)
            fx = round(9 + k * 15 + (69 + (k + 2) * 11 - 9 - k * 15) * u)
            fy = round(61 + (74 - 61) * u - 22 * sin(pi * u))
            gap = round(3 * sin(pi * u))
            fk = k + 2
    layer('Flying frame, background layer')
    if fx is not None:
        box(fx - 1 - gap, fy - 1 + gap, 14, 14, ink)
        thumb_back(fx - gap, fy + gap)
    layer('Flying frame, ball layer')
    if fx is not None:
        frame(fx - 1 + gap, fy - 1 - gap, 14, 14, cream)
        thumb_ball(fx + gap, fy - gap, fk)
    layer('Sparkles')
    for k in range(3):
        g = f - starts[k] - 10
        if 0 <= g < 4:
            star(74 + (k + 2) * 11, 73, 3 - g, gold)
    if f >= 42:
        for i, (x, y) in enumerate([(72, 34), (118, 40), (112, 66), (70, 62)]):
            star(x, y, (f + i) % 3, gold)
    words('Import frames', 'From a file or from My Drawings.', 'Their layers come along.',
          cream, gold, '#34487c', ink)


# ---- 2. Open from photos ----------------------------------------------------------------------

PHOTO = ['#2b2a6e', '#4a3a8e', '#7a4a9e', '#b0569a', '#e0647e', '#ff8a6a', '#ffb060', '#ffd27a']


def photo(x, y, w, h, z=1):
    """A sunset photograph sampled at w x h and shown z pixels a sample: fewer samples, bigger pixels."""
    for j in range(h):
        for i in range(w):
            u = (i + .5) / w; v = (j + .5) / h
            c = PHOTO[min(7, int(v * 9.5 + .6 * sin(u * 5)))]
            if (u - .62) ** 2 * 1.7 + (v - .5) ** 2 < .03:
                c = '#fff4c0'
            hill = .72 + .12 * sin(u * 7 + 1) + .05 * sin(u * 17)
            if v > hill:
                c = '#3a2a5a' if v < hill + .09 else '#241a40'
            if v > .9:
                c = '#1a1230'
            box(x + i * z, y + j * z, z, z, c)


def photos():
    ink = '#2a1830'; cream = '#fff6e6'; gold = '#ffc94a'
    layer('Background', '#f2c9a0')
    for y in range(24, 99, 6):
        for x in range(y % 12 // 2, 128, 6):
            dot(x, y, '#e8b88c')
    layer('Table shadow')
    oval(31, 86, 26, 3, '#d9a47a')
    oval(95, 95, 26, 3, '#d9a47a')
    layer('Photo')
    box(5, 30, 54, 52, '#c9a890', 1)
    box(4, 29, 54, 52, cream, 1)
    photo(8, 33, 46, 36)
    box(12, 74, 22, 1, '#c9a890'); box(12, 77, 14, 1, '#c9a890')
    layer('Phone')
    box(72, 24, 46, 72, ink, 7)
    box(73, 25, 44, 70, '#8a7aa8', 6)
    box(73, 25, 42, 69, '#d8cdf0', 6)
    box(76, 29, 38, 58, ink, 2)
    box(77, 30, 36, 56, '#1c1630', 1)
    box(90, 90, 10, 2, ink, 1)
    layer('Editor on the phone')
    for j in range(7):
        for i in range(8):
            box(79 + i * 4, 34 + j * 4, 4, 4, '#2c2448' if (i + j) % 2 else '#241d3c')
    for i, c in enumerate(['#ff8a6a', '#ffd27a', '#b0569a', '#4a3a8e', '#3fae5a', '#7fd0ff']):
        box(79 + i * 5, 68, 4, 4, c)
    for i in range(4):
        box(79 + i * 8, 76, 6, 6, '#3a3060', 1)
    box(79, 76, 6, 6, gold, 1)

    # The copy of the photo: lifts off, shrinks on its way, lands on the canvas, then turns to pixels.
    layer('Photo copy')
    u = ease((f - 6) / 16)
    if 2 <= f < 22:
        w = round(46 - 14 * u); h = round(36 - 11 * u)
        x = round(8 + (79 - 8) * u); y = round(33 + (36 - 33) * u - 14 * sin(pi * u))
        box(x - 1, y - 1, w + 2, h + 2, cream)
        photo(x, y, w, h)
    layer('Photo on the canvas')
    if f >= 22:
        g = f - 22
        if g < 5:
            photo(79, 36, 32, 25)
        elif g < 9:
            photo(79, 36, 16, 12, 2)
        else:
            photo(79, 36, 8, 6, 4)
    layer('Size arrows')
    if 22 <= f < 34:
        g = (f - 22) // 2 % 2
        for s in (-1, 1):
            x = 95 + s * (21 - g * 2)
            poly([x, 47, x + s * 3, 44, x + s * 3, 50], gold)
    layer('Sparkles')
    if f >= 31:
        for i, (x, y) in enumerate([(78, 33), (112, 35), (110, 62), (80, 63)]):
            star(x, y, (f + i) % 3, cream)
    words('Open from photos', 'Open or Import a photo, on phones.', 'Too large? It is made smaller.',
          cream, gold, '#e0a070', ink, top=ink)


# ---- 3. Slow, on more tools -------------------------------------------------------------------

TOOLS = ['Line', 'Shape', 'Gradient', 'Select', 'Curve']


def slow():
    ink = '#0d1420'; cream = '#f4f0e0'; gold = '#ffd166'; mint = '#6ee7b7'
    k = f // 10; g = f % 10
    layer('Background', '#16202e')
    layer('Canvas')
    box(9, 23, 110, 58, ink, 2)
    box(10, 24, 108, 56, '#22304a')
    for y in range(24, 80, 8):
        for x in range(10, 118, 8):
            if (x // 8 + y // 8) % 2:
                box(x, y, min(8, 118 - x), 8, '#263654')
    # The finger travels far; under Slow the draft's end follows a quarter of the way.
    u = ease(g / 8)
    fx0, fy0 = 44, 66
    fx = round(fx0 + 62 * u); fy = round(fy0 - 34 * u)
    ax, ay = 22, 70
    ex0, ey0 = 52, 58
    ex = ex0 + (fx - fx0) // 4; ey = ey0 + (fy - fy0) // 4

    layer('Finger trail')
    for i in range(0, 11):
        v = i / 10
        if v <= u:
            dot(round(fx0 + 62 * v), round(fy0 - 34 * v), '#5a6c94')
    layer('Draft')
    tool = TOOLS[k]
    if tool == 'Line':
        line([ax, ay, ex, ey], mint, 2)
    elif tool == 'Shape':
        frame(ax, ey, ex - ax + 1, ay - ey + 1, mint)
        frame(ax + 1, ey + 1, ex - ax - 1, ay - ey - 1, mint)
    elif tool == 'Gradient':
        steps = ['#ff5c7a', '#ff8a6a', '#ffb060', '#ffd27a', '#fff4c0']
        n = ex - ax
        for i in range(n + 1):
            x = ax + i; y = ay + round((ey - ay) * i / n)
            box(x, y - 3, 1, 7, steps[min(4, i * 5 // (n + 1))])
    elif tool == 'Select':
        for i in range(ax, ex + 1):
            for y in (ey, ay):
                dot(i, y, cream if (i + f) % 4 < 2 else ink)
        for j in range(ey, ay + 1):
            for x in (ax, ex):
                dot(x, j, cream if (j + f) % 4 < 2 else ink)
    else:
        cx, cy = ax + 6, ey - 16
        prev = None
        for i in range(25):
            v = i / 24
            p = (round((1 - v) ** 2 * ax + 2 * v * (1 - v) * cx + v * v * ex),
                 round((1 - v) ** 2 * ay + 2 * v * (1 - v) * cy + v * v * ey))
            if prev:
                line([*prev, *p], mint, 2)
            prev = p
    layer('Draft handles')
    box(ax - 2, ay - 2, 5, 5, ink); box(ax - 1, ay - 1, 3, 3, cream)
    box(ex - 2, ey - 2, 5, 5, ink); box(ex - 1, ey - 1, 3, 3, gold)
    for i in range(0, ex - ex0 + 1, 2):
        dot(ex0 + i, ey0 - 5 + round((ey - ey0) * i / max(1, ex - ex0)), gold)
    layer('Finger')
    ring(fx, fy, 6, cream); ring(fx, fy, 5, cream)
    oval(fx, fy, 2, 2, cream)

    layer('Tool chip')
    box(10, 84, 58, 12, ink, 3)
    box(11, 85, 56, 10, '#2c3c5c', 2)
    label(tool, 87, cream, 'tiny5', 39)
    layer('Slow chip')
    lit = g % 4 < 2
    box(74, 83, 44, 14, gold if lit else '#c9a040', 4)
    box(75, 84, 42, 12, ink, 3)
    box(76, 85, 40, 10, gold, 2)
    label('Slow', 87, ink, 'tiny5', 101)
    box(80, 89, 3, 3, ink); dot(81, 90, mint)
    words('Slow: more tools', 'A big drag makes a small move.', 'Line, Shape, Gradient, Select, Curve.',
          cream, gold, '#2c3c5c', ink)


scenes = [(frames, 48), (photos, 48), (slow, 50)]
names = ['01-import-frames-layers-come-along', '02-open-from-photos', '03-slow-on-more-tools']


def draw(j, i):
    global stack, f, t, N
    scene, N = scenes[j]
    stack = []; f = i; t = tau * f / N
    scene()
    im = Image.new('RGBA', (128, 128))
    for _, pic in stack:
        im.alpha_composite(pic)
    return im


def preview():
    picks = [[4, 22, 45], [1, 14, 40], [7, 17, 47]]
    sheet = Image.new('RGB', (1536, 1536))
    for j in range(3):
        for i, p in enumerate(picks[j]):
            sheet.paste(draw(j, p).resize((512, 512), 0), (512 * i, 512 * j))
    sheet.save(HERE / 'preview.png')


def build(j):
    dll = ct.CDLL(str(ROOT / 'target/release/makapix_ffi.dll'))
    P = ct.c_void_p; I = ct.c_int

    def api(name, res, *args):
        fn = getattr(dll, 'mkpx_' + name); fn.restype = res; fn.argtypes = args
        return fn
    new = api('new', P, I, I)
    run = api('run', ct.c_char_p, P, P, ct.c_size_t)
    save = api('save', P, P, P)
    load = api('load', I, P, P, ct.c_size_t)
    free = api('free', None, P)
    release = api('free_bytes', None, P, ct.c_uint64)
    render = api('composite_frame', I, P, I, P, I)

    name = names[j]
    n = scenes[j][1]
    src = []; p = new(128, 128)
    titles = None
    for i in range(n):
        src.append(draw(j, i))
        # Every frame carries the same stack, so a layer means the same thing all along the loop.
        assert titles in (None, [s for s, _ in stack]), (name, i)
        titles = [s for s, _ in stack]
        cmds = ['AddFrame()' if i else 'SetAA(false)', f'SetActiveFrame({i})', f'SetFrameDuration({i},{MS})']
        cmds += ['AddLayer()'] * (len(stack) - 1)
        for k, (title, im) in enumerate(stack):
            cmds += [f'RenameLayer({k},{title})', f'SetActiveLayer({k})']
            pix = np.asarray(im).view('uint32').reshape(128, 128)
            for value in np.unique(pix):
                if not value:
                    continue
                assert value >> 24 == 255, (name, title, 'a pixel that is not opaque')
                color = int(value).to_bytes(4, 'little').hex()
                mask = pix == value
                ys, xs = mask.nonzero()
                x, y = xs.min(), ys.min()
                crop = mask[y:ys.max() + 1, x:xs.max() + 1]
                h, w = crop.shape
                bits = np.packbits(crop, bitorder='little').tobytes().hex()
                cmds += [f'SetPrimaryColor(#{color})', f'MaskStamp({x},{y},{w},{h},{bits})']
        if i == n - 1:
            cmds += ['SetActiveFrame(0)', 'SetActiveLayer(2)']
        script = '\n'.join(cmds).encode()
        err = run(p, script, len(script))
        assert not err, err
    length = ct.c_uint64()
    raw = save(p, ct.byref(length)); assert raw
    path = HERE / (name + '.mkpx'); path.write_bytes(ct.string_at(raw, length.value))
    release(raw, length); free(p)

    p = new(1, 1); data = path.read_bytes()
    assert load(p, data, len(data)) == 0
    frames_ = []
    for i in range(n):
        buf = ct.create_string_buffer(65536)
        assert render(p, i, buf, len(buf)) == len(buf)
        assert buf.raw == src[i].tobytes(), (name, i)
        frames_.append(Image.frombytes('RGBA', (128, 128), buf.raw).convert('RGB').resize((1024, 1024), 0))
    free(p)
    web = HERE / (name + '.webp')
    frames_[0].save(web, save_all=True, append_images=frames_[1:], loop=0, duration=MS, lossless=True, method=2)
    check = Image.open(web)
    assert check.info['loop'] == 0
    pos = 0
    for i in range(check.n_frames):
        check.seek(i); pixels = check.convert('RGB').tobytes()
        assert check.info['duration'] % MS == 0
        for _ in range(check.info['duration'] // MS):
            assert pixels == frames_[pos].tobytes()
            pos += 1
    assert pos == n
    print('verified', name, len(stack), 'layers,', pos, 'frames,', path.stat().st_size, 'bytes', flush=True)


if __name__ == '__main__':
    if len(sys.argv) == 1:
        preview()
    for arg in sys.argv[1:]:
        build(int(arg))
