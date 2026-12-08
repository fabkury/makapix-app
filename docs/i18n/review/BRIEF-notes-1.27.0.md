# Review brief: release notes 1.27.0 and the strings added since 1.26.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every word that names
something in the app must be written as the app writes it in `app\lib\l10n\app_<lang>.arb`
(keys to check: `frameHide`, `framesHideSub`, `palettePresets`, and the words the ARB uses for a
frame, an animation and a palette). Check meaning against the English, naturalness, grammar, the
punctuation conventions of the language, and the address form of the glossary. Notes are plain
and factual, not advertising.

What the bullets mean, so you can judge the translation: a frame of an animated drawing can now
be hidden (from the Frames page or a frame's menu). A hidden frame stays in the drawing and in
the frame roll, but playback, the exported GIF or WebP and a post leave it out. The Palettes page
offers eleven more bundled preset palettes (ten from Lospec and the MARD bead colors), each card
naming its author. "Plus fixes" means bug fixes.

**2. The app strings added since 1.26.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

`frameHide` `frameShow` `frameHiddenTag` `framesHide` `framesHideSub` `framesShow`
`framesNoneHidden` `framesAllHidden` `framesHiddenCount` `framesShownCount`
`refuseHideAllFrames` `refuseDeleteLastShownFrame` `historyOpFrameVisibility`
`cmdToggleFrameHidden` `publishHiddenFrames` `palettePresetBy` `palettePresetNesHardware`

(`helpSelectLayer` was reviewed already: do not report on it.)

Check meaning, naturalness, grammar, plural forms, placeholders kept intact, and consistency
with the words the same ARB already uses for the same thing (search the ARB before you call
something inconsistent, and count the occurrences on both sides). Some of these sit on buttons,
chips and narrow rows that the automated layout tests already pass at a 320 px phone: a
proposal that is longer than the current text needs a reason, and say so when it is longer.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
