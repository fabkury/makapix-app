# Makapix Club App

The native (Rust + Flutter) client for the makapix.club pixel-art social network. One app,
multiple pillars sharing one binary and one aesthetic.

## Language

### Product structure

**Pillar**:
A top-level, co-equal creative or social surface of the app, mounted one at a time by the app
shell. Current pillars: Club, Editor, Animator.
_Avoid_: tab, section, mode

**Makapix Club**:
The product as a whole — the website and this app together — and, within the app, the social
pillar (feeds, reactions, comments, profiles, publish).
_Avoid_: "the social network" (when the pillar is meant)

**Makapix Editor**:
The drawing pillar — a first-class animated pixel-art editor whose timeline is a stack of
drawn frames. It is a feature inside this app, not a separate product.
_Avoid_: "the app" (the Editor is one pillar of it)

**Makapix Animator**:
The animating pillar — a first-class sprite/timeline compositing tool where finished art is
given motion via keyframes. Its timeline holds instructions, not drawings. A co-equal third
pillar (decided 2026-07-30), not an Editor sub-mode and not a content-launched flow.
_Avoid_: "animation mode", "the animation editor", Stage, Studio, Motion (as pillar names)

### Club vocabulary

**Post**:
An artwork published to Makapix Club. An artwork is the only kind of post there is, so "post"
and "artwork" name the same thing in the Club pillar. The server's `kind` field is always
`"artwork"`.
_Avoid_: "artwork post" as if another kind existed

**Playlist** (retired term):
A second kind of post, a list of artworks, that the original design planned. It was never
built, the server removed it on 2026-12-02, and it is decided against until further notice on
the server and in the app (ADR 0077). Not a feature, not a backlog item. The app only guards
against a post of a kind it does not know.
_Avoid_: using the word in UI text or new docs, except to point at ADR 0077

### Editor vocabulary

**Open**:
Bringing a whole file into the Editor as a new drawing, faithfully: layers, blend modes,
opacity, palette, and timing survive the trip. A file either Opens true to the source or is
refused; only representational details the Editor lacks may degrade, and the artist is told
when the look changes. Applies to .mkpx and Aseprite files, and to plain raster files (PNG, GIF,
APNG, WebP, JPEG, BMP), which Open as a new drawing at their own size with one frame per animation
frame. A raster too large to Open true to the source is offered as a **smaller copy**, never shrunk
without the artist's yes.
_Avoid_: import (that is a different gesture), load (reserve for engine internals)

**Import**:
Bringing outside content into the current drawing: a **frame set** of a picture, an animation
or another drawing, landing as new frames or as new layers on existing frames. Flattened pixels
are scaled or cropped to the canvas; a source that has layers may keep them. Open makes a new
drawing; Import adds to the one that is open.
_Avoid_: open (when content joins an existing drawing), merge (that is a layer operation)

**Photos**:
The phone's own library of pictures, a source for **Open** and **Import** beside files.
_Avoid_: gallery (reads as My Drawings), camera roll

**Smaller copy**:
A new drawing Opened from a raster that is too large at its own size: the whole picture, with its
proportions and all its frames, at a size the artist picks.
_Avoid_: import, thumbnail, resize (that changes a drawing already open)

**Off-canvas area**:
The band around the canvas where art pushed off the canvas is **parked**, so it can be brought back.
Not exported or published. Art pushed past its outer edge is cut off.
_Avoid_: gutter, storage area, surround, overscan (that is the view that shows this area)

**Airbrush mode**:
One of the Airbrush's three ways of laying paint — Dots, Soft, or Mist — toggled in the tool's
options row. One tool to the artist; the mode decides what a pass leaves behind.
_Avoid_: brush type, variant

**Dots**:
The Airbrush's original mode: a scatter of hard, fully opaque pixels, densest near the
stroke's path. The pixel-art-oriented spray.
_Avoid_: Pixel (as a mode name)

**Soft**:
The Airbrush mode that lays a smooth translucent gradient, strongest nearest the stroke's
path and fading to nothing at the rim. One stroke lays one coat; repeated strokes build
toward opaque.
_Avoid_: soft brush (it is a mode, not a tool)

**Mist**:
The Airbrush mode that scatters faint translucent specks, densest near the stroke's path.
Repeated strokes accumulate into grainy clouds.
_Avoid_: Spray (that word belongs to the precision-row dab button)

**Stroke**:
One continuous application of a paint tool, from touch to lift. In precision mode, one drag
segment of the held pen; a tap is a stroke of a single dab. The unit that lays one coat.
_Avoid_: gesture, drag (as nouns for it)

**Single-coat stroke**:
The paint model (decided 2026-08-15): within one stroke, repainting the same spot never
deepens it — a stroke lays one coat, capped by the tool's settings, and lifting to stroke
again lays another. A "pass" always means a whole stroke. With the Draft chip on, the unit is
the Stroke Draft instead: every stroke until the commit shares one coat.
_Avoid_: non-accumulating (engineering docs only), one-pass

**Stroke Draft**:
The strokes drawn with the Draft chip on and not yet committed (ADR 0046). They share one
coat: lifting and stroking again does not deepen what is already there. Its color follows the
current color until commit; Undo takes back its latest stroke. Offered by the single-coat
tools only (Brush, Airbrush, Eraser, Dodge, Burn, Blur).
_Avoid_: stroke group, multi-stroke, paint session

**Pixel tap**:
The chip that makes a tap on the canvas paint exactly one pixel, whatever the Size, while a
drag keeps the brush (ADR 0067). One switch for the Pencil, Brush, Eraser, Dodge, Burn and
Blur; its face is a symbol, a pixel inside a dashed brush outline. In precision mode it is the
Draw button that paints one pixel.
_Avoid_: single-pixel dabs (the working name), dot, tap dot

**Blur**:
The paint tool that softens the pixels already on the layer (ADR 0047). A single-coat brush
that lays no color: one stroke blurs what it covers once, and its Intensity is how far pixels
spread. Hidden from the tool grid until the artist shows it.
_Avoid_: smudge, soften (as tool names), smooth

**Hand**:
The tool that navigates the view with one finger (ADR 0048): a drag pans, a double tap zooms
in, and its options row holds the zoom controls. It never touches the artwork, the engine, or
the Journal. Hidden from the tool grid until the artist shows it.
_Avoid_: pan tool, navigate tool, grab

**Echo**:
The tool that re-applies a recent operation (ADR 0049). Its options row holds the **Echo strip**:
up to eight **swatches**, one per recorded operation, newest first. A tap on a swatch applies
that operation again, to the frame or to the active layer as the row's switch says, whatever
scope it was made with. A swatch can be pinned. Repeat is the one-operation form of the same
idea: one list of recordable operations feeds both, and the Repeat tile re-applies the newest. Hidden from the tool grid until the artist shows it.
_Avoid_: ditto, history (that is Undo), macro, replay (that is the Journal's)

**Anti-alias (AA)**:
A single app-wide toggle (default off) that gives the round Brush, the shape tools (Line,
Rectangle, Ellipse, Triangle), the round Eraser, and the round Blur, Dodge and Burn brushes smooth
fractional-coverage edges instead of hard pixel steps. Crisp, not fuzzy — the edge is exact, only its boundary pixels are
partial. Pencil, Bucket, Gradient, and the Square brush always stay hard, and a size-1 brush
stays a single hard pixel even with AA on.
_Avoid_: smoothing, feathering, soft (those describe the Airbrush's falloff, not AA's crisp
edge)

### Interaction vocabulary (Editor)

**Gesture**:
One continuous physical interaction with the Editor, from touch to lift: a canvas Stroke, a
pinch, a trackpad pan or zoom, a control drag, or a held precision pen. A Gesture is atomic —
nothing else reaches the engine until it ends (ADR 0010).
_Avoid_: drag, interaction, input event

**Draft**:
Editor state the artist can see but has not committed: a shape or gradient figure, a
Move/Rotate/Scale transform, an HSV/brightness-contrast/Levels preview, a pending paste, or a
Stroke Draft. A
Draft belongs to the context it was made in and dies when that context changes (ADR 0011); adding a
blank layer is not such a change for the figure, paste, and marquee families (ADR 0016).
_Avoid_: preview (that is what a Draft shows), pending edit, uncommitted change

**Canvas pill**:
A small rounded group of round buttons floating over the canvas. Four sit in a corner and show
only while they have something to act on: the **Commit pill** (bottom-left; cancel or commit
the open Draft), the **Selection pill** (bottom-right; deselect or invert, while a selection
exists), and the **Constrain pill** (top-left). The **Point pill** (top-right; corner or delete) shows
while a point of a Curve Draft is selected. The **Frame pill** (previous frame,
play, next frame; ADR 0084), is switched on by a chip of the Play tool and sits wherever the
artist drags it, under every tool. A pill holds symbols, never text.
_Avoid_: overlay chip, floating menu, commit-menu, selection-menu ("chip" is a row-1 toggle
such as the Draft chip or the Slow chip)

**Swatches sheet**:
The sheet that holds the palette's swatches while the **palette row** (row-2) is hidden
(ADR 0090): up to three lanes of swatches, opened by a tap on the primary swatch pinned at the
left of row-1. A tap on a color takes it and closes the sheet.
_Avoid_: palette sheet, palette popup (the **Palettes page** is the full-screen page that
manages whole palettes; the Swatches sheet only picks and edits colors of the active one)

**History**:
The list of the **steps** the editor can still undo or redo, newest on top, opened by holding
the Undo or the Redo tile (ADR 0063). A step is one undo record, named after what made it. A
step's **detail** is the line under its name that says how the operation was used: the
direction of a Flip, the angle of a Rotate, the words of a Text (ADR 0069). A
tap on a row moves the artwork there. A **run** is consecutive steps of one operation on one
frame, shown as one row. The **Start** is the last row: the artwork before the oldest step
still kept. Not the Journal, which records the whole session for Replay.
_Avoid_: undo list, undo stack, history panel, timeline (the film strip)

**Help band**:
The strip at the very bottom of the editor: two lines of text (one in landscape) that never
change size. It shows the **tool tip** of the selected tool, or the **control tip** of the
control used last.
_Avoid_: tooltip band, status bar, hint bar

**Control tip**:
The help band's explanation of one control inside a tool's options or over the canvas (a chip,
a toggle segment, a slider, a Constrain mode), shown when that control is used (ADR 0056): the control's
symbol, its name in bold, and one or two short sentences. It stays until another control with a
tip is tapped or a tool is selected. The floating tooltip of the same control says the same words.
_Avoid_: deep tooltip (the working name), contextual help, hint ("tooltip" alone is the floating
bubble)

**Constrain**:
Holding a positioning drag to fixed directions (ADR 0050, 0055). Four modes, cycled by a tap on
the Constrain pill: **Free** (no constraint), **Straight** (horizontal or vertical only),
**Diagonal** (horizontal, vertical, or a 45° diagonal), and **Isometric** (vertical, or a **2:1
slope**: two pixels across for each pixel up or down, the line of isometric pixel art). A moving drag is held along its travel
from where it started; a Line, Gradient, or Ruler endpoint is held around the opposite
endpoint; a freehand stroke (ADR 0083) is held to one line through where it began, in the
direction it first traveled. On a keyboard, holding Shift constrains for as long as it is held.
_Avoid_: lock (that word belongs to layers and to Lock Ratio), angle snap, 90-degree lock,
45-degree lock, ortho

**Active target**:
The frame and layer the next Stroke will land on. It moves only when the artist activates it;
acting on another frame or layer through a sheet never relocates it (ADR 0013). An Eraser
stroke in Frame scope lands on every visible, unlocked layer of the active frame instead (ADR 0043).
_Avoid_: current layer, current frame, selection (that word belongs to the mask)

**Move group**:
The set of layers the Move tool transforms together, held by layer id and badged in the layer
strip. A transient selection: it clears on frame change and on document change. It applies to the
Move tool's Layer mode only; Frame mode takes every unlocked layer of the frame (ADR 0041).
_Avoid_: layer selection, linked layers, multi-select

**Frame set**:
The frames one batch verb acts on (ADR 0031): on the wire one argument of `N` / `N-M` items,
0-based (`RemoveFrames(12-32 40)`); in the shell a set of frame ids. A batch is one verb, one
undo step, all-or-nothing — a set past the roll, the frame or layer cap, or a delete that would
empty the roll is refused and changes nothing.
_Avoid_: frame range (a set may be discontiguous), selection (that word belongs to the mask)

**Hidden frame**:
A frame the artist has taken out of the animation without deleting it: Play, every exported
file, the artwork posted to Club, a timelapse's ending and the drawing's thumbnail all leave it
out. It stays in the roll under its own number and can be made the active frame and drawn on
like any other. "Hidden" means for a frame what it means for a layer: not in the output. A roll
always keeps at least one frame that is not hidden; a duplicate of a hidden frame is hidden too.
_Avoid_: skipped frame, disabled frame, muted frame; locked (a hidden frame is editable)

**Frames page**:
The grid of every frame reached from the frame sheet's "Frames…" button, ☰ → Frames…, or Shift+T: select
any set of frames, then delete, duplicate, repeat, insert, shift, reverse, retime, hide, show, flip, rotate,
invert, or touch a layer by name across them at once. Its selection is transient like the Move
group — discarded when the page closes — and a double-tap on a tile goes to that frame.
_Avoid_: timeline (the Animator's tracks-and-keys view, and the Replay timeline), contact sheet
in UI copy (the grid widget's name in code)

**Layer set**:
The layers of the active frame one batch verb acts on (ADR 0033): on the wire one argument of
`N` / `N-M` items, 0-based bottom-first like every layer verb (`MergeLayers(2-4)`); in the shell a
set of layer ids. Same rules as a frame set — one verb, one undo step, all-or-nothing; a set past
the stack, the layer cap, a Merge set with a gap, or a content batch over a locked member is
refused and changes nothing. A delete that covers every layer substitutes one blank layer.
_Avoid_: layer range (a set may be discontiguous), selection (the mask), Move group (a layer set
may become one, through "Use as Move group")

**Layers page**:
The active frame's stack as a list, top first and numbered from the bottom, reached from the
layer sheet's "Layers…" button, ☰ → Layers…, or Shift+Y: select any set of layers, then delete,
duplicate, merge, shift, reverse, insert, show, hide, lock, unlock, set opacity or blend, reset,
rename, flip, rotate, invert, clear, copy to frames, or hand the set to the Move group at once.
Its selection is transient like the Move group — discarded when the page closes — and a
double-tap on a row makes that layer active.
_Avoid_: layer panel or layers panel (the film strip's layer band), stack in UI copy (the list is
"Layers")

**Live layer**:
A layer that holds one re-editable thing instead of painted pixels: a shape, a line,
a curve (ADR 0095), text, an emoji, or a gradient that fills the canvas (ADR 0074). Its settings can be changed at
any time and it is named by its kind (a Shape layer, a Text layer, a Gradient layer). Paint
tools are refused on it with a message; Move works. It is edited only through a Draft opened
from it (its tool, or Edit); a figure, curve, gradient, text or emoji Draft drawn fresh over it goes
on a new layer above (ADR 0073, 0074). A Live layer belongs
to one frame, like every layer.
_Avoid_: non-destructive layer, smart layer, object layer, vector layer

**Pixel layer**:
A layer of painted pixels: every layer that is not a Live layer.
_Avoid_: raster layer, regular layer, normal layer (Normal is a blend mode)

**Effect**:
A look attached to a layer, Live or Pixel, and redrawn from the layer's content as it
changes: an outline, a drop shadow, a color or gradient overlay, a transform, a color
adjustment. A layer carries an ordered list of Effects; the same Effect may appear more than
once and each can be switched off without removing it. A Gradient overlay is placed on the
canvas: Edit in its settings opens it as a Draft of the Gradient tool (ADR 0075).
_Avoid_: style (reserved for a saved set of Effects, should one exist), filter, layer style, fx

**Transform box**:
A Transform Effect open on the canvas for editing (ADR 0086): the outline of the layer's
content as the Transform shows it, with a handle on each corner (scale), a round knob (turn), a
cross (the pivot), and a drag of the content itself (move). It counts as the open Draft, with
the Commit pill, though the engine holds none: the shell drives it on the Effect preview.
_Avoid_: free transform (a tool for every layer, which this is not), bounding box, gizmo

**Rasterize**:
To turn a Live layer into a Pixel layer that looks the same. The settings are gone; undo
brings them back.
_Avoid_: render, flatten (that merges layers), commit (that word belongs to Drafts), convert

**Apply effects**:
To paint a layer's Effects into its pixels and empty its list of Effects, the look unchanged.
On a Live layer this also Rasterizes it.
_Avoid_: bake, merge effects, flatten effects

**Keep live**:
The Commit pill's third choice, beside cancel and commit, on a Draft that has an editable
form. On a shape, line, curve, gradient, text, or emoji Draft it makes a new Live layer just above
the active layer, which becomes the active layer (ADR 0073, 0074); on a rotate, scale, or
color-adjustment Draft it adds an Effect to the active layer.
_Avoid_: commit live, commit to Live layer, keep editable

**Playhead**:
The frame playback is currently showing — distinct from the Active target, which is where
Strokes land. Playback starts at the Active target and pause returns to it, so the Playhead
never moves where the artist is editing (ADR 0012). The Animator's Playhead is a different
thing: the current moment in Scene time.
_Avoid_: current frame (ambiguous with the Active target), play cursor

### Text vocabulary (Editor)

**Text Draft**:
Typed words shown on the canvas in one Font and not yet committed: the fifth Draft family. It
dies like any Draft, but the Text tool remembers its words, so the next Text Draft starts with
them. Commit turns it into ordinary pixels on the Active target; it is never text again.
_Avoid_: text layer, text object, text box (it has no height limit), label

**Wrap width**:
The optional width at which a Text Draft breaks its lines. The Draft grows downward and never
hides text. A tap starts a Text Draft without one; a drag starts one with it.
_Avoid_: text box, area text, point text (there is one kind of Text Draft)

**Font**:
One bundled bitmap typeface at its one Native size, as one row of the font picker. Each language
form of a CJK face is its own Font.
_Avoid_: typeface, family, font size (the setting is Size, a multiple, not a pixel height)

**Native size**:
The single pixel height a Font is designed at. Text is drawn at this height or at a whole
multiple of it (Size).
_Avoid_: font size, point size

**Size** (Text tool):
The whole multiple of the Native size a text is drawn at, 1 to 8 (ADR 0080). Every Font pixel
becomes a Size x Size block; letter spacing, line spacing and kerning grow with it. The same word
as the Emoji tool's Size.
_Avoid_: zoom (the canvas view), scale, font size

**Missing-glyph marker**:
The hollow box a Text Draft shows in place of a character its Font cannot draw. A warning only:
commit leaves a blank space there and never writes the box.
_Avoid_: tofu (in UI copy), fallback glyph, placeholder

### Emoji vocabulary (Editor)

**Emoji tool**:
The editor tool that places a bundled pixel-art emoji on the canvas in full color (ADR 0059).
The pictures are the SerenityOS emoji set. Once committed an emoji is ordinary pixels.
_Avoid_: stickers, sticker picker, stamps (the engine's sprite stamp is an implementation term)

**Emoji Draft**:
One emoji shown on the canvas at a whole-number scale and not yet committed: the sixth Draft
family. A tap opens it, a drag moves it, and it dies like any Draft. The Pattern never gates
it; the selection, Symmetry and Wrap do.
_Avoid_: sticker, floating emoji, emoji layer

**Emoji picker**:
The page that chooses the current emoji: a tab per Unicode group, the recently used emoji, and
a search by name in the app's language. Emoji names are data from Unicode CLDR, not UI strings.
_Avoid_: emoji keyboard, sticker sheet

### Curve vocabulary (Editor)

**Curve tool**:
The editor tool that draws a smooth line through points, open or closed (ADR 0094). On its canvas a
tap adds and a drag moves.
_Avoid_: Bézier tool (in UI copy), pen tool, path tool, spline

**Curve Draft**:
A curve not yet committed: its points and their arms. Undo takes back its latest change, and it
dies like any Draft. Commit turns it into ordinary pixels, and it is never a curve again; Keep live
makes it a Curve layer, which can be opened as a Curve Draft again.
_Avoid_: path

**Curve layer**:
A Live layer that holds a curve: its points, arms, color and Width (ADR 0095). Moved, turned, resized
or transformed, its points move and the curve is drawn afresh.
_Avoid_: path layer, vector layer

**Stretch**:
The part of a curve between two neighboring points. A drag on it **pulls** it: the stretch bends
to stay under the finger.
_Avoid_: segment (in UI copy), edge

**Arm**:
One of the two handles of a point that set the direction and strength of the curve there: a
Bézier control point, shown while the Arms chip is on.
_Avoid_: control point, tangent, lever

**Corner** (Curve tool):
A point where the curve turns sharply, its arms independent. Every other point is smooth.
_Avoid_: cusp, sharp node

**Loop**:
A closed curve: its last point is joined to its first.
_Avoid_: closed path, ring

### Animator vocabulary

**Scene**:
The Animator's document: a composition with a canvas size, duration, background, and a cast
of Props performed by Actors. In v1 a Scene is a single shot.
_Avoid_: project, movie, clip

**Stage**:
The Scene's canvas surface — where Actors are placed and manipulated. The primary editing
surface of the Animator.
_Avoid_: canvas (that word belongs to the Editor), viewport

**Prop**:
A piece of art imported into a Scene's cast to be animated: a still image, an animation, or a
layered Makapix drawing. Reusable; placing it does not copy it.
_Avoid_: asset, sprite, resource

**Cast**:
The Scene's collection of Props — what the prop-library panel shows.
_Avoid_: library, assets, media

**Actor**:
One placement of a Prop in a Scene — the thing you tap, transform, and keyframe on the Stage.
Six copies of one star = one Prop, six Actors.
_Avoid_: instance, layer, object

**Track**:
An Actor's lane in the timeline: its duration bar, Keys, and tweens. One Track per Actor.
_Avoid_: layer, channel, row

**Key**:
A recorded value of an Actor's property (position, rotation, scale, opacity, …) at a moment
in Scene time.
_Avoid_: keyframe (in UI copy; acceptable in explanatory prose)

**Tween**:
The computed motion between two Keys, shaped by an easing style. A hold tween jumps with no
interpolation.
_Avoid_: transition, interpolation (as UI terms)

**Playhead**:
The current moment in Scene time; scrubbing it is the core review gesture.

**Cycle**:
A multi-frame Prop's own looping animation, mapped to whole Scene frames when the Prop joins
the Cast. An Actor in Playing mode loops its Prop's Cycle.
_Avoid_: animation (ambiguous), loop (reserve for Scene loop regions)

**Pose**:
One frame of a multi-frame Prop used as a held stance. An Actor in Posing mode shows the Pose
chosen by hold Keys instead of playing its Cycle. Playing vs. Posing is a per-Actor mode.
_Avoid_: state, variant

### Keyboard vocabulary (Editor)

**Command**:
A nameable Editor operation a physical keyboard can invoke — selecting a tool, stepping a
frame, undoing. A Command always takes the same pathway as its on-screen control; the
keyboard is another way to press the button, never a side door.
_Avoid_: action (that word belongs to the Journal and the engine), shortcut (that is the
Chord–Command pair, not the operation)

**Chord**:
The physical keystroke — a key plus its modifiers — that the artist presses.
_Avoid_: hotkey, keystroke (in UI copy)

**Binding**:
The assignment of a Chord to a Command. The unit the artist customizes.
_Avoid_: mapping, shortcut definition

**Hold binding**:
A Binding that acts while its Chord is held and reverts on release — hold to pan, hold to
pick a color, let go to resume. Distinct from a tap Binding, which fires once.
_Avoid_: spring-loaded, momentary (engineering docs only)

### Replay vocabulary (Editor)

**Journal**:
The per-drawing, append-only stream of timestamped editor actions persisted beside the
drawing's autosave. The raw material a Replay executes.
_Avoid_: recording, log, tape, history (that word belongs to undo)

**Chapter**:
A segment of a Journal that replays from a fixed starting document: an empty canvas or a
captured base (an import, a Club remix, a re-anchor). A Journal is a sequence of Chapters;
their boundaries are invisible in a Replay.
_Avoid_: session (that is the engine's stateful entry point), segment, part

**Replay**:
Deterministic re-execution of a Journal by the engine — the in-app, scrubbable "making-of"
view of a drawing's creation.
_Avoid_: playback (that is the Editor's frame-animation preview)

**Timelapse**:
The exported, shareable video rendition of a Replay — upscaled, resampled, and encoded for
posting outside the app.
_Avoid_: replay video, movie, GIF (a format it may use, not the artifact)

**Tick**:
A Journal position whose transition can change what a Replay shows. A **stream tick** is one
step of a gesture (a stamp-tool contact, a held-pen move, a cursor plot); an **event tick** is
any other visible change (a fill, a commit, an apply, a structural edit, undo/redo, a frame hop,
a chapter-base pop). Event ticks get a floor and a ceiling of video time; stream ticks flow.
_Avoid_: keyframe, sample (that is a Timelapse frame), action (a tick is a position, not a verb)

**Working time**:
The time a Tick took the artist: the recorded gaps of every Journal line since the previous
Tick, each gap clamped to a short beat so pauses and resumes do not count. Invisible lines have
no Tick of their own, so their time flows into the next Tick — tuning a slider lands on its
Apply. The signal a Replay's and a Timelapse's pacing is proportional to.
_Avoid_: wall clock, elapsed time (both include the pauses), duration (that is a frame's)
