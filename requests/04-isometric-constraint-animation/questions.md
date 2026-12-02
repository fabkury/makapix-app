# Questions and answers

Asked 2026-12-02, right after the Isometric Constrain mode was built (ADR 0055) and after
studying the `mkpx` harness and the DSL.

## 1. Concept

**Q.** What should the animated artwork show?

- A scene draws itself (recommended): the Constrain pill, then clean 2:1 lines form an isometric
  cube, the faces get shaded, and it grows into a small scene.
- Stacking cubes loop: cubes drop in and stack, a seamless loop.
- Before and after: a wobbly freehand cube against the constrained one.

**A.** "Both 1 and 2 as separate alternatives." Two files: `isometric-scene.mkpx` and
`isometric-cubes.mkpx`.

## 2. Canvas

**Q.** Canvas size? 128x128 (recommended), 64x64, 256x256, 128x64.

**A.** 128x128.

## 3. Text

**Q.** Text or branding inside the pixels? Symbol only (recommended), an "ISOMETRIC" label, a
"2:1" label, or nothing.

**A.** Symbol only, no text. The Constrain pill with its iso-axes symbol sits top-left, where
it sits over the canvas in the Editor.

## 4. Build path

**Q.** The `mkpx` harness could run a script but not write the resulting `.mkpx`. Add a save
probe to `mkpx` (recommended), or use a throwaway tool and commit nothing?

**A.** Add a save probe. `mkpx` now has `save:OUT.mkpx`.

## Later, during the work

**User:** "Put this animation in requests/ as a request."

**User:** "Don't get too attached to previous 'request convention' beyond the folder structure.
Follow the answers I gave you on the questions."

So this folder has the request, these answers, the scripts and the two files, and the files are
built by `mkpx run <script> save:<file>`, not by a standalone Rust generator as in requests
01 to 03.

## How it is built

    python make_scripts.py                          # writes scene.txt and cubes.txt
    mkpx run scene.txt save:isometric-scene.mkpx
    mkpx run cubes.txt save:isometric-cubes.mkpx

`make_scripts.py` only writes DSL; the engine draws everything. Both scripts pass
`assert.roundtrip.bytes`.

## Decided without asking

- **Every line is the mode's own line.** Each sloped edge is a Line-tool figure (`ShapeSet` +
  `ShapeCommit`) whose endpoints are exactly what Isometric snaps a Line to: a delta of
  (2n-1, n-1), drawn by the engine as n even steps of two pixels. Each vertical is a Line with
  equal x. A line that is still growing is a shorter line of the same kind, never a cut one.
- **Faces are Bucket fills**, 4-connected, on the block's own layer: a 2:1 line is a closed wall
  to them, which is the practical payoff of the even steps.
- **Real layers on every frame.** Scene: Background, Ground, House, Tower, Details, Handles,
  Constrain pill. Cubes: Background, Level 1, Level 2, Level 3, In flight, Constrain pill.
  Each block has its own layer, so a block in front covers the lines of the one behind it and
  any of them can be hidden in the app.
- **Scene** (127 frames, 90 ms each, 11.43 s): the pill is tapped from Free through Straight and
  Diagonal to Isometric (a ring marks each tap), then the ground slab, the house and the tower
  are each dragged out edge by edge with the Line handles showing, and filled face by face.
  A door and a lit window follow, then a hold.
- **Cubes** (102 frames, 80 ms each, 8.16 s): fourteen cubes drop into a 3-2-1 stepped pile,
  hold, lift off in reverse order, and the canvas is empty for four frames: an exact loop. In a
  level the cubes are placed back to front by cut and paste from the In-flight layer.
- **Backdrop**: flat navy with a faint isometric lattice of dots (8 across, 4 down).
- No preview image is committed; open the `.mkpx` in the Editor to export.

## Follow-up (2026-12-02, after delivery)

**User:** "I like isometric-cubes, but I see many empty layers in the frames of the animation.
Please discard the empty layers."

Done for the cubes file: each frame now ends by removing the layers it left empty, so a frame
carries only Background, the levels that hold a cube, In flight while a cube is in the air, and
Constrain pill (two to five layers). No frame has an empty layer; the picture is unchanged.
The scene file was not asked about and still has its seven layers on every frame.
