#!/usr/bin/env python3
"""The Wall: store slides for the Makapix Editor campaign "Nothing left out."

    cargo build -p makapix-cli --release
    python docs/marketing/wall/src/gen_walls.py            # engine renders -> art/
    python docs/marketing/wall/src/build.py [slide ...]    # slides -> out/

One canonical portrait set at 1080x1920 (Play's 9:16) plus the Play feature graphic 1024x500.
Slide order = store order; Play takes the first eight, the App Store all ten.

Every slide is a flat color field, a giant pixel numeral set in a font the Text tool ships
(kit.NUM), a grotesque headline, and a wall of real things: engine renders (art/), the app's own
font and emoji assets (mkf.py), tool icons and screenshots of the real EditorPage (shots/,
made by app/tool/marketing_shots/wall_shots_test.dart), and credited community art.
"""
import json
import sys

from PIL import Image

import mkf
from kit import *  # noqa: F401,F403  (the layout kit is this file's vocabulary)

W, H = 1080, 1920
IDX = json.loads((ART / "index.json").read_text(encoding="utf-8"))
CLUB = OLD / "art/club"
CREDITS = json.loads((CLUB / "credits.json").read_text(encoding="utf-8"))
TOOLS = SHOTS / "tool_icons"
M = 64  # page margin


def shot(name):
    p = SHOTS / name
    return p if p.exists() else None


# ------------------------------------------------------------------ shared blocks

def stat(num, x, y, scale, fg=INK, shadow=None):
    """A giant pixel numeral; returns (html, width, height)."""
    w, h = px_size(num, scale, NUM, shadow_d=1 if shadow else 0)
    return f'<div style="{box(x, y, line_height=0)}">{px(num, scale, NUM, fg, shadow)}</div>', w, h


def pattern_tile(i, x, y, scale=4, bg=PAPER, shadow=6):
    item = IDX["patterns"][i]
    side = 24 * scale
    return sticker(art_img(ART / item["file"], scale), x, y, side + 8, side + 8, bg=bg, shadow=shadow)


def frames_of(path, n=None, step=1):
    im = Image.open(path)
    out = []
    for i in range(0, getattr(im, "n_frames", 1), step):
        im.seek(i)
        out.append(im.convert("RGBA").copy())
        if n and len(out) >= n:
            break
    return out


def frame_at(path, i):
    im = Image.open(path)
    im.seek(min(i, getattr(im, "n_frames", 1) - 1))
    return im.convert("RGBA").copy()


def pic(im, w, h=None):
    """A PIL image as an <img> at w x h (nearest neighbor)."""
    return f'<img class="px" src="{uri_of(im)}" width="{w}" height="{h or w}">'


def tools_list():
    return json.loads((TOOLS / "tools.json").read_text(encoding="utf-8"))


def tool_tile(t, x, y, size=120, bg=PAPER, fg=INK, shadow=6, lab=True, z=None):
    icon = tint(TOOLS / f"{t['dsl']}.png", fg)
    isz = int(size * (0.42 if lab else 0.56))
    inner = (f'<div style="display:flex;flex-direction:column;align-items:center;justify-content:center;'
             f'height:100%;gap:{int(size * 0.08)}px">'
             f'<img src="{uri_of(icon)}" width="{isz}" height="{isz}" style="display:block">')
    if lab:
        name = t["short"].upper()
        lines = [name] if px_size(name, 2, TINY)[0] <= size - 16 or " " not in name else name.split(" ", 1)
        inner += (f'<div style="display:flex;flex-direction:column;align-items:center;gap:3px">'
                  f'{"".join(px(l, 2, TINY, fg) for l in lines)}</div>')
    inner += "</div>"
    return sticker(inner, x, y, size, size, bg=bg, ink=INK, shadow=shadow, z=z)


def handle_tag(handle, scale=2):
    return (f'<div style="{box(None, None, r=0, b=0, background=INK, padding="5px 8px", line_height=0)}">'
            f'{px(("@" + handle).upper(), scale, TINY, PAPER)}</div>')


def art_tile(key, x, y, size, handle=True, shadow=8, frame=0, ink=INK, z=None):
    """A community piece (art/club) with its @handle."""
    inner = pic(frame_at(CLUB / f"{key}.webp", frame), size)
    if handle:
        inner += handle_tag(CREDITS[key]["handle"])
    return sticker(inner, x, y, size + 8, size + 8, bg=INK, shadow=shadow, ink=ink, z=z,
                   extra="position:absolute")


def card(title, note, visual, x, y, w, h, bg, fg=INK, right=False, note_w=None):
    """A feature card: a demo, a pixel-type title and one line of why it matters."""
    side = "right:14px;text-align:right" if right else "left:14px"
    inner = (f'<div style="{box(0, 0, w - 8, h - 8)}">{visual}</div>'
             f'<div style="position:absolute;bottom:14px;{side};max-width:{note_w or w - 36}px">'
             f'<div style="background:{INK};padding:8px 10px;line-height:0;display:inline-block">{px(title, 2, LAB, PAPER)}</div>'
             f'<div style="background:{PAPER};color:{INK};font-size:21px;font-weight:700;line-height:1.18;text-align:left;'
             f'padding:7px 10px 8px;border:3px solid {INK};border-top:0">{note}</div></div>')
    return sticker(inner, x, y, w, h, bg=bg, shadow=8, extra="position:absolute")


def shot_img(name, crop_px, w):
    """A region of a real screenshot as an <img> `w` px wide."""
    im = Image.open(SHOTS / name).convert("RGB").crop(crop_px)
    h = round(w * im.height / im.width)
    return f'<img src="{uri_of(im.resize((w, h), Image.LANCZOS))}" width="{w}" height="{h}" style="display:block">', h


def center(html_inner, w, h):
    return (f'<div style="width:{w}px;height:{h}px;display:flex;align-items:center;'
            f'justify-content:center">{html_inner}</div>')


# ------------------------------------------------------------------ 01 hero

def everything_tiles():
    """A mixed bag of real things for the hero wall: tools, emoji, patterns, type, gradients."""
    tools = tools_list()
    emo, _ = mkf.emoji()
    picks = [8, 211, 480, 505, 560, 640, 700, 760, 830, 905, 990, 1210, 1300, 77, 455, 620]
    faces = ["vexed.extra_thick", "vexed.king_speak", "vexed.military_march", "vexed.whacky_joe",
             "vexed.bubbly_bold", "vexed.megabit_monolith", "vexed.doodly_dialect", "vexed.strong_man"]
    out = []
    S = 120

    def emoji_tile(i, bg):
        im = emo[picks[i % len(picks)]]
        return lambda x, y: sticker(center(pic(im, im.width * 8, im.height * 8), S - 8, S - 8), x, y, S, S, bg=bg, shadow=6)

    def type_tile(i, bg):
        f = mkf.face(faces[i % len(faces)])
        im = f.image("Aa", rgba(INK))
        sc = max(1, 64 // im.height)
        return lambda x, y: sticker(center(pic(im, im.width * sc, im.height * sc), S - 8, S - 8), x, y, S, S, bg=bg, shadow=6)

    def grad_tile(i):
        g = IDX["gradients"][(i * 3) % len(IDX["gradients"])]
        return lambda x, y: sticker(art_img(ART / g["file"], w=S - 8, h=S - 8), x, y, S, S, bg=INK, shadow=6)

    def pat_tile(i):
        p = [6, 12, 25, 29, 32, 38, 41, 44, 19, 35][i % 10]
        return lambda x, y: sticker(art_img(ART / IDX["patterns"][p]["file"], w=S - 8, h=S - 8), x, y, S, S, bg=PAPER, shadow=6)

    bgs = [PAPER, PINK, MINT, PAPER, TEAL, PAPER, ORANGE, PAPER, VIOLET]
    for i in range(64):
        k = i % 8
        if k in (0, 2, 5, 7):
            t = tools[(i * 7) % len(tools)]
            bg = bgs[i % len(bgs)]
            out.append(lambda x, y, t=t, bg=bg: tool_tile(t, x, y, S, bg=bg))
        elif k == 1:
            out.append(emoji_tile(i // 8 + i, PAPER))
        elif k == 3:
            out.append(pat_tile(i // 8))
        elif k == 4:
            out.append(type_tile(i // 8, [MINT, PINK, PAPER, TEAL][i // 8 % 4]))
        else:
            out.append(grad_tile(i // 8))
    return out


def slide_hero():
    field, fg = YELLOW, INK
    b = [lockup(fg)]
    b.append(f'<div style="{box(M, 168, line_height=0)}">{px("NOTHING", 7, NUM, INK, PAPER)}</div>')
    b.append(f'<div style="{box(M, 168 + 19 * 7 + 6, line_height=0)}">{px("LEFT OUT.", 7, NUM, INK, PAPER)}</div>')
    b.append(para("A complete pixel art and animation studio in your pocket. "
                  "Every tool on, nothing held back.", M, 472, 940, 38, fg, 650))
    stats = [("512", "PX CANVAS"), ("1,024", "FRAMES"), ("128", "LAYERS"), ("34", "TOOLS")]
    nat = [max(px_size(n, 4, NUM)[0], px_size(l, 2, TINY)[0]) for n, l in stats]
    gap = 22
    pad = (W - 2 * M - 8 - gap * 3 - sum(nat)) // 4
    x = M
    for (num, lab), n in zip(stats, nat):
        w = n + pad
        inner = (f'<div style="{box(0, 16, w - 8, 68)};display:flex;justify-content:center;align-items:flex-start">{px(num, 4, NUM, INK)}</div>'
                 f'<div style="{box(0, 100, w - 8)};display:flex;justify-content:center">{px(lab, 2, TINY, INK)}</div>')
        b.append(sticker(inner, x, 606, w, 136, bg=PAPER, shadow=8, extra="position:absolute"))
        x += w + gap
    tiles = everything_tiles()
    pitch, y0, i = 136, 800, 0
    for r in range(9):
        for c in range(9):
            tx = -62 + c * pitch + (68 if r % 2 else 0)
            b.append(tiles[i % len(tiles)](tx, y0 + r * pitch))
            i += 1
    hs = shot("editor_hero.png")
    if hs:
        ph, _ = phone(hs, 262, 792, 556, rot=-3, z=6)
        b.append(ph)
    b.append(credit_bar("On the canvas: “cozy blizzard” by @Badguy, posted on Makapix Club."))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 02 nothing locked

def slide_unlocked():
    field, fg = RED, INK
    b = [lockup(fg)]
    s, sw, sh = stat("ZERO", M, 168, 8, fg, PAPER)
    b.append(s)
    h, _, _ = hl(["Locked", "tools."], M + sw + 36, 156, W - M - (M + sw + 36), 110, fg, lh=0.9)
    b.append(h)
    b.append(para("No ads. No paywall. No account needed to draw. "
                  "The app and its server are open source.", M, 392, 950, 38, fg, 650))
    tools = tools_list()
    size, pitch, x0, y0 = 150, 164, 52, 548
    extra = [("ALL", "OPEN"), ("NO", "ADS")]
    for i in range(36):
        r, c = divmod(i, 6)
        x, y = x0 + c * pitch, y0 + r * pitch
        if i < len(tools):
            b.append(tool_tile(tools[i], x, y, size, bg=PAPER if (r + c) % 2 == 0 else YELLOW))
        else:
            a, bb = extra[i - len(tools)]
            inner = (f'<div style="display:flex;flex-direction:column;align-items:center;justify-content:center;'
                     f'gap:10px;height:100%">{px(a, 4, LAB, PAPER)}{px(bb, 4, LAB, PAPER)}</div>')
            b.append(sticker(inner, x, y, size, size, bg=INK, shadow=6))
    y = y0 + 6 * pitch + 44
    ts = shot("editor_tools_all.png")
    if ts:
        st, sh_ = shot_strip(ts, (0, 2140, 1236, 2585), 40, y, 990, z=4)
        b.append(st)
    b.append(label("THE REAL TOOL GRID. NOTHING GRAYED OUT.", M, y - 30, bg=INK, fg=YELLOW, scale=2, font=LAB, z=6, rot=-2))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 03 brushes

def slide_brushes():
    field, fg = VIOLET, PAPER
    b = [lockup(fg)]
    s, sw, sh = stat("255 PX", M, 160, 10, PAPER, INK)
    b.append(s)
    h, _, hh = hl(["Every kind of stroke."], M, 160 + sh + 22, 950, 84, fg)
    b.append(h)
    b.append(para("Pencil, brush, three airbrushes, eraser, dodge, burn and blur, in any size "
                  "from 1 to 255. Hard pixels or anti-aliased edges, your call on every stroke.",
                  M, 160 + sh + 22 + hh + 16, 950, 33, fg, 600))
    order = ["pencil", "brush", "brush_aa", "air_dots", "air_soft", "air_mist", "pattern", "pattern_hatch",
             "brush_sq", "eraser", "eraser_soft", "dodge", "burn", "blur"]
    by = {c["key"]: c for c in IDX["brushes"]}
    x0, y0, cw, ch, gx, gy = 30, 592, 328, 196, 18, 20
    for i, k in enumerate(order):
        r, c = divmod(i, 3)
        x, y = x0 + c * (cw + gx), y0 + r * (ch + gy)
        inner = (f'<div style="{box(0, 6)}">{art_img(ART / by[k]["file"], 5)}</div>'
                 f'<div style="{box(0, None, None, None, b=0, background=INK, padding="6px 8px", line_height=0)}">'
                 f'{px(by[k]["label"], 2, TINY, PAPER)}</div>')
        b.append(sticker(inner, x, y, cw, ch, bg=PAPER, shadow=7, extra="position:absolute"))
    # the fifteenth cell closes the grid: the first sizes of the ladder, one dot per size
    r, c = divmod(len(order), 3)
    x, y = x0 + c * (cw + gx), y0 + r * (ch + gy)
    ladder = Image.open(ART / IDX["sizes_round"]["file"]).convert("RGBA")
    ladder = ladder.crop((0, ladder.height - 34, 147, ladder.height))   # ends in a gap, after size 24
    inner = (f'<div style="{box(13, 44)}">{pic(ladder, ladder.width * 2, ladder.height * 2)}</div>'
             f'<div style="{box(0, None, None, None, b=0, background=INK, padding="6px 8px", line_height=0)}">'
             f'{px("SIZE 6 IS 6 PX WIDE", 2, TINY, PAPER)}</div>')
    b.append(sticker(inner, x, y, cw, ch, bg=YELLOW, shadow=7, extra="position:absolute"))
    y = y0 + 5 * (ch + gy) + 44
    rs = shot("row_brush_b.png") or shot("row_brush.png")
    if rs:
        st, _ = shot_strip(rs, ROW_BOX, 40, y, 990, z=4)
        b.append(st)
        b.append(label("THE REAL BRUSH OPTIONS ROW", M, y - 30, bg=YELLOW, fg=INK, scale=2, font=LAB, z=6, rot=-2))
    return field, fg, "".join(b)


ROW_BOX = (0, 1925, 1236, 2060)   # the tool-options row in a 1236 x 2745 editor shot


# ------------------------------------------------------------------ 04 patterns + dither

def slide_patterns():
    field, fg = MINT, INK
    b = [lockup(fg)]
    s, sw, sh = stat("45", M, 168, 14, fg, PAPER)
    b.append(s)
    b.append(headline("Patterns<br>to paint<br>through.", M + sw + 40, 170, 560, 84, fg, lh=0.94))
    b.append(para("Every stroke, fill and erase can pass through a pattern. "
                  "Gradients dither 16 ways, and each pixel is always one of two exact colors.",
                  M, 446, 950, 34, fg, 600))
    y0, pitch = 610, 116
    for i in range(45):
        r, c = divmod(i, 9)
        b.append(pattern_tile(i, 24 + c * pitch, y0 + r * pitch))
    # the tail of the last row: the real pattern swatch row from the app
    y1 = y0 + 5 * pitch + 30
    b.append(label("16 GRADIENT DITHERS", M, y1, bg=INK, fg=MINT, scale=3))
    b.append(label("NO BLENDED SHADES", M + label_w("16 GRADIENT DITHERS")[0] + 14, y1, bg=PAPER, fg=INK, scale=3))
    y2 = y1 + 70
    ramps = [d for d in IDX["dithers"] if d["token"] != "0"]
    for i, d in enumerate(ramps):
        r, c = divmod(i, 2)
        x, y = 24 + c * 314, y2 + r * 76
        b.append(sticker(art_img(ART / d["file"], 3), x, y, 296, 56, bg=INK, shadow=5))
        b.append(f'<div style="{box(x + 2, y + 60, line_height=0)}">{px(d["label"], 2, TINY, INK)}</div>')
    ps = shot("dither_page.png")
    if ps:
        ph, _ = phone(ps, 664, 1296, 380, rot=4, z=7)
        b.append(ph)
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 05 animation

ANIM_ROWS = [
    (CLUB / "fairy_flower.webp", "Badguy", 53, 0), (CLUB / "fairy_flower.webp", None, 53, 8),
    (CLUB / "chess3d.webp", "m o n s t e r", 85, 0), (CLUB / "chess3d.webp", None, 85, 8),
    (CLUB / "daydream.webp", "m o n s t e r", 86, 0), (CLUB / "brave_bear.webp", "Badguy", 21, 0),
    (CLUB / "cozy_blizzard.webp", "Badguy", 16, 0), (OLD / "art/fab/fall_into_place.webp", "Fab", 92, 0),
    (OLD / "art/fab/homologous_cycles.webp", "Fab", 92, 0),
]


def slide_animation():
    field, fg = BLUE, PAPER
    b = [lockup(fg)]
    s, sw, sh = stat("1,024", M, 152, 10, PAPER, INK)
    b.append(s)
    h, _, hh = hl(["Frames. 128 layers on each."], M, 152 + sh + 8, 950, 78, fg)
    b.append(h)
    b.append(para("Select hundreds of frames and change them in one step. Time every frame on its own. "
                  "Echo one edit across the whole animation.", M, 152 + sh + 8 + hh + 14, 950, 33, fg, 600))
    size, pitch, y0, x0 = 126, 140, 640, -16
    for r, (path, handle, n, off) in enumerate(ANIM_ROWS):
        im = Image.open(path)
        two = sum(1 for a in ANIM_ROWS if a[0] == path)
        for c in range(8):
            k = (off + c) * n // (8 * two)
            im.seek(k)
            f = im.convert("RGBA").resize((size, size), Image.NEAREST)
            inner = pic(f, size)
            inner += (f'<div style="{box(0, None, None, None, b=0, background=INK, padding="4px 6px", line_height=0)}">'
                      f'{px(str(k + 1), 2, TINY, PAPER)}</div>')
            sel = (r == 2 and c >= 2) or (r == 3 and c <= 2)
            b.append(sticker(inner, x0 + c * pitch, y0 + r * pitch, size + 8, size + 8, bg=INK, shadow=5,
                             ink=SELECT if sel else INK, extra="position:absolute"))
        if handle:
            b.append(label(("@" + handle).upper(), 0, y0 + r * pitch - 4, bg=PAPER, fg=INK, scale=2,
                           font=TINY, pad=(6, 8), z=3))
    fs = shot("frames_page.png")
    if fs:
        ph, _ = phone(fs, 548, 830, 480, rot=4, z=7)
        b.append(ph)
    x, y = M - 20, 1500
    for t, bg, fgc, rot in [("ONION SKIN", YELLOW, INK, -3), ("PER-FRAME TIMING", PAPER, INK, 2),
                            ("128 UNDOS PER FRAME", PINK, INK, -2), ("BATCH EDIT", MINT, INK, 3)]:
        b.append(label(t, x, y, bg=bg, fg=fgc, scale=3, rot=rot, border=INK, shadow=INK, z=8))
        y += 80
        x += 18
    b.append(credit_bar("Animations by @Badguy, @m o n s t e r and @Fab, posted on Makapix Club."))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 06 type + emoji

CJK_SAMPLES = {"ja": "ピクセル", "zh-Hans": "像素画", "zh-Hant": "像素畫", "ko": "픽셀"}


CJK_WORDS = ["ピクセル", "像素画", "픽셀", "ドット絵", "像素畫", "도트", "えんぴつ", "画素", "アニメ", "你好",
             "レイヤー", "안녕", "おえかき", "动画", "ゲーム", "圖層"]


def font_stickers(cap=22):
    """One sticker per bundled font: its own name, or a CJK word, set in itself."""
    out, k = [], 0
    for f in mkf.faces():
        e = f.entry
        text = e["name"].upper() if f.covers(e["name"].upper()) else e["name"]
        if "cjk" in e["scripts"]:
            for j in range(len(CJK_WORDS)):
                w = CJK_WORDS[(k + j) % len(CJK_WORDS)]
                if f.covers(w):
                    text = w
                    break
            k += 1
        if not f.covers(text):
            text = "Aa"
        im = f.image(text, rgba(INK))
        scale = max(1, min(5, cap // max(im.height, 1)))
        out.append((im, scale, e))
    return out


def flow_rows(items, x0, y0, right, row_h, gap=8, pad=10, bgs=(PAPER,)):
    """Lays stickers out like words in a paragraph; each row runs off the right edge."""
    out, x, y, row, n = [], x0, y0, 0, 0
    for im, scale, _e in items:
        w = im.width * scale + 2 * pad + 8
        inner = center(pic(im, im.width * scale, im.height * scale), w - 8, row_h - 8)
        out.append(sticker(inner, x, y, w, row_h, bg=bgs[n % len(bgs)], shadow=4))
        n += 1
        x += w + gap
        if x > right - 30:
            row += 1
            x = x0 - (36 if row % 2 else 0)
            y += row_h + gap
    return "".join(out), y + row_h


def emoji_sheet(cell=12, cols=46):
    ims, _meta = mkf.emoji()
    rows = (len(ims) + cols - 1) // cols
    sheet = Image.new("RGBA", (cols * cell, rows * cell), (0, 0, 0, 0))
    for i, im in enumerate(ims):
        r, c = divmod(i, cols)
        sheet.alpha_composite(im, (c * cell + (cell - im.width) // 2, r * cell + (cell - im.height) // 2))
    return sheet


def slide_type():
    field, fg = PINK, INK
    b = [lockup(fg)]
    s, sw, sh = stat("97", M, 152, 11, fg, PAPER)
    b.append(s)
    hx = M + sw + 30
    h, hs, hh = hl(["Pixel fonts."], hx, 148, W - M - hx, 110, fg)
    b.append(h)
    b.append(para("Latin, Cyrillic, Japanese, Chinese and Korean. Every one at its true pixel size.",
                  hx + 2, 148 + hh + 12, W - M - hx, 29, fg, 650))
    rows_html, yend = flow_rows(font_stickers(), -12, 372, W, 46, bgs=(PAPER, PAPER, YELLOW, PAPER, MINT, PAPER))
    b.append(rows_html)
    y = yend + 30
    s, sw, sh = stat("1,800", M, y, 8, fg, PAPER)
    b.append(s)
    hx = M + sw + 30
    h, hs, hh = hl(["Pixel emoji."], hx, y - 4, W - M - hx, 110, fg)
    b.append(h)
    b.append(para("Search by name. Place in full color. Scale up to 8x.", hx + 2, y - 4 + hh + 10, W - M - hx, 29, fg, 650))
    y += sh + 26
    sheet = emoji_sheet()
    b.append(sticker(pic(sheet, sheet.width * 2, sheet.height * 2), -12, y, sheet.width * 2 + 8,
                     sheet.height * 2 + 8, bg=PAPER, shadow=0))
    es = shot("emoji_picker.png")
    if es:
        ph, _ = phone(es, 660, y + 40, 380, rot=4, z=7)
        b.append(ph)
    b.append(credit_bar("Fonts: VEXED (CC BY 4.0), Fusion Pixel and more (SIL OFL). Emoji: SerenityOS (BSD)."))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 07 precision

def grid_bg():
    return ("background-image:linear-gradient(#15131A1c 2px, transparent 2px),"
            "linear-gradient(90deg, #15131A1c 2px, transparent 2px);background-size:40px 40px;"
            "background-position:-2px -2px")


def slide_precision():
    field, fg = PAPER, INK
    b = [f'<div style="{box(0, 0, W, H)};{grid_bg()}"></div>', lockup(fg)]
    s, sw, sh = stat("1 PX", M, 160, 9, fg, YELLOW)
    b.append(s)
    hx = M + sw + 36
    h, _, hh = hl(["Exactly", "where you", "mean it."], hx, 150, W - M - hx, 96, fg, lh=0.93)
    b.append(h)
    b.append(para("Pixel art forgives nothing, so the Editor measures everything. "
                  "Built for fingers on glass.", M, 392, 950, 35, fg, 620))
    x0, cw, gx, gy = 60, 468, 24, 26
    # the lead card: a real isometric line draft, both ends on precision reticles
    v, vh = shot_img("constrain_iso.png", (0, 892, 1236, 1400), 2 * cw + gx - 8)
    b.append(card("PRECISION RETICLES", "Aim beside your finger, never under it. Here: a line held to a true 2:1 isometric slope.",
                  v, x0, 520, 2 * cw + gx, vh + 8, INK, right=True, note_w=470))
    y0, chh = 520 + vh + 8 + gy, 296

    def cell(i):
        r, c = divmod(i, 2)
        return x0 + c * (cw + gx), y0 + r * (chh + gy)

    vis = []
    sym = center(art_img(ART / IDX["symmetry"]["file"], 4), cw - 8, 196)
    vis.append(("SYMMETRY", "Mirror every stroke across one axis or both.", sym, INK))
    tile = Image.open(ART / IDX["wrap"]["file"]).convert("RGBA")
    rep = Image.new("RGBA", (tile.width * 5, tile.height * 3))
    for ty in range(3):
        for tx in range(5):
            rep.alpha_composite(tile, (tx * tile.width, ty * tile.height))
    vis.append(("WRAP", "Strokes leave one edge and return on the other. Seamless tiles.",
                pic(rep, rep.width * 3, rep.height * 3), BLUE))
    rot = (f'<div style="display:flex;gap:10px;justify-content:center;padding-top:8px">'
           f'{art_img(OLD / "art/rot_nearest.png", w=192, h=192)}{art_img(OLD / "art/rot_cleanedge.png", w=192, h=192)}</div>'
           f'<div style="{box(34, 12)}">{px("PLAIN", 2, TINY, INK)}</div>'
           f'<div style="{box(236, 12)}">{px("CLEANEDGE", 2, TINY, INK)}</div>')
    vis.append(("CLEANEDGE ROTATION", "Turn a sprite to any angle and keep its pixels crisp.", rot, PINK))
    sz = IDX["sizes_square"]
    vis.append(("EXACT SIZES", "Size 6 is 6 pixels wide. Every size from 1 to 255 is its own.",
                f'<div style="{box(8, 30)}">{art_img(ART / sz["file"], w=444, h=102)}</div>', YELLOW))
    sv, svh = shot_img("select_ops_b.png", (120, 630, 1116, 890), cw - 8)
    rv, rvh = shot_img("select_ops_b.png", (0, 1928, 1236, 2058), cw - 8)
    vis.append(("SELECTION MATH", "Add, subtract, intersect, invert, expand, contract.",
                f'{sv}<div style="{box(0, svh)}">{rv}</div>', INK))
    aa = (f'<div style="display:flex;gap:14px;justify-content:center;padding-top:44px">'
          f'{art_img(ART / "brushes/brush.png", 3)}{art_img(ART / "brushes/brush_aa.png", 3)}</div>'
          f'<div style="{box(34, 18)}">{px("AA OFF", 2, TINY, INK)}</div>'
          f'<div style="{box(240, 18)}">{px("AA ON", 2, TINY, INK)}</div>')
    vis.append(("AA: YOUR CALL", "Hard pixels by default. Smooth edges only when you ask.", aa, MINT))
    for i, (t, n, v, bg) in enumerate(vis):
        x, y = cell(i)
        b.append(card(t, n, v, x, y, cw, chh, bg))
    return field, fg, "".join(b)




# ------------------------------------------------------------------ 08 club

def slide_club():
    field, fg = INK, PAPER
    b = [lockup(fg)]
    b.append(f'<div style="{box(M, 168, line_height=0)}">{px("THEN", 8, NUM, YELLOW)}</div>')
    b.append(f'<div style="{box(M, 168 + 18 * 8, line_height=0)}">{px("SHOW IT.", 8, NUM, YELLOW)}</div>')
    b.append(para("Post straight from the Editor to Makapix Club, a community made for pixel art. "
                  "Reactions, comments, and remixes that credit the original.", M, 486, 950, 35, fg, 600))
    order = [("daydream", 0), ("seaside_city", 0), ("fairy_flower", 30), ("chess3d", 0),
             ("cozy_blizzard", 0), ("night_island", 0), ("mr_tritium", 0), ("yellow_tang", 0),
             ("brave_bear", 0), ("senna_fixed", 0), ("chess3d", 40), ("seaside_city", 0),
             ("yellow_tang", 0), ("fairy_flower", 44), ("cozy_blizzard", 8), ("night_island", 0),
             ("mr_tritium", 3), ("daydream", 40), ("brave_bear", 10), ("senna_fixed", 0)]
    size, pitch, y0 = 256, 286, 690
    for i, (k, fr) in enumerate(order):
        r, c = divmod(i, 4)
        b.append(art_tile(k, -30 + c * pitch, y0 + r * pitch, size, shadow=0, ink=PAPER, frame=fr))
    ph, _ = phone(OLD / "shots/en/club_profile.png", 560, 850, 470, rot=4, z=7, ink="#2A2733", shadow=0,
                  crop=(0, 0.062, 1, 1))
    b.append(ph)
    x, y = M - 16, 1530
    for t, bg, rot in [("POST", YELLOW, -3), ("REACT", PINK, 2), ("REMIX", MINT, -2)]:
        b.append(label(t, x, y, bg=bg, fg=INK, scale=5, rot=rot, border=INK, shadow=PAPER, z=8))
        y += 106
        x += 26
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 09 color

def slide_color():
    field, fg = ORANGE, INK
    b = [lockup(fg)]
    y = 160
    for num, text in [("5", "gradient shapes"), ("8", "color stops"), ("10", "blend modes")]:
        s, sw, sh = stat(num, M, y, 7, fg, PAPER)
        b.append(s)
        h, hs, hh = hl([text], M + 232, y, W - M - (M + 232), 96, fg)
        b.append(f'<div style="{box(0, (126 - hh) // 2 - 6)}">{h}</div>')
        y += 136
    b.append(para("True 8-bit alpha in every pixel. Levels, HSV and brightness/contrast tune a "
                  "layer, a frame or a selection. Palettes travel as .gpl files.", M, 580, 950, 33, fg, 620))
    y0 = 708
    gs = [g for g in IDX["gradients"] if g["dither"] == "0"] + [g for g in IDX["gradients"] if g["dither"] == "4"]
    for i, g in enumerate(gs):
        r, c = divmod(i, 5)
        x = 14 + c * 212
        b.append(sticker(art_img(ART / g["file"], 4), x, y0 + r * 214, 200, 200, bg=INK, shadow=7))
        t = g["mode"].upper() if r == 0 else "+ DITHER"
        b.append(label(t, x, y0 + r * 214 + 172, bg=PAPER, fg=INK, scale=2, font=TINY, pad=(6, 8), z=3))
    y1 = y0 + 2 * 214 + 22
    for i, m in enumerate(IDX["blend"]):
        r, c = divmod(i, 6)
        x = 14 + c * 177
        b.append(sticker(art_img(ART / m["file"], 5), x, y1 + r * 180, 168, 168, bg=INK, shadow=6))
        name = {"HardLight": "HARD LIGHT"}.get(m["mode"], m["mode"].upper())
        b.append(label(name, x, y1 + r * 180 + 140, bg=PAPER, fg=INK, scale=2, font=TINY, pad=(6, 8), z=3))
    x = 14 + 5 * 177
    chk = ("background-image:linear-gradient(45deg,#bbb 25%,transparent 25%,transparent 75%,#bbb 75%),"
           "linear-gradient(45deg,#bbb 25%,transparent 25%,transparent 75%,#bbb 75%);"
           "background-size:20px 20px;background-position:0 0,10px 10px;background-color:#eee")
    inner = (f'<div style="{box(0, 0, 160, 160)};{chk}"></div>'
             f'<div style="{box(0, 0, 160, 160)};background:linear-gradient(90deg,{VIOLET},{VIOLET}00)"></div>')
    b.append(sticker(inner, x, y1 + 180, 168, 168, bg=PAPER, shadow=6, extra="position:absolute"))
    b.append(label("REAL ALPHA", x, y1 + 180 + 140, bg=PAPER, fg=INK, scale=2, font=TINY, pad=(6, 8), z=3))
    y2 = y1 + 2 * 180 + 40
    for name, lab_ in [("row_gradient.png", "THE REAL GRADIENT ROW"), ("row_gradient_b.png", None)]:
        gs_ = shot(name)
        if gs_:
            st, sh_ = shot_strip(gs_, ROW_BOX, 40, y2, 990, z=4)
            b.append(st)
            if lab_:
                b.append(label(lab_, M, y2 - 30, bg=INK, fg=ORANGE, scale=2, font=LAB, z=6, rot=-2))
            y2 += sh_ + 16
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 10 replay + files

def slide_replay():
    field, fg = TEAL, INK
    b = [lockup(fg)]
    b.append(f'<div style="{box(M, 168, line_height=0)}">{px("IT DRAWS", 7, NUM, INK, PAPER)}</div>')
    b.append(f'<div style="{box(M, 168 + 19 * 7 + 6, line_height=0)}">{px("ITSELF.", 7, NUM, INK, PAPER)}</div>')
    b.append(para("The Editor records every stroke. Scrub the replay like a video, "
                  "then share the timelapse.", M, 470, 950, 36, fg, 620))
    y0 = 606
    for i in range(5):
        x = 30 + i * 206
        b.append(sticker(art_img(OLD / f"art/replay_s{i + 1}.png", w=184, h=184), x, y0, 192, 192, bg=INK, shadow=6))
    # a scrubber drawn in the campaign's own style (an illustration, not a screenshot)
    ys = y0 + 192 + 34
    b.append(f'<div style="{box(30, ys + 10, 1016, 28, background=INK)}"></div>')
    b.append(f'<div style="{box(34, ys + 14, 740, 20, background=YELLOW)}"></div>')
    b.append(sticker("", 760, ys - 6, 36, 60, bg=PAPER, shadow=5))
    y = ys + 96

    def row(title, items, y, bg, sc=6):
        out = [label(title, M, y, bg=INK, fg=PAPER, scale=3)]
        x, y = M, y + 58
        for t in items:
            w, h = label_w(t, sc, LAB, (14, 18), 4)
            if x + w > W - M + 4:
                x, y = M, y + h + 22
            out.append(label(t, x, y, bg=bg, fg=INK, scale=sc, pad=(14, 18), border=INK, shadow=INK))
            x += w + 18
        return "".join(out), y + label_w("X", sc, LAB, (14, 18), 4)[1]

    h1, y = row("TIMELAPSE OUT", ["MP4", "GIF", "WEBP"], y, YELLOW)
    b.append(h1)
    h2, y = row("OPENS", ["PNG", "GIF", "APNG", "WEBP", "JPEG", "BMP", ".MKPX"], y + 36, PAPER)
    b.append(h2)
    h3, y = row("SAVES", ["PNG", "GIF", "ANIMATED WEBP", "LAYERED .MKPX"], y + 36, PINK)
    b.append(h3)
    return field, fg, "".join(b)


# ------------------------------------------------------------------ feature graphic

def banner():
    w, h = 1024, 500
    b = [lockup(INK, 40, 34, 2)]
    b.append(f'<div style="{box(40, 118, line_height=0)}">{px("NOTHING", 5, NUM, INK, PAPER)}</div>')
    b.append(f'<div style="{box(40, 118 + 19 * 5 + 4, line_height=0)}">{px("LEFT OUT.", 5, NUM, INK, PAPER)}</div>')
    b.append(para("The pixel art editor with every tool on.", 40, 330, 620, 30, INK, 700))
    x = 40
    for t in ["34 TOOLS", "1,024 FRAMES", "128 LAYERS"]:
        b.append(label(t, x, 398, bg=INK, fg=YELLOW, scale=2, font=LAB, pad=(10, 12)))
        x += label_w(t, 2, LAB, (10, 12))[0] + 12
    tiles = everything_tiles()
    i = 0
    for r in range(5):
        for c in range(4):
            b.append(tiles[(i * 5 + 3) % len(tiles)](700 + c * 132 - (66 if r % 2 else 0) + 30, -60 + r * 132))
            i += 1
    return page("play_feature_graphic", w, h, YELLOW, "".join(b)), w, h


SLIDES = {
    "hero": (1, slide_hero),
    "unlocked": (2, slide_unlocked),
    "brushes": (3, slide_brushes),
    "patterns": (4, slide_patterns),
    "animation": (5, slide_animation),
    "type": (6, slide_type),
    "precision": (7, slide_precision),
    "club": (8, slide_club),
    "color": (9, slide_color),
    "replay": (10, slide_replay),
}


def build(picks):
    for name in picks:
        if name == "banner":
            p, w, h = banner()
            out = OUT / "play_feature_graphic.png"
            render(p, out, w, h)
        else:
            idx, fn = SLIDES[name]
            field, fg, body = fn()
            p = page(f"{idx:02d}_{name}", W, H, field, body, fg)
            out = OUT / "slides" / f"{idx:02d}_{name}.png"
            render(p, out, W, H)
        print("ok", out.relative_to(WALL))


if __name__ == "__main__":
    build(sys.argv[1:] or list(SLIDES) + ["banner"])
