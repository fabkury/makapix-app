# Wall review: Russian (ru)

Reviewed: `docs/marketing/wall/src/copy/ru.json` with the built slides in
`docs/marketing/wall/out/ru/play/` (all ten looked at), `distribution/listings/play/ru-RU.json`,
`distribution/listings/appstore/ru.json`, against the English sources, `docs/i18n/GLOSSARY.md` and
the app's own words in `app/lib/l10n/app_ru.arb`.

**Numeral agreement: every number-plus-headline pair is correct.** Checked as read aloud, number
first:

| slide | text | reading | verdict |
|---|---|---|---|
| hero | 1024 / КАДРА | тысяча двадцать четыре кадра (ends in 4: genitive singular) | correct |
| hero | 128 / СЛОЁВ | сто двадцать восемь слоёв | correct |
| hero | 34 / ИНСТРУМЕНТА | тридцать четыре инструмента | correct |
| unlocked | НОЛЬ / закрытых инструментов | ноль + genitive plural | correct |
| patterns | 45 / узоров для любого штриха | сорок пять узоров | correct |
| patterns | 16 ВИДОВ ДИЗЕРИНГА | шестнадцать видов | correct |
| animation | 1024 / кадра. По 128 слоёв в каждом | кадра; «по» + сто двадцать восемь слоёв | correct |
| animation | 128 ОТМЕН НА КАДР | сто двадцать восемь отмен | correct |
| type | 97 / пиксельных шрифтов | девяносто семь пиксельных шрифтов | correct |
| type | 1800 / пиксельных эмодзи | тысяча восемьсот пиксельных эмодзи (indeclinable noun, adjective in genitive plural) | correct |
| color | 5 / форм градиента | пять форм | correct |
| color | 8 / цветов в градиенте | восемь цветов | correct |
| color | 10 / режимов наложения | десять режимов | correct |

Four-digit numbers written without a separator (1024, 1800) are the Russian convention. No em
dash or en dash occurs in the slide copy. Lengths: Play title 30/30, short description 74/80,
full description 2419/4000; App Store subtitle 30/30, promotional text 156/170, keywords 95/100.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `animation.credit` | medium | Punctuation: a comma separates the subject from its predicate (the short participle «опубликованы»). Either drop the comma or use the full participle; the full form keeps the comma and matches the shape of `hero.credit`. | Анимации @Badguy, @m o n s t e r и @Fab, опубликованы в Makapix Club. | Анимации @Badguy, @m o n s t e r и @Fab, опубликованные в Makapix Club. |
| `color.sub` | medium | With the tool name filled in and lowercased, the sentence reads «Уровни, HSV и яркость и контраст настраивают…»: a double «и», and the reader cannot tell that «яркость и контраст» is one tool. Quote the tool names and keep their capitals (the listing already writes «Зеркало» и «По кругу» this way). | Настоящая 8-битная альфа в каждом пикселе. {toolLevels}, HSV и {toolBrightness\|l} настраивают слой, кадр или выделение. Палитры переносятся файлами .gpl. | Настоящая 8-битная альфа в каждом пикселе. «{toolLevels}», HSV и «{toolBrightness}» настраивают слой, кадр или выделение. Палитры переносятся файлами .gpl. |
| `precision.sub` | medium | «Сделано для пальцев на стекле» is a word-for-word calque of "Built for fingers on glass"; the neuter «сделано» also has nothing to agree with after «Makapix Editor». | Пиксель-арт не прощает ошибок, поэтому Makapix Editor измеряет всё. Сделано для пальцев на стекле. | Пиксель-арт не прощает ошибок, поэтому Makapix Editor измеряет всё. Создан для рисования пальцем по стеклу. |
| `patterns.sub` | low | «ластик может лечь по узору»: the eraser is a tool, it does not "lie" on a pattern; the English lists three actions (stroke, fill, erase). The second sentence's «всегда одного из двух точных цветов» is stiff; the app's own Dither page says «получает один из двух … цветов». | Любой штрих, заливка и ластик могут лечь по узору. У градиентов 16 видов дизеринга, и каждый пиксель всегда одного из двух точных цветов. | Любой штрих, заливка и стирание могут идти по узору. У градиентов 16 видов дизеринга, и каждый пиксель получает ровно один из двух цветов. |
| `brushes.sub` | low | The comma before «любого размера» copies the English comma; in Russian it detaches the attribute from the whole list and reads as a slip. A colon carries the meaning cleanly. | {toolPencil}, {toolBrush\|l}, три аэрографа, {toolEraser\|l}, {toolDodge\|l}, {toolBurn\|l} и {toolBlur\|l}, любого размера от 1 до 255. Чёткие пиксели или сглаженные края: решайте для каждого штриха. | {toolPencil}, {toolBrush\|l}, три аэрографа, {toolEraser\|l}, {toolDodge\|l}, {toolBurn\|l} и {toolBlur\|l}: любой размер от 1 до 255. Чёткие пиксели или сглаженные края, решайте для каждого штриха. |
| `animation.sub` | low | The tool name «Эхо» stands unmarked as the subject of a sentence; the glossary quotes a named feature inside a Russian sentence («Пульс»), and the listing quotes «Зеркало» и «По кругу». | … {toolEcho} повторит одну правку по всей анимации. | Выделите сотни кадров и измените их за один шаг. Задайте каждому кадру свою длительность. «{toolEcho}» повторит одну правку по всей анимации. |
| `emoji.sub` | low | The multiplication factor is written with a Latin letter x; Russian typography uses × (the slide copy already uses it in «Байер {n}×{n}»). | Ищите по названию. Ставьте в цвете. Увеличивайте до 8x. | Ищите по названию. Ставьте в цвете. Увеличивайте до 8×. |
| `hero.stats[0]` | low | «512 / PX ХОЛСТ» keeps the English word order (unit before noun as an attribute); read together it is «512 px холст». Russian puts the noun first. | PX ХОЛСТ | ХОЛСТ, PX |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| App Store `subtitle` | medium | A noun tacked on after a colon is not how a Russian subtitle is written; it reads as a search string, not a phrase. The natural genitive phrase fits the limit exactly (30). If the nominative forms were chosen on purpose for search matching, keep the current text and apply only the keywords row below, variant B. | Пиксель-арт и анимация: студия | Студия пиксель-арта и анимации |
| App Store `keywords` | medium | «пиксель» and «арт» repeat the two words of the subtitle's «Пиксель-арт» (the store splits on the hyphen), which the brief rules out and which wastes 12 of 100 characters. Russian users also type the Latin "pixel art" and «гиф». Variant A goes with the proposed subtitle (it keeps the base forms «арт» and «анимация», which the inflected subtitle no longer carries), 97 characters. Variant B goes with the current subtitle, 97 characters. | пиксельарт,пиксель,арт,графика,спрайты,аниматор,редактор,рисовалка,рисовать,8бит,ретро,gif,слои | A: пиксельарт,арт,анимация,спрайты,графика,редактор,рисовалка,рисовать,8бит,ретро,gif,слои,pixel,art  ·  B: пиксельарт,графика,спрайты,аниматор,редактор,рисовалка,рисовать,8бит,ретро,gif,гиф,слои,pixel,art |
| Play `fullDescription`, gradients bullet | low | «Градиенты 5 форм, до 8 цветов и 16 видов дизеринга»: the three items do not attach to «градиенты» the same way (genitive of quality, then «до …», then a count). A colon makes it a plain list. | • Градиенты 5 форм, до 8 цветов и 16 видов дизеринга | • Градиенты: 5 форм, до 8 цветов и 16 видов дизеринга |
| Play `fullDescription`, brushes bullet | low | Same stray comma before «любого размера» as on the slide. | • Карандаш, кисть, три аэрографа, ластик, осветление, затемнение и размытие, любого размера от 1 до 255 | • Карандаш, кисть, три аэрографа, ластик, осветление, затемнение и размытие: любой размер от 1 до 255 |
| Play `fullDescription`, adjustments bullet | low | «Уровни, HSV, яркость и контраст» reads as four things; «Яркость и контраст» is one tool. Quote the tool names as the Mirror / Wrap bullet does. | • Уровни, HSV, яркость и контраст для слоя, кадра или выделения | • «Уровни», HSV и «Яркость и контраст» для слоя, кадра или выделения |

## Closing note

Verdict: good, publishable copy. It is written in Russian rather than translated into it: the
headlines are well adapted («ЗДЕСЬ ЕСТЬ ВСЁ.», «А ПОТОМ ПОКАЖИТЕ.», «РИСУЕТ СЕБЯ САМ.», «Точно
туда, куда нужно.»), every numeral agrees with its noun, the glossary terms are used throughout
(холст, кадр, слой, узор, дизеринг, калька, повтор, таймлапс, работа, плеер, файл со слоями,
длительность кадра), the address is «вы», quotes are «…», and the bare word "Club" never appears
on its own. No high-severity finding: no superlative, no comparison, no competitor or platform
name, no em dash on the slides, no claim the English does not make, all length limits met.

Three things noticed that are not errors and need no change unless the owner wants one:

- `unlocked.sub` says «Без платных функций», which is a price word on a slide; it mirrors the
  English "No paywall" exactly, so it is the source's decision, not the translation's. A
  price-free wording, should the rule be applied strictly, is «Без закрытых функций».
- The Play short description drops the English "no ads" (74 of 80 characters; «без рекламы» does
  not fit beside «Полноценный»). An omission, not a false claim.
- The Play title's «пиксель-редактор» is a coined compound: understandable and exactly at the
  30-character limit, though the phrase people search for is «пиксель-арт».
