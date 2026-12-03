#!/usr/bin/env python3
"""Pack the Emoji tool's sprites and names into the app's assets (ADR 0059).

Usage:
    python tools/emoji/build_emoji.py --serenity <dir> --unicode <dir> [--out app/assets/emoji]

Sources (NOT in this repository; only the converted data is committed):
  --serenity  a checkout of github.com/SerenityOS/serenity holding Base/res/emoji and LICENSE.
  --unicode   a folder holding emoji-test.txt (unicode.org/Public/emoji) and, for each app
              language L, ann_L.json and der_L.json: the files
              cldr-annotations-full/annotations/L/annotations.json and
              cldr-annotations-derived-full/annotationsDerived/L/annotations.json of
              github.com/unicode-org/cldr-json.

tools/emoji/README.md records the versions the committed assets were built from.

Output, all deterministic (the same sources always give byte-identical files):
  emoji.bin        the sprites, in picker order (format below)
  emoji.json       the groups and each emoji's code points, in the same order
  names_L.txt      one line per emoji, in the same order: the name, then a tab, then its search
                   keywords separated by "|"
  licenses/        the SerenityOS license and the Unicode license

Only Unicode emoji are packed. The SerenityOS files in the private-use planes (the project's
own extras) are skipped, and so is any file no emoji-test.txt entry names.

The emoji.bin format, version 1:
    0   "MKEM"
    4   u8  version (1)
    5   u8  reserved (0)
    6   u16 emoji count N, little-endian
    8   N records: u8 width, u8 height, then width * height pixels as straight RGBA bytes,
        row-major. A fully transparent pixel is stored as 00 00 00 00.
"""
import argparse
import json
import os
import struct
import sys

from PIL import Image

LANGS = ["en", "de", "es", "fr", "ja", "pt", "ru", "zh"]

# emoji-test.txt group -> the picker's tab id. "Component" (skin tone and hair swatches) has no
# tab of its own; what the set draws of it goes with the symbols.
GROUPS = [
    ("Smileys & Emotion", "smileys"),
    ("People & Body", "people"),
    ("Animals & Nature", "nature"),
    ("Food & Drink", "food"),
    ("Travel & Places", "travel"),
    ("Activities", "activities"),
    ("Objects", "objects"),
    ("Symbols", "symbols"),
    ("Component", "symbols"),
    ("Flags", "flags"),
]
MAX_SIDE = 64  # the engine's SPRITE_MAX_SIDE


def key(cps):
    """An emoji's identity for matching across sources: its code points without U+FE0F."""
    return tuple(c for c in cps if c != 0xFE0F)


def read_emoji_test(path):
    """[(group, cps)] in file order: fully-qualified entries, plus any other entry whose key no
    fully-qualified one already claimed."""
    out, seen, group = [], set(), None
    rows = []
    for line in open(path, encoding="utf-8"):
        if line.startswith("# group:"):
            group = line.split(":", 1)[1].strip()
            continue
        if line.startswith("#") or ";" not in line:
            continue
        cps = tuple(int(c, 16) for c in line.split(";")[0].split())
        status = line.split(";")[1].split("#")[0].strip()
        rows.append((group, cps, status))
    for want in ("fully-qualified", "component", "minimally-qualified", "unqualified"):
        for i, (group, cps, status) in enumerate(rows):
            if status == want and key(cps) not in seen:
                seen.add(key(cps))
                out.append((i, group, cps))
    out.sort()
    return [(g, c) for _, g, c in out]


def read_sprite(path):
    im = Image.open(path).convert("RGBA")
    w, h = im.size
    if not (1 <= w <= MAX_SIDE and 1 <= h <= MAX_SIDE):
        raise SystemExit(f"{path}: {w}x{h} is outside 1..{MAX_SIDE}")
    px = bytearray()
    for r, g, b, a in im.get_flattened_data():
        px += bytes((r, g, b, a)) if a else b"\0\0\0\0"
    return w, h, bytes(px)


def read_names(udir, lang):
    """key -> (name, [keywords]) from the two CLDR files of one language."""
    names = {}
    for stem, root in (("ann", "annotations"), ("der", "annotationsDerived")):
        data = json.load(open(os.path.join(udir, f"{stem}_{lang}.json"), encoding="utf-8"))
        for ch, v in data[root]["annotations"].items():
            k = key(tuple(ord(c) for c in ch))
            tts = v.get("tts") or []
            if tts and k not in names:
                names[k] = (tts[0], list(v.get("default") or []))
    return names


def clean(s):
    return " ".join(s.replace("|", " ").split())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--serenity", required=True)
    ap.add_argument("--unicode", required=True)
    ap.add_argument("--out", default="app/assets/emoji")
    a = ap.parse_args()

    src = os.path.join(a.serenity, "Base", "res", "emoji")
    files = {}
    for f in sorted(os.listdir(src)):
        if not f.endswith(".png"):
            continue
        cps = tuple(int(p.replace("U+", ""), 16) for p in f[:-4].split("_"))
        if any(0xE000 <= c <= 0xF8FF or c >= 0xF0000 for c in cps):
            continue  # private use: the project's own extras
        files[key(cps)] = f

    tab_ids = []
    for _, tab in GROUPS:
        if tab not in tab_ids:
            tab_ids.append(tab)
    tab_of = dict(GROUPS)
    per_tab = {t: [] for t in tab_ids}
    used = set()
    for group, cps in read_emoji_test(os.path.join(a.unicode, "emoji-test.txt")):
        k = key(cps)
        if k in files and k not in used and group in tab_of:
            used.add(k)
            per_tab[tab_of[group]].append((cps, files[k]))
    skipped = sorted(f for k, f in files.items() if k not in used)

    order = [(tab, cps, f) for tab in tab_ids for cps, f in per_tab[tab]]
    os.makedirs(os.path.join(a.out, "licenses"), exist_ok=True)

    blob = bytearray(b"MKEM" + struct.pack("<BBH", 1, 0, len(order)))
    for _, _, f in order:
        w, h, px = read_sprite(os.path.join(src, f))
        blob += bytes((w, h)) + px
    open(os.path.join(a.out, "emoji.bin"), "wb").write(blob)

    index = {
        "version": 1,
        "groups": [{"id": t, "count": len(per_tab[t])} for t in tab_ids],
        "emoji": [" ".join(f"{c:X}" for c in cps) for _, cps, _ in order],
    }
    with open(os.path.join(a.out, "emoji.json"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump(index, fh, ensure_ascii=True, separators=(",", ":"))
        fh.write("\n")

    en = read_names(a.unicode, "en")
    for lang in LANGS:
        names = en if lang == "en" else read_names(a.unicode, lang)
        missing = 0
        with open(os.path.join(a.out, f"names_{lang}.txt"), "w", encoding="utf-8", newline="\n") as fh:
            for _, cps, _ in order:
                k = key(cps)
                hit = names.get(k) or en.get(k)
                if k not in names:
                    missing += 1
                name, kws = hit if hit else ("", [])
                name = clean(name)
                kws = [w for w in dict.fromkeys(clean(x) for x in kws) if w and w != name]
                fh.write(name + "\t" + "|".join(kws) + "\n")
        print(f"names_{lang}: {missing} of {len(order)} fell back to English or have no name", file=sys.stderr)

    lic = open(os.path.join(a.serenity, "LICENSE"), encoding="utf-8").read()
    with open(os.path.join(a.out, "licenses", "SerenityOS-BSD-2-Clause.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(lic)
    here = os.path.dirname(os.path.abspath(__file__))
    uni = open(os.path.join(here, "UNICODE-LICENSE-V3.txt"), encoding="utf-8").read()
    with open(os.path.join(a.out, "licenses", "Unicode-License-v3.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(uni)

    print(f"{len(order)} emoji packed, {len(blob)} bytes; {len(skipped)} Unicode files skipped", file=sys.stderr)
    for t in tab_ids:
        print(f"  {t}: {len(per_tab[t])}", file=sys.stderr)
    if skipped:
        print("  skipped: " + " ".join(skipped[:40]) + (" ..." if len(skipped) > 40 else ""), file=sys.stderr)


if __name__ == "__main__":
    main()
