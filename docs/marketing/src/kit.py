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
REPO = WALL.parents[1]
SHOTS = WALL / "shots"
OLD = WALL                   # the pieces kept from the earlier, dark set: art/club, art/fab, a few renders and shots
CHROME = Path("C:/Program Files/Google/Chrome/Application/chrome.exe")

INK, PAPER = "#15131A", "#F5F0E6"
YELLOW, RED, VIOLET, MINT = "#FFD21F", "#FF5A3C", "#7C5CFF", "#2FDCA0"
BLUE, PINK, ORANGE, TEAL = "#2D6BFF", "#FF77B7", "#FF9A1F", "#19C4C9"
SELECT = YELLOW              # the border of a selected tile

ART = WALL / "art"
OUT = WALL / "out"
BUILD = SRC / "_build"
PAGE = WALL / "page"
FONTS = SRC / "fonts"
NOTO_CACHE = FONTS / "cache"    # the full Noto Sans JP / SC (git-ignored, see the README)

NUM = "vexed.extra_thick"      # the big numerals and pixel headlines
LAB = "vexed.tomorrow_night"   # small pixel labels
TINY = "cjk.boutique.9x9bold"  # tiny pixel captions (BoutiqueBitmap 9x9 Bold, SIL OFL)

# A role's own face first, then the faces that take over for a script it lacks: Extra Thick has
# no Cyrillic (Bubbly Bold does), and only BoutiqueBitmap has kana, hanzi and hangul.
CHAIN = {NUM: (NUM, "vexed.bubbly_bold", TINY), LAB: (LAB, TINY), TINY: (TINY,)}
# Narrower faces of the caption's height, tried in turn when a caption does not fit its tile.
NARROW = ("fusion.10.ja", "vexed.slim_fit")

# One layout width (1080) and three heights. The slide is drawn at 1080 x H and rendered at
# the store's pixel size: Play 9:16, the App Store's 6.9" iPhone, and the 3:4 tablet shape.
FORMATS = {"play": (1920, 1080, 1920), "appstore": (2347, 1320, 2868), "ipad": (1440, 2064, 2752),
           "social": (1350, 1080, 1350)}
STORE = ("play", "appstore", "ipad")        # what a plain build makes; "social" is asked for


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

@lru_cache(None)
def _face_h(font):
    return mkf.face(font).image("A", (0, 0, 0, 255)).height


@lru_cache(None)
def resolve(text, font, scale, max_w=None):
    """(face, scale) that draws `text` in the role `font`: the first face of the role's chain
    that has every glyph, at a scale that keeps the role's height, cut down until the line is
    at most `max_w` wide."""
    face = next((f for f in CHAIN.get(font, (font,)) if mkf.face(f).covers(text)), None)
    if face is None:
        raise SystemExit(f"no bundled pixel font of the role {font} covers {text!r}")
    if face != font:
        scale = max(1, round(scale * _face_h(font) / _face_h(face)))
    if face == TINY and any("\u0400" <= c <= "\u04ff" for c in text):
        face = NARROW[0]            # its Cyrillic is plain and a third narrower
    if max_w is not None:
        def width(f):
            return mkf.face(f).image(text, (0, 0, 0, 255)).width
        if scale > 1 and face in (TINY, *NARROW) and width(face) * scale > max_w:
            # A caption that is too wide changes to a narrower face before it gets smaller.
            face = next((f for f in NARROW if mkf.face(f).covers(text) and width(f) * scale <= max_w),
                        face)
        w, want = width(face), scale
        while scale > 1 and w * scale > max_w:
            scale -= 1
        if scale < want and os.environ.get("WALL_DEBUG"):
            print(f"SHRUNK {font} {want}->{scale} max_w={max_w} {text!r}", file=sys.stderr, flush=True)
    return face, scale


def px_image(text, font=NUM, color=INK, spacing=0, scale=1, max_w=None):
    return mkf.face(resolve(text, font, scale, max_w)[0]).image(text, rgba(color), spacing)


def px(text, scale, font=NUM, color=INK, shadow=None, shadow_d=1, spacing=0, extra="", max_w=None):
    """A line of pixel type as an <img>, `scale` screen px per font pixel. `shadow` adds a hard
    offset copy `shadow_d` font pixels down-right, in that color."""
    want = scale
    scale = resolve(text, font, want, max_w)[1]
    im = px_image(text, font, color, spacing, want, max_w)
    if shadow:
        sh = px_image(text, font, shadow, spacing, want, max_w)
        both = Image.new("RGBA", (im.width + shadow_d, im.height + shadow_d), (0, 0, 0, 0))
        both.alpha_composite(sh, (shadow_d, shadow_d))
        both.alpha_composite(im, (0, 0))
        im = both
    return (f'<img class="px" src="{uri_of(im)}" width="{im.width * scale}" '
            f'height="{im.height * scale}" style="{extra}">')


def px_size(text, scale, font=NUM, spacing=0, shadow_d=0, max_w=None):
    want = scale
    scale = resolve(text, font, want, max_w)[1]
    im = px_image(text, font, INK, spacing, want, max_w)
    return ((im.width + shadow_d) * scale, (im.height + shadow_d) * scale)


# Where a caption word too long for its tile may break (the app's own term, so it is not reworded).
BREAKS = {"INEINANDERKOPIEREN": "INEINANDER-KOPIEREN"}


def px_lines(text, scale, font, max_w):
    """`text` broken into the fewest lines that fit `max_w` at `scale`: at spaces, and after a
    hyphen when a hyphenated word alone is too wide."""
    words, lines = [], []
    for w in text.split(" "):
        w = BREAKS.get(w, w) if px_size(w, scale, font)[0] > max_w else w
        if "-" in w[1:-1] and px_size(w, scale, font)[0] > max_w:
            parts = w.split("-")
            words += [(part + "-", "") for part in parts[:-1]] + [(parts[-1], " ")]
        else:
            words.append((w, " "))
    glue = ""
    for w, after in words:
        if lines and px_size(lines[-1] + glue + w, scale, font)[0] <= max_w:
            lines[-1] += glue + w
        else:
            lines.append(w)
        glue = after
    return lines


def px_block(text, scale, font=TINY, color=INK, max_w=200, align="center", gap=3):
    """Pixel type on as many lines as `max_w` needs; a single word too wide is scaled down."""
    lines = px_lines(text, scale, font, max_w)
    return (f'<div style="display:flex;flex-direction:column;align-items:{align};gap:{gap}px">'
            f'{"".join(px(l, scale, font, color, max_w=max_w) for l in lines)}</div>')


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


def label(text, x, y, bg=INK, fg=PAPER, scale=3, font=LAB, rot=0, pad=(10, 14), border=None, shadow=None, z=None,
          max_w=None):
    """A pill of pixel type. `max_w` caps the width of the type inside it."""
    st = box(x, y, background=bg, padding=f"{pad[0]}px {pad[1]}px",
             transform=f"rotate({rot}deg)" if rot else None,
             border=f"4px solid {border}" if border else None,
             box_shadow=f"6px 6px 0 {shadow}" if shadow else None, z_index=z, line_height=0)
    return f'<div style="{st}">{px(text, scale, font, fg, max_w=max_w)}</div>'


def label_w(text, scale=3, font=LAB, pad=(10, 14), border=0, max_w=None):
    w, h = px_size(text, scale, font, max_w=max_w)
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


def wide(ch):
    """A character set in the CJK face: one em wide, and a line may break after it."""
    return ord(ch) >= 0x2E80


def text_w(text, size, weight=900, ls=-0.02):
    """Width in px of one line at `size`: Inter Tight, with CJK characters one em each."""
    latin = "".join(c for c in text if not wide(c))
    n_wide = len(text) - len(latin)
    return _it(weight).getlength(latin) * size / 200 + n_wide * size + ls * size * len(text)


def wrap(text, size, w, weight=600):
    """The lines a paragraph breaks into at width `w` (an estimate of the browser's own)."""
    units, cur = [], ""
    for ch in text:
        if ch == " ":
            units.append(cur + " ")
            cur = ""
        elif wide(ch) and ch not in "。、，．！？）」』：；":
            if cur:
                units.append(cur)
            cur = ch
        else:
            cur += ch
    if cur:
        units.append(cur)
    lines, line = [], ""
    for u in units:
        if line and text_w((line + u).rstrip(), size, weight, 0) > w * 0.97:
            lines.append(line)
            line = u
        else:
            line += u
    return lines + [line] if line else lines


def para_fit(text, x, y, w, size, fg=INK, weight=600, max_lines=3, lh=1.22):
    """A paragraph at the largest size (<= `size`) that takes at most `max_lines`; returns
    (html, height)."""
    while size > 20 and len(wrap(text, size, w, weight)) > max_lines:
        size -= 1
    n = len(wrap(text, size, w, weight))
    return para(text, x, y, w, size, fg, weight, lh), round(n * size * lh)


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


def credit_bar(text, H, W=1080, h=44):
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

CJK = {"ja": ("NotoSansJP", "Noto Sans JP"), "zh": ("NotoSansSC", "Noto Sans SC")}

CSS = """
@font-face { font-family: "IT"; src: url("../fonts/InterTight[wght].ttf"); font-weight: 100 900; }
%(cjk)s
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body { width: %(w)dpx; height: %(h)dpx; overflow: hidden; }
body { background: %(field)s; font-family: "IT", "CJK", sans-serif; position: relative; color: %(ink)s;
       line-break: strict;
       -webkit-font-smoothing: antialiased; }
img.px { image-rendering: pixelated; display: block; }
.st { overflow: hidden; }
"""


def cjk_subset(lang, chars):
    """The committed subset of the language's Noto Sans holding `chars`, rebuilt from the full
    font in the cache when that is there, and checked to cover every character."""
    from fontTools.ttLib import TTFont
    base, _family = CJK[lang]
    subset, full = FONTS / f"{base}-wall.woff2", NOTO_CACHE / f"{base}.ttf"
    need = sorted({c for c in chars if ord(c) > 0x2000})
    have = set(TTFont(str(subset)).getBestCmap()) if subset.exists() else set()
    if any(ord(c) not in have for c in need):
        if not full.exists():
            raise SystemExit(f"{subset.name} lacks glyphs: put the full font in {NOTO_CACHE} and rebuild")
        from fontTools import subset as fts
        opts = fts.Options()
        opts.flavor = "woff2"
        font = fts.load_font(str(full), opts)
        sub = fts.Subsetter(opts)
        sub.populate(text="".join(need) + "".join(map(chr, range(0x20, 0x7F))))
        sub.subset(font)
        fts.save_font(font, str(subset), opts)
        have = set(TTFont(str(subset)).getBestCmap())
        gaps = [c for c in need if ord(c) not in have]
        if gaps:
            raise SystemExit(f"{full.name} has no glyph for {''.join(gaps)}")
    return subset.name


def page(name, w, h, field, body, ink=INK, lang="en"):
    BUILD.mkdir(parents=True, exist_ok=True)
    cjk = ""
    if lang in CJK:
        cjk = (f'@font-face {{ font-family: "CJK"; src: url("../fonts/{CJK[lang][0]}-wall.woff2"); '
               f'font-weight: 100 900; }}')
    code = {"zh": "zh-Hans"}.get(lang, lang)
    doc = (f'<!doctype html><html lang="{code}"><head><meta charset="utf-8"><style>'
           f'{CSS % {"w": w, "h": h, "field": field, "ink": ink, "cjk": cjk}}</style></head>'
           f'<body>{body}</body></html>')
    p = BUILD / f"{name}.html"
    p.write_text(doc, encoding="utf-8")
    return p


def render(html_path, out_path, w, h, out_w=None, out_h=None):
    """Screenshots the page (w x h CSS px) to `out_path` at out_w x out_h. A size that is not a
    whole multiple of the layout is drawn at twice the size and scaled down."""
    out_w, out_h = out_w or w, out_h or h
    dsf = out_w / w
    exact = abs(dsf - round(dsf)) < 1e-6 and round(h * dsf) == out_h
    if not exact:
        dsf *= 2
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [str(CHROME), "--headless", "--disable-gpu", "--disable-lcd-text", "--hide-scrollbars",
           f"--screenshot={out_path.resolve()}", f"--window-size={w},{h}",
           f"--force-device-scale-factor={dsf:.6f}", "--allow-file-access-from-files",
           "--virtual-time-budget=3000", html_path.resolve().as_uri()]
    if out_path.exists():
        out_path.unlink()
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    if not out_path.exists():
        sys.stderr.write(r.stderr[-2000:])
        raise SystemExit(f"chrome failed for {out_path}")
    im = Image.open(out_path).convert("RGB")           # both stores reject alpha PNGs
    if im.size != (out_w, out_h):
        want = (round(w * dsf), round(h * dsf))
        assert abs(im.width - want[0]) <= 2 and abs(im.height - want[1]) <= 2, f"{out_path}: got {im.size}, want {want}"
        im = im.resize((out_w, out_h), Image.LANCZOS)
    im.save(out_path, optimize=True)


def esc(s):
    return html.escape(s)
