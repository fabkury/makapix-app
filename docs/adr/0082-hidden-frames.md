# A hidden frame stays in the roll and leaves every output

**Decided and implemented 2026-12-08** (user request, with a design interview; every choice
below is the user's). Engine: `Frame::hidden`, the verb `SetFramesHidden(set, bool)` in
`crates/engine/src/session/frames.rs`, the `FHID` chunk in `io.rs`
(`docs/mkpx-format/mkpx-format-spec-v10.md` §8.1). Shell: the frame sheet and the Frames page's
More sheet, `HiddenFrameWash` on the tiles, `frame_model.dart`. The term is in `CONTEXT.md`
("Hidden frame").

**What.** A frame can be **hidden**: it stays in the roll, under its own number, and is left out
of the animation. It serves two uses with one flag: trying the animation without a frame, and
keeping frames that are never meant to ship (references, sketches, alternates). The design is for
the second, long-lived use, so the flag is saved with the drawing and travels with a remix.

**Decisions.**

- **Hidden means not in the output, everywhere.** Play, exported GIF and animated WebP, the
  artwork posted to Club, the ending of a timelapse, the gallery thumbnail and the small preview
  players (Frame duration page, Crop canvas) all skip hidden frames. This is what "hidden" already
  means for a layer. Declined: Play only (the preview would disagree with the posted artwork),
  and a mix that left the timelapse ending and thumbnails alone.
- **The word is "hidden", with Hide / Show.** One word for one idea across layers and frames,
  although a hidden frame is still drawn on the canvas when it is the active frame. Declined:
  skipped, disabled, muted.
- **A hidden frame is fully editable.** It can be the active frame and every tool works on it.
  Stepping to the previous or next frame visits it. Hidden and locked stay separate ideas.
  Declined: refusing strokes, refusing activation, stepping over hidden frames.
- **A roll always keeps one frame that is not hidden.** Hiding the last one is refused with a
  status-line message; a batch that would leave none is refused whole, like every frame-set verb.
  Deleting the last frame that is not hidden, while hidden ones remain, is refused the same way.
  No output path needs an empty case. Declined: allowing it and disabling Play and export;
  showing a neighbor automatically on delete.
- **Numbers are document positions.** Frames 1 2 3 4 with 2 hidden still read 1 2 3 4; numbers
  never shift on hide or show. Declined: numbering only the frames that play.
- **A duplicate of a hidden frame is hidden.** Duplicate copies the frame as it is, as it copies
  the duration. A frame made any other way (Add frame, Import) starts shown.
- **Hide / Show lives in the frame sheet and on the Frames page.** One frame from the sheet; any
  set from the page, as one undo step. The strip gains no gesture. Declined: a strip tile menu
  item, and the Frames page alone.
- **A hidden tile is dimmed and wears the crossed-eye badge** hidden layers use, in the strip,
  the Frames page and the other frame grids. The canvas carries no cue. Declined: a canvas or
  status-line mark, and a badge without dimming.
- **Onion skin shows the nearest neighbors that are not hidden**, before and after, stepping over
  hidden frames, so it stays a preview of the motion. Declined: position neighbors.
- **Play started on a hidden frame begins at the next frame that is not hidden**, and pause
  returns to the active frame as always (ADR 0012). Play stays refused when fewer than two frames
  would play. Declined: starting at the first frame, and refusing to play.
- **A single-frame export saves the active frame, hidden or not** (PNG, still WebP, layer PNG).
  It is an explicit request for the frame on screen. Declined: refusing.
- **Hide and Show are undo steps**, named in the History list and written to the journal, like
  layer visibility. Declined: a view setting outside undo.
- **A Replay shows all the work.** Watch replay and the body of a timelapse show drawing on
  frames that end up hidden; only the ending leaves them out. Declined: cutting that work.
- **The layers file posted to Club keeps hidden frames, and the publish page says so** ("N hidden
  frames are included in the layers file") when there are any. Declined: keeping them silently,
  and stripping them (the artist's own later Club edit would lose them).
- **Older app versions refuse a file that has hidden frames, and only such a file.** The `.mkpx`
  frame record has no spare bits, so the flag goes in a new chunk, marked critical and written
  only when at least one frame is hidden. A version that does not know the chunk refuses the
  file; every other file opens as before. Declined: an optional chunk (an old version would
  play, export and post the hidden frames, and drop the flag on save), and a format version bump
  (every new file refused everywhere).
- **A keyboard Command, unbound by default**, hides or shows the active frame. Declined: a
  default key, and no Command.

**As built.**

- The Frames page's two rows, Hide frames and Show frames, sit under Timing in the More sheet,
  below the rows that were there, so the sheet's first screenful on a phone did not change. A
  row that cannot work is off and says why (every selected frame already hidden; none hidden;
  hiding the set would leave nothing to play).
- In the frame sheet the button is always on. Hiding the last frame that plays, or deleting it
  while hidden frames remain, goes to the engine, which refuses; the reason shows as a toast.
- The keyboard Command is `frame.toggleHidden`, with an empty default binding. The app has no
  screen for assigning keys yet (the bindings file is read, nothing writes it), so until that
  screen exists the Command cannot be reached from the keyboard, and the shortcuts list does not
  show it.
- Play started on a hidden frame that has no later frame to play wraps to the first one, in
  Ping-pong mode too.
- A file whose `FHID` chunk is malformed (an index twice, past the roll, every frame hidden) is
  refused as corrupt, not repaired.
- The gallery's frame count and the options row's "3 of 8" count the roll. Export messages,
  the publish draft and the still-or-animated choices count the frames that play.

**Consequences.**

- Frame count and total duration mean two things from now on: the roll (limits, numbering, frame
  sets, the journal) and what plays (Play, export, the publish draft's frame count and duration,
  still-versus-animated choices). Every reader of the frame list has to pick one. Wire indexes
  stay roll positions; nothing addresses frames by play position.
- A drawing with one frame that is not hidden is a still artwork when exported or posted, however
  many hidden frames it holds.
- An artist on an old version cannot open or remix a Club layers file that has hidden frames
  until they update. That is the price of never leaking a hidden frame.
- The hidden flag joins the frame's content hash only when set, so files without hidden frames
  stay byte-identical to today's.
