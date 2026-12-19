# Import adds to the current drawing and may keep a source's layers

**Accepted 2026-12-19 in a design interview; built the same day, unreleased.** Every choice is the
user's. The full record, the declined alternatives and what the build did differently are in
`docs/import-export/DESIGN.md`.

The Editor could save a whole layered drawing and export one flattened frame, but nothing smaller than
a whole file kept its layers, and layers could enter the Editor only as a new drawing (Open). Reusing a
character or a few frames from another drawing meant flattening them to PNG first. The glossary also
stood in the way: "Import converts; Open preserves" defined Import as flattened.

## Decision

**1. Open and Import are told apart by destination, not by fidelity.** Open makes a new drawing and is
faithful or refused, as before. Import adds to the drawing that is open. An Import may keep the
source's layers or flatten them; that is an option of the one gesture, not a second gesture with its
own word. Declined: a separate term ("Merge drawing") for the layered case.

**2. The unit is a frame set, in both directions.** One frame is a set of one. A frame set of the open
drawing can be saved as a `.mkpx` or become a new drawing; a frame set of a source can be imported. The
layered outputs are a Save, not an Export, so hidden frames stay in them as in any saved `.mkpx`.

**3. Imported frames land as new frames or as new layers, never over existing pixels.** New frames go
after the active frame. New layers go on the existing frames from the active one onward, on top or at
the bottom, and extend the roll when frames run out. The old third destination, replacing the active
layer's pixels, leaves the dialog: it destroyed work, and it existed mostly to fill a blank drawing,
which New frames now does by replacing the blank frame.

**4. Layers are kept only at their own pixel size.** A source of another canvas size is positioned by
the Place step, with overhang parked in the off-canvas area. Fit, Stretch and Crop flatten. Scaling
each layer on its own matches scaling the picture only for nearest-neighbor, and a third axis of
choices was not worth it. Declined: keeping layers only between equal canvas sizes (loses the
character-into-scene case), and scaling layers too.

**5. Live layers and Effects are baked on the way in.** They depend on their own drawing: positions are
canvas coordinates, a Gradient fills its canvas, Palettize points at a palette of its document. Baking
keeps the look exact and lets nothing live cross drawings. To be looked at again before Live layers
launch. Declined: keeping them live when the canvases match, and always.

**6. An import brings the source's lineage with it.** A file marks the drawing as having imported
`mkpx` and appends the file's parents after the drawing's own (the server contract already orders
parents "base first, imports after", up to eight). One of the artist's own drawings passes on its own
parents and import mark and adds nothing if it has none: pixels made in the Editor did not come from
outside. Declined: the import mark alone, and asking at each import.

**7. A cap refuses the whole import.** The layer cap, the frame cap or the memory budget: nothing
changes and the message names the cap. Until now an import could land in part.

## Consequences

- Importing an animated image changes for everyone: it shows a frame picker, proposes New frames, and
  can no longer overwrite.
- Pixels brought from another drawing count in full against the memory budget, even where they equal
  pixels already there: the document counts shared allocations, not equal content.
- A drawing made with "New drawing from frames" was to keep the Replace link of a Club post. It does
  not yet: no stored drawing keeps that link today (it lives in the editor's memory while the drawing
  is open). The parents travel. See the design note's "As built".
- Aseprite files stay as decided in ADR 0005: Open only.
