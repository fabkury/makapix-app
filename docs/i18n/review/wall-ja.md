# Store identity review: Japanese (the Wall slides and the Editor-first listing)

Reviewed 2026-12-03 against `BRIEF-wall.md` and `docs/i18n/GLOSSARY.md`. Files:
`docs/marketing/wall/src/copy/ja.json` (with the built slides in `docs/marketing/wall/out/ja/play/`),
`distribution/listings/play/ja-JP.json`, `distribution/listings/appstore/ja.json`.

Checked and found clean: no hard-rule breach (no superlative, no comparison, no competitor or platform
name, no em dash, no claim the English does not make); all length limits hold (Play title 24/30, short
description 40/80, full description 1,375/4,000; App Store subtitle 13/30, promotional text 89/170,
keywords 91/100); glossary terms (作品, 投稿, リアクション, リミックス, プレーヤー, レイヤーファイル, 合成モード,
ディザ, 表示時間, オニオンスキン, リプレイ, タイムラプス) are used as the app uses them; full-width
punctuation and the Latin-word spacing rule are followed, with the one exception listed below.

The adapted headlines, read together with the number or word beside them:

- 「全部 / 最初から使える。」 reads as one natural phrase and keeps the idea of "ZERO locked tools".
- 「45 / 種類のパターンで描ける。」 reads naturally and keeps the number.
- 「255 PX / あらゆるストローク。」, 「1024 / フレーム。各128レイヤー。」, 「1 PX / 狙った場所に、正確に。」 and the
  three color rows (「5 種類のグラデーション」「8 色までのグラデーション」「10 種類の合成モード」) all read correctly.
- 「97 / ピクセルフォント。」 and 「1800 / ピクセル絵文字。」 do not: see the first two rows of the table.

## Slides

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| `type.title` (with `type.num`) | medium | Read as one phrase, 「97ピクセルフォント」 parses first as "a 97-pixel font" (97ピクセル + フォント), a size and not a count. The patterns and color slides avoid this with 種類の; this one needs the same counter. | `["ピクセルフォント。"]` | `["種類の", "ピクセルフォント。"]` |
| `emoji.title` (with `emoji.num`) | medium | Same misreading: 「1800ピクセル絵文字」 reads as "1800-pixel emoji". | `["ピクセル絵文字。"]` | `["種類の", "ピクセル絵文字。"]` |
| `precision.reticles` (title) | medium | The app never says レティクル: its own word for the reticle is 照準 (`helpPrecision`, `helpHold`, `tipSelectShape`), and the toggle is 精密モード. A user will not find "レティクル" in the app. | `精密レティクル` | `精密照準` |
| `patterns.sub` | medium | 「描くのも…消すのも、パターンを通せます」 is ungrammatical: the three のも topics have no predicate that fits パターンを通せます. Translationese of "pass through a pattern". | `描くのも、塗りつぶすのも、消すのも、パターンを通せます。グラデーションのディザは16種類。どのピクセルも、必ず2色のどちらかです。` | `描く、塗りつぶす、消す。そのすべてにパターンを使えます。グラデーションのディザは16種類。どのピクセルも、必ず2色のどちらかです。` |
| `unlocked.sub` | low | 「課金による機能解放なし」 is stiff next to the two short phrases around it, and 課金 is the closest thing to a price word on the slides (the English "paywall" is of the same kind, so this is not a breach beyond the source). The listing already says it more plainly as 機能のロック. | `広告なし。課金による機能解放なし。アカウントなしで描けます。アプリもサーバーもオープンソースです。` | `広告なし。機能のロックなし。アカウントなしで描けます。アプリもサーバーもオープンソースです。` |
| `unlocked.extra` (first tile) | low | The tile 「全部 / 使える」 repeats the headline 「全部 最初から使える。」 word for word on the same slide; the English varies (ZERO locked / ALL OPEN). A tile that pairs with 「広告 / なし」 carries the "zero locked" idea the headline gave up. | `["全部", "使える"]` | `["ロック", "なし"]` |
| `precision.sizes` (note) | low | 「すべて違うサイズです」 is a tautology ("every size is a different size") and loses the point of "every size is its own". | `サイズ6は幅6ピクセル。1から255まで、すべて違うサイズです。` | `サイズ6は幅6ピクセル。1から255まで、1つ刻みで選べます。` |
| `color.alpha` | low | The sub line of the same slide says 本物の8ビットアルファ; the label says 真の. One word for one idea. | `真のアルファ` | `本物のアルファ` |
| `replay.sub` | low | 「動画のように動かして」 is vague for "scrub": 動かす does not say that the reader drags back and forth through time. | `Makapix Editor はすべてのストロークを記録します。リプレイを動画のように動かして、タイムラプスを共有しましょう。` | `Makapix Editor はすべてのストロークを記録します。リプレイを動画のようにシークして、タイムラプスを共有しましょう。` |

## Listing

| key or field | severity | problem | current | proposed |
|---|---|---|---|---|
| App Store `subtitle` | medium | アニメ on its own means anime (the genre) first; 「ドット絵とアニメのスタジオ」 can read as "pixel art and anime studio". Every other text says アニメーション, and it fits (17/30). | `ドット絵とアニメのスタジオ` | `ドット絵とアニメーションのスタジオ` |
| App Store `keywords` | medium | ドット repeats the subtitle's ドット絵, and アニメーション repeats the subtitle once it is corrected as above (GIFアニメ already covers アニメ). The freed space is better spent on terms people type: お絵描き (the kanji spelling, as common as お絵かき) and アニメ作成. 90/100 characters. | `ピクセルアート,ドット,アニメーション,パラパラ漫画,GIFアニメ,お絵かき,イラスト,エディタ,エディター,スプライト,ゲーム素材,レトロ,8bit,アイコン,パレット,リミックス` | `ピクセルアート,アニメ作成,パラパラ漫画,GIFアニメ,お絵かき,お絵描き,イラスト,エディタ,エディター,スプライト,ゲーム素材,レトロ,8bit,アイコン,パレット,リミックス` |
| Play `shortDescription` | medium | The English ends with "no ads"; the Japanese drops it although half the limit is unused. It is one of the three claims of the line. 48/80 characters. | `ドット絵とアニメーションの本格エディター。34のツールがすべて最初から使えます。` | `ドット絵とアニメーションの本格エディター。34のツールがすべて最初から使えて、広告もありません。` |
| Play `fullDescription`, precision bullet | medium | Same term as the slide: the app says 照準, not レティクル. | ` • 精密レティクル：指の下ではなく、指の横で狙える` | ` • 精密照準：指の下ではなく、指の横で狙える` |
| Play `fullDescription`, patterns bullet | low | 「消すに使える」 (dictionary form + に) is rough. | ` • 描く、塗りつぶす、消すに使える45種類のパターン` | ` • 描く・塗りつぶす・消すのすべてに使える45種類のパターン` |
| Play `fullDescription`, canvas bullet | low | A space after 最大 before the first number but not before the second; the glossary puts no space around a number in Japanese text. | ` • キャンバスは最大 512×512、最大1024フレーム、1フレームあたり最大128レイヤー` | ` • キャンバスは最大512×512、最大1024フレーム、1フレームあたり最大128レイヤー` |
| Play `fullDescription`, Makapix Club bullets | low | These three bullets end in the plain する form, which reads as an instruction; every other bullet states what one can do (使える, 選べる, 開ける, 動かせる). | ` • Makapix Editor から、ドット絵のためのコミュニティへそのまま投稿する\n • アーティストをフォローし、リアクションやコメントをする\n • リミックス：共有された作品をエディターで開き、元の作品を明記して自分のバージョンを投稿する` | ` • Makapix Editor から、ドット絵のためのコミュニティへそのまま投稿できる\n • アーティストをフォローし、リアクションやコメントができる\n • リミックス：共有された作品をエディターで開き、元の作品を明記して自分のバージョンを投稿できる` |
| Play `fullDescription`, Makapix プレーヤー bullets | low | The only bullets written in です／ます (all others are terse), and a bare "Club" that a store reader has not yet learned to read as the product name. | ` • Makapix プレーヤーは、Club の作品をそのまま表示するディスプレイ機器です\n • プレーヤーに表示される作品は Club からリアルタイムで更新されます` | ` • Makapix プレーヤーは、Makapix Club の作品をそのまま表示するディスプレイ機器\n • プレーヤーの作品は Makapix Club からリアルタイムで更新される` |

## Verdict

Good, publishable Japanese: it reads as written for a Japanese store, not translated, and the adapted
headlines 「全部 / 最初から使える。」 and 「45 / 種類のパターンで描ける。」 work well. No high-severity finding and no
rule breach. Seven medium items are worth fixing before upload: the two count headlines that read as a
pixel size (97, 1800), レティクル where the app says 照準 (slide and listing), the ungrammatical pattern
sentence, アニメ in the App Store subtitle (with the keyword change that follows from it), and the dropped
"no ads" in the Play short description. The low items are polish. The two-line titles proposed for the
type slide need a look at the built slide, since the current titles sit on one line beside the number.
