# Live layers and Effects — design

**Decided 2026-12-04** in a brainstorm and a design interview (the decisions are the user's;
anything marked *proposed* is mine and still open). **Not implemented.** Doctrine: ADR 0064 (the
model) and ADR 0065 (the file format). Vocabulary: `CONTEXT.md`. This document holds what the
ADRs do not: the slice plan, the settings of each kind and Effect, and the open points. When the
work is done it gets an "As built" section like `docs/frames-page/DESIGN.md`.

## Scope

| | In | Out |
|---|---|---|
| Live layer kinds | Shape, Line, Text, Emoji, Gradient (added 2026-12-07, ADR 0074), Curve (added 2026-12-17, ADR 0095) | Solid fill, adjustment layers, Clone, Placed image |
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
| Curve | points with their arms and corners, open or a loop, width, color, AA, Mirror and Wrap as above (ADR 0095) |
| Text | words, Font, pixel height, alignment, wrap width, color |
| Emoji | which emoji, whole-number scale |
| Gradient | the Gradient tool's kind, two endpoints, colors (2 to 32), smoothing, dither; fills the canvas (ADR 0074) |

**Effects.** Every Effect has an on/off switch. *Proposed* ranges follow existing tools.

| Effect | Settings | Made by |
|---|---|---|
| Outline | outside or inside, 4 or 8 neighbors, width, color | Effects sheet |
| Drop shadow | offset x and y, color, opacity; hard-edged | Effects sheet |
| Color overlay | color, opacity, blend mode | Effects sheet |
| Gradient overlay | the Gradient tool's settings and endpoints, opacity, blend mode | Effects sheet; its two ends, kind and colors are edited on the canvas as a Draft of the Gradient tool (ADR 0075). Keep live on a gradient Draft made one until 2026-12-07; it makes a Gradient layer now (ADR 0074) |
| Transform | offset (no sliders since 2026-12-07, ADR 0072: the Move tool moves a layer), scale, rotation, flip, skew, cleanEdge on or off; one per layer | Effects sheet, where Edit opens it on the canvas as the Transform box (ADR 0086): corners scale, a knob turns, a cross is the pivot. Or Keep live on a rotate or scale Draft |
| HSV | as the HSV Draft | Effects sheet, or Keep live |
| Levels | as the Levels Draft | Effects sheet, or Keep live |
| Brightness/Contrast | as its Draft | Effects sheet, or Keep live |
| Invert | none | Effects sheet |
| Palettize | which of the drawing's palettes to follow | Effects sheet |

## Rules, in one place

| Situation | Result |
|---|---|
| Paint tool on a Live layer | Refused, with a message naming the layer's kind and Rasterize |
| Figure, text or emoji Draft drawn fresh over a Live layer (ADR 0073) | Commit: a new Pixel layer above. Keep live: a new Live layer above. The new layer becomes active |
| Paint tool on a locked layer | Refused, with a message (new) |
| Paint tool (stroke, Fill, Blur layer) on a Pixel layer shown through a Transform that is on and changes something | Refused, with a message naming Apply effects (2026-12-08, user decision after a report by Monster: the stroke lands on the layer's own pixels and shows up turned somewhere else). The Drafts of ADR 0076 still write through the Transform |
| Frame-scope Eraser over such a layer | Skipped like a Live layer; one message counts both kinds and names Rasterize and Apply effects (2026-12-08, user decision). Its Repeat and Echo skip it too |
| Move on a Live layer | Works |
| Picking the matching tool on an active Live layer, or its Edit button | Reopens it as a Draft; only that Draft edits the layer (ADR 0073) |
| Change Effects or Live settings on a locked layer | Refused |
| Merge down, Merge visible, Flatten | Merge to pixels, look unchanged, no message |
| Frame-scope Eraser; Layers page flip, rotate, invert, clear | Skip Live layers, say how many |
| Flip tool on a Shape, Line, Gradient or Curve layer (ADR 0101, 2026-12-24) | Mirrors the layer's points and redraws it; two flips give back the same settings. Layer scope: about the layer's own center. Frame scope: across the canvas, with the frame. Text and Emoji: refused (Layer), left as they are and counted (Frame) |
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
| 1. Groundwork, Outline, Drop shadow | Done |
| 2. Effects sheet | Done |
| 3. Overlays and color adjustments | Done |
| 4. Shape and Line layers | Done |
| 5. Text and Emoji layers | Done |
| 6. Transform | Done |
| 7. Launch preparation | Repeat and Echo (ADR 0066), the eight-language sweeps, the engine review and the translation reviews are done. What is left is under "What a launch still needs". |

Everything is on `main` behind the switch. A build made with `-Live` has the whole feature; any
other build has none of it and reads and writes `.mkpx` v10 as before.

### What a launch still needs

- The user's verdict on a device (this build is for that).
- Control tips (ADR 0056) for Keep live and the Effects sheet, if wanted.
- Removing the switch (`live_flag.dart`, `-Live`, `MKPX_LIVE`, `mkpx_set_live_format`), which
  makes every build write v11: the one-way step ADR 0065 describes.
  With it the Gradient tool offers 32 colors in every build (`_gradMax`; 8 without the
  switch), and STATUS.md's "Gradient (2–8 colors…)" row needs the new range.
- The version bump, the what's-new texts in nine files, STATUS.md's shipped line, and a server
  message if the Club should accept v11 layer files.
- `SPEC.md` (git-ignored) still describes the editor without Live layers.

### Reviews

- **Engine, independent, 2026-12-05.** Six real defects, five confirmed by running; all fixed
  in `642b76ca`, each with a test: Palettize re-pointed by undo; a gigabyte of looks held
  before the budget was read; values stored that the file reader refuses; three paths that
  repainted a Live layer past the guard; a Keep live fold that could overflow and did not
  match its preview; the budget counter read before looks existed.
- **Translations, one independent reviewer per language, 2026-12-05.** Applied; the terms
  they settled are in `docs/i18n/GLOSSARY.md`.

**Not from this job, left as found:** `test_engine/editor_chrome_test.dart` fails for pt and
ru at phone-small (the layer sheet's "Choose…" button: a word wider than its box), and
`test/l10n/sweep_history_test.dart` for fr and ja at phone-small ("Luminosité et contraste
2 / 4" in the History sheet). Both predate the first Live-layers commit.

**How it is built.** `crates/engine/src/fx.rs` holds the Effects and their text form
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
- **Editing a Live layer borrows the tools and gives them back.** Reopening a Shape layer sets
  the primary color, Fill, Width, AA, Mirror and Wrap to the layer's; a Text layer sets the
  font, alignment, spacing, words and color; an Emoji layer the emoji and size. When the edit
  ends (commit, cancel, or a tool switch) every one of those goes back to what it was.
- **With a figure tool in hand over an active Shape layer, a new drag replaces that layer's
  figure.** The engine's rule is "a figure Draft over a Shape layer is that layer being
  edited", so there is no way to stamp a second figure onto a Shape layer. To make another,
  activate a different layer first. *Overturned 2026-12-07 by the user (ADR 0073): only a
  Draft opened from the layer edits it; a fresh one goes on a new layer above, a Pixel layer
  for Commit and a Live layer for Keep live, and the new layer becomes active (after every
  Keep live too).*
- **A Text or Emoji layer's commit over its own layer is always the edit**, also from the
  plain Commit button; the Keep live button is not shown there. *Changed 2026-12-07 with
  ADR 0073: true only for a Draft opened from that layer.*
- **A Live layer is named by its kind in the current language** ("Forma", "Texto") while it
  carries the engine's default name; a Text layer reads as its first words. Nothing is stored:
  the name on file stays "Shape" or "Text" until the artist types one.
- **Text and Emoji layers are stamped plain**: no selection, pattern, Mirror or Wrap shapes
  them, and a Move never wraps them. Otherwise the redraw on open could not reproduce them.
- **The Move tool's raw pointer drag does not move a Live layer** (the Move Draft, which is
  what the app uses, and the nudge do).
- **Frame-scope rotate and scale leave Live layers as they are** and say how many (a Frame-scope
  flip takes Shape, Line, Gradient and Curve layers along since 2026-12-24, ADR 0101). Flipping,
  rotating or scaling the whole *canvas* rasterizes them and says so; resizing or cropping the
  canvas only shifts them.
- **Effect-making Drafts do not open on a Live layer** (rotate, scale and the adjustments
  repaint pixels while previewing). Its Effects sheet does the same job there. *Changed
  2026-12-07 by the user (ADR 0072): on a Shape or Line layer the Rotate and Resize Drafts do
  open, and change the figure's own settings; a Transform there draws the figure afresh
  instead of resampling it. The adjustments, and Text and Emoji layers, are as described.*
- **Keep live on a rotate or scale Draft, on a layer that already has a Transform, composes
  the two**: what is kept is what the Draft showed. The settings stay the artist's numbers
  when the result has that shape (a scale multiplies the scales; a rotation adds to the angle
  of an unskewed, evenly scaled Transform); otherwise they are worked out again from the
  combined matrix, and a skew can appear that nobody typed. The offset is whole pixels, so
  the result can sit up to half a pixel from the preview.
- **Repeat of a kept Transform replaces** the Transform of the layer it lands on (ADR 0066).
- **Keep live arms Repeat only when it makes something new**, not for an in-place edit.
- **The Effects sheet**: one Effect open at a time; its position (up, down) and Remove sit
  with its settings, because beside the name they left a long name no room on a small phone.
  Add offers no Transform once the layer has one. Apply effects is there, not on the layer
  sheet. A new Transform pivots on the canvas center. A new Gradient overlay takes the
  Gradient tool's current colors and runs left to right across the canvas; since 2026-12-07
  (ADR 0075) it then opens on the canvas as a Draft of the Gradient tool to be placed, and the
  sheet has an Edit button for that instead of Start and End sliders. Since 2026-12-14 (ADR
  0086) a new Transform opens on the canvas too, as the Transform box, and its settings have
  an Edit button for that above the sliders, which stay.
- **Ranges in the sheet's sliders** are narrower than the engine's (a shadow offset slides
  -32 to 32 and types to 512; a scale slides to 8 and types to 16).
- **Palettize follows a palette by identity**, not by position: a palette has a uid for the
  life of the process. The file still stores the position.
- **Looks are built under the memory budget**: when a change would need more look tiles than
  the budget has room for, it is refused and rolled back like any over-budget change.
- **Keep live sits on the Text tool's own bar too**, since the keyboard can cover the pill.
- **No control tip for Keep live yet**: it has a tooltip, like Commit and Cancel beside it.
- **The first test build copied the phone's drawings aside by itself** before touching one
  (a release build's private folder cannot be read over adb). The user chose not to ship that
  step to beta testers (2026-12-05), so it was removed; the code is in git history at
  `1bb9659c` (`live/pre_live_backup.dart`). A tester who falls back to a build without the
  switch cannot open what the beta saved: accepted for now.
- **A build with the switch on offers no layers file when posting to the Club**: the file
  would be v11, which the server and every released client refuse. The picture posts as usual.
