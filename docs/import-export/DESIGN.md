# Import and export of frame sets — design

**Decided 2026-12-19** in a design interview. Every decision below is the user's unless it is marked
**(mine)**. **Implemented the same day, all three steps, unreleased** (see "As built"). Doctrine:
ADR 0098. Vocabulary: `CONTEXT.md` (Open, Import, Frame set, Hidden frame).

## As built (2026-12-19)

Where the build departs from the decisions below, or settles what they left open. None of these
was asked; each is mine until the user says otherwise.

- **The Replace link is carried by "New drawing from frames" since ADR 0099** (the same day, at the
  user's word). The first build could not: a drawing's link to its Club post lived only in the
  editor's memory while the drawing was open. It is now stored with every drawing, so a drawing
  made from frames gets it, and Replace also survives a restart.
- **No check on the sum of the two drawings before the source is read.** The guards are the
  loader's own budget refusal on the source, the engine's rollback when the result is over the
  budget, and that the source is never held twice (the pages' copy is let go before the import
  reads the bytes). Not measured on a device.
- **The topmost imported layer becomes the active layer** of each frame that receives layers,
  as a copied layer does (ADR 0088).
- **The Keep layers switch is shown for every `.mkpx` source** that fits, one-layer drawings
  included: the layer's name, opacity, blend mode and parked pixels are part of what is kept.
- **A picture's frame picker has pictures for its first 120 frames only** (the preview's cap for
  long or large animations); the tiles past it are blank and import all the same. The Crop and
  Place pages of a picture play all its frames, not only the chosen ones.
- **A new drawing is named** after the open one plus its frame numbers ("Walk 3–9").
- **The engine keeps the old "over the active layer" destination** for Open, which fills the
  drawing it has just made with it. The dialog no longer offers it.
- **The cap message** gives the cap and by how many it was passed ("3 layers more than the 128 a
  frame can hold").
- **Tests.** Engine: destinations, caps, flattened and layered sources, baking
  (`crates/engine/src/import.rs`), and the FFI entry points. Dart: the output rules, the picker
  page, the More sheet rows. Real editor: one import of a `.mkpx` end to end
  (`app/test_engine/editor_import_drawing_test.dart`). **Owed:** the import dialog's new controls
  and the picker page are in no eight-language sweep; the gallery picker, the outputs and Share
  layers have no test of the real editor; nothing was checked by hand on a device.
- **Fuzzing.** The loader's target (`fuzz_load_mkpx`) now also imports every document it loads
  (oracle 7). It type-checks; it has not been run.

Where things live: the engine half in `crates/engine/src/import.rs` (`ImportDest`,
`load_doc_frames`, `Session::import_to`), the FFI in `mkpx_import_prepare`,
`mkpx_import_prepare_doc` and `mkpx_import_apply`; the shell in `editor_page.fileio.dart`
(`_importFlow`, `_outputFrames`, `_shareLayers`), `frames/pick_frames_page.dart`,
`frames/frame_output.dart`, and the gallery's pick mode.

## Why

Content could not move between drawings below the level of a whole file without losing its layers.

| Unit | Out, layered | Out, flattened | In, layered | In, flattened |
|---|---|---|---|---|
| Whole drawing | Save `.mkpx` | GIF, WebP, Share, Post to Club | only as Open (a new drawing) | Import of an animated file |
| Frame set | **missing** | one frame only (PNG / WebP) | **missing** | a still file only; no choice of frames |
| One layer of a frame | n/a | PNG / WebP | n/a | a still as a new layer |

Two more gaps found in the code at the time: an import with "as layer" off overwrote the active
layer's pixels on the frames it landed on (there was no "insert as new frames"), and the engine
clipboard is cleared on every load, so nothing copied in one drawing can be pasted in another.

## Words

- **Open** makes a new drawing. **Import** adds to the one that is open, flattened or with the source's
  layers.
- **Save** is for `.mkpx`; **Export** is for flattened files. The layered outputs below are Saves.
- The unit is a **frame set**; one frame is a set of one.

## Step 1 — outputs, and the New frames destination

**Outputs of a frame set**, all from the Frames page's More sheet, acting on its selection:

- **Save frames as .mkpx…**: a file holding only those frames.
- **New drawing from frames**: a drawing in My drawings holding only those frames.
  - The open drawing stays open; a toast says where the new one is.
  - It carries the open drawing's parents, import mark **and Replace link**. (Declined: parents
    without the link; nothing.)
- **Export GIF / WebP** of the selection, through the existing export dialog.
- Hidden frames stay hidden in the two layered outputs, as in any saved `.mkpx`. A set made only of
  hidden frames arrives with its **first** frame shown. (Declined: show them all; refuse.)
- Hidden frames are left out of the GIF / WebP, as in every export. **(mine)** A selection of hidden
  frames only has nothing to export, so the row is disabled.

**Entries.** The Frames page, and one row in ☰ → File beside Save that opens the Frames page. **No**
rows on the frame sheet.

**Share layers (.mkpx)**: a row beside Share on phones, sending the whole drawing through the system
share sheet.

**Import destinations.** The import dialog offers two, never remembered:

- **New frames**, inserted after the active frame. In a drawing that is still blank (one frame, one
  never-painted layer) they replace the blank frame.
- **New layers**, on the existing frames from the active one onward. When the frames run out the roll
  is extended. A control **On top / At the bottom**, preset to On top, sits in the dialog for every
  New-layers import, flattened stills included.
- Preselected by the source: one frame chosen proposes New layers, several propose New frames.
- The old "as layer" off (replace the active layer's pixels) is gone from the dialog.

**Caps.** An import that would pass the layer cap, the frame cap or the memory budget is refused whole,
and the message names the cap and by how much.

## Step 2 — the frame picker; `.mkpx` files and My drawings as flattened sources

**Entries**, in ☰ → Import / Export, replacing "Import image…":

- **Import from file…**: one picker for every format; the bytes are sniffed, as Open does.
- **Import from My drawings…**: the gallery as a picker. The open drawing is dimmed and cannot be
  chosen.

**Frame picker.** Shown for every source with more than one frame (GIF, WebP, APNG, `.mkpx`, a gallery
drawing). It opens with every frame selected; Select menu All / None / Invert. Hidden frames of the
source carry their mark and start unselected; All still selects them. A hidden frame that lands as a
new frame arrives hidden.

**Flattened** means each chosen frame as the compositor shows it. It then goes through the Import that
exists: Fit / Stretch / Crop / 1:1 and the Place step.

**Palette.** The open drawing's palette is not touched.

**Lineage.**

- A file: the drawing is marked as having imported `mkpx`, and the file's parents are appended after
  its own. Past eight parents, and for a parent that may not be remixed, the handling that exists at
  publish applies.
- One of the artist's own drawings: the open drawing takes that drawing's parents and import mark, if
  it has them. A drawing made entirely in the Editor adds nothing.

## Step 3 — keeping the layers

- A **Keep layers** switch in the import dialog, on at the start, never remembered. No layer picker:
  every layer of the chosen frames arrives.
- **Size.** Layers are kept at their own pixel size only. A source of another canvas size goes through
  the Place step; overhang is parked off-canvas. Choosing Fit, Stretch or Crop flattens. **(mine)** A
  source too large to be parked whole is offered flattened only, the rule the 1:1 mode already follows.
- **What travels.** Layer name, opacity, blend mode, hidden and locked states. New frames keep the
  source's durations; existing frames that receive layers keep their own.
- **Live layers and Effects** are baked on the way in. A build without the Live switch refuses a v11
  file, as it does today.

## Photos (decided 2026-12-21, ADR 0100)

A Club artist on iPhone asked for Import from the phone's photo gallery. On iPhone the file browser
that Open and Import used cannot reach the Photos library at all. Decided in a design interview;
every decision is the user's unless marked **(mine)**.

**Entries**, on iPhone and Android only (Windows has no photo library):

- **Open from photos…** in ☰ → File, under Open.
- **Import from photos…** in ☰ → Import / Export, under "Import from file…".
- The Club's Contribute upload is not changed. (Declined: a photos row there too; camera photos
  never pass the Club's size rule.)
- The word is **photos**. (Declined: gallery, which reads as My Drawings; photo library.)
- **(mine)** One picture per pick.

**A still too big for the engine** (over 4096 on a side: most photos of a recent iPhone):

- **Import** reduces it to 2048 on its longest side before the dialog. The dialog shows the reduced
  size and a note with the original. (Declined: 4096; no note; refuse.)
- **Open** shows "Open a smaller copy" (ADR 0093) with the real size; the artist picks. (Declined:
  keep refusing.)

**A still in a format only the phone reads** (HEIC, and what else the device decodes) is converted
by the phone's decoder. (Declined: refuse with a clear message.)

**(mine)**, see ADR 0100 for the reasons:

- The preparation applies to every route, the file browser included.
- Animations are not prepared; one the engine cannot take is refused right after it is picked.
- A still the engine can take (its formats, within 4096) is untouched: nothing that worked changes.
- On iPhone the picker is asked for the compatible form, so a camera photo normally arrives as JPEG.
  Android keeps the plugin's default, which re-encodes nothing.
- On iPhone the picked file has a name the plugin made up, so the picture is called "Photo" there.
  On Android the same when the picker gives only a number (see "Tried on the Pixel").
- The copy the plugin leaves in the app's documents on iPhone is deleted once read, here and for
  the avatar picker in onboarding.

**As built (2026-12-21, unreleased).** The rules are in `app/lib/editor/prepared_picture.dart`
(`pictureFit`, `reducedSize`, `prepareStill`), the flows in `editor_page.fileio.dart`
(`_pickPhoto`, `_fitPicture`, `_openRaster`, `_importFlow`), the cleanup in
`app/lib/ui/picked_file.dart`. Choices made while building, all mine:

- The prepared picture reaches the engine as a **PNG**: lossless, keeps transparency, and a format
  the engine is sure to read. Encoding a 4096-wide photo for Open takes a few seconds on a phone,
  under the import spinner. A raw hand-over would be faster and was not tried.
- Only a still **over 4096** is reduced in Import. One between 2048 and 4096 is imported at its own
  size, as before.
- The file browser lists HEIC, HEIF and AVIF **on iPhone only**: Android's picker drops its whole
  filter for an extension it does not know, and Windows does not read them.
- An animation the engine cannot take gets the messages that existed ("too large", "unsupported or
  corrupt"); no new wording.

**Tests.** The rules, the reduction and its PNG (`app/test/prepared_picture_test.dart`); Open's
refusal rule (`open_file_test.dart`); the real editor on a 4200×4200 picture, for Open and for
Import (`app/test_engine/editor_big_photo_test.dart`). The test host is a desktop, so the two
photos rows and the photo picker themselves run in no test.

**Owed, and only an iPhone build can settle them:**

- that a GIF picked from Photos keeps its animation when the picker is asked for the compatible form;
- that a HEIC picked in the Files app is converted (it rests on Flutter reading HEIC on iOS);
- the picker itself, the "Photo" name, and that the copy in `Documents/picked_images` is gone;
- how long Open takes on a 48-megapixel photo.

Also owed: the two rows and the reduced-size note are in no eight-language sweep.

**Tried on the Pixel 10 Pro XL, 2026-12-21** (Android, a local build), with three pictures made for
the test:

- Both rows open the system photo picker (Google Photos), one picture per pick.
- Open from photos of a 5712×4284 JPEG: the smaller-copy dialog came up within about five seconds
  with the real size, and the copy opened at 2364×1773, upright and whole.
- Import from photos of the same JPEG: the dialog showed 2048×1536 and the note, the Place page
  followed, and it landed as a new layer.
- Import from photos of a six-frame GIF: the frame picker showed all six frames.
- Found there: the picker names a picture by its number in the media store (`169291.jpg`), so the
  drawing was titled "169291". **(mine)** A name that is only a number is now replaced by "Photo",
  as on iPhone; a real file name from another chooser is kept. That fix was not tried on the phone.
- Not tried: HEIC or AVIF, the file browser's route, a 48-megapixel photo.

**Not in this work:** video as a source (declined by the user 2026-12-21, "at least not right now").

## Not in this work

Copy and paste between drawings · sprite sheets in or out · one PNG per frame in a ZIP · a layer
picker · adding the source's palette colors · importing straight from a Club post (Edit / Remix
stays the way in) · Aseprite import (ADR 0005 stands: Open only).

## Facts the design rests on (checked in the code, 2026-12-19)

- Layers belong to one frame each. Nothing identifies "the same layer" across frames except its name,
  and every copy gets a new id, so an import needs no track alignment.
- Two documents of the same canvas size have the same storage size and tile grid.
- The loader returns a standalone document without touching the open session and has its own budget
  refusal (`load_from_bytes_budgeted`).
- Every structural change goes through `Session::edit_doc`, which rolls back and refuses past the hard
  budget. The budget counts shared allocations, not equal content, so imported pixels count in full.
- The export isolate already builds its own engine from `.mkpx` bytes, so an output of a frame set is
  "load, `RemoveFrames`, save or encode" with verbs that exist.
- `DocProvenance` holds up to eight parents, base first; the server accepts the list and rejects a
  ninth (`remixed_from`, amendment 0002).
- Import is not a DSL verb: each import is one undo step and cuts a Journal chapter (ADR 0003).

## Risks to settle while building

- **Memory on Android.** During a layered import the open drawing, the loaded source and the undo
  record are alive together. Two drawings each inside the budget can approach the ~1 GiB allocator
  wall (`docs/memlab/REPORT.md`). The import needs a check on the sum before it loads the source, and
  a run on the device. Not measured.
- **Untrusted input.** The loader is fuzzed; the path that moves frames between documents is new and
  needs a fuzz target of its own.
- **Thumbnails of a source.** The frame picker shows frames of a document that is not the open
  session; how it gets them (a second engine on an isolate, as exports do) is open.
- **Live layers at launch.** Decision 5 of ADR 0098 is to be looked at again before Live layers ship
  to everyone.
