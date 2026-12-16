"""Request 16: the ideas as one web page (page/index.html plus copies of the pictures)."""
import glob, html, os, shutil
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
PAGE = os.path.join(HERE, "page")
NEED = {"own": "Only its layer", "time": "Time", "below": "Layers below", "frames": "Other frames"}

# number, name, novelty, needs, note on needs, picture, caption, text, settings, watch out
BIG = [
 (1, "Body light", "High", ["own"], "time, if the light should move", "01-body-light.gif",
  "Left: the flat drawing. Right: the same pixels, lit by a light that circles.",
  "You draw flat colors; the Effect rounds them and lights them. Large patches of color swell from their edges, small patches on them become low bumps, and tiny details like eyes are left alone. Shading moves in whole steps along each color’s own ramp, so you get hard bands like hand shading.",
  "light direction (handle), roundness, number of steps, turning light on or off",
  "It guesses form from color patches. My first version turned the face to mud, so it needs tuning on real art and will suit some styles only."),
 (2, "Each on its own", "High", ["time"], "", "02-each-on-its-own.gif",
  "Ten fish and their bubbles, all on one layer. One Effect moves each at its own pace.",
  "Every shape that touches nothing else gets its own timing. Stars twinkle, fireflies drift, coins bob, bubbles rise. Today that means one layer per fish and a move on every frame.",
  "motion (bob, drift, twinkle, quarter turns, pop), distance, speed, shuffle",
  "Two shapes that touch count as one, so painting can join them mid-stroke and change their timing."),
 (3, "Painted water", "High", ["below", "time"], "", "03-painted-water.gif",
  "Left: a flat blue area. Right: the same area reflects the scene beneath the layer.",
  "The layer’s pixels say where the water is. They show the scene mirrored at the top of the painted area, shifted row by row and tinted with the color you painted. A puddle works as well as a sea.",
  "ripple size, ripple speed, how much of your color shows, glints",
  "It mirrors a flat picture, so things nearer or farther than the shore reflect at the wrong height. A waterline handle would fix most cases."),
 (4, "Lamp", "High", ["below"], "time, for the flicker", "04-lamp.gif",
  "One daytime drawing gives you the night version, flicker included.",
  "The layer becomes a light source. Art beneath steps up its ramp near the light and down it far away, with dithered borders between the bands.",
  "center and reach (handle), color of the light, darkness outside, flicker",
  "It reverses a decision: ADR 0064 declined adjustment layers that change everything beneath them, and Lamp is one in practice."),
 (5, "Chasing lights", "High", ["time"], "", "05-chasing-lights.gif",
  "Bulbs sit at even steps along the outline and light in turn.",
  "It works on any shape. On words from the Text tool it gives an instant theater sign.",
  "bulb spacing, two colors, speed and direction, run or blink",
  "Very small or thin shapes have little outline to walk, so the bulbs crowd together."),
 (6, "Crumble", "High", ["time"], "", "06-crumble.gif",
  "The skull falls apart as sand, heaps up, and rises again.",
  "Pixels let go from a side you choose, fall, slide off each other and heap up. Reversed, the heap builds the drawing.",
  "where it starts (handle), fall or rise, how loose the grains are, when it begins",
  "Frame 40 needs the 39 before it, so it costs the most of the single-layer ideas. It also has an end, so it loops only by playing back."),
 (7, "Console rules", "High", ["own"], "", "07-console-rules.png",
  "Left: the drawing. Center: in the style of a ZX Spectrum. Right: in the style of a Commodore 64.",
  "Palettize limits which colors you use. This limits where: two colors per 8×8 cell, or four per cell with double-wide pixels. The clash at cell borders is the charm, and it updates as you paint.",
  "machine, dither amount, shift of the cell grid",
  "The rules belong to a whole picture, and an Effect sees one layer. These pictures are approximations of the hardware."),
 (8, "Overgrowth", "High", ["own"], "time, to build up", "08-overgrowth.png",
  "Left: the ruin. Center: snow and icicles. Right: moss and vines.",
  "Something settles on every edge that faces up and hangs from every edge that faces down. Change the ruin and the snow moves with it.",
  "what grows (snow, moss, rust, slime, sand), how much, how far it hangs, shuffle",
  "It cannot tell a ledge from a foot on the ground. I had to add a rule that the lowest edge grows nothing."),
 (9, "Thick turn", "High", ["time"], "", "09-thick-turn.gif",
  "One drawn coin, spinning with a visible edge.",
  "The layer gets a thickness and turns around an upright or level axis. Coins, hearts, cards, logos and keys spin without a single in-between frame being drawn.",
  "thickness, edge color, axis (handle), turns per loop or a fixed angle",
  "The back is the front mirrored, so letters read backward."),
 (10, "Smear", "Medium", ["frames"], "", "10-smear.gif",
  "Both sides move. Left: the art as drawn. Right: long jumps are filled with streaks.",
  "Where the shape jumps far between two frames, the Effect fills the way with streaks that thin out behind it. Slow frames stay untouched.",
  "length, raggedness, how far a jump must be to count, colors of the tail",
  "It must find the same layer in the frame before, which the editor cannot do yet."),
]
# number, name, novelty, needs, picture, caption, text, settings
SMALL = [
 (11, "Grow in", "High", ["time"], "11-grow-in.gif", "The finished vine, then the same vine growing from its root.",
  "The drawing spreads from a point you place, through connected pixels. Vines climb, lightning strikes, handwriting writes itself.", "start (handle), speed, soft or sharp tip, stay or leave"),
 (12, "Crowd", "High", ["own"], "12-crowd.png", "One tree on its layer, then a forest from that one tree.",
  "The content repeats across an area, nearer copies in front, each slightly different in tint and mirrored at random.", "area (handle), how many, variation, shuffle"),
 (13, "Craft", "High", ["own"], "13-craft.png", "The drawing, then in beads, in cross-stitch and in bricks.",
  "Each small cell becomes one bead, stitch, brick or knitted loop in the cell’s color. It suits the larger canvas of 1.30.0, since the result needs room.", "material, cell size, background"),
 (14, "Peek-through", "High", ["below"], "14-peek-through.gif", "Someone walks behind the house: hidden on the left, visible on the right.",
  "Put it on a wall. Wherever the layer right below has content, the wall opens in a dither pattern, as games do when the hero walks behind a house.", "hole size, pattern, outline only"),
 (15, "Train", "Medium", ["frames"], "15-train.gif", "One animated head, then the same head followed by its own past.",
  "The layer is drawn again as it was a few frames ago, several times. One drawn head becomes a caterpillar; a dash leaves ghosts.", "how many, how late, fading colors"),
 (16, "Landing shadow", "Medium", ["below"], "16-landing-shadow.gif", "A jumping cat, then the same jump with a shadow on the platform.",
  "The shadow lies on a ground line and falls only on art beneath it, so it is cut off at the platform’s edge. It shrinks and lightens as the figure rises.", "ground line and light (handle), flatness, darkness in ramp steps"),
 (17, "Lens", "Medium", ["below"], "17-lens.gif", "The painted disc, then as a 2× magnifier, then as ripples.",
  "Painted pixels disappear and bend what is under them: magnifier, ripples, glass brick or heat haze.", "mode, strength, tint"),
 (18, "Boil", "Medium", ["time"], "18-boil.gif", "A still ghost, then one whose edge trembles.",
  "The outline wobbles every few frames, like hand-traced animation, while the inside stays calm.", "amount, how long each drawing holds, number of drawings"),
 (19, "Readable edge", "Medium", ["below"], "19-readable-edge.png", "Words lost in a busy background, then with an edge that adapts.",
  "An outline that turns light or dark, pixel by pixel, to stand out from whatever lies under it.", "the two colors, width, how easily it switches"),
 (20, "Gem cut", "Medium", ["own"], "20-gem-cut.gif", "A flat heart, then the same heart cut into facets. The jumping glint needs time.",
  "The shape is cut into flat facets, each one step of the ramp. With time, a glint jumps from facet to facet.", "facet size, light (handle), shuffle"),
 (21, "Burn away", "Medium", ["time"], "21-burn-away.gif", "A map, then the same map eaten by fire.",
  "A ragged front with a hot edge and a charred border crosses the layer. Other looks: acid, ice, teleport.", "direction (handle), look, raggedness"),
 (22, "Wallpaper", "Medium", ["own"], "22-wallpaper.png", "One small tile, then mirrored, turned, and shifted like bricks.",
  "The content tiles the canvas in a choice of arrangements. Paint one tile and watch the pattern change.", "arrangement, tile area (handle)"),
 (23, "Sway", "Medium", ["time"], "23-sway.gif", "A still meadow, then the same meadow in the wind.",
  "Grass, hair and flags bend. Rows of pixels shift, more the farther they are from a line you place.", "anchor line (handle), reach, waves, speed"),
 (24, "Color cycle", "Low", ["time"], "24-color-cycle.gif", "A painted waterfall, then the same pixels with their colors marching along.",
  "No pixel moves; a run of colors steps one place each frame. The classic trick of 1990s landscape art.", "first and last color, speed, direction, there and back"),
 (25, "Selective outline", "Low", ["own"], "25-selective-outline.png", "No outline, then today’s one-color Outline, then a selective one.",
  "The outline is a darker step of whatever it touches, lighter and broken on the lit side. Aseprite scripts do it already, yet it may be the most used idea here.", "steps darker, light side"),
]
e = html.escape


def tags(nov, needs, note=""):
    t = "".join(f'<li>{NEED[n]}</li>' for n in needs)
    extra = f' <span class="note">plus {e(note)}</span>' if note else ""
    return (f'<div class="facts"><span class="nov n-{nov.lower()}">{nov} novelty</span>'
            f'<span class="sees">Sees:</span><ul>{t}</ul>{extra}</div>')


def pick(n, name):
    return f'<button type="button" class="pick" id="pick-{n}" aria-pressed="false" data-name="{n}. {e(name)}">Pick<span class="vh"> {e(name)}</span></button>'


def figure(pic, cap):
    w, h = Image.open(os.path.join(PAGE, "pictures", pic)).size
    still = f'<source media="(prefers-reduced-motion: reduce)" srcset="pictures/{pic[:-4]}-still.png">' if pic.endswith("gif") else ""
    return (f'<figure><div class="stage"><picture>{still}<img src="pictures/{pic}" width="{w}" height="{h}" alt="{e(cap)}"></picture></div>'
            f'<figcaption>{e(cap)}</figcaption></figure>')


def big(i):
    n, name, nov, needs, note, pic, cap, text, sets, warn = i
    return f'''<article class="idea" id="idea-{n}" data-needs="{' '.join(needs)}">
{figure(pic, cap)}
<div class="words"><header><h3><span class="num">{n}</span> {e(name)}</h3>{pick(n, name)}</header>
{tags(nov, needs, note)}<p>{e(text)}</p>
<dl><dt>Settings</dt><dd>{e(sets)}</dd><dt>Watch out</dt><dd>{e(warn)}</dd></dl></div></article>'''


def small(i):
    n, name, nov, needs, pic, cap, text, sets = i
    wide = " wide" if pic.startswith("13") else ""
    return f'''<article class="mini{wide}" id="idea-{n}" data-needs="{' '.join(needs)}">
<header><h3><span class="num">{n}</span> {e(name)}</h3>{pick(n, name)}</header>
{figure(pic, cap)}
<p>{e(text)}</p>
<dl><dt>Settings</dt><dd>{e(sets)}</dd></dl>{tags(nov, needs)}</article>'''


os.makedirs(os.path.join(PAGE, "pictures"), exist_ok=True)
for f in glob.glob(os.path.join(HERE, "pictures", "*")):
    shutil.copy(f, os.path.join(PAGE, "pictures"))
    if f.endswith(".gif"):
        im = Image.open(f)
        im.seek(im.n_frames // 3)
        im.convert("RGB").save(os.path.join(PAGE, "pictures", os.path.basename(f)[:-4] + "-still.png"), optimize=True)

t = open(os.path.join(HERE, "page_template.html"), encoding="utf8").read()
t = t.replace("<!--FIRST-->", "\n".join(map(big, BIG[:3]))).replace("<!--REST-->", "\n".join(map(big, BIG[3:])))
t = t.replace("<!--SMALL-->", "\n".join(map(small, SMALL)))
open(os.path.join(PAGE, "index.html"), "w", encoding="utf8", newline="\n").write(t)
