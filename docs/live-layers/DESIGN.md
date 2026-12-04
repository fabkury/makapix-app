# Live layers and Effects — design

**Decided 2026-12-04** in a brainstorm and a design interview (the decisions are the user's;
anything marked *proposed* is mine and still open). **Not implemented.** Doctrine: ADR 0064 (the
model) and ADR 0065 (the file format). Vocabulary: `CONTEXT.md`. This document holds what the
ADRs do not: the slice plan, the settings of each kind and Effect, and the open points. When the
work is done it gets an "As built" section like `docs/frames-page/DESIGN.md`.

## Scope

| | In | Out |
|---|---|---|
| Live layer kinds | Shape, Line, Text, Emoji | Solid fill, Gradient, adjustment layers, Clone, Placed image |
| Effects | Outline, Drop shadow, Color overlay, Gradient overlay, Transform, HSV, Levels, Brightness/Contrast, Invert, Palettize | Blur-based effects, perspective, pattern overlay, posterize, gradient map |
| Other | Keep live, Rasterize, Apply effects, copy/paste effects, badges | Masking, clipping, alpha lock, a Live layer spanning frames |

## What the engine has today (surveyed 2026-12-04)

- `Layer` holds only pixels. The display is recomposited in full on every call; there is no
  cache and no dirty tracking.
- A figure Draft is two points plus live tool settings; `RepeatOp::Shape` is the closest thing
  to a stored parametric shape. Shapes: line, rectangle, ellipse, triangle.
- Text is laid out in Dart and reaches the engine as a 1-bit mask; an emoji as an RGBA sprite.
  The words, font, and emoji identity never reach the engine.
- The destructive Outline tool (`Session::outline`) already dilates and erodes with 4 or 8
  neighbors. No shadow code exists. Rotate and scale resample by nearest neighbor or cleanEdge.
- Layer attribute changes are recorded as whole-frame snapshots billed a flat 256 B per layer;
  memory censuses visit only layer pixels. Both need to learn about settings and caches.
- A stroke or figure commit on a locked layer is a silent no-op.

## Settings

**Live layers.** Each also has a position, changed by Move.

| Kind | Settings |
|---|---|
| Shape | figure (rectangle, ellipse, triangle), two corners, rotation, triangle tip, fill or outline, line width, color, AA, the Mirror and Wrap settings it was made with |
| Line | two ends, width, color, AA, Mirror and Wrap as above |
| Text | words, Font, pixel height, alignment, wrap width, color |
| Emoji | which emoji, whole-number scale |

**Effects.** Every Effect has an on/off switch. *Proposed* ranges follow existing tools.

| Effect | Settings | Made by |
|---|---|---|
| Outline | outside or inside, 4 or 8 neighbors, width, color | Effects sheet |
| Drop shadow | offset x and y, color, opacity; hard-edged | Effects sheet |
| Color overlay | color, opacity, blend mode | Effects sheet |
| Gradient overlay | the Gradient tool's settings and endpoints, opacity, blend mode | Effects sheet, or Keep live on a gradient Draft |
| Transform | offset, scale, rotation, flip, skew, cleanEdge on or off; one per layer | Effects sheet, or Keep live on a rotate or scale Draft |
| HSV | as the HSV Draft | Effects sheet, or Keep live |
| Levels | as the Levels Draft | Effects sheet, or Keep live |
| Brightness/Contrast | as its Draft | Effects sheet, or Keep live |
| Invert | none | Effects sheet |
| Palettize | which of the drawing's palettes to follow | Effects sheet |

## Rules, in one place

| Situation | Result |
|---|---|
| Paint tool on a Live layer | Refused, with a message naming the layer's kind and Rasterize |
| Paint tool on a locked layer | Refused, with a message (new) |
| Move on a Live layer | Works |
| Matching tool on an active Live layer | Reopens it as a Draft |
| Change Effects or Live settings on a locked layer | Refused |
| Merge down, Merge visible, Flatten | Merge to pixels, look unchanged, no message |
| Frame-scope Eraser; Layers page flip, rotate, invert, clear | Skip Live layers, say how many |
| Rasterize, Apply effects | Tap-again confirm, one undo step |
| Duplicate layer or frame, Copy to other frames | Effects and Live settings travel along |
| Keep live with a selection, on an Effect-making Draft | Button absent |
| 17th Effect, second Transform | Refused; folded into the existing Transform |
| Export, Club picture, replay | Same as the canvas |

## Slices

All land on `main`, hidden behind a build switch on `build.ps1` and `build_android.ps1`, each
complete and tested. Store releases are built without the switch until launch.

1. **Groundwork with Outline and Drop shadow.** Layer kind and Effect list in the document; the
   new format version (ADR 0065); undo records and history names; per-layer result cache and its
   memory billing; compositor reads the cache; DSL verbs; CLI probes; fuzz alphabet. Messages on
   locked layers.
2. **Effects sheet.** Add, reorder, switch, remove, settings, live canvas; Copy and Paste effects;
   Layers page paste and clear; badges; Apply effects.
3. **Overlays and color adjustments.** Color and Gradient overlay, HSV, Levels,
   Brightness/Contrast, Invert, Palettize; Keep live on those Drafts.
4. **Shape and Line layers.** Keep live on figure Drafts; reopen by tool; Edit button; Rasterize;
   blocked-operation messages; skip rules for sets.
5. **Text and Emoji layers.** Settings plus stored pixels; redraw on open.
6. **Transform.** Rotate, scale, flip, skew in one resample; fold-in rule; Keep live on rotate and
   scale Drafts.
7. **Launch.** Repeat and Echo ADRs and the journal epoch; control tips; independent review of
   all eight languages by spawned agents; whatsnew notes; the server thread in `messages/`;
   both stores released together; the switch removed.

## Open points (to settle inside their slice)

- The Keep live symbol on the Commit pill, and the badge symbols.
- Message wording, in eight languages.
- Ranges: outline width, shadow offset, skew.
- Whether an Emoji layer's scale and a Transform's scale should be reconciled in the UI.
- What the Text tool's remembered words do when a Text layer is reopened.
- Measured cost of live Effects on 512×512 with many layers, on the Pixel, before slice 2.

## Working rules for this job (user decisions, 2026-12-04)

- I drive implementation and testing and commit to `main` as each piece passes its tests,
  tagged `feat(editor/live-N): …`. Never push.
- Small product choices are mine; each is listed under "Mine, unasked" below for review. I stop
  and ask only when a choice would change a decision already made or is hard to reverse.
- Targeted tests while working; the full gates (cargo test, clippy, flutter analyze, flutter
  test, flutter test test_engine) at the end of every slice.
- Agents review: one independent code review per slice, and the eight translations at the end.
- The phone is used only at the end: back up its drawings to the laptop first, then install the
  `-Live` build, which writes the new format for every drawing (as the launch version will).
- "Finished" is the `-Live` build on the Pixel. No version bump, no whatsnew notes, no server
  message, no store release: those wait for the user's word.
- On "pause": commit (marked wip if not green) and bring the Progress section up to date.

## Progress

| Slice | State |
|---|---|
| 1. Groundwork, Outline, Drop shadow | Engine, format, build switch done. |
| 2. Effects sheet | Engine done (copy, paste, clear). Flutter sheet not started. |
| 3. Overlays and color adjustments | Engine done. Flutter not started. |
| 4. Shape and Line layers | Engine done (`72c37984`). Flutter not started. |
| 5. Text and Emoji layers | Engine done (`c045caff`). Flutter not started. |
| 6. Transform | Engine done (`5b00cb19`), with Keep live on rotate, scale, HSV, Brightness/Contrast, Levels and gradient Drafts. Flutter not started. |
| 7. Launch preparation | Not started |

### Where I stopped (paused a second time 2026-12-04, at the user's request)

The tree is clean at `5b00cb19`. `cargo test --workspace` passes (573 engine tests) and the
fuzz target type-checks. Every engine message has its string in the eight languages and its
rule in `refusal_l10n.dart`. **Nothing of the feature is on screen yet**: the whole Flutter
side is the next piece of work.

1. **Engine review.** An independent review of `c8c74616..5b00cb19` (crates + fuzz) was
   started and stopped for the pause before it reported. Start it again; fix what it confirms.
2. **Flutter, in this order.** All of it behind the switch.
   - Make the switch testable: a mutable `liveLayersOn` (default `kLiveLayers`) read by the UI
     and by `engine_ffi.dart` `_applyLiveFormat`, so `test_engine` tests can turn it on.
   - `live/effect_model.dart` (pure Dart, tested): the layer's `fx` list and `live` entry from
     `frame_detail`, the spec of each Effect kind as editable fields, defaults for a new one.
   - A new part file `editor_page.live.dart`:
     the **Keep live** button on the Commit pill (`_commitPill`, `editor_page.canvas.dart`).
     Shape/Line -> `ShapeKeepLive()`; Text -> `MaskKeepLive(x,y,w,h,bits,#color,data)`;
     Emoji -> `SpriteKeepLive(x,y,scale,w,h,pixels,data)`; Rotate -> `RotateDraftKeepLive()`;
     Resize -> `ScaleDraftKeepLive()`; HSV / Brightness-Contrast / Levels -> `HsvKeepLive()`
     / `BcKeepLive()` / `LevelsKeepLive()` (send the Set verb first, as the commits do);
     Gradient -> `GradientKeepLive()`. No button when a selection exists or the tool is in
     Frame scope, for the Effect-making Drafts.
     `data` is the shell's settings as JSON bytes in lowercase hex: for text the words, font
     id, align, letter and line spacing, wrap width, color; for emoji the id and scale.
     On an active Text or Emoji layer the plain Commit must send the KeepLive verb too (a
     plain stamp is refused there); on an active Shape layer `ShapeCommit()` already edits in
     place.
   - **Reopening**: selecting the matching tool while a Live layer is active, or the layer
     sheet's Edit button, opens the Draft from the layer's settings (for a Shape layer: select
     the kind, push color, fill, width, AA, Mirror, Wrap, then `ShapeSet`, rotation, tip; this
     changes the primary color to the layer's, to be listed under "Mine, unasked").
   - **Redraw on open**: after every load, for each Text and Emoji layer, lay it out again
     from `data` and send `LiveRedrawMask(frame,layer,w,h,bits,#color)` /
     `LiveRedrawSprite(frame,layer,scale,w,h,pixels)` (they act only while the history is
     empty; drop them from the Journal).
   - **Layer sheet** (`editor_page.sheets.dart`): Effects button, Edit, Rasterize and Apply
     effects (two-tap, `TapAgainDeleteButton`), Copy / Paste effects.
   - **Effects sheet** over the live canvas: list with a switch, up, down, remove and an
     expanding settings editor per Effect; sliders send `PreviewEffect(layer,index,spec)`
     while dragged and one `SetEffect` on release; Add effect; cap 16; one Transform.
     Palettize picks one of the document's palettes by index.
   - Badges (kind symbol, "fx") on the layer strip and the Layers page; Layers page batch
     Paste effects and Clear effects.
   - `visible_index.dart`: PasteEffects, ClearEffects, ShapeKeepLive, RasterizeLayer,
     MaskKeepLive, SpriteKeepLive and the six Draft KeepLive verbs as events; CopyEffects and
     the two LiveRedraw verbs invisible (also `journal_recorder.dart`).
   - Strings in the eight ARBs through `tools/i18n/arb_add.py`, then `flutter gen-l10n`.
     Reusable existing keys: optWidth, optRound, optSquare, optOutside, optInside,
     layerOpacity, layerBlend, helpNameHue/Saturation/Value/Brightness/Contrast, optLowInput,
     optGamma, optHighInput, optAngle, optDither, toolOutline, toolInvert, toolLevels,
     toolHsv, toolBrightness, commonRemove, sheetUp, sheetDown.
   - Tests: unit tests for the model; `test_engine` tests for Keep live, reopen, the Effects
     sheet; add the new sheet to the editor sweeps.
3. **Slice 7:** Repeat and Echo ADRs and the journal epoch, control tips, the independent
   translation reviews (one agent per language), glossary, STATUS.md, the v11 addendum (tag 2
   and the new Effect specs are missing from it), the ADR 0065 sentence below.
4. **Full gates, then the phone:** back up its drawings first, `./build_android.ps1 -Live
   -Install` from PowerShell. The phone is at `192.168.20.63:38189` (it changes when wireless
   debugging is switched off and on).

**The two `editor_chrome_test` failures (pt and ru at phone-small) are not from this job:**
both are the layer sheet's "Choose…" button ("Escolher…", "Выбрать…": a word wider than its
box), which predates the first Live-layers commit. Left as found.

ADR 0065 says Shape and Line layers store settings only. As built they also store their
pixels, like every layer (simpler, and a v10 save can then keep the layer as drawn); the ADR
needs that sentence corrected.

**How it is built (slice 1).** `crates/engine/src/fx.rs` holds the Effects and their text form
(the *spec*, shared by the DSL, the file, the hash, and the state JSON). `Layer` gained
`effects` and a cached `look`; `Layer::shown()` is what the compositor reads and it validates
the cache against a hash of the pixels and the list, so a stale look is never shown. The verbs
are in `session/effects.rs`. The file format is in `docs/mkpx-format/mkpx-format-v11-addendum.md`.

**Known before this job, not mine:** `test/l10n/sweep_history_test.dart` fails on `main` for
fr and ja at phone-small ("Luminosité et contraste  2 / 4" is 2.6 px too wide in the History
sheet's run row). It failed before the first Live-layers commit.

## Mine, unasked

Choices I made without asking. Any of them can be overturned.

- **A hidden layer speaks too.** The decision was that a write on a *locked* layer shows a
  message. A hidden layer had the same silent no-op, so it now says "This layer is hidden. Show
  it to change it." A frame-scope erase with nothing erasable says so as well.
- **These messages ship in ordinary builds**, not behind the switch: they fix an old silence
  and do not depend on the feature.
- **Effects on a hidden layer can be edited.** Only the lock freezes them.
- **The layer strip thumbnail and the layer PNG export show the layer with its Effects.**
- **The Effect preview is display-only**, held outside the document, and dropped by the next
  verb: a save, undo, or export during a slider drag sees the committed list.
- **An outline or shadow is computed over the gutter too**, so a look does not change when its
  layer is moved partly off the canvas.
- **Drop shadow opacity is the alpha of its color**, not a separate setting.
- **Ranges:** outline width 1 to 64 (the Outline tool's), shadow offset -512 to 512 per axis.
- **Format:** v11 is v10 plus one critical chunk (`LYRX`) rather than a changed layer record;
  an Effect is stored as its text spec.
- **The engine's gate is process-wide** (`mkpx_set_live_format`), set once from the build
  switch, because the export and autosave isolates each build their own engine.
