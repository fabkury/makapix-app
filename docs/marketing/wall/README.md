# The Wall: store campaign proposal for the Makapix Editor

Campaign line: **Nothing left out.** A proposed replacement for the store slides in
`docs/marketing/out/`, which stay untouched and live until this set is approved. English only,
one portrait size (1080×1920, Play's 9:16) plus the Play feature graphic (1024×500).

Status (2026-12-03): proposal, in two palettes; the choice between them is open. Not uploaded to
either store. The set shows the Emoji tool and
selection Expand/Contract, so it can go live only with the release that carries them.

## The set

Play takes 01..08, the App Store all ten.

| # | file | field | line |
|---|---|---|---|
| 01 | `01_hero` | yellow | Nothing left out. |
| 02 | `02_unlocked` | red | Zero locked tools. |
| 03 | `03_brushes` | violet | 255 px. Every kind of stroke. |
| 04 | `04_patterns` | mint | 45 patterns to paint through. |
| 05 | `05_animation` | blue | 1,024 frames. 128 layers on each. |
| 06 | `06_type` | pink | 97 pixel fonts. 1,800 pixel emoji. |
| 07 | `07_precision` | paper grid | 1 px. Exactly where you mean it. |
| 08 | `08_club` | ink | Then show it. (the one Club slide) |
| 09 | `09_color` | orange | 5 gradient shapes. 8 color stops. 10 blend modes. |
| 10 | `10_replay` | teal | It draws itself. |

## Two palettes

The same ten slides exist twice. `WALL_THEME` picks the palette for every script in `src/`.

| palette | `WALL_THEME` | what it is | files |
|---|---|---|---|
| A, the clean break | unset, or `wall` | ten saturated fields, nothing shared with the current look | `art/`, `out/` |
| B, Makapix colors | `makapix` | the app's near-black, ice white and blue (#4080C0), with lighter and deeper steps of that blue | `makapix/art/`, `makapix/out/` |

The color names in `src/kit.py` are roles, and the layouts are written once against palette A.
Another palette keeps each role in the same lightness class (dark text on the light roles, light
text on the dark ones), so no layout changes. The engine demos are rendered per palette;
gradients, blend modes, emoji and community art keep their own colors.

## Rules of the identity

- One flat color per slide, one giant number or short line, one wall of real things on a straight
  grid that bleeds off an edge. Tiles are paper with a thick ink border and a hard offset shadow.
- Numerals, pixel headlines and labels are drawn from the Editor's own bundled fonts
  (`src/mkf.py` reads `app/assets/fonts/*.mkf`): VEXED Extra Thick for numerals, Tomorrow
  Night for labels, BoutiqueBitmap 9x9 Bold for captions (it replaced Arcade Cabinet on
  2026-12-03, which was hard to read at caption size). Sentences and headlines are Inter Tight (`src/fonts/`, SIL OFL).
- Everything on a wall is real: engine renders, the app's font and emoji assets, screenshots of
  the real `EditorPage`, credited community art. The one drawn element is the replay scrubber on
  slide 10.
- Copy: no price words (Apple 2.3.7), no other platform named (Apple 2.3.10), no superlatives
  and no comparison with another app (Play), no em dashes.
- Community art follows `docs/marketing/README.md` (original work only, `@handle` on the slide).
  `miski_wealth` and `beach_centurion` are not used.
- Licenses on the slides: VEXED fonts CC BY 4.0 (attribution required), Fusion Pixel, BoutiqueBitmap
  and others SIL OFL, SerenityOS emoji BSD 2-Clause. Slide 06 carries the credit line.

## Pipeline

Run from the repo root.

```powershell
cargo build -p makapix-cli --release
cargo build -p makapix-ffi --release
cd app; flutter test tool/marketing_shots/wall_shots_test.dart; cd ..   # real-UI shots -> shots/
python docs/marketing/wall/src/gen_walls.py     # engine renders -> art/ (+ art/index.json)
python docs/marketing/wall/src/build.py         # slides -> out/slides/, out/play_feature_graphic.png
python docs/marketing/wall/src/make_page.py     # the proposal page -> page/wall/ (ignored)
```

For palette B, set `WALL_THEME=makapix` on the last three (`$env:WALL_THEME = 'makapix'`); the
screenshots are shared.

- `src/kit.py` holds the palette, pixel type, tiles, the phone frame and the headless-Chrome render
  (outputs are size-checked and flattened to RGB). `src/build.py` holds one function per slide;
  `build.py hero banner` rebuilds a subset.
- `shots/` are 3x renders of a 412×915 editor (1236×2745), with `tool_icons/` and `tools.json`
  feeding the tool tiles. The replay page shot is not used: its speed control draws without its
  icon font in the harness.
- Older assets reused from `docs/marketing/`: `art/club/`, `art/fab/`, the replay filmstrip
  (`art/replay_s*.png`), the cleanEdge pair, and `shots/en/club_profile.png`.

## Open items

The choice of palette, App Store (1320×2868) and iPad sizes, the seven other languages (ja/zh need a CJK headline face),
and the decision on how VEXED is credited outside slide 06.
