#!/usr/bin/env python3
"""Community art for the wall of slide 08, from the public Recommended feed of Makapix Club.

    python docs/marketing/src/fetch_club.py

Reads `GET /api/v1/feed/promoted` (open without an account), downloads each piece of WALL and
stores the one frame the wall shows as a lossless WebP in art/club/, with its title, handle and
sqid in art/club/credits.json. build.py lays the tiles out in the order of WALL.

WALL is picked by hand, and each piece is looked at before it goes in (README, "Rules of the
identity"): original work only. No third-party game IP, no brand or licensed characters, no
photo-import likenesses, nothing that shows another artist's character. A piece that has left
the feed is reported and skipped; pick another one for its place.
"""
import io
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

from PIL import Image

CLUB = Path(__file__).resolve().parent.parent / "art/club"
FEED = "https://makapix.club/api/v1/feed/promoted"
UA = {"User-Agent": "makapix-marketing-build/1.0"}

# (file name, sqid, frame shown), in wall order: four tiles to a row.
WALL = [
    ("i_clops", "MUiL", 0), ("sunken_ruins", "s3TH", 0), ("baby_dragon", "RBYk", 0), ("skysnek", "D78r", 6),
    ("carousel", "K6Hf", 0), ("werewolf", "FQsJ", 0), ("inkbrushed_grove", "L9Af", 0), ("sea_pony", "RBEj", 0),
    ("makapix_rocket", "UsWs", 0), ("pearl", "9cp4", 0), ("whale_baby", "PzCx", 24), ("hourglass", "5Pjh", 12),
    ("monstre", "K6sD", 0), ("cat_bread", "MUZ9", 0), ("m_px", "CXEx", 72), ("grampy_bara", "8phf", 0),
    ("house", "AaUa", 0), ("knitting_cloud", "MUSY", 0), ("ticket_booth", "7fQw", 0), ("ocean_floor", "eDPF", 0),
    ("jollie_doe", "qiwQ", 0), ("urban_leviathans", "UsmM", 0), ("line_ricochet", "AZH", 46), ("bird_dog", "vF6U", 0),
    ("moon_music", "gnDU", 0), ("moon_monsters", "4vrC", 0), ("velvet_cake", "x4K3", 0), ("vibes", "3HTS", 8),
    ("jellyfish_glow", "aKB7", 17), ("square_power", "hbc", 0), ("angreh", "juGe", 0), ("yuh", "pCqB", 0),
]


def get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60).read()


def feed():
    """Every post of the Recommended feed, by sqid."""
    posts, cursor = {}, None
    while True:
        q = {"limit": 100, **({"cursor": cursor} if cursor else {})}
        page = json.loads(get(FEED + "?" + urllib.parse.urlencode(q)))
        for p in page["items"]:
            if p.get("kind") == "artwork":
                posts[p["public_sqid"]] = p
        cursor = page.get("next_cursor")
        if not cursor or not page["items"]:
            return posts


def main():
    posts = feed()
    path = CLUB / "credits.json"
    credits = json.loads(path.read_text(encoding="utf-8"))
    missing = []
    for name, sqid, frame in WALL:
        p = posts.get(sqid)
        if p is None:
            missing.append(f"{name} ({sqid})")
            continue
        im = Image.open(io.BytesIO(get(p["art_url"])))
        im.seek(min(frame, getattr(im, "n_frames", 1) - 1))
        im.convert("RGBA").save(CLUB / f"{name}.webp", lossless=True, quality=100, method=6)
        credits[name] = {"sqid": sqid, "title": p["title"], "handle": p["owner"]["handle"],
                         "w": p["width"], "h": p["height"], "frames": 1, "frame": frame}
    path.write_text(json.dumps(credits, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    if missing:
        sys.exit("no longer in the Recommended feed: " + ", ".join(missing))
    print(f"{len(WALL)} pieces -> {CLUB}")


if __name__ == "__main__":
    main()
