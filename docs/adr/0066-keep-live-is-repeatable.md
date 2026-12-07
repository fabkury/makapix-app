# Keep live joins the Repeat set

**Decided 2026-12-04** (user decision, in the Live layers interview: Keep live joins Repeat and
Echo for both of its outcomes). **Implemented 2026-12-05** (`RepeatOp::KeepLive` and
`RepeatOp::Effect` in `crates/engine/src/session.rs`). Extends ADR 0017, whose repeatable set is
closed and grows one decision at a time (ADR 0024, 0040, 0042, 0044, 0049, 0060). Keep live
itself is ADR 0064.

**What.** Keep live is the Commit pill's third choice. It has two outcomes, and each arms Repeat
and adds a swatch to the Echo strip (ADR 0049: one list feeds both).

- **A Draft kept as a Live layer** (shape, line, text, emoji). Repeat makes another Live layer
  from the same settings, just above the active layer of the frame in view. Draw a caption on
  one frame, keep it live, step to the next frame, press Repeat: each frame gets its own
  editable copy.
- **A Draft kept as an Effect** (rotate, scale, HSV, Brightness and contrast, Levels,
  gradient). Repeat gives the active layer the same Effect. (Since ADR 0074, 2026-12-07, a
  gradient Draft kept live is a Gradient layer and falls under the rule above.)

**The rules.**

- **Snapshotted:** for a Live layer, everything it was made from (a Shape layer's settings; a
  Text or Emoji layer's drawn block, position and settings). For an Effect, the Effect as it
  stood on the layer after the Keep live.
- **Live at Repeat time:** the frame and the active layer. Nothing else matters: a Live layer
  and an Effect ignore the selection, and a Shape layer carries its own Mirror and Wrap.
- **A Transform replaces.** A layer has one Transform (ADR 0064), so repeating a kept rotation
  or scale on a layer that already has a Transform sets that Transform to the recorded one.
  It does not fold a second time. Repeat is "make this layer like that one", and pressing it
  twice must not turn the layer twice as far.
- **Editing in place arms nothing.** A Draft committed over a Live layer of its own kind is an
  edit of that layer, not a new operation.
- **Guards:** the layer cap refuses a new Live layer with its usual message; a locked layer
  refuses an Effect.
- **One undo step** per Repeat, named for what it did (ADR 0063).

**Echo.** In Layer scope an Echo runs once per frame of its span, on that frame's layer at
the active layer's index. In Frame scope a kept Live layer is still made **once** per frame
(a Live layer per existing layer would bury the stack), while a kept Effect goes on every
visible, unlocked layer, Live layers included: an Effect can sit on any layer.

**Why.** The case that makes Live layers worth having in an animation editor is the same thing
on many frames, each copy still editable. A Live layer cannot span frames (ADR 0064, out of
scope), so Repeat and Echo are how it gets there.

**Consequences.**

- The Echo swatch of a kept Live layer wears its tool's icon (an Emoji layer shows the emoji
  itself, as the stamp's swatch does); a kept Effect wears the icon of the tool it came from.
  Both carry a small mark, so they are not taken for the paint operation of the same tool.
- The records ride replay checkpoints with the rest of the Repeat state. A Text layer's
  settings (up to 64 KiB) are billed to the checkpoint byte budget.
- **No Journal epoch bump.** Every arming verb is new (`ShapeKeepLive`, `MaskKeepLive`,
  `SpriteKeepLive`, and the six Draft Keep live verbs), so no existing journal's `Repeat()`
  changes meaning (the reasoning of ADR 0040).
