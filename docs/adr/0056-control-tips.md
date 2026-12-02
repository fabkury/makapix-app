# Control tips: the help band explains the control tapped last

**Decided and first pass implemented 2026-12-02** (user request, with a design interview). Shell
only: no engine change, no verb, nothing journaled or persisted.

**Why.** The help band taught one thing per tool: the tool tip. Everything inside a tool's
options row was left to a floating tooltip, which on a phone needs a long press, opens under
the finger, and is found by almost nobody. The Slow and Draft chips had just traded their words
for symbols, and the Constrain pill never had words. The editor should explain itself well
beyond the row-3 tools.

**What.** A tap on a control that has a **control tip** puts that tip in the help band, in
place of the tool tip: the control's own symbol, its name in bold, a middle dot, and one or two
short sentences. The tap still does its work; it acts and explains at once.

- **Last tapped wins.** The tip stays until another control with a tip is tapped, or until a
  tool is selected. Tapping the current tool's tile brings its tool tip back. No timer
  (declined: slow readers lose the text) and no revert on the next stroke (declined).
- **One tip per state where the states differ in kind.** The Move tool's Frame / Layer /
  Selection toggle has a tip per segment, and the Constrain pill a tip per mode, shown for the
  mode just entered. A plain on/off chip has one tip, the same on and off.
- **The band never changes size.** A control tip uses the same fixed two lines (one in
  landscape) as a tool tip. On a change the text starts white and settles to its resting color
  in about a second, so the eye catches that the band answered; no motion, no reflow.
- **The floating tooltip says the same words.** It is kept for desktop hover, and reads the
  same name and tip from the same messages, so the two cannot drift.
- **A tip whose control left the screen gives way** to the tool tip (the AA chip hides with a
  Square brush, the Hold chip with Precision off).

**Scope of the first pass.** The Move row (Frame, Layer, Selection, Wrap, Slow), the shared
stroke chips (Draft, AA, Precision mode, Hold), and the Constrain pill's four modes: thirteen
tips. The Slow chip is one widget, so it explains itself on every row that shows it. Planned
next, on the user's word: the remaining chips and toggles, sliders (on drag start), and
disabled controls (why it is disabled), which do not receive taps today and need a wrapper.
One-shot actions and anything inside a sheet or page stay out.

**How.** `app/lib/editor/help_topics.dart` is the catalog: the `HelpTopic` enum with each
topic's name and tip, and nothing else, so it can be tested without the engine.
`widgets/help_band.dart` is the band. The editor holds `_helpTopic` (set by `_showHelp`, called
from each wired control's tap handler; cleared in `_selectTool`). Adding a control tip is one
enum value, one `help…` message in the eight ARB files, and one `_showHelp` call.

**Text rules.** A control tip must fit the band's two lines on a 360 px phone, name included,
in all eight languages (`test/l10n/control_tip_fit_test.dart`, T5c). It teaches what the
control does to someone who has never used it, names on-screen options by their labels, ends
as a sentence, and, like the tool tips, never tells the artist to commit. Each language is
reviewed by an independent reader (docs/i18n/TESTING.md, T8).

**Accepted costs.** A tap cannot explain without acting (fine for toggles: a second tap undoes
it). After any wired tap the tool tip is one tile tap away rather than on screen.
