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

A spec must be **canonical**: uppercase 8-digit hex, no spaces, decimal numbers without a
plus sign or leading zeros, values inside their ranges. The reader parses it, writes it back,
and refuses the file (`Corrupt`) if the two differ, so a file that loads re-saves to the same
bytes.

## 3. The content hash

`HEAD.content_hash` follows the v10 rule of conditional inclusion: a layer's Effects join its
hash only when the list is not empty (a `0xFE` byte, the count, then each Effect's switch byte
and its spec with a `u32` length). A document without Effects hashes exactly as it does in v10.

The cached look (the layer's pixels with its Effects applied) is derived: it is never stored
and never hashed.

## 4. Memory budget at load

A layer with Effects holds its look as well as its pixels, and the session bills both. The
loader builds the looks and counts the tiles they add beyond the tile dictionary; a file within
budget on pixels alone but over it with its looks is refused as `OverBudget`.

## Reference

Writer `encode_lyrx`, reader `decode_lyrx`, both in `crates/engine/src/io.rs`; the Effect spec
in `crates/engine/src/fx.rs`.
