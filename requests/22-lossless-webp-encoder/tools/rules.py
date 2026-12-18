"""Evaluate size-dependent default rules on the phone census (results/phone-census-x1.csv).
A rule maps W = pixels the muxer encodes for a file (sum of changed rects) to a config."""
import csv, collections
ph = collections.defaultdict(dict)
for r in csv.DictReader(open("results/phone-census-x1.csv")):
    ph[r["config"]][r["sqid"]] = r
ss = list(ph["iw"])
M = 1_000_000
rules = {
    "today (image-webp)": lambda W: "iw",
    "method 0 always": lambda W: "ox0",
    "method 2 always": lambda W: "ox2",
    "method 4 always": lambda W: "ox4",
    "4 to 2 Mpx, then 0": lambda W: "ox4" if W <= 2 * M else "ox0",
    "4 to 2 Mpx, 2 to 8 Mpx, then 0": lambda W: "ox4" if W <= 2 * M else "ox2" if W <= 8 * M else "ox0",
    "4 to 1 Mpx, 2 to 4 Mpx, then 0": lambda W: "ox4" if W <= 1 * M else "ox2" if W <= 4 * M else "ox0",
    "4 to 4 Mpx, then 0": lambda W: "ox4" if W <= 4 * M else "ox0",
}
base = sum(int(ph["iw"][s]["out_bytes"]) for s in ss)
best = sum(int(ph["ox4"][s]["out_bytes"]) for s in ss)
print(f"{'rule':<34}{'total MB':>9}{'vs today':>9}{'vs m4':>7}{'p50 s':>7}{'p95 s':>7}{'p99 s':>7}{'max s':>7}  method mix")
for name, f in rules.items():
    pick = {s: f(int(ph["iw"][s]["encoded_px"])) for s in ss}
    tot = sum(int(ph[pick[s]][s]["out_bytes"]) for s in ss)
    t = sorted(float(ph[pick[s]][s]["enc_secs"]) for s in ss)
    q = lambda p: t[min(len(t) - 1, int(p * len(t)))]
    mix = collections.Counter(pick.values())
    print(f"{name:<34}{tot/1e6:>9.2f}{tot/base:>9.3f}{tot/best:>7.3f}{q(.5):>7.2f}{q(.95):>7.2f}{q(.99):>7.2f}{t[-1]:>7.2f}  {dict(sorted(mix.items()))}")
Ws = sorted(int(ph["iw"][s]["encoded_px"]) for s in ss)
print("\nW (encoded pixels per file): median", Ws[len(Ws)//2], "p90", Ws[int(.9*len(Ws))], "max", Ws[-1])
