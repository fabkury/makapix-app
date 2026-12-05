# Questions and answers

Asked 2026-12-05, after reading ADR 0064, 0065 and 0066, `docs/live-layers/DESIGN.md`, the
Effect verbs in `crates/engine/src/session/parse.rs`, and request 10 (how a layered animation is
generated as DSL and built with `mkpx`).

## Round 1

### 1. File format

**Q.** The engine on main already has Live layers and Effects (v11 `.mkpx`, `MKPX_LIVE=1`).
Should the files actually use the feature, or only depict it with ordinary pixel layers?

- Real v11 + v10 twin (recommended): each animation is built with real Live layers and real
  Effects and saved as v11; a second copy with everything applied to pixels is saved as v10,
  which opens in today's 1.24.0 and looks identical.
- Real v11 only.
- Pixel layers only (v10).

**A.** Real v11 + v10 twin.

### 2. Concepts

**Q.** Which two concepts? The look follows the art (a hand-animated creature while Effects
switch on one after another); Keep live (the Draft, the Commit pill's third choice, then the
shape re-edited while its Effects keep up); Neon sign (an art piece made only of Live layers and
Effects); Layer sandwich (an exploded view of a layer stack).

**A.** The look follows the art, Keep live, and Neon sign. "I changed my mind: 3 alternatives,
total 6 output files."

### 3. Words

**Q.** Should words appear in the art? Symbols only (recommended), English labels, or you decide.

**A.** "You decide."

### 4. Canvas size

**Q.** One at 128 and one at 64 (recommended), both 64, or both 128?

**A.** One at 128, one at 64. (Asked when there were two; with three, the mapping is mine, see
"Decided without asking".)
