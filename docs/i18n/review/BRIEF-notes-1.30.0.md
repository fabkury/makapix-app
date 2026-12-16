# Review brief: release notes 1.30.0 and the strings added since 1.29.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters. Use the word the app uses for the canvas
(`app\lib\l10n\app_<lang>.arb`). Check meaning against the English, naturalness, grammar and the
punctuation conventions of the language. Notes are plain and factual, not advertising. The one
bullet means: a drawing's canvas may now have up to 4 million pixels in all, and up to 4096 on
one side; the limit used to be 512×512. "Plus polishes" means small improvements.

**2. The app strings added or changed since 1.29.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

Size limits: `canvasOverArea` `canvasOverAreaLocked` `canvasLayerRoom` `refuseCanvasArea`
`openOverMax`

The dialog for a picture too large to open, which offers to open it scaled down:
`smallerCopyTitle` `smallerCopyTooLarge` `smallerCopyMemory` `smallerCopyFailed`
`smallerCopySmooth` `smallerCopySharp` `smallerCopySmoothHint` `smallerCopySharpHint`
`smallerCopyEstimate` `smallerCopyOpen` `smallerCopyTry`

Others: `working` `placeNothingKept` `placeDroppedStorage` `artCutOff`

The off-canvas area is the band around the canvas where pixels are kept although they do not
show; what goes farther out is lost. "Smooth" and "Sharp" are the two ways to scale a picture
down.

Check meaning, naturalness, grammar, plurals, placeholders kept intact, and consistency with the
words the same ARB already uses for the same thing (search the ARB before you call something
inconsistent, and count the occurrences on both sides). Buttons and chips are narrow: say so when
a proposal is longer than the current text.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
