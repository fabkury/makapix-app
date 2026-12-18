# Review brief: release notes 1.31.0 and the strings added since 1.30.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters. Tool, option and page names must be the ones
the app shows (`app\lib\l10n\app_<lang>.arb`: `toolCurve`, `toolLine`, `toolDodge`, `toolBurn`,
`menuArtistDashboard`, `statsTitle`, `statViews`, `statImpressions`, and the app's word for a
point of a curve and for closing one in the `tipCurve*` strings). Check meaning against the
English, naturalness, grammar and the punctuation conventions of the language. Notes are plain
and factual, not advertising. What the bullets mean:

- Curve tool: the artist drags to lay down a line, then pulls on the line itself to bend it.
  A tap adds a point. The curve can be closed so that its end joins its start.
- A wide line drawn with the Line tool now has round ends (it used to have square ones).
- The Dodge and Burn tools (lighten, darken) gained the AA option (anti-aliasing), which
  smooths the edges of what they paint. "AA" is the label of the option and stays as it is.
- The Artist Dashboard (a member's page of figures about their own artworks) was rebuilt, and
  it has a new Statistics page. Views = someone opened the artwork; impressions = a physical
  pixel-art player displayed it. The figures cover the last 30 days and all time.
- "Plus polishes" means small improvements.

**2. The app strings added or changed since 1.30.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

Curve tool: `toolCurve` `toolCurveShort` `tipCurve` `tipCurveDraft` `tipCurveClose`
`tipCurveLoop` `optArms` `optLoop` `optCorner` `curveDeletePoint` `helpCurveArms`
`helpCurveLoop` `helpCurveCorner` `refuseLiveCurve`

Artist Dashboard and Statistics: `dashboardTabOverview` `dashboardTopArtworks`
`dashboardSeeAll` `dashboardEmpty` `statsDailyViews` `statsDailyImpressions` `statsLast30Days`
`statsAllTime` `statsAllTimeEveryone` `statsLastWeek` `statsVsWeekBefore`
`statsNothingInPeriod` `statsViewsHint` `statsImpressionsHint` `statsWhoCounts`
`statsEveryone` `statsMembersOnly` `statsOpenArtwork`

Others: `helpAa` `layersSkippedTurned`

"Arms" are the two handles that steer the curve through a point. A "Curve layer" is a layer
that keeps a curve editable; "Rasterize" is the app's existing command that turns such a layer
into plain pixels (use the ARB's existing word for it).

Check meaning, naturalness, grammar, plurals, placeholders kept intact, and consistency with the
words the same ARB already uses for the same thing (search the ARB before you call something
inconsistent, and count the occurrences on both sides). Buttons and chips are narrow: say so when
a proposal is longer than the current text.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
