# Gradient layers: a gradient kept live is a layer, not an overlay

**Decided and implemented 2026-12-07** (user request, after two pros/cons reviews and two
question rounds the same day; every rule below is the user's unless marked *mine*). Engine:
`Live::Gradient` and `GradientLive` (`crates/engine/src/live.rs`); `gradient_draft_spec`,
`draft_live`, `live_shape_target`, `shape_keep_live`, `LiveSeed::Gradient`
(`session/live.rs`); `shape_commit_above`, `gradient_preview_frame`, `layer_block`
(`session.rs`); `live_draft_target` (`session/canvas.rs`); `Layer::folded` (`document.rs`).
Shell: `LiveGradient` (`app/lib/editor/live/effect_model.dart`), `_openGradient`,
`_canKeepLive`, `_keepLiveActiveDraft` (`editor_page.live.dart`). Amends ADR 0064, 0066, 0072
and 0073. Live layers are still behind the build switch.

**Why.** Keep live on a gradient Draft added a Gradient overlay Effect to the active layer. An
overlay recolors the pixels a layer already has and keeps each pixel's alpha, so on an empty
layer, the most natural place to start a gradient, it showed nothing: the Draft was consumed
and the canvas stayed blank. ADR 0064 had declined a Gradient layer on the grounds that the
overlay covered the case. It does not.

Two smaller fixes were weighed first and set aside. Painting the empty layer black under the
overlay makes the gradient visible, but the black is real: it shows when the Effect is switched
off, darkens the gradient when the overlay's opacity is lowered, and turns a stop that fades to
nothing into a fade to black. Hiding the button on an empty layer is honest, but refuses the
one thing the artist asked for.

**What.**

- **A Gradient layer is a fifth kind of Live layer.** It holds the Gradient tool's settings
  (kind, the two endpoints, the colors, smoothing, dither) and fills the canvas with them,
  exactly as the tool's Commit paints an empty layer. A color keeps its own alpha, so a
  gradient that fades to nothing shows the layers below.
- **Keep live on a gradient Draft always makes a new Gradient layer** just above the active
  layer, and that layer becomes the active one: the same rule as a shape, a line, text and an
  emoji (ADR 0073). An empty layer the artist started on stays empty underneath. Declined:
  turning a fully empty active layer into the Gradient layer (no leftover layer, but a second
  rule, a "fully empty" cliff, and a different outcome from shapes), and keeping the overlay
  as the outcome on a layer that has content (two outcomes from one button).
- **The Gradient overlay Effect stays**, added from the Effects sheet. It is the tool for
  tinting what a layer already holds.
- **It is edited like a Shape layer.** Picking the Gradient tool while the layer is active, or
  Edit on its sheet, opens it as a Draft with its two handles; the tool takes the layer's
  kind, colors, smoothing and dither for the length of the edit and gives the artist's own
  back afterwards. Commit writes the Draft back. A gradient Draft drawn fresh over it is a new
  gradient.
- **A plain Commit of a gradient Draft drawn fresh over any Live layer paints a new Pixel
  layer above it**, which becomes active. ADR 0073 had left that Commit refused; this brings
  the gradient in line with the figures, text and emoji.
- **No Keep live while something is selected.** The Draft then shows the gradient inside the
  selection, and a Live layer holds no selection, so the button is not offered (as before, when
  the outcome was an Effect).
- **Move shifts the endpoints.** The canvas stays covered; only where the colors fall moves.
- **Rotate and Resize change the endpoints**, as ADR 0072 does for a Shape layer: Rotate turns
  them about their midpoint, Resize moves them apart about it along the canvas axes, and a
  Transform effect on the layer is done to the endpoints too, so the gradient is always drawn
  afresh and never resampled (a resampled gradient would leave the canvas corners empty).
  Keep live is not offered on those two Drafts there: Commit already keeps the layer live.
- **Where endpoints cannot say what was asked, the closest endpoints are used and the layer
  stays live.** A Conical gradient that is flipped has its endpoints mirrored but keeps
  sweeping the same way round, and a stretch along one axis leaves a Radial gradient round.
  Declined: refusing those cases with a "rasterize first" message.
- **Painting on it is refused** with "this is a gradient layer, rasterize it to paint on it".
  Rasterize, Apply effects, merges, the skip rules for frame and batch verbs, and the
  canvas-wide transforms treat it as any Live layer.
- **Repeat and Echo** (ADR 0066) make another Gradient layer, as for every Keep live that
  makes a layer.

**Engineering notes (mine).**

- **No new verb, and `GradientKeepLive()` keeps its old meaning.** The shell now sends
  `ShapeKeepLive()` for a gradient Draft; the engine did nothing for that verb with the
  Gradient tool in hand, and no shell ever sent it, so no recorded journal changes. The old
  verb still adds a Gradient overlay, because journals from the first betas hold it and must
  replay as recorded. No journal epoch.
- **Spec:** `gradient,KIND,X0,Y0,X1,Y1,linear|smooth,DITHER,#RRGGBBAA@POS,…` with 2 to 32
  stops (16 when this was written; raised the same day, before any release beyond the beta). A position is in millionths, not the overlay's thousandths: the tool spaces colors by
  a fraction, and a thousandth of a 512-pixel gradient is half a pixel, enough to move a
  dithered edge away from what Commit paints.
- **`.mkpx`:** no new version. v11 stores a Live layer's settings as its spec string, so the
  new kind is a new first token. A build from before this change refuses a file that holds a
  Gradient layer (unknown kind), as it refuses any damaged v11 file; the betas are the only
  such builds. The format addendum lists the new row.
- **A quarter turn that would land between pixels.** When the endpoints are an odd number of
  pixels apart on one axis and an even number on the other, their exact midpoint is not a
  point a quarter turn maps the pixel grid onto, and rounding would creep: four turns would
  not bring the gradient back. The pivot then sits half a pixel off the midpoint, toward the
  second endpoint along the odd axis. That half pixel turns with the gradient, so the pivot is
  the same point before and after each quarter turn: two turns reverse the gradient exactly
  and four are no change. The shell's handle is drawn at the plain midpoint.
- **The Draft preview over a Live layer.** A gradient Draft is previewed by compositing the
  frame with the gradient painted in. Over a Live layer that used to show nothing (the commit
  was refused anyway); now the preview paints a stand-in layer above the active one, where the
  commit will put it.
- **The shell's roster.** The Gradient tool holds a fixed number of colors, evenly spaced. A
  Gradient layer made elsewhere with more colors, or uneven positions, draws as stored, and
  takes the tool's even spacing and first colors if it is edited.

**Consequences.**

- A gradient on a fresh layer is one drag and one tap, and stays editable.
- Keep live on a gradient Draft no longer tints the active layer's content. That takes the
  Effects sheet now (Add, Gradient overlay), which starts from the tool's colors.
- The leftover empty layer in "new layer, drag, Keep live" is the artist's to delete.
- Tests: `live.rs` and `session/live.rs` (six new engine tests), `live_effect_model_test.dart`,
  and one real-editor test in `app/test_engine/editor_live_layers_test.dart`.
