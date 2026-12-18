"""Size ratios by artwork class (results/workstation-census-x1.csv). Ratio = sum(config bytes) / sum(iw bytes) per class."""
import csv, collections, sys
rows = list(csv.DictReader(open(sys.argv[1] if len(sys.argv) > 1 else "results/workstation-census-x1.csv")))
by = collections.defaultdict(dict)
for r in rows:
    by[r["config"]][r["sqid"]] = r
cfgs = ["iw-nopred", "wr0", "wr2", "ox0", "ox2", "ox3", "ox4", "lw6"]
def cls_colors(r):
    c = int(r["colors"])
    return "colors <=16" if c <= 16 else "colors 17-256" if c <= 256 else "colors >256"
def cls_frames(r):
    f = int(r["frames"])
    return "static" if f == 1 else "2-16 frames" if f <= 16 else "17+ frames"
def cls_size(r):
    s = max(int(r["w"]), int(r["h"]))
    return "<=32 px" if s <= 32 else "33-64 px" if s <= 64 else "65-128 px" if s <= 128 else ">128 px"
for name, f in [("colors", cls_colors), ("frames", cls_frames), ("size", cls_size)]:
    groups = collections.defaultdict(list)
    for s, r in by["iw"].items():
        groups[f(r)].append(s)
    print(f"\n{name:<16}{'n':>5}{'iw MB':>9}" + "".join(f"{c:>10}" for c in cfgs))
    for g in sorted(groups):
        ss = groups[g]
        b = sum(int(by["iw"][s]["out_bytes"]) for s in ss)
        print(f"{g:<16}{len(ss):>5}{b/1e6:>9.2f}" + "".join(f"{sum(int(by[c][s]['out_bytes']) for s in ss)/b:>10.3f}" for c in cfgs))
# Per-artwork: how often each config beats libwebp default, and the worst ratio vs lw6.
print()
for c in ["ox0", "ox2", "ox4", "wr2"]:
    rs = [int(by[c][s]["out_bytes"]) / int(by["lw6"][s]["out_bytes"]) for s in by["iw"]]
    print(f"{c}: smaller than libwebp default on {sum(x < 1 for x in rs)}/{len(rs)}; worst {max(rs):.2f}x; best {min(rs):.2f}x")
# Server files vs ox0/ox4 (what the Club stores today; many were made by the website, i.e. libwebp/gif).
src = sum(int(r["src_bytes"]) for r in by["iw"].values())
for c in ["iw", "ox0", "ox4", "lw6"]:
    print(f"{c}: {sum(int(r['out_bytes']) for r in by[c].values())/src:.3f} of the published files' bytes")
