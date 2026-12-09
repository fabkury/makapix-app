# A frame may last up to 4 seconds

**Decided and implemented 2026-12-09** (the user's request). Engine: `MAX_DURATION_US` in
`crates/engine/src/document.rs` goes from 1 000 000 to 4 000 000. Shell: `kMaxDurationUs` in
`app/lib/editor/frames/frame_model.dart`, the Frame duration page
(`frames/frame_duration_page.dart`), the Frames page's pin report, the frame sheet's subtitle.

**Why.** A hold longer than 1 s had to be built from identical frames (a 3 s hold was three
frames). That spends frame slots, clutters the film strip, and means a change to the held image
is made three times. An imported GIF or WebP with a pause frame of 2 or 3 s was shortened to
1 s, so editing or remixing such a post changed its rhythm.

**What changed.**

- Every duration verb, every import and the `.mkpx` loader clamp through
  `Document::clamp_duration`, so one constant moves them all. The floor (16 667 µs) stays.
- The file format does not change: `duration_us` was always a `u32`. No version bump.
- Playback needed nothing: the engine reports the whole wait to the next frame, and the
  shell's timer half waits that long (`advanceUnclamped`); the ticker half clamps a tick, not a
  frame.
- The exporters needed nothing: GIF, WebP and the timelapse all carry 4 s.

**The Frame duration page below 1 fps** (user decisions):

- The slowest rate is 0.25 fps. There is no whole rate below 1 fps, so from 1 fps down the fps
  stepper moves by **whole seconds**: 1, 0.5, 0.33, 0.25 fps. Chosen over stopping the stepper
  at 1 fps and over steps of 0.25 fps (which gives 1333.3 ms).
- **No new chips and no change to the ms stepper.** A long hold is typed in the ms field or
  reached with a few taps of the fps stepper.
- Added without asking: below 1 fps the fps field shows two decimals where one cannot tell 3 s
  from 4 s (0.33, 0.25; 0.5 stays 0.5), and a typed rate that reads as a whole number of
  seconds lands on it (0.33 is 3000 ms, not 3030.3 ms), so what the stepper shows can be typed
  back. The frame sheet's subtitle shows two decimals above 1 s for the same reason.

**Older app versions shorten the frame, and this is accepted** (user decision; the alternative
was a format version bump so that older apps refuse the file). A build from before this change
pins a longer frame at 1 s when it loads the file. The pin changes what the stored content hash
covered, so its loader reports the hash warning, which the shell only logs: the artist sees
nothing, and a save keeps the shorter duration. This reaches an install that is behind (the
two stores do not update together) and someone on an older build who edits or remixes a post
through its `.mkpx` layers file. Only timing is lost, never pixels, and the published WebP
plays right everywhere.

**Journal epoch 11.** The Frames page sends the duration that was asked and lets the engine pin
it ("apply and report"), so a journal recorded before this change can hold a
`SetFrameDurations` or `ScaleFrameDurations` whose result was pinned at 1 s. Replayed now, it
comes out longer, up to 4 s. Only timing differs (and with it the timelapse's finale), never
pixels. The Frame duration page clamps before it sends, so its verb is not affected.

**Side effects to know.**

- A frame that is 4 s long looks frozen while playing, in the editor and as a tile in a feed.
- The timelapse finale never cuts a full play short (`finaleLoopCount`), so a loop of several
  long frames makes a long finale.
- The "N frames pinned at …" report of the Frames page now says 4000 ms.

**Not checked.** Whether the physical players or the server assume a shorter frame. Browsers
and the app's feed player do not.

**Tests.** Engine: `roundtrips_a_four_second_frame_and_pins_a_longer_one` (io),
`playback_holds_a_four_second_frame` (session), the duration cases in `session/frames.rs`.
Shell: `app/test/frame_duration_page_test.dart` (the numbers, the whole-second steps, the page
up to 4 s), `frame_set_test.dart` (pin counts), `journal_format_test.dart` (epoch 10 still
reads). Nothing was checked on a device.
