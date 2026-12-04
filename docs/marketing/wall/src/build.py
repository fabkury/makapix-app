#!/usr/bin/env python3
"""The Wall: store slides for the Makapix Editor campaign "Nothing left out."

    cargo build -p makapix-cli --release
    python docs/marketing/wall/src/gen_walls.py                    # engine renders -> art/
    python docs/marketing/wall/src/build.py [options] [slide ...]  # slides -> out/

    --lang en,de,...   languages (default: all eight)
    --fmt play,...     formats (default: play, appstore, ipad; see kit.FORMATS)

Ten slides per language in three shapes, plus the Play feature graphic 1024x500:

    out/<lang>/play/      1080 x 1920   Play phones and 7-inch tablets
    out/<lang>/appstore/  1320 x 2868   App Store 6.9-inch iPhone
    out/<lang>/ipad/      2064 x 2752   App Store 13-inch iPad, Play 10-inch tablets
    out/<lang>/play_feature_graphic.png

Slide order = store order; Play takes the first eight, the App Store all ten.

Every slide is a flat color field, a giant pixel numeral set in a font the Text tool ships
(kit.NUM), a grotesque headline, and a wall of real things: engine renders (art/), the app's own
font and emoji assets (mkf.py), tool icons and screenshots of the real EditorPage (shots/,
made by app/tool/marketing_shots/wall_shots_test.dart, once per language), and credited
community art. A slide is laid out at 1080 wide for the height it is given: the header is the
same in every shape and the wall below it takes what is left.

The words come from copy/<lang>.json. Whatever the app itself names (a tool, an option, a blend
mode, a dither) is read from the app's ARB file of that language, never retyped.
"""
import json
import re
import sys

from PIL import Image

import mkf
from kit import *  # noqa: F401,F403  (the layout kit is this file's vocabulary)

W = 1080
M = 64  # page margin
LANGS = ["en", "de", "es", "fr", "pt", "ru", "ja", "zh"]
IDX = json.loads((ART / "index.json").read_text(encoding="utf-8"))
CLUB = OLD / "art/club"
CREDITS = json.loads((CLUB / "credits.json").read_text(encoding="utf-8"))
TOOLS = SHOTS / "tool_icons"
L10N = REPO / "app/lib/l10n"

LANG, T, ARB = "en", {}, {}


def load(lang):
    """Makes `lang` the language of the slides built next."""
    global LANG, T, ARB
    LANG = lang
    T = json.loads((SRC / "copy" / f"{lang}.json").read_text(encoding="utf-8"))
    ARB = json.loads((L10N / f"app_{lang}.arb").read_text(encoding="utf-8"))


def A(key, **kw):
    """A message of the app in the current language, its placeholders filled from `kw`."""
    s = ARB[key]
    for k, v in kw.items():
        s = s.replace("{" + k + "}", str(v))
    return s.replace(" ", " ")


def _fill(s):
    def sub(m):
        if m.group(1) not in ARB:
            return m.group(0)
        v = A(m.group(1))
        return v.lower() if m.group(2) else v
    return re.sub(r"\{(\w+)(\|l)?\}", sub, s)


def t(key):
    """Slide copy in the current language; {arbKey} and {arbKey|l} are filled from the app."""
    v = T[key]
    if isinstance(v, str):
        return _fill(v)
    return [[_fill(x) for x in e] if isinstance(e, list) else _fill(e) for e in v]


def U(s):
    return s.upper()


def shot(name):
    """The screenshot in the current language (English when that language has none)."""
    for p in ((SHOTS / LANG / name) if LANG != "en" else None, SHOTS / name):
        if p and p.exists():
            return p
    return None


# ------------------------------------------------------------------ shared blocks

def stat(num, x, y, scale, fg=INK, shadow=None, max_w=None):
    """A giant pixel numeral; returns (html, width, height)."""
    w, h = px_size(num, scale, NUM, shadow_d=1 if shadow else 0, max_w=max_w)
    return f'<div style="{box(x, y, line_height=0)}">{px(num, scale, NUM, fg, shadow, max_w=max_w)}</div>', w, h


def title(lines, x, y, scale, max_w, fg=INK, shadow=None, gap=6):
    """A pixel-type headline, every line at one scale (the largest at which the widest line
    fits `max_w`); returns (html, y of its bottom edge)."""
    rs = [resolve(U(l), NUM, scale, max_w) for l in lines]
    ratio = min(r[1] / resolve(U(l), NUM, scale)[1] for l, r in zip(lines, rs))
    out = []
    for l, (face, _) in zip(lines, rs):
        sc = max(1, int(resolve(U(l), NUM, scale)[1] * ratio))
        w, h = px_size(U(l), sc, face, shadow_d=1 if shadow else 0)
        out.append(f'<div style="{box(x, y, line_height=0)}">{px(U(l), sc, face, fg, shadow)}</div>')
        y += h + gap
    return "".join(out), y - gap


def pattern_tile(i, x, y, scale=4, bg=PAPER, shadow=6):
    item = IDX["patterns"][i]
    side = 24 * scale
    return sticker(art_img(ART / item["file"], scale), x, y, side + 8, side + 8, bg=bg, shadow=shadow)


def frame_at(path, i):
    im = Image.open(path)
    im.seek(min(i, getattr(im, "n_frames", 1) - 1))
    return im.convert("RGBA").copy()


def pic(im, w, h=None):
    """A PIL image as an <img> at w x h (nearest neighbor)."""
    return f'<img class="px" src="{uri_of(im)}" width="{w}" height="{h or w}">'


def tools_list():
    p = SHOTS / LANG / "tool_icons/tools.json" if LANG != "en" else TOOLS / "tools.json"
    return json.loads((p if p.exists() else TOOLS / "tools.json").read_text(encoding="utf-8"))


def tool_tile(t_, x, y, size=120, bg=PAPER, fg=INK, shadow=6, lab=True, z=None):
    icon = tint(TOOLS / f"{t_['dsl']}.png", fg)
    isz = int(size * (0.42 if lab else 0.56))
    inner = (f'<div style="display:flex;flex-direction:column;align-items:center;justify-content:center;'
             f'height:100%;gap:{int(size * 0.07)}px">'
             f'<img src="{uri_of(icon)}" width="{isz}" height="{isz}" style="display:block">')
    if lab:
        inner += px_block(U(t_["short"]), 2, TINY, fg, max_w=size - 14)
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


def tag(text, max_w, fg=PAPER, bg=INK, scale=2, font=TINY):
    """A caption bar along the bottom-left of a tile, on as many lines as it needs."""
    return (f'<div style="{box(0, None, None, None, b=0, background=bg, padding="6px 8px", line_height=0)}">'
            f'{px_block(U(text), scale, font, fg, max_w=max_w, align="flex-start")}</div>')


def card(head, note, visual, x, y, w, h, bg, right=False, note_w=None):
    """A feature card: a demo, a pixel-type title and (when `note` is given) one line of why
    it matters."""
    side = "right:14px;text-align:right" if right else "left:14px"
    inner = (f'<div style="{box(0, 0, w - 8, h - 8)}">{visual}</div>'
             f'<div style="position:absolute;bottom:14px;{side};max-width:{note_w or w - 36}px">'
             f'<div style="background:{INK};padding:8px 10px;line-height:0;display:inline-block">'
             f'{px_block(U(head), 2, LAB, PAPER, max_w=(note_w or w - 36) - 20, align="flex-start", gap=5)}</div>')
    if note:
        inner += (f'<div style="background:{PAPER};color:{INK};font-size:21px;font-weight:700;line-height:1.18;'
                  f'text-align:left;padding:7px 10px 8px;border:3px solid {INK};border-top:0">{note}</div>')
    inner += "</div>"
    return sticker(inner, x, y, w, h, bg=bg, shadow=8, extra="position:absolute")


def shot_img(path, crop_px, w):
    """A region of a real screenshot as an <img> `w` px wide; returns (html, height)."""
    im = Image.open(path).convert("RGB").crop(crop_px)
    h = round(w * im.height / im.width)
    return f'<img src="{uri_of(im.resize((w, h), Image.LANCZOS))}" width="{w}" height="{h}" style="display:block">', h


def center(html_inner, w, h):
    return (f'<div style="width:{w}px;height:{h}px;display:flex;align-items:center;'
            f'justify-content:center">{html_inner}</div>')


ROW_BOX = (0, 1925, 1236, 2060)     # the tool-options row in a 1236 x 2745 editor shot
GRID_BOX = (0, 2140, 1236, 2585)    # the tool grid with every tool shown
LOWER_BOX = (0, 1925, 1236, 2745)   # options row, palette and tool grid
PALETTE_BOX = (0, 2062, 1236, 2290)  # the two palette rows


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
            t_ = tools[(i * 7) % len(tools)]
            bg = bgs[i % len(bgs)]
            out.append(lambda x, y, t_=t_, bg=bg: tool_tile(t_, x, y, S, bg=bg))
        elif k == 1:
            out.append(emoji_tile(i // 8 + i, PAPER))
        elif k == 3:
            out.append(pat_tile(i // 8))
        elif k == 4:
            out.append(type_tile(i // 8, [MINT, PINK, PAPER, TEAL][i // 8 % 4]))
        else:
            out.append(grad_tile(i // 8))
    return out


def stat_row(stats, x, y, width, bg=PAPER):
    """The four counts of the hero, spread over `width`; returns (html, height)."""
    for ns in (4, 3):
        nat = [max(px_size(n, ns, NUM)[0], px_size(U(l), 2, TINY)[0]) for n, l in stats]
        gap = 22
        pad = (width - 8 - gap * (len(stats) - 1) - sum(nat)) // len(stats)
        if pad >= 16:
            break
    out = []
    nh = max(px_size(n, ns, NUM)[1] for n, _ in stats)
    for (num, lab), n in zip(stats, nat):
        w = n + pad
        inner = (f'<div style="{box(0, 16, w - 8, nh)};display:flex;justify-content:center;align-items:flex-start">{px(num, ns, NUM, INK)}</div>'
                 f'<div style="{box(0, nh + 30, w - 8)};display:flex;justify-content:center">{px(U(lab), 2, TINY, INK, max_w=w - 16)}</div>')
        out.append(sticker(inner, x, y, w, nh + 66, bg=bg, shadow=8, extra="position:absolute"))
        x += w + gap
    return "".join(out), nh + 66


def slide_hero(H):
    field, fg = YELLOW, INK
    b = [lockup(fg)]
    th, y = title(t("hero.title"), M, 168, 7, W - 2 * M, INK, PAPER)
    b.append(th)
    p, ph_ = para_fit(t("hero.sub"), M, y + 32, 950, 38, fg, 650, 3)
    b.append(p)
    y += 32 + ph_ + 38
    s, sh = stat_row(t("hero.stats"), M, y, W - 2 * M)
    b.append(s)
    y0 = y + sh + 58
    tiles = everything_tiles()
    pitch, i = 136, 0
    for r in range((H - y0) // pitch + 1):
        for c in range(9):
            tx = -62 + c * pitch + (68 if r % 2 else 0)
            b.append(tiles[i % len(tiles)](tx, y0 + r * pitch))
            i += 1
    hs = shot("editor_hero.png")
    if hs:
        avail = H - y0
        pw = 640 if avail > 1300 else 556 if avail > 800 else 500
        ph, _ = phone(hs, (W - pw) // 2, y0 - 8, pw, rot=-3, z=6)
        b.append(ph)
    b.append(credit_bar(t("hero.credit"), H))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 02 nothing locked

def slide_unlocked(H):
    field, fg = RED, INK
    b = [lockup(fg)]
    s, sw, sh = stat(U(t("unlocked.num")), M, 168, 8, fg, PAPER, max_w=500)
    b.append(s)
    hx = M + sw + 36
    h, _, hh = hl(t("unlocked.title"), hx, 156, W - M - hx, 110, fg, lh=0.9)
    b.append(h)
    y = max(168 + sh, 156 + hh) + 38
    p, ph_ = para_fit(t("unlocked.sub"), M, y, 950, 38, fg, 650, 3)
    b.append(p)
    y0 = y + ph_ + 62
    avail = H - y0
    if avail >= 1700:
        pitch, crop = 176, LOWER_BOX
    elif avail >= 1300:
        pitch, crop = 164, GRID_BOX
    else:
        pitch, crop = min(164, (avail - 10) // 6), None
    size = pitch - 14
    x0 = (W - (5 * pitch + size)) // 2 - 3
    tools = tools_list()
    extra = t("unlocked.extra")
    for i in range(36):
        r, c = divmod(i, 6)
        x, y = x0 + c * pitch, y0 + r * pitch
        if i < len(tools):
            b.append(tool_tile(tools[i], x, y, size, bg=PAPER if (r + c) % 2 == 0 else YELLOW))
        else:
            a, bb = extra[i - len(tools)]
            sc = min(resolve(U(w_), LAB, 4, size - 24)[1] / resolve(U(w_), LAB, 4)[1] for w_ in (a, bb))
            if min(int(resolve(U(w_), LAB, 4)[1] * sc) for w_ in (a, bb)) >= 2:
                words = "".join(px(U(w_), int(resolve(U(w_), LAB, 4)[1] * sc), resolve(U(w_), LAB, 4)[0], PAPER)
                                for w_ in (a, bb))
            else:       # too long for the headline face at a readable size: the caption face, which narrows
                words = "".join(px(U(w_), 2, TINY, PAPER, max_w=size - 20) for w_ in (a, bb))
            inner = (f'<div style="display:flex;flex-direction:column;align-items:center;justify-content:center;'
                     f'gap:10px;height:100%">{words}</div>')
            b.append(sticker(inner, x, y, size, size, bg=INK, shadow=6))
    y = y0 + 6 * pitch + 44
    ts = shot("editor_tools_all.png")
    if ts and crop:
        st, sh_ = shot_strip(ts, crop, 40, y, 990, z=4)
        b.append(st)
        b.append(label(U(t("unlocked.strip")), M, y - 30, bg=INK, fg=YELLOW, scale=2, font=LAB, z=6, rot=-2,
                       max_w=900))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 03 brushes

def brush_label(key):
    """What a brush demo is called, in the app's own words."""
    air = A("toolAirbrush")
    c = " : " if LANG == "fr" else ": "       # French sets a no-break space before a colon
    return {
        "pencil": A("toolPencil"), "brush": A("toolBrush"), "brush_aa": f'{A("toolBrush")} + AA',
        "air_dots": f'{air}{c}{A("optDots")}', "air_soft": f'{air}{c}{A("optSoft")}',
        "air_mist": f'{air}{c}{A("optMist")}', "pattern": A("optPattern"),
        "pattern_hatch": A("patCrosshatch", size=2).split(" · ")[0], "brush_sq": A("optSquare"),
        "eraser": A("toolEraser"), "eraser_soft": f'{A("toolEraser")}{c}{A("optSoft")}',
        "dodge": A("toolDodge"), "burn": A("toolBurn"), "blur": A("toolBlur"),
    }[key]


def ladder_crop(limit, height=34):
    """The first sizes of the round size ladder, cut in a gap between two dots."""
    im = Image.open(ART / IDX["sizes_round"]["file"]).convert("RGBA")
    alpha = im.getchannel("A")
    cut = max(x for x in range(8, min(limit, im.width)) if alpha.crop((x, 0, x + 1, im.height)).getbbox() is None)
    return im.crop((0, im.height - height, cut, im.height))


def slide_brushes(H):
    field, fg = VIOLET, PAPER
    b = [lockup(fg)]
    s, sw, sh = stat(U(t("brushes.num")), M, 160, 10, PAPER, INK, max_w=W - 2 * M)
    b.append(s)
    h, _, hh = hl(t("brushes.title"), M, 160 + sh + 22, 950, 84, fg)
    b.append(h)
    y = 160 + sh + 22 + hh + 16
    p, ph_ = para_fit(t("brushes.sub"), M, y, 950, 33, fg, 600, 3)
    b.append(p)
    y0 = y + ph_ + 34
    avail = H - y0
    order = ["pencil", "brush", "brush_aa", "air_dots", "air_soft", "air_mist", "pattern", "pattern_hatch",
             "brush_sq", "eraser", "eraser_soft", "dodge", "burn", "blur"]
    by = {c["key"]: c for c in IDX["brushes"]}
    strips = ["row_brush_b.png", "row_eraser.png", "row_airbrush.png"][:3 if avail > 1600 else 1]
    if avail < 1000:
        cols, rows, sc, gx, gy = 5, 3, 3, 14, 18
    else:
        cols, rows, sc, gx, gy = 3, 5, 5, 18, 20
    cw = (W - 2 * 30 - (cols - 1) * gx - 6) // cols
    aw, ah = 64 * sc, 32 * sc
    ch = max(ah + 46, min(ah + 110, (avail - 44 - len(strips) * 134 - 16 - rows * gy) // rows))
    x0 = 30

    def cell(i):
        r, c = divmod(i, cols)
        return x0 + c * (cw + gx), y0 + r * (ch + gy)

    for i, k in enumerate(order):
        x, y = cell(i)
        inner = (f'<div style="{box((cw - 8 - aw) // 2, max(0, (ch - 8 - 30 - ah) // 2))}">{art_img(ART / by[k]["file"], sc)}</div>'
                 + tag(brush_label(k), cw - 30))
        b.append(sticker(inner, x, y, cw, ch, bg=PAPER, shadow=7, extra="position:absolute"))
    # the fifteenth cell closes the grid: the first sizes of the ladder, one dot per size
    x, y = cell(len(order))
    lsc = 2 if cw >= 300 else 1
    ladder = ladder_crop((cw - 30) // lsc)
    inner = (f'<div style="{box((cw - 8 - ladder.width * lsc) // 2, max(6, (ch - 8 - 34 - ladder.height * lsc) // 2))}">'
             f'{pic(ladder, ladder.width * lsc, ladder.height * lsc)}</div>' + tag(t("brushes.sizes"), cw - 30))
    b.append(sticker(inner, x, y, cw, ch, bg=YELLOW, shadow=7, extra="position:absolute"))
    y = y0 + rows * (ch + gy) + 44
    for i, name in enumerate(strips):
        rs = shot(name)
        if not rs:
            continue
        st, sh_ = shot_strip(rs, ROW_BOX, 40, y, 990, z=4)
        b.append(st)
        if i == 0:
            b.append(label(U(t("brushes.strip")), M, y - 30, bg=YELLOW, fg=INK, scale=2, font=LAB, z=6, rot=-2,
                           max_w=900))
        y += sh_ + 16
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 04 patterns + dither

def dither_label(tok):
    """A gradient dither's name, as the app's Dither page writes it."""
    m = re.fullmatch(r"(hlines|vlines|diag|halftone)?(\d+)", tok)
    if m:
        kind, n = m.group(1), m.group(2)
        if kind is None:
            return t("dither.bayer").replace("{n}", n)
        key = {"hlines": "ditherHorizontal", "vlines": "ditherVertical", "diag": "ditherDiagonal",
               "halftone": "ditherHalftone"}[kind]
        return A(key, n=n)
    return A({"blue": "ditherBlueNoise", "noise": "ditherWhiteNoise", "ign": "ditherGradientNoise"}[tok])


def slide_patterns(H):
    field, fg = MINT, INK
    b = [lockup(fg)]
    s, sw, sh = stat(t("patterns.num"), M, 168, 14, fg, PAPER)
    b.append(s)
    hx = M + sw + 40
    h, _, hh = hl(t("patterns.title"), hx, 170, W - M - hx, 84, fg, lh=0.94)
    b.append(h)
    y = max(168 + sh, 170 + hh) + 26
    p, ph_ = para_fit(t("patterns.sub"), M, y, 950, 34, fg, 600, 3)
    b.append(p)
    y0 = y + ph_ + 40
    avail = H - y0
    compact, tall = avail < 1000, avail > 1600
    if compact:
        sc, cols = 2, 15
    else:
        sc, cols = 4, 9
    pitch = 24 * sc + 8 + (12 if compact else 12)
    x0 = (W - (cols * pitch - 12)) // 2 - 3
    rows = (45 + cols - 1) // cols
    for i in range(45):
        r, c = divmod(i, cols)
        b.append(pattern_tile(i, x0 + c * pitch, y0 + r * pitch, sc, shadow=5 if compact else 6))
    y1 = y0 + rows * pitch + (14 if compact else 30)
    l1, l2 = U(t("patterns.dithers")), U(t("patterns.exact"))
    lsc = 3
    while lsc > 1 and label_w(l1, lsc)[0] + label_w(l2, lsc)[0] + 14 > W - 2 * M:
        lsc -= 1
    b.append(label(l1, M, y1, bg=INK, fg=MINT, scale=lsc))
    b.append(label(l2, M + label_w(l1, lsc)[0] + 14, y1, bg=PAPER, fg=INK, scale=lsc))
    y2 = y1 + label_w(l1, lsc)[1] + 22
    ramps = [d for d in IDX["dithers"] if d["token"] != "0"]
    rcols = 3 if compact else 2
    rrows = (len(ramps) + rcols - 1) // rcols
    left = H - y2 - (250 if tall else 20)
    rp = max(74, min(104, left // rrows))
    rx = (W - (3 * 314 - 18)) // 2 if compact else 24
    for i, d in enumerate(ramps):
        r, c = divmod(i, rcols)
        x, y = rx + c * 314, y2 + r * rp
        b.append(sticker(art_img(ART / d["file"], 3), x, y, 296, 56, bg=INK, shadow=5))
        b.append(f'<div style="{box(x + 2, y + 60, line_height=0)}">{px(U(dither_label(d["token"])), 2, TINY, INK, max_w=300)}</div>')
    if tall:   # room for one more row: the same gradient through three dithers
        yg = y2 + rrows * rp + 20
        for i, g in enumerate([g for g in IDX["gradients"] if g["dither"] != "0"][:3]):
            b.append(sticker(art_img(ART / g["file"], 4), 24 + i * 212, yg, 200, 200, bg=INK, shadow=7))
    ps = shot("dither_page.png")
    if ps and not compact:
        pw = 400 if tall else 380
        ph, _ = phone(ps, 664, y2 + 6, pw, rot=4, z=7)
        b.append(ph)
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 05 animation

ANIM_ROWS = [
    (CLUB / "fairy_flower.webp", "Badguy", 53, 0), (CLUB / "fairy_flower.webp", None, 53, 8),
    (CLUB / "chess3d.webp", "m o n s t e r", 85, 0), (CLUB / "chess3d.webp", None, 85, 8),
    (OLD / "art/fab/fall_into_place.webp", "Fab", 92, 0), (CLUB / "daydream.webp", "m o n s t e r", 86, 0),
    (CLUB / "brave_bear.webp", "Badguy", 21, 0), (CLUB / "cozy_blizzard.webp", "Badguy", 16, 0),
    (OLD / "art/fab/homologous_cycles.webp", "Fab", 92, 0),
    (CLUB / "daydream.webp", None, 86, 8), (OLD / "art/fab/fall_into_place.webp", None, 92, 8),
    (OLD / "art/fab/homologous_cycles.webp", None, 92, 8),
]


def slide_animation(H):
    field, fg = BLUE, PAPER
    b = [lockup(fg)]
    s, sw, sh = stat(t("animation.num"), M, 152, 10, PAPER, INK)
    b.append(s)
    h, _, hh = hl(t("animation.title"), M, 152 + sh + 8, 950, 78, fg)
    b.append(h)
    y = 152 + sh + 8 + hh + 14
    p, ph_ = para_fit(t("animation.sub"), M, y, 950, 33, fg, 600, 3)
    b.append(p)
    y0 = y + ph_ + 46
    size, pitch, x0 = 126, 140, -16
    shown = ANIM_ROWS[:min(len(ANIM_ROWS), (H - 44 - y0 + pitch - 1) // pitch)]
    for r, (path, handle, n, off) in enumerate(shown):
        im = Image.open(path)
        two = sum(1 for a in shown if a[0] == path)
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
    compact = H - y0 < 900
    fs = shot("frames_page.png")
    if fs:
        pw = 400 if compact else 480
        ph, _ = phone(fs, W - pw - 52, y0 + (110 if compact else 190), pw, rot=4, z=7)
        b.append(ph)
    labs = t("animation.labels")
    x, y = M - 20, H - 44 - len(labs) * 80 - 20
    for tx, (bg, rot) in zip(labs, [(YELLOW, -3), (PAPER, 2), (PINK, -2), (MINT, 3)]):
        b.append(label(U(tx), x, y, bg=bg, fg=INK, scale=3, rot=rot, border=INK, shadow=INK, z=8, max_w=860))
        y += 80
        x += 18
    b.append(credit_bar(t("animation.credit"), H))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 06 type + emoji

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


def flow_rows(items, x0, y0, right, row_h, gap=8, pad=10, bgs=(PAPER,), max_rows=None):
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
            if max_rows and row >= max_rows:
                return "".join(out), y + row_h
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


def count_block(b, num, scale, lines, sub, y, fg):
    """A numeral with its headline and one sentence to the right; returns the y below it."""
    s, sw, sh = stat(num, M, y + 4, scale, fg, PAPER)
    b.append(s)
    hx = M + sw + 30
    h, _, hh = hl(lines, hx, y, W - M - hx, 110, fg)
    b.append(h)
    p, ph_ = para_fit(sub, hx + 2, y + hh + 12, W - M - hx, 29, fg, 650, 3)
    b.append(p)
    return max(y + 4 + sh, y + hh + 12 + ph_)


def slide_type(H):
    field, fg = PINK, INK
    b = [lockup(fg)]
    y = count_block(b, t("type.num"), 11, t("type.title"), t("type.sub"), 148, fg) + 28
    avail = H - y
    if avail < 1150:
        cap, row_h, max_rows = 22, 46, 6
    elif avail > 1800:
        cap, row_h, max_rows = 26, 54, None
    else:
        cap, row_h, max_rows = 22, 46, None
    rows_html, yend = flow_rows(font_stickers(cap), -12, y, W, row_h, max_rows=max_rows,
                                bgs=(PAPER, PAPER, YELLOW, PAPER, MINT, PAPER))
    b.append(rows_html)
    y = count_block(b, t("emoji.num"), 8, t("emoji.title"), t("emoji.sub"), yend + 26, fg) + 26
    sheet = emoji_sheet()
    b.append(sticker(pic(sheet, sheet.width * 2, sheet.height * 2), -12, y, sheet.width * 2 + 8,
                     sheet.height * 2 + 8, bg=PAPER, shadow=0))
    es = shot("emoji_picker.png")
    if es:
        pw = 320 if avail < 1150 else 380
        ph, _ = phone(es, W - pw - 40, y + 40, pw, rot=4, z=7)
        b.append(ph)
    b.append(credit_bar(t("type.credit"), H))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 07 precision

def grid_bg():
    return ("background-image:linear-gradient(#15131A1c 2px, transparent 2px),"
            "linear-gradient(90deg, #15131A1c 2px, transparent 2px);background-size:40px 40px;"
            "background-position:-2px -2px")


def cap(text, x, bottom, max_w, scale=2):
    """A caption that sits on the bottom-left of a tile whose inside ends at `bottom`; it takes a
    second line before it takes a narrower face, and a narrower face before a smaller size."""
    lines = px_lines(text, scale, TINY, max_w)
    hgt = sum(px_size(l, scale, TINY, max_w=max_w)[1] for l in lines) + 3 * (len(lines) - 1) + 12
    return (f'<div style="position:absolute;left:{x}px;top:{bottom - hgt}px;background:{PAPER};'
            f'padding:6px 8px;line-height:0;z-index:3">'
            f'{px_block(text, scale, TINY, INK, max_w=max_w, align="flex-start")}</div>')


def captioned(caption, visual):
    return (f'<div style="display:flex;flex-direction:column;align-items:center;gap:8px">'
            f'{px(U(caption), 2, TINY, INK)}{visual}</div>')


def slide_precision(H):
    field, fg = PAPER, INK
    b = [f'<div style="{box(0, 0, W, H)};{grid_bg()}"></div>', lockup(fg)]
    s, sw, sh = stat(U(t("precision.num")), M, 160, 9, fg, YELLOW)
    b.append(s)
    hx = M + sw + 36
    h, _, hh = hl(t("precision.title"), hx, 150, W - M - hx, 96, fg, lh=0.93)
    b.append(h)
    y = max(160 + sh, 150 + hh) + 26
    p, ph_ = para_fit(t("precision.sub"), M, y, 950, 35, fg, 620, 3)
    b.append(p)
    y0 = y + ph_ + 42
    avail = H - y0
    compact = avail < 1100
    cols, rows = (3, 2) if compact else (2, 3)
    gx, gy = (18, 20) if compact else (24, 26)
    x0 = 44 if compact else 60
    full = W - 2 * x0 - 8
    cw = (full - (cols - 1) * gx) // cols
    # the lead card: a real isometric line draft, both ends on precision reticles
    head, note = t("precision.reticles")
    lead = shot("constrain_iso.png")
    v, vh = shot_img(lead, (0, 960, 1236, 1330) if compact else (0, 892, 1236, 1400), full - 8)
    b.append(card(head, None if compact else note, v, x0, y0, full, vh + 8, INK, right=True, note_w=470))
    y1 = y0 + vh + 8 + gy
    chh = (H - y1 - 20 - (rows - 1) * gy) // rows
    chh = min(chh, 460)
    va = chh - 8 - (56 if compact else 118)     # the height a demo has above its caption

    def cell(i):
        r, c = divmod(i, cols)
        return x0 + c * (cw + gx), y1 + r * (chh + gy)

    def top(visual):
        return center(visual, cw - 8, va)

    vis = []
    ssc = max(2, min(6, (va - 10) // 48))
    vis.append(("precision.mirror", top(art_img(ART / IDX["symmetry"]["file"], ssc)), INK))
    tile = Image.open(ART / IDX["wrap"]["file"]).convert("RGBA")
    nx, ny = (cw - 8) // 96 + 1, chh // 96 + 1
    rep = Image.new("RGBA", (tile.width * nx, tile.height * ny))
    for ty in range(ny):
        for tx in range(nx):
            rep.alpha_composite(tile, (tx * tile.width, ty * tile.height))
    vis.append(("precision.wrap", pic(rep, rep.width * 3, rep.height * 3), BLUE))
    rs = max(96, min(192, (cw - 8 - 30) // 2, va - 34))
    rot = (f'<div style="display:flex;gap:10px">'
           f'{captioned(t("precision.plain"), art_img(OLD / "art/rot_nearest.png", w=rs, h=rs))}'
           f'{captioned("cleanEdge", art_img(OLD / "art/rot_cleanedge.png", w=rs, h=rs))}</div>')
    vis.append(("precision.cleanedge", top(rot), PINK))
    sz = IDX["sizes_square"]
    szw = cw - 32
    vis.append(("precision.sizes", top(art_img(ART / sz["file"], w=szw, h=round(szw * 70 / 305))), YELLOW))
    so = shot("select_ops_b.png")
    sv, svh = shot_img(so, (120, 630, 1116, 890), cw - 8)
    rv, rvh = shot_img(so, (0, 1928, 1236, 2058), cw - 8)
    vis.append(("precision.select", top(rv) if compact else f'{rv}<div style="{box(0, rvh)}">{sv}</div>', INK))
    asc = 3 if cw >= 420 else 2 if cw >= 290 else 1
    aa = (f'<div style="display:flex;gap:14px">'
          f'{captioned("AA " + A("patternOffLabel"), art_img(ART / "brushes/brush.png", asc))}'
          f'{captioned("AA " + A("patternOnLabel"), art_img(ART / "brushes/brush_aa.png", asc))}</div>')
    vis.append(("precision.aa", top(aa), MINT))
    for i, (key, v, bg) in enumerate(vis):
        head, note = t(key)
        x, y = cell(i)
        b.append(card(head, None if compact else note, v, x, y, cw, chh, bg))
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 08 club

def slide_club(H):
    field, fg = INK, PAPER
    b = [lockup(fg)]
    th, y = title(t("club.title"), M, 168, 8, W - 2 * M, YELLOW, gap=10)
    b.append(th)
    p, ph_ = para_fit(t("club.sub"), M, y + 30, 950, 35, fg, 600, 4)
    b.append(p)
    y0 = y + 30 + ph_ + 48
    order = [("daydream", 0), ("seaside_city", 0), ("fairy_flower", 30), ("chess3d", 0),
             ("cozy_blizzard", 0), ("night_island", 0), ("mr_tritium", 0), ("yellow_tang", 0),
             ("brave_bear", 0), ("senna_fixed", 0), ("chess3d", 40), ("seaside_city", 0),
             ("yellow_tang", 0), ("fairy_flower", 44), ("cozy_blizzard", 8), ("night_island", 0),
             ("mr_tritium", 3), ("daydream", 40), ("brave_bear", 10), ("senna_fixed", 0)]
    size, pitch = 256, 286
    for i in range(4 * ((H - y0) // pitch + 1)):
        r, c = divmod(i, 4)
        k, fr = order[(i + (r // 5) * 2) % len(order)]
        b.append(art_tile(k, -30 + c * pitch, y0 + r * pitch, size, shadow=0, ink=PAPER, frame=fr))
    compact = H - y0 < 900
    prof = OLD / "shots" / LANG / "club_profile.png"
    pw = 400 if compact else 470
    ph, _ = phone(prof, W - pw - 50, y0 + (90 if compact else 160), pw, rot=4, z=7, ink="#2A2733", shadow=0,
                  crop=(0, 0.062, 1, 1))
    b.append(ph)
    x, y = M - 16, H - 390
    for tx, (bg, rot) in zip(t("club.labels"), [(YELLOW, -3), (PINK, 2), (MINT, -2)]):
        b.append(label(U(tx), x, y, bg=bg, fg=INK, scale=5, rot=rot, border=INK, shadow=PAPER, z=8, max_w=560))
        y += 106
        x += 26
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 09 color

def slide_color(H):
    field, fg = ORANGE, INK
    b = [lockup(fg)]
    y = 160
    for num, text in t("color.rows"):
        s, sw, sh = stat(num, M, y, 7, fg, PAPER)
        b.append(s)
        h, hs, hh = hl([text], M + 232, y, W - M - (M + 232), 96, fg)
        b.append(f'<div style="{box(0, (126 - hh) // 2 - 6)}">{h}</div>')
        y += 136
    p, ph_ = para_fit(t("color.sub"), M, y + 12, 950, 33, fg, 620, 3)
    b.append(p)
    y0 = y + 12 + ph_ + 30
    avail = H - y0
    compact, tall = avail < 1000, avail > 1500
    smooth = [g for g in IDX["gradients"] if g["dither"] == "0"]
    dith = [g for g in IDX["gradients"] if g["dither"] != "0"]
    grows = [smooth] if compact else [smooth, dith]
    for r, row in enumerate(grows):
        for c, g in enumerate(row[:5]):
            x = 14 + c * 212
            b.append(sticker(art_img(ART / g["file"], 4), x, y0 + r * 214, 200, 200, bg=INK, shadow=7))
            tx = A("opt" + g["mode"]) if r == 0 else "+ " + A("optDither")
            b.append(label(U(tx), x, y0 + r * 214 + 172, bg=PAPER, fg=INK, scale=2, font=TINY, pad=(6, 8), z=3,
                           max_w=176))
    y1 = y0 + len(grows) * 214 + (10 if compact else 22)
    bt, bp = (150, 160) if compact else (168, 180)
    for i, m in enumerate(IDX["blend"]):
        r, c = divmod(i, 6)
        x = 14 + c * 177
        b.append(sticker(art_img(ART / m["file"], w=bt - 8, h=bt - 8), x, y1 + r * bp, bt, bt, bg=INK, shadow=6))
        b.append(cap(U(A("blend" + m["mode"])), x, y1 + r * bp + bt - 2, bt - 24))
    x = 14 + 5 * 177
    chk = ("background-image:linear-gradient(45deg,#bbb 25%,transparent 25%,transparent 75%,#bbb 75%),"
           "linear-gradient(45deg,#bbb 25%,transparent 25%,transparent 75%,#bbb 75%);"
           "background-size:20px 20px;background-position:0 0,10px 10px;background-color:#eee")
    inner = (f'<div style="{box(0, 0, bt - 8, bt - 8)};{chk}"></div>'
             f'<div style="{box(0, 0, bt - 8, bt - 8)};background:linear-gradient(90deg,{VIOLET},{VIOLET}00)"></div>')
    b.append(sticker(inner, x, y1 + bp, bt, bt, bg=PAPER, shadow=6, extra="position:absolute"))
    b.append(cap(U(t("color.alpha")), x, y1 + bp + bt - 2, bt - 24))
    y2 = y1 + 2 * bp + (30 if compact else 40)
    strips = [("row_gradient.png", ROW_BOX, True)]
    if not compact:
        strips.append(("row_gradient_b.png", ROW_BOX, False))
    if tall:
        strips.append(("editor_hero.png", PALETTE_BOX, False))
        strips.append(("row_airbrush.png", ROW_BOX, False))
    for name, crop, lab_ in strips:
        gs_ = shot(name)
        if gs_ and y2 < H - 60:
            st, sh_ = shot_strip(gs_, crop, 40, y2, 990, z=4)
            b.append(st)
            if lab_:
                b.append(label(U(t("color.strip")), M, y2 - 30, bg=INK, fg=ORANGE, scale=2, font=LAB, z=6, rot=-2,
                               max_w=900))
            y2 += sh_ + 16
    return field, fg, "".join(b)


# ------------------------------------------------------------------ 10 replay + files

def slide_replay(H):
    field, fg = TEAL, INK
    b = [lockup(fg)]
    th, y = title(t("replay.title"), M, 168, 7, W - 2 * M, INK, PAPER)
    b.append(th)
    p, ph_ = para_fit(t("replay.sub"), M, y + 30, 950, 36, fg, 620, 3)
    b.append(p)
    y0 = y + 30 + ph_ + 44
    for i in range(5):
        x = 30 + i * 206
        b.append(sticker(art_img(OLD / f"art/replay_s{i + 1}.png", w=184, h=184), x, y0, 192, 192, bg=INK, shadow=6))
    # a scrubber drawn in the campaign's own style (an illustration, not a screenshot)
    ys = y0 + 192 + 34
    b.append(f'<div style="{box(30, ys + 10, 1016, 28, background=INK)}"></div>')
    b.append(f'<div style="{box(34, ys + 14, 740, 20, background=YELLOW)}"></div>')
    b.append(sticker("", 760, ys - 6, 36, 60, bg=PAPER, shadow=5))
    ytop = ys + 96
    groups = [(t("replay.out"), ["MP4", "GIF", "WEBP"], YELLOW),
              (t("replay.opens"), ["PNG", "GIF", "APNG", "WEBP", "JPEG", "BMP", ".MKPX"], PAPER),
              (t("replay.saves"), ["PNG", "GIF", U(t("replay.animated_webp")), U(t("replay.layered_mkpx"))], PINK)]
    rp = shot("replay_page.png")
    strip_h = 0
    if rp and H - ytop > 1300:      # the tall shape has room for the real replay controls
        strip_h = round(990 * (2745 - 2420) / 1236) + 10 + 50

    inline = H - ytop < 700      # the short shape: a group's name leads its first line

    def lay(sc):
        out, y = [], ytop
        tsc = 3 if sc >= 5 else 2
        for head, items, bg in groups:
            hw, hh_ = label_w(U(head), tsc, max_w=900)
            # a row is as tall as its tallest label (another script's face can be taller)
            ih = max(label_w(it, sc, LAB, (14, 18), 4, max_w=880)[1] for it in items)
            if inline:
                out.append(label(U(head), M, y + (ih - hh_) // 2, bg=INK, fg=PAPER, scale=tsc, max_w=900))
                x = M + hw + 18
            else:
                out.append(label(U(head), M, y, bg=INK, fg=PAPER, scale=tsc, max_w=900))
                x, y = M, y + hh_ + 14
            for it in items:
                w, h = label_w(it, sc, LAB, (14, 18), 4, max_w=880)
                if x + w > W - M + 4:
                    x, y = M, y + ih + 22
                out.append(label(it, x, y, bg=bg, fg=INK, scale=sc, pad=(14, 18), border=INK, shadow=INK, max_w=880))
                x += w + 18
            y += ih + (36 if sc >= 5 else 26)
        return "".join(out), y

    for sc in (7, 6, 5, 4, 3, 2):
        html_, yend = lay(sc)
        if yend + strip_h <= H - 16:
            break
    b.append(html_)
    if strip_h:
        st, _ = shot_strip(rp, (0, 2420, 1236, 2745), 40, yend + 34, 990, z=4)
        b.append(st)
    return field, fg, "".join(b)


# ------------------------------------------------------------------ feature graphic

def banner(w=1024, h=500, name="feature_graphic"):
    """The landscape piece: Play's feature graphic (1024x500), or the link card (1200x630)."""
    big = h > 560
    tw = w - 404
    b = [lockup(INK, 40, 34, 2)]
    th, y = title(t("hero.title"), 40, 118 if not big else 130, 6 if big else 5, tw, INK, PAPER, gap=4)
    b.append(th)
    p, ph_ = para_fit(t("banner.sub"), 40, y + (26 if big else 18), tw, 36 if big else 30, INK, 700, 2)
    b.append(p)
    stats = t("hero.stats")
    chips = [U(f"{n}{T.get('banner.join', ' ')}{l}") for n, l in (stats[3], stats[1], stats[2])]
    sc = 2
    while sc > 1 and sum(label_w(c, sc, LAB, (10, 12))[0] + 12 for c in chips) > tw + 20:
        sc -= 1
    x = 40
    for c in chips:
        b.append(label(c, x, h - 96, bg=INK, fg=YELLOW, scale=sc, font=LAB, pad=(10, 12)))
        x += label_w(c, sc, LAB, (10, 12))[0] + 12
    tiles = everything_tiles()
    i = 0
    for r in range((h + 60) // 132 + 1):
        for c in range(4):
            b.append(tiles[(i * 5 + 3) % len(tiles)](w - 324 + c * 132 - (66 if r % 2 else 0) + 30, -60 + r * 132))
            i += 1
    return page(f"{LANG}_{name}", w, h, YELLOW, "".join(b), lang=LANG), w, h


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


def copy_chars(lang):
    """Every character a language's slides set in the text face (for the CJK font subset)."""
    load(lang)

    def walk(v):
        if isinstance(v, str):
            yield from _fill(v)
        elif isinstance(v, list):
            for e in v:
                yield from walk(e)
    return {c for k, v in T.items() if not k.startswith("_") for c in walk(v)}


def build(picks, langs, fmts):
    for lang in langs:
        if lang in CJK:
            cjk_subset(lang, copy_chars(lang))
        load(lang)
        for name in picks:
            if name in ("banner", "card"):
                p, w, h = banner() if name == "banner" else banner(1200, 630, "social_card")
                out = OUT / lang / ("play_feature_graphic.png" if name == "banner" else "social_card.png")
                render(p, out, w, h)
                print("ok", out.relative_to(WALL), flush=True)
                continue
            idx, fn = SLIDES[name]
            for fmt in fmts:
                H, ow, oh = FORMATS[fmt]
                field, fg, body = fn(H)
                p = page(f"{lang}_{fmt}_{idx:02d}_{name}", W, H, field, body, fg, lang=LANG)
                out = OUT / lang / fmt / f"{idx:02d}_{name}.png"
                render(p, out, W, H, ow, oh)
                print("ok", out.relative_to(WALL), flush=True)


if __name__ == "__main__":
    args, langs, fmts = [], LANGS, list(STORE)
    it = iter(sys.argv[1:])
    for a in it:
        if a == "--lang":
            langs = next(it).split(",")
        elif a == "--fmt":
            fmts = next(it).split(",")
        else:
            args.append(a)
    build(args or list(SLIDES) + ["banner"], langs, fmts)
