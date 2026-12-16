# Novel Effects for the Makapix Editor: a brainstorm

2026-12-16. Ideas only: nothing here is decided or built. Your answers that shaped it are in
[`questions.md`](questions.md): judge by novelty first, no limit on colors, three or four settings
plus a handle on the canvas, and Effects may see time, the layers below, and other frames.

The pictures show the layer before on the left and the Effect on the right. Throwaway scripts
(`mockups.py`, `mockups2.py`) drew them, and each "after" is computed from its "before" by a rule, not drawn by
hand. They move in any viewer that plays GIFs.

## The short version

- **Build first: Each on its own, Body light, Painted water.** They look the least like anything
  other pixel editors offer, and each turns a plain layer into something that would take an hour
  by hand.
- **Letting Effects see time is the change that pays most.** It unlocks nine of the 25 ideas by
  itself and makes four others move.
- **Eight ideas need no change to how Effects work today.** The best three are Body light with a
  fixed light, Overgrowth, and Console rules.
- **Leave other frames for last.** Only two ideas need them, and a layer has no link today to "the
  same layer" in the next frame.

## All 25 at a glance

Novelty compares with what I could check (see "How novel is this?" at the end). "Needs" is what
the Effect must see besides its own layer.

| # | Effect | In one line | Needs | Novelty |
|---|---|---|---|---|
| 1 | **Body light** | Flat colors become rounded, shaded forms, lit from a handle | nothing (time, to move the light) | High |
| 2 | **Each on its own** | Every separate shape on the layer moves or twinkles by itself | time | High |
| 3 | **Painted water** | Paint a flat area and it reflects the scene above it | below, time | High |
| 4 | **Lamp** | The layer becomes a light and the scene beneath turns to night | below, time for flicker | High |
| 5 | **Chasing lights** | Sign bulbs run around the outline | time | High |
| 6 | **Crumble** | The layer falls apart as sand and heaps up | time | High |
| 7 | **Console rules** | The layer obeys an old machine's color limits | nothing | High |
| 8 | **Overgrowth** | Snow, icicles, moss or vines grow on the edges | nothing | High |
| 9 | **Thick turn** | The layer becomes a thick piece that spins like a coin | time | High |
| 10 | **Smear** | Fast movement is filled in with streaks | other frames | Medium |
| 11 | **Grow in** | The drawing spreads from a point along its own lines | time | High |
| 12 | **Crowd** | One tree becomes a forest | nothing | High |
| 13 | **Craft** | The layer is rebuilt in beads, cross-stitch, bricks or knitting | nothing | High |
| 14 | **Peek-through** | A wall opens a dithered hole around whoever is behind it | below | High |
| 15 | **Train** | Copies of the layer follow it, each a few frames late | other frames | Medium |
| 16 | **Landing shadow** | A shadow lies on the ground and shrinks as the figure rises | below | Medium |
| 17 | **Lens** | Painted pixels bend what is under them: haze, glass, magnifier | below, time for haze | Medium |
| 18 | **Boil** | The edge trembles like hand-traced animation | time | Medium |
| 19 | **Readable edge** | An outline that turns light or dark to stand out from what is under it | below | Medium |
| 20 | **Gem cut** | The shape is cut into flat, shining facets | nothing | Medium |
| 21 | **Burn away** | A glowing ragged edge eats the layer | time | Medium |
| 22 | **Wallpaper** | The layer repeats in mirrored and turned tiles | nothing | Medium |
| 23 | **Sway** | Grass, hair and flags bend from a line you place | time | Medium |
| 24 | **Color cycle** | Colors march along a ramp: waterfalls, fire, neon | time | Low |
| 25 | **Selective outline** | An outline that takes its color from the pixels it touches | nothing | Low |

## Ten ideas in detail

### 1. Body light

![Flat mushroom, then the same one shaded by a light that circles it](pictures/01-body-light.gif)

You draw flat colors; the Effect rounds them and lights them. Each large patch of color swells from
its own edge, a small patch on it (the spots) is a low bump, and tiny details (the eyes) are left
alone. Light and shade are whole steps along each color's own ramp, warm toward the light and cool
away from it, so the result has hard bands like hand shading.

- **Settings:** light direction (handle), roundness, number of steps, one turn of the light on or off.
- **Why it stands out:** the Aseprite add-ons I found for this ask for a normal map. Here the
  drawing is enough, and the shading follows as you keep painting.
- **Watch out:** it guesses form from color patches. My first version treated every patch alike and
  turned the face to mud, so it needs tuning on real art, and it will suit some styles only.

### 2. Each on its own

![A school of fish, still, then every fish bobbing at its own pace](pictures/02-each-on-its-own.gif)

Paint ten fish on one layer and add one Effect. Every shape that touches nothing else gets its own
timing. Stars twinkle, fireflies drift, coins bob, bubbles rise.

- **Settings:** what they do (bob, drift, twinkle, spin by quarter turns, pop in and out), how far,
  how fast, shuffle.
- **Why it stands out:** today this means one layer per fish and a move on every frame.
- **Watch out:** two shapes that touch count as one, so painting can join them mid-stroke and change
  their timing.

### 3. Painted water

![A flat blue area below a lighthouse, then the same area reflecting it with ripples](pictures/03-painted-water.gif)

The layer's pixels say where the water is. They show the scene beneath mirrored at the top of the
painted area, shifted row by row, tinted with the color you painted. A puddle works as well as a sea.

- **Settings:** ripple size, ripple speed, how much of your color shows, glints.
- **Why it stands out:** I found no reflection tool in any editor I checked.
- **Watch out:** it mirrors a flat picture, so things standing nearer or farther than the shore
  reflect at the wrong height. A waterline handle would fix most cases.

### 4. Lamp

![A street by day, then the same street at night lit by its flickering lamp](pictures/04-lamp.gif)

The layer becomes a light source. Art beneath steps up its ramp near the light and down it far away,
with dithered borders between bands. One daytime drawing gives you the night version, flicker included.

- **Settings:** center and reach (handle), color of the light, darkness outside, flicker.
- **Watch out:** **this reverses a decision.** ADR 0064 declined adjustment layers that change
  everything beneath them, and Lamp is one in practice. Merging it down would also have to light the
  merged layer only, which looks different from the frame.

### 5. Chasing lights

![A plain arrow sign, then the same sign with bulbs running around it](pictures/05-chasing-lights.gif)

Bulbs sit at even steps along the outline and light in turn. It works on any shape, and on words
from the Text tool it gives an instant theater sign.

- **Settings:** bulb spacing, two colors, speed and direction, run or blink.
- **Watch out:** very small or thin shapes have little outline to walk, so bulbs crowd together.

### 6. Crumble

![A skull, then the same skull falling apart into a heap of sand and rising again](pictures/06-crumble.gif)

Pixels let go from a side you choose, fall, slide off each other and heap up. Reversed, the heap
builds the drawing.

- **Settings:** where it starts (handle), fall or rise, how loose the grains are, when it begins.
- **Watch out:** frame 40 can only be found by computing the 39 before it, so it costs the most of
  the single-layer ideas. It also has an end, so it cannot loop unless it plays back.

### 7. Console rules

![A parrot, then in ZX Spectrum style, then in Commodore 64 style](pictures/07-console-rules.png)

Palettize limits which colors you use. This limits **where**: two colors per 8×8 cell (ZX Spectrum,
center), or four per cell with double-wide pixels (Commodore 64, right). The clash at cell borders
is the charm, and it updates as you paint.

- **Settings:** machine, dither amount, shift of the cell grid.
- **Watch out:** the rules belong to a whole picture, and an Effect sees one layer. My versions are
  approximations, not exact hardware behavior.

### 8. Overgrowth

![A stone ruin, then with snow and icicles, then with moss and vines](pictures/08-overgrowth.png)

Something settles on every edge that faces up and hangs from every edge that faces down. Change the
ruin and the snow moves with it.

- **Settings:** what grows (snow, moss, rust, slime, sand), how much, how far it hangs, shuffle.
- **With time:** it can build up over the animation.
- **Watch out:** it cannot tell a ledge from a foot on the ground. I had to add a rule that the
  lowest edge grows nothing.

### 9. Thick turn

![A coin, then the same coin spinning with a visible edge](pictures/09-thick-turn.gif)

The layer gets a thickness and turns around an upright or level axis. Coins, hearts, cards, logos
and keys spin without drawing a single in-between frame.

- **Settings:** thickness, edge color, axis (handle), turns per loop or a fixed angle.
- **Watch out:** the back is the front mirrored, so letters read backward. The turn is flat, with no
  perspective, which agrees with ADR 0064.

### 10. Smear

![A leaping slime, then the same leap with streaks between its positions](pictures/10-smear.gif)

Both sides here move: the left is the art as drawn. Where the shape jumps far from one frame to the
next, the Effect fills the way with streaks that thin out behind it. Slow frames stay untouched.

- **Settings:** length, raggedness, how far a jump must be to count, colors of the tail.
- **Watch out:** it must find the same layer in the frame before, which the editor cannot do yet. It
  also measures the move by the layer's middle, so a waving arm on a still body would not smear.

## The other fifteen

![The finished vine, then the same vine growing from its root.](pictures/11-grow-in.gif)

**11. Grow in.** The drawing appears from a point you place and spreads through connected pixels.
Vines climb, lightning strikes, handwriting writes itself. *Settings:* start (handle), speed, soft
or sharp tip, stay or leave.

![One tree on its layer, then a forest from that one tree.](pictures/12-crowd.png)

**12. Crowd.** The layer's content is repeated across an area, with those farther down in front and
each slightly different in tint and mirrored at random. *Settings:* area (handle), how many,
variation, shuffle.

![The drawing, then in beads, in cross-stitch and in bricks.](pictures/13-craft.png)

**13. Craft.** Each small cell becomes one bead, stitch, brick or knitted loop in the cell's color.
It suits the larger canvas of 1.30.0, since the result needs room. *Settings:* material, cell size,
background.

![Someone walks behind the house: hidden on the left, visible on the right.](pictures/14-peek-through.gif)

**14. Peek-through.** Put it on a wall or a tree. Wherever the layer right below has content, the
wall opens in a dither pattern, as games do when the hero walks behind a house. *Settings:* hole
size, pattern, outline only.

![One animated head, then the same head followed by its own past.](pictures/15-train.gif)

**15. Train.** The layer is drawn again as it was a few frames ago, several times. One drawn head
becomes a snake; a dash leaves ghosts. *Settings:* how many, how late, fading colors.

![A jumping cat, then the same jump with a shadow on the platform.](pictures/16-landing-shadow.gif)

**16. Landing shadow.** The silhouette is flattened onto a ground line and falls only on art that
exists beneath it. Lift the figure and the shadow shrinks. *Settings:* ground line and light
(handle), flatness, darkness in ramp steps.

![The painted disc, then as a 2× magnifier, then as ripples.](pictures/17-lens.gif)

**17. Lens.** Painted pixels disappear and bend what is under them. Modes: heat haze, glass brick,
ripples, 2× magnifier. *Settings:* mode, strength, tint.

![A still ghost, then one whose edge trembles.](pictures/18-boil.gif)

**18. Boil.** The outline wobbles by a pixel every few frames, like traced animation, while the
inside stays calm. *Settings:* amount, how many frames each drawing holds, number of drawings.

![Words lost in a busy background, then with an edge that adapts.](pictures/19-readable-edge.png)

**19. Readable edge.** An outline that picks its light or dark color pixel by pixel, depending on
what lies under it. Useful for text and characters over busy scenes. *Settings:* the two colors,
width, how easily it switches.

![A flat heart, then the same heart cut into facets. The jumping glint needs time.](pictures/20-gem-cut.gif)

**20. Gem cut.** The shape is divided into flat facets, each one step of the ramp, as if cut from
stone. With time, a glint jumps from facet to facet. *Settings:* facet size, light (handle), shuffle.

![A map, then the same map eaten by fire.](pictures/21-burn-away.gif)

**21. Burn away.** A ragged front crosses the layer with a hot edge and a charred border. Other
looks: acid, ice, teleport. *Settings:* direction (handle), look, raggedness.

![One small tile, then mirrored, turned, and shifted like bricks.](pictures/22-wallpaper.png)

**22. Wallpaper.** The content tiles the canvas, with a choice of mirrored, turned and brick-shifted
arrangements. You paint one tile and watch the pattern. *Settings:* arrangement, tile area (handle).

![A still meadow, then the same meadow in the wind.](pictures/23-sway.gif)

**23. Sway.** Pixels shift in whole rows or columns, more the farther they are from a line you place.
*Settings:* anchor line (handle), reach, waves, speed.

![A painted waterfall, then the same pixels with their colors marching along.](pictures/24-color-cycle.gif)

**24. Color cycle.** A run of colors moves one place along each frame. The classic trick of 1990s
landscape art; the gaps inventory lists it as D8. Pixel Composer has a Palette Shift node.
*Settings:* first and last color, speed, direction, there and back.

![No outline, then today’s one-color Outline, then a selective one.](pictures/25-selective-outline.png)

**25. Selective outline.** The outline is a darker step of whatever it touches and breaks open on
the lit side. Not new: Aseprite scripts do it. It is here because it may be the most **used** idea
on the page, and it could be a color option of the Outline we have. *Settings:* steps darker, light
side.

## What each permission costs

| Effects may see | Ideas it unlocks | What has to change |
|---|---|---|
| **Only their layer** (today) | 1, 7, 8, 12, 13, 20, 22, 25 | Nothing in the model: a new kind, its settings, its card in the sheet |
| **Time** | 2, 5, 6, 9, 11, 18, 21, 23, 24 | The frame's number and the frame count join what the cached result depends on |
| **Layers below** | 3, 4, 14, 16, 17, 19 | The result depends on everything beneath, so a stroke on a lower layer redraws the layers above it |
| **Other frames** | 10, 15 | A way to say which layer is "the same one" in another frame; none exists, since copies get new identities |

**How time could work without keyframes.** A moving Effect stores how many whole turns it makes per
animation. Each frame shows its own share of that. Because the turns are whole, the loop always
closes, and the same settings copied to every frame (Duplicate frame and Copy to other frames
already carry Effects) are enough to make it move. On a drawing with one frame it shows the first
moment, as you chose, and a **Start at** setting picks which moment that is. Pixelorama's way is
keyframes on a timeline, which is stronger but much more to handle on a phone.

**A catch for Effects that move pixels** (2, 6, 9, 11, 12, 22, 23). A stroke would land where the
pixel was drawn, not where it is shown. The beta already refuses painting through a Transform for
this reason. For these I would rather have the Effect **hold still while its layer is being
painted**, so the artist draws on the original.

## Suggested order

1. **With Effects as they are:** Body light with a fixed light, Overgrowth, Console rules, and
   Selective outline as an option of Outline. This tests the appetite at the lowest risk.
2. **Add time:** Each on its own, Chasing lights, Thick turn, and a turning Body light. Sway and
   Color cycle are small additions once this exists.
3. **Add the layers below:** Painted water first. Lamp only if you want to reopen the decision on
   adjustment layers.
4. **Add other frames:** Smear and Train, if layers ever gain a link between frames for another
   reason too.

## Questions to settle before any of this is built

1. Is Lamp worth reopening the ADR 0064 decision?
2. When frames last different times, should motion follow the frame count or the clock? The frame
   count is simpler and keeps every frame distinct.
3. Do hidden frames count in the loop? I would say no, since they are left out of the animation.
4. Should the shaded steps come from the artist's palette when it has a suitable ramp, or always be
   computed as in the pictures?
5. Does each Effect keep a fixed "shuffle" number in the file? It must, for the same drawing to look
   the same on every device.

## How novel is this?

"High" means I found no equivalent in what I checked on 2026-12-16; it does not prove that none
exists. I did not use the apps.

- **[Pixelorama](https://pixelorama.org/user_manual/image_effects/)** has the closest feature: its
  [layer effects](https://pixelorama.org/concepts/layer/) are non-destructive and can be animated
  with keyframes. The list is offset, mirror, rotate, flat to isometric, color adjustments, curves,
  palettize, posterize, gradient map, outline, drop shadow, gradient, pixelize and blur. Artists can
  also load their own shaders.
- **[Resprite](https://resprite.fengeon.com/)** names non-destructive stroke and hard-edged shadow.
- **[Pixquare](https://www.pixquare.art/)** names no layer effects on its site; a
  [Lospec listing](https://lospec.com/software/medium:pixel-art/category:animation) credits it with
  outline, drop shadow and glow.
- **[Pixel Composer](https://docs.pixel-composer.com/nodes)** is a desktop node editor, not a
  drawing app, and has the widest set: 2D Light, Bevel, 2D Extrude, Trail, Smear, Palette Shift,
  Voronoi, facets, and a node that separates shapes. It is why 10, 15, 20 and 24 are not marked
  High. Ideas 1, 2 and 9 overlap with its parts, but I saw no single step that does them. Its node
  list was read only in part.
- **Aseprite** add-ons: [Normal Shading](https://mooosik.itch.io/shading-extension) lights a sprite
  from a normal map, and [Selective Auto-Outline](https://indidesinglab.itch.io/aserprite-dinamic-outline-generator)
  does idea 25 as a one-time script.

## What the pictures do not prove

Each Effect was tried on one small drawing made to suit it, with ordinary decimal math. The engine
needs whole-number math that gives identical pixels on every device, and nothing was timed on a
phone or on a large canvas.
