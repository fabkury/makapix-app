# Emoji are shell-side sprites and a generic engine color stamp

**Decided 2026-12-03** (user decisions, from a comparison page and two short design interviews).
**Implemented 2026-12-03** (`crates/engine/src/session/sprite.rs`, `app/lib/editor/emoji/`,
`app/lib/editor/editor_page.emoji.dart`, `tools/emoji/`). This was a new item, not in
`docs/editor-gaps/INVENTORY.md`. Repeat and Echo membership is ADR 0060.

**What.** The editor has an **Emoji tool**: a picker of bundled pixel-art emoji, each placed on
the canvas in full color. It is split across the FFI seam the way the Text tool is (ADR 0039), so
the engine never learns what an emoji is:

- **The shell owns the sprites.** The emoji ship as a Flutter asset built from the SerenityOS
  emoji set. The picker, the groups, the names and the search all live in Dart.
- **The engine has a generic color stamp.** It takes a small RGBA sprite and a whole-number
  scale, enlarges it nearest-neighbor, and composites it onto the active layer.
- **The preview is not journaled; the commit is self-contained.** While the Draft is open the
  shell sends the sprite to the engine for a true preview, and those verbs are filtered out of
  the Journal as the mask Draft verbs are. The commit is one journaled verb that carries its own
  position, scale and pixels, so replay never needs the Draft that preceded it.

## Decided

1. **Pack: SerenityOS Emoji only** (BSD-2-Clause, `Base/res/emoji` in the SerenityOS repository).
   Pixymoji (CC0) was also on the table and was not chosen.
2. **Only Unicode emoji.** The 65 private-use files (the project's own extras, such as
   `U+10CD00.png`) are left out.
3. **A picker only.** Typed emoji in the Text tool stay a non-goal.
4. **Placement is a new color stamp Draft**, not Import and not Paste (see "Why").
5. **Whole-number scale.** The artist can enlarge the emoji while placing it: 1x, 2x, 3x and so
   on, nearest-neighbor. The sprites are at most 10x10 px, and many faces are 7 px wide.
6. **Its own tool tile, named "Emoji"**, visible in the tool grid by default.
7. **The picker has a tab per group, the recently used emoji, and search by name** in all eight
   app languages.
8. **No pattern gate.** An emoji is never dithered by the Pattern as it lands. A dithered emoji
   is a pass of the patterned Eraser afterwards. This differs from the Text Draft (ADR 0039),
   whose mask stamp does read the Pattern.
9. **The tool works like the Text tool.** A tap on the canvas opens a Draft of the current emoji
   at that point. With a Draft open a drag moves it and a tap does nothing. The current emoji is
   remembered across launches.
10. **All flags are offered**, as SerenityOS drew them. A flag can be dropped later by rebuilding
    the asset; no saved drawing or Journal depends on the asset.

## Why

Three ways to get a color sprite onto the canvas were considered.

- **Reuse Import.** Almost no engine work, but each emoji would open the full-screen Place page
  (ADR 0019), cut a Journal chapter with a full snapshot (ADR 0003), and vanish from Watch replay.
  That is heavy for a 10 px sprite an artist may place a dozen times.
- **Load the sprite into the clipboard and open a Paste Draft.** The Paste Draft exists already,
  but its content comes from the document. A clipboard filled from outside would make `Paste` a
  verb whose result the Journal cannot reproduce.
- **Shell sprites and a color stamp (chosen).** The Journal stays self-contained because the
  pixels are inline, as `MaskStamp` carries its mask. The emoji set can be updated, corrected or
  extended without changing what any old Journal replays.

A second 1-bit mask per color was rejected early: the sprites have up to a few dozen colors with
partial structure the mask stamp cannot express, and one stamp per color would be many Journal
lines and many undo steps for one emoji.

The license question is why the pack is SerenityOS and nothing with a NoDerivatives or ShareAlike
term. BSD-2-Clause asks that the copyright notice accompany redistributions. The app carries the
notice. Whether an artist's artwork must carry it too was put to the SerenityOS Discord on
2026-12-03; a project contributor answered that in practice it is fine and that a short credit in
the app is appreciated. That is one contributor's informal view, not a grant from every emoji
author, and it is the basis on which no per-post attribution is built. `tools/emoji/README.md`
keeps the record.

## As built

- **Verbs.** `SpriteDraft(x,y,scale,w,h,hex)`, `SpriteDraftMove(dx,dy)` and `SpriteDraftCancel`
  are the unjournaled preview; `SpriteStamp(x,y,scale,w,h,hex)` is the commit. `hex` is straight
  RGBA, 8 digits per pixel, row-major, at native size (a 10x10 emoji is 800 digits). A sprite
  side is 1 to 64 px and the scale 1 to 16, so the scaled result is at most 1024 px a side and a
  hostile line cannot ask for unbounded work. The names say "sprite", never "emoji".
- **Compositing.** Source-over onto the active layer, respecting the sprite's alpha. The primary
  color and the Pattern play no part.
- **Constraints.** The stamp obeys the selection, Symmetry and Wrap. Off-canvas pixels are kept
  in the gutter, as Paste keeps them (ADR 0030), unless Wrap folds them back in (ADR 0057).
- **Symmetry.** A mirror image is the sprite flipped. Where a sprite straddles an axis, each
  destination pixel is written once and the artist's own copy wins over its mirror image.
- **Hidden or locked layer.** The stamp is a silent no-op in the engine; the shell keeps the
  Draft open and says why, as for text.
- **Draft rules.** A sixth Draft family under ADR 0011: it dies at any context change. While it
  is open a drag moves it (the Slow chip applies), the Constrain pill applies, and the Commit
  pill cancels or commits.
- **Scale.** 1x to 8x in the shell, a stepper on the options row, remembered across launches.
  Changing it rescales the open Draft around its center.
- **Picker.** The nine Unicode groups in Unicode order, taken from `emoji-test.txt` (the
  Component group's swatches sit with the symbols). Skin-tone and other sequence variants are
  ordinary entries; there is no long-press variant menu. Picking an emoji replaces the open
  Draft in place, or opens a Draft at the center of the view. The recents hold 32 emoji.
  The sections are pages: a horizontal swipe moves to the neighboring one (the page follows
  the finger and stops at the two ends), a tap on a tab jumps straight to it, and swiping is
  off while a search is typed.
- **Names and search.** Names and keywords come from Unicode CLDR annotations for en, de, es,
  fr, ja, pt, ru and zh. Emoji names are data, not UI strings: they live in
  `app/assets/emoji/names_<language>.txt`, not in the ARB files. Search matches every typed
  word against the name and keywords, ignoring case and the common Latin accents.
- **Assets.** `tools/emoji/build_emoji.py` reads a SerenityOS checkout and the Unicode files and
  writes `emoji.bin` (the sprites, raw RGBA), `emoji.json` (groups and code points) and the name
  files. The source PNGs stay out of the repo. The committed set is **1,800 emoji**: beyond the
  private-use files, 184 files name sequences `emoji-test.txt` does not list (182 regional
  subdivision flags, 2 joke sequences) and are left out because they have no group and no name.
- **Credits.** The SerenityOS license and the Unicode license are on the app's licenses page.
  The picker carries a one-line credit.
- **Keyboard.** Shift+M selects the tool.

## Consequences

- A second family of unjournaled Draft verbs: the filter in `JournalRecorder.record()` names
  them, and the commit leaves no trace of the Draft behind.
- No Journal epoch bump: no existing Journal contains a `SpriteStamp`, so none replays
  differently (the reasoning of ADR 0040).
- "Emoji" is a shell-only tool id. It is never sent as `SelectTool(Emoji)`.
- The stamp is covered from Rust (`session/sprite.rs` tests, the actions fuzz target). The
  asset reader, search and the picker are covered by Dart tests that need neither the engine
  nor the network; `app/test_engine/editor_emoji_tool_test.dart` drives the real editor.
- New UI strings are in all eight ARB files. The release notes go into all nine whatsnew files
  at release time.
- Not in the first version: typed emoji, other packs, recoloring an emoji before commit,
  rotation or non-integer scale in the Draft, stamping onto a frame set, user-loaded sprites.
