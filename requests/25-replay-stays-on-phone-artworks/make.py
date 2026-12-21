"""Request 25: three looping artworks, one message.

    python make.py            # preview.png, one frame of each
    python make.py 0 1 2      # build the .mkpx and the .webp of each (needs target/release/makapix_ffi.dll)

Each frame is composed here as a stack of named, opaque-pixel layers; the engine then paints every
pixel itself (one MaskStamp per color per layer), saves the .mkpx, and its composite of every frame
is checked against the picture composed here.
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

N = 48          # frames a loop
MS = 90         # milliseconds a frame
LINE1 = 'Your Replay stays on your phone.'
LINE2 = 'Posting never shares it.'

# The artwork the artist drew: 12 x 12, the same in all three pictures.
ART = ['ssssssssssss', 'ssssssssssss', 'sssssyyyssss', 'ssssyyyyysss', 'ssssyyyyysss', 'ssssyyyyysss',
       'sssssyyyssss', 'ssgsssssssss', 'sgggssssggss', 'gggggssggggs', 'gggggggggggg', 'gggggggggggg']
ART_COLORS = {'s': '#ff7a8a', 'y': '#fff1a8', 'g': '#2b6a6c'}
# The order the artist painted it in: sky, then sun, then hills (what a Replay would show).
ART_ORDER = [(x, y) for c in 'syg' for y in range(12) for x in range(12) if ART[y][x] == c]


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


def oval(x, y, w, h, c):
    d.ellipse((x - w, y - h, x + w, y + h), c)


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


def heart(x, y, c):
    for j, row in enumerate(['1101100', '1111100', '0111000', '0010000']):
        for i, q in enumerate(row):
            if q == '1':
                dot(x + i, y + j, c)


def label(s, y, c, f='pixellari', x=64):
    font = kit.font('latin_' + f)
    a, b, u, _ = font.ink(s)
    for i, j in font.layout(s)[0]:
        dot(x - (u - a + 1) // 2 + i - a, y + j - b, c)


def words(fg, accent, shade, ground):
    layer('Caption ground')
    box(0, 99, 128, 29, ground)
    layer('Makapix Editor')
    label('Makapix Editor', 8, shade)
    label('Makapix Editor', 6, fg)
    layer('Your Replay stays on your phone')
    label(LINE1, 104, fg, 'tiny5')
    layer('Posting never shares it')
    label(LINE2, 115, accent, 'tiny5')


def art(x, y, z=1, count=144, frame=None):
    """The artwork at (x, y), z pixels a pixel; only its first `count` painted pixels."""
    if frame:
        box(x - z, y - z, 14 * z, 14 * z, frame)
    for i, j in ART_ORDER[:count]:
        box(x + i * z, y + j * z, z, z, ART_COLORS[ART[j][i]])


def reel(x, y, r, a, ink, metal, hub):
    oval(x, y, r, r, ink)
    oval(x, y, r - 1, r - 1, metal)
    for k in range(3):
        b = a + k * tau / 3
        u, v = x + round(r * .52 * cos(b)), y + round(r * .52 * sin(b))
        h = max(2, r // 4)
        oval(u, v, h, h, ink)
    oval(x, y, 2, 2, ink)
    dot(x, y, hub)


def padlock(x, y, gold, dark, light):
    d.arc((x + 2, y - 7, x + 10, y + 4), 180, 360, dark, 4)
    d.arc((x + 3, y - 6, x + 9, y + 4), 180, 360, light, 2)
    box(x - 1, y - 1, 15, 12, dark, 2)
    box(x, y, 13, 10, gold, 2)
    box(x + 1, y + 1, 11, 1, light)
    box(x + 5, y + 3, 3, 3, dark)
    box(x + 6, y + 5, 1, 3, dark)


def phone(x, y, w, h, ink, body, shade, screen, m=4):
    box(x, y, w, h, ink, 6)
    box(x + 1, y + 1, w - 2, h - 2, shade, 5)
    box(x + 1, y + 1, w - 4, h - 3, body, 5)
    box(x + m, y + m + 1, w - 2 * m, h - 2 * m - 6, ink, 2)
    box(x + m + 1, y + m + 2, w - 2 * m - 2, h - 2 * m - 8, screen, 1)
    box(x + w // 2 - 4, y + h - 6, 8, 2, ink, 1)


# ---- 1. The post flies, the reel stays --------------------------------------------------------

def flies():
    ink = '#1c1236'; cream = '#fff3e0'; gold = '#ffd166'
    layer('Dusk sky', '#2a1b4d')
    for y, h, c in [(40, 18, '#4a2a6e'), (58, 16, '#8a3a7a'), (74, 14, '#d8566a'), (88, 11, '#ff9a6b')]:
        box(0, y, 128, h, c)
        for x in range(y % 4, 128, 4):
            dot(x, y - 1 - x % 3, c)
    for i, (x, y) in enumerate([(8, 27), (17, 44), (70, 26), (120, 28), (66, 44), (6, 58), (123, 62)]):
        star(x, y, round(.8 + .8 * sin(t * 2 + i * 2)), cream)
    layer('Way to the Club')
    for k in range(1, 12):
        u = k / 12
        dot(48 + round(52 * u), 47 - round(10 * u + 10 * sin(pi * u)), '#b98ad0')
    layer('Posted artwork')
    u = min(1, max(0, (f - 4) / 24))
    u = u * u * (3 - 2 * u)
    if 4 <= f < 44:
        art(42 + round(51 * u), 40 - round(10 * u + 10 * sin(pi * u)), frame=cream)
    layer('Phone')
    oval(41, 97, 24, 3, '#b3405f')
    phone(22, 38, 39, 60, ink, '#ffe2b8', '#e9a983', '#2b1c52')
    layer('Replay reel')
    for x in range(28, 55, 6):
        box(x, 46, 3, 2, '#4a3a7a'); box(x, 78, 3, 2, '#4a3a7a')
    reel(41, 62, 12, t * 2, ink, '#9fd8ff', cream)
    layer('Padlock')
    padlock(35, 78 + (f % 24 < 2), gold, ink, '#fff1a8')
    layer('Makapix Club')
    for x, y, w, h in [(87, 56, 10, 8), (100, 52, 13, 11), (113, 57, 9, 7)]:
        oval(x, y + 2, w, h, '#e9a8c0')
    box(80, 56, 41, 11, '#e9a8c0', 4)
    for x, y, w, h in [(87, 55, 10, 8), (100, 51, 13, 11), (113, 56, 9, 7)]:
        oval(x, y, w, h, cream)
    box(80, 54, 41, 10, cream, 4)
    label('Club', 54, '#8a3a7a', 'tiny5', 101)
    layer('Hearts')
    if f >= 44:
        star(100, 37, (f - 43) * 2, cream)
    for k in range(3):
        g = f - 29 - k * 4
        if 0 <= g < 12:
            heart(84 + k * 13 + round(2 * sin(g)), 36 - g - k % 2 * 3, '#ff5c7a')
    words(cream, gold, '#8a3a7a', ink)


# ---- 2. Cozy desk at night --------------------------------------------------------------------

def desk():
    ink = '#0c0b1c'; cream = '#fff0c8'; warm = '#ffb45c'
    layer('Night wall', '#1d1a3a')
    for y in range(26, 84, 8):
        for x in range(4 + y % 16 // 2, 128, 8):
            dot(x, y, '#2a2656')
    layer('Window')
    box(66, 25, 56, 52, '#3a2330', 2)
    box(68, 27, 52, 46, '#6b4a3a')
    box(71, 30, 46, 40, '#0d1030')
    for i, (x, y) in enumerate([(75, 34), (110, 38), (80, 62), (112, 60), (100, 33), (74, 50)]):
        star(x, y, round(.7 + .7 * sin(t * 2 + i * 1.7)), '#8fa0e0')
    box(64, 73, 60, 4, '#8a5f4a')
    layer('Posted artwork')
    oval(94, 48, 14, 14, '#1b2258')
    oval(94, 48, 11, 11, '#2c3680')
    art(88, 42, frame=cream)
    for k in range(3):
        g = (f + k * 16) % 48
        if g < 14:
            heart(79 + k * 12, 38 - g // 2 + k % 2 * 20, '#ff5c7a')
    layer('Curtains')
    for x in (62, 118):
        box(x, 23, 9, 56, '#8e2f52')
        box(x + 2, 23, 2, 56, '#b0405f'); box(x + 6, 23, 1, 56, '#b0405f')
    box(60, 21, 69, 3, '#c9a24a')
    layer('Desk')
    box(0, 84, 128, 3, '#8a5637')
    box(0, 87, 128, 12, '#5a3524')
    for x in range(0, 128, 9):
        box(x, 90 + x % 5, 5, 1, '#6c4230')
    layer('Phone glow')
    oval(36, 58, 28, 30, '#262358')
    oval(36, 58, 22, 26, '#2f2c6c')
    layer('Phone')
    poly([40, 84, 50, 60, 54, 60, 58, 84], '#3a2330')
    box(18, 33, 37, 53, ink, 6)
    box(19, 34, 35, 51, '#c9bfe6', 5)
    box(19, 34, 33, 50, '#efe6ff', 5)
    box(22, 37, 29, 42, ink, 2)
    box(23, 38, 27, 40, '#141230', 1)
    box(32, 81, 8, 2, ink, 1)
    layer('Replay on the screen')
    box(24, 39, 25, 25, '#2a2656')
    for j in range(12):
        for i in range(12):
            if (i + j) % 2:
                box(25 + 2 * i, 40 + 2 * j, 2, 2, '#231f4a')
    count = min(144, f * 4)
    art(25, 40, 2, count)
    if count < 144:
        i, j = ART_ORDER[count]
        box(25 + 2 * i, 40 + 2 * j, 2, 2, cream)
    poly([25, 68, 25, 74, 29, 71], cream)
    box(32, 71, 15, 1, '#4a4690')
    box(32, 71, round(15 * count / 144), 1, warm)
    box(31 + round(15 * count / 144), 70, 2, 3, cream)
    layer('Mug and pen')
    box(66, 76, 11, 10, cream, 2); box(66, 76, 11, 2, '#7a4a30'); box(76, 78, 4, 5, cream, 1); dot(77, 80, '#5a3524')
    box(74, 78, 2, 7, '#d9c49a')
    for k in range(3):
        y = 72 - (f // 2 + k * 5) % 14
        dot(69 + k * 3 + round(sin(y / 2 + k)), y, '#6f6aa8')
    line([90, 91, 110, 88], '#ffd166', 2); line([108, 88, 112, 88], ink, 2); dot(89, 91, cream)
    words(cream, warm, '#4a3a8a', '#141228')


# ---- 3. The vault phone -----------------------------------------------------------------------

def vault():
    ink = '#0a2026'; cream = '#fff6dc'; gold = '#ffc94a'
    layer('Teal wall', '#12626b')
    for y in range(24, 92, 10):
        for x in range(y % 20 // 2, 128, 10):
            star(x, y, 1, '#177781')
    layer('Floor')
    box(0, 92, 128, 7, '#0c3f47')
    oval(64, 95, 38, 3, '#082c33')
    layer('Signpost')
    box(113, 62, 2, 31, ink)
    box(99, 56, 28, 12, ink, 2)
    box(100, 57, 26, 10, cream, 1)
    label('Club', 59, '#12626b', 'tiny5', 110)
    poly([120, 59, 124, 62, 120, 65], '#ff5c7a')
    layer('Posted artwork')
    u = f % 24 / 24
    x = 82 + round(62 * u); y = 34 - round(7 * sin(pi * u))
    flap = 3 if f % 4 < 2 else -1
    for s in (-1, 1):
        poly([x + 6, y + 2, x + 6 + s * 12, y - 2 - flap, x + 6 + s * 9, y + 5], cream)
    art(x, y, frame=cream)
    layer('Vault phone')
    box(40, 92, 8, 4, ink); box(81, 92, 8, 4, ink)
    box(33, 27, 63, 67, ink, 8)
    box(34, 28, 61, 65, '#9fb1ae', 7)
    box(34, 28, 57, 63, '#d5e0da', 7)
    box(37, 31, 8, 1, cream); box(36, 32, 1, 8, cream)
    box(57, 31, 14, 2, ink, 1); dot(75, 32, ink)
    box(92, 36, 3, 16, ink)
    layer('Vault door')
    oval(64, 61, 25, 25, ink)
    oval(64, 61, 24, 24, '#7f9592')
    oval(63, 60, 23, 23, '#f2f5ea')
    for k in range(8):
        b = k * tau / 8 + pi / 8
        box(63 + round(20 * cos(b)), 60 + round(20 * sin(b)), 2, 2, '#7f9592')
    oval(64, 61, 15, 15, ink)
    oval(64, 61, 13, 13, '#123c46')
    layer('Replay reel')
    reel(64, 61, 11, -t * 2, ink, '#9fe8d8', cream)
    line([55, 53, 58, 50], '#5fa8a0'); dot(56, 55, '#5fa8a0')
    layer('Lock dial')
    oval(84, 84, 6, 6, ink)
    oval(84, 84, 5, 5, gold)
    a = .9 * sin(t * 2) - pi / 2
    line([84, 84, 84 + round(4 * cos(a)), 84 + round(4 * sin(a))], ink)
    box(40, 82, 14, 5, ink, 1)
    box(41, 83, 4, 3, '#ff5c7a' if f % 12 < 6 else '#7a2f45'); box(46, 83, 7, 3, '#123c46')
    words(cream, gold, '#0c3f47', '#082c33')


scenes = [flies, desk, vault]
names = ['01-the-post-flies-the-reel-stays', '02-cozy-desk-at-night', '03-the-vault-phone']


def draw(scene, i):
    global stack, f, t
    stack = []; f = i; t = tau * f / N
    scene()
    im = Image.new('RGBA', (128, 128))
    for _, pic in stack:
        im.alpha_composite(pic)
    return im


def preview():
    picks = [36, 20, 8]
    sheet = Image.new('RGB', (1536, 512))
    for j, scene in enumerate(scenes):
        sheet.paste(draw(scene, picks[j]).resize((512, 512), 0), (512 * j, 0))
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
    src = []; p = new(128, 128)
    for i in range(N):
        src.append(draw(scenes[j], i))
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
        if i == N - 1:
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
    frames = []
    for i in range(N):
        buf = ct.create_string_buffer(65536)
        assert render(p, i, buf, len(buf)) == len(buf)
        assert buf.raw == src[i].tobytes(), (name, i)
        frames.append(Image.frombytes('RGBA', (128, 128), buf.raw).convert('RGB').resize((1024, 1024), 0))
    free(p)
    web = HERE / (name + '.webp')
    frames[0].save(web, save_all=True, append_images=frames[1:], loop=0, duration=MS, lossless=True, method=2)
    check = Image.open(web)
    assert check.info['loop'] == 0
    pos = 0
    for i in range(check.n_frames):
        check.seek(i); pixels = check.convert('RGB').tobytes()
        assert check.info['duration'] % MS == 0
        for _ in range(check.info['duration'] // MS):
            assert pixels == frames[pos].tobytes()
            pos += 1
    assert pos == N
    print('verified', name, len(stack), 'layers,', pos, 'frames,', path.stat().st_size, 'bytes', flush=True)


if __name__ == '__main__':
    if len(sys.argv) == 1:
        preview()
    for arg in sys.argv[1:]:
        build(int(arg))
