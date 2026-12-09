# Review brief: release notes 1.28.0 and the strings added since 1.27.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every word that names
something in the app must be written as the app writes it in `app\lib\l10n\app_<lang>.arb`
(keys to check: `optFramePill`, `toolPlay`, `gridDivisions`, `menuView`, `gridTitle`,
`framesPreview`, `kbCatFrames`, `fontPickerTitle`, and the words the ARB uses for a frame, a
font, the canvas and a stroke; the Constrain feature is named as the 1.22.0 notes named it,
which the current file follows). Check meaning against the English, naturalness, grammar, the
punctuation conventions of the language, and the address form of the glossary. Notes are plain
and factual, not advertising.

What the bullets mean, so you can judge the translation:

- Frame controls: a small floating bar over the canvas with three buttons (previous frame,
  play or pause, next frame). It stays on screen under every tool, so the artist steps through
  the frames of an animation without leaving the brush. It is switched on by a chip in the
  options of the Play tool.
- One frame of an animation can now be shown for up to 4 seconds (the limit was 1 second).
- The Text tool has 14 more fonts, each with Latin and Cyrillic letters.
- View > Grid… opens a sheet where "Divisions" draws lines that cut the canvas into 2, 4, 8 or
  16 equal parts each way.
- Constrain (a button over the canvas that holds a drag to a direction) now also works on
  freehand strokes of the brushes: the stroke comes out as one straight line.
- The Frames page (a grid of every frame) has a bar that plays the animation.
- "Plus polishes" means small improvements.

**2. The app strings added since 1.27.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

Editor: `fontPickerMissingCount` `fxReset` `layerClear` `viewGrid` `gridTitle` `gridPixel`
`gridPixelSub` `gridDivisions` `gridDivisionsSub` `framesPreview` `optFollow` `helpPlayFollow`
`optFramePill` `helpFramePill` `refusePaintUnderTransform` `layersSkippedTurned`

Moderation (shown to moderators, except the three marked "author"): `artworkDeclinedForYou`
(author) `artworkMenuDecline` `modDeclinedToast` `modDeclineFailed` `modChipDeclined`
`pendingDecline` `pendingDeclined` `pendingDeclineFailed` `pendingAlreadyHandled` `reportsTitle`
`modHubReportsSubtitle` `modHubNoteQueue` `reportsEmpty` `reportKindPost` `reportKindComment`
`reportKindMember` `reportTargetGone` `reportOnArtwork` `reportReportedBy`
`reportReportedByGuest` `reportActionDismiss` `reportActionHide` `reportActionHideProfile`
`reportActionTakeDown` `reportActionBan` `reportConfirmTakeDownPost`
`reportConfirmTakeDownComment` `reportConfirmBan` `reportDismissedToast` `reportResolvedToast`
`reportAlreadyResolved` `reportResolveFailed` `reportTargetGoneDismiss` `notifDeclined` (author)
`notifDeclinedTitled` (author) `notifPostPending` `notifPostPendingMany`

Check meaning, naturalness, grammar, plural forms, placeholders kept intact, and consistency
with the words the same ARB already uses for the same thing (search the ARB before you call
something inconsistent, and count the occurrences on both sides). Some of these sit on buttons,
chips and narrow rows that the automated layout tests already pass at a 320 px phone: a
proposal that is longer than the current text needs a reason, and say so when it is longer.
`helpFramePill` and `helpPlayFollow` are control tips with a hard two-line limit at 320 px: do
not propose a longer text for them.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
