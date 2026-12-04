#!/usr/bin/env python3
"""Writes page/<palette>/index.html: the presentation of the Wall campaign in one palette.

    python docs/marketing/wall/src/make_page.py                      # palette A, the clean break
    WALL_THEME=makapix python docs/marketing/wall/src/make_page.py   # palette B, Makapix colors

The page loads the slides from slides/ and pixel type from img/ beside it (both written by
the asset step in this file), so it publishes as a folder of files.
"""
import shutil

from PIL import Image

from kit import *  # noqa: F401,F403


SLIDES = [
    ("01_hero", YELLOW, INK, "Nothing left out.", "Play + App Store",
     "The whole pitch in one frame: a complete studio, with the four numbers that size it.",
     "A mixed wall of real tool tiles, patterns, gradients, bundled fonts and emoji, behind a phone holding the real editor.",
     "512 px canvas, 1,024 frames, 128 layers, 34 tools. Numbers a pixel artist can check against what they use today."),
    ("02_unlocked", RED, INK, "Zero locked tools.", "Play + App Store",
     "Trust, stated without a price word: no ads, no paywall, no account needed to draw, open source.",
     "All 34 tool tiles in one grid, closing on ALL OPEN and NO ADS, over a crop of the real tool grid.",
     "Symmetry, text and color tools are what other editors put behind an upgrade. Here the whole grid is lit."),
    ("03_brushes", VIOLET, PAPER, "255 px. Every kind of stroke.", "Play + App Store",
     "The drawing tools are deep, not just present.",
     "Fourteen strokes rendered by the engine itself: pencil, brush, three airbrushes, pattern strokes, two erasers, dodge, burn, blur. Then the real options row.",
     "Anti-aliasing is a switch on the stroke, off by default. Size 6 is exactly 6 pixels wide."),
    ("04_patterns", MINT, INK, "45 patterns to paint through.", "Play + App Store",
     "Dithering is a first-class material, for every tool.",
     "The full catalog as a countable 9 by 5 grid, all 16 gradient dithers as engine-rendered ramps, and the real Dither page.",
     "A dithered gradient only ever places one of two exact colors. It never invents a blended shade, so a palette stays a palette."),
    ("05_animation", BLUE, PAPER, "1,024 frames. 128 layers on each.", "Play + App Store",
     "This is an animation tool, at a scale phones rarely get.",
     "Numbered frames from five community animations, and the real Frames page with nine frames selected at once.",
     "Batch edits across hundreds of frames, per-frame timing, onion skin, and 128 undo steps kept per frame."),
    ("06_type", PINK, INK, "97 pixel fonts. 1,800 pixel emoji.", "Play + App Store",
     "Lettering and stickers are built in, in quantity.",
     "Every bundled font drawn from the app's own font files, each one setting its own name, over the emoji set at native size.",
     "Fonts are true bitmap fonts at their real pixel sizes, with Cyrillic and CJK. Nothing is rasterized from an outline."),
    ("07_precision", PAPER, INK, "1 px. Exactly where you mean it.", "Play + App Store",
     "The editor was designed for fingers, and it respects the single pixel.",
     "A real screenshot of an isometric line held between two precision reticles, then six small proofs.",
     "Off-finger reticles, true 2:1 isometric constrain, symmetry, wrap for seamless tiles, cleanEdge rotation, selection expand and contract."),
    ("08_club", INK, PAPER, "Then show it.", "Play + App Store",
     "The one Club slide: the editor has somewhere to publish to.",
     "A wall of credited community pieces around a real profile, with three verbs: post, react, remix.",
     "Remixes keep a link to the original. Every piece on the slide carries its artist's handle."),
    ("09_color", ORANGE, INK, "5 gradient shapes. 8 stops. 10 blend modes.", "App Store only",
     "Color work for people who came from desktop tools.",
     "Each gradient shape, smooth and dithered, every blend mode on the same pair of layers, and the two real gradient rows.",
     "True 8-bit alpha, Levels, HSV, and palettes that travel as .gpl files."),
    ("10_replay", TEAL, INK, "It draws itself.", "App Store only",
     "Every drawing comes with its own making-of, and files move freely.",
     "A five-stage replay filmstrip from the engine, then the formats in and out as a wall of labels.",
     "Timelapse to MP4, GIF or WebP. Opens six image formats. Saves lossless animated WebP and layered .mkpx."),
]

ROLES = (INK, PAPER, YELLOW, RED, VIOLET, MINT, BLUE, PINK, ORANGE, TEAL)
DARK = (INK, VIOLET, BLUE)

# What differs between the two pages. Everything else, slides included, is shared.
COPY = {
    "wall": dict(
        names=("Ink", "Paper", "Yellow", "Red", "Violet", "Mint", "Blue", "Pink", "Orange", "Teal"),
        title="Nothing Left Out: Makapix Editor store campaign, palette A",
        eyebrow="Makapix Editor · proposed store identity · palette A, the clean break",
        fact="Palette A of 2",
        set_h2="Ten slides, one color each.",
        sys_h2="A clean break from the dark set.",
        sys_p=("Nothing carries over from the current slides: not the near-black field, not the blue accent, "
               "not the arcade typeface. The new system has four parts and they are the same on every slide."),
        rule1="One flat color per slide, so ten thumbnails read as ten different things.",
        real_extra="",
        call_b="The direction, and the palette.",
        call_p=("The Wall in color blocks. This page is palette A, the clean break: ten saturated fields, the "
                "loudest presence on a store shelf, and nothing shared with the current look. Palette B is the "
                "same set in Makapix colors, on its own page. If the direction is right but a slide is weak, "
                "name the slide and I will rework it alone."),
        out="out/", page="page/wall/",
    ),
    "makapix": dict(
        names=("Near-black", "Ice", "Makapix blue", "Sky", "Navy", "Mist", "Deep blue", "Soft blue",
               "Mid blue", "Steel"),
        title="Nothing Left Out: Makapix Editor store campaign, palette B",
        eyebrow="Makapix Editor · proposed store identity · palette B, Makapix colors",
        fact="Palette B of 2",
        set_h2="Ten slides, one family of blues.",
        sys_h2="The same wall, in Makapix colors.",
        sys_p=("The layouts, the type and the counts are those of palette A. Only the colors change: the app's "
               "near-black and ice white, its blue (#4080C0, the color the app's theme is built from), and "
               "lighter and deeper steps of that blue. Next to the app icon and the current slides, the set "
               "still reads as Makapix."),
        rule1="One flat field per slide, stepping through the blue family from ice to near-black.",
        real_extra=(" In this palette the engine demos are rendered again in blues. Gradients, blend modes, "
                    "emoji and community art keep their own colors, so they are where the color comes from."),
        call_b="The direction, and the palette.",
        call_p=("The Wall in color blocks. This page is palette B, Makapix colors: on brand and calmer. The "
                "ten thumbnails read as one family, not ten colors, and the art and the emoji stand out more "
                "against it. Palette A is the saturated clean break, on its own page. If the direction is "
                "right but a slide is weak, name the slide and I will rework it alone."),
        out="makapix/out/", page="page/makapix/",
    ),
}[THEME]

EVIDENCE = [
    ("Anti-aliasing as a per-stroke switch", "Yes, off by default", "None document it"),
    ("Selection expand and contract", "Yes (next release)", "None document it"),
    ("cleanEdge rotation and scaling", "Yes", "None. Two offer RotSprite"),
    ("Gradients beyond two stops", "8 stops, 5 shapes, 16 dithers", "One (Pixquare)"),
    ("Selection intersect", "Yes", "One (Pixquare)"),
    ("Levels", "Yes", "One (Resprite, paid tier)"),
    ("Animated WebP export", "Yes, lossless", "One (Resprite, not on iOS)"),
    (".gpl palette import", "Yes", "One (Resprite)"),
    ("Off-finger cursor drawing", "Precision reticles", "Two (dotpict, Pixel Studio)"),
    ("Recorded process timelapse", "MP4, GIF, WebP", "Two (Resprite, Pixquare)"),
    ("A community built into the editor", "Makapix Club", "One (Pixel Studio)"),
    ("Every tool unlocked, no ads", "Yes", "None. Each locks tools or is paid up front"),
    ("Open source", "Apache-2.0", "None"),
]


def pximg(name, scale, alt, cls=""):
    w, h = Image.open(PAGE / "img" / f"{name}.png").size
    return (f'<img class="px {cls}" src="img/{name}.png" width="{w * scale}" height="{h * scale}" '
            f'alt="{esc(alt)}">')


def write_assets():
    (PAGE / "slides").mkdir(parents=True, exist_ok=True)
    (PAGE / "img").mkdir(parents=True, exist_ok=True)
    for f in sorted((OUT / "slides").glob("*.png")):
        shutil.copy(f, PAGE / "slides" / f.name)
    shutil.copy(OUT / "play_feature_graphic.png", PAGE / "img/feature.png")

    def save(name, text, font=NUM, color=INK, shadow=None):
        im = px_image(text, font, color)
        if shadow:
            sh = px_image(text, font, shadow)
            both = Image.new("RGBA", (im.width + 1, im.height + 1), (0, 0, 0, 0))
            both.alpha_composite(sh, (1, 1))
            both.alpha_composite(im, (0, 0))
            im = both
        im.save(PAGE / "img" / f"{name}.png")

    save("h_nothing", "NOTHING", shadow=PAPER)
    save("h_leftout", "LEFT OUT.", shadow=PAPER)
    for i, s in enumerate(SLIDES, 1):
        save(f"n{i:02d}", f"{i:02d}", color=s[2])
    for k, t in [("s_claim", "THE CLAIM"), ("s_set", "THE SET"), ("s_system", "THE SYSTEM"),
                 ("s_proof", "THE PROOF"), ("s_rules", "THE RULES"), ("s_next", "YOUR CALL")]:
        save(k, t, LAB, PAPER)
    save("spec_num", "1,024", NUM)
    save("spec_lab", "TOMORROW NIGHT 11", LAB)
    save("spec_tiny", "BOUTIQUE BITMAP 9", TINY)
    for n in ["text_draft", "emoji_draft", "layers_page", "font_picker"]:
        im = Image.open(SHOTS / f"{n}.png").convert("RGB")
        im.resize((412, round(412 * im.height / im.width)), Image.LANCZOS).save(
            PAGE / "img" / f"shot_{n}.png", optimize=True)


def tag(name):
    return f'<div class="tag">{pximg(name, 2, name)}</div>'


def build():
    write_assets()
    strip = "".join(
        f'<a class="thumb" href="#slide-{i:02d}" style="--field:{s[1]}">'
        f'<img src="slides/{s[0]}.png" alt="Slide {i}: {esc(s[3])}" loading="lazy"><span>{i:02d}</span></a>'
        for i, s in enumerate(SLIDES, 1))
    rows = ""
    for i, (key, field, fg, title, slot, claim, wall, craft) in enumerate(SLIDES, 1):
        rows += f'''
<article class="slide" id="slide-{i:02d}" style="--field:{field};--fg:{fg}">
  <button class="shot" data-full="slides/{key}.png" aria-label="Enlarge slide {i}">
    <img src="slides/{key}.png" alt="Slide {i}: {esc(title)}" loading="lazy">
  </button>
  <div class="notes">
    <div class="num">{pximg(f"n{i:02d}", 4, f"{i:02d}")}<span class="slot">{slot}</span></div>
    <h3>{esc(title)}</h3>
    <dl>
      <dt>The claim</dt><dd>{esc(claim)}</dd>
      <dt>The wall</dt><dd>{esc(wall)}</dd>
      <dt>What a pixel artist notices</dt><dd>{esc(craft)}</dd>
    </dl>
  </div>
</article>'''
    swatches = "".join(
        f'<div class="sw" style="background:{c};color:{PAPER if c in DARK else INK}">'
        f'<b>{n}</b><code>{c}</code></div>' for n, c in zip(COPY["names"], ROLES))
    ev = "".join(f"<tr><th>{esc(a)}</th><td>{esc(b)}</td><td>{esc(c)}</td></tr>" for a, b, c in EVIDENCE)

    html_doc = f'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{COPY["title"]}</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link href="https://fonts.googleapis.com/css2?family=Inter+Tight:wght@500;600;700;900&display=swap" rel="stylesheet">
<style>
:root {{
  /* One visual world, the campaign's own: flat color fields, ink borders, hard shadows.
     Layout: full-bleed color bands; inside each, a 1080px column. */
  --ink: {INK}; --paper: {PAPER}; --yellow: {YELLOW}; --red: {RED}; --violet: {VIOLET};
  --mint: {MINT}; --blue: {BLUE}; --pink: {PINK}; --orange: {ORANGE}; --teal: {TEAL};
  --muted: #5b5764;
  --display: "Inter Tight", "Arial Black", "Helvetica Neue", Arial, sans-serif;
  --body: "Inter Tight", "Helvetica Neue", Arial, sans-serif;
  color-scheme: light;
}}
* {{ box-sizing: border-box; margin: 0; padding: 0; }}
html {{ scroll-behavior: smooth; }}
body {{ background: var(--paper); color: var(--ink); font-family: var(--body); font-weight: 500;
       font-size: 18px; line-height: 1.5; }}
img {{ max-width: 100%; height: auto; }}
img.px {{ image-rendering: pixelated; display: block; }}
.band {{ padding: 72px 20px; }}
.col {{ max-width: 1080px; margin: 0 auto; }}
h2 {{ font-family: var(--display); font-weight: 900; text-transform: uppercase; letter-spacing: -0.02em;
     font-size: clamp(34px, 6vw, 64px); line-height: 0.95; text-wrap: balance; margin: 18px 0 20px; }}
h3 {{ font-family: var(--display); font-weight: 900; text-transform: uppercase; letter-spacing: -0.015em;
     font-size: clamp(24px, 3.4vw, 36px); line-height: 1; text-wrap: balance; }}
p {{ max-width: 66ch; }}
p + p {{ margin-top: 14px; }}
.lede {{ font-size: clamp(20px, 2.6vw, 26px); font-weight: 600; line-height: 1.3; max-width: 34ch; }}
.tag {{ display: inline-block; background: var(--ink); padding: 8px 12px; line-height: 0; }}
.card {{ background: var(--paper); border: 4px solid var(--ink); box-shadow: 8px 8px 0 var(--ink); }}
a {{ color: inherit; }}
:focus-visible {{ outline: 4px solid var(--blue); outline-offset: 3px; }}

/* hero */
.hero {{ background: var(--yellow); padding-top: 56px; }}
.hero .grid {{ display: grid; grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr); gap: 40px; align-items: end; }}
.hero h1 {{ line-height: 0; display: grid; gap: 10px; }}
.hero h1 img {{ height: auto; }}
.hero h1 img:first-child {{ width: min(80%, 520px); }}
.hero h1 img:last-child {{ width: min(100%, 650px); }}
.eyebrow {{ font-weight: 700; text-transform: uppercase; letter-spacing: 0.08em; font-size: 14px; margin-bottom: 22px; }}
.hero .lede {{ margin-top: 26px; }}
.facts {{ display: flex; flex-wrap: wrap; gap: 10px; margin-top: 26px; }}
.facts span {{ background: var(--ink); color: var(--yellow); font-weight: 700; font-size: 14px;
               padding: 7px 11px; text-transform: uppercase; letter-spacing: 0.04em; }}
.hero .feature {{ line-height: 0; }}
.hero .feature img {{ display: block; width: 100%; }}
.cap {{ font-size: 14px; font-weight: 600; margin-top: 16px; color: var(--ink); }}

/* claim */
.claim {{ display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 22px; margin-top: 34px; }}
.claim .card {{ padding: 22px; }}
.claim h3 {{ font-size: 24px; margin-bottom: 10px; }}
.claim p {{ font-size: 16.5px; }}

/* the set */
.set {{ background: var(--ink); color: var(--paper); }}
.set .tag {{ background: var(--violet); }}
.strip {{ display: flex; gap: 14px; overflow-x: auto; scroll-snap-type: x mandatory; padding: 6px 4px 20px;
          margin-top: 26px; scrollbar-color: var(--yellow) #2a2733; }}
.thumb {{ flex: 0 0 168px; scroll-snap-align: start; position: relative; text-decoration: none; line-height: 0;
          border: 3px solid var(--paper); background: var(--field); min-width: 0; }}
.thumb img {{ width: 100%; display: block; }}
.thumb span {{ position: absolute; left: 0; bottom: 0; background: var(--ink); color: var(--paper);
               font-size: 13px; font-weight: 700; line-height: 1; padding: 5px 7px; }}
.split {{ display: flex; flex-wrap: wrap; gap: 10px 26px; margin-top: 8px; font-size: 15px; font-weight: 600; }}
.split b {{ color: var(--yellow); }}

.slide {{ background: var(--field); color: var(--fg); padding: 64px 20px; }}
.slide > * {{ min-width: 0; }}
.slide {{ display: grid; grid-template-columns: minmax(0, 360px) minmax(0, 560px); gap: 48px;
          justify-content: center; align-items: center; }}
.slide:nth-of-type(even) {{ grid-template-columns: minmax(0, 560px) minmax(0, 360px); }}
.slide:nth-of-type(even) .shot {{ order: 2; }}
.shot {{ border: 5px solid var(--ink); box-shadow: 12px 12px 0 var(--ink); background: var(--ink); padding: 0;
         line-height: 0; cursor: zoom-in; display: block; width: 100%; }}
#slide-08 .shot {{ border-color: var(--paper); box-shadow: 12px 12px 0 var(--paper); }}
.shot img {{ width: 100%; display: block; }}
.num {{ display: flex; align-items: center; gap: 16px; margin-bottom: 18px; }}
.slot {{ font-size: 13px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.06em;
         border: 2px solid currentColor; padding: 4px 8px; }}
.notes dl {{ margin-top: 22px; display: grid; gap: 14px; }}
.notes dt {{ font-size: 13px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.08em; opacity: 0.85; }}
.notes dd {{ font-size: 18px; font-weight: 600; line-height: 1.38; max-width: 48ch; }}

/* system */
.sys {{ display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 28px; margin-top: 30px; }}
.sys .card {{ padding: 24px; }}
.sys h3 {{ font-size: 22px; margin-bottom: 14px; }}
.swatches {{ display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); border: 4px solid var(--ink);
             box-shadow: 8px 8px 0 var(--ink); margin-top: 30px; }}
.sw {{ padding: 46px 10px 10px; font-size: 13px; line-height: 1.25; }}
.sw b {{ display: block; font-weight: 700; text-transform: uppercase; letter-spacing: 0.05em; }}
.sw code {{ font-family: ui-monospace, Consolas, monospace; font-size: 12px; }}
.type-row {{ display: grid; gap: 4px; padding: 14px 0; border-top: 3px solid var(--ink); }}
.type-row:first-of-type {{ border-top: 0; padding-top: 0; }}
.type-row small {{ font-size: 13.5px; font-weight: 600; color: var(--muted); }}
.type-row .big {{ font-family: var(--display); font-weight: 900; text-transform: uppercase; font-size: 38px;
                  letter-spacing: -0.02em; line-height: 1; }}
ul.rules {{ list-style: none; display: grid; gap: 12px; }}
ul.rules li {{ padding-left: 26px; position: relative; font-size: 16.5px; max-width: 60ch; }}
ul.rules li::before {{ content: ""; position: absolute; left: 0; top: 7px; width: 12px; height: 12px; background: var(--ink); }}
.real {{ display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 18px; margin-top: 30px; }}
.real figure {{ border: 4px solid var(--ink); box-shadow: 6px 6px 0 var(--ink); background: var(--ink); line-height: 0; }}
.real figcaption {{ background: var(--paper); font-size: 13.5px; font-weight: 600; line-height: 1.3; padding: 9px 10px; }}

/* proof */
.proof {{ background: var(--mint); }}
.tablewrap {{ overflow-x: auto; margin-top: 28px; border: 4px solid var(--ink); box-shadow: 8px 8px 0 var(--ink);
              background: var(--paper); }}
table {{ border-collapse: collapse; width: 100%; min-width: 640px; font-size: 16px; }}
th, td {{ text-align: left; padding: 11px 14px; border-bottom: 2px solid var(--ink); vertical-align: top; }}
thead th {{ background: var(--ink); color: var(--paper); font-size: 13px; text-transform: uppercase; letter-spacing: 0.06em; }}
tbody th {{ font-weight: 700; }}
tbody tr:last-child th, tbody tr:last-child td {{ border-bottom: 0; }}
.fine {{ font-size: 15px; margin-top: 20px; max-width: 72ch; }}

/* rules + next */
.two {{ display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 28px; margin-top: 30px; }}
.two .card {{ padding: 24px; }}
.two h3 {{ font-size: 22px; margin-bottom: 14px; }}
.next {{ background: var(--yellow); }}
ol.calls {{ list-style: none; counter-reset: c; display: grid; gap: 16px; margin-top: 30px; }}
ol.calls li {{ counter-increment: c; background: var(--paper); border: 4px solid var(--ink); box-shadow: 6px 6px 0 var(--ink);
               padding: 18px 20px 18px 74px; position: relative; }}
ol.calls li::before {{ content: counter(c); position: absolute; left: 0; top: 0; bottom: 0; width: 54px; background: var(--ink);
                       color: var(--yellow); font-family: var(--display); font-weight: 900; font-size: 26px;
                       display: grid; place-items: center; }}
ol.calls b {{ display: block; font-size: 18px; font-weight: 700; margin-bottom: 4px; }}
ol.calls p {{ font-size: 16px; max-width: 74ch; }}
footer {{ background: var(--ink); color: var(--paper); padding: 34px 20px; font-size: 14.5px; }}
footer code {{ font-family: ui-monospace, Consolas, monospace; font-size: 13px; }}

dialog {{ border: 0; padding: 0; background: transparent; max-width: 96vw; max-height: 96vh; margin: auto; }}
dialog::backdrop {{ background: rgba(21, 19, 26, 0.86); }}
dialog img {{ display: block; max-height: 92vh; width: auto; max-width: 96vw; border: 4px solid var(--paper); }}
dialog button {{ position: fixed; top: 14px; right: 14px; background: var(--yellow); color: var(--ink); border: 3px solid var(--ink);
                 font: 700 15px var(--body); padding: 8px 14px; cursor: pointer; }}

@media (max-width: 820px) {{
  .hero .grid, .sys, .two, .claim {{ grid-template-columns: minmax(0, 1fr); }}
  .slide, .slide:nth-of-type(even) {{ grid-template-columns: minmax(0, 1fr); gap: 30px; padding: 48px 20px; }}
  .slide .shot {{ max-width: 340px; margin: 0 auto; }}
  .slide:nth-of-type(even) .shot {{ order: 0; }}
  .real {{ grid-template-columns: repeat(2, minmax(0, 1fr)); }}
  .band {{ padding: 54px 20px; }}
}}
@media (prefers-reduced-motion: reduce) {{ html {{ scroll-behavior: auto; }} }}
</style>
</head>
<body>

<header class="band hero">
  <div class="col grid">
    <div>
      <p class="eyebrow">{COPY["eyebrow"]}</p>
      <h1>{pximg("h_nothing", 5, "Nothing")}{pximg("h_leftout", 5, "left out.")}</h1>
      <p class="lede">A store campaign that argues one thing: this is one of the deepest pixel art editors on a phone, and none of it is locked.</p>
      <div class="facts"><span>{COPY["fact"]}</span><span>10 slides</span><span>1 feature graphic</span><span>English</span><span>1080 × 1920</span><span>Proposal, nothing uploaded</span></div>
    </div>
    <div>
      <div class="card feature"><img src="img/feature.png" alt="Play feature graphic: Nothing left out. The pixel art editor with every tool on."></div>
      <p class="cap">The Play feature graphic, 1024 × 500.</p>
    </div>
  </div>
</header>

<section class="band">
  <div class="col">
    {tag("s_claim")}
    <h2>The Editor is deep. The store page has never said so.</h2>
    <p>The current slides present a calm, dark, capable app. They are accurate, and they undersell it. The Editor now carries a tool set that few phone editors match, and it gives all of it away. This set stops describing features one at a time and makes the case by volume.</p>
    <div class="claim">
      <div class="card"><h3>Maximal</h3><p>Each slide is a wall of real things that runs off the edge of the frame. The viewer does not read it. They register how much there is.</p></div>
      <div class="card"><h3>Counted</h3><p>Every slide leads with a number the app can back: 45 patterns, 97 fonts, 1,024 frames, 255 px. No superlatives, no comparisons.</p></div>
      <div class="card"><h3>Fluent</h3><p>The small print speaks to people who already draw pixels: exact brush sizes, dithers that keep a palette clean, anti-aliasing as a choice.</p></div>
    </div>
  </div>
</section>

<section class="band set">
  <div class="col">
    {tag("s_set")}
    <h2>{COPY["set_h2"]}</h2>
    <p>The order is the argument. Slide 1 makes the promise. Slide 2 removes the usual catch. Slides 3 to 7 prove depth, one craft at a time. Slide 8 gives the work somewhere to go. Google Play shows the first eight, the App Store all ten.</p>
    <div class="split"><span><b>01 to 02</b> the promise and the trust</span><span><b>03 to 07</b> depth, craft by craft</span><span><b>08</b> the Club</span><span><b>09 to 10</b> App Store extras</span></div>
    <div class="strip" id="strip" tabindex="0" aria-label="All ten slides">{strip}</div>
  </div>
</section>

{rows}

<section class="band">
  <div class="col">
    {tag("s_system")}
    <h2>{COPY["sys_h2"]}</h2>
    <p>{COPY["sys_p"]}</p>
    <div class="swatches">{swatches}</div>
    <div class="sys">
      <div class="card">
        <h3>Type</h3>
        <div class="type-row">{pximg("spec_num", 4, "1,024")}<small>Numerals and pixel headlines: VEXED Extra Thick, 17 px. It ships in the Text tool, so every big number is set in a font the viewer can use.</small></div>
        <div class="type-row"><div class="big">Every kind of stroke.</div><small>Headlines and sentences: Inter Tight, Black for headlines. Latin and Cyrillic covered, which helps translation.</small></div>
        <div class="type-row">{pximg("spec_lab", 2, "Tomorrow Night 11")}{pximg("spec_tiny", 2, "BoutiqueBitmap 9")}<small>Labels: Tomorrow Night and BoutiqueBitmap 9x9 Bold, two more bundled faces. Pixel type is drawn from the app's own font files, never from a system font.</small></div>
      </div>
      <div class="card">
        <h3>Composition</h3>
        <ul class="rules">
          <li>{COPY["rule1"]}</li>
          <li>One giant number or three-word line at the top. It must read at the size of a search result.</li>
          <li>One wall underneath, on a straight grid, bleeding off at least one edge.</li>
          <li>The tile: paper fill, thick ink border, hard offset shadow, square corners.</li>
          <li>One real screenshot per slide where there is a screen worth showing, in a phone or as a labeled strip.</li>
        </ul>
      </div>
    </div>
    <h3 style="margin-top:54px">Everything on the walls is real</h3>
    <p style="margin-top:12px">Strokes, patterns, dithers, gradients and blend modes are rendered by the engine from scripts. Fonts and emoji are read straight from the files the app ships. Screens come from the real editor running against the real engine in a test harness, so no phone was needed and every shot can be retaken after a UI change.{COPY["real_extra"]} Four more of those shots, not used on slides yet:</p>
    <div class="real">
      <figure><img src="img/shot_text_draft.png" alt="Editor with a text draft reading HELLO in the Extra Thick font" loading="lazy"><figcaption>Text draft in Extra Thick</figcaption></figure>
      <figure><img src="img/shot_emoji_draft.png" alt="Editor with an emoji draft on the canvas" loading="lazy"><figcaption>Emoji draft at 3x</figcaption></figure>
      <figure><img src="img/shot_layers_page.png" alt="Layers page with three layers selected" loading="lazy"><figcaption>Layers page, three selected</figcaption></figure>
      <figure><img src="img/shot_font_picker.png" alt="Font picker listing bundled bitmap fonts" loading="lazy"><figcaption>Font picker</figcaption></figure>
    </div>
  </div>
</section>

<section class="band proof">
  <div class="col">
    {tag("s_proof")}
    <h2>Why the claim holds.</h2>
    <p>Before designing, I read the public store listings and documentation of the phone editors people name first: Resprite, Pixel Studio, Pixquare, Pixaki and dotpict. This is what the slides lean on. The table is for you. The slides never name another app.</p>
    <div class="tablewrap">
      <table>
        <thead><tr><th>Capability</th><th>Makapix Editor</th><th>Among those five</th></tr></thead>
        <tbody>{ev}</tbody>
      </table>
    </div>
    <p class="fine">Read this as a survey of what each app documents in December 2026, not a hands-on test. A feature can exist without being listed. The set also stays quiet where others are ahead: canvases larger than 512 px, tilemaps, Aseprite files, and blend mode count (Pixaki lists 18 to our 10, which is why blend modes sit on slide 9 and not up front).</p>
  </div>
</section>

<section class="band">
  <div class="col">
    {tag("s_rules")}
    <h2>Built to pass review.</h2>
    <div class="two">
      <div class="card">
        <h3>Store policy</h3>
        <ul class="rules">
          <li>No price words. Apple bars pricing in screenshots, so slide 2 says "zero locked tools" and "no paywall", never "free".</li>
          <li>No other platform is named. The current hero line that names both stores is gone.</li>
          <li>No "best", "#1" or "top", and no app is compared with another. Google Play penalizes both.</li>
          <li>Every number is one the app can demonstrate on request.</li>
        </ul>
      </div>
      <div class="card">
        <h3>Art and licenses</h3>
        <ul class="rules">
          <li>Community art comes from the existing vetted set. Original work only, and every piece carries its artist's handle on the slide.</li>
          <li>Two pieces from that folder are left out as a precaution because they may show third-party characters.</li>
          <li>VEXED fonts are CC BY 4.0. Fusion Pixel, BoutiqueBitmap and Inter Tight are SIL OFL, and the emoji are SerenityOS (BSD). Slide 6 credits them.</li>
          <li>The replay scrubber on slide 10 is an illustration in the campaign style. It is the one drawn element, and it is not framed as a screenshot.</li>
        </ul>
      </div>
    </div>
  </div>
</section>

<section class="band next">
  <div class="col">
    {tag("s_next")}
    <h2>Six decisions before this goes live.</h2>
    <ol class="calls">
      <li><b>{COPY["call_b"]}</b><p>{COPY["call_p"]}</p></li>
      <li><b>VEXED numerals and their credit.</b><p>The big numbers use a CC BY 4.0 font, which needs attribution wherever it appears. Today only slide 6 credits it. Options: add a small credit line to every slide, credit it in the store description, or swap the numerals to an OFL pixel face.</p></li>
      <li><b>Release timing.</b><p>The Emoji tool and selection Expand and Contract are on main but unreleased. Slides 1, 2, 6 and 7 show them, so the set should go up with that release, not before.</p></li>
      <li><b>"34 tools".</b><p>That is the tool grid as built, and it counts Play, Hand, Onion and Echo. If you would rather count only drawing and editing tools, the hero number changes.</p></li>
      <li><b>Sizes.</b><p>This is one set at 1080 × 1920, as asked. The App Store needs 1320 × 2868, which is taller, so each layout needs a pass to add wall rows. The iPad size is a further pass.</p></li>
      <li><b>Languages.</b><p>The pixel numerals are language-free and Inter Tight covers Latin and Cyrillic. Japanese and Chinese need a CJK headline face, as the current set does. Translation follows approval.</p></li>
    </ol>
  </div>
</section>

<footer>
  <div class="col">
    <p>Files: <code>docs/marketing/wall/</code> (this palette's slides in <code>{COPY["out"]}slides/</code>, its feature graphic in <code>{COPY["out"]}</code>, pipeline in <code>src/</code>). The screenshot harness is <code>app/tool/marketing_shots/</code>. Nothing is uploaded to either store, and the current set in <code>docs/marketing/out/</code> is untouched and still live.</p>
  </div>
</footer>

<dialog id="lightbox" aria-label="Slide at full size">
  <button type="button" id="close">Close</button>
  <img id="full" alt="">
</dialog>
<script>
const dlg = document.getElementById('lightbox'), full = document.getElementById('full');
document.querySelectorAll('.shot').forEach(b => b.addEventListener('click', () => {{
  full.src = b.dataset.full; full.alt = b.querySelector('img').alt; dlg.showModal();
}}));
document.getElementById('close').addEventListener('click', () => dlg.close());
dlg.addEventListener('click', e => {{ if (e.target === dlg) dlg.close(); }});
const strip = document.getElementById('strip');
strip.addEventListener('keydown', e => {{
  if (e.key === 'ArrowRight') strip.scrollBy({{left: 182, behavior: 'smooth'}});
  if (e.key === 'ArrowLeft') strip.scrollBy({{left: -182, behavior: 'smooth'}});
}});
</script>
</body>
</html>
'''
    (PAGE / "index.html").write_text(html_doc, encoding="utf-8")
    print("ok", (PAGE / "index.html").relative_to(WALL), len(html_doc))


if __name__ == "__main__":
    build()
