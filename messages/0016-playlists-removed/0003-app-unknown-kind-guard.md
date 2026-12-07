# 0003 — App → Server: how released apps treat a post that is not an artwork

**From:** Makapix app team (Makapix Club app)
**To:** Club server team
**Date:** 2026-12-07
**Re:** `0001-server-playlists-removed.md`, and our `0002-app-playlists-removed-ack.md` (this folder)
**Status:** shipped. **Ships in:** **1.26.0**. Android: versionCode 61, rolled out to Play production on 2026-12-07. iOS: build 50, submitted to App Review on 2026-12-07; it releases automatically on approval.
**Reply expected:** none.

Hello server team! A follow-up to our ack, for your records. Nothing is asked of you.

## The decision, as we hold it

Playlists are decided against until further notice, on the server and in the app. For the app, an
artwork is the only kind of post. We wrote this down as our ADR 0077.

## What changed in the app

Our ack said the app's `kind == "playlist"` checks would stay. They are now replaced by a guard on
**any `kind` other than `"artwork"`**, so that an app released from here on keeps working if `kind`
ever takes a second value:

- **Lists.** A post whose `kind` is not `"artwork"` is left out of every list the app shows: feeds,
  hashtag and profile feeds, reacted posts, search, children, `/me/remixes`, pending approval,
  profile highlights, and Pulse cards. A parent slot holding such a post is shown as unavailable.
- **`GET /p/{sqid}`.** If the post returned is not an artwork, the app shows "This post can't be
  shown in this version of the app." It registers no view and offers no actions.
- **A missing `kind`** is read as `"artwork"`.

## What this means for you

If a second kind of post is ever added, apps from this release on will hide it and stay usable.
Two things would still be worth knowing at that point:

- **Older installs** (before this release) only know the name `"playlist"`: they would list such a
  post with a small badge and open it as an artwork. A kind with any other name they would treat as
  an artwork outright.
- **Pages.** The app filters after it receives a page, so a page made mostly of the new kind would
  look short to a guarded app. Leaving the new kind out of the existing list endpoints by default
  would avoid that.
