# History details: a step says how its tool was used

**Decided and implemented 2026-12-06** (user request; a two-round interview, then a second
request the same day that reversed one answer: see "Strokes"). Engine: `detail`
on every `history::Record`, `Session::history_detail` and the verb `StepNote`
(`crates/engine/src/history.rs`, `session/parse.rs`), a third element per step in
`mkpx_history_json`. Shell: `app/lib/editor/history/history_detail.dart` (the words),
`history_sheet.dart` (the rows). No `.mkpx` change, no journal epoch bump. Builds on ADR 0063.

**What.** A row of the History list was only the name of the operation: "Flip", "Layer
options", "Text". It now also says how the operation was used, on a second line under the name,
and wears the icon of the tool that made it:

    [flip]  Flip                      [text]  Text
            Horizontal · Frame                HELLO

**User decisions.**

- **The rule: every operation shows its parameters, unless that is too much to display.**
- **Commands.** A row shows which variant of a command ran (Flip · Horizontal; Select ·
  Select all; Layer options · Hide), its values (Rotate · 90°; Resize canvas · 64×64 →
  128×128; Frame duration · 120 ms), what was typed (the words of a Text, the emoji, a
  layer's new name), and the colors of the commands whose parameter IS a color, as swatches
  (Replace color · ■ → ■; Outline · ■).
- **Strokes.** First declined, then asked for: a stroke, figure or fill shows its color as a
  swatch, its size, and its Intensity, and the Bucket and the Eraser also show their own
  options when on. Declined: the modifiers shared by many tools (Anti-alias, Pattern, Mirror,
  Wrap, Pixel perfect, Protect pixels, Stroke Draft), and the layer name.
- **Defaults are hidden.** The color and the size always show. Anything else shows only when
  it is the tool's own parameter or is off its default.
- **Too much: priority order, then the ellipsis.** Parts come most important first (color,
  size, Intensity, options) and the line is cut at the end.
- **A run of strokes is summed up parameter by parameter**: the distinct colors as swatches,
  each number as its range, then the options any step had ("■■■ · 3–5 px · Square"). At most
  six swatches. Runs of commands keep the list of distinct details.
- **Two lines only when needed.** A step with nothing to say stays one 44 px line; one with a
  detail is 56 px.
- **Runs stay.** A run still collapses steps of one operation on one frame, whatever their
  details. Its row shows the detail when every step shares it, and otherwise the distinct
  details, newest first, with a comma between them ("Horizontal, Vertical"). Opening the run
  shows each step's own.
- **An icon where the tool has a tile.** Steps of commands with no tile (layer and frame
  commands, Clear, Import) have none.
- **The icon replaces the ▶ mark.** The current row is the one with the blue background and
  the bold name; its icon is blue too.

**How a step gets its detail.** A detail is a short list of parts, each `kind:value`:
`k:h` (a keyword), `deg:90`, `ms:120`, `c2:#FF0000FF,#00FF00FF`, `text:HELLO`
(`history::Record::detail` lists the kinds). The engine never shows a part and the shell never
shows one raw: `history_detail.dart` turns each kind it knows into words and leaves the rest
out. The parts do not depend on the operation, so a newer engine can say more without a shell
that says nonsense.

A detail comes from one of five places:

- A verb that acts as a tool (a stroke, a figure, a tap, a fill) sets `Session::detail_tool`,
  and the detail is read from the tool's settings when the edit begins or the record is made
  (`Session::tool_detail`, `paint_detail`). Nothing is formatted per pointer move. A Stroke
  Draft gives the settings its coat was painted with.
- `Session::history_detail` reads it off the verb, next to `history_op`, and `exec` stores it
  in `Session::detail`. An edit keeps the detail it BEGAN with (`EditScope::detail`), as it
  keeps its name, so a stroke that another verb's settle commits does not take that verb's.
- A Move, Rotate or Scale draft gives its own at the commit: the value is the draft's.
- `RepeatOp::history_detail` gives it for a Repeat or an Echo, from what the operation froze.
- `Record::derived_detail` reads two off the record when the list is written: both canvas
  sizes of a step that changed the size, and the count when a step added or removed more than
  one frame or layer. No verb has to hand these over, and they are always exact.

**Text and Emoji.** The engine stamps a mask or a sprite and never sees the words or which
emoji it was. The shell says so with `StepNote(words)` right before the stamp or the Keep live.
The next such verb takes the note; any other verb in between leaves it. The shell sends it
outside the Journal: a Replay has no History list, and typed words stay out of the recording.
A repeated Text step has no note and is a plain "Text".

**What each stroke says.** Pencil, Line: color, size. Brush: color, size, Square when the
brush is square. Airbrush: color, size, Intensity. Dodge, Burn, Blur: size, Intensity. Eraser:
size, Square, Intensity when it is not 255, Frame when it erases the whole frame. Bucket:
color, Threshold above 0, All layers, Not contiguous. Rectangle, Ellipse, Triangle: color, then
Fill or the line width. Gradient: its type and its stops as swatches (eight at most). Text: its
color before its words.

**Words.** Almost every keyword reuses the string of the control that does the thing (Hide,
Lock, Rename, Merge visible layers, Intensity, Threshold, the blend mode and Effect names).
Three strings are new, in all eight languages: "{n} frames", "{n} layers" and "Not
contiguous". Units (°, %, px, ms, ×, →) are the same in
every language. Opacity is 0 to 255, as the layer sheet shows it. The adjustments read as
their sliders do and leave out what was not moved: "H +20 · S −0.10".

**Rules.**

- Details are not in `.mkpx` and not in the Journal, like the names.
- The list is fixed-extent per row: a row's height follows from its data alone, so a long
  history still builds only what is on screen and opens scrolled to the current row. A run's
  header keeps its height when the run opens, so no row moves under the finger.
- A detail line is one line, cut with an ellipsis. A note is cut to 60 characters before it is
  sent.

**Mine, not asked.**

- The Airbrush family always shows its Intensity, since no value of it is "the default" in
  any useful sense; the Eraser's shows only below 255.
- A selection made with a pointer is named after its tool (Rectangle, Oval, Lasso, Select by
  color).
- A count is shown only above one: "Delete frame" for one frame, "Delete frame · 3 frames" for
  three.
- Reorder steps say nothing about direction, and Palettize does not name its palette.
- Text is shown as typed, without quotation marks.

**Not verified.** The sheet on a device, a tablet or in landscape; the two-line rows at 320 px
in the longest languages; the emoji glyph in a row on each platform's system font.
