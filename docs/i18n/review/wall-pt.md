# Wall store identity review: Brazilian Portuguese (pt-BR)

Reviewed against `BRIEF-wall.md` and `docs/i18n/GLOSSARY.md`: the slide copy
(`docs/marketing/wall/src/copy/pt.json`, with the ten built slides in
`docs/marketing/wall/out/pt/play/`), the Google Play listing
(`distribution/listings/play/pt-BR.json`) and the App Store listing
(`distribution/listings/appstore/pt-BR.json`).

Limits, measured: Play title 30/30, short description 72/80, full description 2,406/4,000;
App Store subtitle 28/30, promotional text 167/170, keywords 99/100. All within limits.
No em dash, no superlative, no competitor or platform name, no price word on the slides or in
the title, subtitle and short description. No hard-rule breach found.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `precision.reticles` (title) | high | "Retícula" is the wrong word. In Portuguese a *retícula* is the printer's halftone screen (the dot pattern), which is misleading in an app that ships halftone patterns; the aiming mark of an optical sight is *retículo* or, plainly, *mira*. The app itself calls it "mira" (`helpPrecision`: "Arrastar move uma mira…", `helpHold`), so the store and the app disagree. | `RETÍCULAS DE PRECISÃO` | `MIRAS DE PRECISÃO` |
| `precision.reticles` (note) | low | Follows from the row above: with "MIRAS" as the title, "Mire" right under it repeats the root. | `Mire ao lado do dedo, nunca embaixo dele. Aqui: uma linha presa a uma inclinação isométrica real de 2:1.` | `Aponte ao lado do dedo, nunca embaixo dele. Aqui: uma linha presa a uma inclinação isométrica real de 2:1.` |
| `animation.labels[2]` | medium | Ungrammatical: a number counting an infinitive ("128 desfazer"). The listing says it correctly ("128 níveis de desfazer"), but that is too long for this label beside the phone. The proposal has one more character than the current label. | `128 DESFAZER POR QUADRO` | `DESFAZER 128× POR QUADRO` |
| `emoji.title` | medium | After a number, Brazilian Portuguese pluralizes the word: "1800 emojis". The invariant "emoji" reads as a mistake next to the big number (the app's own "Emoji" is the tool name, a singular label, so there is no conflict). | `Emoji pixel.` | `Emojis pixel.` |
| `type.credit` | low | Same plural, as a list heading for many emoji (parallel to "Fontes:"). | `Emoji: SerenityOS (BSD).` | `Emojis: SerenityOS (BSD).` |
| `replay.title` | medium | "Ela" has no antecedent on the slide, so the headline opens with a pronoun the reader cannot resolve ("she draws herself"). Naming the subject fixes it and keeps the two-line split. | `ELA SE` / `DESENHA SOZINHA.` | `A ARTE SE` / `DESENHA SOZINHA.` |
| `hero.sub` | medium | "nada guardado" is a literal rendering of "nothing held back"; in Portuguese it says "nothing stored/saved", which is not the idea and sounds odd beside a save feature. | `Um estúdio completo de pixel art e animação no seu bolso. Todas as ferramentas liberadas, nada guardado.` | `Um estúdio completo de pixel art e animação no seu bolso. Todas as ferramentas liberadas, nada trancado.` |
| `emoji.sub` | low | "Coloque em cores" is unclear ("place in colors"); the point is that the emoji keep their full color. | `Busque pelo nome. Coloque em cores. Amplie até 8x.` | `Busque pelo nome. Coloque com todas as cores. Amplie até 8x.` |
| `patterns.sub` | low | "apagamento" is a bureaucratic noun nobody uses for erasing in a drawing app; verbs read naturally and keep the claim. | `Cada traço, preenchimento e apagamento pode passar por um padrão. Os gradientes têm 16 pontilhados, e cada pixel é sempre uma de duas cores exatas.` | `Dá para traçar, preencher e apagar através de um padrão. Os gradientes têm 16 pontilhados, e cada pixel é sempre uma de duas cores exatas.` |
| `unlocked.strip` | low | "Nada em cinza" is a literal "grayed out"; a Brazilian reader does not connect "em cinza" with a disabled button. | `A GRADE REAL DE FERRAMENTAS. NADA EM CINZA.` | `A GRADE REAL DE FERRAMENTAS. NADA DESATIVADO.` |
| `precision.sub` | low | "dedos no vidro" is word for word "fingers on glass" and not an image Portuguese uses; the plain statement is what a local copywriter would write. | `A pixel art não perdoa nada, então o Makapix Editor mede tudo. Feito para dedos no vidro.` | `A pixel art não perdoa nada, então o Makapix Editor mede tudo. Feito para desenhar com o dedo.` |
| `color.sub` | low | "As paletas viajam" is a calque of "palettes travel"; in Portuguese palettes do not travel. | `…ajustam uma camada, um quadro ou uma seleção. As paletas viajam como arquivos .gpl.` | `Alfa real de 8 bits em cada pixel. {toolLevels}, HSV e {toolBrightness\|l} ajustam uma camada, um quadro ou uma seleção. Importe e exporte paletas como arquivos .gpl.` |
| `hero.stats`, `animation.num`, `emoji.num` | low | Brazilian convention writes the thousands separator in counts: "1.024", "1.800" (the English has "1,024", "1,800"). The bare form is not wrong and is consistent everywhere; change all occurrences together or none. | `1024`, `1800` | `1.024`, `1.800` |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| Play `fullDescription`, precision bullet | high | Same wrong word as the slide: "retículas" means halftone screens; the app says "mira". | ` • Retículas de precisão: mire ao lado do dedo, nunca embaixo dele` | ` • Miras de precisão: aponte ao lado do dedo, nunca embaixo dele` |
| Play `fullDescription`, patterns bullet | medium | "pelos quais pintar" is stiff, written-exam Portuguese; no store copy reads like this. | ` • 45 padrões pelos quais pintar, preencher e apagar` | ` • 45 padrões para usar ao pintar, preencher e apagar` |
| Play `fullDescription`, emoji bullet | medium | Plural after a number ("1800 emojis"), and "colocar em cores" is unclear. | ` • 1800 emoji pixel para colocar em cores` | ` • 1800 emojis pixel para colocar com todas as cores` |
| Play `fullDescription`, selections bullet | medium | "adicionar seleções" reads as "add selections" rather than "add to a selection", and "cruzar" is not the app's word (the chip says "Interseção"). Naming the operations as the app does fixes both. | ` • Seleções que você pode adicionar, subtrair, cruzar, expandir e contrair` | ` • Seleções com adicionar, subtrair, interseção, expandir e contrair` |
| Play `fullDescription`, section heading | medium | "Ela" without an antecedent, as on slide 10; keep the two in step. | `ELA SE DESENHA SOZINHA` | `A ARTE SE DESENHA SOZINHA` |
| Play `fullDescription`, files section | low | Calque of "palettes travel". | ` • As paletas viajam como arquivos .gpl` | ` • Importe e exporte paletas como arquivos .gpl` |
| Play `fullDescription`, first bullet | low | The paragraph above and the slides say "liberadas"; "abertas" is a second word for the same promise. | ` • 34 ferramentas, todas abertas` | ` • 34 ferramentas, todas liberadas` |
| Play `fullDescription`, counts | low | Thousands separator, only if the slides change too. | `até 1024 quadros`, `1800 emoji` | `até 1.024 quadros`, `1.800 emojis` |
| Play `shortDescription` | low | The English also says "no ads", which is allowed here and is a selling point; it fits in 77 characters if "completo" gives way. Optional. | `Editor completo de pixel art e animação. 34 ferramentas, nada bloqueado.` | `Editor de pixel art e animação. 34 ferramentas, nada bloqueado, sem anúncios.` |
| App Store `subtitle` | medium | "pixel art animada" narrows the product to animated pixel art; the English is a studio for pixel art *and* animation. The proposal is exactly 30 characters and puts "editor", the strongest search word, in an indexed field. | `Estúdio de pixel art animada` | `Editor de pixel art e animação` |
| App Store `keywords` | medium | Weak as search terms. Missing what Brazilians actually type: "pixelart" (one word), "sprite", "gif", "8bit", "emoji", "camadas". "pontilhado" is the app's word but not a search term (artists search "dither"); "pixels" only repeats a subtitle word in the plural; "arte", "criar" and "design" are too generic to rank. The proposal (100 characters) goes with the proposed subtitle, so it leaves out "editor" and "animação". | `animação,animar,desenho,desenhar,pintar,pixels,arte,paleta,pontilhado,jogo,games,criar,design,retrô` | `pixelart,sprite,gif,animar,desenho,desenhar,pintar,8bit,retrô,jogo,games,paleta,camadas,emoji,dither` |
| App Store `keywords` (if the subtitle stays) | medium | Alternative for the current subtitle, which contains neither "editor" nor "animação" (95 characters). | same as above | `pixelart,sprite,gif,editor,animação,animar,desenho,desenhar,8bit,retrô,jogo,paleta,emoji,dither` |

## Closing note

The Portuguese is good: correct Brazilian "você" voice, glossary terms respected (tela, quadro,
camada, padrão, pontilhado, mesclagem, papel cebola, publicar, arte, player), the headlines are
adapted rather than calqued ("NÃO FALTA NADA.", "ZERO ferramentas bloqueadas.", "DEPOIS,
MOSTRE.", "1 PX: exatamente onde você quer.") and every number-led headline reads correctly
with its number. No hard rule of the campaign is broken and every claim matches the English.

One real error must be fixed before publishing: "retículas" (slide 7 and the listing), which
means halftone screens and contradicts the app's own "mira". The rest is a handful of literal
renderings ("nada guardado", "pelos quais pintar", "128 desfazer", "ela" with no antecedent,
"paletas viajam") and the App Store subtitle and keywords, which under-serve search.

Two observations outside the copy, for whoever owns the slides: on slide 2 the strip is
captioned "nothing grayed out" while the Desfazer and Refazer tiles in that same screenshot are
dimmed (empty history), which undercuts the caption in every language; and on slide 9 the
Screen blend mode appears as "TELA" (the app's own name, out of scope here), the word the
glossary reserves for the canvas.
