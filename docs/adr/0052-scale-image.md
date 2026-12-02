# Scale image resamples the whole document with one verb

**Decided and implemented 2026-12-01** (user decisions, from a short design interview).

**What.** ☰ → Canvas → **Scale image…** scales the whole artwork: the canvas and every layer of
every frame, in one undo step. It is the counterpart of **Resize canvas…**, which changes the
canvas and leaves the pixels alone. The Resize tool already scaled a layer, a selection or one
frame inside a fixed canvas; nothing scaled the document.

The engine side is one verb, `ScaleImage(w, h[, clean])`, with `w` and `h` the new canvas size
(clamped to 1..512) and `clean` an optional bool that asks for cleanEdge. The same size is a no-op
and records nothing. The selection is cleared, as Resize canvas and Crop canvas do, and returns on
Undo.

**Decisions.**

- **A verb that states the size, not a factor.** `ScaleImage(128, 96)` journals what the artist
  asked for and replays to exactly that canvas. A factor would need rounding rules for odd sizes
  and for the limits, and the dialog already resolves those before it issues the verb.
- **Nearest-neighbor by default, with a pure-integer map.** Each destination pixel reads the source
  pixel under its center: `sx = floor((2·dx + 1) · old / (2 · new))`. There are no floats on this
  path, so results are identical on every platform, an integer upscale is exact block replication,
  and scaling up by N then down by N returns the original bytes. Nearest never invents a color,
  which is what pixel art needs.
- **cleanEdge is the one alternative, and only when enlarging.** The switch reuses the Resize
  tool's sampler and its line width (`SetScaleCleanEdgeWidth`). cleanEdge reconstructs edges; it
  is not a minifier, so the engine ignores the flag when either side shrinks and the dialog
  disables the switch then. The switch starts off every time the dialog opens. Declined for now: a
  smooth (area-average) sampler for downscales. It blends new colors into the palette and is new
  engine code to pin; it can be added as another value of the third argument later.
- **The whole storage is scaled, gutter included.** The gutter is one canvas wide on each side, so
  storage is exactly three canvases across before and after. Resampling storage onto storage maps
  the old canvas exactly onto the new one, and pixels parked off-canvas scale with the picture
  instead of being dropped or left at their old size. Rotate canvas and Flip canvas treat the
  gutter the same way.
- **A compact dialog, no preview.** Width and Height ride the Resize canvas idiom (geared slider,
  tappable number). **Keep aspect ratio** is on by default; under it the partner side follows,
  rounded, and when it would leave 1..512 it is clamped and the moved side is re-derived, so the
  pair never drifts off the ratio at the limits. Preset chips ½×, 2×, 3×, 4× are exact multiples
  of the current size; one that is not a whole number of pixels or leaves the limits is shown
  disabled, never hidden, so the row does not reflow. A line shows old size → new size, the
  Club-size warning appears as in Resize canvas, and **Scale** is disabled until the size changes.
  Declined: a full-screen preview page like Crop canvas. One Undo is the remedy for a result the
  artist does not like.
- **Not repeatable.** Like the other whole-canvas verbs (ADR 0017), `ScaleImage` does not arm
  Repeat or enter the Echo strip.

**Consequences.** A new verb name that must parse forever (`ScaleImage`), listed in the replay
visible index and the action fuzz target. The memory budget applies through `edit_doc`: a scale
that would put the document over the hard cap is rolled back whole and reported as a refusal. At
512 with many frames and layers the verb is slow and there is no busy indicator, the same as the
other whole-canvas transforms (ADR 0021).
