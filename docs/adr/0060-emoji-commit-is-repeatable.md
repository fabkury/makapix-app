# Committing an emoji joins the Repeat set

**Decided 2026-12-03** (user decision: "it should be Repeat/Echo-enabled"). **Implemented
2026-12-03** (`RepeatOp::Sprite` in `crates/engine/src/session.rs`). Extends ADR 0017, whose
repeatable set is closed and grows one decision at a time (ADR 0024 added the Bucket fill and
ADR 0040 the text commit the same way). The Emoji tool itself is ADR 0059.

**What.** Committing an Emoji Draft arms Repeat and adds a swatch to the Echo strip (ADR 0049:
one list feeds both). Pressing Repeat stamps the same emoji again on the live target: place an
emoji on one frame, step to the next, press Repeat.

**The rules**, which follow the text commit (ADR 0040):

- **Snapshotted:** the sprite, its scale, and its position in canvas coordinates.
- **Live at Repeat time:** the target layer and frame, the selection, Symmetry and Wrap.
- **Guards:** a hidden or locked layer makes Repeat a no-op, as it makes the commit one.
- **One undo step** per Repeat, and the Journal records the `Repeat()` line as for every other
  member of the set.

**The Echo swatch shows the emoji itself.** The other swatches wear their tool's icon, which
would make every emoji on the strip look the same. The engine's Echo report therefore carries
the sprite for this one operation (`"s":[w,h,hex]`), and the shell paints it. The caption under
it is the scale when it is above 1x.

**Why.** Stamping one emoji onto a frame set is out of the tool's first version. Repeat and Echo
give the common case for almost nothing, because the commit already is a self-contained sprite
and a position.

**Consequences.**

- `RepeatOp::Sprite` compares equal to an identical stamp, so the Echo strip does not push the
  same emoji at the same place and scale twice in a row.
- The record rides replay checkpoints with the rest of the Repeat state. A sprite is at most
  16 KiB of pixels, so it is not billed to the checkpoint byte budget.
- No Journal epoch bump (the reasoning of ADR 0040).
