#!/usr/bin/env python3
"""Append new UI strings to all eight ARB files at once.

Usage:  python tools/i18n/arb_add.py SPEC.json

SPEC.json is one object, key -> entry:

    "effectsTitle": {
      "desc": "Effects sheet (...). Title.",          # required, English, for translators
      "placeholders": {"count": {"type": "int"}},     # optional
      "en": "Effects", "de": "Effekte", "es": "...", "fr": "...",
      "ja": "...", "pt": "...", "ru": "...", "zh": "..."
    }

Each string is appended at the end of its ARB file (app_en.arb also gets the "@key"
description). A key that already exists anywhere, or an entry missing a language, stops the
run before anything is written. Run `flutter gen-l10n` in app/ afterwards.
"""
import json
import pathlib
import sys

LANGS = ["en", "de", "es", "fr", "ja", "pt", "ru", "zh"]
L10N = pathlib.Path(__file__).resolve().parents[2] / "app" / "lib" / "l10n"


def main() -> int:
    spec = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
    texts = {}
    for lang in LANGS:
        path = L10N / f"app_{lang}.arb"
        raw = path.read_bytes().decode("utf-8")
        texts[lang] = (path, raw)
        have = json.loads(raw)
        for key, entry in spec.items():
            if key in have:
                print(f"{path.name}: '{key}' already exists")
                return 1
            if not entry.get(lang, "").strip():
                print(f"'{key}' has no '{lang}' text")
                return 1
            if not entry.get("desc", "").strip():
                print(f"'{key}' has no description")
                return 1
    for lang, (path, raw) in texts.items():
        nl = "\r\n" if "\r\n" in raw else "\n"
        body = raw.rstrip()
        assert body.endswith("}"), path
        body = body[:-1].rstrip()
        lines = []
        for key, entry in spec.items():
            lines.append(f"  {json.dumps(key)}: {json.dumps(entry[lang], ensure_ascii=False)}")
            if lang == "en":
                meta = {"description": entry["desc"]}
                if entry.get("placeholders"):
                    meta["placeholders"] = entry["placeholders"]
                lines.append(f"  {json.dumps('@' + key)}: {json.dumps(meta, ensure_ascii=False)}")
        out = body + "," + nl + ("," + nl).join(lines) + nl + "}" + nl
        json.loads(out)  # must still be valid JSON
        path.write_bytes(out.encode("utf-8"))
        print(f"{path.name}: +{len(spec)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
