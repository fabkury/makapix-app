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
