# Questions and answers

Asked 2026-12-16, after reading `docs/live-layers/DESIGN.md`, ADR 0064, `crates/engine/src/fx.rs`
and `docs/editor-gaps/INVENTORY.md`. The beta has ten Effects: Outline, Drop shadow, Color overlay,
Gradient overlay, Transform, HSV, Levels, Brightness/Contrast, Invert, Palettize.

## Round 1

**1. Limits.** Today an Effect is a pure function of its own layer's pixels. Which limits may the
brainstorm cross? Options: see time (recommended), see the layers below, see other frames, none.

**A.** See time, see the layers below, and see other frames.

**2. Priority.** What should ideas be judged by first? Options: saves tedious handwork
(recommended), novelty, instant fun, balanced mix.

**A.** Novelty.

**3. Colors.** How strict is "pixel-art-ready" about colors? Options: few colors always
(recommended), prefer few but allow blends, no color rule.

**A.** No color rule: pixel-sharp shapes are enough; Palettize can be added after.

**4. Deliverable.** Options: doc with before/after pictures (recommended), written doc only, short
list in chat.

**A.** Doc with before/after pictures, drawn by a throwaway script in this folder.

## Round 2

**5. Still art.** What does a moving Effect do on a drawing with one frame? Options: offer to make
frames (recommended), show one still moment, leave it open.

**A.** Show one still moment.

**6. Controls.** Options: simple plus a canvas handle (recommended), sheet only, deep is fine.

**A.** Simple (three or four settings), plus a handle on the canvas where position matters.

**7. Pictures.** Options: same few sprites throughout (recommended), best subject per Effect.

**A.** Best subject per Effect.

**8. Breadth.** Options: about 25 ideas with 10 pictured (recommended), about 12 all pictured, 40
or more.

**A.** About 25 ideas, 10 pictured.

## Files

- `IDEAS.md`: the brainstorm (25 ideas, 10 pictured, a suggested order, open questions).
- `mockups.py`, `kit.py`: the throwaway script behind the pictures (`python mockups.py`; needs
  numpy and Pillow). `pictures/`: its output.

## Afterward

**User:** asked for an HTML artifact, easier to read and see.

- `page/`: the web page (`build_page.py` + `page_template.html` write it), with a Pick button per
  idea. Private artifact: https://claude.ai/artifact/U3v5G7dMowj5t3AaUyR45Z

**User:** asked for the artifact again with every idea illustrated.

- `mockups2.py`: the pictures for ideas 11 to 25. The page and `IDEAS.md` now show all 25.
