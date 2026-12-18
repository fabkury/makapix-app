# Makapix fuzzing

Coverage-guided fuzzing of the engine via `cargo-fuzz`/libFuzzer, per
`docs/fuzzing/ANALYSIS.md` (the why and the theory). This directory is the fuzz crate;
the run scripts live in `tools/fuzz/`. Fuzzing runs **in WSL2 (Ubuntu-24.04, nightly
Rust)** — the engine is platform-independent by construction, so a bug found on Linux
is a bug everywhere. Builds happen in `~/makapix-fuzz` inside WSL (ext4; `/mnt/c` is
too slow), and results sync back here automatically.

**Review and work plan (2026-09-30):** `docs/fuzzing-review/` records what the harness
covers, what it misses, and the tracker for closing the gaps.

## Targets

- **`fuzz_load_mkpx`** — raw bytes → strict + tolerant `.mkpx` load → FFI read pokes →
  round-trip (content hash + byte-identical resave). Also: a tolerant-loaded document
  must save to a strictly loadable file holding the same document, and what
  `read_meta_str` returns must splice back (`splice_meta_str`) and read back unchanged
  without altering the document. A v11 file (Live layers, Effects) runs with the v11 format
  on, and must be refused with it off. Runs with `-rss_limit_mb=512` so
  the Android ~1 GiB allocator wall is an oracle on the workstation. Ships a **custom
  CRC re-signing mutator**: the loader verifies a whole-file CRC-32C before touching the
  body, so naive mutants all die at one branch (18.4M executions stuck at 1618 edges).
  The mutator restores the signature and rebuilds a correct INTG trailer after each
  mutation — what a real attacker does, since CRC-32C is not cryptographic — while
  leaving 1 in 8 mutants unsigned so the reject paths stay covered. With the
  `mkpx.dict` container dictionary and the boundary seeds this reached 2173 edges.
- **`fuzz_session_actions`** — structure-aware (`arbitrary`): a starting document (blank
  32×32, a tiny 1–4 px canvas, or a small multi-frame, multi-layer one) plus random
  sequences of valid editor actions rendered to DSL text → `run_script` → compound oracle
  (no panic; Undo/Redo restores the content hash; save→load round-trip; byte-deterministic
  resave). The alphabet covers every parser verb except the `excluded verb:` lines in the
  target, and `crates/engine/tests/fuzz_alphabet.rs` fails `cargo test` when a parser verb
  is neither rendered nor excluded, or when the target emits a verb the parser rejects.
  **A new DSL verb needs a line in the target** (or an exclusion with a reason).
- **`fuzz_mkpx_open`** — the compact (zipped) `.mkpx` envelope and the path behind it:
  raw bytes → `mkpx_compact::open` → META read → tolerant load, as on Club edit/remix.
  Half of its mutations work inside the envelope (open, mutate the plain bytes, re-sign,
  wrap again), because a mutated zlib stream almost never passes both checksums. Oracles:
  no panic; `open` returns exactly the stated length; compress → open is exact; an opened
  document saves to a strictly loadable file. `-malloc_limit_mb` is the bomb oracle.
- **`fuzz_webp_differential`** — our hand-muxed animated WebP (VP8X/ANIM/ANMF with
  changed-rect delta frames) decoded by **libwebp**, Google's C reference, vendored and
  statically linked via `webp-animation`. Because the encoder is lossless and every ANMF
  is blend=overwrite / dispose=none, the reference decoder's composited canvas at frame
  *i* must equal our input frame *i* **exactly** — no tolerance. Catches halved-offset
  mistakes, too-small delta rects, bad chunk lengths, mis-sized canvases. Mechanizes what
  was a one-time manual check ("libwebp-verified lossless", 2026-08-09).
  Verify the oracle itself with `cargo +nightly-2026-08-25 run --release --bin webp_check`: it
  proves equality on correct output AND that a frame shifted 2 px (a still-valid
  container) is detected — a differential that cannot fail is not a test.
- **`fuzz_codec_import`** — the import path *we* own: `codec::decode` → `import_decoded`
  with a structured config (canvas size, scale mode, anchor, as-layer, start frame, crop
  rect). Oracles: no panic; every import either commits or registers a memory refusal;
  the resulting document saves, reloads, and resaves byte-identically. The `image`
  decoders underneath are fuzzed upstream by OSS-Fuzz, so their bugs are a bonus, not the
  target.

- **`fuzz_webp_encoder`** — the lossless WebP encoder itself, oxideav-webp (ADR 0097), called
  through `makapix_codec::webp_primary_vp8l` so the app's safety net (decode every frame, fall
  back to image-webp) cannot hide a bug. Small images, half drawn from a palette like pixel
  art, half raw bytes. Oracles: no panic (the app aborts on one); a valid image always
  encodes; image-webp's decoder gives back the input byte for byte, the RGB under alpha 0
  included; libwebp gives the same pixels. Run it after every oxideav-webp version bump.

## Running (from PowerShell, repo root)

```powershell
./tools/fuzz/fuzz-day.ps1     # daytime companion: 8 workers, 4 h, quiet-ish, Ctrl+C safe
./tools/fuzz/fuzz-night.ps1   # overnight burst: 14 workers, 9 h, cmin + morning summary
# pick targets explicitly (default: all six, weighted actions 40% / loader 30% / envelope, webp muxer, import, webp encoder 7.5% each):
./tools/fuzz/fuzz-night.ps1 -Targets "fuzz_webp_differential fuzz_codec_import"
# weight the budget per target with a `name:minutes` suffix (unsuffixed targets share the rest):
./tools/fuzz/fuzz-night.ps1 -Hours 10 -Targets "fuzz_session_actions:240 fuzz_load_mkpx:180 fuzz_webp_differential fuzz_codec_import"
```

Both print and save a summary (`fuzz/logs/summary-*.md`): executions, coverage, corpus
growth, and any new crash artifacts. Ctrl+C is safe — corpus and findings still sync
back. Both scripts take `-Hours`, `-Workers`, and `-Targets` overrides.

## When to fuzz

Edge counts plateau on short runs but long bursts keep paying (FZ-4 and FZ-5 both came
from runs of several hours), and a target that has not run since an engine change says
nothing about that change. The rule (fuzzing-review W1):

- **After engine changes:** a burst covering the commits that touch `crates/engine/src/io.rs`,
  `session*`, `tool*`, `raster.rs`, `import.rs`, or `crates/codec`. A day run is enough for
  a small change; batch several into one night run.
- **Before every Play or App Store release:** a night run on the release commit
  (`--from-head`), every target.
- **After widening a target** (a new verb, a new oracle): a run on that target before the
  change is called done.
- Record every run in `docs/fuzzing/FINDINGS.md`'s run log with the commit it fuzzed (the
  summary's `Source:` line), so the gap since the last run stays visible.

## When a crash artifact appears

1. Reproduce (WSL, in `~/makapix-fuzz`):
   `cargo +nightly-2026-08-25 fuzz run <target> fuzz/artifacts/<target>/<file>`
   The `fuzz_session_actions` oracle panics include the failing DSL script and hashes.
   For a panic inside the engine itself (a `debug_assert!`, an overflow), set
   `MKPX_FUZZ_SCRIPT=1`: the target echoes every line to stderr as it runs.
   **Gotcha:** `RUST_LIBFUZZER_DEBUG_PATH=<file>` makes libfuzzer-sys dump the decoded
   input **without executing the target** — every such run "passes." Never use it to
   test whether an artifact still crashes; use it only to read the decoded input.
2. Minimize: `cargo +nightly-2026-08-25 fuzz tmin <target> fuzz/artifacts/<target>/<file>`
3. Record the finding in `docs/fuzzing/FINDINGS.md` (the durable ledger — artifacts
   are git-ignored working state). For a *panic* finding, also commit the reproducer as
   a new entry in `crates/engine/tests/fuzz_inputs.rs` (never-panic guard, runs on every
   platform, no nightly). For a *semantic* finding (undo coherence, byte determinism),
   do NOT add a failing check to the test suite while the bug is open — it would fail
   `cargo test` and the release gates; the regression test lands with the fix.
4. Fix the bug (a product decision, not the fuzzer's); the new test is the gate.

## Corpus policy

**Only `fuzz_load_mkpx`'s corpus is committed (entries ≤ 64 KiB), plus the import
target's hand-made `seed_*` image files**
(`CORPUS_COMMIT_MAX` in `run_fuzz.sh`). That one is worth keeping: it encodes hard-won
CRC-valid container structure, so a fresh machine starts deep inside the parser instead
of rediscovering the format. The size cap exists because fuzzing the boundary seeds
breeds multi-hundred-KB descendants (one 10-minute run made 45 MB of them).

Every **other** corpus is git-ignored. They run to thousands of tiny files that `cmin`
rewrites wholesale on each run — one burst churned 6,600 files — while regenerating
locally in minutes, so git is the wrong home for them. The WSL work tree
(`~/makapix-fuzz`) is the real corpus of record; `fuzz/artifacts/` and `fuzz/logs/` are
git-ignored operational output too.

`make_seeds` writes fixed-name seeds for three targets and runs automatically when a
corpus lacks them (`cd fuzz && cargo +nightly-2026-08-25 run --release --bin make_seeds`
by hand):

- **loader:** format-diverse small documents (empty / drawing / META / noise / palette /
  selection) plus **boundary seeds** that mutation reaches only by luck: a 256×256
  16-layer noise document, 200 duplicate frames, 60 distinct noise frames, a 512×512
  canvas, the largest canvases (4096×1024, 2048×2048, 4096×1; ADR 0092), and a 128-layer
  stack (the cap).
- **envelope:** the compact form of every loader seed up to 64 KiB.
- **import:** one small PNG, WebP, animated WebP, GIF, JPEG, BMP, and APNG, each behind
  the target's 7-byte config header, plus as-layer and crop configs. These are committed
  (`fuzz/corpus/fuzz_codec_import/seed_*`); eleven seeds start the target at ~5360 edges.

## One-time WSL setup

```bash
sudo apt-get update && sudo apt-get install -y build-essential   # needs your password
curl https://sh.rustup.rs -sSf | sh -s -- -y --default-toolchain nightly --profile minimal
source ~/.cargo/env && cargo install cargo-fuzz
```

`run_fuzz.sh` installs the pinned nightly (`TOOLCHAIN`, currently `nightly-2026-08-25`)
on first use. To bump it, change `TOOLCHAIN` there and the `cargo +nightly-…` commands in
this file, and note the change in the FINDINGS.md run log.

## Toolchain and lockfile

`fuzz/Cargo.lock` is the root `Cargo.lock` plus the fuzz-only crates (`libfuzzer-sys`,
`arbitrary`, `webp-animation`/libwebp and their build dependencies), so the decoders the
fuzzer exercises (`image`, `image-webp`, `miniz_oxide`, …) are exactly the shipped
versions. `crates/engine/tests/fuzz_lockfile.rs` fails `cargo test` when a package the two
share drifts, and `run_fuzz.sh` builds with `--locked`. After any root lockfile change,
refresh it (WSL, in a synced work tree):

```bash
cd fuzz && cp ../Cargo.lock Cargo.lock && cargo +nightly-2026-08-25 metadata --format-version 1 >/dev/null
```

Cargo keeps every version the root pinned and adds only what the fuzz crate needs; copy
the result back to the repo's `fuzz/Cargo.lock` and commit it with the root change.

## Notes

- This crate is detached from the root workspace (`[workspace]` in its `Cargo.toml`):
  the workspace's `panic = "abort"` must not apply, and the fuzz profile enables
  `overflow-checks` (a silent wraparound violates the integer-exactness doctrine).
- If loader coverage plateaus suspiciously early, suspect the content-addressed tile
  hashes walling off deep code — see `docs/fuzzing/ANALYSIS.md` §1.6/§3.3 for the
  standard fixes before concluding "nothing to find."
