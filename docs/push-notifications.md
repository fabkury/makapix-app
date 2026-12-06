# Push notifications: setup and how the builds get their Firebase values

OS push notifications reach the app through Firebase Cloud Messaging on Android and iOS (APNs
behind it on iOS). The contract with the server is the thread
[`messages/0018-live-updates-push/`](../messages/0018-live-updates-push/); the decision record
is [ADR 0062](adr/0062-live-hints-and-os-push.md). This page is the practical part: what the
owner sets up once, and where each build finds its values.

## How it is wired

Firebase is started **from Dart**, with four values given to the build as `--dart-define`s:

| Define | Android: from `google-services.json` | iOS: from `GoogleService-Info.plist` |
|---|---|---|
| `FCM_API_KEY` | `client[].api_key[0].current_key` | `API_KEY` |
| `FCM_APP_ID` | `client[].client_info.mobilesdk_app_id` | `GOOGLE_APP_ID` |
| `FCM_SENDER_ID` | `project_info.project_number` | `GCM_SENDER_ID` |
| `FCM_PROJECT_ID` | `project_info.project_id` | `PROJECT_ID` |

(`client[]` is the entry whose `package_name` is `club.makapix.app`.)

Neither file is compiled into the app, and the Google Services Gradle plugin is not applied.
The reason is that this repository is public and the files are not in it: a checkout without
them must still build and run. It does, with push switched off
(`PushConfig.isConfigured` in `app/lib/club/push/push_messaging_firebase.dart`). Windows
builds never have push.

Firebase is a third party, and the app starts it only for people who use push: at launch
only on an install that has a token registered for a member (`PushUseMemory`), otherwise
when a member is signed in on the Club. Someone who only draws or never signs in never
contacts it. Only Firebase Messaging is linked; there is no analytics.

- **Android** — `build_android.ps1` (and so `release_android.ps1`) reads the git-ignored
  `app/android/app/google-services.json` and passes the four defines. It prints
  `Push notifications: on (Firebase project …)` or, in yellow, `OFF in this build`. **Read that
  line before a release.**
- **iOS** — `codemagic.yaml` passes `$FCM_IOS_API_KEY`, `$FCM_IOS_APP_ID`, `$FCM_SENDER_ID` and
  `$FCM_PROJECT_ID` from the `makapix_ios` variable group. Absent variables mean a build
  without push, not a failed build.

## One-time setup (owner)

Firebase console, project `makapix-club`:

1. Register the Android app `club.makapix.app` and download `google-services.json` to
   `app/android/app/`. (Done: the file on the development machine already has this entry.
   The project also had an Android app under the pre-rename id `club.makapix.editor`; it was
   removed on 2026-12-06.)
2. Register the iOS app `club.makapix.app` and download `GoogleService-Info.plist`. The file
   itself is not needed anywhere; copy its four values (table above) into the Codemagic
   `makapix_ios` group as `FCM_IOS_API_KEY`, `FCM_IOS_APP_ID`, `FCM_SENDER_ID`,
   `FCM_PROJECT_ID`.
3. Project settings → Cloud Messaging → upload the **APNs authentication key** (`.p8`, with
   its Key ID and the Team ID).

Apple Developer portal:

4. Identifiers → `club.makapix.app` → enable **Push Notifications**. Changing a capability
   invalidates the existing App Store provisioning profile; the next Codemagic build makes a
   new one (`app-store-connect fetch-signing-files … --create`). If that build fails at
   signing, delete the invalid profile in the portal and run it again.

Stores:

5. Play Console → App content → Data safety, and App Store Connect → App Privacy: a push
   token is a **device identifier**, collected for **app functionality**, **linked to the
   account**. The device model and OS version, which ride on every request in the Club
   User-Agent, are declared as **diagnostics** (Play: App info and performance → Diagnostics;
   App Store: Other Diagnostic Data), for app functionality and analytics, linked to the
   account. (Both done 2026-12-06; the answers are in message 0010 of the thread.)

## What is in the repository for it

- `app/ios/Runner/Runner.entitlements` — `aps-environment` (the file says `development`;
  signing with the App Store profile makes it `production`).
- iOS deployment target **15.0** (`Podfile`, `project.pbxproj`): `firebase_messaging` 17
  requires it. It was 13.0.
- `app/android/.../PushChannels.kt` and `res/values*/strings.xml` — the five Android
  notification channels, whose ids are the server's push categories, named in the app's eight
  languages. `res/drawable/ic_stat_notify.xml` is the status-bar icon.
- The unread badge: a hand-written `club.makapix.app/badge` channel in `AppDelegate.swift`
  and `MainActivity.kt`.

## Checking a build on a device

Nothing below can be checked by the automated tests, which run without Firebase:

1. Sign in; `POST /v1/me/push-tokens` should answer 204 (`adb logcat` shows a `[push]` line
   only when something failed).
2. Settings → Notifications: the "turned off on this device" notice with **Turn on**, then
   the system prompt; the switches save.
3. With the app in the background, have another account react to an artwork: the notification
   arrives in the right channel, and a tap opens the artwork and marks the inbox item read.
4. With the app in the foreground, the same action shows no OS notification (the bell updates
   from the stream).
5. Sign out; a further action must not notify this device.
6. iOS only: the badge number on the icon follows the unread count and clears when the
   Notifications page is opened; a tap that cold-starts the app lands on the artwork.
