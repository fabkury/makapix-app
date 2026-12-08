# Lospec palettes downloaded 2026-12-08

Each `.gpl` was fetched from `https://lospec.com/palette-list/<slug>.gpl` and is stored unmodified in
`palettes/`. The `<slug>.json` files next to this one are Lospec's own records of the same palettes
(`https://lospec.com/palette-list/<slug>.json`); they are kept for the author field, which the `.gpl`
does not carry.

| Palette | Colors | Author (Lospec record) | File | Page |
|---|---|---|---|---|
| Sweetie 16 | 16 | (not given in the Lospec record) | `palettes/sweetie-16.gpl` | https://lospec.com/palette-list/sweetie-16 |
| DawnBringer 16 | 16 | (not given in the Lospec record) | `palettes/dawnbringer-16.gpl` | https://lospec.com/palette-list/dawnbringer-16 |
| DawnBringer 32 | 32 | (not given in the Lospec record) | `palettes/dawnbringer-32.gpl` | https://lospec.com/palette-list/dawnbringer-32 |
| AAP-64 | 64 | Adigun A. Polack | `palettes/aap-64.gpl` | https://lospec.com/palette-list/aap-64 |
| Apollo | 46 | AdamCYounis | `palettes/apollo.gpl` | https://lospec.com/palette-list/apollo |
| Lost Century | 16 | SurrealEmber | `palettes/lost-century.gpl` | https://lospec.com/palette-list/lost-century |
| Vinik24 | 24 | Vinik | `palettes/vinik24.gpl` | https://lospec.com/palette-list/vinik24 |
| SLSO8 | 8 | Luis Miguel Maldonado | `palettes/slso8.gpl` | https://lospec.com/palette-list/slso8 |
| Oil 6 | 6 | (not given in the Lospec record) | `palettes/oil-6.gpl` | https://lospec.com/palette-list/oil-6 |
| Nintendo Gameboy (bgb) | 4 | (not given in the Lospec record) | `palettes/nintendo-gameboy-bgb.gpl` | https://lospec.com/palette-list/nintendo-gameboy-bgb |

Where the author field is empty, the `.gpl` description line names the creator: DawnBringer for
DawnBringer 16 and 32, GrafxKid for Sweetie 16 and Oil 6, and the bgb emulator's default for
Nintendo Gameboy (bgb).

## What was done with them

- Copied byte-for-byte into `app/assets/palettes/` and appended to `kPresetPaletteAssets`
  (`app/lib/editor/palette_page.dart`), so they show as read-only presets on the editor's palette
  page after the five that were already bundled.
- `app/test/preset_palettes_test.dart` (new) checks that every listed preset exists and parses,
  and that no `.gpl` in the assets folder is left unlisted.
- `STATUS.md` (and the git-ignored `SPEC.md`) name the new presets.
