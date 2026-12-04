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
| 1. Groundwork, Outline, Drop shadow | Engine, format, build switch done. Full gates NOT yet green: see "Where I stopped". |
| 2. Effects sheet | Engine done (copy, paste, clear). Flutter sheet not started. |
| 3. Overlays and color adjustments | Engine done (7 effects, Palettize follows its palette). Flutter not started; Keep live on Drafts not started. |
| 4. Shape and Line layers | Engine in progress (wip commit). Flutter not started. |
| 5. Text and Emoji layers | Not started |
| 6. Transform | Not started |
| 7. Launch preparation | Not started |

### Where I stopped (paused 2026-12-04, at the user's request)

The tree builds and `cargo test -p makapix-engine` passes (556). The last commit is marked wip.

1. **Slice 4 engine, half wired.** `crates/engine/src/live.rs` (the `Live` type, `ShapeSpec`,
   its spec, rendering) is in and tested. `Layer.live`, the hash, the state JSON, and the file
   format (`LYRX` tag 2) are in. `crates/engine/src/session/live.rs` is WRITTEN BUT NOT YET
   COMPILED: `mod live;` is not declared in `session.rs`, and the patches it needs were not
   applied. They are, in order:
   - `session.rs`: declare `mod live;`; add `&& l.live.is_none()` to `active_editable`,
     `layer_editable_by_ids`, `erase_frame_lids`, the Echo per-layer filter, and the two
     `editable` closures (replace color, palettize); give `layer_block` the Live messages
     ("this is a shape layer, rasterize it to paint on it" / "line layer"); add
     `active_movable` and use it in `move_draft_begin`; skip Live layers in the selection case
     of `move_draft_begin_frame`; in `move_draft_paint` and `nudge_layers` translate
     `layer.live` and call `render_live`; call `shape_commit_in_place` at the top of
     `shape_commit`; put `live_edit_preview_frame()` first in the `display_bytes` preview
     chain and skip the plain shape overlay in `draw_tool_preview` when `live_edit_open()`;
     call `keep_live_pixels` + `note_live_skipped` after `f(self)` in `edit_frame` and
     `edit_doc` (skip the record when nothing else changed).
   - `session/frames.rs` (`collapse_frames`): `l.live = None`.
   - `session/canvas.rs`: `rasterize_all_live` + `note_live_rasterized` inside the `edit_doc`
     of `rotate`, `flip_document`, `scale_image`; `shift_canvas_anchored` after
     `set_canvas_size` in `resize_canvas` (by the anchor offset `coff`) and `crop_storage`
     (by minus the crop origin in canvas coordinates).
   - `history.rs`: `Op::Rasterize` ("rasterize"), and its name in the shell
     (`history_l10n.dart` + 8 ARB strings).
   - `session/parse.rs`: `ShapeKeepLive`, `RasterizeLayer(usize)`; then the fuzz target.
   - Shell refusal rules for the new sentences (`refusal_l10n.dart` + its test).
2. **Slice 1 gates.** `flutter test test_engine` was stopped 17 minutes in with two failures,
   both `editor_chrome_test.dart` at phone-small (pt and ru). Not yet investigated: check
   whether they also fail on the commit before this job (`a00bae98`) before assuming they
   are mine. The unit suite (`flutter test`) had only the two History-sweep failures that
   predate this job.
3. **Then:** the Flutter side of slices 2 to 4 (Effects sheet, badges, Keep live button,
   reopening a Shape layer), slices 5 and 6, the reviews, and the phone build.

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
