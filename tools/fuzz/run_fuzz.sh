#!/usr/bin/env bash
# WSL-side fuzzing orchestrator (docs/fuzzing/ANALYSIS.md §3; operations: fuzz/README.md).
#
# Invoked by tools/fuzz/fuzz-day.ps1 / fuzz-night.ps1, or by hand from WSL:
#   bash tools/fuzz/run_fuzz.sh --label night --workers 14 --minutes 540 --cmin
#
# The time budget is split equally across --targets unless a target carries its own
# budget as a `name:minutes` suffix, e.g.
#   --targets "fuzz_session_actions:240 fuzz_load_mkpx:180 fuzz_webp_differential:90"
# (targets without a suffix share whatever --minutes leaves over, equally).
#
# --from-head builds from the committed HEAD (git archive) instead of the live working
# tree, so a run can start while someone else is editing the checkout: the snapshot can
# never catch a half-applied edit. Only results (logs, artifacts, the load_mkpx corpus)
# ever flow back into the checkout, exactly as without the flag.
#
# Design: /mnt/c is slow for builds, so sources are rsynced into ~/makapix-fuzz on the
# ext4 filesystem, built and fuzzed there, and corpus + crash artifacts + logs are
# synced back into the repo afterwards (also on Ctrl+C). The corpus merges both ways;
# with --cmin it is minimized first and the repo copy is replaced by the minimized set.

set -u

# Run from a private copy. Bash reads a script as it executes, and a run lasts hours: editing
# this file in the checkout mid-run would shift the byte offset bash resumes from after the
# fuzzing loop and corrupt the cmin/sync/summary phase (nearly happened 2026-10-03).
if [[ -z "${RUN_FUZZ_SELF_COPY:-}" ]]; then
  RUN_FUZZ_REPO="${RUN_FUZZ_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
  SELF_COPY="$(mktemp /tmp/run_fuzz.XXXXXX.sh)"
  cp "${BASH_SOURCE[0]}" "$SELF_COPY"
  RUN_FUZZ_SELF_COPY=1 RUN_FUZZ_REPO="$RUN_FUZZ_REPO" exec bash "$SELF_COPY" "$@"
fi
trap 'rm -f "$0"' EXIT   # the private copy cleans itself up

# The pinned nightly (fuzzing-review W5): cargo-fuzz needs nightly, and an unpinned one moves
# under every run. Bump it deliberately (and update the commands in fuzz/README.md); the
# summary records it so the run log shows which toolchain each run used. FUZZ_TOOLCHAIN
# overrides it for a one-off.
TOOLCHAIN=${FUZZ_TOOLCHAIN:-nightly-2026-08-25}

LABEL=adhoc
WORKERS=4
MINUTES=60
CMIN=0
FROM_HEAD=0
TARGETS="fuzz_load_mkpx fuzz_session_actions"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --label)   LABEL=$2;   shift 2 ;;
    --workers) WORKERS=$2; shift 2 ;;
    --minutes) MINUTES=$2; shift 2 ;;
    --targets) TARGETS=$2; shift 2 ;;
    --cmin)    CMIN=1;     shift ;;
    --from-head) FROM_HEAD=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# Split `name:minutes` suffixes off the target list. Targets without a suffix share the
# remainder of --minutes equally; if everything is explicit, --minutes is ignored.
declare -A TMIN
PLAIN=""; FIXED_MIN=0; NPLAIN=0
for SPEC in $TARGETS; do
  T=${SPEC%%:*}
  if [[ "$SPEC" == *:* ]]; then
    TMIN[$T]=${SPEC#*:}; FIXED_MIN=$(( FIXED_MIN + TMIN[$T] ))
  else
    NPLAIN=$(( NPLAIN + 1 ))
  fi
  PLAIN="$PLAIN $T"
done
TARGETS=${PLAIN# }
if (( NPLAIN > 0 )); then
  REMAIN=$(( MINUTES - FIXED_MIN )); (( REMAIN < 0 )) && REMAIN=0
  for T in $TARGETS; do [[ -z "${TMIN[$T]:-}" ]] && TMIN[$T]=$(( REMAIN / NPLAIN )); done
else
  MINUTES=$FIXED_MIN
fi

REPO="$RUN_FUZZ_REPO"
WORK="${FUZZ_WORK:-$HOME/makapix-fuzz}"   # FUZZ_WORK: a second work tree for a parallel run
STAMP="$(date +%Y%m%d-%H%M)"

# shellcheck disable=SC1091
source "$HOME/.cargo/env"

echo "== makapix fuzz: label=$LABEL workers=$WORKERS minutes=$MINUTES cmin=$CMIN from_head=$FROM_HEAD toolchain=$TOOLCHAIN"
echo "== targets: $(for T in $TARGETS; do printf '%s:%smin ' "$T" "${TMIN[$T]}"; done)"
echo "== repo: $REPO"
echo "== work: $WORK"

# ---- Sync sources into the ext4 work tree -------------------------------------------
mkdir -p "$WORK"
SRC="$REPO"
if [[ $FROM_HEAD == 1 ]]; then
  # Export the committed tree, never the checkout: a parallel editor cannot leave a
  # half-applied edit in the snapshot. git reads /mnt/c as foreign-owned, hence the
  # safe.directory override.
  SRC="$WORK/.head-export"
  rm -rf "$SRC"; mkdir -p "$SRC"
  HEAD_SHA=$(git -C "$REPO" -c safe.directory='*' rev-parse --short HEAD)
  echo "== source: committed HEAD $HEAD_SHA (git archive), not the working tree"
  if ! git -C "$REPO" -c safe.directory='*' archive --format=tar HEAD \
      Cargo.toml Cargo.lock crates fuzz | tar -x -C "$SRC"; then
    echo "!! git archive HEAD failed" >&2
    exit 2
  fi
fi
rsync -a "$SRC/Cargo.toml" "$SRC/Cargo.lock" "$WORK/"
rsync -a --delete --exclude target "$SRC/crates/" "$WORK/crates/"
rsync -a --delete --exclude target --exclude corpus --exclude artifacts --exclude logs \
  "$SRC/fuzz/" "$WORK/fuzz/"
mkdir -p "$WORK/fuzz/logs" "$WORK/fuzz/artifacts"
# Merge (never delete) repo corpus into the work corpus.
if [[ -d "$REPO/fuzz/corpus" ]]; then
  rsync -a "$REPO/fuzz/corpus/" "$WORK/fuzz/corpus/"
fi
for T in $TARGETS; do mkdir -p "$WORK/fuzz/corpus/$T"; done

# ---- Build (and seed the corpus on first run) ---------------------------------------
cd "$WORK"
if ! rustup toolchain list | grep -q "^$TOOLCHAIN"; then
  echo "== installing the pinned toolchain $TOOLCHAIN"
  rustup toolchain install "$TOOLCHAIN" --profile minimal || { echo "!! toolchain install failed" >&2; exit 2; }
fi
# fuzz/Cargo.lock is the root lockfile plus the fuzz-only crates, so the fuzzed decoders are
# the shipped versions (fuzzing-review W5; crates/engine/tests/fuzz_lockfile.rs keeps the two
# in step). --locked refuses to re-resolve: a stale lock stops the run instead of silently
# fuzzing other versions.
if ! (cd "$WORK/fuzz" && cargo +"$TOOLCHAIN" metadata --locked --format-version 1 >/dev/null); then
  echo "!! fuzz/Cargo.lock is out of date; refresh it from the root lock (fuzz/README.md)" >&2
  exit 2
fi
echo "== building fuzz targets (nightly)"
if ! cargo +"$TOOLCHAIN" fuzz build 2>&1 | tail -5; then
  echo "!! cargo fuzz build failed" >&2
  exit 2
fi
# make_seeds writes fixed-name seeds for the loader, the compact-envelope, and the import
# targets. Run it on first use and whenever the generator changes (a stamp of its source,
# kept outside the corpora: cmin renames corpus files, so seed names do not survive there).
SEED_STAMP="$WORK/.seeds-stamp"   # outside fuzz/: the source rsync --delete would remove it
SEED_SUM=$(sha1sum "$WORK/fuzz/src/bin/make_seeds.rs" | cut -d' ' -f1)
if [[ "$(cat "$SEED_STAMP" 2>/dev/null)" != "$SEED_SUM" ]]; then
  echo "== generating seeds"
  (cd "$WORK/fuzz" && cargo +"$TOOLCHAIN" run --release --bin make_seeds | tail -3) \
    && echo "$SEED_SUM" > "$SEED_STAMP"
fi

# ---- Run each target for an equal share of the time budget --------------------------
INTERRUPTED=0
FPID=
trap 'INTERRUPTED=1; [[ -n "$FPID" ]] && kill -TERM "$FPID" 2>/dev/null' INT TERM

declare -A BEFORE AFTER CRASH_NEW
for T in $TARGETS; do
  BEFORE[$T]=$(ls "$WORK/fuzz/corpus/$T" 2>/dev/null | wc -l)
  AFTER[$T]=${BEFORE[$T]}
  CRASH_NEW[$T]=""
done

for T in $TARGETS; do
  [[ $INTERRUPTED == 1 ]] && break
  # Fork mode (-fork=N + -ignore_*): a finding is saved as an artifact and fuzzing goes on.
  # With -workers/-jobs every job stopped for good at its first artifact, so a handful of
  # findings ended a whole leg early (run w1main2, 2026-10-03: actions ran ~2 h of 5, the
  # loader ~10 min of 4 h). Fork children are also short-lived, which bounds the
  # allocator-retention RSS growth behind false oom-* artifacts (2026-08-25 actions,
  # 2026-10-03 loader).
  # Loader: rss_limit=1024 is the Android-allocator-wall oracle (scudo's ~1 GiB ceiling,
  # docs/memlab/REPORT.md; one load = one input). It was 512 until loading the grown corpus
  # alone reached 487 MB. malloc_limit=512 keeps the single-allocation-bomb oracle.
  # Actions: a high rss cap plus malloc_limit=512, for the same reason.
  # The loader's max_len must clear the largest boundary seed (a 256x256x16-layer noise
  # document), or libFuzzer silently truncates it out of the corpus. The loader also gets
  # the container dictionary; the actions target's inputs are Arbitrary-decoded, so a
  # byte dictionary means nothing there.
  DICT=()
  TIMEOUT=   # reset per target: a value set for one target must not leak into the next
  case "$T" in
    fuzz_load_mkpx)
      MAXLEN=4194304; RSSLIM=1024; MALLOCLIM=512; TIMEOUT=25  # a 4 Mpx canvas takes ~2 s alone
      DICT=(-dict=fuzz/mkpx.dict)
      ;;
    # Differential encode+decode: each execution does real VP8L compression and a libwebp
    # decode, so inputs stay small and the timeout is generous.
    fuzz_webp_differential)
      MAXLEN=2048;    RSSLIM=4096; MALLOCLIM=512; TIMEOUT=25
      ;;
    # Import feeds arbitrary bytes to the `image` decoders; a decoded frame can be far
    # larger than its compressed input, so this one needs allocation headroom.
    fuzz_codec_import)
      MAXLEN=65536;   RSSLIM=4096; MALLOCLIM=2048; TIMEOUT=25
      ;;
    # Compact envelope: malloc_limit is the decompression-bomb oracle. A 256 KiB input can
    # legally inflate to ~260 MB (DEFLATE tops out near 1030:1), so the limit sits above
    # that; anything past it means the envelope's stated-length bound failed.
    fuzz_mkpx_open)
      MAXLEN=262144;  RSSLIM=2048; MALLOCLIM=512; TIMEOUT=25
      DICT=(-dict=fuzz/mkpx.dict)
      ;;
    # Actions: a sequence on a 184-px canvas with dozens of layers takes up to ~2 s in a
    # release build and ~25x that under instrumentation; 30 s keeps those from reading as hangs.
    fuzz_session_actions)
      MAXLEN=4096;    RSSLIM=4096; MALLOCLIM=512; TIMEOUT=30
      ;;
    *)  MAXLEN=4096;  RSSLIM=4096; MALLOCLIM=512 ;;
  esac
  TIMEOUT=${TIMEOUT:-10}
  SECS_PER=$(( TMIN[$T] * 60 ))
  ARTIFACTS_BEFORE=$(ls "$WORK/fuzz/artifacts/$T" 2>/dev/null || true)
  LOG="$WORK/fuzz/logs/$STAMP-$LABEL-$T.log"
  echo "== fuzzing $T: $WORKERS workers, $SECS_PER s, max_len=$MAXLEN (log: $(basename "$LOG"))"
  rm -f "$WORK"/fuzz-*.log
  nice -n 19 cargo +"$TOOLCHAIN" fuzz run "$T" "fuzz/corpus/$T" -- \
    -fork="$WORKERS" -ignore_crashes=1 -ignore_timeouts=1 -ignore_ooms=1 \
    -max_total_time="$SECS_PER" \
    -rss_limit_mb="$RSSLIM" -malloc_limit_mb="$MALLOCLIM" \
    -timeout="$TIMEOUT" -max_len="$MAXLEN" -print_final_stats=1 "${DICT[@]}" \
    >"$LOG" 2>&1 &
  FPID=$!
  wait "$FPID"
  RC=$?
  FPID=
  # Per-job logs (fuzz-N.log) land in the cwd; fold them into the log directory.
  for J in "$WORK"/fuzz-*.log; do
    [[ -e "$J" ]] && mv "$J" "$WORK/fuzz/logs/$STAMP-$LABEL-$T.$(basename "$J")"
  done
  AFTER[$T]=$(ls "$WORK/fuzz/corpus/$T" 2>/dev/null | wc -l)
  ARTIFACTS_AFTER=$(ls "$WORK/fuzz/artifacts/$T" 2>/dev/null || true)
  # slow-unit-* files are libFuzzer's "this input was slow" notes, not findings.
  CRASH_NEW[$T]=$(comm -13 <(sort <<<"$ARTIFACTS_BEFORE") <(sort <<<"$ARTIFACTS_AFTER") | grep -v '^slow-unit-' || true)
  echo "== $T done (exit $RC): corpus ${BEFORE[$T]} -> ${AFTER[$T]}, new artifacts: $(wc -w <<<"${CRASH_NEW[$T]}" | tr -d ' ')"
done

# ---- Optional corpus minimization ---------------------------------------------------
if [[ $CMIN == 1 && $INTERRUPTED == 0 ]]; then
  for T in $TARGETS; do
    echo "== cmin $T"
    cargo +"$TOOLCHAIN" fuzz cmin "$T" "fuzz/corpus/$T" \
      >"$WORK/fuzz/logs/$STAMP-$LABEL-$T.cmin.log" 2>&1 || echo "!! cmin failed for $T (see log)"
    AFTER[$T]=$(ls "$WORK/fuzz/corpus/$T" 2>/dev/null | wc -l)
  done
fi

# ---- Sync results back into the repo ------------------------------------------------
mkdir -p "$REPO/fuzz/artifacts" "$REPO/fuzz/logs"
# Corpus mirroring is deliberately narrow (fuzz/README.md):
#   * only fuzz_load_mkpx's corpus goes back to the repo — the others are thousands of
#     tiny files that churn wholesale on every cmin and regenerate locally in minutes;
#   * only entries <= CORPUS_COMMIT_MAX, because fuzzing the boundary seeds breeds
#     multi-hundred-KB descendants (one 10-minute run produced 45 MB of them).
# Everything else stays in the WSL work tree, which is the real corpus of record.
CORPUS_COMMIT_MAX=65536
if [[ -d "$WORK/fuzz/corpus/fuzz_load_mkpx" ]]; then
  mkdir -p "$REPO/fuzz/corpus/fuzz_load_mkpx"
  if [[ $CMIN == 1 && $INTERRUPTED == 0 ]]; then
    rsync -a --delete --max-size=$CORPUS_COMMIT_MAX \
      "$WORK/fuzz/corpus/fuzz_load_mkpx/" "$REPO/fuzz/corpus/fuzz_load_mkpx/"
  else
    rsync -a --max-size=$CORPUS_COMMIT_MAX \
      "$WORK/fuzz/corpus/fuzz_load_mkpx/" "$REPO/fuzz/corpus/fuzz_load_mkpx/"
  fi
fi
rsync -a "$WORK/fuzz/artifacts/" "$REPO/fuzz/artifacts/"
rsync -a "$WORK/fuzz/logs/" "$REPO/fuzz/logs/"

# ---- Summary ------------------------------------------------------------------------
SUMMARY="$REPO/fuzz/logs/summary-$STAMP-$LABEL.md"
{
  echo "# Fuzz run $STAMP ($LABEL)"
  echo
  echo "Workers: $WORKERS · budget: $MINUTES min · cmin: $CMIN · interrupted: $INTERRUPTED"
  echo
  if [[ $FROM_HEAD == 1 ]]; then SOURCE="committed HEAD $HEAD_SHA"
  else SOURCE="working tree at $(git -C "$REPO" -c safe.directory='*' rev-parse --short HEAD)"; fi
  echo "Source: $SOURCE · toolchain: $TOOLCHAIN"
  echo
  for T in $TARGETS; do
    # Fork mode: the parent's status lines read `#<total execs>: cov: <edges> ...`.
    EXECS=$(grep -aoE '^#[0-9]+:' "$REPO/fuzz/logs/$STAMP-$LABEL-$T.log" 2>/dev/null \
      | tr -d '#:' | tail -1)
    COV=$(grep -aho 'cov: [0-9]*' "$REPO/fuzz/logs/$STAMP-$LABEL-$T.log" 2>/dev/null \
      | awk '{if ($2+0 > m) m=$2} END{printf "%d", m}')
    NCRASH=$(wc -w <<<"${CRASH_NEW[$T]}" | tr -d ' ')
    echo "## $T"
    echo
    echo "- budget: ${TMIN[$T]} min · executions: ${EXECS:-?} · peak cov: ${COV:-?} edges"
    echo "- corpus: ${BEFORE[$T]} -> ${AFTER[$T]} entries"
    if [[ "$NCRASH" != 0 ]]; then
      echo "- **NEW CRASH ARTIFACTS: $NCRASH** (fuzz/artifacts/$T/)"
      for C in ${CRASH_NEW[$T]}; do echo "  - \`$C\`"; done
    else
      echo "- new crash artifacts: none"
    fi
    echo
  done
  echo "Next steps for a crash: reproduce with \`cargo +$TOOLCHAIN fuzz run <target> fuzz/artifacts/<target>/<file>\`,"
  echo "minimize with \`cargo +$TOOLCHAIN fuzz tmin <target> <file>\`, then commit the reproducer as a new entry"
  echo "in \`crates/engine/tests/fuzz_inputs.rs\` (see fuzz/README.md)."
} >"$SUMMARY"

echo
echo "==================== SUMMARY ===================="
cat "$SUMMARY"
echo "== summary saved: $SUMMARY"
