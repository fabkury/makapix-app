# Onion skin ghosts the frames' own pixels, and is set in the Onion tool

**Decided and implemented 2026-12-14** (user request, after a pixel artist's feedback: "The Onion
tool, in its current form, is hardly useful at all"). Engine: `render::onion_ghosts`,
`render::Underlay`, `crates/engine/src/session/onion.rs`. FFI: `mkpx_set_onion`,
`mkpx_display_flip`. Shell: the `Onion` tool's options row (`_onionToolRow` in
`editor_page.controls.dart`). Closes item A8 of `docs/editor-gaps/INVENTORY.md` and goes past it.

**Why.** Onion skin drew one flat red or blue silhouette of the frame on each side, beneath the
whole active frame. Three things made it close to useless:

- A silhouette has no interior: no eyes, no limbs, no shading to line the next pose up against.
- It lay under the frame, so the frame's own opaque pixels hid it. On artwork with a filled
  background the silhouette was a canvas-wide rectangle, entirely covered. Nothing showed.
- It flattened every layer, so a static background layer counted as "present" everywhere.

It also had no settings and nowhere to put one: the tile was a bare toggle.

**What the engine draws.** The ghosts are the neighbor frames' own pixels, flattened into one
picture and laid into the active frame's layer stack as if they were a layer.

| Setting | Values | Default |
|---------|--------|---------|
| Before, After | 0 to 3 frames each | 1 and 1 |
| Opacity | of the nearest ghost; a ghost `d` frames away shows at `1/d` of it | 50% |
| Tint | colors pulled halfway to red (before) and blue (after), or the frames' own colors | on |
| Scope | **Frame**: the whole neighbor. **Layer**: only its layer at the active layer's index | Layer |
| Placement | **Behind** or **In front** | Behind |

Placement and scope together decide where the picture sits in the stack:

- Behind, Frame: beneath every layer of the active frame.
- Behind, Layer: just beneath the active layer. This is the case that fixes filled backgrounds:
  the figure layer's ghost lies over the active frame's own background.
- In front (either scope): over the whole frame. The only placement that shows on fully opaque,
  single-layer art.

The neighbors are the frames that play, walking away from the active one and wrapping around the
roll (loop-wrap and the hidden-frame rule of ADR 0082 are unchanged). A frame is ghosted once: in
a short roll the two walks meet, and the nearer side keeps the frame, Before on a tie.

**The flip.** `mkpx_display_flip` returns the nearest frame before (or after) the active one,
alone and at full strength, in the shape `mkpx_display` returns. The shell's **Peek** button shows
it while held.

**What the shell offers.** `Onion` is a selectable, shell-only tool like Mirror (ADR 0054) and
Wrap (ADR 0057): selecting it sends no `SelectTool`, its canvas is inert, and its tile stays lit
(amber) while another tool draws. Its options row holds, left to right: **Off / On**, the
**Before** and **After** steppers, **Opacity**, **Frame / Layer**, **Behind / In front**, the
**Tint** chip, and **Peek**.

**Decisions.**

- **View state, not a verb.** The settings reach the engine through one FFI setter and the
  display fetch. No DSL verb, no Journal line, no undo, nothing in `.mkpx`, nothing exported. A
  Replay is the same with onion skin on or off.
- **A tap on the tile selects the tool; it no longer toggles.** That is the price of an options
  row, and it matches Mirror and Wrap. The one-press toggle lives on at the keyboard: **N** still
  switches onion skin with any tool selected (`onion.toggle`), and `tool.onion` moved to **Alt+N**.
- **Layer scope matches by stack index.** Each frame has its own layer stack with its own layer
  ids, so there is no identity to match on; frames made by duplication share their structure by
  index. A neighbor with no layer at that index, or a hidden one, adds nothing.
- **Never none on both sides.** Taking the last side to 0 gives the other side one frame.
- **The settings are remembered; on/off is not.** How onion skin draws is a tool setting (ADR
  0068). On/off stays a view toggle that is off at every editor open (user decision 2026-12-05).
- **Hiding the tile turns onion skin off** (the rule ADR 0018 gave the toggle) and now also
  leaves the tool, as for Mirror and Wrap. N can still switch it on with the tile hidden, as
  before.
- **The ghosts are cached.** The flattened picture is kept, keyed by the settings and the content
  hashes of what it was made from, so a stroke on the active frame (one display fetch per pointer
  move) does not flatten up to six neighbors again each time.
- **Peek is a raw press**, not a tap recognizer: inside the scrolling options row a tap would
  wait to see whether the finger scrolls. It is dimmed, with no control tip, when no other frame
  plays.

**Defaults, and who chose them.** Real pixels with Layer scope as the default was the
recommendation the user accepted. The rest are implementation choices not yet reviewed by the
user: 50% opacity, tint on, the `1/d` falloff, the cap of 3 per side, the name "Peek", the tint
colors, Alt+N.

**Not done.** The settings have no place in a Preferences screen (there is none, item B14). Peek
looks back only; the engine can flip forward too. Nothing was checked on a device.

**Tests.** `crates/engine/src/session/onion.rs` (what the ghosts look like),
`app/test_engine/editor_onion_tool_test.dart` (the tool on the real editor).
