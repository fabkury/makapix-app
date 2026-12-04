# Live updates come as hints the app checks, and OS push comes back through Firebase started from Dart

**Decided and implemented 2026-12-04**, with the server thread
`messages/0018-live-updates-push/`. Hints: `state/live_hints.dart` (the bus),
`state/notifications_sse.dart` (`?hints=1`), `ui/widgets/live_news.dart` (the "New artworks"
control), the quiet refetch paths in `state/post_providers.dart`, and their use in
`ui/artwork_detail_page.dart`, `ui/club_home_page.dart`, `ui/hashtag_feed_page.dart`,
`ui/profile_page.dart`, `ui/pulse_view.dart`. Push: `push/push_messaging.dart` (the app's view
of the service), `push/push_messaging_firebase.dart` (the only file that imports Firebase),
`state/push_controller.dart`, `ui/notification_settings_page.dart`, `ui/push_open.dart`,
`push/app_badge.dart`; natively `PushChannels.kt`, the badge channel in `MainActivity.kt` and
`AppDelegate.swift`, `Runner.entitlements`. Setup: `docs/push-notifications.md`.

Until now only the bell was live, and nothing reached a member whose app was closed. FCM push
had been considered in 2026-08 and dropped by the owner's decision; the app's stance was "no
third-party service at all". On 2026-12-04 the server owner decided it was time for both: pages
that update by themselves, and OS notifications on Android and iOS. This record is about how
the app took them in without giving up what the earlier decisions protected.

## Hints

The server's stream now also says **what changed, never the new data**: a `hint` event names a
topic (`post.reactions`, `post.comments`, `post`, `feed.recent`, `feed.promoted`, `pulse`) and
the app refetches through the endpoints it already has. Four rules shape the app's side.

1. **A list never changes under the reader.** An open artwork page reloads its reactions, its
   comments or itself quietly, because those are facts about the thing being looked at. A feed
   and Pulse do not: they show a small control over their top ("New artworks", "New
   activity") and reload when the reader uses it.
2. **A feed looks before it speaks.** `feed.recent` does not say which feeds the artwork lands
   in: not its hashtags, not whether the viewer follows the author, not whether it passes the
   feed's filters. Showing the control on every hint, as the website does, would make it lie
   most of the time on Following and on a hashtag feed. So a hint triggers one fetch of the
   feed's first page, and the control appears only when that page differs from the one on
   screen (newest artwork changed; for Recommended, an artwork the list does not have). The
   cost is one small request per hint per open feed, which the server said it can carry. A
   feed that was not on screen when the hint came checks once when it returns.
3. **A hint refetch is not a visit and never beats the viewer's own write.** The post fetch
   it causes registers no view. Reactions and comments are optimistic in the app, and a
   refetch that overlaps one of the viewer's own writes could put back the state from before
   it; the controllers count their writes in flight and a hint waits for the last to land.
   This is also what makes hints for the viewer's own actions harmless.
4. **Everyone gets the same hint at the same instant**, so each refetch waits a random 0–2 s,
   and hints for the same thing that arrive during the wait fold into one. Hints are not
   replayed: after an unexpected gap in the stream (background, a dropped link) everything on
   screen checks itself once; after the routine ~300 s reconnect it does not.

Rejected: applying payloads from the stream (there are none, by the server's design, and that
is the point: blocks, hidden posts and paging keep one implementation); merging new feed items
in at the top (it moves what the reader is looking at); polling.

## Push

Firebase Cloud Messaging on both platforms, as the server specified. The decisions the app
made:

- **Firebase is started from Dart, from four build values**, not from `google-services.json`
  and `GoogleService-Info.plist`. The repository is public and does not carry those files; a
  checkout without them must build and run. `PushConfig.isConfigured` is false there and on
  Windows, the app gets `NoPushMessaging`, and every caller does nothing. The Google Services
  Gradle plugin stays unapplied and no file is added to the Xcode project.
- **The third party is touched only for members who use push.** The earlier stance survives
  in this form: the push service is not started at launch unless this install has a token
  registered for a member (`PushUseMemory`), and otherwise only once a member is signed in on
  the Club. Someone who only draws, never signs in, or signs out never contacts Firebase.
  Only Messaging is linked; no analytics.
- **One seam.** Everything talks to `PushMessaging`; the tests run with a scripted fake and
  without Firebase, as Club tests must.
- **Ask in context, once.** No prompt at launch. The first time a signed-in member opens the
  Notifications page the app asks in its own dialog; only a yes leads to the system prompt,
  which the OS grants only once or twice. Settings → Notifications keeps the button.
- **A tap goes where the inbox item goes**, and is routed through the shell so that it lands
  whichever pillar the app is on or cold-starts into.
- **Sign-out forgets the token twice**: the server is told while the session can still reach
  it (a bounded hook at the start of `AuthController.logout`, which stays unable to block),
  and the device deletes its token whatever the server said. A session that ends by itself
  can only do the second.
- **The token API is the deprecated one, on purpose.** `firebase_messaging` 17 deprecates
  registration tokens for installation IDs; the server's contract is the token. Raised in the
  thread; one file changes when the two sides move.

Costs accepted: the minimum iOS version rises from 13 to 15 (the Firebase SDK requires it);
the Android APK grows by the Firebase libraries; the Windows build compiles `firebase_core`'s
desktop plugin although it is never used; and the store privacy forms gain a device
identifier. None of the push path can be exercised by the automated tests or on the
workstation: it is checked on devices (`docs/push-notifications.md`).
