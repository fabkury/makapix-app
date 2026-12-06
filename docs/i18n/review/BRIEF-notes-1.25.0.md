# Review brief: release notes 1.25.0 and the strings added since 1.24.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every tool, option,
page and command named in the notes must be written exactly as the app writes it in
`app\lib\l10n\app_<lang>.arb` (keys to check: `notifications`, `pickColorTitle`,
`pickStyleWheel`, `pickHarmonies`, `paletteMine`, `historyTitle`, `toolUndo`, `optPixelTap`).
Check meaning against the English, naturalness, grammar, the punctuation conventions of the
language, and the address form of the glossary. Notes are plain and factual, not advertising.

What the bullets mean, so you can judge the translation: notifications are OS push
notifications; "open pages update by themselves" means a page already on screen (an artwork, a
feed) shows new reactions, comments and artworks without a manual refresh; the color picker used
to be a dialog and is now a full page; "My palettes" is a personal library of palettes kept
with the app, and a palette can be applied to an artwork (each pixel takes the nearest palette
color); holding the Undo button opens the History list of every undo step, and a tap on a row
goes back to that step; with Pixel tap on, a tap on the canvas paints exactly one pixel whatever
the brush size; every tool option now survives an app restart.

**2. The app strings added since 1.24.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

`artworkDurationSeconds` `optPixelTap` `helpPixelTap` `viewResetToolSettings`
`resetToolSettingsTitle` `resetToolSettingsBody` `resetToolSettingsConfirm`
`resetToolSettingsDone` `sheetMerge` `sheetMergeUp` `sheetMergeDown` `sheetMergeAllVisible`
`layerCopyChoose` `copyChooseIdleHint` `copyChooseSourceFrame` `copyChooseFrameFull`
`paletteMine` `paletteMineEmpty` `paletteSaveToMine` `paletteSavedToMine`
`paletteMineReplaceTitle` `paletteMineReplaceBody` `paletteMineDeleteBody` `paletteUseForNew`
`paletteStartLine` `paletteStartReset` `paletteStartBadge` `paletteApply` `paletteApplyTitle`
`paletteApplyBody` `paletteApplyDitherHelp` `paletteApplyPendingNote` `paletteApplied`
`paletteApplyShort` `pickOriginal` `pickNew` `pickShades` `pickHarmonies`
`pickHarmonyAnalogous` `pickHarmonyComplement` `pickHarmonyTriad` `pickHarmonySquare`
`pickStyleWheel` `pickStyleSquare` `feedNewArtworks` `pulseNewActivity` `artworkGone`
`notifFollowedPost` `notifFollowedPosts` `pushIntro` `pushCatConversation`
`pushCatConversationDesc` `pushCatAppreciation` `pushCatAppreciationDesc` `pushCatFollowing`
`pushCatFollowingDesc` `pushCatAccount` `pushCatAccountDesc` `pushCatModeration`
`pushCatModerationDesc` `pushPermissionOff` `pushTurnOn` `pushPermissionDeniedHint`
`pushNotOnThisDevice` `pushPrefsLoadFailed` `pushAskTitle` `pushAskBody` `pushAskLater`
`historyTitle` `historyStart` `historyEmpty` `historyShowSteps` `historyHideSteps`
`historyOpEdit` `historyOpPalettize` `historyOpMergeLayers` `historyOpReorderLayers`
`historyOpCopyToFrames` `historyOpReorderFrames` `refuseLayerLocked` `refuseLayerHidden`
`refuseFrameAllBlocked` `historyFrames` `historyLayers` `historyNotContiguous`

Check meaning, naturalness, grammar, plural forms, placeholders kept intact, and consistency
with the words the same ARB already uses for the same thing (search the ARB before you call
something inconsistent, and count the occurrences on both sides). Many of these sit on buttons,
chips and narrow rows that the automated layout tests already pass at a 320 px phone: a
proposal that is longer than the current text needs a reason, and say so when it is longer.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
