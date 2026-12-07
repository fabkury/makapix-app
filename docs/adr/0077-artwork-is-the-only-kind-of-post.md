# An artwork is the only kind of post; playlists are not built

**Decided and implemented 2026-12-07** (the user's decision, stated that day; the guard's shape
was settled in one question round). Club only, Dart only: `Post.isArtwork`,
`Post.artworksFromJson`, `Post.pageFromJson` (`app/lib/club/models/post.dart`), the parse sites
listed under "What", and the notice in `app/lib/club/ui/artwork_detail_page.dart`. No engine
change, no server change.

**Status: in force until further notice.** Only the user reopens it.

## The decision

Makapix Club was designed for two kinds of post: the **artwork** (a regular post) and the
**playlist** (a post that lists artworks). The playlist was never finished. The server removed
what it had of it on 2026-12-02 (`messages/0016-playlists-removed/`): `/v1/playlist` is gone,
no playlist post ever existed, and the `kind` field of a post is always `"artwork"`. The app
never built any of it.

**Playlists are decided against until further notice, on the server and in the app.** This is
a decision, not a backlog item:

- Do not design, build, or sketch playlist features, and do not leave hooks "for when
  playlists arrive".
- Do not ask about playlist posts when scoping other Club work. A post is an artwork.
- Do not use the word in UI text or new docs, except to point at this decision.

## The guard

The server keeps the `kind` column, so a later server could send a post of another kind to an
app released today. An install in the field must not break on that, so the app keeps one
guard, and the guard is about **any kind the app does not know**, not about playlists:

- **`Post.isArtwork`** is `kind == "artwork"`. A payload without `kind` counts as an artwork.
- **No list holds a post that is not an artwork.** Every list of posts is parsed through
  `Post.artworksFromJson` or `Post.pageFromJson`, which leave such posts out: the feeds, the
  hashtag and profile feeds, the Reacted tab, search, a post's Remixes, "Remixes of my works",
  the moderation queue, a profile's highlights, and Pulse cards. A Parent slot whose post is of
  another kind is shown as an unavailable slot; a Pulse comment on one is dropped.
- **The post page shows a notice** ("This post can't be shown in this version of the app.")
  when a post of another kind is reached directly, by a link or a notification. No menu, no
  reactions, no comments, no view counted, nothing sent to a player.

So an old app never shows such a post, and says so plainly when sent straight to one.

Before this ADR the app tested `kind == "playlist"` by name (`Post.isPlaylist`): a small badge
on feed tiles, and menus that left playlist posts out. That let such a post into every list,
opened it as an artwork page with no art, and did nothing for a kind with another name. It is
replaced, and the badge is gone.

## Rules for new code

- A new place that parses posts from the server uses `Post.artworksFromJson` or
  `Post.pageFromJson`. A single post parsed with `Post.fromJson` is checked with `isArtwork`
  before it is shown or put in a list.
- Code that holds a `Post` from a list may assume it is an artwork. Do not add per-feature
  `kind` checks.
- Do not compare `kind` with any string other than through `isArtwork`.

## Known limit

A page that the guard empties still carries its cursor, and a feed whose first page comes out
empty shows its empty state until more is loaded. This needs a server that sends whole pages
of unknown posts to an old app; it is accepted.

## What reopening would take

A decision by the user, a server contract for the new kind in `messages/`, and a new ADR that
supersedes this one. The guard stays whatever is decided: it is what lets the apps already
installed live through the change.

## Tests

`app/test/post_kind_guard_test.dart` (the parse sites), and one case in
`app/test/artwork_detail_layout_test.dart` (the notice, and no view counted).
