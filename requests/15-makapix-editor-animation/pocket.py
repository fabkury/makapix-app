"""Request 15, animation 3: the pocket studio. A hand holds a phone running the editor; what is
drawn on its small canvas grows out into the world (a flower, a butterfly, stars), then folds
back in. 72 frames; the last frame leads into the first."""
import math
import random

from kit import Px, mix
from parts import BAR, BG, BLUE, DIM, LINE, TEXT, checker, ease

MS = 110
N = 72

# the phone
PX0, PY0, PX1, PY1 = 42, 58, 85, 124
SX0, SY0, SX1, SY1 = 45, 62, 82, 120          # screen
CX0, CY0 = 48, 67                             # the 32 x 32 canvas on the screen
SKIN, SKIN_D = "#F2B58A", "#D6946A"
STEM, LEAF = "#3FAF5A", "#6FE08A"
PETAL, PETAL_D, HEART = "#FF7FA8", "#E0457B", "#FFD23F"

BFLY = {
    0: ["B..B.....B..B", "BBBBB.K.BBBBB", "BCCBBBKBBBCCB", "BBCCBBKBBCCBB", ".BBBBBKBBBBB.", "..BBB.K.BBB..", ".BB.B...B.BB."],
    1: ["....B...B....", "...BBBKBBB...", "...BCBKBCB...", "...BCBKBCB...", "...BBBKBBB...", "....BBKBB....", "....B...B...."],
}
BFLY_COL = {"B": "#4FD6E8", "C": "#FFFFFF", "K": "#2A1B3D"}
SMALL_BFLY = ["B.K.B", "BBKBB", ".BKB."]


def bezier(p, k):
    a = [(p[i][0] + (p[i + 1][0] - p[i][0]) * k, p[i][1] + (p[i + 1][1] - p[i][1]) * k) for i in range(3)]
    b = [(a[i][0] + (a[i + 1][0] - a[i][0]) * k, a[i][1] + (a[i + 1][1] - a[i][1]) * k) for i in range(2)]
    return b[0][0] + (b[1][0] - b[0][0]) * k, b[0][1] + (b[1][1] - b[0][1]) * k


STEM_PATH = [(64, 60), (67, 55), (61, 51), (64, 46)]
FLOWER_AT = (64, 38)
HOME = (CX0 + 23, CY0 + 10)       # where the butterfly is drawn on the small canvas
PERCH = (98, 44)

random.seed(15)
STARS = [(random.randrange(6, 122), random.randrange(22, 56)) for _ in range(40)]
STARS = [s for s in STARS if not (48 <= s[0] <= 80 and s[1] >= 24) and abs(s[0] - 98) > 12][:9]


def span(f, a, b):
    """0 before frame a, 1 from frame b on."""
    return max(0.0, min(1.0, (f - a) / (b - a)))


def frames():
    out = []
    for f in range(N):
        # how far each thing is out, 0..1, with the fold at the end
        on_canvas = span(f, 1, 9) * (1 - span(f, 65, 70))
        stem = ease(span(f, 9, 17)) * (1 - ease(span(f, 60, 66)))
        bloom = ease(span(f, 17, 23)) * (1 - ease(span(f, 57, 61)))
        drawn = span(f, 20, 24)                       # the butterfly on the small canvas
        fly = ease(span(f, 25, 33))                   # ... on its way out
        back = ease(span(f, 56, 63))                  # ... and home again
        words = span(f, 31, 35) * (1 - span(f, 54, 58))
        glow = ease(span(f, 10, 30)) * (1 - ease(span(f, 56, 68)))

        sky = Px()
        top, low = mix("#0C0A22", "#241A5C", glow), mix("#141032", "#5A2E7A", glow)
        for band in range(8):
            sky.rect(0, band * 16, 127, band * 16 + 15, mix(top, low, band / 7))

        stars = Px()
        for i, (sx, sy) in enumerate(STARS):
            born = 24 + i * 1.5
            if born <= f < 56 + i * 0.7:
                tw = (f + i * 3) % 6
                c = "#FFFFFF" if tw < 3 else "#FFE08A"
                stars.put(sx, sy, c)
                if tw in (1, 2) or f - born < 1:
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        stars.put(sx + dx, sy + dy, "#FFE08A")

        head = Px()
        if words > 0:
            head.text("latin_pixellari", "Makapix Editor", 64, 3, mix(top, "#FFFFFF", words), align="center",
                      shadow=(1, 1, mix(top, "#E0457B", words)))
        if words >= 1:
            head.text("vexed_everyday_slight", "a studio in your pocket", 64, 20, "#FFE08A", align="center")

        # the hand behind the phone: palm and four fingers
        hand = Px()
        hand.rrect(34, 104, 96, 127, SKIN, 2)
        hand.rect(34, 120, 96, 127, SKIN_D)
        for fy in (72, 83, 94, 105):
            hand.rrect(82, fy, 91, fy + 8, SKIN, 2)
            hand.rect(84, fy + 8, 91, fy + 8, SKIN_D)

        phone = Px()
        phone.rrect(PX0, PY0, PX1, PY1, "#0B0B10", 2)
        phone.rect(PX0, PY0 + 2, PX0, PY1 - 2, LINE).rect(PX1, PY0 + 2, PX1, PY1 - 2, LINE)
        phone.rect(PX0 + 2, PY0, PX1 - 2, PY0, LINE)
        phone.rect(60, PY0 + 2, 67, PY0 + 2, LINE)

        screen = Px()
        screen.rect(SX0, SY0, SX1, SY1, BG)
        screen.rect(SX0, SY0, SX1, SY0 + 3, BAR)
        screen.rect(SX0 + 2, SY0 + 1, SX0 + 12, SY0 + 2, DIM)
        checker(screen, CX0, CY0, CX0 + 31, CY0 + 31, 4)
        screen.rect(SX0, CY0 + 34, SX1, SY1, BAR)
        swatches = [STEM, LEAF, PETAL, HEART, "#4FD6E8", "#FFFFFF"]
        active = 0 if f < 17 else 2 if f < 20 else 4 if f < 26 else 5
        for i, c in enumerate(swatches):
            screen.rect(CX0 + 1 + i * 5, CY0 + 37, CX0 + 4 + i * 5, CY0 + 40, c)
        screen.border(CX0 + active * 5, CY0 + 36, CX0 + 5 + active * 5, CY0 + 41, TEXT)
        for i in range(5):
            x0 = CX0 + 1 + i * 6
            screen.rrect(x0, CY0 + 45, x0 + 4, CY0 + 49, BLUE if i == 0 else DIM)

        small = Px()   # the drawing on the phone's canvas
        tip = None
        h = round(31 * on_canvas)
        if h > 0:
            small.rect(CX0 + 15, CY0 + 32 - h, CX0 + 16, CY0 + 31, STEM)
            if h > 12:
                small.rect(CX0 + 17, CY0 + 20, CX0 + 19, CY0 + 21, LEAF)
            if h > 20:
                small.rect(CX0 + 12, CY0 + 12, CX0 + 14, CY0 + 13, LEAF)
            tip = (CX0 + 16, CY0 + 32 - h)
        if 0 < drawn and fly == 0:
            rows = round(3 * drawn)
            small.art(HOME[0] - 2, HOME[1] - 1, SMALL_BFLY[:rows], BFLY_COL)
            tip = (HOME[0] + 2, HOME[1] - 1 + rows)
        if back >= 1 and f < 66:
            small.art(HOME[0] - 2, HOME[1] - 1, SMALL_BFLY, BFLY_COL)

        # the world: stem, leaves, flower
        plant = Px()
        leaves = Px()
        flower = Px()
        sway = math.sin(2 * math.pi * f / 18) * 1.5 * bloom
        if stem > 0:
            steps = 60
            for i in range(round(steps * stem) + 1):
                k = i / steps
                x, y = bezier(STEM_PATH, k)
                x += sway * k * k
                plant.rect(round(x), round(y), round(x) + 1, round(y) + 1, STEM)
            for at, side in ((0.3, 1), (0.6, -1)):
                grown = span(stem, at, at + 0.25)
                if grown > 0:
                    x, y = bezier(STEM_PATH, at)
                    x += sway * at * at
                    n = round(6 * grown)
                    for j in range(n):
                        w = 1 if j in (0, 5) else 2
                        for q in range(-w + 1, w):
                            leaves.put(round(x) + side * (2 + j), round(y) - j // 2 + q, LEAF if q <= 0 else STEM)
        if bloom > 0:
            cx, cy = FLOWER_AT[0] + sway, FLOWER_AT[1] + (1 - bloom) * 6
            r = 6.5 * bloom
            for i in range(6):
                a = 2 * math.pi * i / 6 + math.pi / 6
                flower.disc(cx + math.cos(a) * r, cy + math.sin(a) * r, 1 + 3.2 * bloom, PETAL if i % 2 else PETAL_D)
            flower.disc(cx, cy, 0.8 + 2.8 * bloom, HEART)
            if bloom >= 1:
                flower.put(round(cx) - 1, round(cy) - 1, "#FFFFFF")

        # the butterfly in the world
        bfly = Px()
        if fly > 0 and back < 1:
            orbit = (PERCH[0] + math.sin(2 * math.pi * f / 24) * 13, PERCH[1] + math.sin(4 * math.pi * f / 24) * 6)
            k = fly * (1 - back)
            bx = HOME[0] + (orbit[0] - HOME[0]) * k
            by = HOME[1] + (orbit[1] - HOME[1]) * k - math.sin(math.pi * k) * 10
            if k < 0.2:
                bfly.art(round(bx) - 2, round(by) - 1, SMALL_BFLY, BFLY_COL)
            else:
                bfly.art(round(bx) - 6, round(by) - 3, BFLY[f % 2], BFLY_COL)

        # the thumb, in front, and the drawing dot
        thumb = Px()
        thumb.rrect(34, 96, 49, 107, SKIN, 3)
        thumb.rrect(38, 104, 47, 124, SKIN, 2)
        thumb.rect(44, 98, 47, 102, "#FFD9BF")
        thumb.rect(36, 106, 37, 110, SKIN_D)
        dot = Px()
        if tip and (f < 9 or 20 <= f < 25):
            dot.ring(tip[0], tip[1], 2.2, "#FFFFFF")

        out.append((MS, [("Sky", sky), ("Stars", stars), ("Words", head), ("Hand", hand), ("Phone", phone),
                         ("Screen", screen), ("Small drawing", small), ("Touch", dot), ("Stem", plant),
                         ("Leaves", leaves), ("Flower", flower), ("Butterfly", bfly), ("Thumb", thumb)]))
    return out
