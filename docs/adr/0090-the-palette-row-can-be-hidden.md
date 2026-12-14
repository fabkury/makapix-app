# The palette row can be hidden; the palette then lives in the Swatches sheet

**Decided and implemented 2026-12-14** (asked for by Monster). The user set the behavior: the
menu item under ☰ → View, off by default, the primary swatch pinned at the left of row-1 as a
square as tall as the row, a sheet with up to three rows of swatches that closes when a color
is tapped, and the acceptance of two taps per color change as the price of this opt-in mode.
The other choices below are the implementer's and have not been reviewed.
Shell only: `_paletteRowHidden` in `app/lib/editor/editor_page.dart`; `_optionsPrimarySwatch`
and `_openSwatchesSheet` in `editor_page.controls.dart`; `swatchSheetLanes` and the `lanes`
argument of `paletteMoveTargets` in `palette_io.dart`.

**Why.** Row-2 takes 72 px of a phone's height (72 px of its width in landscape) whether or
not the artist is changing colors. An artist who works with few colors, or mostly through
the Eyedropper, would rather give that room to the canvas.

**What changed.**

- ☰ → View → **"Palette row: shown" / "Palette row: hidden"**, shown by default. Remembered
  across restarts (`editor_palette_row_hidden_v1`). It is a layout choice like the 3-row
  toolbar, so "Reset tool settings" leaves it alone (ADR 0068).
- **Hidden:** row-2 is not built, in portrait or in landscape. Row-1 gets the **primary
  swatch** at its left edge: a 48 px square, as tall as the row, outside the scrolling strip,
  so it stays put while the tool's options scroll. It is there whatever row-1 shows (a tool's
  options, the Transform box's row).
- A tap on that swatch opens the **Swatches sheet**. Long-press / right-click keeps "Add
  current color", as on row-2's primary swatch.
- **The Swatches sheet** shows the palette's swatches, 1.3 times row-2's size, in lanes filled
  column by column like row-2. It uses as few lanes as hold every swatch without scrolling,
  three at most; past that the three lanes scroll sideways. It opens scrolled to the swatch
  that holds the primary color, which carries the same dot as on row-2.
- **A tap on a swatch takes the color and closes the sheet.**
- The sheet's header holds the three other things row-2 offered: **Edit color** (the color
  picker for the primary, which on row-2 is the tap on the primary swatch), **Add current
  color** (off while the palette already holds the primary) and the **Palettes** button.
  Edit color and Palettes close the sheet on their way; Add keeps it open and scrolls to the
  new swatch.
- A swatch's **long-press menu** (move, edit, replace in artwork, overwrite, duplicate,
  remove) opens over the sheet. The sheet stays open under it and follows the change. The
  menu's four move arrows follow the sheet's lanes, not row-2's two.
- Opening the sheet pauses playback, like every sheet.

**Considered and not done.**

- A fourth row for the tool grid, offered with this feature. The user decided against it the
  same day: the toolbar stays at two or three rows.
- Keeping the tap on the pinned swatch as "open the color picker", with the palette behind a
  second control. The user's design gives the one tap to the palette, the common case.
- Keeping the sheet open after a color is taken. The user asked for it to close: one sheet,
  one choice.
- A control tip (ADR 0056) for the pinned swatch. It opens a sheet; it is not a setting of
  the tool in hand.
- No keyboard shortcut for the menu item or the sheet.

**Known limits.** Nothing was checked on a device before this record was written. The seven
translations of the three new strings were each read by an independent reviewer the same day;
none asked for a change.
