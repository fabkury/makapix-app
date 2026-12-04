"""Layout kit for the Wall campaign: the palette, pixel type drawn from the Editor's own
bundled fonts, sticker tiles, the phone frame, and the HTML page + headless-Chrome render."""
import base64
import html
import io
import os
import subprocess
import sys
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageFont

import mkf

SRC = Path(__file__).resolve().parent
WALL = SRC.parent
REPO = WALL.parents[2]
SHOTS = WALL / "shots"
OLD = WALL.parent            # docs/marketing: the earlier set's art and phone shots
CHROME = Path("C:/Program Files/Google/Chrome/Application/chrome.exe")

# The campaign comes in two palettes, picked with WALL_THEME (default "wall"):
#   wall     the clean break: ten saturated fields.            -> art/, out/
#   makapix  the same walls in the app's own colors.           -> makapix/art, makapix/out
# The color names are ROLES. Layouts are written against the "wall" palette, and every other
# palette keeps each role in the same lightness class (INK text sits on YELLOW, RED, MINT,
# PINK, ORANGE, TEAL and PAPER; PAPER text sits on VIOLET, BLUE and INK), so no layout changes.
THEME = os.environ.get("WALL_THEME", "wall")
PALETTES = {
    "wall": dict(INK="#15131A", PAPER="#F5F0E6", YELLOW="#FFD21F", RED="#FF5A3C", VIOLET="#7C5CFF",
                 MINT="#2FDCA0", BLUE="#2D6BFF", PINK="#FF77B7", ORANGE="#FF9A1F", TEAL="#19C4C9",
                 SELECT="#FFD21F"),
    # Makapix: the app's near-black and ice white, its blue (#4080C0, the theme seed), and
    # lighter and deeper steps of that same blue.
    "makapix": dict(INK="#0E1116", PAPER="#F2F6FA", YELLOW="#4080C0", RED="#A9CDF0", VIOLET="#1B3452",
                    MINT="#C8D6E6", BLUE="#2A5A8C", PINK="#8FB4DC", ORANGE="#6C9BD2", TEAL="#B7C7D8",
                    SELECT="#A9CDF0"),
}
PALETTE = PALETTES[THEME]
INK, PAPER, YELLOW, RED, VIOLET = (PALETTE[k] for k in ("INK", "PAPER", "YELLOW", "RED", "VIOLET"))
MINT, BLUE, PINK, ORANGE, TEAL = (PALETTE[k] for k in ("MINT", "BLUE", "PINK", "ORANGE", "TEAL"))
SELECT = PALETTE["SELECT"]   # the border of a selected tile

VAR = WALL if THEME == "wall" else WALL / THEME
ART = VAR / "art"
OUT = VAR / "out"
BUILD = SRC / ("_build" if THEME == "wall" else f"_build_{THEME}")
PAGE = WALL / "page" / THEME

NUM = "vexed.extra_thick"      # the big numerals and pixel headlines
LAB = "vexed.tomorrow_night"   # small pixel labels
TINY = "cjk.boutique.9x9bold"  # tiny pixel captions (BoutiqueBitmap 9x9 Bold, SIL OFL)


def rgba(hexcolor, a=255):
    h = hexcolor.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)


def uri_of(im):
    buf = io.BytesIO()
    im.save(buf, "PNG", optimize=True)
    return "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode()


@lru_cache(None)
def file_uri(path):
    p = Path(path)
    mime = {".png": "image/png", ".webp": "image/webp", ".jpg": "image/jpeg"}[p.suffix.lower()]
    return f"data:{mime};base64," + base64.b64encode(p.read_bytes()).decode()


def style(**kw):
    return ";".join(f"{k.replace('_', '-')}:{v}" for k, v in kw.items() if v is not None)


def box(x=None, y=None, w=None, h=None, r=None, b=None, **kw):
    """Inline style for an absolutely placed box (px)."""
    d = {"position": "absolute"}
    for k, v in (("left", x), ("top", y), ("width", w), ("height", h), ("right", r), ("bottom", b)):
        if v is not None:
            d[k] = f"{v}px"
    d.update({k.replace("_", "-"): v for k, v in kw.items() if v is not None})
    return ";".join(f"{k}:{v}" for k, v in d.items())


# ---------------------------------------------------------------- pixel type

def px_image(text, font=NUM, color=INK, spacing=0):
    return mkf.face(font).image(text, rgba(color), spacing)


def px(text, scale, font=NUM, color=INK, shadow=None, shadow_d=1, spacing=0, extra=""):
    """A line of pixel type as an <img>, `scale` screen px per font pixel. `shadow` adds a hard
    offset copy `shadow_d` font pixels down-right, in that color."""
    im = px_image(text, font, color, spacing)
    if shadow:
        sh = px_image(text, font, shadow, spacing)
        both = Image.new("RGBA", (im.width + shadow_d, im.height + shadow_d), (0, 0, 0, 0))
        both.alpha_composite(sh, (shadow_d, shadow_d))
        both.alpha_composite(im, (0, 0))
        im = both
    return (f'<img class="px" src="{uri_of(im)}" width="{im.width * scale}" '
            f'height="{im.height * scale}" style="{extra}">')


def px_size(text, scale, font=NUM, spacing=0, shadow_d=0):
    im = px_image(text, font, INK, spacing)
    return ((im.width + shadow_d) * scale, (im.height + shadow_d) * scale)


def art_img(path, scale=None, w=None, h=None, extra="", cls="px"):
    """An image file as an <img>; `scale` multiplies its own pixel size (nearest neighbor)."""
    p = Path(path)
    if scale is not None:
        iw, ih = Image.open(p).size
        w, h = iw * scale, ih * scale
    wh = (f' width="{w}"' if w else "") + (f' height="{h}"' if h else "")
    return f'<img class="{cls}" src="{file_uri(str(p))}"{wh} style="{extra}">'


def tint(path, color):
    """A white-on-transparent glyph PNG recolored (alpha kept)."""
    im = Image.open(path).convert("RGBA")
    r, g, b, _ = rgba(color)
    solid = Image.new("RGBA", im.size, (r, g, b, 0))
    solid.putalpha(im.getchannel("A"))
    return solid


# ---------------------------------------------------------------- components

def sticker(inner, x, y, w, h, bg=PAPER, border=4, shadow=8, ink=INK, rot=0, extra="", pad=0, z=None):
    """The campaign's tile: flat fill, thick ink border, hard offset shadow."""
    st = box(x, y, w, h, background=bg, border=f"{border}px solid {ink}",
             box_shadow=f"{shadow}px {shadow}px 0 {ink}" if shadow else None,
             transform=f"rotate({rot}deg)" if rot else None, padding=f"{pad}px" if pad else None,
             z_index=z)
    return f'<div class="st" style="{st};{extra}">{inner}</div>'


def label(text, x, y, bg=INK, fg=PAPER, scale=3, font=LAB, rot=0, pad=(10, 14), border=None, shadow=None, z=None):
    """A pill of pixel type."""
    w, h = px_size(text, scale, font)
    st = box(x, y, background=bg, padding=f"{pad[0]}px {pad[1]}px",
             transform=f"rotate({rot}deg)" if rot else None,
             border=f"4px solid {border}" if border else None,
             box_shadow=f"6px 6px 0 {shadow}" if shadow else None, z_index=z, line_height=0)
    return f'<div style="{st}">{px(text, scale, font, fg)}</div>'


def label_w(text, scale=3, font=LAB, pad=(10, 14), border=0):
    w, h = px_size(text, scale, font)
    return w + 2 * pad[1] + 2 * border, h + 2 * pad[0] + 2 * border


def phone(shot_path, x, y, w, rot=0, crop=None, z=5, ink=INK, shadow=16):
    """A phone holding a real screenshot. `crop` = (l, t, r, b) fractions of the shot."""
    im = Image.open(shot_path).convert("RGB")
    if crop:
        W, H = im.size
        im = im.crop((int(crop[0] * W), int(crop[1] * H), int(crop[2] * W), int(crop[3] * H)))
    bez = 14
    sw = w - 2 * bez
    sh = round(sw * im.height / im.width)
    im2 = im.resize((sw * 2, sh * 2), Image.LANCZOS) if im.width > sw * 2 else im
    st = box(x, y, w, sh + 2 * bez, background=ink, border_radius="46px",
             box_shadow=f"{shadow}px {shadow}px 0 {ink}", transform=f"rotate({rot}deg)" if rot else None,
             z_index=z, padding=f"{bez}px")
    return (f'<div style="{st}"><img src="{uri_of(im2)}" width="{sw}" height="{sh}" '
            f'style="display:block;border-radius:34px"></div>'), sh + 2 * bez


def shot_strip(shot_path, crop_px, x, y, w, z=5, rot=0, ink=INK, shadow=10):
    """A horizontal strip cut from a screenshot (pixel box l, t, r, b), framed as a sticker."""
    im = Image.open(shot_path).convert("RGB").crop(crop_px)
    h = round(w * im.height / im.width)
    im2 = im.resize((w * 2, h * 2), Image.LANCZOS) if im.width > w * 2 else im
    st = box(x, y, w, h, border=f"5px solid {ink}", box_shadow=f"{shadow}px {shadow}px 0 {ink}",
             transform=f"rotate({rot}deg)" if rot else None, z_index=z, box_sizing="content-box",
             background=ink)
    return f'<div style="{st}"><img src="{uri_of(im2)}" width="{w}" height="{h}" style="display:block"></div>', h + 10


def lockup(fg=INK, x=64, y=58, scale=3):
    """Top-left signature: the app mark and MAKAPIX EDITOR in pixel type."""
    logo = art_img(REPO / "docs/media/logo.png", w=54, h=54, cls="", extra="display:block;border-radius:12px")
    return (f'<div style="{box(x, y, display="flex", align_items="center", gap="16px")}">{logo}'
            f'{px("MAKAPIX EDITOR", scale, LAB, fg)}</div>')


def headline(text, x, y, w, size=96, fg=INK, lh=0.92, weight=900, ls=-0.02):
    st = box(x, y, w, font_size=f"{size}px", line_height=lh, font_weight=weight, color=fg,
             letter_spacing=f"{ls}em", text_transform="uppercase")
    return f'<div class="hl" style="{st}">{text}</div>'


@lru_cache(None)
def _it(weight):
    f = ImageFont.truetype(str(SRC / "fonts/InterTight[wght].ttf"), 200)
    f.set_variation_by_axes([weight])
    return f


def text_w(text, size, weight=900, ls=-0.02):
    """Width in px of one line of Inter Tight at `size`."""
    return _it(weight).getlength(text) * size / 200 + ls * size * len(text)


def fit(lines, width, max_size=120, weight=900, ls=-0.02):
    """The largest size (<= max_size) at which every uppercase line fits `width`."""
    widest = max(text_w(l.upper(), 100, weight, ls) for l in lines)
    return min(max_size, int(100 * width / widest))


def hl(lines, x, y, width, max_size=120, fg=INK, lh=0.92, weight=900, ls=-0.02):
    """An uppercase headline fitted to `width`; returns (html, font size, block height)."""
    size = fit(lines, width, max_size, weight, ls)
    st = box(x, y, font_size=f"{size}px", line_height=lh, font_weight=weight, color=fg,
             letter_spacing=f"{ls}em", text_transform="uppercase", white_space="nowrap")
    return f'<div class="hl" style="{st}">{"<br>".join(lines)}</div>', size, round(size * lh * len(lines))


def credit_bar(text, W=1080, H=1920, h=44):
    """Attribution strip along the bottom edge."""
    return (f'<div style="{box(0, H - h, W, h, background=INK, z_index=20, color=PAPER, font_size="19px", font_weight=600, padding="0 64px", line_height=f"{h}px", letter_spacing="0.01em")}">{text}</div>')


def para(text, x, y, w, size=36, fg=INK, weight=600, lh=1.22, opacity=None):
    st = box(x, y, w, font_size=f"{size}px", line_height=lh, font_weight=weight, color=fg,
             opacity=opacity)
    return f'<div class="para" style="{st}">{text}</div>'


def credit(text, fg=INK, y=None, x=64, H=1920, size=20, opacity=0.72, w=None):
    st = box(x, (H - 54) if y is None else y, w, font_size=f"{size}px", font_weight=600, color=fg,
             opacity=opacity, letter_spacing="0.01em", z_index=9)
    return f'<div style="{st}">{text}</div>'


# ---------------------------------------------------------------- page + render

CSS = """
@font-face { font-family: "IT"; src: url("../fonts/InterTight[wght].ttf"); font-weight: 100 900; }
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body { width: %(w)dpx; height: %(h)dpx; overflow: hidden; }
body { background: %(field)s; font-family: "IT", sans-serif; position: relative; color: %(ink)s;
       -webkit-font-smoothing: antialiased; }
img.px { image-rendering: pixelated; display: block; }
.st { overflow: hidden; }
"""


def page(name, w, h, field, body, ink=INK):
    BUILD.mkdir(parents=True, exist_ok=True)
    doc = (f'<!doctype html><html><head><meta charset="utf-8"><style>'
           f'{CSS % {"w": w, "h": h, "field": field, "ink": ink}}</style></head>'
           f'<body>{body}</body></html>')
    p = BUILD / f"{name}.html"
    p.write_text(doc, encoding="utf-8")
    return p


def render(html_path, out_path, w, h):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [str(CHROME), "--headless", "--disable-gpu", "--disable-lcd-text", "--hide-scrollbars",
           f"--screenshot={out_path.resolve()}", f"--window-size={w},{h}",
           "--force-device-scale-factor=1", "--allow-file-access-from-files",
           "--virtual-time-budget=3000", html_path.resolve().as_uri()]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    if not out_path.exists():
        sys.stderr.write(r.stderr[-2000:])
        raise SystemExit(f"chrome failed for {out_path}")
    im = Image.open(out_path)
    assert im.size == (w, h), f"{out_path}: got {im.size}, want {(w, h)}"
    im.convert("RGB").save(out_path, optimize=True)   # both stores reject alpha PNGs


def esc(s):
    return html.escape(s)
