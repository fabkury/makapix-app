# Wall store identity review: French (fr-FR)

Reviewed: `docs/marketing/wall/src/copy/fr.json` against `en.json`, with the app's words from
`app/lib/l10n/app_fr.arb` filled in, the ten built slides in `docs/marketing/wall/out/fr/play/`,
`distribution/listings/play/fr-FR.json`, and `distribution/listings/appstore/fr-FR.json`.

Checked and clean: every limit (title 28/30, short description 75/80, full description
2637/4000, subtitle 25/30, promotional text 168/170, keywords 99/100), the no-break space before
`:` and inside « » in every copy and listing string, "vous" throughout, TSV for HSV, the glossary
terms (toile, image, calque, motif, tramage, dégradé, mode de fusion, pelure d'oignon, replay,
timelapse, œuvre, lecteur, publier), no em dash, no superlative, no competitor or platform name,
no price word on the slides, title, subtitle, or short description, and no claim the English
does not make. Numbers written "1024" and "1800" match how the app itself writes them.

In the proposals below, the space before `:` is a no-break space (U+00A0), as in the current text.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| slide `04_patterns.png` (screenshot, not a copy key) | high | The phone screenshot on the French slide is the English Dither page ("Dither", "Tap a dither to use it on the gradient…", "Preview colors", "Bayer ordered dither", "Halftone"). `shots/fr/` has no `dither_page.png`, so the build falls back to the English shot. Every other French slide shows the French UI. | English screenshot | Capture `shots/fr/dither_page.png` (the French page exists: `ditherPageHint` "Touchez un tramage pour l'utiliser sur le dégradé…") and rebuild. |
| slide `03_brushes.png` labels (composed in `build.py` `brush_label`, `f'{air}: …'`) | medium | Missing space before the colon in four labels; French requires it. | AÉROGRAPHE: POINTS · AÉROGRAPHE: DOUX · AÉROGRAPHE: BRUME · GOMME: DOUX | AÉROGRAPHE : POINTS · AÉROGRAPHE : DOUX · AÉROGRAPHE : BRUME · GOMME : DOUX (join with U+00A0 + `: ` for French) |
| `precision.aa` (title, as drawn on `07_precision.png`) | medium | The copy has the no-break space, but the pixel type draws it with no width, so the slide reads "AA: À VOUS DE CHOISIR" with the colon glued to "AA". | AA: À VOUS DE CHOISIR (as rendered) | AA : À VOUS DE CHOISIR (text unchanged; make the pixel font draw U+00A0 as a space) |
| `color.sub` | medium | With the app's word filled in, the sentence reads "Niveaux, TSV et luminosité et contraste règlent…": two "et" in a row. Also "voyagent en fichiers" is a literal calque of "travel as". | Un vrai alpha 8 bits dans chaque pixel. {toolLevels}, TSV et {toolBrightness\|l} règlent un calque, une image ou une sélection. Les palettes voyagent en fichiers .gpl. | Un vrai alpha 8 bits dans chaque pixel. {toolLevels}, TSV, {toolBrightness\|l} règlent un calque, une image ou une sélection. Les palettes s’échangent en fichiers .gpl. |
| `patterns.sub` | medium | "chaque pixel est toujours l'une de deux couleurs" is translationese: a pixel takes a color, it "is" not one. The app's own Dither page says "prend". | Chaque trait, remplissage ou coup de gomme peut suivre un motif. Les dégradés ont 16 tramages, et chaque pixel est toujours l’une de deux couleurs exactes. | Chaque trait, remplissage ou coup de gomme peut suivre un motif. Les dégradés ont 16 tramages, et chaque pixel prend toujours l’une de deux couleurs exactes. |
| `animation.labels` [3] | medium | "Édition" for "edit" is an anglicism (in French it means publishing), and the set phrase takes the plural "par lots". | ÉDITION PAR LOT | MODIFICATION PAR LOTS |
| `hero.sub` | low | "mettre de côté" first reads as "set aside, save for later"; "held back" is closer to "kept in reserve". | Un studio complet de pixel art et d’animation dans votre poche. Tous les outils sont là, rien n’est mis de côté. | Un studio complet de pixel art et d’animation dans votre poche. Tous les outils sont là, rien n’est gardé en réserve. |
| `animation.sub` | low | "en une étape" is literal; French says "en une seule fois". | Sélectionnez des centaines d’images et modifiez-les en une étape. Donnez à chaque image sa propre durée. Avec {toolEcho}, une retouche s’applique à toute l’animation. | Sélectionnez des centaines d’images et modifiez-les en une seule fois. Donnez à chaque image sa propre durée. Avec {toolEcho}, une retouche s’applique à toute l’animation. |
| `emoji.sub` | low | The app writes scale factors with the multiplication sign ("½×, 2×"), not the letter x; the last verb has also lost its object. | Cherchez par nom. Placez-les en couleurs. Agrandissez jusqu’à 8x. | Cherchez par nom. Placez-les en couleurs. Agrandissez-les jusqu’à 8×. |
| `precision.cleanedge` [1] | low | The app's rotate tool is "Pivoter"; "tournez un sprite" is not its word. The comma joins two independent clauses. | Tournez un sprite à n’importe quel angle, ses pixels restent nets. | Faites pivoter un sprite à n’importe quel angle : ses pixels restent nets. |
| `replay.title` (and the same heading in the Play full description) | low | "Elle" has no antecedent on the slide, and slide 8 calls the same thing "le" ("MONTREZ-LE"). Readable next to the picture, so optional. | ELLE SE / DESSINE SEULE. | VOTRE ŒUVRE / SE DESSINE SEULE. (only if the pixel font has Œ and the line fits; otherwise keep) |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| play `title` | medium | "Éditeur pixel" is not a French phrase, and the title loses "pixel art", the term people search for. "Éditeur pixel art" does not fit in 30 characters after the brand. | Makapix Club - Éditeur pixel | Makapix Club - Pixel art (24; the short description opens with "Éditeur") |
| play `fullDescription`, selections bullet | medium | "croiser" is not the app's word: the option chip is "Intersection", and slide 7 lists it that way. A user will not find "croiser" in the app. | • Des sélections à ajouter, soustraire, croiser, dilater et contracter | • Des sélections à combiner : ajouter, soustraire, intersection, dilater, contracter |
| play `shortDescription` | low | The English also says "no ads"; it fits in 80 characters if "complet" goes. | Éditeur complet de pixel art et d'animation. 34 outils, rien de verrouillé. | Éditeur de pixel art et d'animation. 34 outils, rien de verrouillé, sans pub. (77) |
| play `fullDescription`, first bullet | low | "outils ouverts" is a calque of "open"; said of tools, it is unclear. | • 34 outils, tous ouverts | • 34 outils, tous accessibles |
| play `fullDescription`, last editor bullet | low | Same literal "en une étape" as on slide 5. | • Sélectionnez des centaines d'images et modifiez-les en une étape | • Sélectionnez des centaines d'images et modifiez-les en une seule fois |
| play `fullDescription`, fonts credit | low | "incluent" is an anglicism here. | Les polices pixel incluent VEXED (CC BY 4.0). | Parmi les polices pixel : VEXED (CC BY 4.0). |
| play `fullDescription`, palettes bullet | low | Same "voyagent en fichiers" as `color.sub`. | • Les palettes voyagent en fichiers .gpl | • Les palettes s'échangent en fichiers .gpl |
| play `fullDescription` and appstore `promotionalText` (typography) | low | The slides use the typographic apostrophe (’), the listing the straight one ('). Either is accepted in a store listing; one choice for both would be cleaner. | d'animation, jusqu'à, l'éditeur… | d’animation, jusqu’à, l’éditeur… (throughout, optional) |
| appstore `keywords` | low | "tramage" is a term few French users type in a store search; "calques" is a feature people look for, and the English set has "layers". Same length. | pixelart,sprite,animation,animer,éditeur,dessin,dessiner,8bit,16bit,rétro,gif,tramage,palette,remix | pixelart,sprite,animation,animer,éditeur,dessin,dessiner,8bit,16bit,rétro,gif,calques,palette,remix (99) |

## Verdict

The French is good: natural, confident, consistent with the glossary and the app, and within
every limit and campaign rule. Headlines are well adapted ("RIEN NE MANQUE.", "ZÉRO outil
verrouillé.", "45 motifs pour chaque trait.", "1 PX exactement là où vous le voulez.") and read
correctly with their numbers. The one thing to fix before upload is not in the copy: slide 4
shows an English screenshot. After that come the missing spaces before the colon on slides 3 and
7 (both made by the build, not the copy file), the Play title, and four sentences that read as
translated (`color.sub`, `patterns.sub`, "ÉDITION PAR LOT", "croiser"). The low entries are polish.
