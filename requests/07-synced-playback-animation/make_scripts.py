"""Request 07: write the action scripts of the two synchronized-playback animations.

    python make_scripts.py            # writes clock.txt and globe.txt next to this file

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run clock.txt save:sync-two-phones.mkpx
    mkpx run globe.txt save:sync-far-apart.mkpx

Both animations show the Club's wall-clock playback: the frame an animated post displays is a
pure function of the time, so two phones with synchronized clocks show the same frame. Here the
"post" is a little hopper that jumps once every two clock ticks while its world changes color,
and it is drawn by ONE function, `post()`, whose output is blitted onto both screens: the two
screens cannot differ.

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel (rectangle selections, one `FillSelection` per rectangle of one color).

The loop is seamless: 48 frames of 125 ms (6 s) = 12 clock ticks = 6 hops = one turn of the
clock hand, and every moving part has a period that divides 48.
"""
import math
import os

W = 128
HERE = os.path.dirname(os.path.abspath(__file__))
FRAMES, MS = 48, 125
TICK = 4  # frames per clock tick
HOP = 8  # frames per hop


class Px(dict):
    """One layer: a {(x, y): '#RRGGBB'} map, clipped to the canvas."""

    def put(self, x, y, c):
        if 0 <= x < W and 0 <= y < W:
            self[(x, y)] = c

    def rect(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.put(x, y, c)
        return self

    def ellipse(self, cx, cy, rx, ry, c):
        for y in range(cy - ry, cy + ry + 1):
            for x in range(cx - rx, cx + rx + 1):
                if ((x - cx) / (rx + 0.5)) ** 2 + ((y - cy) / (ry + 0.5)) ** 2 <= 1:
                    self.put(x, y, c)
        return self

    def disc(self, cx, cy, r, c):
        return self.ellipse(cx, cy, r, r, c)

    def ring(self, cx, cy, r, c):
        inside = lambda x, y: (x - cx) ** 2 + (y - cy) ** 2 <= (r + 0.5) ** 2
        for y in range(cy - r - 1, cy + r + 2):
            for x in range(cx - r - 1, cx + r + 2):
                if inside(x, y) and not all(inside(x + dx, y + dy) for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                    self.put(x, y, c)
        return self

    def line(self, x0, y0, x1, y1, c):
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(n + 1):
            self.put(round(x0 + (x1 - x0) * i / n), round(y0 + (y1 - y0) * i / n), c)
        return self

    def round_rect(self, x0, y0, x1, y1, r, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                dx = (x0 + r - x) if x < x0 + r else (x - (x1 - r)) if x > x1 - r else 0
                dy = (y0 + r - y) if y < y0 + r else (y - (y1 - r)) if y > y1 - r else 0
                if dx * dx + dy * dy <= r * r + r * 0.5:
                    self.put(x, y, c)
        return self

    def blit(self, other, ox, oy):
        for (x, y), c in other.items():
            self.put(x + ox, y + oy, c)
        return self


def runs(pix):
    """A pixel map as (x0, y, x1, color) horizontal runs."""
    out = []
    for y in sorted({q[1] for q in pix}):
        xs = sorted(x for (x, yy) in pix if yy == y)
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


def write_script(title, frames):
    """frames: list of (duration_ms, [(layer name, Px), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 07, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
    out.append(f"NewDocument({W}, {W})")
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


def mix(a, b, k):
    ta, tb = [int(a[i:i + 2], 16) for i in (1, 3, 5)], [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#%02X%02X%02X" % tuple(round(p + (q - p) * k) for p, q in zip(ta, tb))


# ---------------------------------------------------------------------------------------------
# The post both phones play: a hopper, one hop every two ticks, a new world every hop

INK = "#2B1B3D"
# (sky top, sky bottom, ground top, ground, shadow)
WORLDS = [
    ("#4FB3F0", "#9BD9FF", "#7BD86B", "#4CAF50", "#2E7D32"),  # noon
    ("#FF8A5B", "#FFD08A", "#D9A05B", "#B5763A", "#7A4A1E"),  # sunset
    ("#B5179E", "#F472B6", "#9D7BEA", "#7048C8", "#43288A"),  # dusk
    ("#14213D", "#2A3F7A", "#3C6E8F", "#27506B", "#132F44"),  # night
    ("#0FA3B1", "#B5E2FA", "#F7E3A1", "#EDCB6B", "#B8963A"),  # beach
    ("#6A4C93", "#C8A8F0", "#F28482", "#D95D5B", "#96312F"),  # candy
]


def post(f, w, h):
    """Frame f of the post on a w x h screen: {layer name: Px} in screen coordinates."""
    t, world = f % HOP, WORLDS[(f // HOP) % len(WORLDS)]
    sky_a, sky_b, g_top, g, g_dark = world
    r = w // 5  # hopper radius
    gh = max(8, h // 5)  # ground height, including the 3-row progress bar
    gy = h - gh  # first ground row
    jump = min(gy - 2 * r - 6, int(r * 6.5))

    scenery = Px()
    for y in range(gy):
        scenery.rect(0, y, w - 1, y, mix(sky_a, sky_b, (y * 4 // gy) / 3))
    scenery.rect(0, gy, w - 1, h - 1, g)
    scenery.rect(0, gy, w - 1, gy, g_top)
    for x in range(2, w, 7):  # tufts
        scenery.put(x, gy + 3 + (x * 5) % max(1, gh - 7), g_top)

    k = 4 * (t / HOP) * (1 - t / HOP)  # 0 on the ground, 1 at the top of the hop
    up = round(jump * k)
    rx, ry = (r + 2, r - 2) if t == 0 else (r - 1, r + 1) if t in (1, 7) else (r, r)
    cx, cy = w // 2, gy - 1 - up - ry

    shadow = Px()
    shadow.ellipse(cx, gy + 2, max(2, r + 1 - round(k * (r - 2))), 1 if r >= 7 else 0, g_dark)

    hopper = Px()
    hopper.ellipse(cx, cy, rx, ry, INK)
    hopper.ellipse(cx, cy, rx - 1, ry - 1, "#FFD23F")
    for y in range(cy - ry + 1, cy + ry):  # belly shade and a highlight
        for x in range(cx - rx + 1, cx + rx):
            if hopper.get((x, y)) == "#FFD23F":
                if (x - cx + rx * 0.35) ** 2 + (y - cy + ry * 0.35) ** 2 > (max(rx, ry) * 1.05) ** 2:
                    hopper[(x, y)] = "#F2A51D"
    e = 2 if r >= 7 else 1  # eye size
    ex, ey = max(2, r // 2), cy - (1 if t else 0) - e + 1
    for sx in (cx - ex - e + 1, cx + ex):
        hopper.rect(sx, ey, sx + e - 1, ey + e, INK)
        hopper.put(sx, ey, "#FFFFFF")
    if 2 <= t <= 6:  # a smile in the air
        hopper.rect(cx - e + 1, cy + e + 1, cx + e - 1, cy + e + 1, INK)
        hopper.put(cx - e, cy + e, INK)
        hopper.put(cx + e, cy + e, INK)
    hopper.put(cx - rx + 2 + e, cy - ry + 2, "#FFF6C9")
    hopper.put(cx - rx + 3 + e, cy - ry + 2, "#FFF6C9")

    extras = Px()
    if t == 0:  # landing dust
        for s in (-1, 1):
            extras.rect(cx + s * (rx + 2), gy - 2, cx + s * (rx + 3), gy - 1, "#FFFFFF")
            extras.put(cx + s * (rx + 5), gy - 3, "#FFFFFF")
    if t in (3, 4, 5):  # sparkles at the top
        for i, (dx, dy) in enumerate(((-r - 4, -2), (r + 4, 1), (-r - 2, r + 3), (r + 3, -r - 1))):
            if (i + t) % 2:
                x, y = cx + dx, cy + dy
                extras.put(x, y, "#FFFFFF")
                if t == 4:
                    for ax, ay in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        extras.put(x + ax, y + ay, "#FFFFFF")

    bar = Px()
    bar.rect(0, h - 3, w - 1, h - 1, "#10121C")
    bar.rect(0, h - 2, max(0, (f + 1) * w // FRAMES - 1), h - 2, "#FFFFFF")
    for name, layer in (("s", scenery), ("sh", shadow), ("h", hopper), ("x", extras), ("b", bar)):
        for q in [q for q in layer if not (0 <= q[0] < w and 0 <= q[1] < h)]:
            del layer[q]
    return {"Screens": scenery, "Shadows": shadow, "Hoppers": hopper, "Sparkles": extras, "Progress bars": bar}


POST_LAYERS = ["Screens", "Shadows", "Hoppers", "Sparkles", "Progress bars"]


def clock(cx, cy, r, f):
    """(body, hand): a clock whose hand steps 30 degrees per tick, one turn per loop."""
    body = Px()
    body.rect(cx - 1, cy - r - 4, cx + 1, cy - r - 1, INK)  # the crown
    body.rect(cx - 2, cy - r - 5, cx + 2, cy - r - 4, "#FFD23F")
    body.disc(cx, cy, r + 1, INK)
    body.disc(cx, cy, r, "#FFD23F")
    body.disc(cx, cy, r - 2, "#F7F4EA")
    for i in range(12):
        if r < 10 and i % 3:
            continue
        a = math.radians(i * 30)
        body.put(round(cx + math.sin(a) * (r - 3.4)), round(cy - math.cos(a) * (r - 3.4)), INK if i % 3 == 0 else "#A7A39A")
    hand = Px()
    a = math.radians((f // TICK) * 30)
    hand.line(cx, cy, round(cx + math.sin(a) * (r - 4)), round(cy - math.cos(a) * (r - 4)), "#E63946")
    hand.put(cx, cy, INK)
    return body, hand


def twinkle(stars, f):
    """Stars as (x, y, phase): each blinks off for one tick of the twelve."""
    out = Px()
    for x, y, ph in stars:
        beat = (f // TICK + ph) % 12
        if beat == 0:
            continue
        out.put(x, y, "#FFFFFF" if beat % 3 else "#C9D4FF")
        if beat == 6:
            for ax, ay in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                out.put(x + ax, y + ay, "#8C9BD9")
    return out


def scatter(n, seed, ok):
    """n deterministic points for which ok(x, y) holds."""
    out, s = [], seed
    while len(out) < n:
        s = (s * 1103515245 + 12345) & 0x7FFFFFFF
        x, y, ph = (s >> 8) % W, (s >> 16) % W, (s >> 4) % 12
        if ok(x, y) and all(abs(x - a) + abs(y - b) > 6 for a, b, _ in out):
            out.append((x, y, ph))
    return out


# ---------------------------------------------------------------------------------------------
# 1. Two phones, one clock


def two_phones():
    SW, SH = 30, 74  # screen
    PY = 18  # phone top
    phones = [(4, "#2EC4B6", "#1B8F86"), (88, "#FF6B6B", "#C94A4A")]  # (left edge, case, case shade)
    CX, CY, R = 64, 54, 14

    back = Px()
    for y in range(W):
        back.rect(0, y, W - 1, y, mix("#1D2357", "#0C0F2B", (y * 8 // W) / 7))
    grid = Px()  # a faint grid of dots, so the backdrop is not flat
    for y in range(4, W, 8):
        for x in range(4, W, 8):
            grid.put(x, y, mix(back[(x, y)], "#5566C8", 0.35))
    in_phone = lambda x: any(px - 3 <= x <= px + 38 for px, _, _ in phones)
    stars = scatter(16, 7, lambda x, y: not in_phone(x) and (x - CX) ** 2 + (y - CY) ** 2 > 24 ** 2
                    and not (80 < y < 100) and 3 < y < 124)

    frames = []
    for f in range(FRAMES):
        ph = f % TICK
        pulse = Px()  # a ring leaves the clock on every tick and fades as it grows
        pulse.ring(CX, CY, R + 4 + ph * 6, ("#9FB4FF", "#7088E8", "#4A5CB8", "#2F3A80")[ph])
        if ph >= 2:
            pulse.ring(CX, CY, R + 3 + ph * 6, ("", "", "#3B4A9C", "#262F6B")[ph])

        body = Px()
        for px, case, shade in phones:
            lit = ph == 2  # the ring arrives
            body.round_rect(px - 1, PY - 1, px + 36, PY + 92, 5, "#FFFFFF" if lit else INK)
            body.round_rect(px, PY, px + 35, PY + 91, 4, case)
            body.rect(px + 33, PY + 5, px + 35, PY + 86, shade)
            body.rect(px + 4, PY + 89, px + 31, PY + 91, shade)
            body.rect(px + 2, PY + 8, px + 33, PY + 83, "#10121C")  # bezel around the screen
            body.rect(px + 13, PY + 4, px + 22, PY + 4, "#10121C")  # speaker
            body.put(px + 25, PY + 4, "#FFFFFF" if lit else "#10121C")  # LED
            body.rect(px + 12, PY + 87, px + 23, PY + 87, "#F7F4EA")  # home bar
            if px < CX:  # buttons on the outer edge
                body.rect(px - 2, PY + 22, px - 2, PY + 34, INK)
            else:
                body.rect(px + 37, PY + 22, px + 37, PY + 34, INK)

        shot = post(f, SW, SH)
        on_screen = {n: Px() for n in POST_LAYERS}
        for px, _, _ in phones:
            for n in POST_LAYERS:
                on_screen[n].blit(shot[n], px + 3, PY + 9)

        face, hand = clock(CX, CY, R, f)
        equals = Px()
        ec = "#FFFFFF" if ph < 2 else "#9FB4FF"
        for y0 in (86, 93):
            equals.rect(CX - 8, y0 - 1, CX + 7, y0 + 3, INK)
            equals.rect(CX - 7, y0, CX + 6, y0 + 2, ec)

        frames.append((MS, [("Backdrop", back), ("Grid", grid), ("Stars", twinkle(stars, f)), ("Pulse", pulse), ("Phones", body)]
                       + [(n, on_screen[n]) for n in POST_LAYERS]
                       + [("Clock", face), ("Clock hand", hand), ("Equals", equals)]))
    return frames


# ---------------------------------------------------------------------------------------------
# 2. Far apart, same frame


def far_apart():
    S = 44  # screen side
    bubbles = [(7, 11), (77, 11)]  # screen top-left corners
    GX, GY, GR = 64, 106, 36
    CX, CY, R = 64, 26, 7

    sky = Px()
    stops = [(0.0, "#7CCBFF"), (0.3, "#BFD9F2"), (0.5, "#FFB38A"), (0.7, "#8A4FA3"), (1.0, "#131A46")]
    for x in range(W):  # day on the left, dusk in the middle, night on the right
        k = min(1.0, max(0.0, (x - 30) / 68))
        for (ka, ca), (kb, cb) in zip(stops, stops[1:]):
            if ka <= k <= kb:
                sky.rect(x, 0, x, W - 1, mix(ca, cb, (k - ka) / (kb - ka)))
                break

    sun = Px()
    sun.disc(11, 102, 10, "#FFE58A")
    sun.disc(11, 102, 8, "#FFD23F")
    sun.disc(9, 100, 4, "#FFF3B0")
    moon = Px()
    moon.disc(116, 100, 8, "#F4F1DE")
    for (x, y) in list(moon):
        if (x - 112) ** 2 + (y - 97) ** 2 <= 7.5 ** 2:
            del moon[(x, y)]
    moon.put(121, 104, "#CFCBB5")
    moon.put(120, 98, "#CFCBB5")

    in_globe = lambda x, y: (x - GX) ** 2 + (y - GY) ** 2 <= (GR + 0.5) ** 2
    in_bubble = lambda x, y: any(bx - 5 <= x <= bx + S + 4 and by - 5 <= y <= by + S + 12 for bx, by in bubbles)
    stars = scatter(14, 3, lambda x, y: x > 84 and 2 < y < 124 and not in_bubble(x, y)
                    and (x - GX) ** 2 + (y - GY) ** 2 > (GR + 4) ** 2 and (x - 116) ** 2 + (y - 100) ** 2 > 13 ** 2)

    globe, lights = Px(), Px()
    seed = 11
    for y in range(GY - GR - 1, W):
        for x in range(GX - GR - 1, GX + GR + 2):
            if not in_globe(x, y):
                continue
            edge = not all(in_globe(x + dx, y + dy) for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
            land = (math.sin(x * 0.19 + 0.6) + math.sin(y * 0.23 + 2.1) + math.sin((x - y) * 0.11 + 1.0)
                    + 0.6 * math.sin((x + 2 * y) * 0.09)) > 0.75
            # The terminator bulges toward the night side, like a lit ball seen from the front.
            night = (x - GX) > 6 * math.cos((y - GY) / GR * 1.2)
            dusk = not night and (x - GX) > 6 * math.cos((y - GY) / GR * 1.2) - 5
            if land:
                c = "#1F3B33" if night else "#3E9B55" if dusk else "#57C26A"
            else:
                c = "#14234F" if night else "#2A78C2" if dusk else "#3D9BE9"
            if edge:
                c = "#0A0F2A" if night else "#1B4F8A"
            globe.put(x, y, c)
            seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
            if land and night and not edge and (seed >> 9) % 23 == 0:
                lights.put(x, y, "#FFD98A")

    def person(x, feet, facing, shirt, hair, nod):
        """A 12-pixel person looking at a phone held out in front. x is the body's left column."""
        p = Px()
        p.rect(x, feet - 3, x, feet, "#2B2D55")
        p.rect(x + 2, feet - 3, x + 2, feet, "#2B2D55")
        p.rect(x - 1, feet - 8, x + 3, feet - 4, shirt)
        hy = feet - 13 + nod
        p.rect(x - 1, hy, x + 3, hy + 4, "#F2C29B")
        p.rect(x - 1, hy - 1, x + 3, hy, hair)
        p.put(x - 1 if facing > 0 else x + 3, hy + 1, hair)
        p.put(x + 1 + facing, hy + 2, INK)  # eye
        hx = x + 1 + facing * 4  # the phone, held out
        p.rect(min(x + 1 + facing * 2, hx), feet - 7, max(x + 1 + facing * 2, hx), feet - 7, "#F2C29B")
        p.rect(hx, feet - 10, hx + (1 if facing > 0 else -1), feet - 6, INK)
        p.put(hx if facing > 0 else hx - 1, feet - 9, "#FFFFFF")
        p.put(hx if facing > 0 else hx - 1, feet - 8, "#9BD9FF")
        return p

    frames = []
    for f in range(FRAMES):
        ph = f % TICK
        nod = 1 if ph == 0 else 0  # both nod on the tick
        people = Px()
        people.blit(person(38, 80, 1, "#E63946", "#5A3A1B", nod), 0, 0)
        people.blit(person(88, 80, -1, "#8C6BE8", "#1B1B2F", nod), 0, 0)

        frame = Px()  # the enlarged screens, as speech bubbles from each phone
        rim = "#FFFFFF" if ph < 2 else "#D5DDF5"
        for i, (bx, by) in enumerate(bubbles):
            tip = 43 if i == 0 else 85
            for d in range(8):  # the tail
                half = (7 - d) * 3 // 4
                frame.rect(tip - half - 1, by + S + 3 + d, tip + half + 1, by + S + 3 + d, INK)
            frame.round_rect(bx - 4, by - 4, bx + S + 3, by + S + 3, 5, INK)
            frame.round_rect(bx - 3, by - 3, bx + S + 2, by + S + 2, 4, rim)
            for d in range(7):
                half = (6 - d) * 3 // 4
                frame.rect(tip - half, by + S + 3 + d, tip + half, by + S + 3 + d, rim)
            frame.rect(bx - 1, by - 1, bx + S, by + S, "#10121C")

        shot = post(f, S, S)
        on_screen = {n: Px() for n in POST_LAYERS}
        for bx, by in bubbles:
            for n in POST_LAYERS:
                on_screen[n].blit(shot[n], bx, by)

        face, hand = clock(CX, CY, R, f)
        link = Px()  # the clock rattles on every tick
        for s in (-1, 1):
            if ph < 2:
                link.put(CX + s * (R + 2), CY - 3 + ph * 6, "#FFFFFF")

        frames.append((MS, [("Sky", sky), ("Stars", twinkle(stars, f)), ("Sun", sun), ("Moon", moon), ("Globe", globe),
                            ("City lights", lights), ("People", people),
                            ("Bubbles", frame)]
                       + [(n, on_screen[n]) for n in POST_LAYERS]
                       + [("Clock", face), ("Clock hand", hand), ("Tick", link)]))
    return frames


if __name__ == "__main__":
    for name, title, build in (("clock", "sync-two-phones", two_phones), ("globe", "sync-far-apart", far_apart)):
        frames = build()
        with open(os.path.join(HERE, name + ".txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(write_script(title, frames))
        print(f"{name}.txt: {len(frames)} frames, {sum(d for d, _ in frames)} ms")
