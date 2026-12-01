# The Hand tool navigates the view with one finger

**Decided and implemented 2026-12-01** (user request, with a short design interview).

**Why.** On a touch screen the view moved only with two fingers (pinch and two-finger pan). That
is awkward one-handed and on small phones, and it gave zoom no visible control at all.

**What.** A new row-3 tool, **Hand**, dedicated to navigating the view:

- **One finger pans.** The view follows the finger once it leaves a 6 px tap slop; the pan starts
  from that point, so the view does not jump by the slop.
- **A double tap zooms in** one step (1.5x, the keyboard Commands' step) around the tapped point.
  At the zoom ceiling it does nothing. A single tap does nothing.
- **Two fingers still pinch**, exactly as under every other tool. A pinch that interrupts a Hand
  touch takes over from it, and lifting out of a pinch is never a tap.
- **Row 1 holds the zoom controls:** zoom out, a readout, zoom in, **Fit**, **1:1**, and two more
  buttons closing the row, **200%** and **50%** (double and half size; plain buttons like Fit and
  1:1, not lit chips, by user decision). The readout is the true scale, where 100% is one canvas pixel per screen pixel (the
  1:1 button's target), not the fit-relative factor the shell keeps internally. It taps to type
  an exact percentage, like every number in row 1 (the range is the zoom floor to the ceiling).

The Hand is **shell-only**, like the Ruler and the Play group: the engine has no such tool, it is
never sent as `SelectTool`, and nothing it does is journaled (the view was never part of the
Journal). Its touches run ahead of the canvas gates: navigating edits nothing, so it neither waits
for the drawing to be restored (ADR 0014) nor pauses playback (ADR 0012).

**The view glide (added the same day, user decision).** A commanded view change does not jump:
the double tap, the row's zoom out and zoom in buttons, its 200% and 50% buttons and typed percentage, Fit and
1:1 (wherever they are invoked, the menu and the keyboard included) glide to their target in 150 ms. The zoom moves geometrically
and the pan follows the scale, so the focal point holds still on every frame. Rules:

- **Input never meets a moving view.** Every pointer down, wheel notch, trackpad gesture and tool
  switch first ends a glide on its target, so no gesture maps screen to canvas through a view in
  motion (the reason the wheel was already refused mid-stroke).
- **Quick steps add up.** A step pressed during a glide counts from where the glide is heading.
- **Gestures stay immediate:** pinch, pan, wheel, trackpad. So do the keyboard zoom in and zoom
  out steps, which auto-repeat while held.
- **The OS reduce-motion setting turns the glide off.**

**Decisions.**

- **Named Hand**, the name drawing apps use for the pan tool. Declined: Navigate (too long for
  the tile), Pan (undersells the zoom row), View (collides with the menu's View section).
- **Hidden from the grid by default** (user requirement): in `kDefaultHiddenTools` for fresh
  installs and `kHiddenOnArrivalTools` for installs with a saved hidden set, the mechanism ADR 0047
  introduced for Blur. The artist turns it on in Show/hide tools.
- **Buttons, not a slider.** Row 1 scrolls sideways, and a slider inside it is fiddly. Declined:
  a log-scale zoom slider, and buttons plus slider.
- **Double tap zooms in only.** Declined: a double-tap-and-drag continuous zoom (subtle, more
  code), and a canvas that only pans.
- **Selecting the Hand cancels open Drafts**, like every tool switch (ADR 0011). Navigating in the
  middle of a Draft stays a two-finger job. Declined: Drafts that survive a visit to the Hand,
  which would touch every Draft type (hidden handles, unreachable Commit and Cancel, a third tool
  picked from the Hand) for one convenience.
- **Shift+V** selects it, pairing with V = Move. Hold-Space pan is unchanged.

**Consequences.**

- **The zoom floor moved.** It was a quarter of fit. A small canvas fits the screen at several
  screen pixels per canvas pixel, so 1:1 sat below that floor and the 1:1 button (and the existing
  "Actual pixels" Command) stopped short of it, and so would the 50% button. The floor is now a
  quarter of fit or half size, whichever is lower, in every clamp (pinch, wheel, trackpad,
  buttons), so no gesture snaps back out of such a view. Canvases whose fit scale is under 2x are
  unaffected.
- A touch keeps the meaning it began with: one that lands under the Hand stays a pan until it
  lifts, even if a keyboard Command changes the tool meanwhile.
- The tile wears the stock Material hand glyph until a generated painter is approved
  (`tools/icons/`).
