# Pixel tap: a tap paints one pixel, a drag keeps the brush

**Decided and implemented 2026-12-05** (user request; a two-round interview). Shell only:
`_beginPixelTap` / `_stillPixelTap` / `_abortPixelTap` / `_plotCursor` in
`app/lib/editor/editor_page.engine.dart`, the gesture hooks in `editor_page.canvas.dart`, the
chip in `editor_page.controls.dart`, the symbol in `widgets/pixel_tap_symbol.dart`. No engine
change, no new verb, no journal epoch bump.

**What.** A chip in the tool options row. While it is on, a **tap** on the canvas paints exactly
one pixel, whatever the Size slider says, and a **drag** paints with the brush as always. It
lets an artist keep a wide brush for strokes and still fix single pixels without touching Size.

**User decisions.**

- The name is **Pixel tap** (working name "single-pixel dabs"; "Tap dot", "Single-pixel taps"
  and "Fine tap" declined).
- Tools: **Pencil, Brush, Eraser, Dodge, Burn, Blur**: every tool with a Size slider except the
  Airbrush, whose 1 px spray in Dots or Mist can land nothing.
- **One switch for all six, off by default, remembered across restarts** (pref
  `editor.pixelTap_v1`). Session-only and per-tool were declined.
- The chip shows a **symbol, no word**: one solid pixel inside a dashed brush outline (a tapping
  hand, a pixel with tap rings, and the text "1px" were declined). It sits **near the end of the
  row, before the Draft chip**.
- **The pixel shows the moment the finger lands**, and grows into the full brush when the
  finger starts to travel ("nothing until the press resolves" was declined).
- **Precision mode: Draw paints one pixel.** The reticle keeps outlining the brush at its Size,
  so a Size change still shows, and outlines the one pixel as well, which also tells the artist
  the chip is on. Hold and its drags keep the brush.

**What a tap is** (my call, not asked). A press is a tap until it has left BOTH a slop circle
around where it landed (12 logical px for a finger, 3 for a mouse or a stylus) AND the canvas
cell it landed on. The second half matters at high zoom, where one cell is far wider than the
slop: a finger that wobbles inside one big pixel is still tapping it. How long the press lasts
does not matter. Once a press has become a drag it stays one.

**How it works.** With the chip on and Size above 1, pointer-down sends `SetBrushSize(1)` and
`PointerDown` to the engine: a provisional size-1 stroke, visible at once through the normal
stroke preview.

- **Lift while still a tap:** `PointerUp`, then `SetBrushSize(N)`. The one-pixel stroke stands
  as an ordinary undo step.
- **Travel:** `CancelStroke`, `SetBrushSize(N)`, then `PointerDown` at the ORIGINAL press cell
  and the moves as usual. The stroke starts where the finger landed, so nothing of the drag is
  lost.
- **A second finger, Esc, Undo, a tool switch:** `CancelStroke`, `SetBrushSize(N)`.

**The Journal stays clean.** The provisional lines are run with `_send(journal: false)`. They
enter the Journal only when the press resolves as a tap (or when any other recorded line is
sent while it is still undecided, so the record keeps the engine's order). A drag therefore
replays as exactly the plain stroke it became, with no flicker of a canceled pixel and no
`CancelStroke` beat in a timelapse; a tap replays as `SetBrushSize(1)`, `PointerDown`,
`PointerUp`, `SetBrushSize(N)`. This is sound because a canceled stroke of these six tools
leaves the engine exactly as it was: none of them draws from the RNG (the Airbrush, which
does, is not among them), and a canceled stroke inside a Stroke Draft is peeled off the Draft.

**What follows from "a tap is a size-1 stroke".** Everything a stroke honors applies to the
pixel: the selection, the pattern gate (a tap on a pattern's OFF cell paints nothing), Mirror
(each image gets its pixel), Wrap, the Eraser's scope and Intensity, a Stroke Draft (the pixel
joins it), and the Eraser's Repeat record (a one-pixel coat). AA does nothing at size 1. With
the Pencil's pixel-perfect option the tap is its usual single plot. At Size 1 the chip changes
nothing and no provisional stroke is opened.

**Not done.** No keyboard shortcut. No tip on the canvas when the chip is on. The Airbrush. The
translations of the name and the tip in the seven other languages are first drafts and have not
had the per-language review.
