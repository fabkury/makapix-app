# The Wall: the store identity of Makapix Club

Campaign line: **Nothing left out.** An Editor-first identity for both stores, in eight languages.

Status: **live in both stores since 1.24.0** (Google Play 2026-12-03, the App Store on that
version's approval), in all languages, together with the Editor-first listing text in
`distribution/listings/`. Chosen by the user on 2026-12-03 as the store identity (the palette once
called A; the alternative in the app's own blues was dropped).

The earlier, dark set (near-black slides in Press Start 2P; its `out/`, `src/`, `art/`, `shots/`
and README in this folder) was retired to git history 2026-12-06, and this set, until then in
`docs/marketing/wall/`, moved up here. The last commit that holds the dark set is `201734c3`.

## The set

Play takes 01..08, the App Store all ten.

| # | file | field | line |
|---|---|---|---|
| 01 | `01_hero` | yellow | Nothing left out. |
| 02 | `02_unlocked` | red | Zero locked tools. |
| 03 | `03_brushes` | violet | 255 px. Every kind of stroke. |
| 04 | `04_patterns` | mint | 45 patterns to paint through. |
| 05 | `05_animation` | blue | 1,024 frames. 128 layers on each. |
| 06 | `06_type` | pink | 111 pixel fonts. 1,800 pixel emoji. |
| 07 | `07_precision` | paper grid | 1 px. Exactly where you mean it. |
| 08 | `08_club` | ink | Then show it. (the one Club slide) |
| 09 | `09_color` | orange | 5 gradient shapes. 8 color stops. 10 blend modes. |
| 10 | `10_replay` | teal | It draws itself. |

## Shapes and languages

Each slide is composed again for each shape (a taller canvas gets more wall, not a stretched
picture). `out/<lang>/` holds, for en, de, es, fr, pt, ru, ja, zh:

| folder | canvas | used for | in git |
|---|---|---|---|
| `play/` | 1080×1920 | Play phone and 7-inch screenshots | yes |
| `appstore/` | 1320×2868 | App Store iPhone 6.9" | no, rebuilt before an upload |
| `ipad/` | 2064×2752 | App Store iPad 13", Play 10-inch | no, rebuilt before an upload |
| `play_feature_graphic.png` | 1024×500 | Play feature graphic | yes |
| `social/` (English only) | 1080×1350 | social posts | yes |
| `social_card.png` (English only) | 1200×630 | link previews | yes |

The two App Store shapes are about 17 MB per language and are a pure function of `src/`, `art/`
and `shots/`, so they stay out of git (`.gitignore`).

Copy lives in `src/copy/<lang>.json`, one key set for all languages. `{arbKey}` is filled with
that message of `app/lib/l10n/app_<lang>.arb` (`{arbKey|l}` in lower case): every tool, option and
mode named on a slide is the app's own word. Each language was reviewed by an independent
native-level reviewer on 2026-12-03 (`docs/i18n/review/BRIEF-wall.md`, reports `wall-<lang>.md`);
the findings are applied. A change to the English copy needs the same change in the seven others.

Pixel type per script: VEXED faces for Latin and Cyrillic, BoutiqueBitmap and Fusion Pixel for
CJK (`CHAIN` and `NARROW` in `src/kit.py`). A caption too wide for its place takes a second line,
then a narrower face, and only then a smaller size; `WALL_DEBUG=1` prints every line that had to
shrink.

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
- Community art (`art/club/`, downloaded from the public Recommended feed; `credits.json` maps
  file to title, handle and sqid): only original work may appear. The wall of slide 08 shows no
  piece twice, in any shape: `src/fetch_club.py` lists its 32 pieces in wall order and downloads
  them (picked 2026-12-07 from the 373 posts then in the feed), and the build fails if a shape
  needs more tiles than the list has. No third-party game IP, no
  brand or licensed characters, no photo-import likenesses, and that extends to everything visible
  in a screenshot. A community piece carries its `@handle` on the slide.
- Licenses on the slides: VEXED fonts CC BY 4.0 (attribution required), Fusion Pixel, BoutiqueBitmap
  and others SIL OFL, SerenityOS emoji BSD 2-Clause. Slide 06 carries the credit line.

## Pipeline

Run from the repo root.

```powershell
cargo build -p makapix-cli --release
cargo build -p makapix-ffi --release
cd app
flutter test tool/marketing_shots/wall_shots_test.dart                          # English shots -> shots/
$env:WALL_LOCALE = 'de'; flutter test tool/marketing_shots/wall_shots_test.dart # -> shots/de/ (one run per language)
cd ..
python docs/marketing/src/gen_walls.py     # engine renders -> art/ (+ art/index.json)
python docs/marketing/src/fetch_club.py    # only to change the wall of slide 08: its pieces -> art/club/
python docs/marketing/src/build.py         # every language, the three store shapes, the feature graphic
python docs/marketing/src/build.py --lang en --fmt social    # the ten 4:5 social cards
python docs/marketing/src/build.py --lang en card            # the 1200x630 link card
python docs/marketing/src/make_page.py     # the presentation page -> page/ (ignored)
```

`build.py [--lang en,de] [--fmt play,appstore,ipad,social] [slide names | banner | card]` rebuilds
a subset. A full build takes a few minutes.

- `src/kit.py` holds the palette, pixel type, tiles, the phone frame and the headless-Chrome render
  (outputs are size-checked and flattened to RGB). `src/build.py` holds one function per slide,
  each taking the canvas height.
- `shots/` are 3x renders of a 412×915 editor (1236×2745), with `tool_icons/` and `tools.json`
  feeding the tool tiles; `shots/<lang>/` are the same in each language. In the other languages
  the `layers_page and blend_picker` shot fails (it searches the emoji by English name); no slide
  uses it. The replay page shot is not used either: its speed control draws without its icon font
  in the harness.
- Kept from the dark set, because the slides use them: five animated community pieces in `art/club/` (slide 05),
  `art/fab/` (two of the owner's pieces), the replay filmstrip (`art/replay_s*.png`), the
  cleanEdge pair (`art/rot_*.png`), and `shots/<lang>/club_profile.png` (the @Badguy profile at full screen height, 1080×2404, taken
  on a phone in each language on 2026-12-07 with `adb shell cmd locale set-app-locales
  club.makapix.app --locales <lang>`; the earlier shots were cropped at two thirds, which made
  the phone on slide 08 look cut in half).
  `kit.py` calls this group `OLD`.
- The full Noto Sans JP / SC, needed only to change Japanese or Chinese copy, go in
  `src/fonts/cache/` (ignored).
- `docs/media/wall-*.png` (the README pictures) are copies of `out/en/social_card.png` and three
  `out/en/play/` slides: copy them again after a rebuild.

## Release day

**Last upload: 1.30.0 (2026-12-16).** Slide 01 and the descriptions say 2,048 px in place of 512 (ADR 0092):
the largest square canvas, since 4,096 is the longest side and would read as 4096x4096, which the app
refuses. The App Store takes its description from `distribution/listings/play/`, and got the slide 08 of
2026-12-07 with the same version.

**2026-12-29: 111 pixel fonts in place of 97** (slide 06, the descriptions and the App Store
promotional text; the count was stale since the 14 Latin and Cyrillic fonts of 1.28.0). Google Play has
it all: `play_publish.py listings` ran that day. The App Store has only the promotional text, because
1.32.2 was waiting for review and its screenshots and description were locked (user decision: the rest
rides the next release). **Owed to the App Store with the next iOS version:** slide 06 in both sets and
the description, in nine locales, on the new version record before its build.

1. Rebuild (`build.py`), then `python tools/play_publish.py listings --dry-run` and without
   `--dry-run`: text, screenshots and feature graphic of every Play language in one edit.
2. App Store: the subtitle, promotional text, keywords and description of
   `distribution/listings/appstore/` (see its README) and the `appstore/` and `ipad/` slides, per
   locale, with the version that carries the Emoji tool.
3. Done 2026-12-06: with both stores showing this set, the dark set was retired to git history
   and this folder moved up from `docs/marketing/wall/` (user decision 2026-12-03).

## Open items

How VEXED is credited outside slide 06 (the Play description carries the credit line). The app
icon is unchanged (user decision 2026-12-03).
