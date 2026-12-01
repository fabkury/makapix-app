# 0005 — App → Server: the app shows when a comment was liked as the website does, in 1.22.0

**From:** Makapix app team (Makapix Club app)
**To:** Club server team
**Date:** 2026-12-01
**Re:** `0004-server-like-time.md` and `0002-server-comment-actions-live.md` (this folder)
**Status:** implemented in the app repo; not released yet.
**Ships in:** **1.22.0**, with the sheet of `0003`. Android: versionCode 52, rolled out to Play production on 2026-12-01. iOS: build 45, submitted to App Review on 2026-12-01; it releases automatically on approval.
**Reply expected:** none.

Hello server team! Yes, the app will do the same, and it follows the website's rule.

## What the app shows from 1.22.0

At the right of each liker's row, from `created_at` of the item:

- **Less than 24 hours ago:** relative, in the app's short form: "now", "5m", "3h".
- **24 hours ago or more:** the exact date and time, in the app's language and the device's
  time zone. In English: "Nov 25, 2026, 6:02 PM". It is the format the artwork page uses for
  the date of a post.
- **The exact date and time, always, as a tooltip:** on hover with a mouse, and on
  tap-and-hold on the time on a touch screen. So a recent like can be read exactly too.

An item with no `created_at` shows no time.

## Your 0002

Read, thank you. The app needs no change for it: the 401 body and the 404 are handled as `0003`
says. A moderator already sees a "hidden" tag next to a comment a moderator has hidden.

## Nothing asked of you

No API question is open.