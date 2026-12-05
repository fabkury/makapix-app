# The Eraser gets an Intensity

**Decided and implemented 2026-12-01** (user decisions, from a short design interview).

**What.** The Eraser's tool-options row has a second slider, **Intensity**, from 1 to 255. At 255,
the default, it is the hard eraser the tool always was: a fully covered pixel becomes fully
transparent. Below 255 one stroke removes that share of the alpha a pixel has and keeps its color,
so a soft eraser fades pixels instead of deleting them, and stroke after stroke fades them further.

The engine side is one setting verb, `SetEraseIntensity(1..255)`, and one line of math in the coat.
With `c` the coat's coverage at a pixel (255 in the body of the stroke, fractional on an AA rim)
and `k` the Intensity:

```
e      = round(c × k / 255)            the effective coverage
alpha' = round(alpha × (255 − e) / 255)
```

RGB is untouched while any alpha remains. At `k = 255`, `e = c`, which is the formula the Eraser
already had (ADR 0008): the hard eraser and its AA rim are byte-identical, and the AA-OFF pins do
not move.

**Decisions.**

- **The name is Intensity.** It is the label the Airbrush, Dodge, Burn and Blur sliders carry, with
  the same 1 to 255 range, so the row reads the same across the coat tools and no string is new.
  Declined: Opacity (the Photoshop, Procreate and Krita word for this, but in this app it reads as
  the layer's Opacity, and more "opacity" meaning more transparency is backwards), Strength (a
  second word for the same kind of control), and Hardness (in every other program that is the
  softness of the edge, not the amount erased).
- **Proportional, not subtractive.** One coat multiplies the alpha by `1 − k/255`. This is the
  destination-out erase that Photoshop, Krita, GIMP and Procreate use for an eraser's opacity: half
  Intensity makes any pixel half as visible, whatever its alpha was, and gradients keep their shape
  as they fade. It is also the math the AA rim already used, so Intensity and rim coverage compose
  by a plain product. Declined: subtracting a fixed number of levels (tidy steps on opaque pixels,
  but faint pixels vanish in one stroke and soft edges clip), and a ceiling ("erase down to", which
  cannot fade something step by step).
- **One coat per stroke.** The Eraser is a single-coat tool (ADR 0007): scrubbing inside one stroke
  does not deepen it, each new stroke does. There is no flow or build-up control.
- **A stroke always makes progress.** Rounding alone would park a faint pixel (alpha 1 at half
  Intensity rounds back to 1, and at Intensity 1 nothing below alpha 128 would move). In the body of
  a soft stroke (`c = 255`, `k < 255`) a coat that would leave the alpha unchanged takes one level,
  so repeated strokes always reach full transparency. AA rim pixels keep the plain rounding, and
  the hard eraser never takes this path.
- **Session-only, opening on 255.** Every launch starts with the hard eraser, so nobody meets an
  eraser that "barely works" because of a slider moved days ago. Declined: remembering the value.
- **A setting of its own.** The shell has always sent `SetIntensity` on every tool select, with 25
  for the Eraser, and the Eraser never read it. Reading that field now would replay every existing
  journal's erases at a tenth of their strength, so the Eraser has its own field and verb.
- **Placement.** The slider comes after Size and Shape and before the AA chip, the order the Blur
  row has. Declined: after the AA chip (the first build, moved the same day).

**Consequences.**

- **Stroke Draft (ADR 0046).** An open Eraser Draft is one coat with one strength: it reads the
  Intensity live, like the Dodge/Burn strength and the Blur Intensity, and the preview follows the
  slider.
- **Repeat and Echo (ADR 0044, 0049).** The record keeps the Intensity the step was made with next
  to its coverage, frozen: Repeat erases the same shape by the same amount. Scope and selection are
  still read at Repeat time. The coverage stays the packed 1-bit shape for a hard-edged stroke at
  any Intensity, because the Intensity is applied when the coat resolves, not when it is laid.
- **Frame scope (ADR 0043).** Each layer of the frame loses the same share of its alpha, so where
  layers overlap the composite keeps a little more than one flattened layer would.
- **Preview equals commit** by construction: both go through `StrokeCoat::resolve`.
- No journal epoch bump: the verb is new, so an older build skips its line on replay and erases
  hard. Journals recorded before this change carry no `SetEraseIntensity` and replay at 255, as
  they were drawn. No `.mkpx` or FFI change.

**Amended 2026-12-05 by ADR 0068 (remembered tool settings):** the Eraser Intensity is no longer session-only; it is remembered across restarts. ☰ → View → Reset tool settings is the way back to the default.
