# WebP is encoded with oxideav-webp at method 0, behind a safety net

**User decision, implemented 2026-12-18.** Codec: `encode_webp` and `encode_vp8l` in
`crates/codec/src/lib.rs`. Evidence: `requests/22-lossless-webp-encoder/REPORT.md`.

**What.** Every lossless WebP the app writes now comes from `oxideav-webp` (MIT, pure Rust) at
method 0, its fastest setting, on one thread. That covers Post to Club, animation exports at any
scale, single-frame and layer exports, and the timelapse. image-webp's encoder, used until now,
stays only as the fallback. The editor's own muxer (delta frames, ANMF layout) is unchanged.

- **Why change.** image-webp's lossless encoder has no palette transform, no LZ77 and no color
  cache, so pixel art came out about six times larger than libwebp's. Post FQk8 was 3.3 MB, and
  the 5 MiB upload cap was cutting short how long an animation could be.
- **Why oxideav-webp.** The request 22 census covered all 383 artworks of the Recommended feed, on
  the workstation and on a Pixel 10 Pro XL. At method 0, oxideav-webp made files 0.46× today's
  size, and the slowest took 4.2 s on one mid core.
  - Every output decoded exactly, both in the app's importer and in libwebp.
  - Every output was byte-identical between Windows and Android.
  - webp-rust was larger at every time budget; gamut-webp gave different bytes from run to run.
  - zenwebp is AGPL; libwebp is C.
- **Method 0, fixed** (user decision). Method 4 makes files 0.40× today's, but takes up to 32 s and
  about 220 MB of heap on a 2048×2048 frame. A size-dependent rule was measured and then turned down
  by the user in favor of one setting everywhere.
- **The safety net** (user decision, always on). image-webp's decoder reads every frame oxideav
  writes. If oxideav fails, or its stream does not decode to the source bytes (the RGB of fully
  transparent pixels included), image-webp encodes that frame instead. A bug in the young encoder
  therefore costs a larger frame, never a wrong post. It adds about 6% to the encode time.
- **One thread.** oxideav can split its search over threads with identical bytes, but that was
  slower on animations of many small frames.
- **Pinned.** `oxideav-webp = "=0.4.0"`, `default-features = false`. The default `registry` feature
  only adds `oxideav-core` and `serde_json`; without it the only dependency is `oxideav-vp8`. The
  crate has one maintainer and releases often, so a version bump is a measured change:
  1. rerun the request 22 harness;
  2. rerun `fuzz_webp_encoder`;
  3. re-pin `webp_bytes_are_pinned`.

**Consequences.**

- Files are about 54% smaller on the corpus; at a 4× upscale, about 28% smaller.
- Encoding takes about 20 times longer than before, but under 0.5 s for 95% of the corpus on the
  Pixel's mid core.
- A 2048×2048 frame needs about 85 MB of encoder heap (image-webp: 16 MB). Budget phones were not
  measured.
- Export bytes change. A file made before this change can still be proven to come from the editor
  only with image-webp. Since the encoder is deterministic, the new files can be reproduced the
  same way.
- The app's native library grows by about 0.6 MB.
- An encoder panic would still abort the app; the safety net cannot catch it. `fuzz_webp_encoder`
  calls the encoder without the net for that reason. It was added with a two-minute smoke run
  only; the first real run is owed.
- iOS was not measured. Its byte-identity with Android and Windows is unproven; correctness does
  not depend on it.

**Tests.** `crates/codec/src/lib.rs`:

- `webp_frames_come_from_oxideav_and_are_exact`: no fallback on pixel art, hidden RGB kept, more
  than 2× smaller than image-webp.
- `webp_falls_back_to_image_webp`: an encoder failure, a wrong image and garbage all fall back.
- `webp_bytes_are_pinned`.

`fuzz/fuzz_targets/fuzz_webp_encoder.rs`. The request 22 `ship` run: the shipped
`encode_animated_webp` gave byte-identical files to the measured method 0 on all 383 artworks.
