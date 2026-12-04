# Wall slides and Editor-first listing: Spanish (es) review

Reviewed against `BRIEF-wall.md` and `GLOSSARY.md`: `docs/marketing/wall/src/copy/es.json` with the
ten built slides in `docs/marketing/wall/out/es/play/`, `distribution/listings/play/es-ES.json`
(`es-419.json` is byte-identical), and `distribution/listings/appstore/es-ES.json` and `es-MX.json`.

Limits, measured: Play title 30/30, short description 74/80, full description 2,493/4,000. App Store
subtitle 28/30, promotional text 169/170, keywords 94/100 (es-ES) and 98/100 (es-MX). All within limits.

Hard rules: no em dashes, no superlatives or comparisons, no competitor or platform names, no claim
the English does not make. No high-severity finding.

## Slides (`es.json`)

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `replay.sub` | medium | "vídeo" is the Spain-only form; the app itself writes "video" (`timelapseLongBody`), which is also the form all of Latin America uses and which Spain accepts. Store and app should use one word. | Makapix Editor graba cada trazo. Recorre la repetición como un vídeo y luego comparte el time-lapse. | Makapix Editor graba cada trazo. Recorre la repetición como un video y luego comparte el time-lapse. |
| `hero.sub` | medium | "sin nada reservado" is translationese for "nothing held back"; "reservado" reads as "booked" or "private", not "withheld". The listing already says it naturally with "nada bloqueado". | Un estudio completo de pixel art y animación en tu bolsillo. Todas las herramientas activas, sin nada reservado. | Un estudio completo de pixel art y animación en tu bolsillo. Todas las herramientas activas, sin nada bloqueado. |
| `animation.labels[2]` | medium | "128 DESHACER" puts a number on a bare infinitive; it is not grammatical. The listing has the right form ("128 pasos de deshacer"). The label gets 9 characters longer: check the sticker still fits on slide 05 (it has room to the right, over the phone's lower edge). | 128 DESHACER POR FOTOGRAMA | 128 PASOS DE DESHACER POR FOTOGRAMA |
| `animation.credit` | medium | The handle `@m o n s t e r` is written with spaces, so the conjunction right after it fuses with it on the slide: "@m o n s t e r y @Fab" reads as "@monstery". Put that handle last, before the comma. | Animaciones de @Badguy, @m o n s t e r y @Fab, publicadas en Makapix Club. | Animaciones de @Badguy, @Fab y @m o n s t e r, publicadas en Makapix Club. |
| `club.title` | low | "Enseñar" for "show" is everyday in Spain but in much of Latin America the first reading of a bare "ENSÉÑALO" is "teach it"; "mostrar" has one meaning everywhere. It is one glyph longer, and the current line already spans the slide (x 64 to 995 of 1080), so the pixel title needs a slightly smaller size; if that is not possible, keep the current text. | LUEGO, / ENSÉÑALO. | LUEGO, / MUÉSTRALO. |
| `animation.labels[3]` | low | The established term in Spanish software is "por lotes" (plural, with "por"). | EDICIÓN EN LOTE | EDICIÓN POR LOTES |
| `color.sub` | low | "HSV y brillo y contraste" stacks two "y" and the reader cannot tell where the list ends. Leading with the two-word tool name fixes it with the same app words (`{toolBrightness}`, `{toolLevels\|l}`). | Alfa real de 8 bits en cada píxel. {toolLevels}, HSV y {toolBrightness\|l} ajustan una capa, un fotograma o una selección. Las paletas viajan como archivos .gpl. | Alfa real de 8 bits en cada píxel. {toolBrightness}, {toolLevels\|l} y HSV ajustan una capa, un fotograma o una selección. Las paletas viajan como archivos .gpl. |
| `type.title`, `emoji.title` | low | Used as a Spanish word, "píxel" takes an accent (the same slides write "píxeles"), and capitals keep accents. "Fuentes pixel" as an English-style modifier next to "pixel art" is common among Spanish-speaking artists and can stay if that is the intent; if changed, change the listing and promotional text too (same length). | Fuentes pixel. / Emoji pixel. | Fuentes píxel. / Emoji píxel. |

Checked and fine: every headline reads as one phrase with its number ("CERO herramientas bloqueadas.",
"45 patrones para cada trazo.", "1024 fotogramas. 128 capas en cada uno.", "1 PX justo donde quieres.",
"255 PX: todo tipo de trazo."); "Patrones para cada trazo" is an adaptation of "to paint through" that
keeps the number and makes no new claim. "Emoji" as an invariable plural matches the app ("No se
encontraron emoji"). Glossary terms are all respected (lienzo, fotograma, capa, tramado, degradado,
modo de fusión, papel cebolla, repetición, time-lapse, suavizado). «…» quotes and "tú" are used
throughout. "Sin muros de pago" mirrors the English "No paywall" on the same slide; if the campaign
counts that as a price word, the English has the same issue.

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| Play `fullDescription`, SE DIBUJA SOLA | medium | Same as the slide: "vídeo" against the app's "video". It matters most in `es-419.json`, where the accented form is foreign. | • Recorre la repetición como un vídeo | • Recorre la repetición como un video |
| Play `fullDescription`, MAKAPIX EDITOR | medium | "por los que pintar" is a word-for-word rendering of "to paint through" and does not read as Spanish. | • 45 patrones por los que pintar, rellenar y borrar | • 45 patrones con los que pintar, rellenar y borrar |
| Play `fullDescription`, MAKAPIX EDITOR | low | The double "y", as on slide 09. | • Niveles, HSV y brillo y contraste en una capa, un fotograma o una selección | • Brillo y contraste, niveles y HSV en una capa, un fotograma o una selección |
| Play `fullDescription`, MAKAPIX EDITOR | low | Pixels stay crisp "en" an angle; "a cualquier ángulo" goes with a verb of turning (as on the slide, "Gira… a cualquier ángulo"). | • Rotación cleanEdge, que mantiene los píxeles nítidos a cualquier ángulo | • Rotación cleanEdge, que mantiene los píxeles nítidos en cualquier ángulo |
| Play `fullDescription`, REPRODUCTORES MAKAPIX | low | "En vivo" is the Latin American form and "en directo" the Spanish one; "en tiempo real" is the same everywhere. | • Las obras que muestra un reproductor se actualizan en vivo desde el Club | • Las obras que muestra un reproductor se actualizan en tiempo real desde el Club |
| Play `shortDescription` | low | The English ends with "no ads"; the Spanish drops it. Not wrong, but it is a selling point users look for. It fits (79/80) if "completo" goes instead; keep the current text if "completo" matters more. | Editor completo de pixel art y animación. 34 herramientas, nada bloqueado. | Editor de pixel art y animación. 34 herramientas, nada bloqueado, sin anuncios. |
| App Store `keywords` (es-ES) | low | "tramado" is the right word in the app but nobody types it in a store search (people who know the technique search "dithering"). "editor" is the term Spanish speakers type most with "pixel art" and is in neither the name nor the subtitle; "capas" fits in the remaining room. 99/100. | pixelart,sprite,animación,animar,dibujo,dibujar,8bit,16bit,retro,gif,tramado,paleta,remix,arte | pixelart,sprite,animación,animar,dibujo,dibujar,8bit,16bit,retro,gif,editor,paleta,remix,arte,capas |
| App Store `keywords` (es-MX) | low | "tramado" and "lienzo" are not search terms. "capas" and the plural "dibujos" (as in "dibujos animados", "hacer dibujos") are. No word repeats the en-US set, the name or the subtitle. 97/100. | animación,animar,dibujo,dibujar,pintar,píxeles,arte,lienzo,paleta,tramado,videojuego,juegos,diseño | animación,animar,dibujo,dibujar,pintar,píxeles,arte,capas,paleta,dibujos,videojuego,juegos,diseño |

Checked and fine: the title "Makapix Club: Editor Pixel Art" is exactly 30 characters; it drops the
"de" a sentence would have ("Editor de pixel art" does not fit), which is normal for a store title.
The subtitle "Estudio de pixel art animado" is a fair adaptation of "Pixel art & animation studio"
within 30 characters, and it keeps "animación" free for the keywords. The promotional text is
accurate and natural. No price word in the title, subtitle or short description. The closing
language line is intact.

## Verdict

Good, publishable Spanish: accurate, confident, in "tú", faithful to the glossary and to the app's
own words, and neutral enough for both Spain and Latin America. Nothing is wrong or misleading and
no campaign rule is broken. Five things are worth fixing before upload: "vídeo" to "video" (slide 10
and the listing, to match the app), "sin nada reservado" on the hero, "128 DESHACER" on slide 05, the
credit on slide 05 where "y" fuses with a spaced handle, and "por los que pintar" in the full
description. The rest is polish.
