"""Summarize results/workstation-census-x1.csv (workstation, whole corpus) and results/phone-census-x1.csv (Pixel, subset).

Usage: python -I tools/analyze.py [main.csv] [phone.csv]
"""
import csv, statistics, sys, collections, math

main = sys.argv[1] if len(sys.argv) > 1 else "results/workstation-census-x1.csv"
phone = sys.argv[2] if len(sys.argv) > 2 else "results/phone-census-x1.csv"

def load(p):
    try:
        return list(csv.DictReader(open(p)))
    except FileNotFoundError:
        return []

def pct(xs, q):
    xs = sorted(xs)
    if not xs:
        return float("nan")
    k = (len(xs) - 1) * q
    f, c = math.floor(k), math.ceil(k)
    return xs[f] + (xs[c] - xs[f]) * (k - f)

def gmean(xs):
    return math.exp(sum(math.log(x) for x in xs) / len(xs))

rows = load(main)
by = collections.defaultdict(dict)  # config -> sqid -> row
for r in rows:
    by[r["config"]][r["sqid"]] = r
sqids = sorted(by["iw"])
print(f"artworks: {len(sqids)}  configs: {len(by)}")
base = {s: int(by["iw"][s]["out_bytes"]) for s in sqids}
ref = {s: int(by["lw6"][s]["out_bytes"]) for s in sqids if s in by.get("lw6", {})}
src = {s: int(by["iw"][s]["src_bytes"]) for s in sqids}
print(f"server files (as published): {sum(src.values()):,} B")
print()
hdr = f"{'config':<10}{'total B':>12}{'vs iw':>8}{'vs lw6':>8}{'gm/iw':>7}{'worse':>6}{'fail':>5}{'nodet':>6}{'secs':>9}{'p95 s':>8}{'max s':>8}{'heap MB':>8}"
print(hdr)
order = sorted(by, key=lambda c: (c[:2], len(c), c))
summary = {}
for c in order:
    d = by[c]
    ok = [s for s in sqids if s in d and d[s]["out_bytes"]]
    fails = [s for s in sqids if s not in d or not d[s]["out_bytes"] or d[s]["ok_codec"] != "true"
             or (d[s]["ok_libwebp"] != "true")]
    nodet = sum(1 for s in ok if d[s]["det"] != "true")
    tot = sum(int(d[s]["out_bytes"]) for s in ok)
    tot_base = sum(base[s] for s in ok)
    tot_ref = sum(ref[s] for s in ok if s in ref)
    gm = gmean([int(d[s]["out_bytes"]) / base[s] for s in ok])
    worse = sum(1 for s in ok if int(d[s]["out_bytes"]) > base[s])
    secs = [float(d[s]["enc_secs"]) for s in ok]
    heap = max(int(d[s]["peak_heap"] or 0) for s in ok) / 2**20
    summary[c] = dict(tot=tot, secs=sum(secs))
    print(f"{c:<10}{tot:>12,}{tot/tot_base:>8.3f}{(tot/tot_ref if tot_ref else float('nan')):>8.3f}{gm:>7.3f}{worse:>6}{len(fails):>5}{nodet:>6}"
          f"{sum(secs):>9.1f}{pct(secs,.95):>8.2f}{max(secs):>8.2f}{heap:>8.1f}")
    for s in fails[:3]:
        r = d.get(s, {})
        print(f"    FAIL {s}: codec={r.get('ok_codec')} libwebp={r.get('ok_libwebp')} err={r.get('error','missing')[:80]}")

reps = [r for r in rows if r["config"] == "iw"]
print("\nreplica of the shipped muxer:", collections.Counter(r["replica"] for r in reps))

# Phone.
prow = load(phone)
if prow:
    pb = collections.defaultdict(dict)
    for r in prow:
        pb[r["config"]][r["sqid"]] = r
    print(f"\nPHONE (Pixel 10 Pro XL, one mid core): {len(pb.get('iw', {}))} artworks")
    print(f"{'config':<10}{'sum s':>8}{'p50 s':>8}{'p95 s':>8}{'max s':>8}{'max art':>10}{'ph/ws':>7}{'same bytes as Windows':>24}")
    for c in sorted(pb, key=lambda c: (c[:2], len(c), c)):
        d = pb[c]
        secs = {s: float(r["enc_secs"]) for s, r in d.items() if r["out_bytes"]}
        ws = {s: float(by[c][s]["enc_secs"]) for s in secs if s in by.get(c, {})}
        ratio = sum(secs[s] for s in ws) / max(1e-9, sum(ws.values()))
        same = sum(1 for s, r in d.items() if s in by.get(c, {}) and r["sha256"] == by[c][s]["sha256"])
        worst = max(secs, key=secs.get)
        print(f"{c:<10}{sum(secs.values()):>8.1f}{pct(list(secs.values()),.5):>8.3f}{pct(list(secs.values()),.95):>8.2f}"
              f"{max(secs.values()):>8.2f}{worst:>10}{ratio:>7.2f}{same:>12}/{len(d)}")
