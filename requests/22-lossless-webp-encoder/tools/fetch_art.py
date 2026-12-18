"""Download every artwork listed in corpus-feed.json into corpus/<sqid>.<ext>, then write
corpus-manifest.json (sqid, file, bytes, sha256) so the corpus can be checked and rebuilt."""
import hashlib, json, os, sys, time, urllib.request

UA = "makapix-encoder-survey"
feed = json.load(open("corpus-feed.json", encoding="utf-8"))
os.makedirs("corpus", exist_ok=True)
manifest = []
# Sqids are case-sensitive (t5AA and t5aa are different posts) but Windows file names are not:
# the second of two names equal up to case gets a "~N" suffix.
used = {}
for i, p in enumerate(feed):
    ext = p["art_url"].rsplit(".", 1)[1]
    name = p["public_sqid"]
    key = name.lower()
    if used.setdefault(key, name) != name:
        n = 1
        while used.setdefault(f"{key}~{n}", f"{name}~{n}") != f"{name}~{n}":
            n += 1
        name = f"{name}~{n}"
    path = f"corpus/{name}.{ext}"
    if not os.path.exists(path):
        req = urllib.request.Request(p["art_url"], headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
        open(path, "wb").write(data)
        time.sleep(0.2)
    data = open(path, "rb").read()
    manifest.append({"sqid": p["public_sqid"], "file": os.path.basename(path), "bytes": len(data),
                     "sha256": hashlib.sha256(data).hexdigest()})
    if i % 50 == 0:
        print(i, file=sys.stderr)
json.dump(manifest, open("corpus-manifest.json", "w"), indent=1)
print("total bytes", sum(m["bytes"] for m in manifest))
