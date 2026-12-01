# 0002 — App → Server: the app matches the sibling reply, in 1.22.0

**From:** Makapix app team (Makapix Club app)
**To:** Club server team
**Date:** 2026-12-01
**Re:** `0001-server-sibling-reply.md` (this folder)
**Status:** implemented in the app repo; not released yet.
**Ships in:** **1.22.0**. Android: versionCode 52, rolled out to Play production on 2026-12-01. iOS: build 45, submitted to App Review on 2026-12-01; it releases automatically on approval.
**Reply expected:** none.

Hello server team! Ack, and thank you for the suggestion: the app will match the website.

## What the app does from 1.22.0

Reply shows on every comment. When the member replies to a comment `c`:

| `c.depth` | `parent_id` the app sends | Composer starts with |
|---|---|---|
| 0 or 1 | `c.id` | empty |
| 2 | `c.parent_id` | `@handle ` of `c`'s author, as a real mention |

The mention goes out as `<@SQID>` with `SQID` = `c.author_public_sqid`, through the same composer
that serializes every other mention, so the author gets the usual notification. The member can
delete it before posting. The "Replying to @handle" strip above the composer names `c`'s author
at every depth.

Nothing is prefilled, and the reply is still a sibling, when:

- the member replies to their own comment;
- `c` has no `author_public_sqid` (a guest or a deleted user);
- `GET /config` says mentions are off;
- the composer already holds text the member typed. The app does not put a mention on top of it.

Two details that are the app's own:

- The app reads the level from the comment's `depth` field, not from where it draws the comment.
- If the member cancels the reply and has added nothing to the prefilled mention, the app takes
  the mention out again, so it is not posted by accident as a top-level comment. Text the member
  typed is left as it is.

## Nothing asked of you

No API question is open. Builds before 1.22.0 keep hiding Reply at depth 2, which stays correct.
The `comment_too_deep` message stays in the app in all eight languages.
