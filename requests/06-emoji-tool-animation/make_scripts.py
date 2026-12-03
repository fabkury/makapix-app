"""Request 06: write the action scripts of the two Emoji tool animations.

    python make_scripts.py            # writes party.txt and rain.txt next to this file

The scripts are plain Makapix Editor DSL. Build each one with the engine's CLI:

    mkpx run party.txt save:emoji-party.mkpx
    mkpx run rain.txt  save:emoji-rain.mkpx

Every emoji is one `SpriteStamp` (ADR 0059): the same verb the Emoji tool commits, carrying the
real bundled sprite read from app/assets/emoji. Backdrops are rectangle selections filled with
one color. Each frame is a stack of named layers, and a layer with nothing on it is left out.
"""
import json
import os
import random

W = 128
HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "..", "..", "app", "assets", "emoji")


def load_emoji():
    """id -> (w, h, hex) from the app's emoji pack."""
    bin_ = open(os.path.join(ASSETS, "emoji.bin"), "rb").read()
    ids = json.load(open(os.path.join(ASSETS, "emoji.json"), encoding="utf-8"))["emoji"]
    assert bin_[:4] == b"MKEM" and bin_[4] == 1
    out, at = {}, 8
    for i in ids:
        w, h = bin_[at], bin_[at + 1]
        # Keyed without the variation selector U+FE0F, so '2601' finds '2601 FE0F'.
        out[' '.join(c for c in i.split() if c != 'FE0F')] = (w, h, bin_[at + 2:at + 2 + w * h * 4].hex())
        at += 2 + w * h * 4
    return out


EMOJI = load_emoji()


class L(list):
    """One layer: a list of drawing operations."""

    def rect(self, x0, y0, x1, y1, c):
        x0, y0, x1, y1 = max(0, x0), max(0, y0), min(W - 1, x1), min(W - 1, y1)
        if x0 <= x1 and y0 <= y1:
            self.append(("rect", x0, y0, x1, y1, c))
        return self

    def emoji(self, eid, cx, bottom, scale=1):
        """Stamp emoji `eid` centered on column cx with its feet on row `bottom`."""
        w, h, _ = EMOJI[eid]
        x, y = int(cx - w * scale / 2), int(bottom - h * scale + 1)
        if y < W and y + h * scale > 0:
            self.append(("emoji", eid, x, y, scale))
        return self


def write_script(title, frames):
    """frames: list of (duration_ms, [(layer name, L), ...]) bottom layer first."""
    out = []
    total = sum(d for d, _ in frames)
    out.append(f"# Request 06, {title}: written by make_scripts.py. {len(frames)} frames, {total} ms loop.")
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
            for op in layer:
                if op[0] == "rect":
                    _, x0, y0, x1, y1, c = op
                    out.append(f"SelectTool(SelectRect); Stroke([({x0},{y0}),({x1},{y1})]); "
                               f"SetPrimaryColor({c}FF); FillSelection(); SelectNone()")
                else:
                    _, eid, x, y, scale = op
                    w, h, hx = EMOJI[eid]
                    out.append(f"SpriteStamp({x},{y},{scale},{w},{h},{hx})")
    return "\n".join(out) + "\n"


def ramp(layer, y0, y1, top, bottom):
    """A smooth vertical gradient: one color per pixel row."""
    ta, tb = [int(top[i:i + 2], 16) for i in (1, 3, 5)], [int(bottom[i:i + 2], 16) for i in (1, 3, 5)]
    for y in range(y0, y1 + 1):
        k = (y - y0) / max(1, y1 - y0)
        layer.rect(0, y, W - 1, y, "#%02X%02X%02X" % tuple(round(a + (b - a) * k) for a, b in zip(ta, tb)))


def pixels(layer, pix):
    """Write a {(x, y): color} map as horizontal runs."""
    for y in sorted({q[1] for q in pix}):
        xs = sorted(x for (x, yy) in pix if yy == y)
        s = xs[0]
        for i, x in enumerate(xs):
            last = i + 1 == len(xs)
            if last or xs[i + 1] != x + 1 or pix[(xs[i + 1], y)] != pix[(s, y)]:
                layer.rect(s, y, x, y, pix[(s, y)])
                if not last:
                    s = xs[i + 1]


def bands(layer, y0, y1, colors):
    """A vertical gradient as equal bands."""
    n = len(colors)
    for i, c in enumerate(colors):
        a = y0 + (y1 - y0 + 1) * i // n
        b = y0 + (y1 - y0 + 1) * (i + 1) // n - 1
        layer.rect(0, a, W - 1, b, c)


def have(*ids):
    """The first of `ids` the pack holds."""
    for i in ids:
        if i in EMOJI:
            return i
    raise SystemExit(f"none of {ids} is in the pack")


# ---------------------------------------------------------------------------------------------
# 1. The party: a night scene builds itself one emoji at a time, then the party loops


def party():
    rng = random.Random(6)
    G = 104  # the ground line
    sky = L()
    bands(sky, 0, G, ["#0B1030", "#101844", "#172257", "#1E2C6B", "#27387F", "#324692"])
    ground = L()
    ground.rect(0, G + 1, W - 1, W - 1, "#1F5B3A")
    ground.rect(0, G + 1, W - 1, G + 2, "#2F8050")
    for _ in range(26):
        x, y = rng.randrange(W), rng.randrange(G + 5, W)
        ground.rect(x, y, x + 1, y, "#184A2F")
    dots = L()
    for _ in range(34):
        x, y = rng.randrange(W), rng.randrange(0, 70)
        dots.rect(x, y, x, y, rng.choice(["#FFFFFF", "#C9D4FF", "#FFE9A8"]))

    moon = have("1F319", "1F31D", "1F315")
    star = have("2B50", "1F31F")
    # (layer, emoji, center x, bottom y, scale), in the order they pop in.
    cast = [
        ("Sky lights", moon, 104, 34, 3),
        ("Sky lights", star, 20, 20, 1),
        ("Sky lights", have("1F31F", "2B50"), 48, 34, 1),
        ("Sky lights", have("2728", "2B50"), 76, 16, 1),
        ("Scenery", have("1F3E0", "1F3E1"), 30, G, 5),
        ("Scenery", have("1F333", "1F332"), 104, G, 5),
        ("Scenery", have("1F332", "1F333"), 78, G, 3),
        ("Scenery", have("1F3EE", "1F4A1"), 58, G - 22, 2),
        ("Party", have("1F382", "1F370"), 64, G + 6, 2),
        ("Party", have("1F973", "1F600"), 46, G + 10, 2),
        ("Party", have("1F483", "1F57A"), 82, G + 10, 2),
        ("Party", have("1F436", "1F415"), 18, G + 16, 2),
        ("Party", have("1F431", "1F408"), 110, G + 16, 2),
        ("Party", have("1F57A", "1F483"), 28, G + 4, 2),
        ("Party", have("1F3B8", "1F3B5"), 98, G + 2, 2),
        ("Party", have("1F355", "1F354"), 64, G + 22, 2),
        ("Party", have("1F438", "1F430"), 86, G + 22, 2),
        ("Party", have("1F47B", "1F47D"), 42, G + 22, 2),
    ]
    order = ["Sky lights", "Scenery", "Party"]

    def scene(n, bob=0, pop=None):
        """The first n cast members. `pop` is the index of one shown a size smaller (popping in)."""
        layers = {k: L() for k in order}
        for i, (lay, eid, cx, bot, sc) in enumerate(cast[:n]):
            s = sc - 1 if i == pop and sc > 1 else sc
            dy = 0
            if lay == "Party" and bob and i != pop:
                dy = -2 if (i + bob) % 2 == 0 else 0
            layers[lay].emoji(eid, cx, bot + dy, s)
        return [(k, layers[k]) for k in order]

    frames = [(500, [("Sky", sky), ("Stars", dots), ("Ground", ground)])]
    for n in range(1, len(cast) + 1):
        base = [("Sky", sky), ("Stars", dots), ("Ground", ground)]
        frames.append((90, base[:2] + scene(n, pop=n - 1)[:1] + [base[2]] + scene(n, pop=n - 1)[1:]))
        frames.append((230, base[:2] + scene(n)[:1] + [base[2]] + scene(n)[1:]))

    # The loop: fireworks burst in turn, balloons rise, notes drift, and the crowd bobs.
    # The set draws its firework emoji on an opaque black tile, so the bursts are the transparent
    # ones: party popper, sparkles, confetti ball, glowing star.
    fw = [have("1F389"), have("2728"), have("1F38A", "1F389"), have("1F31F", "2B50")]
    balloon, note = have("1F388"), have("1F3B5", "1F3B6")
    bursts = [(22, 52), (66, 44), (44, 62), (88, 58)]
    LOOP = 24
    for t in range(LOOP):
        fx = L()
        k = t // 6
        cx, bot = bursts[k]
        phase = t % 6
        fx.emoji(fw[k % len(fw)], cx, bot + (4 - phase if phase < 2 else 0), 1 + min(phase, 3))
        if phase >= 4:  # the previous burst lingers small
            pcx, pbot = bursts[(k + 1) % 4]
            fx.emoji(have("2728", "2B50"), pcx, pbot - 8, 1)
        air = L()
        for j, bx in enumerate((12, 56, 120)):
            by = G - ((t * 4 + j * 37) % (G + 20))
            air.emoji(balloon, bx + (1 if (t + j) % 4 < 2 else -1), by, 2)
        for j, nx in enumerate((92, 104)):
            ny = G - 14 - ((t * 2 + j * 13) % 30)
            air.emoji(note, nx + (t + j * 3) % 5, ny, 1)
        s = scene(len(cast), bob=1 + (t // 3) % 2)
        frames.append((90, [("Sky", sky), ("Stars", dots), s[0], ("Fireworks", fx), ("Ground", ground), s[1], s[2],
                            ("Balloons", air)]))
    return frames


# ---------------------------------------------------------------------------------------------
# 2. The rain: emoji fall from the clouds and pile up, then the pile drops away


def rain():
    rng = random.Random(60)
    sky = L()
    ramp(sky, 0, W - 1, "#34446F", "#A3BCE6")
    COLS, CW = 6, 21
    pool = ["1F600", "1F60D", "1F60E", "1F973", "1F47B", "1F916", "1F47D", "1F436", "1F431", "1F98A", "1F43C", "1F438",
            "1F419", "1F98B", "1F422", "1F984", "1F34E", "1F34C", "1F349", "1F353", "1F355", "1F354", "1F369", "1F36A",
            "1F680", "1F697", "26F5", "1F308", "2B50", "1F525", "26BD", "1F3B8", "1F3AE", "1F3A8", "1F451", "1F48E",
            "1F4A1", "1F381", "2764", "1F49C", "1F340", "1F33B", "1F344", "1F335", "1F52E", "1F9E9", "1F941", "1F3B2"]
    pool = [e for e in pool if e in EMOJI]
    rng.shuffle(pool)
    SCALE, SPEED, EVERY = 2, 7, 3
    floor = [W - 1] * COLS  # the row the next emoji in each column lands on
    drops = []  # (emoji, column, spawn frame, landing bottom)
    f, last = 0, -1
    for eid in pool:
        open_cols = [c for c in range(COLS) if floor[c] - EMOJI[eid][1] * SCALE > 34 and c != last]
        if not open_cols:
            break
        c = min(open_cols, key=lambda k: (-floor[k], rng.random())) if rng.random() < 0.6 else rng.choice(open_cols)
        drops.append((eid, c, f, floor[c]))
        floor[c] -= EMOJI[eid][1] * SCALE + 1
        last = c
        f += EVERY
    START = 24  # falling starts behind the cloud

    def bottom_at(d, t):
        eid, c, spawn, land = d
        if t < spawn:
            return None
        return min(land, START + (t - spawn) * SPEED)

    end = max(d[2] + (d[3] - START) // SPEED + 2 for d in drops)
    frames = []

    # One long rain cloud: big puffs along the top, smaller ones hanging under, each shaded as
    # its own ball so the lobes read. Later puffs sit in front of earlier ones.
    PUFFS = [(14, 17, 7), (112, 17, 8), (28, 13, 10), (98, 13, 10), (46, 11, 11), (80, 10, 12), (63, 12, 11),
             (20, 21, 6), (36, 22, 7), (54, 22, 7), (72, 22, 7), (90, 22, 7), (106, 21, 6)]

    def clouds(t):
        sway = (0, 1, 1, 0, 0, -1, -1, 0)[(t // 5) % 8]
        front = {}
        for j, (cx, cy, r) in enumerate(PUFFS):
            cx += sway
            cy += 1 if (t // 7 + j) % 5 == 0 else 0  # the puffs breathe, one at a time
            for y in range(cy - r, cy + r + 1):
                for x in range(cx - r, cx + r + 1):
                    if (x - cx) ** 2 + (y - cy) ** 2 <= r * r + r:
                        front[(x, y)] = (y - cy) / r
        pix = {}
        for (x, y), k in front.items():
            if not (0 <= x < W and y >= 0):
                continue
            c = "#FFFFFF" if k < -0.35 else "#EEF2F9" if k < 0.3 else "#D5DDEC" if k < 0.7 else "#BAC6DB"
            if (x, y + 1) not in front:
                c = "#93A2BD"
            elif (x, y - 1) not in front:
                c = "#FFFFFF"
            pix[(x, y)] = c
        cl = L()
        pixels(cl, pix)
        return cl

    for t in range(end + 1):
        falling, pile = L(), L()
        for d in drops:
            b = bottom_at(d, t)
            if b is None:
                continue
            cx = d[1] * CW + CW // 2 + 1
            (pile if b >= d[3] else falling).emoji(d[0], cx, b, SCALE)
        frames.append((70, [("Sky", sky), ("Pile", pile), ("Falling", falling), ("Clouds", clouds(t))]))
    hold = frames[-1]
    frames[-1] = (900, hold[1])
    # The pile drops out of the canvas, faster each frame, and the loop starts over.
    for k in range(1, 9):
        pile = L()
        for d in drops:
            cx = d[1] * CW + CW // 2 + 1
            pile.emoji(d[0], cx, d[3] + k * k * 2, SCALE)
        frames.append((70, [("Sky", sky), ("Pile", pile), ("Clouds", clouds(end + k))]))
    frames.append((300, [("Sky", sky), ("Clouds", clouds(0))]))
    return frames


if __name__ == "__main__":
    for name, title, build in (("party", "emoji-party", party), ("rain", "emoji-rain", rain)):
        frames = build()
        with open(os.path.join(HERE, name + ".txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(write_script(title, frames))
        print(f"{name}.txt: {len(frames)} frames, {sum(d for d, _ in frames)} ms")
