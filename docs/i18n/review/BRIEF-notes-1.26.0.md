# Review brief: release notes 1.26.0 and the strings added since 1.25.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every tool, option,
page and command named in the notes must be written exactly as the app writes it in
`app\lib\l10n\app_<lang>.arb` (keys to check: `toolSelect`, `optPoly`, `toolText`,
`optTextSize`, `artworkMenuCopyLink`, `notifications`, and the word the ARB uses for a palette,
for a post and for the editor). Check meaning against the English, naturalness, grammar, the
punctuation conventions of the language, and the address form of the glossary. Notes are plain
and factual, not advertising.

What the bullets mean, so you can judge the translation: the Select tool has a new mode, Poly,
beside Rect, Oval and Lasso: each tap on the canvas places one corner, and the corners together
outline a polygon-shaped selection. The Text tool has a new option, Size, a stepper from 1 to 8
that draws the bitmap font at that whole multiple of its own size. The palette row of the editor
has a new button that adds the current color to the palette (the app labels it with
`paletteAddCurrent`). The editor's menu button now carries a small badge with the count of
unread Club notifications. The three-dot menu of a post's page has a new entry, Copy link.
"Plus fixes" means bug fixes.

**2. The app strings added since 1.25.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

`artworkMenuCopyLink` `viewClubBadgeOn` `viewClubBadgeOff` `editorUnreadBadge` `optTextSize`
`postUnsupported` `refuseLiveGradient`

(`optPoly` and `tipSelectShape` were reviewed already: do not report on them.)

Check meaning, naturalness, grammar, plural forms, placeholders kept intact, and consistency
with the words the same ARB already uses for the same thing (search the ARB before you call
something inconsistent, and count the occurrences on both sides). Some of these sit on buttons,
chips and narrow rows that the automated layout tests already pass at a 320 px phone: a
proposal that is longer than the current text needs a reason, and say so when it is longer.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
