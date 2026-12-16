"""Request 16: the ten pictured Effects, each on a drawing made for it.

    python mockups.py [contact.png]     # writes pictures/*.gif and *.png
"""
from kit import *

TAU = math.tau


# ---- 1. Body light ----------------------------------------------------------------------------

def mushroom():
    a = new()
    ell(a, 32, 47, 9, 12, "#E9D3B0")
    rect(a, 24, 40, 17, 10, "#E9D3B0")
    ell(a, 32, 30, 25, 21, "#D8433F", "top")
    ell(a, 32, 30, 25, 6, "#D8433F", "bottom")
    ell(a, 32, 34, 15, 3, "#B98F6E")
    for x, y, r in ((22, 21, 5), (40, 17, 6), (50, 27, 3), (31, 28, 3), (13, 28, 2)):
        ell(a, x, y, r, r * 0.85, "#F7E9D2")
    for x in (27, 36):
        rect(a, x, 43, 2, 4, "#3A2430")
    rect(a, 30, 49, 5, 1, "#3A2430")
    ell(a, 11, 55, 5, 4, "#5DA35A"); ell(a, 52, 55, 7, 5, "#5DA35A")
    return a


def dome(m, radius):
    """A rounded height over a mask: it rises from the edge and levels off at `radius`."""
    d = depth(m)
    r = min(radius, max(d.max(), 1))
    h = r * np.sqrt(1 - (1 - np.minimum(d / r, 1)) ** 2)
    for _ in range(3):
        p = np.pad(h, 1)
        h = np.where(m, sum(p[1 + i:p.shape[0] - 1 + i, 1 + j:p.shape[1] - 1 + j]
                            for i in (-1, 0, 1) for j in (-1, 0, 1)) / 9, 0)
    return h


def body_light(a, ang, radius=20, bump=0.45):
    """Every big patch of color is a body; a small patch on it (a spot) is a low bump; tiny
    details (eyes) are left alone. The light then steps each pixel along its own color's ramp."""
    key = a[..., 0].astype(int) << 16 | a[..., 1].astype(int) << 8 | a[..., 2]
    solid = a[..., 3] > 0
    size, patch, n0 = np.zeros(key.shape, int), np.zeros(key.shape, int), 0
    for c in np.unique(key[solid]):
        lab, n = islands((key == c) & solid, diag=False)
        for i in range(1, n + 1):
            patch[lab == i] = n0 + i
            size[lab == i] = (lab == i).sum()
        n0 += n
    hgt = np.zeros(key.shape)
    big = {i for i in np.unique(patch[solid]) if size[patch == i][0] >= 150 or not touches(patch, i)}
    body = patch.copy()
    for i in np.unique(patch[solid]):
        if i not in big:
            body[patch == i] = host(patch, i, big)
    for i in big:
        hgt += dome(body == i, radius)
    for i in np.unique(patch[solid]):
        if i not in big and size[patch == i][0] >= 14:
            hgt += bump * dome(patch == i, 6)
    gy, gx = np.gradient(hgt)
    edge = np.abs(gx) + np.abs(gy) > 6
    lit = (-gx * math.cos(ang) - gy * math.sin(ang) + 0.9) / np.sqrt(gx ** 2 + gy ** 2 + 1) - 0.66
    out = a.copy()
    for y, x in zip(*np.nonzero(solid)):
        if size[y, x] >= 14 and not edge[y, x]:
            out[y, x, :3] = step(a[y, x, :3], int(round(np.clip(lit[y, x] * 2.5, -2, 2))))
    return out


def ring_of(patch, i):
    m = patch == i
    g = np.zeros_like(m)
    for ax, d in ((0, 1), (0, -1), (1, 1), (1, -1)):
        g |= np.roll(m, d, ax)
    return patch[g & ~m]


def touches(patch, i):
    return (ring_of(patch, i) > 0).any()


def host(patch, i, big):
    r = [p for p in ring_of(patch, i) if p in big]
    return max(set(r), key=r.count) if r else i


def p_body_light():
    a = mushroom()
    return sheet("01-body-light", [a, [body_light(a, -TAU / 4 + TAU * i / 16) for i in range(16)]], ms=110)


# ---- 2. Each on its own -----------------------------------------------------------------------

FISH = ["....bb.....", "..bbbbb..t.", ".bwbbbbbtt.", "bbkbbobbbt.", ".bbbbbbbtt.", "..bbbbb..t.", "....b......"]


def school():
    a = new(80, 64)
    cols = [("#F2A03D", "#FFD27A"), ("#E85D75", "#FFB0B8"), ("#57C7C4", "#B9F1E4"), ("#F2E05C", "#FFF7BF")]
    spots = [(5, 8), (28, 4), (54, 10), (16, 22), (42, 21), (64, 27), (3, 37), (29, 36), (52, 41), (17, 51)]
    for i, (x, y) in enumerate(spots):
        b, o = cols[(i * 3 + i // 4) % 4]
        art(a, x, y, FISH, dict(b=b, t=step(b, -1), w="#FFFFFF", k="#1A1C2C", o=o))
    for x, y in ((22, 16), (49, 34), (70, 8), (40, 54), (72, 50), (11, 31), (62, 58)):
        art(a, x, y, [".w.", "w.w", ".w."], dict(w="#BFE8F2"))
    return a


def sea(w=80, h=64):
    a = new(w, h)
    for y in range(h):
        for x in range(w):
            t = y / h * 4 + (BAYER[y % 4, x % 4] - 0.5)
            a[y, x] = (*rgb(["#2F7FA8", "#286D98", "#225C88", "#1D4C76", "#193E64"][max(0, min(4, int(t)))]), 255)
    return a


def each_own(a, t):
    lab, n = islands(a[..., 3] > 0)
    out = np.zeros_like(a)
    for i in range(1, n + 1):
        ys, xs = np.nonzero(lab == i)
        ph, small = noise(i, 3), len(ys) < 8
        dy = round((3.4 if small else 2.4) * math.sin(TAU * (t + ph)))
        dx = round((0.8 if small else 1.6) * math.sin(TAU * (t + noise(i, 9))))
        for y, x in zip(ys, xs):
            if 0 <= y + dy < a.shape[0] and 0 <= x + dx < a.shape[1]:
                out[y + dy, x + dx] = a[y, x]
    return out


def p_each_own():
    a, s = school(), sea()
    return sheet("02-each-on-its-own", [over(s, a), [over(s, each_own(a, i / 16)) for i in range(16)]], ms=100)


# ---- 3. Painted water -------------------------------------------------------------------------

def shore():
    a = new(80, 72)
    sky = ["#2B2350", "#463063", "#7A4173", "#BF5B73", "#EC8C69", "#F9C67D"]
    for y in range(72):
        for x in range(80):
            t = y / 42 * 6 + (BAYER[y % 4, x % 4] - 0.5) * 0.9
            a[y, x] = (*rgb(sky[max(0, min(5, int(t)))]), 255)
    ell(a, 57, 27, 8, 8, "#FFF0B8")
    for x in range(80):
        h = 5 + 4 * math.sin(x / 9) + 2 * math.sin(x / 3.7 + 1)
        rect(a, x, int(40 - h), 1, 40, "#5B3A68")
    rect(a, 0, 40, 80, 5, "#2E2140")
    rect(a, 14, 14, 9, 27, "#F4EDE4"); rect(a, 21, 14, 2, 27, "#C9BBC8")
    for y in (18, 26, 34):
        rect(a, 14, y, 9, 4, "#D8433F"); rect(a, 21, y, 2, 4, "#A52F45")
    rect(a, 13, 12, 11, 2, "#3A2A4C"); rect(a, 15, 7, 7, 5, "#FFE27A"); rect(a, 18, 7, 1, 5, "#3A2A4C")
    art(a, 14, 3, ["....r....", "..rrrrr..", ".rrrrrrr.", "rrrrrrrrr"], dict(r="#A52F45"))
    rect(a, 27, 31, 14, 10, "#8A5A6B"); art(a, 25, 25, ["......rrrrrr......", "....rrrrrrrrrr....", "..rrrrrrrrrrrrrr..", ".rrrrrrrrrrrrrrrr.", "rrrrrrrrrrrrrrrrrr", "rrrrrrrrrrrrrrrrrr"], dict(r="#40284F"))
    rect(a, 30, 34, 3, 3, "#FFE27A"); rect(a, 36, 34, 3, 3, "#FFE27A")
    return a


def water_layer():
    a = new(80, 72)
    for x in range(80):
        top = 43 + (1 if math.sin(x / 6) > 0.5 else 0)
        rect(a, x, top, 1, 72 - top, "#3E5C9A")
    return a


def painted_water(scene, water, t):
    out = scene.copy()
    h, w = water.shape[:2]
    for x in range(w):
        ys = np.nonzero(water[:, x, 3])[0]
        for y in ys:
            line = ys[0]
            d = y - line
            dx = round((0.6 + d * 0.09) * math.sin(TAU * (d / 7 - t)))
            sy, sx = line - 1 - int(d * 1.35), min(w - 1, max(0, x + dx))
            c = mix(scene[max(sy, 0), sx, :3], water[y, x, :3], 0.42)
            glint = math.sin(TAU * (d / 5.0 - t)) > 0.80 and noise((x + 2 * d) // 7, d, 1) > 0.72
            out[y, x, :3] = step(c, 2) if glint else (step(c, 1) if d == 0 else c)
    return out


def p_water():
    s, w = shore(), water_layer()
    return sheet("03-painted-water", [over(s, w), [painted_water(s, w, i / 12) for i in range(12)]], ms=110)


# ---- 4. Lamp ----------------------------------------------------------------------------------

def alley():
    a = new(80, 64, "#8FA3B8")
    rect(a, 0, 0, 80, 48, "#B9785A")
    for y in range(0, 48, 4):
        for x in range(80):
            if y:
                put(a, x, y, "#95593F")
            if (x + (4 if (y // 4) % 2 else 0)) % 8 == 0:
                for j in range(1, 4):
                    put(a, x, y + j, "#95593F")
    for x in (6, 58):
        rect(a, x, 9, 14, 16, "#6B4632"); rect(a, x + 2, 11, 10, 12, "#7FB7D1")
        rect(a, x + 6, 11, 1, 12, "#6B4632"); rect(a, x + 2, 16, 10, 1, "#6B4632")
        rect(a, x - 1, 25, 16, 2, "#D9C9A8")
        for i, c in enumerate(("#E85D75", "#F2E05C", "#E85D75", "#F2A03D")):
            rect(a, x + 1 + i * 3, 23, 2, 2, c)
    rect(a, 0, 48, 80, 16, "#9AA0A6")
    for y in (48, 53, 59):
        rect(a, 0, y, 80, 1, "#7C828A")
    for x in range(0, 80, 10):
        for y0, h in ((49, 4), (54, 5), (60, 4)):
            rect(a, x + (5 if y0 == 54 else 0), y0, 1, h, "#7C828A")
    rect(a, 39, 20, 2, 36, "#34384A"); rect(a, 36, 55, 8, 2, "#34384A"); rect(a, 35, 11, 10, 1, "#34384A")
    rect(a, 37, 9, 6, 2, "#34384A"); rect(a, 36, 12, 8, 8, "#FFE9A0"); rect(a, 36, 20, 8, 1, "#34384A")
    art(a, 52, 46, ["k...k.....", "kkkkk.....", "kykyk....k", "kkkkk....k", ".kkkkkkkk.", ".kkkkkkk..", ".k.k.k.k.."], dict(k="#3C3F58", y="#C8F060"))
    return a


def lamp(a, cx, cy, t):
    out = a.copy()
    r = 13.5 + 1.2 * math.sin(TAU * t) + 0.7 * math.sin(TAU * 3 * t)
    for y in range(a.shape[0]):
        for x in range(a.shape[1]):
            d = math.hypot(x - cx, (y - cy) * 0.92) / r + (BAYER[y % 4, x % 4] - 0.5) * 0.28
            k = 1 if d < 1 else 0 if d < 1.7 else -1 if d < 2.35 else -2 if d < 3.0 else -3
            c = step(a[y, x, :3], k)
            out[y, x, :3] = mix(c, "#FFC860", 0.14) if k >= 0 else mix(c, "#1B1E4A", 0.10 * -k)
    for y in range(12, 20):
        out[y, 36:44, :3] = rgb("#FFF6CF")
    return out


def p_lamp():
    a = alley()
    return sheet("04-lamp", [a, [lamp(a, 39.5, 16, i / 12) for i in range(12)]], ms=100)


# ---- 5. Chasing lights ------------------------------------------------------------------------

def sign():
    a = new(80, 56)
    rect(a, 8, 12, 46, 26, "#7A1F4B")
    for i in range(20):
        rect(a, 54 + i, 5 + i, 1, 40 - 2 * i, "#7A1F4B")
    big = {"O": ["01110", "11011", "11011", "11011", "11011", "11011", "01110"],
           "P": ["11110", "11011", "11011", "11110", "11000", "11000", "11000"],
           "E": ["11111", "11000", "11000", "11110", "11000", "11000", "11111"],
           "N": ["10001", "11001", "11101", "11111", "10111", "10011", "10001"]}
    for i, ch in enumerate("OPEN"):
        for j, row in enumerate(big[ch]):
            for k, b in enumerate(row):
                if b == "1":
                    rect(a, 13 + i * 12 + k * 2, 18 + j * 2, 2, 2, "#FFD9E6")
    return a


def walk(mask):
    """The ring just outside a shape, in walking order (Moore tracing of the grown shape)."""
    m = np.pad(mask, 3)
    g = m.copy()
    for i, j in ((0, 1), (0, -1), (1, 0), (-1, 0)):
        g |= np.roll(np.roll(m, i, 0), j, 1)
    ys, xs = np.nonzero(g)
    start = (ys[0], xs[0])
    ring = [(0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1)]
    path, cur, d = [start], start, 0
    while True:
        for k in range(8):
            q = (d + 6 + k) % 8
            v = (cur[0] + ring[q][0], cur[1] + ring[q][1])
            if g[v]:
                cur, d = v, q
                break
        if cur == start:
            return [(y - 3, x - 3) for y, x in path]
        path.append(cur)


def chasing(a, t, gap=4):
    path = walk(a[..., 3] > 0)
    n = round(len(path) / gap)
    n -= n % 3
    out = a.copy()
    for y, x in path:
        put(out, x, y, "#3A1230")
    for i in range(n):
        y, x = path[int(i * len(path) / n)]
        on = (i - int(t * 3)) % 3
        put(out, x, y, ["#FFFBD6", "#F2A03D", "#8A3B3B"][on])
        if on == 0:
            for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                u, v = x + dx, y + dy
                if 0 <= u < a.shape[1] and 0 <= v < a.shape[0]:
                    put(out, u, v, "#FFD45C")
    return out


def p_chasing():
    a = sign()
    return sheet("05-chasing-lights", [a, [chasing(a, i / 3) for i in range(3)]], ms=170)


# ---- 6. Crumble -------------------------------------------------------------------------------

def skull():
    a = new(64, 64)
    ell(a, 32, 25, 20, 18, "#EFE6D0")
    rect(a, 21, 36, 23, 13, "#EFE6D0")
    ell(a, 38, 27, 15, 16, "#EFE6D0")
    for y in range(64):
        for x in range(64):
            if a[y, x, 3] and (x - 27) ** 2 / 24 ** 2 + (y - 21) ** 2 / 24 ** 2 > 1:
                a[y, x, :3] = rgb("#CDB99A")
    ell(a, 24, 28, 5, 6, "#2B2137"); ell(a, 41, 28, 5, 6, "#2B2137")
    rect(a, 23, 26, 2, 2, "#E85D75"); rect(a, 40, 26, 2, 2, "#E85D75")
    art(a, 30, 35, ["..k..", ".kkk.", ".k.k."], dict(k="#2B2137"))
    for x in (25, 29, 33, 37, 41):
        rect(a, x - 1, 43, 1, 6, "#2B2137")
    return a


def crumble(a, frames=30, sub=3):
    """A falling-sand run: pixels let go from the top right, fall, and heap up."""
    h, w = a.shape[:2]
    loose = np.zeros((h, w), bool)
    cur, out = a.copy(), [a.copy()]
    for f in range(1, frames):
        front = f / (frames * 0.62)
        for y in range(h):
            for x in range(w):
                if cur[y, x, 3] and not loose[y, x]:
                    when = (y / h * 0.75 + (1 - x / w) * 0.45) * 0.95 + noise(x, y, 5) * 0.16
                    loose[y, x] = when < front
        for s in range(sub):
            for y in range(h - 2, -1, -1):
                for x in (range(w) if (f + s) % 2 else range(w - 1, -1, -1)):
                    if not (cur[y, x, 3] and loose[y, x]):
                        continue
                    side = 1 if noise(x, y, f * 8 + s) > 0.5 else -1
                    for dx in (0, side, -side):
                        u = x + dx
                        if 0 <= u < w and not cur[y + 1, u, 3]:
                            cur[y + 1, u], cur[y, x] = cur[y, x], 0
                            loose[y + 1, u], loose[y, x] = True, False
                            break
        out.append(cur.copy())
    return out


def p_crumble():
    a = skull()
    run = crumble(a, 40)
    return sheet("06-crumble", [a, [a] * 5 + run + [run[-1]] * 8 + run[::-2]], ms=70)


# ---- 7. Console rules -------------------------------------------------------------------------

def parrot():
    a = new(64, 64)
    for y in range(64):
        for x in range(64):
            t = y / 64
            a[y, x] = (*mix(mix("#3FA7D6", "#F7D08A", min(1, t * 1.3)), "#F79D84", max(0, t * 2 - 1)), 255)
    ell(a, 50, 13, 7, 7, "#FFF3B0")
    for k in range(5):
        for i in range(24):
            ang = -2.6 + k * 0.55
            x, y = 6 + i * math.cos(ang) * 1.1, 14 + i * math.sin(ang) * 0.5 + i * i * 0.035
            rect(a, int(x), int(y), 2, 3, "#2E8B57" if k % 2 else "#3FAE6A")
    rect(a, 4, 16, 3, 48, "#7B5136")
    rect(a, 0, 53, 64, 4, "#6B4632"); rect(a, 0, 53, 64, 1, "#9A6B4A")
    for i in range(14):
        rect(a, 33 + i // 2, 50 + i, 5 - i // 5, 1, "#D8433F" if i < 8 else "#3467C9")
    ell(a, 34, 36, 10, 17, "#D8433F"); ell(a, 34, 18, 9, 9, "#E5524A")
    ell(a, 40, 38, 6, 14, "#F2C53D"); ell(a, 41, 43, 5, 11, "#3467C9")
    ell(a, 29, 18, 5, 5, "#FBEFE0"); rect(a, 28, 16, 2, 3, "#1A1C2C")
    art(a, 20, 16, ["..kkkk", ".kkkkk", "kkkkkk", "kkkkk.", "kk....", "k....."], dict(k="#33303F"))
    rect(a, 30, 52, 2, 3, "#C9A27A"); rect(a, 35, 52, 2, 3, "#C9A27A")
    return a


def zx():
    lo = [(0, 0, 0), (0, 0, 205), (205, 0, 0), (205, 0, 205), (0, 205, 0), (0, 205, 205), (205, 205, 0), (205, 205, 205)]
    return [lo, [tuple(255 if v else 0 for v in c) for c in lo]]


C64 = ["#000000", "#FFFFFF", "#813338", "#75CEC8", "#8E3C97", "#56AC4D", "#2E2C9B", "#EDF171",
       "#8E5029", "#553800", "#C46C71", "#4A4A4A", "#7B7B7B", "#A9FF9F", "#706DEB", "#B2B2B2"]


def cells(a, cw, ch, sets, wide=1):
    """Every cw x ch cell may use only one of `sets` of colors; ordered dither inside it."""
    out = a.copy()
    src = a[..., :3].astype(float)
    if wide == 2:
        src = (src[:, ::2] + src[:, 1::2]) / 2
        src = src.repeat(2, 1)
    h, w = a.shape[:2]
    thr = np.array([[BAYER[y % 4, (x // wide) % 4] - 0.5 for x in range(w)] for y in range(h)])
    src = np.clip(src + thr[..., None] * 70, 0, 255)
    for y in range(0, h, ch):
        for x in range(0, w, cw):
            c = src[y:y + ch, x:x + cw].reshape(-1, 3)
            best = None
            for s in sets(c):
                s = np.array(s, float)
                d = ((c[:, None] - s[None]) ** 2).sum(2)
                e = d.min(1).sum()
                if best is None or e < best[0]:
                    best = (e, s[d.argmin(1)])
            out[y:y + ch, x:x + cw, :3] = best[1].reshape(min(ch, h - y), min(cw, w - x), 3)
    return out


def p_console():
    a = parrot()

    def two(_):
        for group in zx():
            for i in range(8):
                for j in range(i + 1, 8):
                    yield group[i], group[j]

    pal = np.array([rgb(c) for c in C64], float)

    def four(c):
        use = np.bincount(((c[:, None] - pal[None]) ** 2).sum(2).argmin(1), minlength=16)
        yield [tuple(pal[i]) for i in use.argsort()[::-1][:4]]

    return sheet("07-console-rules", [a, cells(a, 8, 8, two), cells(a, 8, 8, four, 2)])


# ---- 8. Overgrowth ----------------------------------------------------------------------------

def ruin():
    a = new(72, 64)
    for x, y, w, h in ((6, 18, 18, 40), (46, 10, 20, 48), (24, 26, 22, 8), (4, 14, 5, 5), (12, 14, 5, 5), (20, 15, 5, 4),
                       (44, 5, 6, 6), (53, 6, 6, 5), (62, 8, 5, 4)):
        rect(a, x, y, w, h, "#8B8FA3")
    for y in range(64):
        for x in range(72):
            if not a[y, x, 3]:
                continue
            row = y // 5
            if y % 5 == 0 or (x + (4 if row % 2 else 0)) % 8 == 0:
                a[y, x, :3] = rgb("#666A80")
            elif noise((x + (4 if row % 2 else 0)) // 8, row, 2) > 0.7:
                a[y, x, :3] = rgb("#9DA2B5")
    for x, y in ((12, 30), (54, 22), (54, 38)):
        rect(a, x, y, 5, 8, "#2B2740"); rect(a, x + 1, y - 1, 3, 1, "#2B2740")
    return a


def edges(a):
    m = a[..., 3] > 0
    up = m & ~np.vstack([np.zeros((1, m.shape[1]), bool), m[:-1]])
    down = m & ~np.vstack([m[1:], np.ones((1, m.shape[1]), bool)])
    down[np.nonzero(m)[0].max()] = False  # the foot stands on the ground
    return m, up, down


def snow(a):
    m, up, down = edges(a)
    out = a.copy()
    for y, x in zip(*np.nonzero(up)):
        l = sum(1 for i in range(1, 4) if x - i >= 0 and up[y, x - i])
        r = sum(1 for i in range(1, 4) if x + i < a.shape[1] and up[y, x + i])
        t = min(l, r, 2) + (1 if noise(x // 3, y, 1) > 0.45 else 0)
        for j in range(-t, 2 + (noise(x // 2, y, 4) > 0.6)):
            put(out, x, y + j, "#FFFFFF" if j < 0 else "#E3EEFA" if j < 1 else "#B4CBE8")
    for y, x in zip(*np.nonzero(down)):
        n = int(noise(x, y, 7) * 9) - 3
        for j in range(1, n + 1):
            put(out, x, y + j, "#E3EEFA" if j < n else "#9CC3EA")
    return out


def moss(a):
    m, up, down = edges(a)
    out = a.copy()
    for y, x in zip(*np.nonzero(up)):
        n = 2 + int(noise(x // 2, y, 3) * 3) + int(noise(x, y, 8) ** 4 * 14)
        for j in range(n):
            if y + j < a.shape[0] and m[y + j, x]:
                c = "#A7D35A" if j == 0 else "#6FAE45" if j < n - 1 else "#3F7A3C"
                put(out, x, y + j, c)
        if noise(x, y, 11) > 0.72:
            put(out, x, y - 1, "#A7D35A")
        if noise(x, y, 12) > 0.93:
            put(out, x, y - 1, "#FF9EC0"); put(out, x, y - 2, "#FFD9E6")
    for y, x in zip(*np.nonzero(down)):
        if noise(x, y, 6) > 0.62:
            n = 4 + int(noise(x, y, 9) * 16)
            for j in range(1, n):
                u = x + round(0.8 * math.sin(j / 2.4 + x))
                put(out, u, y + j, "#4E8F41")
                if j % 3 == 1:
                    put(out, u + (1 if j % 2 else -1), y + j, "#8CC653")
    return out


def p_overgrowth():
    a = ruin()
    return sheet("08-overgrowth", [a, snow(a), moss(a)])


# ---- 9. Coin turn -----------------------------------------------------------------------------

def coin():
    a = new(56, 56)
    ell(a, 27.5, 27.5, 22, 22, "#E9A23B"); ell(a, 27.5, 27.5, 18.5, 18.5, "#F7C948")
    rows = ["..kk...kk..", ".kkkk.kkkk.", "kkkkkkkkkkk", "kkkkkkkkkkk", "kkkkkkkkkkk", ".kkkkkkkkk.",
            "..kkkkkkk..", "...kkkkk...", "....kkk....", ".....k....."]
    for j, r in enumerate(rows):
        for i, ch in enumerate(r):
            if ch == "k":
                rect(a, 17 + i * 2, 19 + j * 2, 2, 2, "#D8433F")
    for x, y in ((20, 21), (22, 21), (20, 23)):
        rect(a, x, y, 2, 2, "#FF9A8A")
    return a


def turn(a, ang, thick=7):
    h, w = a.shape[:2]
    out, c, s, mid = np.zeros_like(a), math.cos(ang), math.sin(ang), (w - 1) / 2
    c = c if abs(c) > 0.03 else math.copysign(0.03, c)
    order = np.arange(0, thick + 0.01, 0.5) - thick / 2
    order = order if c > 0 else order[::-1]
    for z in order:
        face = z == order[-1]
        for x in range(w):
            u = round((x - mid - z * s) / c + mid)
            if not 0 <= u < w:
                continue
            for y in range(h):
                if a[y, u, 3]:
                    k = 0 if face else -2
                    k -= 1 if face and abs(c) < 0.55 else 0
                    out[y, x, :3] = step(a[y, u, :3], k) if face else step("#E9A23B", -1 if y % 3 else -2)
                    out[y, x, 3] = 255
    return out


def p_turn():
    a = coin()
    return sheet("09-thick-turn", [a, [turn(a, TAU * (i + 0.0) / 20) for i in range(20)]], ms=80)


# ---- 10. Smear --------------------------------------------------------------------------------

def hop():
    """Ten drawn frames of a slime that leaps across and back: big gaps between frames."""
    spots = [(13, 47, 2), (13, 48, 4), (27, 24, -3), (46, 14, -1), (62, 32, -2), (66, 47, 4), (66, 47, 1), (66, 48, 4),
             (50, 22, -3), (32, 15, -1), (18, 32, -2), (13, 47, 4)]
    out = []
    for x, y, q in spots:
        a = new(80, 64)
        rx, ry = 10 + q * 0.8, 9 - q * 0.9
        cy = y + (9 - ry) if q > 0 else y
        ell(a, x, cy, rx, ry, "#4FBF7A"); ell(a, x - 2, cy - ry * 0.35, rx * 0.55, ry * 0.4, "#8FE39A")
        for dx in (-3, 4):
            rect(a, int(x + dx), int(cy - 1), 2, 3, "#1F2A3C")
        out.append((a, (x, cy)))
    return out


def smear(prev, cur, p0, p1, seed):
    """Fill the way from the last frame's shape to this one, in streaks that thin out behind."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    dist = math.hypot(dx, dy)
    out = np.zeros_like(cur)
    if dist < 6:
        return cur
    n = int(dist * 1.5)
    nx, ny = -dy / dist, dx / dist
    for i in range(n):
        t = i / n
        sx, sy = round(dx * (t - 1)), round(dy * (t - 1))
        for y, x in zip(*np.nonzero(cur[..., 3])):
            lane = round(((x - p1[0]) * nx + (y - p1[1]) * ny) / 2)
            if 1 - t > 0.30 + 0.62 * noise(lane, seed, 2):
                continue
            c = "#4FBF7A" if t > 0.72 else "#37977A" if t > 0.4 else "#2B6E74"
            put(out, x + sx, y + sy, c)
    return over(out, cur)


def ground():
    a = new(80, 64, "#262B44")
    for x, y in ((8, 9), (22, 5), (37, 12), (55, 6), (70, 13), (63, 22), (5, 25)):
        put(a, x, y, "#5A6988")
    rect(a, 0, 57, 80, 7, "#3A4466"); rect(a, 0, 57, 80, 1, "#5A6988")
    return a


def p_smear():
    f, g = hop(), ground()
    before = [over(g, a) for a, _ in f]
    after = [over(g, smear(f[i - 1][0], f[i][0], f[i - 1][1], f[i][1], i)) for i in range(len(f))]
    return sheet("10-smear", [before, after], ms=120)


if __name__ == "__main__":
    made = [p() for p in (p_body_light, p_each_own, p_water, p_lamp, p_chasing, p_crumble, p_console, p_overgrowth, p_turn, p_smear)]
    if len(sys.argv) > 1:
        contact(made[:5], sys.argv[1] + "-a.png")
        contact(made[5:], sys.argv[1] + "-b.png")
