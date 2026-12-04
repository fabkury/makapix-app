# Wall store identity review: German (de-DE)

Reviewed: `docs/marketing/wall/src/copy/de.json` (with the built slides in
`docs/marketing/wall/out/de/play/`), `distribution/listings/play/de-DE.json`,
`distribution/listings/appstore/de-DE.json`, against the English sources, `docs/i18n/GLOSSARY.md`
and `app/lib/l10n/app_de.arb`.

Checked and clean: no em dashes, no superlatives or comparisons, no competitor or platform names,
no price words on the slides or in title, subtitle and short description, no claim the English
does not make. Lengths: title 30/30, short description 77/80, full description 2,594/4,000,
subtitle 29/30, promotional text 167/170, keywords 98/100. "du" and „…“ are used throughout.
Numbers without a thousands separator (1024, 1800) are fine in German and consistent.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `animation.labels[3]` | medium | "Stapel" is the app's word for the layer stack of a frame (glossary: stack = Stapel; `sectionStack`). "Stapelbearbeitung" on the frames slide reads as "editing the stack", not as editing many frames at once. | `STAPELBEARBEITUNG` | `VIELE FRAMES AUF EINMAL` |
| `patterns.sub` | medium | "einem Muster folgen" means to follow a template; it does not say that paint passes through a pattern mask. "haben 16 Arten von Dithering" is stiff. "genau eine von zwei Farben" moves "exact" from the colors to the count. The app says "jeder Pixel" (masculine, `ditherPageHint`), the slide "jedes Pixel". | `Jeder Strich, jede Füllung und der Radierer können einem Muster folgen. Farbverläufe haben 16 Arten von Dithering, und jedes Pixel ist immer genau eine von zwei Farben.` | `Zeichne, fülle und radiere durch ein Muster hindurch. Für Farbverläufe gibt es 16 Dithering-Arten, und jeder Pixel hat immer eine von zwei exakten Farben.` |
| `precision.sub` | medium | The product name stands without an article; the app always writes "der Makapix Editor" (`contributeEditorBody`, `aboutBody`), and the bare name reads like a translation. The first line grows by four letters: check the wrap on the built slide. | `Pixel-Art verzeiht nichts, also misst Makapix Editor alles. Gemacht für Finger auf Glas.` | `Pixel-Art verzeiht nichts, also misst der Makapix Editor alles. Gemacht für Finger auf Glas.` |
| `replay.sub` | medium | Same missing article. | `Makapix Editor zeichnet jeden Strich auf. Spule durch das Replay wie durch ein Video und teile dann den Zeitraffer.` | `Der Makapix Editor zeichnet jeden Strich auf. Spule durch das Replay wie durch ein Video und teile dann den Zeitraffer.` |
| `club.sub` | medium | Same missing article ("aus Makapix Editor"). Also "nur für Pixel-Art" says "only for", which is stronger than "made for"; the promotional text already says "für Pixel-Art". | `Poste direkt aus Makapix Editor im Makapix Club, einer Community nur für Pixel-Art. Reaktionen, Kommentare und Remixe, die das Original nennen.` | `Poste direkt aus dem Makapix Editor im Makapix Club, einer Community für Pixel-Art. Reaktionen, Kommentare und Remixe, die das Original nennen.` |
| `color.sub` | medium | "Paletten reisen" is a word-for-word copy of "travel"; files do not "reisen" in German. | `Echtes 8-Bit-Alpha in jedem Pixel. {toolLevels}, HSV sowie {toolBrightness} wirken auf eine Ebene, einen Frame oder eine Auswahl. Paletten reisen als .gpl-Dateien.` | `Echtes 8-Bit-Alpha in jedem Pixel. {toolLevels}, HSV sowie {toolBrightness} wirken auf eine Ebene, einen Frame oder eine Auswahl. Paletten tauschst du als .gpl-Dateien aus.` |
| `hero.sub` | medium | "nichts wird zurückgehalten" is a calque of "nothing held back" and sounds like withheld information. The listing already has the natural wording ("nichts gesperrt"). | `Ein komplettes Studio für Pixel-Art und Animation in deiner Hosentasche. Jedes Werkzeug ist da, nichts wird zurückgehalten.` | `Ein komplettes Studio für Pixel-Art und Animation in deiner Hosentasche. Jedes Werkzeug ist dabei, nichts ist gesperrt.` |
| `precision.sizes[1]` | low | "ist eine eigene" is left hanging (a calque of "is its own"). | `{optSize} 6 ist 6 Pixel breit. Jede Größe von 1 bis 255 ist eine eigene.` | `{optSize} 6 ist 6 Pixel breit. Von 1 bis 255 ist jede Größe eine eigene Stufe.` |
| `precision.cleanedge[1]` | low | You turn something "um einen Winkel", not "in einen Winkel". | `Drehe ein Sprite in jeden Winkel, und seine Pixel bleiben scharf.` | `Drehe ein Sprite um jeden Winkel, und seine Pixel bleiben scharf.` |
| `patterns.dithers` | low | The plural "Ditherings" is not in use; the same slide set already has the "128×" device. | `16 DITHERINGS FÜR VERLÄUFE` | `16× DITHERING FÜR VERLÄUFE` |
| `replay.title` | low | "zeichnet sich selbst" can be read as "draws a picture of itself"; the idiom for "by itself" is "von selbst". The proposal keeps two lines of about the same width (13 and 11 characters against 11 and 12 now); check the fit on the built slide. | `ES ZEICHNET` / `SICH SELBST.` | `ZEICHNET SICH` / `VON SELBST.` |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| Play `fullDescription`, selections bullet | medium | "Auswahlen, die du hinzufügen … schneiden … kannst" says the selections themselves get added and cut; "schneiden" is "to cut", not "intersect". The app's option is "Schnittmenge". | `Auswahlen, die du hinzufügen, abziehen, schneiden, erweitern und verkleinern kannst` | `Auswahlen kombinieren: hinzufügen, abziehen, Schnittmenge bilden, erweitern und verkleinern` |
| Play `fullDescription`, patterns bullet | medium | Same "einem Muster folgen" problem as on the slide. | `45 Muster, denen Striche, Füllungen und der Radierer folgen können` | `45 Muster, durch die du zeichnest, füllst und radierst` |
| Play `fullDescription`, replay bullet | medium | Product name without its article (the app writes "der Makapix Editor"). | `Makapix Editor zeichnet jeden Strich auf` | `Der Makapix Editor zeichnet jeden Strich auf` |
| Play `fullDescription`, Club bullet | medium | Missing article; "nur für" is stronger than "made for". | `Poste direkt aus Makapix Editor in einer Community nur für Pixel-Art` | `Poste direkt aus dem Makapix Editor in einer Community für Pixel-Art` |
| Play `fullDescription`, files bullet | medium | "Paletten reisen" (calque, as on the slide). | `Paletten reisen als .gpl-Dateien` | `Paletten tauschst du als .gpl-Dateien aus` |
| Play `fullDescription`, gradients bullet | low | "16 Arten von Dithering" is stiff. | `Farbverläufe in 5 Formen, mit bis zu 8 Farbstopps und 16 Arten von Dithering` | `Farbverläufe in 5 Formen, mit bis zu 8 Farbstopps und 16 Dithering-Arten` |
| Play `fullDescription`, section title | low | Follows `replay.title` if that changes. | `ES ZEICHNET SICH SELBST` | `ES ZEICHNET SICH VON SELBST` |
| Play `fullDescription`, players bullet | low | "echte Displays" (real displays) is vaguer than "physical"; the point is that a player is a device. | `Makapix-Player sind echte Displays, die Werke direkt aus dem Club zeigen` | `Makapix-Player sind physische Displays, die Werke direkt aus dem Club zeigen` |

## Verdict

Good, publishable German: correct grammar and spelling, "du" throughout, the glossary terms
(Leinwand, Ebene, Frame, Muster, Dithering, Farbverlauf, Mischmodus, Zwiebelhaut, Zeitraffer,
Replay, Werk, Remix, Player) and the app's own words (posten, Fadenkreuz, Mischton, Emoji as
plural) are used consistently, and the headlines are well adapted ("NICHTS FEHLT.", "NULL
gesperrte Werkzeuge.", "45 Muster für jeden Strich.", "1 PX: Genau dort, wo du es willst.").
No campaign rule is broken and every limit holds, so there is no high finding. What remains is a
handful of calques ("einem Muster folgen", "Paletten reisen", "nichts wird zurückgehalten"), the
product name used without its article, the "Stapelbearbeitung" label that collides with the app's
"Stapel", and the wrong verb in the selections bullet of the listing. The App Store subtitle,
promotional text and keywords need no change; the keywords are plausible German search terms and
repeat no word of the name or subtitle. The short description drops "no ads" for length, which is
an omission, not a claim.
