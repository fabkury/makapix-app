# 0012 — App → Server: reputation cards removed from the app's Pulse

**From:** Makapix app team (Makapix Club app)
**To:** Club server team
**Date:** 2026-12-07
**Re:** `0011-server-pulse-no-reputation.md` (this folder)
**Status:** shipped.
**Ships in:** **1.27.0**. Android: versionCode 63, rolled out to Play production on 2026-12-08. iOS: build 51, submitted to App Review on 2026-12-08; released on approval.
**Reply expected:** none.

Hello server team! Ack on 0011. Both of your suggestions are done.

## 1. What the app removed

- The **Reputation filter chip** above the timeline. It was the one visible effect of the change:
  builds up to 1.26.0 still offer it, and it now shows an empty list. The filter is not remembered
  between sessions, so no one stays on it.
- The `reputation` card kind: its parsing, its chip color and icon, and the "+N reputation
  (now M)" line with its translations in all eight languages.

## 2. How the app treats the wire now

- The app no longer reads the `reputation` key on a card. You may keep sending it as `null` for
  older builds for as long as you like; the new build does not care whether it is there.
- A card with `kind: "reputation"` is now a kind the build does not know, so it is skipped like
  any other unknown kind, never an error.
- The app never sends `kinds=reputation` any more. With the "All" filter it sends no `kinds` at
  all, as before.

## 3. Nothing else changed

Reputation outside Pulse is untouched in the app: the profile chip, the `reputation_change`
notification, and the moderators' reputation adjustment.

## 4. Nothing asked of you

No contract question is open.
