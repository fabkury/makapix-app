# Select Layer is a button of Select by color, not a tool

**Decided and implemented 2026-12-08** (user request, with a design interview; the four choices
below are the user's). Shell only: `_selectLayerPixels` in
`app/lib/editor/editor_page.engine.dart`, the button in `editor_page.controls.dart`, the
`tool.selectLayer` Command in `keyboard/commands.dart`. The engine is untouched.

**What.** The row-3 **Select Layer** tool is gone: it took a tile, a row of its own and a
canvas mode for one operation. **Select by color** now carries it as one compact, symbol-only
button on row-1, right after the Precision chip, wearing the old tile's glyph
(`MpxIcons.selLyr`). One tap turns the active layer's pixels into a selection. The name the
artist reads is unchanged: "Select layer pixels" (History list, shortcut list).

The button has a control tip (ADR 0056, `HelpTopic.selectLayer`, `helpSelectLayer`): every tap
shows it in the Help band, and the long-press tooltip carries the same words. This is the one
one-shot action with a control tip (user decision, the same day): its Threshold reading is not
something the symbol can say.

**Decisions.**

- **The row's mode toggle decides how it combines.** Replace, Add, Subtract and Intersect are
  already on Select by color's row for taps; the button obeys the same toggle, so nothing the
  old tool's four buttons did is lost. Declined: always Replace.
- **Threshold is read as the alpha cutoff, directly.** The button selects pixels with alpha
  above the row's Threshold slider, as the old tool's own slider did. At the default 0 that is
  every pixel that is not fully transparent. Raising it selects fewer pixels, the opposite
  direction from a color tap, which the user accepted. The slider reaches 255 (a color
  tolerance) where the cutoff stops at 254, so 255 reads as 254: fully opaque pixels only.
  Declined: an inverted reading (0 = fully opaque only), which would skip soft edges by default.
- **No preview.** The old tool shaded the would-be selection in cyan while it was active. The
  button acts at once; the marching ants show the result and Undo reverts it. Declined: keeping
  the shading while Select by color is active (it would cover the colors being tapped).
- **Shift+W lands on Select by color and presses the button**, from any tool. The Command id
  `tool.selectLayer` is kept (ADR 0009), so a remapped key still works. Declined: a key that
  only works while the row shows the button, and removing the shortcut.

**Consequences.**

- Saved tool orders, hidden sets, pinned slots and remembered tools that name `SelectLayer`
  heal against the catalog, as they did when Lasso stopped being a tool. An artist whose pinned
  slot or last tool was Select Layer falls back to the default.
- Select by color is hidden from row-3 on untouched installs (`kDefaultHiddenTools`), so there
  the operation is reached by Shift+W or by showing the tile. This was already true of the old
  tool.
- The engine keeps the `SelectLayer` ToolKind, its preview overlay, `SetAlphaCutoff` and
  `SelectByAlpha` for Journal replay; the shell never selects that tool. The button sends
  `SetAlphaCutoff(n)` then `SelectByAlpha(mode)`, the same lines the old tool wrote, so there is
  no new verb and no Journal epoch bump. The shell no longer pushes `SetAlphaCutoff` with the
  per-tool settings.
- Strings removed in all eight languages: `toolSelectLayerShort`, `tipSelectLayer`,
  `helpAlphaCutoff` (and the `alphaCutoff` help topic). `helpSelectLayer` is new; the English
  wording is the user's pick, and its seven translations were reviewed by one independent
  reviewer per language (French and Portuguese reworded, the rest kept).
