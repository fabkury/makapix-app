# International member text: app review (2026-12-18)

**Why:** the server team's `messages/0022-international-text/0001-server-…` (a cap of 4 consecutive
combining marks; server limits count code points) and the owner's request to review the whole app for
international text handling. Right-to-left scripts are out of scope, as on the website.

**User decisions (2026-12-18):** a full review, not only the contract change; no check on the phone for
combining marks while a member types (the server decides: Dart has no NFC normalization, so a phone
check could be stricter than the server).

**Method:** a read-only audit of every place `app/lib/club/` shows member text (handles, titles,
descriptions, comments, bios, taglines, hashtags, player names), each finding checked against the code
before fixing; then a screen sweep with the server team's worst-case text
(`app/test/l10n/sweep_member_text_test.dart`).

## Three Flutter facts behind the findings

- A `Text` does not clip glyphs that leave its line boxes (stacked marks, tall fallback scripts). It
  clips to its box only when it overflowed and was ellipsized, faded or clipped.
- An `AppBar` clips its toolbar and gives the title one line with an ellipsis; a `Chip` label is one
  line with a fade. Both are safe.
- A `TextField`'s `maxLength` counts grapheme clusters, the server counts code points: a title of 128
  emoji sequences passed the field and was refused by the server.

## Found and fixed

| # | Class | Where | Fix |
|---|---|---|---|
| 1 | contract | handle refusals | `too_many_marks` → `handleTooManyMarks` in eight languages (`handleReasonMessage`, used by both the `handle_invalid` error and the availability check). |
| 2 | stacked marks | every screen | Every JSON answer of the API client, and each SSE notification, has its runs of combining marks cut to 4 (`capMarksDeep`, `member_text.dart`): text stored before the server's cap (~29 marks on a letter) no longer paints over neighbors. Ids, sqids and URLs are ASCII and never change. |
| 3 | stacked marks | Player Bar | Clipped to its own box (what is left after #2: up to 4 marks), which has room to spare around its two lines. Nowhere else: the server team found that clipping a tight box cuts legitimate Thai and Vietnamese marks (`0002` §2); the feed's 24 px info bar was clipped in a first pass and no longer is. |
| 4 | code unit | avatar placeholder (`HandleAvatar`, Account page) | `handle[0]` was half of `𝓟`; now the first grapheme cluster (`handleInitial`). |
| 5 | code unit | title, description, comment, bio, tagline, onboarding bio, report notes, player name, reputation reason | Grapheme `maxLength` → `CodePointLimitFormatter` + a code-point counter. It waits for an input method to finish composing, cuts only between grapheme clusters, and lets text already over the cap shrink. |
| 6 | code unit | moderator hashtag length, reputation-reason minimum | `.length` → `.runes.length` (the server's Python `len` counts code points). |
| 7 | code unit | @-mention autocomplete and mention serialization | Walked UTF-16 units, so a handle with letters outside the BMP never autocompleted and the 32 counted units; now whole code points (`codePointBefore` / `codePointAt`). |
| 8 | code unit | server error prose cut at 300 | Cut between grapheme clusters. |
| 9 | overflow | comment author handle; "Replying to {handle}"; a moderator-tag hashtag on the artwork page | Unbounded in a `Row`: now `Flexible`/`Expanded` with an ellipsis (the comments overflowed by 105–212 px with a 32-character handle). |
| 10 | write-back | Edit Profile | After a save the page showed what was typed; it now shows the bio and tagline the server stored (the server trims extra marks). Publish, Edit details, comments, onboarding and player rename already re-read the server's copy. |
| 11 | file names | Share | `sanitizeShareFilename` turned every non-ASCII title into "makapix"; letters of every script now survive. |
| 12 | file names | Share, Download | No byte cap: 128 CJK characters are 384 UTF-8 bytes, over the 255-byte name limit. Now at most 120 bytes, cut between grapheme clusters. |

Tests: `app/test/member_text_test.dart` (units) and the member-text sweep (twelve screens × five
sizes; it fails with 9 overflows when fix #9 is reverted).

## Checked and fine

- Long unbroken words and URLs in descriptions, bios and comments wrap at the box edge (Flutter breaks
  a word that does not fit); single-line handles and titles in lists, tiles and app bars ellipsize.
- No `StrutStyle`/`forceStrutHeight` on member text; no brand font (the platform default, so the
  platform's fallback chain applies).

## Known limits, not fixed

- **Line height.** The Material 2021 typography gives every style a fixed `height` (1.27–1.50), and
  three member-text spots set 1.25–1.3 (Pulse sentence and comment preview, Live-on-players line).
  Scripts with tall fallback glyphs (Thai, Devanagari, Myanmar) draw past the line box; that is only
  cut where the text was ellipsized. To be checked on devices.
- **Han unification.** No member `Text` sets `locale`, so shared Chinese/Japanese characters take the
  UI language's glyph forms. The app cannot know a title's language.
- **Bidi isolation.** Handles and titles inside translated sentences are not wrapped in U+2068/U+2069;
  matters only for right-to-left text, which is out of scope.
- **Placeholders.** `live_on_players.dart` substitutes private-use code points U+E000–E002; text that
  itself contains them would be substituted. Very unlikely.
- **Markup length.** Description and comment limits are checked on the text the member sees; the
  `<@sqid>` markup sent for a mention is a few characters longer than the `@handle` it replaces.
