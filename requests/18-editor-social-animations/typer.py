"""Request 18, animation 5: the Text tool. A line is typed letter by letter, restyled through six
of the app's bundled fonts, then deleted again."""
from common import DIM, LINE, PANEL, SKY, TEXT, background, caption, checker, title
from kit import Px, font

MS = 100
WORDS = "Type in pixels"
FONTS = [  # file, the name the app shows, ink color
    ("latin_pixellari", "Pixellari", "#2A1B3D"),
    ("latin_monogram", "Monogram", "#E0457B"),
    ("latin_terminal_16", "Terminal", "#1F7A4C"),
    ("vexed_arcade_cabinet", "Arcade Cabinet", "#C4541A"),
    ("latin_kirsch", "Kirsch", "#3A4FC8"),
    ("latin_tiny5", "Tiny5", "#6B3FA0"),
]
X0, Y0, X1, Y1 = 6, 28, 121, 84
TYPE, SHOW, DELETE = 2, 9, 1
N = len(WORDS) * TYPE + 4 + (len(FONTS) - 1) * SHOW + 6 + len(WORDS) * DELETE + 4


def line(fname, s, color, scale):
    """The words as one layer, centered in the canvas, plus where the caret stands."""
    f = font(fname)
    full, _ = f.layout(WORDS)
    fx0, fx1 = min(p[0] for p in full), max(p[0] for p in full)
    fy0, fy1 = min(p[1] for p in full), max(p[1] for p in full)
    w, h = (fx1 - fx0 + 1) * scale, (fy1 - fy0 + 1) * scale
    left, top = (X0 + X1 + 1 - w) // 2, (Y0 + Y1 + 1 - h) // 2
    on, adv = f.layout(s) if s else (set(), 0)
    pts = {(left + (x - fx0) * scale + i, top + (y - fy0) * scale + j)
           for x, y in on for i in range(scale) for j in range(scale)}
    p = Px()
    if pts:
        p.stamps.append((color, pts))
    cx = left + (adv - fx0) * scale + (scale if s else 0)
    return p, (cx, top - scale, top + h + scale - 1)


def scale_of(fname):
    f = font(fname)
    x0, _, x1, _ = f.ink(WORDS)
    return max(1, min(3, (X1 - X0 - 8) // (x1 - x0 + 1)))


def frames():
    plan = []       # (font index, letters shown, caret on)
    for n in range(1, len(WORDS) + 1):
        plan += [(0, n, True)] * TYPE
    plan += [(0, len(WORDS), k % 2 == 0) for k in range(4)]
    for i in range(1, len(FONTS)):
        plan += [(i, len(WORDS), k < 2 or k % 4 < 2) for k in range(SHOW)]
    plan += [(len(FONTS) - 1, len(WORDS), k % 2 == 0) for k in range(6)]
    for n in range(len(WORDS) - 1, -1, -1):
        plan += [(len(FONTS) - 1, n, True)] * DELETE
    plan += [(0, 0, k % 2 == 0) for k in range(4)]
    assert len(plan) == N, (len(plan), N)
    out = []
    for i, n, caret_on in plan:
        fname, shown, color = FONTS[i]
        sc = scale_of(fname)
        canvas = checker(Px().border(X0 - 1, Y0 - 1, X1 + 1, Y1 + 1, LINE), X0, Y0, X1, Y1, 4)
        words, (cx, cy0, cy1) = line(fname, WORDS[:n], color, sc)
        caret = Px()
        if caret_on:
            caret.rect(cx, cy0, cx + max(0, sc - 1), cy1, "#4080C0")
        chip = Px().rrect(10, 91, 117, 105, PANEL, 2)
        chip.text("latin_tiny5", "FONT", 15, 96, DIM)
        chip.text("latin_pixoid_sans", shown, 113, 94, TEXT, align="right")
        for k in range(len(FONTS)):                              # which of the six
            chip.rect(47 + k * 6, 108, 50 + k * 6, 109, SKY if k == i else LINE)
        out.append((MS, [
            ("Background", background()), ("Canvas", canvas), ("Text", words), ("Caret", caret),
            ("Font picker", chip), ("Title", title()), ("Caption", caption("Pixel fonts built in")),
        ]))
    return out
