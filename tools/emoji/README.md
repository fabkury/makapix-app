# Emoji assets

`build_emoji.py` packs the Emoji tool's pictures and names into `app/assets/emoji/` (ADR 0059).
The sources are not in this repository; only the script and its output are committed.

## Rebuild

```
python tools/emoji/build_emoji.py --serenity <serenity checkout> --unicode <unicode folder>
```

- `<serenity checkout>`: `github.com/SerenityOS/serenity`. A sparse checkout of `Base/res/emoji`
  is enough (`git clone --depth 1 --filter=blob:none --sparse`, then
  `git sparse-checkout set Base/res/emoji`); the script also reads the root `LICENSE`.
- `<unicode folder>`: `emoji-test.txt` from `unicode.org/Public/emoji/latest/`, and for each app
  language `L` (en de es fr ja pt ru zh) the files `ann_L.json` and `der_L.json`, which are
  `cldr-annotations-full/annotations/L/annotations.json` and
  `cldr-annotations-derived-full/annotationsDerived/L/annotations.json` of
  `github.com/unicode-org/cldr-json`.

The script needs Pillow. Its output is deterministic.

## What the committed assets were built from

| Source | Version |
|---|---|
| SerenityOS emoji | commit `7bfaa8171d0059a6e7bb8c6481f2e828330a6dd1` (2026-12-02) |
| `emoji-test.txt` | Emoji 18.0 (file dated 2026-04-30) |
| CLDR annotations | cldr-json 49.0.0 |

Result: 1,800 emoji. Of the 2,049 SerenityOS files, 65 are in the private-use planes (the
project's own extras) and are left out by decision. Another 184 name sequences that
`emoji-test.txt` does not list (182 regional subdivision flags and 2 joke sequences); they have
no group and no CLDR name, so they are left out too.

## Licenses

- **Pictures:** SerenityOS, BSD 2-Clause. The license text ships in the app
  (`app/assets/emoji/licenses/`, shown under About, Licenses) and the picker carries a credit.
- **Names and keywords:** Unicode CLDR, Unicode License v3 (`UNICODE-LICENSE-V3.txt` here is the
  text the script copies into the app).

## Must artwork made with the emoji carry the notice?

The app does not ask artists to credit SerenityOS on their posts. The basis, recorded here so it
stays with the bundled notice:

On 2026-12-03 the project owner asked on the SerenityOS Discord whether artwork made with the
emoji must carry the license notice. A SerenityOS contributor answered that the emoji are BSD-2,
that "in practice, it's fine", and that a short shout-out somewhere (an about box) is
appreciated but not something to worry about. The owner replied that the copyright notice would
be kept together with the emoji inside the app. Another member noted that artwork is usually a
transformative use.

This is one contributor's informal view, not a grant from every emoji author. It settles the
practical question; it is not a legal opinion.
