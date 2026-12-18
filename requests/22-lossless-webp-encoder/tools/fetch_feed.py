"""Fetch the whole Recommended feed (GET /api/v1/feed/promoted, no login) into feed.json."""
import json, sys, time, urllib.request, urllib.parse

BASE = "https://makapix.club/api/v1/feed/promoted"
UA = "makapix-encoder-survey"

def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read().decode("utf-8"))

items, cursor = [], None
while True:
    q = {"limit": 50}
    if cursor:
        q["cursor"] = cursor
    page = get(BASE + "?" + urllib.parse.urlencode(q))
    items.extend(page["items"])
    cursor = page.get("next_cursor")
    print(len(items), file=sys.stderr)
    if not cursor or not page["items"]:
        break
    time.sleep(0.5)

keep = ["public_sqid", "art_url", "width", "height", "frame_count", "unique_colors",
        "transparency_actual", "alpha_actual", "created_at", "promoted_at", "files", "has_mkpx"]
out = [{k: p.get(k) for k in keep} for p in items]
json.dump(out, open(sys.argv[1] if len(sys.argv) > 1 else "feed.json", "w", encoding="utf-8"), indent=1)
