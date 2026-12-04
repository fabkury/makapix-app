# Review brief: release notes 1.24.0 and one slide phrase

You are an independent, native-level reviewer of one language. Two short texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every tool, option and
command named in the notes must be written exactly as the app writes it in
`app\lib\l10n\app_<lang>.arb` (keys to check: `toolEmoji`, `toolWrap`, `toolSelect`, `optExpand`,
`optContract`, `toolEcho`, `layerCopyToOtherFrames`, `cmdDuplicateFrame`, `publishReplace`; search
the ARB for the app's words for frame strip, stack and layers file). Check meaning against the
English, naturalness, grammar, the punctuation conventions of the language, and the address form
of the glossary. Notes are plain and factual, not advertising.

**2. One phrase on a store screenshot:** `unlocked.sub` in
`docs\marketing\wall\src\copy\<lang>.json` (English in `en.json`): "No ads. Nothing to unlock. No
account needed to draw. The app and its server are open source." Its second sentence was just
changed. It must not contain any word about price, paying, buying or "free" in any form (Apple
rejects screenshots that mention price), and must read naturally between its neighbors.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text | severity (high/medium/low) | problem | current | proposed final text |`, the character
count of the notes after your proposals, and one line of verdict. If there is nothing to fix,
say so in one line.
