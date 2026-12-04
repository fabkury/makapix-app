# Store identity review brief (the Wall slides and the Editor-first listing)

You are an independent, native-level reviewer of one language of an app's store presence: the
text on its store screenshots and the text of its store listing. You have not seen how the
translation was made; judge only what is on the page.

**The app.** Makapix Club: a pixel art and animation editor (the Makapix Editor, a feature
inside the app) with a pixel-art community around it (feeds, posts, reactions, comments, remixes,
"players" = physical display devices that show artworks). The store presence leads with the
editor: its depth and its counts (34 tools, 1,024 frames, 128 layers, 45 patterns, 97 pixel
fonts, 1,800 pixel emoji), and the fact that every tool is available with nothing locked.

All paths below are under `C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`.

**Read first.** `docs\i18n\GLOSSARY.md`: the project's terms and style decisions, which the app's
own screens use. A user must meet the same words in the store and in the app. Where this brief
and the glossary disagree, the glossary wins.

**Inputs, slides.** `docs\marketing\wall\src\copy\en.json` (the English source) and
`docs\marketing\wall\src\copy\<lang>.json` (the translation). A value like `{toolPencil}` or
`{toolPencil|l}` is filled at build time with the message of that key from
`app\lib\l10n\app_<lang>.arb` (`|l` lowercases it), so those words are the app's own and are not
yours to change; judge the sentence around them, with the word filled in. The built slides are
in `docs\marketing\wall\out\<lang>\play\01_hero.png` … `10_replay.png`: look at them, since they
show each text in place (pixel type is uppercased by the build; lists such as `hero.stats` are a
number over a label; `precision.*` entries are a card title and its one-line note). Tool names,
brush names, dither names, gradient and blend mode names on the slides come straight from the
app and are out of scope.

**Inputs, listing.** Google Play: `distribution\listings\play\en-US.json` (source) and the
translation `distribution\listings\play\<code>.json`: `title` (at most 30 characters),
`shortDescription` (at most 80), `fullDescription` (at most 4,000). App Store:
`distribution\listings\appstore\en-US.json` and `distribution\listings\appstore\<locale>.json`:
`subtitle` (at most 30), `promotionalText` (at most 170), `keywords` (at most 100 characters,
comma-separated, no spaces after commas, should not repeat words of the app name "Makapix Club"
or of the subtitle; keywords are search terms chosen per market, not translations, so judge them
as search terms a native speaker would type). Your prompt names the files of your language.

**This is marketing text.** Check meaning (does it say what the English says, and is every
claim still true as translated), naturalness (would a native copywriter write it for a store in
that language: inviting, plain, confident, not translationese), terminology (glossary and the
app's own words), grammar, spelling, the punctuation conventions of the language, and the length
limits. Headlines may be adapted rather than translated word for word, as long as they keep the
idea and the same number where a number leads (for example "ZERO locked tools", "45 patterns to
paint through", "1 PX: exactly where you mean it"). Check that a headline split over lines reads
correctly as one phrase together with the big number beside it. Product and brand names (Makapix
Club, Makapix Editor, Makapix, cleanEdge, VEXED, Fusion Pixel, BoutiqueBitmap, SerenityOS), file
formats, `@handles` and artwork titles stay as they are. The last line of the full description
lists the languages by their own names on purpose.

**Hard rules of the campaign** (flag any breach as high): no superlatives or comparisons with
other apps, no competitor or other-platform names, no em dashes in the slide copy (in Russian the
dash of a "X is Y" sentence is allowed in the listing only), no price words on the slides or in
the title, subtitle and short description (the full description and promotional text may say the
app is free), and no claim the English does not make.

**Language conventions.** es is neutral international Spanish, "tú". pt is Brazilian, "você".
fr uses "vous" and a no-break space before `:` `;` `!` `?` (flag only a missing space), and says
TSV for HSV. de uses "du" and „…“ quotes. ru uses "вы" and «…»; the bare word "Club" is not used
on its own in Russian. ja uses です／ます in sentences (headlines may be terse), full-width
punctuation, and the glossary's spacing rule around Latin words. zh is Simplified, uses 你,
full-width punctuation and a half-width space between Chinese and Latin letters or digits.

**Report only real problems.** A correct, natural sentence needs no entry. Do not rewrite for
taste.

**Output.** Create the file your prompt names under `docs\i18n\review\`: a heading, then two
tables, one for the slides and one for the listing, each
`| key or field | severity | problem | current | proposed |` (severity: high = wrong, misleading
or a rule breach, medium = unnatural, inconsistent with the glossary or the app, or a grammar
error, low = polish), then a short closing note with your overall verdict. Give every proposal
as final text ready to paste, within the limits. Change no other file.
