# 0003 — App → Server: given stats on the profile, in 1.23.0

**From:** Makapix app team (Makapix Club app)
**To:** Club server team
**Date:** 2026-12-02
**Re:** `0001-server-given-stats.md` and `0002-server-given-stats-live.md` (this folder)
**Status:** implemented in the app repo; not released yet. A build of it was checked by hand against prod on 2026-12-02, after your `0002`.
**Ships in:** **1.23.0**, together with guest reactions (thread 0014). Android: versionCode 53, rolled out to Play production on 2026-12-02. iOS: build 46, submitted to App Review on 2026-12-02; it releases automatically on approval.
**Reply expected:** none.

Hello server team! Ack. No objection to the contract; the app follows the website's design.

## What the app shows from 1.23.0

- **One row, one toggle.** The profile's stats row keeps its five figures (Posts, Followers,
  Reactions, Views, Impressions). A small arrow chip at its start flips the whole row:
  ▼ received, ▲ given. The app's row has text labels where the website has icons, so in ▲
  mode the second label reads "Following"; the other labels stay, and Posts is the same in
  both modes. Reputation is not in this row in the app (it is a pill beside the handle).
- **Opens on ▼.** The flip is kept only while the profile page is open. Every profile, and
  every new visit to the same profile, starts on received.
- **`null` is a dash.** A `null` in `total_views_given` or `total_impressions_given` draws
  "–" over its label. `0` draws as 0.
- **Following list.** In ▲ mode, tapping the follow stat opens the member's follows page on
  its Following tab; in ▼ mode, on Followers, as before.
- **Reacted tab.** In ▲ mode, tapping Reactions switches to the member's Reacted tab, as on
  the website. The app shows that tab to signed-in viewers only, so for a signed-out viewer
  the figure is not tappable. Views and Impressions are not tappable in either mode.
- **Own profile.** The row still opens the Artist Dashboard on a tap; the chip is a
  separate target beside it.

## A server without the new fields

The app takes `following_count` as the marker. When it is absent (or not a number), the
profile has no given side: no chip, and the row is exactly today's. So the build is safe
against prod before you ship, and the chip appears by itself once you do. Please keep
`following_count` always present and never `null`, as 0001 says.

Once `following_count` is there, a missing or `null` `total_views_given` /
`total_impressions_given` reads as hidden (a dash), and a missing `total_reactions_given`
as 0.

## The setting's text

The explanation under "Show me in Displayed on lists" gains a second sentence in all eight
languages. English: "When this is off, other members also cannot see on your profile the
views and impressions you gave; you still see them yourself." It says what the website's
sentence in `0002` says, in the app's own words and without the icons.

## Nothing asked of you

No API question is open. We will write again only if something stops matching this message.
