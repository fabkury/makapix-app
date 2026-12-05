# One-command Play Store release for the Makapix Club app (production track by default).
#
# Pipeline:  preflight (clean tree, on main, key present)
#          → gates (cargo test, flutter gen-l10n + analyze + test, the editor in every language)
#          → query Play for the next free versionCode (tools/play_publish.py next-code)
#          → write version to app/pubspec.yaml
#          → build the signed prod AAB (build_android.ps1 -Bundle; prod is the default backend)
#          → upload + roll out to the track (tools/play_publish.py publish)
#          → commit the version bump, tag v<name>+<code>, push with tags
#
# One-time setup (service account + key): docs/play-release.md.
#
# Usage:  ./release_android.ps1                      # full release to production
#         ./release_android.ps1 -Track internal      # instant, review-free smoke-test channel
#         ./release_android.ps1 -DryRun              # preflight + gates + print the plan; no changes
#         ./release_android.ps1 -VersionName 1.1.0   # bump the user-visible version too
#         ./release_android.ps1 -SkipGates           # only when the gates just ran
#         ./release_android.ps1 -Track internal -Live -VersionName 1.25.0-beta.1 -NotesDir distribution/whatsnew-beta
#                                                    # the beta: Live layers and Effects switched on
#                                                    # (ADR 0064). Refused for the production track.
#
# Release notes: every distribution/whatsnew/whatsnew-<language> file (Play language codes,
# ≤500 chars each). A translation committed before the English file is refused as stale.
param(
  [string]$Track = "production",
  [string]$VersionName,                                   # default: keep pubspec's current versionName
  [string]$NotesDir = "distribution/whatsnew",           # whatsnew-<Play language> files
  [string]$NotesFile,                                     # override: one file, en-US only
  [switch]$SkipGates,
  [switch]$DryRun,
  [switch]$Live                                           # the beta build: Live layers and Effects on
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$pubspec = "$root\app\pubspec.yaml"
$keyFile = "$root\app\android\play-service-account.json"
$aab = "$root\app\build\app\outputs\bundle\release\app-release.aab"

function Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Fail($msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }

# ---- Preflight -------------------------------------------------------------
Step "Preflight"
$dirty = git -C $root status --porcelain
if ($dirty) { Fail "working tree is not clean — commit or stash first:`n$dirty" }
# A build with Live layers writes .mkpx v11, which every build without the switch refuses (ADR
# 0065). It must never reach the production track; and a beta carries a name that says so.
if ($Live -and $Track -eq "production") { Fail "-Live is a beta build: it cannot go to the production track" }
$branch = git -C $root rev-parse --abbrev-ref HEAD
if ($branch -ne "main") { Fail "releases are cut from main (current branch: $branch)" }
if (-not (Test-Path $keyFile) -and -not $DryRun) {
  Fail "service-account key missing: $keyFile`nOne-time setup: docs/play-release.md"
}

# Release notes: a translation last committed before whatsnew-en-US was not updated for this
# release — refuse rather than ship last release's notes in that language.
if (-not $NotesFile) {
  $en = "$root\$NotesDir\whatsnew-en-US"
  if (-not (Test-Path $en)) { Fail "release notes missing: $NotesDir/whatsnew-en-US" }
  $enTime = [long](git -C $root log -1 --format=%ct -- "$NotesDir/whatsnew-en-US")
  $stale = Get-ChildItem "$root\$NotesDir" -Filter "whatsnew-*" | Where-Object {
    $_.Name -ne "whatsnew-en-US" -and
    [long](git -C $root log -1 --format=%ct -- "$NotesDir/$($_.Name)") -lt $enTime
  }
  if ($stale) {
    Fail "release notes older than whatsnew-en-US (update them in the same commit): $($stale.Name -join ', ')"
  }
}

# Current version from pubspec ("version: 1.0.1+3").
$verLine = (Get-Content $pubspec) -match '^version:' | Select-Object -First 1
if ($verLine -notmatch '^version:\s*(\S+)\+(\d+)\s*$') { Fail "cannot parse '$verLine' in app/pubspec.yaml" }
$curName = $Matches[1]; $curCode = [int]$Matches[2]
$name = if ($VersionName) { $VersionName } else { $curName }
# Checked on the name actually released: after a beta, pubspec holds the beta's name, and a
# production release must be given its own (-VersionName 1.25.0).
if ($Live -and $name -notmatch 'beta') { Fail "-Live needs a beta version name, e.g. -VersionName 1.25.0-beta.1" }
if (-not $Live -and $name -match 'beta') { Fail "'$name' is a beta name: pass -VersionName for a regular release, or -Live for a beta" }

# ---- Gates -----------------------------------------------------------------
if ($SkipGates) {
  Write-Host "    (gates skipped)" -ForegroundColor Yellow
} else {
  Step "Gate: cargo test"
  cargo test
  if ($LASTEXITCODE -ne 0) { Fail "cargo test failed" }
  Push-Location "$root\app"
  # The localization classes are generated from lib/l10n/*.arb and git-ignored; analyze does not
  # regenerate them, so do it here or a stale copy would be analyzed and tested.
  Step "Gate: flutter gen-l10n"
  flutter gen-l10n
  if ($LASTEXITCODE -ne 0) { Pop-Location; Fail "flutter gen-l10n failed" }
  Step "Gate: flutter analyze"
  # Infos are non-fatal: they're kept at zero in dev (see `flutter analyze --fatal-infos`), but a
  # stray info (e.g. a new deprecation after a Flutter upgrade) shouldn't block a release —
  # errors and warnings still do.
  flutter analyze --no-fatal-infos
  if ($LASTEXITCODE -ne 0) { Pop-Location; Fail "flutter analyze failed" }
  Step "Gate: flutter test"
  flutter test
  if ($LASTEXITCODE -ne 0) { Pop-Location; Fail "flutter test failed" }
  Pop-Location
  # The editor's own screens in all eight languages, against the real engine (app/test_engine,
  # docs/i18n/TESTING.md). It loads the release engine DLL, so build that first. About 35 min.
  Step "Gate: the editor in every language (flutter test test_engine, about 35 min)"
  cargo build -p makapix-ffi --release
  if ($LASTEXITCODE -ne 0) { Fail "engine DLL build failed" }
  Push-Location "$root\app"
  flutter test test_engine
  if ($LASTEXITCODE -ne 0) { Pop-Location; Fail "flutter test test_engine failed" }
  Pop-Location
}

# ---- Next versionCode from Play --------------------------------------------
Step "Next versionCode"
if ((Test-Path $keyFile)) {
  $code = python "$root\tools\play_publish.py" next-code
  if ($LASTEXITCODE -ne 0) { Fail "could not query Play for the next versionCode" }
  $code = [int]$code
} else {
  $code = $curCode + 1   # DryRun without a key: best guess from pubspec
  Write-Host "    (no key — guessing pubspec+1; the real run queries Play)" -ForegroundColor Yellow
}
Write-Host "    releasing as $name+$code (was $curName+$curCode)"

if ($DryRun) {
  Step "DryRun — stopping before any changes"
  Write-Host "Would: write 'version: $name+$code' to app/pubspec.yaml"
  $liveWould = if ($Live) { " -Live" } else { "" }
  Write-Host "Would: ./build_android.ps1 -Bundle$liveWould   (prod backend — the default)"
  $notesFrom = if ($NotesFile) { $NotesFile } else { "$NotesDir (every whatsnew-*)" }
  Write-Host "Would: upload $aab to '$Track' with notes from $notesFrom"
  Write-Host "Would: commit + tag v$name+$code + push origin main --follow-tags"
  return
}

# ---- Version bump + build ---------------------------------------------------
Step "Writing version: $name+$code"
(Get-Content $pubspec) -replace '^version:\s*\S+\s*$', "version: $name+$code" | Set-Content $pubspec -Encoding utf8

Step "Building signed prod AAB"
& "$root\build_android.ps1" -Bundle -Live:$Live
if ($LASTEXITCODE -ne 0) { Fail "AAB build failed (pubspec already bumped — fix and rerun)" }

# ---- Upload -----------------------------------------------------------------
Step "Publishing to Play ($Track)"
$notesArg = if ($NotesFile) { @("--notes-file", "$root\$NotesFile") } else { @("--notes-dir", "$root\$NotesDir") }
python "$root\tools\play_publish.py" publish --aab $aab --track $Track --release-name "$name ($code)" @notesArg
if ($LASTEXITCODE -ne 0) { Fail "upload failed (pubspec already bumped — fix and rerun; versionCode is re-queried)" }

# ---- Epilogue: commit, tag, push ---------------------------------------------
Step "Committing + tagging v$name+$code"
git -C $root add app/pubspec.yaml
git -C $root commit -m "chore(release): $name+$code to Play $Track"
if ($LASTEXITCODE -ne 0) { Fail "commit failed" }
git -C $root tag -a "v$name+$code" -m "Play $Track release $name ($code)"
if ($LASTEXITCODE -ne 0) { Fail "tag failed" }
git -C $root push origin main --follow-tags
if ($LASTEXITCODE -ne 0) { Fail "push failed (release IS live on Play; push manually)" }

Step "Done: $name ($code) is rolling out to '$Track'"
