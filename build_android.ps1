# Build the Makapix Android APK: cross-compile the Rust engine to .so for Android ABIs,
# bundle into jniLibs, and build a release APK.
#
# Prereqs (one-time):
#   rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
#   cargo install cargo-ndk
#   Android SDK + NDK installed (Android Studio or sdkmanager)
#
# Usage:  ./build_android.ps1            (build APK, prod back end — the default everywhere)
#         ./build_android.ps1 -Install   (build APK, then install to a USB-connected phone)
#         ./build_android.ps1 -Dev       (point the app at the development back end)
#         ./build_android.ps1 -Live      (turn on Live layers and Effects, unreleased: ADR 0064;
#                                         with -Bundle it makes the beta's bundle, which
#                                         release_android.ps1 keeps off the production track)
#         ./build_android.ps1 -Bundle    (build a signed .aab for Play upload instead of an APK)
#         ./build_android.ps1 -ScalingLab (developer APK: adds the scaling lab to Club Settings;
#                                         never applied to a -Bundle)
param([switch]$Install, [switch]$Dev, [switch]$Bundle, [switch]$ScalingLab, [switch]$Live)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot

# Locate the NDK (newest installed under the SDK).
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { "$env:LOCALAPPDATA\Android\Sdk" }
$ndkDir = Get-ChildItem "$sdk\ndk" -Directory | Sort-Object Name -Descending | Select-Object -First 1
if (-not $ndkDir) { throw "No NDK found under $sdk\ndk. Install it via Android Studio > SDK Manager > SDK Tools > NDK." }
$env:ANDROID_NDK_HOME = $ndkDir.FullName
Write-Host "==> Using NDK: $($env:ANDROID_NDK_HOME)" -ForegroundColor Cyan

# x86_64 is included because `flutter build apk` ships x86_64 Flutter libs by default; without a
# matching engine .so, x86_64 devices (BlueStacks, emulators, Intel Chromebooks) install the x86_64
# ABI and dlopen fails at runtime.
Write-Host "==> Cross-compiling engine to Android (.so) for arm64-v8a + armeabi-v7a + x86_64..." -ForegroundColor Cyan
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o "$root\app\android\app\src\main\jniLibs" build -p makapix-ffi --release
if ($LASTEXITCODE -ne 0) { exit 1 }

# CLUB_ENV selects the back end (club_config.dart); default `prod` (makapix.club) so no build
# points at the dev server by accident — `-Dev` opts in to development.makapix.club.
$clubEnv = if ($Dev) { "dev" } else { "prod" }

# Push notifications (docs/push-notifications.md): Firebase is started from Dart with four values
# passed as --dart-define. They are read here from the git-ignored google-services.json (the file
# is only a source of values: the Google Services Gradle plugin is not applied). Without the file
# the app builds and runs the same, with push switched off.
$fcmDefines = @()
$gsPath = "$root\app\android\app\google-services.json"
if (Test-Path $gsPath) {
  $gs = Get-Content $gsPath -Raw | ConvertFrom-Json
  $client = $gs.client | Where-Object { $_.client_info.android_client_info.package_name -eq "club.makapix.app" } | Select-Object -First 1
  if ($client) {
    $fcmDefines = @(
      "--dart-define=FCM_API_KEY=$($client.api_key[0].current_key)",
      "--dart-define=FCM_APP_ID=$($client.client_info.mobilesdk_app_id)",
      "--dart-define=FCM_SENDER_ID=$($gs.project_info.project_number)",
      "--dart-define=FCM_PROJECT_ID=$($gs.project_info.project_id)"
    )
    Write-Host "==> Push notifications: on (Firebase project $($gs.project_info.project_id))" -ForegroundColor Cyan
  }
}
if ($fcmDefines.Count -eq 0) {
  Write-Host "==> Push notifications: OFF in this build (no club.makapix.app entry in app\android\app\google-services.json)" -ForegroundColor Yellow
}

if ($Bundle) {
  # Signed Android App Bundle for the Play Store (release signing comes from app/android/key.properties).
  # -Live makes the beta's bundle (Live layers and Effects on, ADR 0064). Such a build writes
  # .mkpx v11, which a build without the switch refuses (ADR 0065): testing tracks only.
  $liveBundleDefine = if ($Live) { "--dart-define=LIVE_LAYERS=true" } else { $null }
  $liveNote = if ($Live) { ", LIVE LAYERS ON: a beta, never for production" } else { "" }
  Write-Host "==> Building release AAB (CLUB_ENV=$clubEnv$liveNote)..." -ForegroundColor Cyan
  Push-Location "$root\app"
  flutter build appbundle --release --dart-define=CLUB_ENV=$clubEnv $liveBundleDefine @fcmDefines
  Pop-Location
  if ($LASTEXITCODE -ne 0) { exit 1 }

  $aab = "$root\app\build\app\outputs\bundle\release\app-release.aab"
  Write-Host "==> AAB ready: $aab" -ForegroundColor Green
  if ($Install) { Write-Host "    (-Install is ignored for -Bundle; an .aab is uploaded to Play, not adb-installed.)" -ForegroundColor Yellow }
  return
}

Write-Host "==> Building release APK (CLUB_ENV=$clubEnv)..." -ForegroundColor Cyan
Push-Location "$root\app"
$labDefine = if ($ScalingLab) { "--dart-define=SCALING_LAB=true" } else { $null }
# -Live turns on Live layers and Effects (ADR 0064), unreleased work.
$liveDefine = if ($Live) { "--dart-define=LIVE_LAYERS=true" } else { $null }
flutter build apk --release --dart-define=CLUB_ENV=$clubEnv $labDefine $liveDefine @fcmDefines
Pop-Location
if ($LASTEXITCODE -ne 0) { exit 1 }

$apk = "$root\app\build\app\outputs\flutter-apk\app-release.apk"
Write-Host "==> APK ready: $apk" -ForegroundColor Green

if ($Install) {
  $adb = "$sdk\platform-tools\adb.exe"
  Write-Host "==> Installing to connected device..." -ForegroundColor Cyan
  & $adb install -r $apk
}
