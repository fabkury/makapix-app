"""Request 15, animation 1: a drawing draws itself. A miniature of the editor screen; a pointer
picks tools and colors, draws a chick, adds a second frame, plays it, and undoes it all."""
import copy
import math

from kit import Px
from parts import BAR, BG, BLUE, DIM, LINE, PANEL, SKY, TEXT, checker, icon, pointer

MS = 120
CX, CY, Z = 32, 13, 4          # the canvas on screen: 16 x 16 sprite pixels at 4x
STRIP_Y = 78
OPT_Y, PAL_Y, TOOL_Y = 98, 107, 116

PALETTE = ["#2A1B3D", "#FFD23F", "#FF8A1F", "#E8A21A", "#FFFFFF", "#E0457B",
           "#5FCF6A", "#4FA8E8", "#9B6BFF", "#8A5A3A", "#6FE0D8", "#101014"]
K, Y, O, S = 0, 1, 2, 3
TOOLS = ["Pencil", "Eraser", "Bucket", "Gradient", "Select", "Move", "Mirror", "Text"]

CHICK = [
    "................",
    "................",
    ".....KKKKKK.....",
    "....KYYYYYYK....",
    "...KYYYYYYYYK...",
    "...KYYYYYEYYK...",
    "...KYYYYYYYYKOO.",
    "...KYYYYYYYYKOOO",
    "..KKYYYYYYYYK...",
    ".KYYSYYYYYYYK...",
    ".KYYYSSYYYYYK...",
    ".KYYYYYYYYYYK...",
    "..KYYYYYYYYK....",
    "...KKKKKKKK.....",
    "....O....O......",
    "...OO...OO......",
]


def cells(ch):
    return [(x, y) for y, row in enumerate(CHICK) for x, c in enumerate(row) if c == ch]


def swatch_xy(i):
    return 5 + i * 10 + 4, PAL_Y + 4


def tool_xy(name):
    return TOOLS.index(name) * 16 + 8, TOOL_Y + 6


def canvas_xy(sx, sy):
    return CX + sx * Z + 2, CY + sy * Z + 2


PLUS_XY = (53, STRIP_Y + 9)
PLAY_XY = (115, STRIP_Y + 9)
UNDO_XY = (108, 5)
REST = (100, 60)


class State:
    def __init__(self):
        self.frames = [{}]      # each: {(x, y): palette index}
        self.cur = 0
        self.tool = "Move"
        self.color = S
        self.ptr = REST
        self.down = False
        self.playing = False
        self.undo = False


def render(s):
    app = Px()
    app.rect(0, 0, 127, 127, BG)
    app.rect(0, 0, 127, 10, BAR)
    app.rect(0, STRIP_Y - 2, 127, 127, BAR)
    app.rect(0, STRIP_Y - 2, 127, STRIP_Y - 2, LINE)
    app.rect(0, OPT_Y - 1, 127, OPT_Y - 1, LINE)
    app.border(CX - 1, CY - 1, CX + 64, CY + 64, LINE)
    # undo and redo in the top bar
    for bx, flip in ((104, False), (116, True)):
        arrow = ["..W....", ".WW....", "WWWWWW.", ".WW...W", "..W...W", "......W", "...WWW."]
        col = SKY if (s.undo and not flip) else (TEXT if not flip else DIM)
        app.art(bx, 2, arrow, {"W": col}, flip=flip)

    title = Px().text("latin_pixoid_sans", "Makapix Editor", 4, 1, TEXT)

    check = checker(Px(), CX, CY, CX + 63, CY + 63, 8)

    art = Px()
    for (x, y), c in s.frames[s.cur].items():
        art.rect(CX + x * Z, CY + y * Z, CX + x * Z + Z - 1, CY + y * Z + Z - 1, PALETTE[c])

    strip = Px()
    thumbs = Px()
    for i, fr in enumerate(s.frames):
        x0 = 4 + i * 21
        strip.border(x0, STRIP_Y, x0 + 17, STRIP_Y + 17, BLUE if i == s.cur else LINE)
        thumbs.rect(x0 + 1, STRIP_Y + 1, x0 + 16, STRIP_Y + 16, "#DCDCE4")
        for (x, y), c in fr.items():
            thumbs.put(x0 + 1 + x, STRIP_Y + 1 + y, PALETTE[c])
    px = 4 + len(s.frames) * 21
    strip.rrect(px, STRIP_Y + 3, px + 11, STRIP_Y + 14, PANEL)
    strip.rect(px + 5, STRIP_Y + 6, px + 6, STRIP_Y + 11, TEXT).rect(px + 3, STRIP_Y + 8, px + 8, STRIP_Y + 9, TEXT)
    strip.rrect(108, STRIP_Y + 2, 122, STRIP_Y + 15, BLUE if s.playing else PANEL, 2)
    if s.playing:
        strip.rect(112, STRIP_Y + 5, 113, STRIP_Y + 12, TEXT).rect(117, STRIP_Y + 5, 118, STRIP_Y + 12, TEXT)
    else:
        for j in range(8):
            w = 4 - abs(j * 2 - 7) // 2
            strip.rect(113, STRIP_Y + 5 + j, 113 + w, STRIP_Y + 5 + j, TEXT)

    label = "Undo" if s.undo else "Play" if s.playing else s.tool
    opts = Px().text("vexed_everyday_slight", label, 4, OPT_Y + 1, TEXT)
    opts.text("vexed_everyday_slight", f"Frame {s.cur + 1} of {len(s.frames)}", 124, OPT_Y + 1, DIM, align="right")

    pal = Px()
    for i, c in enumerate(PALETTE):
        pal.rect(5 + i * 10, PAL_Y, 5 + i * 10 + 8, PAL_Y + 7, c)

    tools = Px()
    tools.rrect(TOOLS.index(s.tool) * 16 + 1, TOOL_Y - 1, TOOLS.index(s.tool) * 16 + 14, TOOL_Y + 10, "#34506E", 2)
    for i, name in enumerate(TOOLS):
        icon(tools, name, i * 16 + 3, TOOL_Y)

    marks = Px()
    marks.border(5 + s.color * 10 - 1, PAL_Y - 1, 5 + s.color * 10 + 9, PAL_Y + 8, TEXT)

    ptr = pointer(Px(), s.ptr[0], s.ptr[1], s.down)
    return [("App", app), ("Title", title), ("Checker", check), ("Drawing", art), ("Film strip", strip),
            ("Thumbnails", thumbs), ("Tool options", opts), ("Palette", pal), ("Tools", tools),
            ("Selected color", marks), ("Pointer", ptr)]


def frames():
    s = State()
    out = []
    history = [copy.deepcopy(s.frames)]

    def snap(n=1):
        for _ in range(n):
            out.append((MS, render(s)))

    def keep():
        history.append(copy.deepcopy(s.frames))

    def go(xy, n=2):
        x0, y0 = s.ptr
        for i in range(1, n + 1):
            k = i / n
            s.ptr = (round(x0 + (xy[0] - x0) * k), round(y0 + (xy[1] - y0) * k))
            snap()

    def tap(xy, action, n=2):
        go(xy, n)
        s.down = True
        action()
        snap()
        s.down = False

    def pick_tool(name):
        tap(tool_xy(name), lambda: setattr(s, "tool", name))

    def pick_color(i):
        tap(swatch_xy(i), lambda: setattr(s, "color", i))

    def draw(points, per):
        """Put `points` with the current color, `per` pixels an animation frame."""
        go(canvas_xy(*points[0]))
        s.down = True
        for i in range(0, len(points), per):
            for p in points[i:i + per]:
                s.frames[s.cur][p] = s.color
            s.ptr = canvas_xy(*points[min(i + per, len(points)) - 1])
            keep()
            snap()
        s.down = False

    snap(2)
    # the outline, traced around the body
    pick_tool("Pencil")
    pick_color(K)
    outline = sorted(cells("K"), key=lambda p: math.atan2(p[1] - 7.5, p[0] - 6.5))
    draw(outline, 4)
    # the fill
    pick_color(Y)
    pick_tool("Bucket")

    def fill():
        for p in cells("Y") + cells("S") + cells("E"):
            s.frames[0][p] = Y
        keep()
    tap(canvas_xy(7, 8), fill, 3)
    snap()
    # beak and feet
    pick_color(O)
    pick_tool("Pencil")
    orange = cells("O")
    draw([p for p in orange if p[1] < 10], 3)
    draw([p for p in orange if p[1] > 10 and p[0] < 7], 3)
    draw([p for p in orange if p[1] > 10 and p[0] > 7], 3)
    # eye, wing
    pick_color(K)
    draw(cells("E"), 1)
    pick_color(S)
    draw(cells("S"), 2)
    snap()

    # a second frame: the same chick, moved up
    def add_frame():
        s.frames.append(dict(s.frames[0]))
        s.cur = 1
        keep()
    tap(PLUS_XY, add_frame, 3)
    snap()
    pick_tool("Move")
    go(canvas_xy(7, 9), 3)
    s.down = True
    snap()
    for _ in range(2):
        s.frames[1] = {(x, y - 1): c for (x, y), c in s.frames[1].items()}
        s.ptr = (s.ptr[0], s.ptr[1] - Z)
        keep()
        snap()
    s.down = False
    snap()

    # play
    def play():
        s.playing = True
        s.cur = 0
    tap(PLAY_XY, play, 3)
    go((PLAY_XY[0] + 6, PLAY_XY[1] - 18), 1)
    for i in range(16):
        s.cur = (i // 2) % 2
        snap()

    def stop():
        s.playing = False
        s.cur = 1
    tap(PLAY_XY, stop, 1)

    # undo, all the way back
    go(UNDO_XY, 3)
    s.down = True
    s.undo = True
    steps = 12
    for i in range(1, steps + 1):
        s.frames = copy.deepcopy(history[round((len(history) - 1) * (1 - i / steps))])
        s.cur = len(s.frames) - 1
        snap()
    s.down = False
    s.undo = False
    snap()
    go(REST, 3)
    return out
