"""Request 15, shared parts: the miniature editor's colors, tool icons and pointer."""

BG = "#17171C"
BAR = "#22222A"
PANEL = "#2B2B35"
LINE = "#3A3A46"
BLUE = "#4080C0"      # the app's seed color
SKY = "#7DB4E8"
TEXT = "#E8E8F0"
DIM = "#8A8A99"
CHECK_A = "#D2D2DA"
CHECK_B = "#E6E6EC"
INK = "#2A1B3D"

ICON_COLORS = {
    "K": "#14121C", "W": "#F2F2F6", "Y": "#FFD23F", "P": "#FF7FA8", "G": "#55556A",
    "D": "#9AA0B4", "B": "#4FA8E8", "O": "#C98A4A",
    "1": "#FF7FA8", "2": "#FFB36B", "3": "#FFE08A", "4": "#8FE0A0",
    "L": "#9B6BFF", "R": "#4FD6E8",
}

ICONS = {
    "Pencil": [
        ".......KK.",
        "......KPPK",
        ".....KYKPK",
        "....KYYYK.",
        "...KYYYK..",
        "..KYYYK...",
        ".KOYYK....",
        ".KOOK.....",
        "KGOK......",
        "KKK.......",
    ],
    "Eraser": [
        "..........",
        "....KKKKK.",
        "...KPPPPPK",
        "..KPPPPPK.",
        ".KPPPPPK..",
        "KWWPPPK...",
        "KWWWPK....",
        ".KWWK.....",
        "..KK......",
        "..........",
    ],
    "Bucket": [
        "....KK....",
        "...K..K...",
        "..KKKKKK..",
        ".KWWWWWWK.",
        ".KDWWWWWKB",
        ".KDWWWWWKB",
        ".KDDWWWWKB",
        "..KDDWWK.B",
        "...KKKK...",
        "..........",
    ],
    "Gradient": [
        "..........",
        ".KKKKKKKK.",
        ".K112233K.",
        ".K112233K.",
        ".K122334K.",
        ".K122334K.",
        ".K223344K.",
        ".K223344K.",
        ".KKKKKKKK.",
        "..........",
    ],
    "Select": [
        "..........",
        ".WW.WW.WW.",
        ".W......W.",
        "........W.",
        ".W........",
        ".W......W.",
        "........W.",
        ".W........",
        ".WW.WW.WW.",
        "..........",
    ],
    "Move": [
        "....WW....",
        "...WWWW...",
        "....WW....",
        ".W..WW..W.",
        "WWWWWWWWWW",
        "WWWWWWWWWW",
        ".W..WW..W.",
        "....WW....",
        "...WWWW...",
        "....WW....",
    ],
    "Mirror": [
        "....WW....",
        "...L..R...",
        "..LL..RR..",
        ".LLLWWRRR.",
        "LLLL..RRRR",
        "LLLL..RRRR",
        ".LLLWWRRR.",
        "..LL..RR..",
        "...L..R...",
        "....WW....",
    ],
    "Text": [
        "..........",
        ".WWWWWWWW.",
        ".WWWWWWWW.",
        ".WW.WW.WW.",
        "....WW....",
        "....WW....",
        "....WW....",
        "....WW....",
        "...WWWW...",
        "..........",
    ],
}

POINTER = [
    "K.......",
    "KK......",
    "KWK.....",
    "KWWK....",
    "KWWWK...",
    "KWWWWK..",
    "KWWWWWK.",
    "KWWKKKK.",
    "KWK.....",
    "KK......",
]


def icon(p, name, x, y, scale=1):
    """Draw a tool icon on layer `p` with its top-left corner at (x, y)."""
    for j, row in enumerate(ICONS[name]):
        for i, ch in enumerate(row):
            if ch in ICON_COLORS:
                p.rect(x + i * scale, y + j * scale, x + i * scale + scale - 1, y + j * scale + scale - 1, ICON_COLORS[ch])
    return p


def pointer(p, x, y, down=False):
    if down:
        p.ring(x, y, 3.2, SKY)
    p.art(x, y, POINTER, {"K": "#101014", "W": "#FFFFFF"})
    return p


def checker(p, x0, y0, x1, y1, cell=4):
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            p.put(x, y, CHECK_A if ((x - x0) // cell + (y - y0) // cell) % 2 else CHECK_B)
    return p


def ease(k):
    k = max(0.0, min(1.0, k))
    return k * k * (3 - 2 * k)
