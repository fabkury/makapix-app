# The .mkpx format for Live layers: one new version, written always, from launch day

**Decided 2026-12-04, not yet implemented** (the user's choices, from the design interview behind
ADR 0064; engineering notes are marked). The model: ADR 0064. The format today:
`docs/mkpx-format/`.

**Why a decision is needed.** A layer record in `.mkpx` v10 has a fixed grammar with no length
prefix, so a layer's kind, settings, and Effects cannot be appended to it. The loader accepts
exactly one version number, and installed apps answer any other with "made with a newer version,
update the app". Layered Club posts travel as `.mkpx`, so the choice decides who can remix what.

**Decisions, and why:**

- **One new format version, always written.** From the launch release on, every drawing is saved
  in the new version whether or not it uses a Live layer or an Effect. Declined: writing v10 for
  drawings that use neither (kinder to old installs, two write paths), and a file that old apps
  open in degraded form (the look would change with no warning).
- **Read and write arrive together, at launch.** Releases before launch neither read nor write the
  new version; the feature and its format stay behind the build switch. Declined: teaching
  earlier releases to read it, which would have softened the break at the cost of freezing the
  format early.
- **Text and Emoji layers store their settings and their last drawn pixels.** The settings (words,
  font, pixel height, alignment, wrap width, color; emoji identity and scale) are the truth. The
  pixels are a working copy: the editor redraws every Text and Emoji layer when it opens a
  drawing, and exports, timelapse, replay, and thumbnails built without the Flutter text code use
  the copy. The cost is about what stamped text costs today (hundreds of bytes for a line, a few
  KB for a paragraph). Fonts and emoji are bundled, so a missing one is not a case.
  Declined for now: moving the font reader, layout, and emoji lookup into the engine so that no
  pixels are stored. It remains possible later without another format change; the stored copy
  would simply stop being written.
- **Shape and Line layers store their settings and their pixels** (engineering; corrected
  2026-12-05, the first draft said settings only). The engine draws them itself, so the pixels
  are always exactly what the settings draw; storing them anyway keeps every layer alike in
  the file, and lets a save in the shipped version keep the layer as drawn.

**Consequences, accepted.**

- On launch day every drawing saved by the new version, plain ones included, is refused by older
  installs, and a layered Club post made with it cannot be remixed there. The Play and App Store
  releases should go live together, or posts from one platform are unopenable on the other while
  review is pending.
- A gallery thumbnail of a drawing not opened since a font update can show the old glyphs until
  the drawing is opened.

**Engineering notes (mine).** The loader keeps reading v10 and migrates on load; the single-version
write rule and byte determinism (the v10 doctrine) carry over. New fields join the content hash.
Per-layer data must be length-prefixed this time so the next addition does not need a version.
The server and client check only the signature today; a thread in `messages/` should tell the
server team the version is changing before launch.
