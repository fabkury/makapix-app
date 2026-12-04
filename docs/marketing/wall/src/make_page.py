#!/usr/bin/env python3
"""Writes page/index.html: the Wall store identity as it will go live, for approval.

    python docs/marketing/wall/src/make_page.py

The page shows every slide in every language (the phone shape, plus the two App Store shapes in
English), the feature graphics, the social pieces, and the store text of each language with its
character counts. Images are written beside it as JPEG, so it publishes as a folder of files.
"""
import html
import json
import shutil

from PIL import Image

from kit import *  # noqa: F401,F403

REPO = WALL.parent.parent.parent
PAGE = WALL / "page"
LISTINGS = REPO / "distribution" / "listings"

LANGS = [("en", "English", "en-US", "en-US"), ("de", "Deutsch", "de-DE", "de-DE"),
         ("es", "Español", "es-ES", "es-ES"), ("fr", "Français", "fr-FR", "fr-FR"),
         ("pt", "Português", "pt-BR", "pt-BR"), ("ru", "Русский", "ru-RU", "ru"),
         ("ja", "日本語", "ja-JP", "ja"), ("zh", "简体中文", "zh-CN", "zh-Hans")]
NAMES = ["01_hero", "02_unlocked", "03_brushes", "04_patterns", "05_animation", "06_type",
         "07_precision", "08_club", "09_color", "10_replay"]
FIELDS = [YELLOW, RED, VIOLET, MINT, BLUE, PINK, PAPER, INK, ORANGE, TEAL]

# What each reviewer found, and what was done with it (docs/i18n/review/wall-<lang>.md).
REVIEW = [
    ("Deutsch", "0 high, 12 medium, 7 low",
     "The product name now takes its article (der Makapix Editor); three calques reworded; "
     "\"Stapelbearbeitung\" collided with the app's \"Stapel\" (the layer stack) and became "
     "\"Viele Frames auf einmal\"."),
    ("Español", "0 high, 6 medium, 10 low",
     "\"vídeo\" became \"video\", the form the app uses and Latin America reads; \"ENSÉÑALO\" became "
     "\"MUÉSTRALO\", which means one thing everywhere; the short description now says \"sin anuncios\"."),
    ("Français", "1 high, 7 medium, 12 low",
     "The high finding was mine, not the copy's: slide 4 showed an English screenshot (also in "
     "Japanese and Chinese). Fixed and rebuilt. The space before a colon is now drawn on slides 3 and 7."),
    ("Português", "2 high, 9 medium, 14 low",
     "\"Retículas\" means halftone screens in Portuguese; the app says \"mira\", so the slide and the "
     "listing now say \"Miras de precisão\". The headline \"ELA SE DESENHA SOZINHA\" had no subject and "
     "became \"A ARTE SE DESENHA SOZINHA\"."),
    ("Русский", "0 high, 5 medium, 8 low",
     "Every numeral agrees with its noun. Tool names are now quoted inside sentences, a calque on "
     "slide 7 was reworded, and the App Store subtitle became a natural phrase."),
    ("日本語", "0 high, 8 medium, 9 low",
     "「97 ピクセルフォント」 read as a 97-pixel font, so both count headlines took 種類の. "
     "レティクル became 照準, the app's own word. アニメ became アニメーション in the subtitle."),
    ("简体中文", "0 high, 8 medium, 9 low",
     "Three phrases were wrong on both a slide and the listing (精准准星, 无缝拼贴, 以 .gpl 文件携带) "
     "and are fixed; the keywords no longer spend a fifth of their room repeating 像素."),
]

DECISIONS = [
    ("The Play title", "\"Makapix Club: Pixel Art Editor\" (30 of 30 characters). Each language keeps "
     "\"Makapix Club\" and adds its own tagline. French is \"Makapix Club - Pixel art\": \"éditeur pixel "
     "art\" does not fit, and the reviewer rejected \"Éditeur pixel\" as not French."),
    ("The App Store subtitle", "\"Pixel art & animation studio\" replaces \"Pixel art studio & community\". "
     "Portuguese and Russian changed on their reviewers' advice."),
    ("\"No paywall\" on slide 2", "Three reviewers noted that it is the nearest thing to a price word on the "
     "slides. It names no price, so I kept it. If you would rather be strict with Apple 2.3.7, the "
     "replacement is \"Nothing to unlock\", in all eight languages."),
    ("\"Nothing grayed out\"", "Removed from the caption on slide 2. In that real screenshot Undo and Redo "
     "are dimmed, because the history is empty, and a caption must not argue with its own picture."),
    ("The description's last lines", "It keeps the sentence that the app is free with no ads (allowed in a "
     "description, not on a slide) and gains the fonts credit that VEXED's license asks for."),
]


def esc(s):
    return html.escape(s, quote=True)


def jpg(src, dst, width):
    dst.parent.mkdir(parents=True, exist_ok=True)
    im = Image.open(src).convert("RGB")
    if im.width > width:
        im = im.resize((width, round(width * im.height / im.width)), Image.LANCZOS)
    im.save(dst, "JPEG", quality=84, optimize=True)
    return im.size


def assets():
    if PAGE.exists():
        shutil.rmtree(PAGE)
    for code, *_ in LANGS:
        for n in NAMES:
            jpg(OUT / code / "play" / f"{n}.png", PAGE / "s" / code / f"{n}.jpg", 540)
        jpg(OUT / code / "play_feature_graphic.png", PAGE / "s" / code / "feature.jpg", 1024)
    for fmt, width in (("appstore", 440), ("ipad", 516), ("social", 540)):
        for n in NAMES:
            jpg(OUT / "en" / fmt / f"{n}.png", PAGE / "s" / fmt / f"{n}.jpg", width)
    jpg(OUT / "en" / "social_card.png", PAGE / "s" / "card.jpg", 1200)
    for name, text in (("h1", "NOTHING"), ("h2", "LEFT OUT.")):
        im = px_image(text, NUM, INK)
        sh = px_image(text, NUM, PAPER)
        both = Image.new("RGBA", (im.width + 1, im.height + 1), (0, 0, 0, 0))
        both.alpha_composite(sh, (1, 1))
        both.alpha_composite(im, (0, 0))
        both.save(PAGE / f"{name}.png")


def count(text, limit):
    n = len(text)
    return f'<span class="n{" over" if n > limit else ""}">{n} / {limit}</span>'


def listing(code, play, store):
    p = json.loads((LISTINGS / "play" / f"{play}.json").read_text(encoding="utf-8"))
    a = json.loads((LISTINGS / "appstore" / f"{store}.json").read_text(encoding="utf-8"))
    rows = [("Play title", p["title"], 30), ("Play short description", p["shortDescription"], 80),
            ("App Store subtitle", a["subtitle"], 30),
            ("App Store promotional text", a["promotionalText"], 170),
            ("App Store keywords", a["keywords"], 100)]
    out = "".join(f'<div class="f"><div class="k">{k} {count(v, lim)}</div><p>{esc(v)}</p></div>'
                  for k, v, lim in rows)
    full = p["fullDescription"]
    out += (f'<div class="f"><div class="k">Description, both stores {count(full, 4000)}</div>'
            f'<pre>{esc(full)}</pre></div>')
    return f'<div class="lst" data-l="{code}">{out}</div>'


def build():
    assets()
    h1 = Image.open(PAGE / "h1.png").size
    h2 = Image.open(PAGE / "h2.png").size
    tabs = "".join(f'<button class="tab" data-l="{c}" aria-pressed="{"true" if c == "en" else "false"}">'
                   f'{esc(n)}</button>' for c, n, *_ in LANGS)
    slides = "".join(
        f'<figure style="--f:{FIELDS[i]}"><img data-n="{n}" src="s/en/{n}.jpg" alt="Slide {i + 1}" '
        f'loading="lazy"><figcaption>{i + 1:02d}{"" if i < 8 else " · App Store only"}</figcaption></figure>'
        for i, n in enumerate(NAMES))
    shapes = ""
    for fmt, label in (("appstore", "iPhone 6.9\", 1320×2868"), ("ipad", "iPad 13\", 2064×2752"),
                       ("social", "Social card, 1080×1350")):
        row = "".join(f'<img src="s/{fmt}/{n}.jpg" alt="{label}, slide {i + 1}" loading="lazy">'
                      for i, n in enumerate(NAMES))
        shapes += f'<h3>{esc(label)}</h3><div class="row {fmt}">{row}</div>'
    lists = "".join(listing(c, p, s) for c, _, p, s in LANGS)
    review = "".join(f"<tr><th>{esc(a)}</th><td>{esc(b)}</td><td>{esc(c)}</td></tr>" for a, b, c in REVIEW)
    decide = "".join(f"<li><b>{esc(a)}.</b> {esc(b)}</li>" for a, b in DECISIONS)

    doc = f'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Nothing Left Out: the Makapix Club store identity, for approval</title>
<style>
*{{box-sizing:border-box}}
body{{margin:0;background:{PAPER};color:{INK};font:16px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}}
header{{background:{YELLOW};padding:48px 24px 40px;border-bottom:6px solid {INK}}}
.wrap{{max-width:1120px;margin:0 auto}}
.px{{image-rendering:pixelated;display:block;max-width:100%;height:auto}}
.eyebrow{{font-weight:700;letter-spacing:.08em;text-transform:uppercase;font-size:13px;margin:0 0 20px}}
header p.lead{{font-size:20px;max-width:720px;margin:24px 0 0;font-weight:600}}
.facts{{display:flex;flex-wrap:wrap;gap:8px;margin-top:20px}}
.facts span{{background:{INK};color:{YELLOW};padding:6px 10px;font-weight:700;font-size:14px}}
section{{padding:44px 24px;border-bottom:3px solid {INK}}}
h2{{font-size:30px;line-height:1.15;margin:0 0 8px;text-wrap:balance}}
h3{{font-size:16px;margin:28px 0 10px}}
p.sub{{max-width:760px;margin:0 0 20px}}
.tabs{{display:flex;flex-wrap:wrap;gap:8px;margin:0 0 18px;position:sticky;top:0;background:{PAPER};padding:10px 0;z-index:2}}
.tab{{font:inherit;font-weight:700;padding:8px 14px;border:3px solid {INK};background:{PAPER};color:{INK};cursor:pointer;box-shadow:4px 4px 0 {INK}}}
.tab[aria-pressed=true]{{background:{INK};color:{YELLOW}}}
.tab:focus-visible{{outline:3px solid {BLUE};outline-offset:2px}}
.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:18px}}
figure{{margin:0}}
figure img{{width:100%;height:auto;display:block;border:3px solid {INK};box-shadow:6px 6px 0 {INK};background:var(--f)}}
figcaption{{font-size:13px;font-weight:700;margin-top:10px}}
.feature{{max-width:640px;width:100%;height:auto;border:3px solid {INK};box-shadow:6px 6px 0 {INK};display:block;margin-top:8px}}
.row{{display:flex;gap:14px;overflow-x:auto;padding:4px 8px 14px 0}}
.row img{{height:340px;width:auto;border:3px solid {INK};flex:none}}
.lst{{display:none}} .lst.on{{display:block}}
.f{{border:3px solid {INK};background:#fff;padding:14px 16px;margin:0 0 14px}}
.f .k{{font-weight:700;font-size:13px;text-transform:uppercase;letter-spacing:.05em;display:flex;justify-content:space-between;gap:12px}}
.f p{{margin:6px 0 0;font-size:18px;overflow-wrap:anywhere}}
.f pre{{margin:10px 0 0;white-space:pre-wrap;font:inherit;font-size:15px;overflow-wrap:anywhere}}
.n{{font-variant-numeric:tabular-nums;color:#555}} .n.over{{color:#c00}}
.tw{{overflow-x:auto}}
table{{border-collapse:collapse;width:100%;min-width:560px}}
th,td{{text-align:left;vertical-align:top;padding:10px 12px;border-bottom:2px solid {INK}}}
th{{white-space:nowrap}}
ol,ul{{max-width:820px;padding-left:22px}} li{{margin:0 0 10px}}
code{{font-size:14px;overflow-wrap:anywhere}}
footer{{padding:28px 24px;font-size:14px}}
</style>
</head>
<body>
<header><div class="wrap">
  <p class="eyebrow">Makapix Club · store identity · goes live with the next release</p>
  <img class="px" src="h1.png" width="{h1[0] * 8}" height="{h1[1] * 8}" alt="Nothing">
  <img class="px" src="h2.png" width="{h2[0] * 8}" height="{h2[1] * 8}" alt="left out." style="margin-top:10px">
  <p class="lead">The chosen palette, finished: ten slides in eight languages and three shapes, and the
  store text rewritten to lead with the Makapix Editor. Nothing here is uploaded yet. The store text
  needs your approval.</p>
  <div class="facts"><span>8 languages</span><span>3 store shapes</span><span>240 slides</span>
  <span>7 independent reviews</span><span>Not uploaded</span></div>
</div></header>

<section><div class="wrap">
  <h2>The slides, in every language</h2>
  <p class="sub">The phone shape (1080×1920). Google Play takes the first eight, the App Store all ten.
  Every tool, option and mode named on a slide is read from the app's own translation, so the store
  and the app use one word.</p>
  <div class="tabs" role="group" aria-label="Language">{tabs}</div>
  <div class="grid" id="grid">{slides}</div>
  <h3>Play feature graphic</h3>
  <img class="feature" id="feature" src="s/en/feature.jpg" alt="Play feature graphic">
</div></section>

<section><div class="wrap">
  <h2>The store text</h2>
  <p class="sub">Editor first, Makapix Club second. It follows the language chosen above. The App Store
  uses the same description as Google Play.</p>
  {lists}
</div></section>

<section><div class="wrap">
  <h2>Composed again for each shape</h2>
  <p class="sub">A taller canvas gets more wall, not a stretched picture. English shown; all eight
  languages are built in every store shape.</p>
  {shapes}
  <h3>Link card, 1200×630</h3>
  <img class="feature" src="s/card.jpg" alt="Link preview card">
</div></section>

<section><div class="wrap">
  <h2>What the reviewers found</h2>
  <p class="sub">One native-level reviewer per language read the slides and the store text against the
  glossary and the app's own words. Their findings are applied; the reports are in
  <code>docs/i18n/review/wall-&lt;lang&gt;.md</code>.</p>
  <div class="tw"><table>{review}</table></div>
</div></section>

<section><div class="wrap">
  <h2>What I decided, for you to overrule</h2>
  <ul>{decide}</ul>
</div></section>

<section><div class="wrap">
  <h2>Release day</h2>
  <ol>
    <li>Rebuild the slides, then one command replaces the text, screenshots and feature graphic of every
    Google Play language in a single edit: <code>python tools/play_publish.py listings</code>.</li>
    <li>App Store: subtitle, promotional text, keywords, description and both screenshot sets per locale,
    on the version that carries the Emoji tool.</li>
    <li>When both stores show the new set, the dark set is retired to git history and this one becomes
    <code>docs/marketing</code>.</li>
  </ol>
</div></section>

<footer><div class="wrap">Community art is credited on each slide by handle. Fonts: VEXED (CC BY 4.0),
Fusion Pixel, BoutiqueBitmap and others (SIL OFL). Emoji: SerenityOS (BSD 2-Clause).</div></footer>
<script>
const tabs=[...document.querySelectorAll('.tab')];
function pick(l){{
  tabs.forEach(t=>t.setAttribute('aria-pressed',t.dataset.l===l));
  document.querySelectorAll('#grid img').forEach(i=>{{i.src='s/'+l+'/'+i.dataset.n+'.jpg'}});
  document.getElementById('feature').src='s/'+l+'/feature.jpg';
  document.querySelectorAll('.lst').forEach(d=>d.classList.toggle('on',d.dataset.l===l));
}}
tabs.forEach(t=>t.addEventListener('click',()=>pick(t.dataset.l)));
pick('en');
</script>
</body>
</html>
'''
    (PAGE / "index.html").write_text(doc, encoding="utf-8", newline="\n")
    n = sum(1 for f in PAGE.rglob("*") if f.is_file())
    size = sum(f.stat().st_size for f in PAGE.rglob("*") if f.is_file())
    print(f"page/ : {n} files, {size / 1e6:.1f} MB")


if __name__ == "__main__":
    build()
