# Request 22: which lossless WebP encoder, and which default setting

Measured 2026-12-18 on the whole Recommended feed of Makapix Club (383 artworks), on the workstation
and on the Pixel 10 Pro XL. Nothing in the app was changed.

**Decision, the same day (ADR 0097).** The user adopted oxideav-webp but chose **method 0 for every
WebP**, not the size-based rule below, with a decode-and-compare safety net that falls back to
image-webp per frame. The `ship` configuration of the harness checks the shipped encoder against this
report: identical bytes to `ox0` on all 383 artworks.

## Answer

**Encoder: `oxideav-webp` 0.4.0** (MIT), called through its public API
(`encode_rgba8` with `EncodeOptions::default().with_lossless().with_method(m)`), with
`default-features = false`, pinned to an exact version, and kept behind the editor's own muxer.

**Default setting: choose the method by how much the file has to encode.** W is the number of pixels
the muxer actually encodes for one file: frame 0 whole, plus each later frame's changed rectangle,
all at the export scale.

| W (pixels encoded for the file) | Method |
|---|---|
| up to 1,000,000 | 4 |
| up to 4,000,000 | 2 |
| above | 0 |

On the whole corpus this rule gives files **0.429× the size the editor makes today**: 49.6 MB instead
of 115.4 MB. That is 6% above what method 4 everywhere would give. In exchange, the Pixel's slowest
artwork takes 5.8 s instead of 32 s, and 95% of artworks encode in under 2.1 s. If one fixed
setting is preferred, **method 0** is the simple alternative: 0.460× today, worst case 4.2 s.

## Corpus

- **Population:** every artwork in the Recommended feed (`GET /api/v1/feed/promoted`, no login), 383 posts
  as of 2026-12-18. The list is in `corpus-feed.json`, the files with their SHA-256 in `corpus-manifest.json`.
  The pixels themselves are in `corpus/` (git-ignored: other people's art).
- **Census, not a sample:** at the measured cost (about 1.5 CPU-hours for every artwork at every
  practical setting) the whole feed was cheaper to measure than a sample was to justify, so the
  sampling trade-off the request asked about never had to be made. The subsets below are used only where a
  setting is too slow for the whole feed.
- **Composition:**
  - **Sources:** 348 WebP, 27 GIF and 8 PNG originals.
  - **Animation:** 14 stills; 369 animations of up to 222 frames.
  - **Canvas sizes:** mostly 64×64 (116), 128×128 (135) and 256×256 (67).
  - **Colors:** 50 artworks use 16 colors or fewer; 171 use more than 256 (distinct RGBA values over all frames).
- **What it is not:** the feed is curated, so it may lean toward larger, more polished animations than an
  average post. It has nothing above 256×256 or close to the 4-megapixel canvas limit; those were
  covered by upscaling (below).
- **FQk8 is not in the feed:** the post that started this investigation is not Recommended, so it is
  not part of the census.

## Method

- **Same pipeline as the app:** the harness (`bench/`) runs a replica of the editor's animated-WebP
  muxer (`makapix_codec::encode_animated_webp_streaming`): frame 0 whole, every later frame only its
  changed rectangle, an unchanged frame a 1×1 rewrite. Only the per-frame VP8L encoder is swapped.
  On all 383 artworks the replica with today's encoder produced **the same bytes** as the shipped
  function.
- **Candidates:**
  - `image-webp` 0.2.4 (today), with and without its predictor transform;
  - `webp-rust` 0.5.0, z 0–6 (7–9 on a subset);
  - `oxideav-webp` 0.4.0, methods 0–5 (6 on a subset);
  - `gamut-webp` 0.3.1;
  - libwebp (the copy vendored by `libwebp-sys` 0.14.5), levels 0–7 (9 on a subset), as the reference only.
  - `zenwebp` was left out: AGPL or commercial license.
- **Every output was decoded back** and compared with the source pixels:
  - with the app's own importer (`makapix_codec::decode`);
  - with libwebp's animation decoder, which is what Skia, and so the app's feed and the browsers, decode with.
- **Determinism:** each artwork's first frame was encoded twice and compared. Every output's SHA-256 on
  Android was compared with Windows.
- **Machines:**
  - The workstation (Core Ultra 9 285H, 6 P-cores + 10 E-cores) ran 6 workers. Its timings are rough,
    because the hybrid CPU moves work between core types.
  - **The phone is the authority on speed.** The Pixel 10 Pro XL ran single-threaded, pinned to one mid
    core (Cortex-A725 class, capacity 824 of 1024), like the app's encode isolate on a mid-range CPU.
- **Heap:** peak heap is counted per thread by the harness's allocator. It is valid for the Rust
  encoders and does not see libwebp's C allocations.

## Results

### Size, whole corpus, at scale 1 (what Post to Club sends)

Workstation; 383 artworks; "vs today" = total bytes over today's encoder.

| Encoder, setting | Total | vs today | vs libwebp default | Larger than today on | Time, all 383 |
|---|---|---|---|---|---|
| image-webp (today) | 115.4 MB | 1.000 | 2.26 | — | 2.5 s |
| image-webp, no predictor | 120.5 MB | 1.044 | 2.36 | 117 | 2.4 s |
| gamut-webp | 140.0 MB | 1.213 | 2.74 | 313 | 38 s |
| webp-rust z0 | 93.3 MB | 0.808 | 1.83 | 43 | 18 s |
| webp-rust z2 | 55.9 MB | 0.485 | 1.10 | 0 | 186 s |
| webp-rust z6 | 53.3 MB | 0.462 | 1.04 | 0 | 795 s |
| **oxideav method 0** | 53.1 MB | **0.460** | 1.04 | 0 | 53 s |
| oxideav method 2 | 51.1 MB | 0.443 | 1.00 | 0 | 207 s |
| oxideav method 3 | 50.1 MB | 0.434 | 0.98 | 0 | 379 s |
| **oxideav method 4** | 46.6 MB | **0.404** | **0.91** | 0 | 550 s |
| oxideav method 5 | 46.6 MB | 0.404 | 0.91 | 0 | 712 s |
| libwebp default (z6) | 51.0 MB | 0.442 | 1.00 | 0 | 113 s |

- **Correctness:** every output of every encoder decoded to the exact source pixels in both decoders.
- **oxideav-webp wins at every time budget:** webp-rust needs 3.5× the time of oxideav method 0 to come
  out larger.
- **Method 4 beats libwebp:** oxideav method 4 is smaller than libwebp's default on 363 of 383 artworks,
  and 9% smaller overall.
- **Against what the Club stores today:** the published files total 52.1 MB. Today's encoder would make
  2.2× that; oxideav method 4 0.9×.
- **The ranking holds in every class:** few or many colors, still or animated, small or large canvas
  (`tools/breakdown.py`). Method 4 gains most on 17–256-color art (0.329× today) and least on art with
  more than 256 colors (0.423×).
- **Maximum effort buys nothing** (48 smaller artworks):
  - oxideav method 6 is 0.3% smaller than method 4, for 57× the time;
  - libwebp level 9 is 2.8% larger than oxideav method 4;
  - webp-rust z9 is 8.2% larger.

### Time on the phone, whole corpus (Pixel 10 Pro XL, one mid core)

| Setting | All 383 | Median | p95 | Worst | Worst artwork |
|---|---|---|---|---|---|
| image-webp (today) | 3.2 s | 0.004 s | 0.03 s | 0.38 s | 35T, 256×256×92 |
| oxideav method 0 | 58 s | 0.07 s | 0.48 s | 4.2 s | 35T |
| oxideav method 1 | 118 s | 0.16 s | 1.1 s | 7.5 s | 35T |
| oxideav method 2 | 193 s | 0.28 s | 2.0 s | 9.9 s | juV6, 256×256×86 |
| oxideav method 3 | 360 s | 0.46 s | 3.5 s | 23.5 s | juV6 |
| oxideav method 4 | 537 s | 0.59 s | 6.2 s | 32.0 s | 6Tn, 256×256×92 |

- **Cross-platform:** every output, all 383 artworks × 6 settings, was **byte-identical to the
  Windows output**, decoded correctly, and re-encoded identically.
- **Cost per pixel is uneven:** method 4 averages 2.3 µs per encoded pixel but reaches 13.8 µs on some
  artworks. That is why a fixed method either wastes size or risks long encodes.

### The default rule

Phone timings, whole corpus; W as defined in the answer.

| Rule | Total | vs today | vs method 4 | p95 | p99 | Worst |
|---|---|---|---|---|---|---|
| method 0 always | 53.1 MB | 0.460 | 1.140 | 0.48 s | 0.90 s | 4.2 s |
| method 2 always | 51.1 MB | 0.443 | 1.097 | 2.0 s | 3.8 s | 9.9 s |
| method 4 always | 46.6 MB | 0.404 | 1.000 | 6.2 s | 12.2 s | 32.0 s |
| **4 to 1 Mpx, 2 to 4 Mpx, then 0** | 49.6 MB | **0.429** | 1.064 | **2.1 s** | 4.2 s | **5.8 s** |
| 4 to 2 Mpx, 2 to 8 Mpx, then 0 | 48.3 MB | 0.418 | 1.036 | 3.1 s | 7.7 s | 9.9 s |
| 4 to 4 Mpx, then 0 | 47.9 MB | 0.415 | 1.028 | 4.1 s | 8.3 s | 11.2 s |

- **Mix of methods:** the recommended rule picks method 4 for 317 artworks, method 2 for 52 and method 0
  for 14.
- **Why the faster rule:** I chose it over the 2 Mpx rule because the Pixel's mid core is fast, and a
  budget phone (the Galaxy A15's Cortex-A76 cores) is probably two to three times slower. That is an
  estimate; it was not measured.
- **Speed is all the rule costs:** both thresholds are easy to move later. Output stays deterministic
  whatever the thresholds are.

### Upscaled exports and the 4-megapixel limit

**4× upscale, 64 artworks (workstation).**

| Setting | vs today | vs libwebp | Worst | Peak heap |
|---|---|---|---|---|
| image-webp (today) | 1.000 | 1.60 | 0.5 s | 4 MB |
| oxideav method 0 | 0.723 | 1.16 | 7.1 s | 21 MB |
| oxideav method 4 | 0.595 | 0.95 | 79 s | 56 MB |
| **recommended rule** | 0.718 | — | 7.1 s | 21 MB |
| libwebp default | 0.624 | 1.00 | 25 s | — |

- **Smaller gains at 4×:** upscaled pixel art gains less than native-size art, and costs more time.
  The rule sends most of these jobs to method 0 (27 to method 0, 15 to method 2, 22 to method 4).

**2048×2048 frames, the canvas limit (8× of two 256×256 artworks).**

- **Heap per frame:**
  - today's encoder: 16 MB;
  - oxideav methods 0 and 2: 85 MB;
  - oxideav method 4: **220 MB**, and about 5–6 s on the workstation.
- **The rule keeps method 4 to small jobs:** under it, method 4 only ever sees chunks of at most 1 Mpx
  (about 55 MB of heap). A full 2048×2048 frame is 4.19 Mpx, so it always gets method 0.

### Cost of the dependency

- **Binary size:** a minimal arm64 Android library that calls the oxideav encoder is 898 KB, against
  316 KB for one with only today's encoder. That is about +0.6 MB per installed app.
- **Dependencies:** with `default-features = false`, oxideav-webp's only dependency is `oxideav-vp8` (pure
  Rust). The default `registry` feature would add `oxideav-core`, `serde_json`, `thiserror` and `bytemuck`
  for nothing the app uses.

## Why not the others

- **gamut-webp:** not deterministic. Re-encoding the same frame gave different bytes on 262 of
  383 artworks (probably the `HashMap`s in its encoder, which iterate in random order). It is also
  larger than today's output.
- **webp-rust:** dominated by oxideav-webp at every time budget. At z0 it is larger than today's
  output on 43 artworks. Its z7–z9 take tens of seconds per frame.
- **image-webp without the predictor:** smaller on 266 of 383 artworks but 4% larger in total, because
  it loses on the big ones.
- **libwebp:** C, against the codec crate's pure-Rust stance, and oxideav method 4 is smaller anyway.
  libwebp level 3 matches oxideav method 2's size (51.2 MB against 51.1 MB) in a third of the time, so C
  would buy speed, not bytes.

## Risks of adopting oxideav-webp

1. **One maintainer, young project.** 226 of 231 commits by one person; 23 releases since 2026-04.
   - Pin the exact version.
   - Treat each upgrade as a measured change: rerun this harness and compare.
2. **Panics would crash the app.** The app builds with `panic = "abort"`. No panic was seen in
   383 artworks × 15 settings × 2 platforms, plus the subsets.
   - The fuzzing setup (`docs/fuzzing-review/`) should get an encoder target before release.
3. **Determinism on iOS is untested.** oxideav's cost model uses `f64::log2`, which comes from each
   platform's math library. It held on Windows and Android for every output.
   - A byte difference on iOS would not be a correctness problem, only a reproducibility one: the same
     drawing exported on iPhone and Android could differ in bytes. Run the harness once on iOS or a Mac
     if that matters.
4. **Use only the public API.** The function this harness used for most runs is `#[doc(hidden)]`.
   The public `encode_rgba8` was checked to give the same bytes.
5. **Memory.** Method 4 heap grows by about 50 bytes per pixel with its DP stage. The rule's 1 Mpx cap
   keeps it near 55 MB.
   - Don't raise that cap without re-measuring against the Android memory budgets (`docs/memlab/`).
6. **Pinned bytes in tests will change.** Any test that pins export bytes or hashes changes with the
   encoder. The `.mkpx` format and the engine's goldens are untouched.

## What the change would involve

This is for whoever implements it later; none of it was done.

- **Encoder call:** in `crates/codec/src/lib.rs`, `encode_webp` is the single VP8L call site
  (`encode_anmf` and the static path both use it). It needs a method parameter.
- **Knowing W up front:** the streaming muxer encodes frame by frame, so it learns W only at the end. A
  diff-only first pass over the frames gives W before encoding. It costs one extra composite per
  frame, which is cheap next to encoding.
- **Optional multithreading:** `EncodeOptions::with_threads` gives identical bytes on any number of
  threads. It measured 1.3–1.5× faster on large frames and slower on animations of many tiny frames;
  worth trying for big still or upscaled exports only.
- **Possible follow-up:** oxideav-webp has its own animation encoder (`encode_animation`, with frame-mode
  and delta options) that might beat our muxer's sub-rect strategy. It was not measured here.

## Not measured

- iOS, and any phone slower than the Pixel's mid core.
- Canvases above 256×256 drawn at native size (only upscaled ones).
- The Pixel's big core: the mid core was used throughout for stable, conservative numbers.

## Files

| Path | What |
|---|---|
| `request.md` | the request |
| `corpus-feed.json`, `corpus-manifest.json` | the corpus: feed metadata, file names, sizes, SHA-256 |
| `phone-subset.json` | the 64-artwork subset (every 6th by total pixels) |
| `tools/fetch_feed.py`, `tools/fetch_art.py` | rebuild the corpus into `corpus/` |
| `bench/` | the harness (own Cargo workspace; `--no-default-features` builds without libwebp, for Android) |
| `tools/analyze.py`, `tools/breakdown.py`, `tools/rules.py` | the tables above, from `results/` |
| `results/*.csv` | every measurement: one row per artwork × setting (sizes, times, heap, checks, SHA-256) |

To reproduce:

```
python -I tools/fetch_feed.py corpus-feed.json
python -I tools/fetch_art.py
cargo build --release --manifest-path bench/Cargo.toml
bench/target/release/webp-encoder-bench corpus out/x.csv --configs iw,ox0,ox2,ox4,lw6 --threads 6
```

The phone build is
`cargo ndk -t arm64-v8a build --release --no-default-features --target-dir target-android`, run from
`bench/`, then pushed with the corpus to `/data/local/tmp` and started under `taskset 10` (cpu 4).
