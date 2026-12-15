# Review brief: release notes 1.29.0 and the strings added since 1.28.1

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters, line breaks included. Every word that names
something in the app must be written as the app writes it in `app\lib\l10n\app_<lang>.arb`
(keys to check: `toolOnion`, `optOnionBehind`, `optOnionFront`, `optOnionTint`, `optOnionPeek`,
`menuView`, `viewPaletteRowShown`, and the words the ARB uses for a frame, a layer, opacity, the
palette and a swatch). Check meaning against the English, naturalness, grammar, the punctuation
conventions of the language, and the address form of the glossary. Notes are plain and factual,
not advertising.

What the bullets mean, so you can judge the translation:

- Onion skin shows the frames before and after the current one, see-through, so an animator can
  line up a drawing with its neighbors. It used to be a plain on/off switch. It is now a tool
  the artist selects, with a row of options: how many frames before and how many after are
  shown (0 to 3 each), how opaque they are, whether the other frames show whole or only their
  same layer, whether they show behind or in front of the current frame, Tint (frames before in
  red, frames after in blue), and Peek (a button held down to see the previous frame alone).
- The palette row is the row of color swatches in the editor's toolbar. A switch in the editor
  menu, under View, hides it to give the canvas more room. While it is hidden, the current
  color's swatch stays on the options row, and a tap on it opens a sheet with the palette's
  swatches to choose a color from. "menu > View" is a path: the menu, then its View section.
- "Plus polishes" means small improvements.

**2. The app strings added since 1.28.1**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

Onion tool: `tipOnion` `optOn` `optOnionBehind` `optOnionFront` `optOnionTint` `optOnionPeek`
`helpOnionBefore` `helpOnionAfter` `helpOnionOpacity` `helpOnionFrame` `helpOnionLayer`
`helpOnionBehind` `helpOnionFront` `helpOnionTint` `helpOnionPeek` `cmdOnionToggle`

Mirror tool and Transform: `optMirrorLine` `helpMirrorLine` `helpTransformBox`

Club, the Contribute page: `liveOnPlayersTitle` `liveShowingModel` `liveShowingWebPlayer`
`liveShowingPlayer`

Check meaning, naturalness, grammar, placeholders and the `<b></b>` tags kept intact, and
consistency with the words the same ARB already uses for the same thing (search the ARB before
you call something inconsistent, and count the occurrences on both sides). The `opt*` strings
sit on narrow chips and the automated layout tests already pass at a 320 px phone: a proposal
that is longer than the current text needs a reason, and say so when it is longer. Every
`help*` and `tip*` string is a control tip with a hard two-line limit on a 360 px phone
(together with the control's name): do not propose a longer text for them.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
