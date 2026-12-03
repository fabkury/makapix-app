# The Select tool can Expand and Contract the selection

**Decided and implemented 2026-12-03** (user request, with a two-round design interview). Engine:
`Mask::grown` and `GrowShape` (`crates/engine/src/selection.rs`), the verbs `ExpandSelection` and
`ContractSelection` (`Session::expand_selection` / `contract_selection`). Shell: two row-1 buttons
on the Select tool (`editor_page.controls.dart`) and their dialog
(`app/lib/editor/dialogs/selection_grow_dialog.dart`). Takes the first two items of the
editor-gaps pick B19.

**What.** The Select tool's row-1 gains two text buttons after **All**: **Expand** grows the
selection outward, **Contract** shrinks it inward. Either opens a small dialog: a **Thickness**
field (1 to 64), a **Round · Square · Diamond** switch, **Cancel**, and a confirm button named
after the operation. The result is one undo step.

`ExpandSelection(n[, shape])` and `ContractSelection(n[, shape])`; the shape defaults to Round.

| Shape | A cell at offset (dx, dy) is within `n` when | Corners |
|-------|----------------------------------------------|---------|
| Round | `dx² + dy² ≤ n²` | rounded; one pixel grown by `n` is the round brush stamp of size `2n + 1` |
| Square | `max(\|dx\|, \|dy\|) ≤ n` | stay sharp |
| Diamond | `\|dx\| + \|dy\| ≤ n` | cut at 45° |

**Decisions.**

- **Select only.** The buttons sit on the Select tool (Rect · Oval · Lasso), not on Select by
  color or Select layer. Declined: all three select tools; Select plus Select by color.
- **The shape is chosen in the dialog**, among three. Declined: a fixed Round; Round and Square
  only.
- **The canvas edge is not a border.** Contract drops the selected cells within `n` of an
  *unselected cell of the selectable window*. A selection touching the canvas edge stays glued
  to it, and Select All then Contract changes nothing. Declined: shrinking from the edge too
  (which would turn Select All plus Contract into an inset frame).
- **Expand stops at the selectable window**: the canvas, or the storage under the overscan view.
- **The dialog opens on the values used last**, thickness and shape, shared by both buttons,
  session-only, with the number pre-selected so typing replaces it. Opens at 1 and Round.
  Declined: always 1; a ceiling of 512.
- **Grayed out without a selection.** Declined: always enabled with a silent no-op.
- **Text buttons**, not icons.

**Mine, not asked.**

- The engine clamps the thickness at 64 (`MAX_SELECTION_GROW`), the Outline tool's ceiling. The
  grow is O(w·h·n), so the clamp bounds it on any input, a fuzzed journal included.
- Contracting to nothing clears the selection (the `Document::selection` invariant: empty is
  `None`), so the canvas is free to draw on again.
- Both verbs are replay-invisible like the other selection-mask verbs (`visible_index.dart`), arm
  neither Repeat nor Echo, and need no journal epoch bump (new verbs, ADR 0040's rule).
- No control tip: a one-shot action tap leaves the Help band as is (ADR 0056).
- No keyboard command.
- Wrap (ADR 0057) does not apply: the select tools were not picked for it.
- The strings in the seven non-English languages are mine and not reviewed. The Russian dialog
  uses its own "Ромб" (`selGrowDiamond`) because the Gradient's `optDiamond` is an adjective
  there.

**Not done.** B19's other items: Border, stroke the selection outline, selection to a new layer.
