# .mkpx v11: what it adds to v10

**Status: unreleased.** Written and read only by a build made with the `-Live` switch (ADR
0064, ADR 0065). Every other build reads and writes v10 exactly as
`mkpx-format-spec-v10.md` describes, and refuses a v11 file as an unsupported version.

v11 is v10 with two differences. Everything this page does not mention is unchanged, including
byte determinism: one document has one v11 encoding.

## 1. The version number

`HEAD.version` is `11`. A v11 writer writes 11 for every document, whether or not it uses
anything new (ADR 0065: the version, not the content, decides who can open a file).

A v11 reader also reads v10 files. There is no migration step: a v10 file is a v11 document in
which no layer has an extension.

## 2. The `LYRX` chunk: per-layer extensions

One optional chunk, placed directly after `FRMS`. Its **critical bit is set**, so a reader that
does not know it refuses the file instead of opening it without its Effects. It is absent when
no layer has an extension. A file whose `HEAD.version` is 10 must not carry it.

```
LYRX payload
  varint  entry_count            ≥ 1
  entry × entry_count, ascending by (frame_index, layer_index):
    varint  frame_index          0-based, in FRMS order
    varint  layer_index          0-based, bottom first, in FRMS order
    varint  byte_length          of the sections that follow; ≥ 1
    section × n, ascending by tag, each tag at most once:
      u8      tag
      varint  byte_length
      bytes   body
```

A layer is named by position, not by id: layer ids repeat across duplicated frames.

Section bodies are length-prefixed so a later addition does not need a new version, but an
**unknown tag is refused** like an unknown critical chunk: a section changes what the layer is.

### Tag 1: Effects

```
u8   count                       1 ..= 16
effect × count, in list order:
  u8   on                        0 or 1
  str  spec                      varint length + UTF-8, the canonical Effect spec
```

The **spec** is the text form the DSL uses, comma-separated, kind first:

| Kind | Spec | Ranges |
|---|---|---|
| Outline | `outline,#RRGGBBAA,outside\|inside,round\|square,WIDTH` | width 1 to 64 |
| Drop shadow | `shadow,#RRGGBBAA,DX,DY` | each offset -512 to 512 |
| Color overlay | `color,#RRGGBBAA,BLEND` | a layer blend mode name |
| Gradient overlay | `gradient,KIND,X0,Y0,X1,Y1,OPACITY,BLEND,linear\|smooth,DITHER,#RRGGBBAA@T,…` | canvas pixels -4096 to 4096; opacity 0 to 255; 2 to 32 stops (16 until 2026-12-07), positions in thousandths, ascending |
| HSV | `hsv,H,S,V` | hue in tenths of a degree, -1800 to 1800; the others in thousandths, -1000 to 1000 |
| Levels | `levels,LOW,GAMMA,HIGH` | low 0 to 254, high above low up to 255, gamma in thousandths 100 to 10000 |
| Brightness and contrast | `bc,BRIGHTNESS,CONTRAST` | -255 to 255; contrast in thousandths, 0 to 4000 |
| Invert | `invert` | |
| Palettize | `palettize,INDEX,plain\|dither,#RRGGBBAA,…` | the index of the palette followed (in `UPAL` order), or -1 for none; then the colors it holds, 0 to 256 |
| Transform | `transform,PX,PY,DX,DY,SX,SY,ROT,KX,KY,none\|h\|v\|both,plain\|clean,WIDTH` | pivot in half pixels, -4096 to 4096; offset -2048 to 2048; scales in thousandths, 100 to 16000; rotation in milliradians, 0 to 6282; skews in thousandths, -4000 to 4000; cleanEdge width in thousandths, 0 to 2000 |

A layer carries at most one Transform; a second is `Corrupt`.

A spec must be **canonical**: uppercase 8-digit hex, no spaces, decimal numbers without a
plus sign or leading zeros, values inside their ranges. The reader parses it, writes it back,
and refuses the file (`Corrupt`) if the two differ, so a file that loads re-saves to the same
bytes. The ranges above are a summary; `EffectKind::parse` in `crates/engine/src/fx.rs` is the
authority.

### Tag 2: Live settings

The whole section body is one UTF-8 string, the canonical Live spec (no length prefix of its
own; a Text layer's words can be long). Present only on a Live layer.

| Kind | Spec |
|---|---|
| Shape, Line | `shape,KIND,AX,AY,BX,BY,ROT,TIP,#RRGGBBAA,fill\|hollow,LINE_WIDTH,aa\|crisp,SYM,AXIS_X,AXIS_Y,WRAP` |
| Text | `text,X,Y,DATA` |
| Emoji | `emoji,X,Y,DATA` |
| Gradient (ADR 0074) | `gradient,KIND,X0,Y0,X1,Y1,linear\|smooth,DITHER,#RRGGBBAA@POS,…` |
| Curve (ADR 0095) | `curve,NODES,#RRGGBBAA,LINE_WIDTH,aa\|crisp,SYM,AXIS_X,AXIS_Y,WRAP,X,Y,…` |

`KIND` is `Line`, `Rectangle`, `Ellipse` or `Triangle`; the endpoints are canvas pixels; `ROT`
is milliradians and `TIP` the triangle's apex skew in thousandths; `SYM` and `WRAP` are `off`,
`h`, `v` or `both`, and each mirror axis is a pixel column or row, or `c` for the center.

For a Gradient layer `KIND` is `Linear`, `Reflected`, `Radial`, `Diamond` or `Conical`; the two
endpoints are canvas pixels, -4096 to 4096; `DITHER` is the `SetGradientDither` token (`0` for
none); there are 2 to 32 stops (16 until 2026-12-07; an earlier build refuses a file whose gradient
holds more), each a color and a position in millionths. A reader that does
not know a kind refuses the file, so a build from before 2026-12-07 cannot open a file that holds
a Gradient layer.

For a Curve layer the numbers after `WRAP` are a chain of cubic Bézier segments: the first point,
then two control points and an end per segment, at most 256 segments, in sixteenths of a canvas
pixel counted from the center of the top-left pixel (-524288 to 524288). `NODES` is one digit per
point of the curve: one more than there are segments, or as many for a closed curve, which must
end where it began. A digit says which arms the artist set, 1 toward the previous point and 2
toward the next, plus 4 at a corner; it is for the editor, and the picture does not depend on it.
A build from before 2026-12-17 cannot open a file that holds a Curve layer.

`DATA` is lowercase hex of up to 64 KiB of bytes the engine never reads: the editor's own
settings for the layer (as built, a small JSON object: the words, the font and its spacing for
a Text layer; the emoji and its scale for an Emoji layer). `X`, `Y` is the top-left of the
drawn block on the canvas, -4096 to 4096.

**Every Live layer also stores its pixels**, in `FRMS`, like any layer. For a Shape or Line
layer they are exactly what the settings draw, and so they are for a Gradient or a Curve layer. For a Text or Emoji layer they are the last
drawing, a working copy: the editor draws the layer again from `DATA` when it opens the file
(ADR 0065). A reader that knows nothing of fonts still shows the picture.

## 3. The content hash

`HEAD.content_hash` follows the v10 rule of conditional inclusion: a layer's Effects join its
hash only when the list is not empty (a `0xFE` byte, the count, then each Effect's switch byte
and its spec with a `u32` length), and its Live settings only when it has them (a `0xFD` byte,
then the spec with a `u32` length). A document with neither hashes exactly as it does in v10.

The cached look (the layer's pixels with its Effects applied) is derived: it is never stored
and never hashed.

## 4. Memory budget at load

A layer with Effects holds its look as well as its pixels, and the session bills both. The
loader builds the looks one by one and counts the tiles each adds beyond what the file already
holds; it stops and refuses the file as `OverBudget` the moment the total crosses the budget,
so a small file cannot make it hold more than the budget even for a moment. Layers that show
the same thing (same pixels, same Effects) share one look.

## Reference

Writer `encode_lyrx`, reader `decode_lyrx`, both in `crates/engine/src/io.rs`; the Effect spec
in `crates/engine/src/fx.rs`.
