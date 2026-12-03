# Translation review: Copy to other frames (2026-12-03)

The eight new messages of the layer sheet's "Copy to other frames" section and its placement
dialog (`layerCopyToOtherFrames`, `layerCopyBefore`, `layerCopyAllOthers`, `layerCopyAfter`,
`copyPlacementTitle`, `copyPlacementPrompt`, `copyPlacementTop`, `copyPlacementBottom`) and the
shortened `layersCopyHelper`. One fresh reviewer per language, given the English, the
translation, where each message appears, `BRIEF.md` and the glossary; never the translator's
reasoning. Portuguese: no findings.

| lang | key | severity | problem | current | proposed |
|---|---|---|---|---|---|
| de | layerCopyAfter | medium | "Danach" is purely temporal ("afterwards") and uneven beside "Davor"; the strip's own word is positional (`framesRepeatAfter` "Dahinter wiederholen"). | Danach | Dahinter |
| de | copyPlacementTop | low | The prompt asks "Wohin …?"; the static form answers "Wo?". `layersToTop` is "Ganz nach oben". | Ganz oben | Ganz nach oben |
| de | copyPlacementBottom | low | Same; `layersToBottom` is "Ganz nach unten". | Ganz unten | Ganz nach unten |
| es | copyPlacementBottom | medium | "Debajo" needs a reference ("under what?") and can read as "just under the current layer"; it does not answer "¿En qué parte…?". `layersToBottom` names "la parte inferior". | Debajo | En la parte inferior |
| es | copyPlacementTop | low | Changes with its partner so the two answers stay parallel. | Encima | En la parte superior |
| fr | copyPlacementTop | low | Not a matched pair with "Tout en bas"; the Layers page says "tout en haut" / "tout en bas". | Au sommet | Tout en haut |
| ja | layerCopyAfter | low | The strip says 後ろ for "after" (`frameNewAfter`, `framesInsertAfter`); a bare 後 leans temporal. | 後 | 後ろ |
| ja | copyPlacementPrompt | low | レイヤーのどこに can read as "where inside the layer"; the stack is 重ね順 (`sectionStack`). | 各フレームのレイヤーのどこに追加しますか？ | 各フレームの重ね順のどこに追加しますか？ |
| ru | copyPlacementBottom | medium | «Вниз» is "downward", the shipped word for a one-step move (`moveDown`); the bottommost position is «В самый низ» (`layersToBottom`). | Вниз | В самый низ |
| ru | copyPlacementTop | low | Pairs with the answer above; `layersToTop` is «На самый верх». | Наверх | На самый верх |
| ru | copyPlacementPrompt | low | Verbless «Куда в стопке…» mixes a directional word with a locative. | Куда в стопке слоёв каждого кадра? | В какое место стопки слоёв каждого кадра? |
| zh | layerCopyBefore | low | Alone on a button 之前 reads first as "previously"; the strip says 前面 / 后面 (`frameNewAfter`). | 之前 | 前面 |
| zh | layerCopyAfter | low | Same. | 之后 | 后面 |

## Systemic notes

- **Before / After are positions on the strip, not times.** de, ja and zh had a temporal word
  where the shipped frame messages use a positional one; es, fr, pt and ru read correctly beside
  the arrows.
- **The two answers reuse the Layers page's top / bottom wording** (`layersToTop`,
  `layersToBottom`) in every language now, so "bottom" cannot be read as "one layer lower".
- **`layersCopyHelper` lost its final period** in all eight languages: with its second sentence
  gone it is a twin of `framesRangeHelper`, which has none (noted by five reviewers).
- **Two shipped subtitles were stale**, found by the fr and pt reviewers: `layersCopyToFramesSub`
  and `layersCopyOneFrame` still promised "on top". Both were rewritten in all eight languages
  and sent back to the same reviewers. One finding: de `layersCopyToFramesSub`, medium, the
  directional "Ganz nach oben oder ganz nach unten im Stapel" clashes with the static "im
  Stapel" in a line that describes a place; now "Ganz oben oder ganz unten im Stapel jedes
  gewählten Frames".

**Applied 2026-12-03:** all fourteen findings.
