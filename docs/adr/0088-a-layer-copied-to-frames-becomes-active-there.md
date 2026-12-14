# A layer copied to other frames becomes the active layer there

**Decided and implemented 2026-12-14** (asked for by Monster; the three choices below are the
user's). Engine: `copy_layer_to_frames` in `crates/engine/src/session/frames.rs` and
`copy_layers_to_frames` in `crates/engine/src/session/layers.rs`.

**Why.** A layer is copied to other frames to be worked on there: placed, tweaked, redrawn.
Until now every frame that received a copy kept its own active layer, so on each of those
frames the artist first had to find the copy in the layer strip and tap it. Every other way of
making a layer (Add, Duplicate, a kept Live layer) already makes the new layer the active one.

**What changed.**

- `CopyLayerToFrames(S[, top|bottom])`: in every frame of S the copy is the active layer, on
  top of the stack or at its bottom.
- `CopyLayersToFrames(L, S[, top|bottom])`: in every frame of S the **topmost copy** is the
  active layer. Chosen over the copy of the source frame's active layer, and over leaving a
  copy of several layers as it was.
- **The frame the artist is on is no exception** when it is among the targets (the Frames page
  and the Layers page can include it): the active layer moves to the copy there too, as
  Duplicate layer does. The Move group is cleared then, as after Duplicate layer.
- The copy stays one undo step. Undo puts every frame's active layer back.
- `DuplicateLayerToFrames`, which no screen sends any more, is unchanged: it only exists so
  that old journals replay.
- Shell: the layer strip scrolls to show the active layer after either verb, as after Add and
  Duplicate.

**Journal epoch 12.** The verbs are the same and their result differs: a journal recorded
before this change, replayed by this build, lands strokes drawn on a target frame after the
copy on the copy, where they were recorded on that frame's earlier active layer. Nothing
branches on the epoch; it marks the boundary.

**Considered and not done.** A visual mark on the copied tiles that leaves the active layers
alone: no engine change, but the copy is still one tap away from being drawn on.

**Not done here.** Switching to a frame does not scroll its layer strip to the active layer
(only loads and layer-making verbs do), so on a frame with a long stack the copy can be active
and off screen.
