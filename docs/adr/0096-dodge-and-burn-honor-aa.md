# Dodge and Burn honor the shared AA switch

**User decision, implemented 2026-12-17.** Extends ADR 0007 (single-coat strokes) and ADR 0008 (AA).
Engine: `Session::paint_ctx` and the Dodge/Burn arm of `StrokeCoat::resolve`. Shell: `_kAaBrushTools`
in `editor_page.dart`.

**What.** A round Dodge or Burn brush larger than one pixel gets a soft rim while AA is on. The AA chip
follows Intensity in their options row, as on the Blur row. Size 1 and the Square brush stay hard.

- **The switch is the shared one** (user decision), as ADR 0008 set for every AA tool. An artist who
  already has AA on gets soft Dodge and Burn strokes after updating, without touching anything.
- **The rim mixes colors, it does not scale the shift.** A rim pixel is mixed from its own color toward
  its fully shifted color by the coverage. Scaling the value shift instead was rejected: value clamps at
  black and white, so near either end a part of the shift already reaches the clamp and the rim would
  come out hard.
- **Alpha is never touched**, so no new translucent pixels appear, and GIF export has nothing more to
  threshold.
- **AA off is unchanged.** Full coverage gives exactly the shifted color. Four pins in
  `crates/engine/tests/aa_off_pins.rs`, taken before the change, hold it.

**Consequences.**

- A soft rim adds in-between shades, so a stroke makes more new colors than a hard one.
- Old Journals recorded with AA on replay their round Dodge and Burn strokes with a soft edge. The
  Journal epoch is 14 (ADR 0015).
- The AA control tip spoke of "partly transparent pixels", which is wrong for these two. It now says
  "in-between shades", in all eight languages. The seven translations were not reviewed by a second
  reader.

**Tests.** `coat.rs` (`aa_dodge_and_burn_fade_at_the_rim_only`), `session.rs`
(`dodge_and_burn_follow_the_shared_aa_flag`), `app/test_engine/editor_dodge_burn_aa_test.dart`.
