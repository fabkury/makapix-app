# A Draft drawn fresh over a Live layer goes on a new layer

**Decided and implemented 2026-12-07** (user request, after a pros/cons review and two question
rounds the same day; every rule below is the user's unless marked *mine*). Engine:
`Session::live_edit` with the verbs `LiveEdit()` and `LiveEditEnd()`, `paint_above_live`,
`shape_commit_above` (`crates/engine/src/session.rs`); `live_shape_target`, `held_target`,
`plant_live` (`session/live.rs`); `mask_stamp`, `sprite_stamp`. Shell: `_liveEditOpen`,
`_canKeepLive`, `_endLiveEdit` and the three reopen functions in
`app/lib/editor/editor_page.live.dart`. Amends ADR 0064 and ADR 0013. No `.mkpx` change, no
journal epoch. Live layers are still behind the build switch.

**Why.** With a Shape layer active and a figure tool in hand, dragging on the canvas replaced
that layer's figure. The engine's rule was "a figure Draft over a Shape layer is that layer
being edited", and it could not tell a Draft opened from the layer apart from one drawn fresh.
So an artist who drew a line beside an existing shape lost the shape, with no warning, and the
shape vanished from the canvas while the drag was still under way. The same held for typing
over a Text layer and stamping over an Emoji layer.

**What.**

- **Only a Draft opened from a Live layer edits it.** Picking the layer's tool while it is
  active, or pressing Edit on its sheet, opens the layer as a Draft with its handles; the shell
  tells the engine with `LiveEdit()`. Commit writes that Draft back to the layer. What the
  artist sees is the rule: handles from the layer mean editing.
- **Any other Draft over a Live layer is something new**, whatever the kind of the tool and of
  the layer (a line over a Line layer included):
  - **Commit** stamps it on a new Pixel layer just above the Live layer;
  - **Keep live** makes a new Live layer just above it. The button is offered on every Draft
    that was not opened from a layer.
- **The new layer becomes the active layer**, and so does the layer made by **every** Keep
  live, from a Pixel layer too. This changes the "Active target does not move" rule of ADR 0064
  (and ADR 0013 for this case). Figures kept one after another now stack in the order they
  were drawn, and after a plain Commit the next figures are ordinary drawing on the new Pixel
  layer instead of one layer each.
- **A lock on the Live layer does not stop the new layer**: the lock protects that layer, and
  nothing touches it. **A hidden active layer refuses**, with the message it gives everywhere.
- **The layer cap refuses**, and the Draft stays open.
- One undo step. The plain Commit arms Repeat as any figure, text or emoji commit does.

**Mine, not asked.**

- **Text and Emoji tools follow the same rule.** The question rounds were about figures. But
  once Keep live makes its new layer active, typing a second caption would have replaced the
  first (a Text Draft over a Text layer was always an edit). So a Text or Emoji Draft edits a
  layer only when it was opened from it, and otherwise Commit and Keep live make new layers as
  above.
- **A Gradient Draft over a Live layer is unchanged**: Commit is refused with the layer's kind
  and Keep live adds a Gradient overlay. So are the paint tools (refused). (Superseded for the
  gradient the same day by ADR 0074: Commit paints a new Pixel layer above, Keep live makes a
  Gradient layer above.)
- **The new Pixel layer is named like any added layer** ("Layer N").
- **Echo over a span of frames, with a kept Live layer**: the kept layer is now the active one,
  so its index can be past the top of a frame with fewer layers; there the new layer goes on
  top instead of being skipped. Repeat on the frame in view moves the active layer like the
  Keep live it repeats; an Echo over other frames leaves their active layers alone, as before.
- **The edit belongs to one layer.** The engine keeps the frame and layer under edit by id and
  checks it at every use; a commit ends it, the shell's cancel ends it (`LiveEditEnd()`), and a
  figure Draft started from nothing ends it. A stale edit can therefore not turn a fresh Draft
  into an edit of another layer.

**Journals.** A journal recorded by a beta build before this decision holds figure commits over
Shape layers that meant "replace". They now replay as new layers. The user accepted that: only
internal-track drawings are affected, and only where a figure was replaced by a fresh drag.
`LiveEdit` and `LiveEditEnd` are recorded, and are invisible in a replay.

**Consequences.**

- Replacing a figure by drawing over it is gone. To change one, open it (tool or Edit) and use
  its handles; to remove it, delete the layer.
- A stray drag over a Live layer costs a layer, which Undo gives back.
- The refusal "this is a shape layer, rasterize it to paint on it" is no longer shown for a
  figure, text or emoji commit; it remains for the paint tools and the gradient.
