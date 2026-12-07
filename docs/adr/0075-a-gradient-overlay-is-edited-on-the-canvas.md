# A Gradient overlay is edited on the canvas, as a Draft of the Gradient tool

**Decided and implemented 2026-12-07** (user request and one question round the same day; every
rule below is the user's unless marked *mine*). Engine: `Session::fx_edit` with the verb
`EffectEdit(layer, index)`, `fx_edit_target`, `fx_edit_preview_frame`, `fx_commit_in_place`
(`crates/engine/src/session/effects.rs`), `effect_edit_begin` (`session.rs`). Shell:
`_editFxGradient`, `_returnToEffects`, `_openGradient(fx:)`, `_fxEdit`
(`app/lib/editor/editor_page.live.dart`), `LiveGradient.ofOverlay`
(`live/effect_model.dart`). Amends ADR 0064. No `.mkpx` change, no journal epoch. Effects are
still behind the build switch.

**Why.** A Gradient overlay's two ends were set in the Effects sheet by four sliders: Start X,
Start Y, End X, End Y. Placing a gradient by four numbers is slow and blind (the sheet covers
the lower canvas while the sliders move), and the same day's ADR 0074 had removed the Draft
path that used to make an overlay, so the sliders were the only way left to say where one
runs. The editor already has the right tool for it: a gradient Draft, with two handles on the
canvas.

**What.**

- **The four sliders are gone.** In a Gradient overlay's settings the sheet shows an **Edit**
  button, then Opacity and Blend mode.
- **Edit opens the overlay as a Draft of the Gradient tool.** The sheet closes, the layer
  becomes the active one, and the overlay's two ends show as the Draft's handles: drag either,
  or drag between them to move both, with Constrain as on any gradient Draft. The tool's row
  edits the overlay's kind, colors, color count, smoothing and dither. The canvas shows the
  overlay as it will be, on the layer's content only, under its own opacity and blend mode.
  Declined: a reposition mode with handles only (a second Draft that looks like the Gradient
  tool's without being it), and a small picture of the canvas inside the sheet.
- **Commit writes the Draft back to the Effect** as one undo step, named as an Effects change
  in the History list. Cancel leaves the overlay as it was. Nothing is painted and no layer is
  made, on a Pixel layer and on a Live layer alike. Keep live is not offered on this Draft.
- **Commit or cancel on the pill goes back to the Effects sheet**, open on that overlay, with
  the tool that was in hand before and the Gradient tool's own settings restored (as after
  the edit of a Gradient layer, ADR 0074). Declined: staying on the canvas.
- **A new Gradient overlay opens on the canvas as soon as it is added**, to be placed. It is
  added first, left to right across the canvas in the Gradient tool's colors, so canceling
  that Draft leaves it in place (accepted). The other Effects are added as before.
- **"Take the Gradient tool's colors" is removed.** The edit shows and changes the overlay's
  colors directly.
- **Opacity and blend mode stay in the sheet.** The Gradient tool has neither.

**Engineering notes (mine).**

- **The engine owns the edit, as it does for a Live layer.** `EffectEdit(layer, index)` is
  `LiveEdit()` for an Effect: it says the open gradient Draft was opened from that overlay.
  It takes hold only when `layer` is the active layer and the Effect there is a Gradient
  overlay. It ends like `LiveEdit()`: on any commit, a cancel, a Draft drawn fresh, or
  `LiveEditEnd()`. While it holds, `ShapeCommit()` (and `ShapeKeepLive()`) write the overlay
  and paint nothing; the check comes before the Live layer checks, so on a Gradient layer that
  carries an overlay the overlay is what changes.
- **Why a verb and not `PreviewEffect` / `SetEffect` from the shell.** The shell could have
  built the spec itself on every drag. Then the Draft the engine holds would have been an
  ordinary gradient Draft, and anything that commits a Draft without the shell's say (a
  keyboard path, a replayed journal) would have painted the layer.
- **The verb changes no pixel**, so it is listed with `LiveEdit` in the replay's invisible
  verbs. It is a new verb, so no recorded journal holds it and no epoch is needed.
- **Positions.** The overlay keeps the Effect's thousandths; the tool spaces colors evenly. An
  overlay that arrived with uneven stops, or with more colors than the tool's roster, takes
  the tool's spacing and first colors if it is edited (as a Gradient layer does).
- **Ends past the Draft's reach.** A Draft's handles stay within one canvas-span of the canvas;
  an overlay end stored further out (by a layer Move) is brought to that limit when the
  overlay is opened and committed.
- **Leaving by another tool.** Picking another tool during the edit cancels the Draft, as
  always, and does not reopen the sheet: the artist is already somewhere else.
- **Five strings are gone** from the eight ARB files (the four slider labels and the button);
  Edit reuses the Live layer sheet's string.

**Consequences.**

- Where a Gradient overlay runs is set by hand on the canvas, with the result in view.
- An overlay's colors, kind and dither are editable for the first time after it is made.
- The exact pixel positions of the two ends can no longer be typed. The Draft's handles snap
  to whole pixels and Constrain gives the straight and diagonal directions.
- Tests: one engine test (`session/effects.rs`), `live_effect_model_test.dart`, and one
  real-editor test in `app/test_engine/editor_live_layers_test.dart`.
