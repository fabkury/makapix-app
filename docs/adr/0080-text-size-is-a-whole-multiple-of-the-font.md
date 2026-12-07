# The Text tool's Size is a whole multiple of the Font, enlarged by the engine

**Decided and implemented 2026-12-07** (user request, with a design interview; the three choices
below are the user's). Engine: `BitMask::scaled` and `MASK_MAX_SCALE` in
`crates/engine/src/session/mask.rs`, the `maskas` argument reader in `session/parse.rs`. Shell:
`TextLayoutOptions.forSize` (`app/lib/editor/text/text_layout.dart`), `_textSize` and the
stepper in `editor_page.text.dart`, `HeldText.size` (`live/effect_model.dart`).

**What.** The Text tool's options row has a third stepper after Letter and Line: **Size**, 1 to
8, default 1. The text is drawn at that whole multiple of the Font's Native size, nearest
neighbor: every Font pixel becomes a Size x Size block. It is remembered across launches
(`editor.textSize_v1`), reset with the other tool settings, and kept by a Text layer.

This reverses one line of ADR 0039's design ("no size control; the artist resizes the committed
pixels"). Resizing after the commit still works; Size saves the step and keeps the text editable
while it is a Draft or a Text layer.

**Decisions.**

- **The name is Size.** The Emoji tool's stepper does the same thing over the same range and is
  already called Size in all eight languages. Declined: Zoom (the editor uses that word for the
  canvas view) and Scale (a third word beside Size and the Resize tool).
- **Spacing grows with the text.** Letter, Line and kerning are counted in Font pixels, so
  Letter 1 at Size 3 adds 3 canvas pixels. A text keeps its proportions at every Size and every
  edge stays on the enlarged pixel grid. Declined: spacing in canvas pixels (finer, but gaps
  fall off that grid and the proportions change with the Size).
- **The engine enlarges the mask.** `MaskDraft`, `MaskStamp`, `MaskKeepLive` and
  `LiveRedrawMask` take an optional trailing scale. The parser enlarges the mask, so everything
  past it (Repeat, Echo, the selection, the pattern, symmetry, undo) still sees a plain mask.
  The user chose this over enlarging in the shell after hearing the costs of both: the Journal
  line for a text stays at its Native size instead of growing with Size squared, at the price of
  a permanent optional argument on four verbs. The engine still never learns "text".

**How it works.**

- The shell lays the words out at Native size, always. The Wrap width, which the artist sets in
  canvas pixels, is divided by the Size (rounded down, at least 1) to give the widest line that
  fits; the layout box, its handle and the Missing-glyph markers are multiplied back for the
  screen. The Draft's position stays in canvas pixels.
- The enlarged mask obeys the same side limit as any mask (`MASK_MAX_SIDE`), checked before
  anything is allocated. The shell cuts the Native-size mask at `1536 / Size` so its line is
  never refused.
- A line without the argument means scale 1. The shell leaves the argument out at Size 1, so a
  text at Size 1 writes the same line it always did.
- A Text layer keeps the Size as `z` in its settings, left out at 1. A layer kept before the
  Size existed reads as 1.

**Consequences.**

- No journal epoch bump: no existing line changes meaning. A Journal holding a scaled line does
  not replay on a build older than this one; that only matters after a downgrade.
- The fuzz target sends the argument (`mask_scale`). No fuzz campaign was run for this change.
- A tap still places the first line's capitals level with the finger: the offset is multiplied
  by the Size.
