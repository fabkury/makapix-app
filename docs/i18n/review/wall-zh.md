# Wall slides and Editor-first listing: Simplified Chinese (zh) review

Reviewed: `docs/marketing/wall/src/copy/zh.json` (with the app words of `app_zh.arb` filled in,
and the ten built slides in `docs/marketing/wall/out/zh/play/`),
`distribution/listings/play/zh-CN.json`, `distribution/listings/appstore/zh-Hans.json`.

Limits, measured: Play title 21/30, short description 29/80, full description 1,059/4,000;
App Store subtitle 9/30, promotional text 73/170, keywords 81/100. All within limits.
Hard rules: no superlative or comparison, no competitor or platform name, no em dash in the
slide copy, no claim the English does not make. No breach found (see the closing note on
"付费解锁").

Adapted headlines, read with the number beside them:

- `全部` + `工具 / 随便用。` reads as "全部工具随便用。": natural, colloquial, keeps the idea
  (nothing locked). Good.
- `45` + `种图案， / 每一笔 / 都能用。` reads as "45 种图案，每一笔都能用。": natural, keeps
  the number and the idea. Good.
- `1024` + `帧。每帧 128 个图层。`, `97` + `款像素字体。`, `1800` + `个像素表情。`: each
  number takes the right measure word and reads as one phrase. Good.
- `1 PX` + `指哪里， / 就画 / 哪里。`: the phrase is right, the line break is not (below).
- `一样 / 都不少。`, `然后， / 秀出来。`, `作品会 / 自己画出来。`: good.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `color.sub` | medium | With the app words filled in, the list reads "色阶、HSV 和亮度和对比度": two 和 in a row, and the reader cannot tell where the third item starts. The listing already has the clean form. | `每个像素都有真正的 8 位透明度。{toolLevels}、HSV 和{toolBrightness}可调整图层、帧或选区。调色板以 .gpl 文件携带。` | `每个像素都有真正的 8 位透明度。{toolLevels}、HSV、{toolBrightness}，可用于图层、帧或选区。调色板可通过 .gpl 文件导入和导出。` |
| `color.sub` (last sentence) | medium | "以 .gpl 文件携带" is a word-for-word rendering of "travel as"; 携带 is not said of files. The app itself says 导入调色板 / 导出 .gpl. | `调色板以 .gpl 文件携带。` | `调色板可通过 .gpl 文件导入和导出。` (included in the row above) |
| `precision.reticles` (title) | medium | "精准准星" stutters (准准) and looks like a typing slip in large pixel type. 精确 also matches the card "精确大小" on the same slide. | `精准准星` | `精确准星` |
| `precision.wrap` (note) | medium | 拼贴 is first of all "collage". For a texture that repeats without a seam, artists and game developers say 无缝平铺 (or 无缝贴图). | `笔触从一边出去，再从另一边回来。无缝拼贴。` | `笔触从一边出去，再从另一边回来。无缝平铺。` |
| `precision.title` | low | Built slide: the break "就画 / 哪里。" cuts the verb from its object, so the eye reads "就画" alone. Two even lines read as the familiar 指哪儿打哪儿 pattern. | `["指哪里，", "就画", "哪里。"]` | `["指哪儿，", "画哪儿。"]` |
| `patterns.sub` | low | "擦除…来画" joins erasing to the verb "draw". "两种确切颜色之一" is translationese; the app's own Dither page says "两种颜色之一". | `每一笔、每次填充和擦除都可以透过图案来画。渐变有 16 种抖动，每个像素始终是两种确切颜色之一。` | `每一笔、每次填充和擦除，都可以透过图案完成。渐变有 16 种抖动，每个像素始终只取两种颜色之一。` |
| `animation.sub` | low | 回声 is an everyday noun; unmarked, "用回声把…" does not read as a tool name. The app quotes names in running text (“应用”, “开”). | `用{toolEcho}把一次修改应用到整段动画。` | `用“{toolEcho}”把一次修改应用到整段动画。` |
| `unlocked.strip` | low | "没有灰掉的。" is a dangling fragment. A full short sentence is as punchy and echoes the hero line "一样都不少". | `真实的工具栏。没有灰掉的。` | `真实的工具栏。一个都没灰。` |
| `precision.sizes` (note) | low | "都各不相同" is redundant (都 + 各). | `大小 6 就是 6 像素宽。从 1 到 255，每个大小都各不相同。` | `大小 6 就是 6 像素宽。从 1 到 255，每一档都不一样。` |
| `color.alpha` | low | "真透明度" is not a natural compound. | `真透明度` | `真正的透明度` |
| `animation.credit` | low | "动画作者：A、B 和 C，发布于…" makes the authors, not the animations, the thing published. | `动画作者：@Badguy、@m o n s t e r 和 @Fab，发布于 Makapix Club。` | `动画由 @Badguy、@m o n s t e r 和 @Fab 创作，发布于 Makapix Club。` |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| App Store `keywords` | medium | 像素 appears four times and is already in the subtitle (像素画); 动画 (in 逐帧动画) is in the subtitle too. 8位 duplicates 8bit. 再创作 is the app's word but nobody searches it; 二创 is the search term and is already there. The freed space can carry terms mainland users do type: 表情包 (animated GIF stickers), and the Latin pixel / sprite. 86 characters. | `像素,像素风,像素艺术,像素头像,逐帧动画,动图,GIF,绘画,画画,画图,画板,编辑器,精灵图,游戏素材,复古,8bit,8位,调色板,再创作,二创,涂鸦,图层` | `像素风,像素艺术,像素头像,逐帧,动图,GIF,表情包,绘画,画画,画图,画板,编辑器,精灵图,游戏素材,复古,8bit,调色板,二创,涂鸦,图层,pixel,sprite` |
| Play `fullDescription`, Editor list | medium | Same 拼贴 (collage) as on the slide. | ` • 镜像和环绕，用于对称绘画和无缝拼贴` | ` • 镜像和环绕，用于对称绘画和无缝平铺` |
| Play `fullDescription`, Editor list | medium | Same 精准准星 stutter as on the slide. | ` • 精准准星：在手指旁边瞄准，而不是被手指挡住` | ` • 精确准星：在手指旁边瞄准，而不是被手指挡住` |
| Play `fullDescription`, Files list | medium | Same "以 .gpl 文件携带" as on the slide. | ` • 调色板以 .gpl 文件携带` | ` • 调色板可通过 .gpl 文件导入和导出` |
| Play `fullDescription`, first paragraph | low | "从第一次点按起就全部开放" follows "from the first tap" word for word; a Chinese store text says 一打开就… | `所有工具从第一次点按起就全部开放：没有锁定的功能，没有广告，无需账号即可绘画。` | `所有工具一打开就全部可用：没有锁定的功能，没有广告，无需账号即可绘画。` |
| App Store `promotionalText` | low | Same sentence as above. 71 characters. | `34 种工具、1024 帧、128 个图层、97 款像素字体。所有工具从第一次点按起就全部开放，没有广告。画完之后，再分享到专为像素画而生的社区。` | `34 种工具、1024 帧、128 个图层、97 款像素字体。所有工具一打开就全部可用，没有广告。画完之后，再分享到专为像素画而生的社区。` |

## Closing note

Verdict: good, publishable copy after four medium wording fixes. It reads as written for a
Chinese store rather than translated: the adapted headlines ("一样都不少", "全部工具随便用",
"45 种图案，每一笔都能用", "作品会自己画出来", "然后，秀出来") are natural, keep each idea and
each number, and take the right measure word beside the big digits. Glossary terms are used
throughout (回应, 再创作, 发布, 图层, 帧, 画布, 抖动, 洋葱皮, 回放, 延时视频, 播放器, 拜耳),
address is 你, punctuation is full-width, and Chinese is spaced from Latin and digits.

The real problems are three phrases that occur on both a slide and the listing (精准准星,
无缝拼贴, 以 .gpl 文件携带), the double 和 in `color.sub` once the app words are filled in, and
the App Store keywords, which spend a fifth of their space repeating 像素.

Not entered as findings:

- `unlocked.sub` "没有付费解锁" contains 付费. It renders the English "No paywall" exactly, so it
  is the source's own wording and not a claim added in translation; if the campaign counts
  "paywall" as a price word, the English and every language need the same decision.
- `patterns.exact` "没有混合色" matches the app's Dither page ("不会出现混合色"); kept.
- "真实的工具栏 / 画笔选项栏 / 渐变选项栏" is slightly literal for "the real …" (实际的 would
  be the alternative) but clear and consistent across three slides; left to taste.
- Half-width parentheses around Latin license names in `type.credit` and the listing are the
  usual practice for Latin-only content.
