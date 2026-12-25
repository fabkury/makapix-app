# Remembered tool settings: no tool option is session-only

**Decided and implemented 2026-12-05** (a request from the user Monster; one round of
questions). Shell only: `app/lib/editor/tool_settings_store.dart` (the fail-soft reader),
`app/lib/editor/editor_page.toolprefs.dart` (what is stored, the restore, the save, the reset),
the `setState` override and the teardown hooks in `editor_page.dart`, one row in the View menu
(`editor_page.timeline.dart`). No engine change, no new verb, no journal epoch bump, no `.mkpx`
change.

**What.** The editor remembers the selected tool and every option of every tool. Set a brush
size, close the app, come back another day, open another drawing: the size is still there.
Until now about 45 options lived only in the editor page's state. They reset on an app restart
and also on every visit to the Club, because the shell unmounts the editor when the pillar
changes.

This reverses the "session-only" decisions of ADR 0026 (Mirror mode), 0041 (Move mode), 0043
(Eraser scope), 0046 (Stroke Draft), 0049 (Echo targets), 0050 (Constrain pill), 0051 (Eraser
Intensity) and 0057 (Wrap mode). Each of those now opens as it was left.

**User decisions.**

- **Remember every true setting**, the destructive-looking ones included: Frame scopes, Eraser
  Intensity, Mirror and Wrap modes, Stroke Draft. The cost was named and accepted: a mode left
  on a week ago is still on.
- **A way back: ☰ → View → Reset tool settings…**, behind a confirmation. Its own top-level
  menu row, and shipping no reset at all, were declined.
- **The reset covers tool options and content choices**: also AA, Pixel tap, the picker's
  Return chip, the gradient colors and dither, the pattern with its recents and preview colors,
  the Text font, spacing and recent fonts, the emoji with its scale and recents. It leaves the
  toolbar layout, the palettes and the drawing alone. Resetting the toolbar too was declined.
- **Of the view toggles only the Grid is remembered.** Onion and Overscan keep resetting to
  off.

**What is not a setting, and so is not remembered** (my call, stated before the work and not
objected to):

- Every Draft, and the HSV / Brightness-Contrast / Levels sliders, which are a pending
  adjustment and must open at identity.
- The Mirror axis position and the Ruler's points: canvas coordinates of one document. The
  Mirror **mode** is remembered and the axis opens centered.
- Zoom and pan, the primary color (remembered since 2026-12-25, see the amendment at the
  end), the Text tool's words (they
  already outlive a pillar switch, by their own rule).
- The Grid is remembered but the reset does not touch it: it is a view choice.

**How it is stored.** One JSON object under one preference key, `editor.toolSettings_v1`. The
older per-feature keys (AA, Pixel tap, the pattern, the gradient roster, Text, Emoji) stay where
they are. Stored text is untrusted: every value is checked against what the editor accepts
today, a bad or missing one keeps the default, and damaged text reads as empty. A tool id that
no longer exists, a size out of range, an unknown mode: none can reach a tool.

**How it is saved.** Not at the fifty places a setting changes. The State's `setState` override
books one save a second later; the save builds the object and writes only when its text differs
from what was stored last. Teardown and the app going to the background save at once, so a
pillar switch or an OS kill loses nothing. Nothing is saved before the startup read has landed
(the defaults would overwrite the stored settings), nor while a Live layer's in-place edit has
borrowed the tools (ADR 0064).

**Replay stays exact.** The engine boots on its defaults, so restored values must reach it and
the Journal before the first stroke. Two things guarantee it:

- `_initPersistence` waits for the settings read before it opens the drawing. The Journal's
  replay baseline, emitted at every attach, is therefore taken from the restored settings.
- The baseline now also carries `SetHsvScope` / `SetBcScope` / `SetLevelsScope`. Those three
  were sent only when their toggle changed, which was enough while they always started on
  Layer.

**Rules kept from earlier ADRs.**

- ADR 0054 / 0057: mirroring and Wrap never outlive their tool's tile. A remembered mode whose
  tile is hidden at startup is turned off by the same `_syncMirrorToShown` that enforces it
  during a session.
- ADR 0011: no Draft survives a context change. The reset leaves for the Pencil first, which
  ends every Draft and pending adjustment the usual way.

**Adding a tool option later.** Add its key to both `_toolSettingsMap` and
`_applyToolSettings`; if its verb is not in `_pushToolSettings`, send it from
`_pushRestoredToolSettings` and the replay baseline as well. An option left out goes back to
being session-only without anyone deciding so.

**Risks accepted.** A forgotten mode surprises the artist later (the reset and the visible
chips are the answer). The reset clears content choices the artist may have wanted to keep (the
dialog says so before it acts).

**Amended 2026-12-25: the primary color is remembered.** The user asked whether the primary
survives a restart, and then for the pros, cons, costs and risks of remembering it. It did not
survive, and the reason this ADR gave ("it comes from the document") was wrong: nothing in a
`.mkpx` file holds it. It came from the engine's default, black, and the editor builds a fresh
engine on every mount, so the color in hand was lost on every Club visit as well.

- **The primary color and its swap partner** (the X Command's previous color) are two more keys
  of the stored object, `primary` and `previousPrimary`, as `#RRGGBBAA`. App-wide, like every
  other setting: a new drawing and an opened one start on the remembered color.
- **Storing it per drawing, in the `.mkpx` file, was considered and not chosen** (user
  decision): about three times the work, a new ancillary chunk, and new drawings would still
  start on black.
- **Reset tool settings puts both back** to black and white (my call: the reset already goes
  back to what a fresh install has). The dialog's text was not changed.
- The engine holds the primary and `_refreshState` reads it back from there, so the restore
  sends `SetPrimaryColor` from `_pushRestoredToolSettings`. The replay baseline already
  carried the verb, so Replay is not affected and no journal epoch changes.
- A Live layer edit borrows the primary and gives it back (ADR 0064); the save is already
  skipped while one is open, so a borrowed color is never stored.
