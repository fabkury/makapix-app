# Memory limits under adversarial content — measurement report

*2026-07-16 · Windows workstation (32 GB) + Google Pixel 10 Pro XL (16 GB, Android 16) ·
methodology and harnesses in `tools/memlab/`; raw data in `tools/memlab/results/*.csv`.*

## Question

The editor's limits are per-axis: ≤1024 frames, ≤128 layers/frame (64 until 2026-09-14 — ADR 0032), ≤256×256 canvas (raised to 512×512
on 2026-09-03 — see "512×512" under *Practical limits lookup*; the figures below were measured at
256 and stay valid per byte). What actually
happens when they are pushed with content the architecture cannot mitigate — every layer of every
frame filled with pure random noise (no tile sparsity, no COW sharing, no RLE/dict/DEFLATE gains)?

## Test corpus

The `FillNoise(seed)` DSL action / `tool::noise_fill` (added for this study) fills a layer's
canvas with deterministic seeded random RGBA, every pixel non-transparent. A full 256×256 layer =
64 materialized tiles = **256 KiB payload**; a document's raw pixel payload is
`frames × layers × 256 KiB`. The combinatorial worst case (1024 × 64) is **16 GiB** — never
reachable on any target device; the practical question is *where the cliff actually is*.

Three workloads per platform:

- **gen/load** — direct document construction with no undo history (`mkpx gen`), then a fresh
  load: the resting-document floor, plus the `.mkpx` save/load transients.
- **edit** — the realistic path: scripted `AddFrame`/`AddLayer`/`FillNoise`, exactly what UI
  interaction produces, undo history retained.
- **churn** — repeated whole-layer repaints of one frame: undo-cap retention.

Engine-accounted memory comes from the new `mem` probe (`probe::mem_report`, Arc-pointer-deduped
census); OS truth from the `mem.os` probe (working set on Windows, `VmRSS`/`VmHWM` on Android).

## Results

### 1. Resting document — linear and predictable

| | Windows | Pixel 10 Pro XL |
|---|---|---|
| OS resident ÷ raw doc bytes | **1.10×** | **1.23×** |

(Baseline-subtracted slope, stable from 16 MiB to 1 GiB on Windows / 256 MiB on Android. The gap
is allocator overhead: scudo's per-chunk headers and alignment cost more than Windows' heap.)

Forecast: `resident ≈ 1.1–1.25 × frames × layers × canvas_tiles × 4096 B + ~5 MB baseline`
(engine only; the app adds its own ~200 MB Flutter/Dart baseline).

### 2. The `.mkpx` save transient — the biggest multiplier

Saving builds a content-addressed tile dictionary that **clones every distinct tile twice**
(dict order + hash-map key) and serializes into a growing buffer; noise defeats dedup entirely.

| | Windows | Pixel |
|---|---|---|
| Peak during save ÷ doc bytes | **6.2×** | **7.3×** |
| Load peak ÷ doc bytes | 2.1× | 2.2× |

A 256 MiB noise document peaks at **~2.0 GB** during save on the Pixel (measured in-app:
2,009 MB). Save is the first thing that dies as documents grow.

### 3. The editing path is quadratic — `AddFrame` history retention

Every structural edit records absolute before/after snapshots of the whole frame vector. Tiles
stay Arc-shared (cheap), but each snapshot re-allocates every layer's **tile-slot table**
(4,608 B/layer at 256×256, storage is 3w×3h). Adding frames one-by-one therefore retains

```
history_table_bytes ≈ 4608 × layers × frames²      (measured exact: F=512, L=1 → 1.208 GB)
```

Building 512 frames × 1 layer the way a user would costs **1.2 GB of undo tables for a 128 MiB
document** — 10.5× the document itself. The per-frame undo cap never trims these:
`DocStructure` records carry no frame id, so only the global 8192-record cap applies, far above
any realistic frame count.

### 4. Android has a hard allocator ceiling — independent of device RAM

On the Pixel (16 GB RAM), any workload dies with `memory allocation of 4112 bytes failed` +
SIGABRT (Rust `panic=abort`) once the **~4 KiB scudo size class** holds **~1.0 GiB**. Tiles
(4,112 B) and history tile-tables (4,608 B) share that class. Measured bisecting:

- 960 MiB of noise tiles → survives; 1,008 MiB → aborts (headless CLI, history-free)
- in-app `edit` of 512 frames × 1 layer → **aborts at frame 448** (tables ≈ 925 MB + tiles
  117 MB ≈ the same 1.0 GiB class total)

This is scudo's per-size-class region limit, not LMK and not total RSS (the process sat at
~3 GB RSS happily; it is the *one class* that ran out). Consequences:

- **No noise document above ~0.96 GiB can exist on Android at all** — a 1024×4 all-noise
  document is unrepresentable in-process regardless of device RAM.
- With the ~3× in-class save transient, the biggest noise document that can *save* is
  ~320 MiB (measured: 256 MiB saves, with the class at ~800 MB during the dict build).
- On Android the failure mode is a **native crash**, not a graceful error: `panic=abort` turns
  the failed 4 KiB allocation into SIGABRT.

Windows has no such class limit; the same workloads run to multi-GB there, which is exactly why
this never surfaced on the development workstation.

### 5. What is *not* a problem

- **Undo churn is correctly bounded.** Repainting one 256×256 layer N times plateaus at the
  128-record per-frame cap ≈ **33.5 MB per heavily-repainted frame** (measured plateau at
  N=128 and N=160). Byte-wise that cap is still generous (see recommendations) but it works.
- **COW sharing is measured and real**: duplicated frames/layers share tiles (census
  `doc_unique_tiles` vs `doc_tiles`), so non-adversarial documents sit far below these curves.
- **Flutter-side texture pressure is negligible at editor scale**: holding 1024 per-frame
  timeline thumbnails (48×48) alongside a 256 MiB document added ~10 MB (rung
  `edit:1024:1+clear+thumbs`: 508 MB RSS).
- **The in-app numbers match the headless CLI numbers** — engine memory behavior is identical
  inside the Flutter process; the app adds a ~200 MB constant baseline.

### 6. In-app escalation ladder (Pixel 10 Pro XL)

See `tools/memlab/results/android_app.csv` (+ `android_pss.csv` for PSS timelines). Highlights:

| Rung | Outcome |
|---|---|
| 64 MiB doc + 64 thumbs | ✓ 268 MB RSS |
| 256 frames × 1 layer, realistic edit | ✓ 626 MB RSS (302 MB of it history tables) |
| 256 MiB doc + 256 thumbs | ✓ 509 MB RSS |
| 512 frames × 1 layer, realistic edit | ✗ SIGABRT at frame 448 (history tables hit the class ceiling) |
| 256 MiB doc + 1024 thumbs | ✓ 508 MB RSS — timeline textures are negligible |
| 256 MiB doc + save (268.8 MB .mkpx in 3.3 s) | ✓ but **2,009 MB peak** |
| 1024 × 4 (1 GiB doc, thumbs or save variant) | ✗ SIGABRT at frame 960 = 960 MiB of tiles |
| 1024 × 8 (2 GiB attempt) | ✗ SIGABRT within frames 449–512 (0.90–1.00 GiB) |
| 1024 × 16 (4 GiB attempt) | ✗ SIGABRT within frames 193–256 (0.77–1.00 GiB) |
| 1024 × 32 (8 GiB attempt) | ✗ SIGABRT within frames 65–128 (0.52–1.00 GiB) |

Every kill is the same wall: the ~4 KiB allocation class reaching ~1 GiB, in-app exactly as in
the headless CLI. LMK never got a say — the allocator aborts first.

## Recommended budgets (for the enforcement follow-up)

> **Scoped 2026-07-16:** these recommendations became the memory-budget-enforcement work
> plan, since shipped in full (the plan file is retired to git history):
> M1 Arc'd tile tables · M2 history byte budget · M3 document budget at growth edges ·
> M4 save-dict fix + size guards · M5 try_reserve hardening · M6 device re-validation.

The measured constants make a joint byte budget straightforward. Suggested numbers, sized so the
worst transient (save, ~7×… in-class ~3×) stays under the Android class ceiling with margin:

1. **Document budget: 256 MiB of materialized tile payload** (= 1024 frame-layers of full
   256×256 noise; vastly more of realistic content thanks to sparsity + COW). Enforce at the
   edges that grow the document (`AddFrame`/`DuplicateFrame`/`AddLayer`/import/paste): predict
   the post-action census (`probe::mem_report` is cheap) and refuse/warn past the budget,
   `ClubSizeRules`-style advisory first, hard stop at e.g. 320 MiB.
2. **Fix the quadratic history retention** — the highest-value single change. Options, best
   first: (a) make `DocStructure` snapshots share layer tables (store `Arc<[Option<Arc<Tile>>]>`
   or make `Frame` itself COW via `Arc`); (b) byte-budget the history (e.g. 128 MiB total,
   evict oldest past it) using `mem_report`'s `history_*` figures; (c) at minimum give
   `DocStructure` records a synthetic frame-count-scaled weight against the caps.
3. **Guard save/export**: the payload size is known exactly before serializing
   (`present_tiles × 4096`); above ~150 MiB on mobile, stream the dictionary or fail with a
   user-facing message instead of letting `panic=abort` take the process down.
4. **Consider `std::alloc::set_alloc_error_hook`** (or catching at the FFI seam) so allocation
   failure inside the engine surfaces as an error string to Dart rather than SIGABRT.
5. iOS is unmeasured (deferred); rerun `run_ladder` semantics there before trusting these
   numbers beyond Android.

## Addendum — enforcement shipped and re-validated (2026-07-16, same day)

The plan above was implemented in full (M1–M5, commits `9c84d6d`…`7fbe180`) and the adversarial
suite re-run on the same Pixel. The engine now holds a strict invariant: **a session is never
over the 320 MiB hard budget** (mutations that would cross it are rolled back at the three
chokepoints; over-budget `.mkpx` files are refused at load before materializing a tile).

| Workload (previously) | Now |
|---|---|
| edit 512 fr × 1 layer — **SIGABRT at frame 448**, ~1.4 GB retained | ✓ exit 0, all 512 frames, **180 MB RSS** (COW tables + history byte budget; no refusals even needed) |
| DSL build toward 2 GiB (1024 × 8 noise) — **SIGABRT** | ✓ exit 0, capped at exactly 320 MiB unique payload, thousands of over-budget fills rolled back, process healthy |
| Save a 256 MiB noise doc — peak 6.2×/7.3× doc | ✓ peak **3.2×** (852 MB on Windows), zero transient in the fatal ~4 KiB class, output byte-identical |
| In-app ladder — 6 of 11 rungs SIGABRT | ✓ **all 11 rungs survived in a single app launch, zero kills** (`results/android_app.csv`; pre-enforcement runs archived as `*_pre_enforcement.csv`) |

Post-enforcement ladder highlights (Pixel 10 Pro XL, release APK):

| Rung | Result |
|---|---|
| edit 256 fr × 1 layer | ✓ 258 MB RSS — history retention fell **302 MB → 719 KB** (COW tables, measured on-device) |
| edit 512 fr × 1 layer (was SIGABRT @448) | ✓ 342 MB RSS |
| 1 GiB attempt (1024×4) + save (was SIGABRT) | ✓ capped at 320 MiB doc, 336 MB `.mkpx` saved, 1.32 GB app peak |
| 2 / 4 / 8 GiB attempts (1024 × 8/16/32) | ✓ all capped at 320 MiB, 632–869 MB RSS, app alive throughout |

Known cost: rungs that hammer the cap are slow — each refused fill still paints, censuses, and
rolls back (the 8 GiB attempt with ~29k refused fills took ~24 min). That is an adversarial
script's problem, not a user's: interactive actions are one at a time and each refusal is ~ms.

Caveat: `mkpx gen` constructs documents directly (deliberately bypassing Session chokepoints) —
it can still hit the allocator wall and is a lab tool, not a product path.

## Practical limits lookup

The human-readable companion to the budgets is
[`memory-limits-reference.xlsx`](memory-limits-reference.xlsx): per-canvas-size sheets with the
maximum frame count per layers-per-frame under the comfortable (256 MiB) and absolute (320 MiB)
budgets, worst-case (fully painted, all-unique) so every figure is a guarantee, plus an
"Any size" sheet with the exact tiles-per-axis math (off-grid straddling included). Spot-verified
against the engine: 64×64 @ 64 layers stops at exactly 320 full frames (335,544,320 bytes).

**512×512 (canvas cap raised 2026-09-03, ADR 0021).** The spreadsheet's per-size sheets stop at 256;
the "Any size" math applies unchanged. Memory is area-linear — re-measured headlessly with
`MAX_DIM = 512`: a 512² document with the same tile count as a 256² one is byte-identical in the
engine census, the save transient (852 MB peak at 256 MiB of payload on Windows), and the load time
(~910 ms for a 268 MB file). So every 256 guarantee divides by four at 512:

| Workload | 256×256 | 512×512 |
|---|---|---|
| Full-canvas payload per frame-layer | 256 KiB (64 tiles) | 1 MiB (256 tiles) |
| Tile-table slots per layer (3×3 storage) | 576 (4,608 B) | 2,304 (18,432 B) |
| Frame-layers under the 320 MiB hard budget (all unique) | 1,280 | 320 |
| Full-canvas undo records kept (96 MiB history budget) | 128 (count cap) | 47 (byte budget) |
| 64 fr × 4 ly noise edit, undo records retained | 364 | 92 |

The budgets, not the canvas cap, are what keep the Android ~1 GiB allocator wall safe, so nothing
in the enforcement section changes. CPU cost is the other axis: full-layer Scale (cleanEdge) and
Rotate measured ~83 → ~385 ms and ~26 → ~108 ms per operation on the workstation, i.e. about a
second on a phone.

**128 layers per frame (cap raised 2026-09-14, ADR 0032).** Tables are billed with the payload
(audit P-2/#7), so the budgets hold unchanged; what moves is the table skeleton a frame costs before a
pixel is painted:

| Per frame, all layers present | 64 layers | 128 layers |
|---|---|---|
| Table skeleton at 256² (4,608 B/table) | 288 KiB | 576 KiB |
| Table skeleton at 512² (18,432 B/table) | 1.13 MiB | 2.25 MiB |
| Bare 512² frames under the 320 MiB hard budget (unique tables) | ~284 | ~142 |
| Fully painted 512² frame (1 MiB per layer) | 64 MiB | 128 MiB |

The loader now bills tables too (it refused by payload alone before, so a crafted empty-layer file could
allocate `frames × layers` tables unseen — 1.2 GB at 1024 × 64 × 512²) and shares one table between
layers with byte-identical ref-grids, so held frames cost one table on load as they do in a session.

## Addendum — frame-set content batches (2026-09-11, ADR 0031; device pass pending)

The Frames page's `FlipFramesH/V`, `RotateFrames`, and `InvertFrames` rewrite every layer of every
selected frame in ONE `DocStructure` record. That record's before-side pins the old tiles of every
changed layer; since ADR 0031 history bills the record by exactly those retained tables and tiles
(`history::frames_delta_bytes`, the checkpoint store's census), so the 96 MiB budget evicts it
like any other — but the `MIN_RECORDS` floor still keeps the newest eight records regardless of
size (until 2026-12-15, see the next addendum), and the document census walks only live frames. The transient peak of a whole-roll flip is
therefore ~2× the selected frames' unique payload (old tiles in the record + new tiles live),
invisible to the document gate. By decision the batch is never refused; the More sheet warns
above 64 MiB. **To measure on the Pixel:** a 512² × 300-frame noise document, select all, Flip H,
watch `mem.os` and the retained-history figure; the expectation is a peak well under the wall for
any document the loader admits, but the number belongs in this report.

## Addendum — history past its budget (2026-12-15, ADR 0091)

Noise documents at 512², `mkpx run` on the Pixel 10 Pro XL, the engine before and after ADR 0091.
"Abort" is `memory allocation of 4112 bytes failed`, exit 134.

| Script | Before | After: steps kept | After: peak resident |
|---|---|---|---|
| 1 frame × 10 layers, 140 whole-frame moves | abort | 8 | 133 MB |
| 60 frames, 12 × `FlipCanvasH` | survives, peak 1,150 MB | 7 | 960 MB |
| 200 frames, 9 × `FlipCanvasH` | abort | 1 | 1,152 MB |
| 240 frames, 20 × `FlipCanvasH` | not run | not read | 1,629 MB |
| 270 frames, 20 × `FlipCanvasH` | not run | not read | 2,097 MB |
| 310 frames, 6 × `FlipCanvasH` | abort | 1 | 3,019 MB |
| 310 frames, 20 × `FlipCanvasH` | not run | not read | 3,019 MB |

The last rows are the open margin: one edit peaks at about three times the document in the fatal
class (930 MiB at 310 frames), and resident memory climbs faster than that. Not measured in the app.

## Reproducing

```powershell
cargo build -p makapix-cli --release
./tools/memlab/run_matrix.ps1                       # Windows matrix → results/windows.csv
cargo ndk -t arm64-v8a build -p makapix-cli --release
./tools/memlab/run_matrix_device.ps1                # headless device matrix → results/android.csv
./build_android.ps1 -Install
./tools/memlab/run_ladder.ps1                       # in-app ladder → results/android_app.csv
```

The in-app lab has no UI entry point; it launches only via
`adb shell am start -n club.makapix.app/.MainActivity -e memlab auto` (see `lib/dev/memlab.dart`
for the rung grammar).
