"""Request 16: pictures for ideas 11 to 25, each on a drawing made for it.

    python mockups2.py [contact prefix]
"""
from kit import *
from mockups import TAU, dome, parrot


# ---- 11. Grow in ------------------------------------------------------------------------------

def wall(w, h, a="#4A3F63", b="#41375A"):
    g = new(w, h, a)
    for y in range(h):
        for x in range(w):
            if y % 6 == 0 or (x + (5 if (y // 6) % 2 else 0)) % 10 == 0:
                g[y, x, :3] = rgb(b)
    return g


def vine():
    a = new(72, 72)

    def stem(x, y, ang, n, bend, deep):
        for i in range(n):
            put(a, x, y, "#4E8F41"); put(a, x + 1, y, "#3F7A3C") if not deep else None
            if i % 6 == 3:
                s = 1 if (i // 6) % 2 else -1
                for dx, dy in ((1, 0), (2, 0), (3, 0), (1, -1), (2, -1), (3, -1), (2, -2), (2, 1)):
                    put(a, x + s * dx, y + dy, "#8CC653" if dy < 0 else "#6FAE45")
            if not deep and i in (14, 28, 42, 54):
                s = 1 if i in (14, 42) else -1
                stem(x, y, ang + s * 1.0, 24 - i // 6, -s * 0.05, 1)
            ang += bend * math.cos(i / 7)
            x += math.cos(ang); y += math.sin(ang)
        if deep:
            for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1), (2, 0), (-2, 0), (0, 2), (0, -2)):
                put(a, x + dx, y + dy, "#FFE27A" if (dx, dy) == (0, 0) else "#FF8FB1")
    stem(35, 71, -TAU / 4, 66, 0.11, 0)
    return a


def grow_order(a, sy, sx):
    d = np.full(a.shape[:2], -1)
    d[sy, sx], ring = 0, [(sy, sx)]
    while ring:
        nxt = []
        for y, x in ring:
            for i in (-1, 0, 1):
                for j in (-1, 0, 1):
                    v, u = y + i, x + j
                    if 0 <= v < a.shape[0] and 0 <= u < a.shape[1] and a[v, u, 3] and d[v, u] < 0:
                        d[v, u] = d[y, x] + 1
                        nxt.append((v, u))
        ring = nxt
    return d


def p_grow():
    a, w = vine(), wall(72, 72)
    ys, xs = np.nonzero(a[..., 3])
    i = ys.argmax()
    d = grow_order(a, ys[i], xs[i])
    top, out = d.max(), []
    for f in range(30):
        k = a.copy()
        lim = top * f / 29
        k[(d > lim) | (d < 0)] = 0
        tip = (d >= 0) & (d <= lim) & (d > lim - 2.5) & (f < 29)
        k[tip] = (*rgb("#F4FFC2"), 255)
        out.append(over(w, k))
    return sheet("11-grow-in", [over(w, a), out + [out[-1]] * 12], ms=80)


# ---- 12. Crowd --------------------------------------------------------------------------------

def meadow(w=96, h=72):
    a = new(w, h)
    for y in range(h):
        for x in range(w):
            t = y / 26 * 3 + (BAYER[y % 4, x % 4] - 0.5) * 0.8
            a[y, x] = (*rgb(["#7FB7D1", "#A6D3DC", "#D3ECE0"][max(0, min(2, int(t)))]), 255)
            if y > 24 + 4 * math.sin(x / 17):
                a[y, x, :3] = rgb("#86B85A" if noise(x // 2, y, 3) > 0.12 else "#75A84E")
    return a


def pine():
    a = new(17, 26)
    rect(a, 7, 21, 3, 5, "#6B4632")
    for top, size in ((0, 4), (5, 6), (11, 8)):
        for j in range(size + 2):
            r = j * size // (size + 1)
            for i in range(-r, r + 1):
                put(a, 8 + i, top + j, "#5FA463" if i < -r // 3 else "#3F7F55" if i < r * 0.5 else "#2E6150")
    return a


def stamp(out, s, x, y, k=0, flip=False):
    s = s[:, ::-1] if flip else s
    for j, i in zip(*np.nonzero(s[..., 3])):
        put(out, x + i, y + j, step(s[j, i, :3], k))


def p_crowd():
    g, t = meadow(), pine()
    one, many = g.copy(), g.copy()
    stamp(one, t, 40, 34)
    spots = []
    for r in range(5):
        for c in range(7):
            spots.append((4 + r * 11 + int(noise(c, r, 2) * 6), -9 + c * 16 + (8 if r % 2 else 0) + int(noise(c, r, 1) * 7), c, r))
    for y, x, c, r in sorted(spots):
        stamp(many, t, x, y, 1 if r == 0 else (-1 if noise(c, r, 7) > 0.65 else 0), noise(c, r, 5) > 0.5)
    return sheet("12-crowd", [one, many])


# ---- 13. Craft --------------------------------------------------------------------------------

def duck():
    a = new(84, 84)
    ell(a, 42, 56, 33, 19, "#F7C948"); ell(a, 30, 27, 18, 18, "#F7C948")
    for i in range(12):
        rect(a, 66 + i // 2, 46 - i, 12 - i // 2, 2, "#F7C948")
    ell(a, 50, 54, 15, 8, "#E9A23B")
    rect(a, 4, 28, 14, 7, "#E8663D"); rect(a, 24, 20, 6, 7, "#1E202E")
    rect(a, 0, 72, 84, 12, "#3F8FBF"); rect(a, 12, 72, 24, 6, "#8FD0E8"); rect(a, 54, 78, 18, 6, "#8FD0E8")
    return a


def craft(a, n, kind):
    h, w = a.shape[:2]
    out = new(w, h, {"bead": "#E6E8EE", "stitch": "#EFE7D6", "brick": "#2A2D3D"}[kind])
    for y in range(0, h, n):
        for x in range(0, w, n):
            c = a[y:y + n, x:x + n].reshape(-1, 4)
            on = c[c[:, 3] > 0]
            full = len(on) * 2 >= len(c)
            col = max(map(tuple, on[:, :3]), key=list(map(tuple, on[:, :3])).count) if full else None
            if kind == "bead":
                if not full:
                    rect(out, x + 2, y + 2, 2, 2, "#CDD1DB")
                    continue
                for j in range(n):
                    for i in range(n):
                        r = math.hypot(i - 2.5, j - 2.5)
                        if 1 < r < 3.3:
                            put(out, x + i, y + j, step(col, 1 if i + j < 4 else -1 if i + j > 7 else 0))
            elif kind == "stitch":
                if not full:
                    put(out, x, y, "#D3C8B0")
                    continue
                for i in range(n - 1):
                    for j in (0, 1):
                        put(out, x + min(i + j, 4), y + 4 - i, step(col, -1))
                for i in range(n - 1):
                    for j in (0, 1):
                        put(out, x + min(i + j, 4), y + i, step(col, 1 if j == 0 else 0))
            elif full:
                rect(out, x, y, n, n, col)
                rect(out, x, y, n, 1, step(col, 1)); rect(out, x, y + n - 1, n, 1, step(col, -2)); rect(out, x + n - 1, y, 1, n, step(col, -1))
                rect(out, x + 1, y + 1, 4, 3, step(col, 1)); rect(out, x + 2, y + 2, 3, 2, col); rect(out, x + 1, y + 4, 4, 1, step(col, -1))
    return out


def p_craft():
    a = duck()
    return sheet("13-craft", [a, craft(a, 6, "bead"), craft(a, 6, "stitch"), craft(a, 6, "brick")], scale=3)


# ---- 14. Peek-through -------------------------------------------------------------------------

HERO = ["..rrrr..", ".rrrrrr.", ".hssssh.", ".sksksh.", ".ssssss.", "..ssss..", ".bbbbbb.", "bbbyybbb", "sbbbbbbs", ".bbbbbb.", ".nnnnnn.", ".nn..nn.", ".kk..kk."]
HK = dict(r="#D8433F", h="#6B4632", s="#F2C79B", k="#1E202E", b="#3467C9", y="#F7C948", n="#4A4F6B")


def p_peek():
    g = meadow(88, 64)
    rect(g, 0, 52, 88, 6, "#D9C08C")
    house = new(88, 64)
    rect(house, 22, 24, 44, 33, "#C98B62")
    for y in range(24, 57):
        for x in range(22, 66):
            if y % 4 == 0 or (x + (4 if (y // 4) % 2 else 0)) % 8 == 0:
                house[y, x, :3] = rgb("#B27450")
    for j in range(15):
        rect(house, 17 + j, 24 - j, 54 - 2 * j, 1, "#8A3B4B" if j % 3 else "#74303F")
    rect(house, 29, 32, 8, 8, "#5B3A2E"); rect(house, 30, 33, 6, 6, "#9FD4E6")
    rect(house, 51, 32, 8, 8, "#5B3A2E"); rect(house, 52, 33, 6, 6, "#9FD4E6")
    before, after = [], []
    for f in range(24):
        x = -8 + f * 4
        hero = new(88, 64)
        art(hero, x, 43 - (f % 2), HERO, HK)
        hole = house.copy()
        cx, cy = x + 3.5, 49
        for yy in range(64):
            for xx in range(88):
                r = math.hypot(xx - cx, (yy - cy) * 0.9) / 11
                if r < 0.72 + BAYER[yy % 4, xx % 4] * 0.42:
                    hole[yy, xx] = 0
        hidden = over(g, hero, house)
        before.append(hidden)
        after.append(over(g, hero, hole) if (hero[..., 3] & house[..., 3]).any() else hidden)
    return sheet("14-peek-through", [before, after], ms=130)


# ---- 15. Train --------------------------------------------------------------------------------

def p_train():
    g = new(80, 64, "#23413F")
    for y in range(64):
        for x in range(80):
            if (x // 8 + y // 8) % 2:
                g[y, x, :3] = rgb("#274A46")
    n = 32

    def at(f):
        t = TAU * f / n
        return 39 + 27 * math.sin(t), 31 + 19 * math.sin(2 * t)

    def head(a, f):
        x, y = at(f)
        ell(a, x, y, 6, 6, "#8CC653")
        u, v = at(f + 1)
        d = math.hypot(u - x, v - y)
        dx, dy = (u - x) / d, (v - y) / d
        for s in (-1, 1):
            ex, ey = x + dx * 2.5 - dy * 3 * s, y + dy * 2.5 + dx * 3 * s
            rect(a, round(ex) - 1, round(ey) - 1, 3, 3, "#FFFFFF"); put(a, ex + dx, ey + dy, "#1E202E")

    before, after = [], []
    for f in range(n):
        one = new(80, 64)
        head(one, f)
        trail = new(80, 64)
        for k in range(8, 0, -1):
            c = new(80, 64)
            head(c, f - k * 1.5)
            m = c[..., 3] > 0
            trail[m] = (*step("#6FAE45" if k % 2 else "#B5DB5E", -(k // 4)), 255)
        before.append(over(g, one)); after.append(over(g, trail, one))
    return sheet("15-train", [before, after], ms=80)


# ---- 16. Landing shadow -----------------------------------------------------------------------

CAT = ["k...k.......", "kkkkk.....k.", "kykyk......k", "kkkkk......k", "kwkkkkkkkkkk", ".kkkkkkkkkk.", ".kkkkkkkkkk.", ".kk.kk.kk.k.", ".kk.kk.kk.k."]


def p_landing():
    g = new(80, 64, "#F2B8A0")
    for y in range(64):
        for x in range(80):
            if y / 10 + BAYER[y % 4, x % 4] > 3.4:
                g[y, x, :3] = rgb("#F7D3B0")
    ground = new(80, 64)
    rect(ground, 6, 46, 56, 18, "#7C6A9C"); rect(ground, 6, 46, 56, 11, "#A897C4")
    for x in range(6, 62, 8):
        rect(ground, x, 57, 1, 7, "#66558A")
    before, after = [], []
    for f in range(20):
        u = f / 20
        x, y = 12 + 34 * (0.5 - 0.5 * math.cos(TAU * u)), 34 - 28 * abs(math.sin(TAU * u))
        cat = new(80, 64)
        art(cat, int(x), int(y), [r2 for r1 in CAT for r2 in ["".join(c * 2 for c in r1)] * 2], dict(k="#3C3F58", y="#C8F060", w="#FFFFFF"))
        base = over(g, ground)
        sh = base.copy()
        up = (34 - y) / 28
        rx, ry = 14.4 * (1 - 0.5 * up), 4.4 * (1 - 0.45 * up)
        for yy in range(64):
            for xx in range(80):
                if ground[yy, xx, 3] and ((xx - x - 11.5) / rx) ** 2 + ((yy - 51) / ry) ** 2 <= 1:
                    sh[yy, xx, :3] = step(base[yy, xx, :3], -2 if up < 0.45 else -1)
        before.append(over(base, cat)); after.append(over(sh, cat))
    return sheet("16-landing-shadow", [before, after], ms=80)


# ---- 17. Lens ---------------------------------------------------------------------------------

def p_lens():
    s = parrot()
    cx, cy, r = 32, 22, 17
    flat, big, ripple = s.copy(), s.copy(), []
    disc = [(x, y) for y in range(64) for x in range(64) if (x - cx) ** 2 + (y - cy) ** 2 <= r * r + 4]
    rim = [(x, y) for x, y in disc if (x - cx) ** 2 + (y - cy) ** 2 > (r - 1) ** 2 + 2]
    for x, y in disc:
        flat[y, x, :3] = rgb("#CFE6F2")
        big[y, x, :3] = s[cy + (y - cy) // 2, cx - 3 + (x - cx) // 2, :3]
    for x, y in rim:
        big[y, x, :3] = rgb("#FFFFFF" if x + y < cx + cy else "#4A4F6B")
    for f in range(12):
        o = s.copy()
        for x, y in disc:
            d = math.hypot(x - cx, y - cy)
            k = 2.4 * math.sin(TAU * (d / 8 - f / 12))
            u, v = x + (x - cx) / max(d, 1) * k, y + (y - cy) / max(d, 1) * k
            c = s[max(0, min(63, round(v))), max(0, min(63, round(u))), :3]
            o[y, x, :3] = step(c, 1) if math.sin(TAU * (d / 8 - f / 12)) > 0.75 else c
        ripple.append(o)
    return sheet("17-lens", [flat, big, ripple], ms=90)


# ---- 18. Boil ---------------------------------------------------------------------------------

def ghost():
    a = new()
    ell(a, 32, 27, 19, 20, "#1E2A4A"); rect(a, 13, 27, 39, 25, "#1E2A4A")
    for x in (18, 32, 46):
        ell(a, x, 52, 6, 5, "#1E2A4A")
    ell(a, 32, 27, 17, 18, "#F4F1FF"); rect(a, 15, 27, 35, 24, "#F4F1FF")
    for x in (18, 32, 46):
        ell(a, x, 51, 4, 4, "#F4F1FF")
    ell(a, 25, 27, 3, 4, "#1E2A4A"); ell(a, 39, 27, 3, 4, "#1E2A4A"); ell(a, 32, 37, 4, 3, "#1E2A4A")
    ell(a, 19, 34, 2, 1, "#FFB0C8"); ell(a, 45, 34, 2, 1, "#FFB0C8")
    return a


def p_boil():
    g, a = new(64, 64, "#6E86B8"), ghost()
    d = depth(a[..., 3] > 0)

    def soft(x, y, s):
        gx, gy = x / 5, y / 5
        ix, iy, fx, fy = int(gx), int(gy), gx % 1, gy % 1
        return sum(noise(ix + i, iy + j, s) * (fx if i else 1 - fx) * (fy if j else 1 - fy) for i in (0, 1) for j in (0, 1)) * 2 - 1

    out = []
    for s in range(4):
        o = np.zeros_like(a)
        for y in range(64):
            for x in range(64):
                if d[y, x] > 5:
                    o[y, x] = a[y, x]
                    continue
                u, v = x + round(soft(x, y, s * 2 + 1) * 1.7), y + round(soft(x, y, s * 2 + 2) * 1.7)
                if 0 <= u < 64 and 0 <= v < 64:
                    o[y, x] = a[v, u]
        out.append(over(g, o))
    return sheet("18-boil", [over(g, a), out], ms=150)


# ---- 19. Readable edge ------------------------------------------------------------------------

ABC = {"L": ["110", "110", "110", "110", "110", "110", "111"], "E": ["1111", "1100", "1100", "1110", "1100", "1100", "1111"],
       "V": ["11011", "11011", "11011", "11011", "11011", "01110", "00100"], "1": ["011", "111", "011", "011", "011", "011", "011"]}


def p_readable():
    g = new(96, 56)
    for y in range(56):
        for x in range(96):
            m = x + 10 * math.sin(y / 9) + (BAYER[y % 4, x % 4] - 0.5) * 10
            g[y, x] = (*rgb("#1D2347" if m < 34 else "#B9C4DC" if m < 64 else "#F6F2E4"), 255)
    for i in range(26):
        x, y = int(noise(i, 1) * 34), int(noise(i, 2) * 56)
        put(g, x, y, "#F6F2E4")
    for i in range(14):
        ell(g, 66 + noise(i, 4) * 30, noise(i, 5) * 56, 3, 2, "#FFFFFF")
    t = new(96, 56)
    x = 8
    for ch in "LEVEL1":
        for j, r in enumerate(ABC[ch]):
            for i, b in enumerate(r):
                if b == "1":
                    rect(t, x + i * 3, 17 + j * 3, 3, 3, "#8FA0C8" if j < 3 else "#7C8DB8")
        x += len(ABC[ch][0]) * 3 + 2
    o = over(g, t)
    m = t[..., 3] > 0
    for y in range(56):
        for x in range(96):
            near = m[max(0, y - 1):y + 2, max(0, x - 1):x + 2].any()
            if near and not m[y, x]:
                lum = g[max(0, y - 2):y + 3, max(0, x - 2):x + 3, :3].mean()
                o[y, x, :3] = rgb("#FFF6CF" if lum < 110 else "#1A1C36")
    return sheet("19-readable-edge", [over(g, t), o])


# ---- 20. Gem cut ------------------------------------------------------------------------------

def p_gem():
    a = new()
    ell(a, 21, 23, 14, 14, "#2FA7A0"); ell(a, 42, 23, 14, 14, "#2FA7A0")
    for j in range(34):
        r = round(24.5 * (1 - (j / 34) ** 1.3))
        rect(a, 32 - r, 26 + j, 2 * r, 1, "#2FA7A0")
    m = a[..., 3] > 0
    seeds = [(31.5, 28, 0, 0)]
    for k, (n, rr) in enumerate(((7, 13), (12, 24))):
        for i in range(n):
            t = TAU * (i + 0.5 * k) / n
            seeds.append((31.5 + rr * math.cos(t), 29 + rr * math.sin(t), math.cos(t), math.sin(t)))
    who = np.full((64, 64), -1)
    for y, x in zip(*np.nonzero(m)):
        who[y, x] = min(range(len(seeds)), key=lambda i: (seeds[i][0] - x) ** 2 + (seeds[i][1] - y) ** 2 + (30 if i == 0 else 0) * -1)
    out = []
    for f in range(16):
        o = a.copy()
        for y, x in zip(*np.nonzero(m)):
            i = who[y, x]
            lit = -0.7 * seeds[i][2] - 0.75 * seeds[i][3]
            k = 1 if i == 0 else round(lit * 1.9 + (noise(i, 4) - 0.5) * 1.4)
            edge = any(0 <= y + j < 64 and 0 <= x + q < 64 and who[y + j, x + q] > i for j, q in ((0, 1), (1, 0)))
            if edge:
                k += 1
            if i == (f // 2 * 5) % len(seeds) and f % 2 == 0:
                k = 4
            o[y, x, :3] = step("#2FA7A0", max(-3, min(4, k)))
        out.append(o)
    return sheet("20-gem-cut", [a, out], ms=130)


# ---- 21. Burn away ----------------------------------------------------------------------------

def treasure():
    a = new(72, 60)
    rect(a, 5, 6, 62, 48, "#E6CC94")
    for i in range(62):
        for y, s in ((5, 1), (54, 2)):
            if noise(i // 3, s) > 0.45:
                put(a, 5 + i, y, "#E6CC94")
    ell(a, 34, 30, 23, 16, "#CFAE6E"); ell(a, 34, 30, 21, 14, "#A9BF7A"); ell(a, 44, 26, 6, 4, "#CFAE6E")
    art(a, 20, 20, ["...k...", "..kkk..", ".kkkkk.", "kkkkkkk"], dict(k="#8A6A4A"))
    art(a, 26, 23, ["..k..", ".kkk.", "kkkkk"], dict(k="#8A6A4A"))
    for i in range(0, 20, 3):
        rect(a, 22 + i, int(38 - 5 * math.sin(i / 6)), 2, 1, "#5B3A2E")
    art(a, 43, 33, ["r...r", ".r.r.", "..r..", ".r.r.", "r...r"], dict(r="#C8372F"))
    art(a, 56, 9, ["..k..", "..k..", "kkkkk", "..k..", "..k.."], dict(k="#8A6A4A"))
    return a


def p_burn():
    a, out = treasure(), []
    for f in range(26):
        o = a.copy()
        for y, x in zip(*np.nonzero(a[..., 3])):
            n = 5 * math.sin(x / 5.3 - y / 4.1) + 3 * math.sin(x / 2.1 + y / 3.3) + noise(x, y, 3) * 1.6
            d = (x * 0.8 + (60 - y) * 0.6 + n) - (f * 4.6 - 8)
            if d < 0:
                o[y, x] = 0
            elif d < 1.6:
                o[y, x, :3] = rgb("#FFF3B0")
            elif d < 3.4:
                o[y, x, :3] = rgb("#F79A2E")
            elif d < 5:
                o[y, x, :3] = rgb("#C8372F")
            elif d < 9:
                o[y, x, :3] = rgb("#3A2430") if d < 7 else step(a[y, x, :3], -2)
        out.append(o)
    return sheet("21-burn-away", [a, [a] * 6 + out + [out[-1]] * 4], ms=80)


# ---- 22. Wallpaper ----------------------------------------------------------------------------

def p_wallpaper():
    n = 16
    t = new(n, n, "#F3E3C3")
    for i in range(16):
        put(t, i, 15 - i // 2 - 4, "#3F7A5A"); put(t, i, 15 - i // 2 - 3, "#3F7A5A")
    ell(t, 5, 5, 4, 4, "#D8533F"); ell(t, 5, 5, 1.6, 1.6, "#F7C948")
    ell(t, 12, 12, 2, 2, "#2F6E8C"); art(t, 10, 2, [".gg", "ggg", "gg."], dict(g="#6FAE45"))
    one = new(64, 64)
    one[:n, :n] = t
    turn, mirror, brick = new(64, 64), new(64, 64), new(64, 64)
    for j in range(4):
        for i in range(4):
            s = t[:, ::-1] if i % 2 else t
            mirror[j * n:j * n + n, i * n:i * n + n] = s[::-1] if j % 2 else s
            k = [[0, 3], [1, 2]][j % 2][i % 2]
            turn[j * n:j * n + n, i * n:i * n + n] = np.rot90(t, k)
            for y in range(n):
                for x in range(n):
                    brick[j * n + y, (i * n + x + (8 if j % 2 else 0)) % 64] = t[y, x]
    return sheet("22-wallpaper", [one, mirror, turn, brick])


# ---- 23. Sway ---------------------------------------------------------------------------------

def p_sway():
    g = new(88, 60)
    for y in range(60):
        for x in range(88):
            t = y / 50 * 3 + (BAYER[y % 4, x % 4] - 0.5) * 0.8
            g[y, x] = (*rgb(["#F2B36B", "#F7CE8A", "#FBE6B4"][max(0, min(2, int(t)))]), 255)
    rect(g, 0, 53, 88, 7, "#4A6B3C")
    a = new(88, 60)
    for i in range(88):
        h = 7 + int(noise(i, 1) * 15)
        rect(a, i, 54 - h, 1, h, ["#5E8C45", "#78A84E", "#47743F"][int(noise(i, 2) * 2.99)])
    for k, (x, h, c) in enumerate(((9, 36, "#D8433F"), (24, 28, "#FFFFFF"), (39, 41, "#D8433F"), (55, 31, "#8A5FBF"), (68, 38, "#FFFFFF"), (80, 27, "#D8433F"))):
        rect(a, x, 54 - h, 1, h, "#47743F"); rect(a, x + 1, 54 - h // 2, 3, 1, "#78A84E"); rect(a, x - 3, 54 - h // 3, 3, 1, "#78A84E")
        ell(a, x, 54 - h, 4, 3, c); ell(a, x, 54 - h, 1, 1, "#F7C948")
    out = []
    for f in range(16):
        o = np.zeros_like(a)
        for y in range(60):
            k = max(0, 53 - y) / 42
            for x in range(88):
                u = x - round(5 * k ** 1.4 * (0.35 + math.sin(TAU * (f / 16 - k * 0.18))))
                if 0 <= u < 88:
                    o[y, x] = a[y, u]
        out.append(over(g, o))
    return sheet("23-sway", [over(g, a), out], ms=90)


# ---- 24. Color cycle --------------------------------------------------------------------------

def p_cycle():
    ramp = ["#2C5F9E", "#3A7BBF", "#58A0D8", "#8CC8EC", "#D3F0FA", "#8CC8EC", "#58A0D8", "#3A7BBF"]
    a = new(72, 72, "#4F6B58")
    for y in range(72):
        for x in range(72):
            r = noise(x // 5 + (y // 7) * 3, y // 7, 2)
            a[y, x, :3] = rgb("#6E7285" if r > 0.6 else "#5D6175" if r > 0.25 else "#4D5066")
            if y % 7 == 0 or (x + (y // 7) * 3) % 10 == 0 and r > 0.3:
                a[y, x, :3] = rgb("#3F4258")
    rect(a, 0, 0, 72, 9, "#9BD0DE")
    for x in range(72):
        h = int(8 + noise(x // 3, 1) * 3)
        rect(a, x, h, 1, 4, "#6FAE45"); rect(a, x, h + 4, 1, 1 + int(noise(x, 2) * 3), "#3F7A3C")
    idx = np.full((72, 72), -1)
    for y in range(8, 72):
        half = 10 + (2 if y > 30 else 0) + int(noise(y // 5, 3) * 2)
        for x in range(36 - half, 36 + half):
            idx[y, x] = int(y * 0.5 + noise(x // 2, 4) * 8) % 8 if y < 58 else 0
    for y in range(58, 72):
        for x in range(72):
            d = math.hypot((x - 36) * 0.45, (y - 58) * 1.3)
            if d < 17:
                idx[y, x] = int(d * 0.75 + noise(x // 3, y, 5)) % 8

    def at(f):
        o = a.copy()
        for y, x in zip(*np.nonzero(idx >= 0)):
            o[y, x, :3] = rgb(ramp[(idx[y, x] - f) % 8])
        return o

    return sheet("24-color-cycle", [at(0), [at(f) for f in range(8)]], ms=90)


# ---- 25. Selective outline --------------------------------------------------------------------

def fox():
    a = new()
    ell(a, 48, 42, 9, 13, "#E8803A"); ell(a, 50, 32, 5, 5, "#FBEFE0")
    ell(a, 30, 46, 13, 12, "#E8803A"); ell(a, 29, 49, 7, 9, "#FBEFE0")
    for i in range(12):
        rect(a, 14 + i // 3, 20 - i, 9 - i // 2, 1, "#E8803A"); rect(a, 38 + i // 4, 20 - i, 9 - i // 2, 1, "#E8803A")
    rect(a, 16, 14, 3, 6, "#5B3A4A"); rect(a, 42, 14, 2, 6, "#5B3A4A")
    ell(a, 30, 27, 17, 12, "#E8803A"); ell(a, 22, 32, 8, 6, "#FBEFE0"); ell(a, 38, 32, 8, 6, "#FBEFE0")
    rect(a, 22, 25, 3, 4, "#2B2137"); rect(a, 36, 25, 3, 4, "#2B2137"); rect(a, 28, 32, 5, 3, "#2B2137")
    ell(a, 23, 57, 4, 3, "#5B3A4A"); ell(a, 36, 57, 4, 3, "#5B3A4A")
    return a


def p_selective():
    g, a = new(64, 64, "#BFD9A8"), fox()
    m = a[..., 3] > 0
    plain, sel = np.zeros_like(a), np.zeros_like(a)
    for y in range(64):
        for x in range(64):
            if m[y, x]:
                continue
            near = [(j, i) for j, i in ((0, -1), (0, 1), (-1, 0), (1, 0)) if 0 <= y + j < 64 and 0 <= x + i < 64 and m[y + j, x + i]]
            if not near:
                continue
            plain[y, x] = (*rgb("#1A1420"), 255)
            j, i = near[0]
            lit = any(q == (1, 0) for q in near) and x < 44 or any(q == (0, 1) for q in near) and y < 34
            if lit and noise(x // 4, y // 4, 6) > 0.62:
                continue
            sel[y, x] = (*step(a[y + j, x + i, :3], -2 if lit else -4), 255)
    return sheet("25-selective-outline", [over(g, a), over(g, plain, a), over(g, sel, a)])


if __name__ == "__main__":
    made = [p() for p in (p_grow, p_crowd, p_craft, p_peek, p_train, p_landing, p_lens, p_boil, p_readable, p_gem, p_burn,
                          p_wallpaper, p_sway, p_cycle, p_selective)]
    if len(sys.argv) > 1:
        for i in range(3):
            contact(made[i * 5:i * 5 + 5], f"{sys.argv[1]}-{i}.png")
