"""Request 15, animation 2: the tool parade. Seven tools march over a floor of palette swatches,
each carrying a small canvas that shows its trick. Seamless: 84 frames, every cycle divides it."""
import math

from kit import Px, mix
from parts import BAR, BG, CHECK_A, CHECK_B, INK, PANEL, TEXT, checker, icon

MS = 100
N = 84
STEP = 4            # pixels a frame
GAP = 48            # between tools
CYCLE = 12          # frames of one trick

TOOLS = [  # name, accent
    ("Pencil", "#FFD23F"),
    ("Eraser", "#FF7FA8"),
    ("Bucket", "#4FA8E8"),
    ("Gradient", "#FFB36B"),
    ("Select", "#F2F2F6"),
    ("Mirror", "#9B6BFF"),
    ("Text", "#6FE08A"),
]
FLOOR = ["#E0457B", "#FF8A1F", "#FFD23F", "#5FCF6A", "#4FD6E8", "#4FA8E8", "#9B6BFF", "#FF7FA8"]
FLOOR_Y = 100
BODY_Y = 72
SIGN = 20           # the carried canvas, in pixels


def tool_x(i, f):
    return (i * GAP + f * STEP) % (GAP * len(TOOLS)) - 44


def trick(p, name, t, x, y):
    """Paint the 20 x 20 canvas of tool `name` at trick phase t (0..11) with its corner at (x, y)."""
    def put(i, j, c):
        if 0 <= i < SIGN and 0 <= j < SIGN:
            p.put(x + i, y + j, c)

    if name == "Pencil":
        path = []
        pts = [(2, 15), (6, 5), (10, 14), (14, 4), (17, 12)]
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            n = max(abs(bx - ax), abs(by - ay))
            path += [(round(ax + (bx - ax) * k / n), round(ay + (by - ay) * k / n)) for k in range(n)]
        path.append(pts[-1])
        for i, j in path[:round(len(path) * min(1, (t + 1) / 10))]:
            put(i, j, INK)
            put(i, j + 1, INK)
    elif name == "Eraser":
        gone = t * 2
        for j in range(2, 18):
            for i in range(2, 18):
                if j - 2 >= gone:
                    put(i, j, "#FF7FA8" if (i + j) // 3 % 2 else "#E0457B")
    elif name == "Bucket":
        reach = (t - 2) * 2.6
        for j in range(SIGN):
            for i in range(SIGN):
                d = math.hypot(i - 9.5, j - 9.5)
                if 7.2 < d <= 8.6:
                    put(i, j, INK)
                elif d <= 7.2 and math.hypot(i - 6, j - 12) <= reach:
                    put(i, j, "#4FA8E8")
    elif name == "Gradient":
        a = 2 * math.pi * t / CYCLE
        for j in range(1, 19):
            for i in range(1, 19):
                k = ((i - 9.5) * math.cos(a) + (j - 9.5) * math.sin(a)) / 12 + 0.5
                band = max(0, min(5, int(k * 6)))
                put(i, j, mix("#E0457B", "#FFE08A", band / 5))
    elif name == "Select":
        heart = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."]
        for j, row in enumerate(heart):
            for i, ch in enumerate(row):
                if ch == "X":
                    put(7 + i, 7 + j, "#E0457B")
        x0, y0, x1, y1 = 3, 3, 16, 16
        for i in range(x0, x1 + 1):
            for j in (y0, y1):
                put(i, j, INK if (i + j + t) % 4 < 2 else "#FFFFFF")
        for j in range(y0, y1 + 1):
            for i in (x0, x1):
                put(i, j, INK if (i + j + t) % 4 < 2 else "#FFFFFF")
    elif name == "Mirror":
        for j in range(0, SIGN, 2):
            put(9, j, "#9B6BFF")
            put(10, j, "#9B6BFF")
        wing = [(1, 9), (2, 8), (3, 6), (4, 5), (5, 4), (6, 4), (7, 5), (7, 7), (6, 9), (7, 10), (7, 12),
                (6, 14), (5, 15), (4, 15), (3, 14), (2, 12), (1, 10)]
        for dx, dy in wing[:round(len(wing) * min(1, (t + 1) / 10))]:
            put(8 - dx, 1 + dy, INK)
            put(11 + dx, 1 + dy, INK)
    elif name == "Text":
        word = "Abc"[:t // 3]
        w = 0
        if word:
            from kit import text_width
            w = text_width("latin_pixoid_sans", word)
            p.text("latin_pixoid_sans", word, x + 2, y + 6, INK)
        if t % 2 == 0:
            for j in range(5, 15):
                put(2 + w + (1 if word else 0), j, "#4080C0")


def frames():
    out = []
    for f in range(N):
        back = Px()
        back.rect(0, 0, 127, 127, BG)
        for g in range(0, 128, 8):
            back.rect(g, 34, g, FLOOR_Y - 1, BAR)
            if 34 <= g < FLOOR_Y:
                back.rect(0, g, 127, g, BAR)
        back.rect(0, 0, 127, 33, BAR)
        back.rect(0, 33, 127, 33, PANEL)

        head = Px().text("latin_pixellari", "Makapix Editor", 64, 4, TEXT, align="center", shadow=(1, 1, "#4080C0"))

        xs = [tool_x(i, f) for i in range(len(TOOLS))]
        lead = min(range(len(TOOLS)), key=lambda i: abs(xs[i] + 10 - 64))
        name = Px().text("latin_pixoid_sans", TOOLS[lead][0], 64, 21, TOOLS[lead][1], align="center")

        floor = Px()
        glow = Px()
        floor.rect(0, FLOOR_Y, 127, FLOOR_Y, "#101014")
        for k in range(8):
            c = FLOOR[k]
            floor.rect(k * 16, FLOOR_Y + 1, k * 16 + 14, FLOOR_Y + 14, mix(c, BG, 0.55))
            floor.rect(k * 16, FLOOR_Y + 16, k * 16 + 14, 127, mix(c, BG, 0.8))
            if any(k * 16 <= x + 10 < k * 16 + 16 for x in xs):
                glow.rect(k * 16, FLOOR_Y + 1, k * 16 + 14, FLOOR_Y + 14, c)
                glow.rect(k * 16, FLOOR_Y + 1, k * 16 + 14, FLOOR_Y + 2, mix(c, "#FFFFFF", 0.5))
                glow.rect(k * 16, FLOOR_Y + 16, k * 16 + 14, 127, mix(c, BG, 0.6))

        stack = [("Backdrop", back), ("Heading", head), ("Tool name", name), ("Floor", floor), ("Lit swatches", glow)]
        for i, (tname, accent) in enumerate(TOOLS):
            x = xs[i]
            if x <= -26 or x >= 130:
                continue
            step = (f + i) % 4
            bob = 1 if step in (1, 3) else 0
            sign = Px()
            sx, sy = x - 1, BODY_Y - 31 + bob
            sign.rrect(sx, sy, sx + SIGN + 3, sy + SIGN + 3, TEXT)
            for j in range(SIGN):
                for ii in range(SIGN):
                    sign.put(sx + 2 + ii, sy + 2 + j, CHECK_A if (ii // 5 + j // 5) % 2 else CHECK_B)
            trick(sign, tname, (f + i * 5) % CYCLE, sx + 2, sy + 2)
            sign.rect(x + 9, sy + SIGN + 4, x + 10, BODY_Y + bob, "#B8B8C4")
            body = Px()
            # legs: two, swinging
            lx = [(-1, 1), (0, 0), (1, -1), (0, 0)][step]
            for leg, dx in ((0, lx[0]), (1, lx[1])):
                bx = x + 5 + leg * 8 + dx * 2
                lift = 1 if (dx > 0) else 0
                body.rect(bx, BODY_Y + 19 + bob, bx + 1, FLOOR_Y - 3 - lift, TEXT)
                body.rect(bx - 1, FLOOR_Y - 2 - lift, bx + 3, FLOOR_Y - 1 - lift, accent)
            plate = Px()
            icon(plate, tname, x, BODY_Y + bob, 2)
            for (px, py), c in plate.items():
                body.put(px, py, c)
            stack.append((tname + " canvas", sign))
            stack.append((tname, body))
        out.append((MS, stack))
    return out
