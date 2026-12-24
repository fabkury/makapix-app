//! Live layers in the session (ADR 0064): making one, editing it in place, rasterizing it, and
//! keeping every other verb from painting on it.
//!
//! **Making one.** `ShapeKeepLive()` is the Commit pill's third choice on a shape, line, or
//! gradient Draft: instead of painting the active layer it puts the figure or the gradient on
//! a new Live layer just above, with every setting that shaped it. The new layer becomes the
//! active one (ADR 0073), so what is kept one after another stacks in the order it was made.
//! A Gradient layer (ADR 0074) fills the canvas; nothing is selected when one is made, because
//! a Live layer holds no selection.
//!
//! **Editing one.** The shell opens a Draft from a Live layer's settings when the artist picks
//! its tool or presses Edit, and says so with `LiveEdit()`. While that layer is under edit the
//! Draft IS the layer: the display shows the layer drawn from the Draft (under its own
//! opacity, blend mode, and Effects), and `ShapeCommit()` or `ShapeKeepLive()` write the
//! Draft's settings back to the layer as one undo step. Nothing is stamped. Every commit ends
//! the edit; `LiveEditEnd()` ends it for a cancel.
//!
//! **Drawing over one (ADR 0073).** A Draft that was NOT opened from the layer is something
//! new, whatever its kind. Nothing paints on a Live layer, so its commit goes on a new layer
//! just above, which becomes the active one: a Pixel layer for the plain commit (a figure, a
//! gradient, typed words, an emoji: `Session::paint_above_live`), a Live layer for Keep live. A lock on
//! the layer below is no obstacle; a hidden active layer refuses as it does everywhere.
//!
//! **Protecting one.** A Live layer's pixels are derived from its settings, so nothing may
//! paint on them:
//!
//! * a verb aimed at the active layer is refused with a message (`Session::layer_block`);
//! * a verb that paints a whole frame or a set of layers (a frame-scope adjustment, a Layers
//!   page batch, a frame flip) **skips** the Live layers and says how many, through
//!   [`Session::keep_live_pixels`]: one guard at the two structural chokepoints, so a new verb
//!   is covered without knowing about it;
//! * the canvas-wide transforms that would leave a skipped layer out of place (flip or rotate
//!   the canvas, Scale image) rasterize the Live layers first and say so; a resize or a crop
//!   only moves the canvas under them, so they are shifted and stay Live.
//!
//! Move is not painting: a layer move shifts the settings and the layer is redrawn. The same
//! holds for the Rotate and Resize tools on a Shape or Line layer, and for its Transform effect
//! (ADR 0072): they work on the figure's settings, and the figure is drawn afresh
//! (`session/canvas.rs`, `Layer::build_look`).
//!
//! **Curve layers** (ADR 0095) are drawn by the engine too, but the shell holds the curve while
//! it is a Draft, so `CurveKeepLive` carries it whole, both to make a layer and to write back
//! to the one under edit (`session/curve.rs`).
//!
//! **Text and Emoji layers** work the same way with one difference: the SHELL draws them (it
//! owns fonts, layout, and the emoji set), so their verbs carry the drawn block next to the
//! settings. `MaskKeepLive` / `SpriteKeepLive` are the Commit pill's third choice on a Text or
//! Emoji Draft; with a Text or Emoji layer under edit they replace what it holds (the in-place
//! edit). The block is stamped PLAIN: no selection, pattern, mirror, or wrap, so the shell can
//! redraw it bit for bit and a Move is a pure shift. `LiveRedrawMask` / `LiveRedrawSprite` are
//! that redraw: the shell sends them for every such layer right after a load (user decision,
//! ADR 0065: the settings are the truth, the stored pixels a working copy). They change pixels
//! outside undo, so they act only while the history is empty, which it is after a load.

use super::mask::BitMask;
use super::sprite::Sprite;
use super::Session;
use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::Frame;
use crate::geom::Point;
use crate::live::{CurveLive, GradientLive, Held, Live, ShapeSpec};
use crate::tool::ToolKind;

/// What a Live layer is made from, kept so Repeat and Echo can make another (ADR 0066).
#[derive(Clone)]
pub(super) enum LiveSeed {
    Shape(ShapeSpec),
    Gradient(GradientLive),
    Curve(CurveLive),
    Text { mask: BitMask, pos: Point, color: Rgba8, data: Vec<u8> },
    Emoji { sprite: Sprite, scale: u32, pos: Point, data: Vec<u8> },
}

impl LiveSeed {
    /// The op token of the Echo swatch.
    pub(super) fn label(&self) -> &'static str {
        match self {
            LiveSeed::Shape(s) if s.kind == ToolKind::Line => "live-line",
            LiveSeed::Shape(_) => "live-shape",
            LiveSeed::Gradient(_) => "live-gradient",
            LiveSeed::Curve(_) => "live-curve",
            LiveSeed::Text { .. } => "live-text",
            LiveSeed::Emoji { .. } => "live-emoji",
        }
    }

    pub(super) fn history_op(&self) -> crate::history::Op {
        match self {
            LiveSeed::Shape(s) => crate::history::Op::of_tool(s.kind),
            LiveSeed::Gradient(_) => crate::history::Op::Gradient,
            LiveSeed::Curve(_) => crate::history::Op::Curve,
            LiveSeed::Text { .. } => crate::history::Op::Text,
            LiveSeed::Emoji { .. } => crate::history::Op::Emoji,
        }
    }

    pub(super) fn same(&self, o: &LiveSeed) -> bool {
        match (self, o) {
            (LiveSeed::Shape(a), LiveSeed::Shape(b)) => a == b,
            (LiveSeed::Gradient(a), LiveSeed::Gradient(b)) => a == b,
            (LiveSeed::Curve(a), LiveSeed::Curve(b)) => a == b,
            (LiveSeed::Emoji { sprite, scale, pos, .. }, LiveSeed::Emoji { sprite: a, scale: b, pos: c, .. }) => {
                sprite == a && scale == b && pos == c
            }
            _ => false, // a text is always a new swatch, as its stamp is
        }
    }

    /// The numbers and colors the shell draws on the swatch (the shapes' as the figure commit's).
    pub(super) fn swatch(&self) -> (Vec<f32>, Vec<Rgba8>) {
        match self {
            LiveSeed::Shape(s) => (
                vec![match s.kind {
                    ToolKind::Rectangle => 1.0,
                    ToolKind::Ellipse => 2.0,
                    ToolKind::Triangle => 3.0,
                    _ => 0.0,
                }],
                vec![s.color],
            ),
            // Its first and last colors, as the Gradient commit's swatch.
            LiveSeed::Gradient(g) => (vec![], g.stops.first().into_iter().chain(g.stops.last()).map(|s| s.0).collect()),
            LiveSeed::Text { color, .. } | LiveSeed::Curve(CurveLive { color, .. }) => (vec![], vec![*color]),
            LiveSeed::Emoji { scale, .. } => (vec![*scale as f32], vec![]),
        }
    }

    pub(super) fn retained_bytes(&self) -> usize {
        match self {
            LiveSeed::Shape(_) | LiveSeed::Gradient(_) => 0,
            LiveSeed::Curve(c) => std::mem::size_of_val(&c.pts[..]) + c.nodes.len(),
            LiveSeed::Text { data, .. } | LiveSeed::Emoji { data, .. } => data.len(),
        }
    }
}

/// Where a Text or Emoji layer may sit: inside the range its settings can store, so the
/// pixels are drawn where the settings say.
fn held_pos(x: i32, y: i32) -> Point {
    let lim = crate::live::MAX_LIVE_COORD;
    Point::new(x.clamp(-lim, lim), y.clamp(-lim, lim))
}

impl Session {
    /// The figure Draft as a Shape layer's settings: the Draft's endpoints in canvas
    /// coordinates and every live setting that shapes the figure. `None` without a Draft or
    /// with a tool that draws no figure.
    fn shape_draft_spec(&self) -> Option<ShapeSpec> {
        let (a, b) = self.shape_draft?;
        if !ShapeSpec::holds(self.tool) {
            return None;
        }
        let o = self.doc.origin();
        Some(ShapeSpec {
            kind: self.tool,
            a: Point::new(a.x - o.x, a.y - o.y),
            b: Point::new(b.x - o.x, b.y - o.y),
            // One turn is enough: the same angle, inside the settings' range.
            rot_mrad: ((self.shape_rotation as f64 * 1000.0).round() as i64 % 6283) as i32,
            tip_milli: (self.triangle_tip * 1000.0).round() as i32,
            color: self.settings.primary,
            fill: self.settings.shape_fill,
            line_width: self.settings.line_width.clamp(1, crate::live::MAX_LIVE_LINE_WIDTH),
            aa: self.settings.aa,
            symmetry: self.settings.symmetry,
            wrap: self.settings.edge_wrap,
        })
    }

    /// The gradient Draft as a Gradient layer's settings (ADR 0074): the Draft's endpoints in
    /// canvas coordinates and the Gradient tool's settings. `None` without a Draft, with
    /// another tool in hand, or with fewer than two stops (nothing to draw between).
    fn gradient_draft_spec(&self) -> Option<GradientLive> {
        let (a, b) = self.shape_draft?;
        let g = &self.settings.gradient;
        if self.tool != ToolKind::Gradient || g.stops.len() < 2 {
            return None;
        }
        let o = self.doc.origin();
        Some(GradientLive {
            kind: g.kind,
            a: Point::new(a.x - o.x, a.y - o.y),
            b: Point::new(b.x - o.x, b.y - o.y),
            smooth: g.smoothstep,
            dither: g.dither,
            stops: g
                .stops
                .iter()
                .take(crate::live::MAX_LIVE_GRADIENT_STOPS)
                .map(|s| (s.color, (s.t as f64 * 1_000_000.0).round().clamp(0.0, 1_000_000.0) as u32))
                .collect(),
        })
    }

    /// The open figure or gradient Draft as the settings of the Live layer it would make.
    fn draft_live(&self) -> Option<Live> {
        if self.tool == ToolKind::Gradient {
            self.gradient_draft_spec().map(Live::Gradient)
        } else {
            self.shape_draft_spec().map(Live::Shape)
        }
    }

    /// The active layer's index when the open Draft edits it in place: it is a Shape layer
    /// with a figure tool in hand, or a Gradient layer with the Gradient tool, and the Draft
    /// was opened from this very layer (`LiveEdit()`, ADR 0073). A Draft drawn fresh is
    /// something new, never an edit.
    fn live_shape_target(&self) -> Option<usize> {
        if self.fx_edit.is_some() {
            return None; // the Draft was opened from one of the layer's Effects, not from the layer
        }
        let f = self.doc.active_frame();
        let fits = match &f.active_layer().live {
            Some(Live::Shape(_)) => ShapeSpec::holds(self.tool),
            Some(Live::Gradient(_)) => self.tool == ToolKind::Gradient,
            _ => false,
        };
        (fits && self.live_edit_here()).then_some(f.active_layer)
    }

    fn clear_shape_draft(&mut self) {
        self.shape_draft = None;
        self.live_edit = None;
        self.shape_rotation = 0.0;
        self.triangle_tip = 0.0;
    }

    /// Write the open figure or gradient Draft back to the active Shape or Gradient layer
    /// (see the module doc). Returns false when this is not an in-place edit, so the caller
    /// goes on to its own work. A lock freezes a Live layer's settings: refused, the Draft kept.
    pub(super) fn shape_commit_in_place(&mut self) -> bool {
        let Some(li) = self.live_shape_target() else { return false };
        let Some(live) = self.draft_live() else { return true }; // nothing drafted: nothing to do
        if self.doc.active_frame().layers[li].locked {
            self.refuse("the layer is locked, unlock it to change it");
            return true;
        }
        self.set_live(li, live);
        self.clear_shape_draft();
        true
    }

    /// Give layer `li` of the active frame the settings `live`, which the engine draws: one undo
    /// step, and nothing when it has them already.
    pub(super) fn set_live(&mut self, li: usize, live: Live) {
        let live = live.canonical();
        if self.doc.active_frame().layers[li].live.as_ref() == Some(&live) {
            return;
        }
        let canvas = self.doc.canvas_rect();
        self.edit_frame(|s| {
            let l = &mut s.doc.active_frame_mut().layers[li];
            l.live = Some(live);
            l.render_live(canvas);
        });
    }

    /// `ShapeKeepLive()`: the open shape, line, or gradient Draft becomes a new Live layer just
    /// above the active layer, and that layer becomes the active one. With a Shape or Gradient
    /// layer under edit it is the same as `ShapeCommit()`: the layer being edited takes the
    /// Draft. One undo step. Refused at the layer cap; a no-op without such a Draft, and for a
    /// gradient while something is selected (a Gradient layer fills the canvas, which is not
    /// what the Draft shows then).
    pub fn shape_keep_live(&mut self) {
        if self.shape_commit_in_place() {
            return;
        }
        let seed = match self.draft_live() {
            Some(Live::Shape(spec)) => LiveSeed::Shape(spec),
            Some(Live::Gradient(g)) if !self.has_selection() => LiveSeed::Gradient(g),
            _ => return,
        };
        let layers = self.doc.active_frame().layers.len();
        self.plant_live(&seed, "ShapeKeepLive");
        if self.doc.active_frame().layers.len() == layers {
            return; // refused: the Draft stays
        }
        self.arm_repeat(super::RepeatOp::KeepLive(seed)); // ADR 0066
        self.clear_shape_draft();
    }

    /// Make a new Live layer from `seed` just above the active layer and make it the active
    /// one (ADR 0073). One undo step. Refused at the layer cap. The body of every Keep live that makes
    /// a layer, and of its Repeat.
    pub(super) fn plant_live(&mut self, seed: &LiveSeed, verb: &str) {
        let len = self.doc.active_frame().layers.len();
        if len >= crate::document::MAX_LAYERS {
            self.refuse_layer_cap(verb);
            return;
        }
        let canvas = self.doc.canvas_rect();
        let (live, pixels) = match seed {
            LiveSeed::Shape(spec) => (Live::Shape(spec.clone()).canonical(), None),
            LiveSeed::Gradient(g) => (Live::Gradient(g.clone()).canonical(), None),
            LiveSeed::Curve(c) => (Live::Curve(c.clone()).canonical(), None),
            LiveSeed::Text { mask, pos, color, data } => {
                (Live::Text(Held { pos: *pos, data: data.clone() }), Some(self.mask_pixels(mask, *pos, *color)))
            }
            LiveSeed::Emoji { sprite, scale, pos, data } => {
                (Live::Emoji(Held { pos: *pos, data: data.clone() }), Some(self.sprite_pixels(sprite, *scale, *pos)))
            }
        };
        self.edit_frame(|s| {
            let mut l = s.doc.new_layer(live.default_layer_name());
            l.live = Some(live);
            match pixels {
                Some(p) => l.pixels = p,
                None => l.render_live(canvas),
            }
            let f = s.doc.active_frame_mut();
            f.active_layer += 1; // the new layer is the active one (ADR 0073)
            f.layers.insert(f.active_layer, l);
        });
        if self.doc.active_frame().layers.len() > len {
            self.clear_move_group(); // focus moved to a new layer, as `add_layer`
        }
    }

    // ---- Text and Emoji layers ----

    /// The active layer's index when it is a Text layer (`text`) or an Emoji layer under edit
    /// (`LiveEdit()`, ADR 0073): the layer a Text or Emoji Draft edits in place.
    pub(super) fn held_target(&self, text: bool) -> Option<usize> {
        let f = self.doc.active_frame();
        let hit = match &f.active_layer().live {
            Some(Live::Text(_)) => text,
            Some(Live::Emoji(_)) => !text,
            _ => false,
        };
        (hit && self.live_edit_here()).then_some(f.active_layer)
    }

    /// A layer buffer holding `mask` stamped plain at canvas `pos` in `color`.
    fn mask_pixels(&self, mask: &BitMask, pos: Point, color: Rgba8) -> RgbaBuffer {
        let mut buf = RgbaBuffer::from_size(self.doc.storage());
        let o = self.doc.origin();
        mask.for_each_set(|x, y| buf.set(pos.x.saturating_add(o.x).saturating_add(x), pos.y.saturating_add(o.y).saturating_add(y), color));
        buf
    }

    /// A layer buffer holding `sprite`, enlarged `scale` times, stamped plain at canvas `pos`.
    fn sprite_pixels(&self, sprite: &Sprite, scale: u32, pos: Point) -> RgbaBuffer {
        let mut buf = RgbaBuffer::from_size(self.doc.storage());
        let o = self.doc.origin();
        sprite.for_each_scaled(scale, |x, y, c| {
            buf.set(pos.x.saturating_add(o.x).saturating_add(x), pos.y.saturating_add(o.y).saturating_add(y), c)
        });
        buf
    }

    /// The shared body of `MaskKeepLive` and `SpriteKeepLive`: a new layer above the active
    /// one (and Repeat is armed, ADR 0066), or, when the active layer is of the same kind and
    /// under edit (`target`), that layer takes what `seed` holds: the in-place edit. One undo
    /// step.
    fn keep_held(&mut self, verb: &str, target: Option<usize>, seed: LiveSeed) {
        self.live_edit = None; // read into `target` already: the commit ends the edit
        let Some(li) = target else {
            let layers = self.doc.active_frame().layers.len();
            self.plant_live(&seed, verb);
            if self.doc.active_frame().layers.len() > layers {
                self.arm_repeat(super::RepeatOp::KeepLive(seed));
            }
            return;
        };
        let (live, pixels) = match &seed {
            LiveSeed::Text { mask, pos, color, data } => {
                (Live::Text(Held { pos: *pos, data: data.clone() }), self.mask_pixels(mask, *pos, *color))
            }
            LiveSeed::Emoji { sprite, scale, pos, data } => {
                (Live::Emoji(Held { pos: *pos, data: data.clone() }), self.sprite_pixels(sprite, *scale, *pos))
            }
            LiveSeed::Shape(_) | LiveSeed::Gradient(_) | LiveSeed::Curve(_) => return,
        };
        let l = &self.doc.active_frame().layers[li];
        if l.locked {
            self.refuse("the layer is locked, unlock it to change it");
            return;
        }
        if l.live.as_ref() == Some(&live) && l.pixels.content_hash() == pixels.content_hash() {
            return; // already so
        }
        self.live_write = true; // same settings, new pixels: not a stray paint (the guard)
        self.edit_frame(|s| {
            let l = &mut s.doc.active_frame_mut().layers[li];
            l.live = Some(live);
            l.pixels = pixels;
        });
        self.live_write = false;
    }

    /// `MaskKeepLive(x, y, w, h, bits, #color, data)`: typed words kept as a Text layer (see
    /// the module doc). `data` is the shell's settings, hex. Any open mask draft is dropped.
    pub fn mask_keep_live(&mut self, x: i32, y: i32, mask: BitMask, color: Rgba8, data: Vec<u8>) {
        self.mask_draft = None;
        let seed = LiveSeed::Text { mask, pos: held_pos(x, y), color, data };
        self.keep_held("MaskKeepLive", self.held_target(true), seed);
    }

    /// `SpriteKeepLive(x, y, scale, w, h, pixels, data)`: an emoji kept as an Emoji layer.
    pub fn sprite_keep_live(&mut self, x: i32, y: i32, scale: u32, sprite: Sprite, data: Vec<u8>) {
        self.sprite_draft = None;
        let seed = LiveSeed::Emoji { sprite, scale, pos: held_pos(x, y), data };
        self.keep_held("SpriteKeepLive", self.held_target(false), seed);
    }

    /// Replace the working-copy pixels of a Text or Emoji layer (see the module doc). Only
    /// while the history is empty: an untracked pixel change under existing undo records would
    /// break them. `frame` and `layer` are indices; the kind must match.
    fn live_redraw(&mut self, frame: usize, layer: usize, text: bool, pixels: impl FnOnce(&Session, Point) -> RgbaBuffer) {
        if self.doc.can_undo() || self.doc.can_redo() {
            return;
        }
        let Some(l) = self.doc.frames.get(frame).and_then(|f| f.layers.get(layer)) else { return };
        let pos = match &l.live {
            Some(Live::Text(h)) if text => h.pos,
            Some(Live::Emoji(h)) if !text => h.pos,
            _ => return,
        };
        let px = pixels(self, pos);
        if px.content_hash() != self.doc.frames[frame].layers[layer].pixels.content_hash() {
            self.doc.frames[frame].layers[layer].pixels = px;
            self.mem_recalibrate();
        }
    }

    /// `LiveRedrawMask(frame, layer, w, h, bits, #color)`.
    pub fn live_redraw_mask(&mut self, frame: usize, layer: usize, mask: BitMask, color: Rgba8) {
        self.live_redraw(frame, layer, true, |s, pos| s.mask_pixels(&mask, pos, color));
    }

    /// `LiveRedrawSprite(frame, layer, scale, w, h, pixels)`.
    pub fn live_redraw_sprite(&mut self, frame: usize, layer: usize, scale: u32, sprite: Sprite) {
        self.live_redraw(frame, layer, false, |s, pos| s.sprite_pixels(&sprite, scale, pos));
    }

    /// The active frame with the Text or Emoji layer under edit drawn from the open Draft, for
    /// the display. `None` when no such edit is under way.
    pub(super) fn held_edit_preview_frame(&self) -> Option<Frame> {
        let (li, pixels) = if let (Some(d), Some(li)) = (&self.mask_draft, self.held_target(true)) {
            (li, self.mask_pixels(&d.mask, d.pos, self.settings.primary))
        } else if let (Some(d), Some(li)) = (&self.sprite_draft, self.held_target(false)) {
            (li, self.sprite_pixels(&d.sprite, d.scale, d.pos))
        } else {
            return None;
        };
        let mut frame = self.doc.active_frame().clone(); // copy-on-write
        frame.layers[li].pixels = pixels;
        Some(frame)
    }

    /// `RasterizeLayer(layer)`: turn a Live layer of the active frame into a Pixel layer that
    /// looks the same. Its Effects stay (they work on any layer). One undo step; refused on a
    /// locked layer; a no-op on a Pixel layer.
    pub fn rasterize_layer(&mut self, layer: usize) {
        let Some(l) = self.doc.active_frame().layers.get(layer) else { return };
        if l.live.is_none() {
            return;
        }
        if l.locked {
            self.refuse("the layer is locked, unlock it to change it");
            return;
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[layer].rasterize());
    }

    /// The active frame with the Shape or Gradient layer under edit drawn from the open Draft,
    /// for the display (see the module doc). `None` when no in-place edit is under way.
    pub(super) fn live_edit_preview_frame(&self) -> Option<Frame> {
        let li = self.live_shape_target()?;
        let live = self.draft_live()?;
        let mut frame = self.doc.active_frame().clone(); // copy-on-write
        frame.layers[li].live = Some(live);
        frame.layers[li].render_live(self.doc.canvas_rect());
        Some(frame)
    }

    /// Whether the open figure Draft is an in-place edit, so the plain Draft overlay must not
    /// also draw it.
    pub(super) fn live_edit_open(&self) -> bool {
        self.shape_draft.is_some() && self.live_shape_target().is_some()
    }

    /// THE guard (see the module doc): after a frame or document mutation, every Live layer
    /// whose settings are unchanged but whose pixels are not gets its pixels back. `before`
    /// holds the frames as they were. Returns how many layers were put back.
    ///
    /// A layer is matched by frame id and layer id; one that was removed, replaced, or
    /// rasterized by the verb is none of this guard's business. Skipped entirely when the
    /// storage geometry changed (a resize, crop, or scale rebuilt every buffer: those verbs
    /// deal with Live layers themselves).
    pub(super) fn keep_live_pixels(&mut self, before: &[Frame], storage_before: crate::geom::Size) -> usize {
        if self.doc.storage() != storage_before || self.live_write {
            return 0;
        }
        let mut kept = 0;
        for bf in before {
            if !bf.layers.iter().any(|l| l.live.is_some()) {
                continue;
            }
            let Some(fi) = self.doc.frame_index_by_id(bf.id) else { continue };
            for bl in bf.layers.iter().filter(|l| l.live.is_some()) {
                let Some(li) = self.doc.frames[fi].layer_index_by_id(bl.id) else { continue };
                let cur = &mut self.doc.frames[fi].layers[li];
                if cur.live == bl.live && cur.pixels.content_hash() != bl.pixels.content_hash() {
                    cur.pixels = bl.pixels.clone();
                    kept += 1;
                }
            }
        }
        kept
    }

    /// Tell the artist that `n` Live layers were left as they are by the verb that just ran.
    pub(super) fn note_live_skipped(&mut self, n: usize) {
        if n > 0 {
            self.refuse(&format!("{} live layer{} left unchanged, rasterize to change", n, if n == 1 { "" } else { "s" }));
        }
    }

    /// Rasterize every Live layer of the document, for a canvas-wide transform that cannot
    /// leave them behind (see the module doc). Call inside the verb's own `edit_doc`, so the
    /// one undo step brings them back. Returns how many there were.
    pub(super) fn rasterize_all_live(&mut self) -> usize {
        let mut n = 0;
        for l in self.doc.frames.iter_mut().flat_map(|f| f.layers.iter_mut()) {
            if l.live.is_some() {
                l.rasterize();
                n += 1;
            }
        }
        n
    }

    pub(super) fn note_live_rasterized(&mut self, n: usize) {
        if n > 0 {
            self.refuse(&format!("{} live layer{} rasterized by this change", n, if n == 1 { " was" } else { "s were" }));
        }
    }

    /// Shift what every layer holds in canvas coordinates by `(dx, dy)`: the canvas origin moved
    /// under the drawing (a resize or a crop). Live settings and Gradient overlay endpoints
    /// move; a shape is redrawn against the new canvas. Call after the canvas size is set.
    pub(super) fn shift_canvas_anchored(&mut self, dx: i32, dy: i32) {
        let canvas = self.doc.canvas_rect();
        for l in self.doc.frames.iter_mut().flat_map(|f| f.layers.iter_mut()) {
            crate::fx::translate(&mut l.effects, dx, dy);
            if let Some(live) = &mut l.live {
                live.translate(dx, dy);
                l.render_live(canvas);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::color::Rgba8;
    use crate::render;
    use crate::session::Session;

    const RED: Rgba8 = Rgba8::rgb(255, 0, 0);

    /// A 16×16 drawing, a filled red rectangle Draft from (2,2) to (5,5), Rectangle tool in hand.
    fn drafted() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ff0000); ShapeSet(2,2,5,5)").unwrap();
        s
    }

    fn shown(s: &Session, x: i32, y: i32) -> Rgba8 {
        render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect()).get(x, y)
    }

    fn spec(s: &Session, li: usize) -> Option<String> {
        s.doc.active_frame().layers[li].live.as_ref().map(|l| l.spec())
    }

    fn spec_at(s: &Session, fi: usize, li: usize) -> Option<String> {
        s.doc.frames[fi].layers[li].live.as_ref().map(|l| l.spec())
    }

    #[test]
    fn keep_live_makes_a_layer_above_and_makes_it_active() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!(f.layers.len(), 2);
        assert_eq!(f.active_layer, 1, "the new layer is the active one (ADR 0073)");
        assert!(f.layers[0].pixels.is_empty(), "nothing was stamped on the layer below");
        assert_eq!(f.layers[1].name, "Shape");
        assert_eq!(spec(&s, 1).unwrap(), "shape,Rectangle,2,2,5,5,0,0,#FF0000FF,fill,1,crisp,off,c,c,off");
        assert_eq!(shown(&s, 3, 3), RED);
        assert!(s.shape_draft().is_none(), "the Draft is consumed");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        assert_eq!(s.doc.active_frame().active_layer, 0);
        assert_eq!(shown(&s, 3, 3), Rgba8::TRANSPARENT);
        // The plain commit still stamps, as before.
        let mut p = drafted();
        p.run_script("ShapeCommit()").unwrap();
        assert_eq!(p.doc.active_frame().layers.len(), 1);
        assert!(p.doc.active_frame().layers[0].live.is_none());
        assert_eq!(shown(&p, 3, 3), RED);
        // A Line is named a Line.
        let mut l = Session::new(16, 16);
        l.run_script("SelectTool(Line); ShapeSet(0,0,9,9); ShapeKeepLive()").unwrap();
        assert_eq!(l.doc.active_frame().layers[1].name, "Line");
    }

    /// A 16×16 drawing with a red-to-blue gradient Draft across row 0, Gradient tool in hand.
    fn gradient_drafted() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Gradient); SetGradientStops([#ff0000@0,#0000ff@1]); ShapeSet(0,0,15,0)").unwrap();
        s
    }

    const BLUE: Rgba8 = Rgba8::rgb(0, 0, 255);

    #[test]
    fn a_gradient_kept_live_is_a_layer_that_fills_the_canvas() {
        // ADR 0074. On an empty layer the gradient shows, which an overlay never could.
        let mut s = gradient_drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (2, 1));
        assert!(f.layers[0].pixels.is_empty(), "nothing was painted on the layer below");
        assert!(f.layers[1].effects.is_empty(), "a layer, not an overlay");
        assert_eq!(f.layers[1].name, "Gradient");
        assert_eq!(spec(&s, 1).unwrap(), "gradient,Linear,0,0,15,0,linear,0,#FF0000FF@0,#0000FFFF@1000000");
        assert_eq!((shown(&s, 0, 0), shown(&s, 15, 15)), (RED, BLUE));
        assert!(s.shape_draft().is_none(), "the Draft is consumed");
        assert!(s.can_repeat());
        // It is exactly what the plain commit paints.
        let mut p = gradient_drafted();
        p.run_script("ShapeCommit()").unwrap();
        assert_eq!(p.doc.active_frame().layers.len(), 1);
        assert_eq!(frame_hash(&p), frame_hash(&s));
        // Repeat makes another; Undo takes each away.
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        s.run_script("Undo(); Undo()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        assert_eq!(shown(&s, 0, 0), Rgba8::TRANSPARENT);
        // With something selected the Draft shows a gradient inside the selection, which a
        // Gradient layer cannot hold: nothing happens, and the Draft stays.
        let mut sel = gradient_drafted();
        sel.run_script("SelectAll(); ShapeKeepLive()").unwrap();
        assert_eq!(sel.doc.active_frame().layers.len(), 1);
        assert!(sel.shape_draft().is_some());
    }

    #[test]
    fn a_draft_opened_from_a_gradient_layer_edits_it_in_place() {
        let mut s = gradient_drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let depth = s.doc.history.undo.len();
        // Reopened upside down, with another kind: the preview is the layer drawn from the Draft.
        s.run_script("SetGradientType(Radial); ShapeSet(15,0,0,0); LiveEdit()").unwrap();
        let preview = s.live_edit_preview_frame().expect("an in-place edit is open");
        assert_eq!(render::composite_frame(&preview, s.doc.canvas_rect()).get(15, 0), RED);
        assert_eq!(shown(&s, 0, 0), RED, "the document waits for the commit");
        s.run_script("ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2, "no new layer, nothing painted");
        assert!(spec(&s, 1).unwrap().starts_with("gradient,Radial,15,0,0,0,"));
        assert_eq!((shown(&s, 15, 0), shown(&s, 0, 0)), (RED, BLUE));
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        // Keep live on the layer under edit is the same edit, and the same settings record nothing.
        s.run_script("ShapeSet(15,0,0,0); LiveEdit(); ShapeKeepLive()").unwrap();
        assert_eq!((s.doc.active_frame().layers.len(), s.doc.history.undo.len()), (2, depth + 1));
        // A figure tool does not edit a Gradient layer: its Draft is something new.
        s.run_script("SelectTool(Rectangle); ShapeSet(1,1,2,2); LiveEdit(); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        assert!(spec(&s, 1).unwrap().starts_with("gradient,Radial,"));
    }

    #[test]
    fn a_gradient_drawn_fresh_over_a_live_layer_goes_on_a_new_layer() {
        // ADR 0074 amends 0073: the plain commit is no longer refused there.
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let shape = spec(&s, 1).unwrap();
        s.run_script("SelectTool(Gradient); SetGradientStops([#00ff00@0,#00ff00@1]); ShapeSet(0,0,15,0)").unwrap();
        let (seq0, _) = s.refusal_state();
        s.run_script("ShapeCommit()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (3, 2));
        assert!(f.layers[2].live.is_none(), "Commit makes pixels");
        assert_eq!(spec(&s, 1).unwrap(), shape);
        assert_eq!(shown(&s, 3, 3), Rgba8::rgb(0, 255, 0));
        assert_eq!(s.refusal_state().0, seq0, "not refused");
        assert!(s.shape_draft().is_none());
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2);
        // Keep live there makes a Gradient layer above, as over any layer.
        s.run_script("ShapeSet(0,0,15,0); ShapeKeepLive()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        assert!(spec(&s, 2).unwrap().starts_with("gradient,Linear,"));
        // Painting on a Gradient layer is refused, naming its kind.
        s.run_script("SelectTool(Pencil); Tap(8,8)").unwrap();
        assert_eq!(s.refusal_state().1, Some("this is a gradient layer, rasterize it to paint on it"));
    }

    #[test]
    fn a_gradient_layer_moves_turns_and_resizes_by_its_endpoints() {
        let mut s = gradient_drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        // Move shifts the endpoints; the canvas stays covered.
        s.run_script("NudgeLayers(4,0)").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("gradient,Linear,4,0,19,0,"));
        assert_eq!((shown(&s, 0, 0), shown(&s, 4, 9)), (RED, RED));
        assert_ne!(shown(&s, 15, 0), BLUE, "the far end is past the edge now");
        s.run_script("Undo()").unwrap();
        // A quarter turn stands it up, about the middle of its endpoints.
        s.run_script("RotateLayer(1)").unwrap();
        let live = s.doc.active_frame().layers[1].live.clone().unwrap();
        let (a, b) = live.ends().unwrap();
        assert_eq!((a.x, (b.y - a.y).abs()), (b.x, 15));
        assert_eq!(shown(&s, 0, 5), shown(&s, 15, 5), "one color along a row");
        assert_ne!(shown(&s, 0, 0), shown(&s, 0, 7), "and it runs down the canvas");
        s.run_script("Undo()").unwrap();
        // Resize moves the endpoints apart; the draft previews it and the commit keeps it live.
        s.run_script("ScaleDraftBegin(); ScaleDraftSet(2000,1000)").unwrap();
        assert!(s.scale_draft_preview_frame().is_some());
        s.run_script("ScaleDraftCommit()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("gradient,Linear,-7,0,23,0,"));
        // A Transform effect goes into the endpoints too, and Rasterize spends it.
        s.run_script("Undo(); AddEffect(1,transform,16,16,0,0,1000,1000,0,0,0,h,plain,1000)").unwrap();
        assert_eq!((shown(&s, 0, 0), shown(&s, 15, 0)), (BLUE, RED), "flipped left to right");
        assert!(spec(&s, 1).unwrap().starts_with("gradient,Linear,0,0,15,0,"), "the settings are the artist's own");
        let look = frame_hash(&s);
        s.run_script("RasterizeLayer(1)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert!(l.live.is_none() && l.effects.is_empty());
        assert_eq!(frame_hash(&s), look);
    }

    #[test]
    fn a_draft_opened_from_a_shape_layer_edits_it_in_place() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let depth = s.doc.history.undo.len();
        // The Draft previews as the layer itself: the old figure is not shown beside the new.
        s.run_script("SetPrimaryColor(#00ff00); ShapeSet(8,8,11,11); LiveEdit()").unwrap();
        let preview = s.live_edit_preview_frame().expect("an in-place edit is open");
        let flat = render::composite_frame(&preview, s.doc.canvas_rect());
        assert_eq!(flat.get(9, 9), Rgba8::rgb(0, 255, 0));
        assert_eq!(flat.get(3, 3), Rgba8::TRANSPARENT, "the layer is drawn from the Draft alone");
        assert_eq!(shown(&s, 3, 3), RED, "the document is untouched until the commit");
        s.run_script("ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2, "no new layer, nothing stamped");
        assert_eq!(spec(&s, 1).unwrap(), "shape,Rectangle,8,8,11,11,0,0,#00FF00FF,fill,1,crisp,off,c,c,off");
        assert_eq!(shown(&s, 9, 9), Rgba8::rgb(0, 255, 0));
        assert_eq!(shown(&s, 3, 3), Rgba8::TRANSPARENT);
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        // Keep live over the layer under edit is the same edit, not a third layer; the figure
        // may change kind.
        s.run_script("SelectTool(Ellipse); ShapeSet(1,1,6,6); LiveEdit(); ShapeKeepLive()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2);
        assert!(spec(&s, 1).unwrap().starts_with("shape,Ellipse,1,1,6,6,"));
        // Committing the very same settings records nothing.
        let depth = s.doc.history.undo.len();
        s.run_script("ShapeSet(1,1,6,6); LiveEdit(); ShapeCommit()").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        s.run_script("Undo()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,8,8,11,11,"));
    }

    #[test]
    fn a_figure_drawn_fresh_over_a_live_layer_goes_on_a_new_layer() {
        // ADR 0073. Commit: a Pixel layer above, active. The Shape layer below is untouched.
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let shape = spec(&s, 1).unwrap();
        let depth = s.doc.history.undo.len();
        s.run_script("SelectTool(Line); SetPrimaryColor(#00ff00); ShapeSet(8,8,11,8)").unwrap();
        assert!(s.live_edit_preview_frame().is_none(), "a fresh Draft is not an edit");
        assert_eq!(shown(&s, 3, 3), RED);
        s.run_script("ShapeCommit()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (3, 2));
        assert!(f.layers[2].live.is_none(), "Commit makes pixels");
        assert_eq!(f.layers[2].name, "Layer 3");
        assert_eq!(spec(&s, 1).unwrap(), shape);
        assert_eq!(shown(&s, 9, 8), Rgba8::rgb(0, 255, 0));
        assert_eq!(shown(&s, 3, 3), RED);
        assert!(s.shape_draft().is_none());
        assert_eq!(s.doc.history.undo.len(), depth + 1, "one undo step");
        assert!(s.can_repeat());
        // The next figure is ordinary drawing on that Pixel layer.
        s.run_script("ShapeSet(8,10,11,10); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        s.run_script("Undo(); Undo()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (2, 1));
        // Keep live: a Live layer above, active; the same tool, same kind, no edit open.
        s.run_script("SelectTool(Rectangle); ShapeSet(8,8,11,11); ShapeKeepLive()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (3, 2));
        assert_eq!(spec(&s, 1).unwrap(), shape);
        assert!(spec(&s, 2).unwrap().starts_with("shape,Rectangle,8,8,11,11,"));
        // An edit that was canceled leaves nothing behind: the next Draft is fresh.
        s.run_script("ShapeSet(1,1,2,2); LiveEdit(); ShapeCancel(); ShapeSet(12,12,13,13); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 4);
        assert!(spec(&s, 2).unwrap().starts_with("shape,Rectangle,8,8,11,11,"));
        // The edit belongs to one layer: with another active, the Draft is fresh again.
        s.run_script("SetActiveLayer(2); ShapeSet(1,1,2,2); LiveEdit(); SetActiveLayer(1); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 5);
        assert_eq!(spec(&s, 1).unwrap(), shape);
    }

    #[test]
    fn a_lock_does_not_stop_the_new_layer_and_a_hidden_layer_does() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetLayerLocked(1,true); ShapeSet(8,8,11,11); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3, "the lock protects the layer below only");
        s.run_script("SetActiveLayer(1); SetLayerLocked(1,false); SetLayerVisible(1,false); ShapeSet(8,8,11,11); ShapeCommit()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        assert_eq!(s.refusal_state().1, Some("the layer is hidden, show it to change it"));
        assert!(s.shape_draft().is_some(), "the Draft is kept");
    }

    #[test]
    fn words_and_emoji_committed_over_a_live_layer_go_on_a_new_layer() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        s.run_script(&format!("SetPrimaryColor(#00ff00); MaskStamp(8,8,{})", MASK)).unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (3, 2));
        assert!(f.layers[2].live.is_none());
        assert_eq!(shown(&s, 8, 8), Rgba8::rgb(0, 255, 0));
        assert!(s.can_repeat());
        s.run_script(&format!("SetActiveLayer(1); SpriteStamp(1,10,1,{})", SPRITE)).unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (4, 2));
        assert_eq!(shown(&s, 1, 10), RED);
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
    }

    #[test]
    fn painting_on_a_live_layer_is_refused_with_its_kind() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetActiveLayer(1)").unwrap();
        let before = s.doc.content_hash();
        let (seq0, _) = s.refusal_state();
        let attempts = [
            "SelectTool(Pencil); Tap(8,8)",
            "SelectTool(Brush); PointerDown(1,1); PointerMove(9,9); PointerUp()",
            "SelectTool(Bucket); Tap(12,12)",
            "SelectTool(Eraser); PointerDown(3,3); PointerMove(4,4); PointerUp()",
            "Invert()",
            "Outline(#000000,outside,round,1)",
            "SelectAll(); ClearSelection(); SelectNone()",
        ];
        for (i, a) in attempts.iter().enumerate() {
            s.run_script(a).unwrap();
            assert_eq!(s.doc.content_hash(), before, "{} changed nothing", a);
            let (seq, why) = s.refusal_state();
            assert!(seq > seq0 + i as u64, "{} was refused", a);
            assert_eq!(why, Some("this is a shape layer, rasterize it to paint on it"), "{}", a);
        }
    }

    /// A 32×32 drawing with a hollow 1-pixel triangle kept live on layer 1, which is active.
    fn triangle() -> Session {
        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(Triangle); SetShapeFill(false); SetLineWidth(1); SetPrimaryColor(#ff0000)").unwrap();
        s.run_script("ShapeSet(6,6,21,17); ShapeKeepLive(); SetActiveLayer(1)").unwrap();
        s
    }

    fn figure(s: &Session, li: usize) -> crate::live::ShapeSpec {
        match &s.doc.active_frame().layers[li].live {
            Some(crate::live::Live::Shape(f)) => f.clone(),
            _ => panic!("layer {} is not a Shape layer", li),
        }
    }

    fn frame_hash(s: &Session) -> crate::util::Hash {
        render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash()
    }

    #[test]
    fn a_transform_on_a_shape_layer_redraws_the_figure() {
        let mut s = triangle();
        let base = figure(&s, 1);
        let (storage, canvas) = (s.doc.storage(), s.doc.canvas_rect());
        // A turn of 30 degrees about the figure's center: what shows is the figure DRAWN at that
        // angle, not its pixels resampled.
        s.run_script("AddEffect(1,transform,28,24,0,0,1000,1000,524,0,0,none,plain,1000)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        let drawn = base.turned(524, crate::geom::Point::new(0, 0)).render(storage, canvas);
        assert_eq!(l.shown().content_hash(), drawn.content_hash());
        assert_ne!(l.shown().content_hash(), crate::fx::apply(&l.pixels, &l.effects).content_hash(), "not the resampled pixels");
        assert_eq!(figure(&s, 1), base, "the settings are the artist's own: the Effect can be removed");
        // Another Effect is laid on the figure as drawn, in its place in the list.
        s.run_script("AddEffect(1,outline,#0000FF,outside,round,1)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        let outlined = crate::fx::apply(&drawn, &l.effects[1..]);
        assert_eq!(l.shown().content_hash(), outlined.content_hash());
        // Switched off, the figure is back as made.
        s.run_script("RemoveEffect(1,1); SetEffectOn(1,0,false)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert_eq!(l.shown().content_hash(), base.render(storage, canvas).content_hash());
        // A preview is drawn the same way.
        s.run_script("SetEffectOn(1,0,true); PreviewEffect(1,0,transform,28,24,0,0,1000,1000,785,0,0,none,plain,1000)").unwrap();
        let p = s.effect_preview_frame().expect("a preview is pending");
        assert_eq!(p.layers[1].shown().content_hash(), base.turned(785, crate::geom::Point::new(0, 0)).render(storage, canvas).content_hash());
        // A skew is not a figure's to take: resampled, as on any layer.
        s.run_script("SetEffect(1,0,transform,28,24,0,0,1000,1000,0,500,0,none,plain,1000)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert_eq!(l.shown().content_hash(), crate::fx::apply(&l.pixels, &l.effects).content_hash());
    }

    #[test]
    fn rasterize_spends_a_transform_that_went_into_the_figure() {
        let mut s = triangle();
        s.run_script("AddEffect(1,transform,28,24,2,1,1000,1000,524,0,0,none,plain,1000); AddEffect(1,outline,#0000FF,outside,round,1)").unwrap();
        let look = frame_hash(&s);
        s.run_script("RasterizeLayer(1)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert!(l.live.is_none());
        assert_eq!(l.effects.len(), 1, "the Transform is in the pixels now; the Outline stays");
        assert_eq!(frame_hash(&s), look, "and the frame looks the same");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().layers[1].effects.len(), 2);
        assert_eq!(frame_hash(&s), look);
        // Apply effects and a merge show the same thing too.
        s.run_script("ApplyEffects(1)").unwrap();
        assert_eq!(frame_hash(&s), look);
        s.run_script("Undo(); MergeDown(1)").unwrap();
        assert_eq!(frame_hash(&s), look);
    }

    #[test]
    fn the_rotate_tool_turns_a_shape_layer_by_its_angle() {
        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(Triangle); SetShapeFill(false); SetPrimaryColor(#ff0000)").unwrap();
        s.run_script("ShapeSet(6,6,21,17); SetShapeRotation(349); ShapeKeepLive(); SetActiveLayer(1)").unwrap();
        let base = figure(&s, 1);
        assert_eq!(base.rot_mrad, 349);
        let (seq0, _) = s.refusal_state();
        let depth = s.doc.history.undo.len();
        // The Draft opens on the angle the figure already has, about the figure's center.
        s.run_script("RotateDraftBegin()").unwrap();
        assert_eq!(s.refusal_state().0, seq0, "not refused");
        assert_eq!(s.rotate_draft_angle_mrad(), Some(349));
        let (c2x, c2y) = base.center2();
        assert_eq!(s.rotate_draft_pivot2(), Some((c2x, c2y)));
        // Setting the angle previews the figure drawn at it; the document waits for the commit.
        s.run_script("RotateDraftSetAngle(785)").unwrap();
        let p = s.rotate_draft_preview_frame().expect("the draft is open");
        let want = base.turned(785 - 349, crate::geom::Point::new(0, 0));
        assert_eq!(want.rot_mrad, 785);
        assert_eq!(p.layers[1].pixels.content_hash(), want.render(s.doc.storage(), s.doc.canvas_rect()).content_hash());
        assert_eq!(figure(&s, 1), base);
        s.run_script("RotateDraftMove(2,1); RotateDraftCommit()").unwrap();
        assert_eq!(figure(&s, 1), base.turned(785 - 349, crate::geom::Point::new(2, 1)));
        assert_eq!(figure(&s, 1).rot_mrad, 785);
        assert_eq!(s.doc.history.undo.len(), depth + 1, "one undo step");
        assert!(s.rotate_draft_rect().is_none());
        s.run_script("Undo()").unwrap();
        assert_eq!(figure(&s, 1), base);
        // The quarter-turn buttons add to the angle, Repeat turns again, and Keep live on
        // such a Draft is its commit: the turn lives in the figure, no Effect is added.
        s.run_script("RotateLayer(1)").unwrap();
        assert_eq!(figure(&s, 1).rot_mrad, 349 + 1571);
        s.run_script("Repeat()").unwrap();
        assert_eq!(figure(&s, 1).rot_mrad, 349 + 3142);
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(0); RotateDraftKeepLive()").unwrap();
        assert_eq!(figure(&s, 1).rot_mrad, 0);
        assert!(s.doc.active_frame().layers[1].effects.is_empty());
        // An opened and untouched Draft commits nothing.
        let depth = s.doc.history.undo.len();
        s.run_script("RotateDraftBegin(); RotateDraftCommit()").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        // A selection is pixels, and a lock freezes the figure: both still refused.
        s.run_script("SelectAll(); RotateDraftBegin()").unwrap();
        assert!(s.rotate_draft_rect().is_none());
        assert_eq!(s.refusal_state().1, Some("this is a shape layer, rasterize it to paint on it"));
        s.run_script("SelectNone(); SetLayerLocked(1,true); RotateLayer(1)").unwrap();
        assert_eq!(figure(&s, 1).rot_mrad, 0);
        assert_eq!(s.refusal_state().1, Some("the layer is locked, unlock it to change it"));
    }

    #[test]
    fn the_resize_tool_resizes_a_shape_layer_by_its_corners() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetActiveLayer(1)").unwrap();
        let base = figure(&s, 1);
        let depth = s.doc.history.undo.len();
        s.run_script("ScaleLayer(2000,2000)").unwrap();
        let big = figure(&s, 1);
        assert_eq!((big.a.x, big.a.y, big.b.x, big.b.y), (0, 0, 7, 7), "4×4 doubled about its center");
        assert_eq!(shown(&s, 0, 0), RED);
        assert_eq!(shown(&s, 8, 8), Rgba8::TRANSPARENT);
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        s.run_script("ScaleLayer(500,500)").unwrap();
        assert_eq!(figure(&s, 1), base, "and halved back, pixel for pixel");
        // The Draft: previewed from the settings, moved, committed.
        s.run_script("ScaleDraftBegin(); ScaleDraftSet(2000,1000); ScaleDraftMove(4,0)").unwrap();
        assert_eq!(s.scale_draft_rect(), Some(crate::geom::IRect::new(2, 2, 4, 4)));
        let p = s.scale_draft_preview_frame().expect("the draft is open");
        let want = base.resized(2000, 1000, crate::geom::Point::new(4, 0));
        assert_eq!(p.layers[1].pixels.content_hash(), want.render(s.doc.storage(), s.doc.canvas_rect()).content_hash());
        s.run_script("ScaleDraftCommit()").unwrap();
        assert_eq!(figure(&s, 1), want);
        assert!(s.doc.active_frame().layers[1].live.is_some(), "still a Shape layer");
    }

    #[test]
    fn move_shifts_the_settings_and_redraws() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetActiveLayer(1)").unwrap();
        s.run_script("NudgeLayers(13,0)").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,15,2,18,5,"));
        assert_eq!(shown(&s, 15, 3), RED);
        let o = s.doc.origin();
        assert!(
            s.doc.active_frame().layers[1].pixels.get(o.x + 16, o.y + 3).a == 0,
            "the part past the canvas edge is not parked in the gutter"
        );
        s.run_script("SelectTool(Move); MoveDraftBegin(); MoveDraftMove(-13,0)").unwrap();
        let preview = s.move_draft_preview_frame().expect("a move draft is open");
        assert_eq!(render::composite_frame(&preview, s.doc.canvas_rect()).get(5, 3), RED, "the preview redraws it whole");
        s.run_script("MoveDraftCommit()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,2,2,5,5,"));
        assert_eq!(shown(&s, 5, 3), RED, "moved back, the figure is whole again");
        s.run_script("Undo(); Undo()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,2,2,5,5,"));
        // A selection move is painting: refused.
        s.run_script("SelectAll(); MoveDraftBegin()").unwrap();
        assert!(s.move_draft_rect().is_none());
        assert_eq!(s.refusal_state().1, Some("this is a shape layer, rasterize it to paint on it"));
    }

    #[test]
    fn rasterize_keeps_the_look_and_frees_the_layer() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetActiveLayer(1); AddEffect(1,outline,#0000FF,outside,round,1)").unwrap();
        let look = render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash();
        s.run_script("RasterizeLayer(1)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert!(l.live.is_none());
        assert_eq!(l.effects.len(), 1, "Effects stay: they work on any layer");
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash(), look);
        s.run_script("SelectTool(Pencil); SetPrimaryColor(#ffffff); Tap(12,12)").unwrap();
        assert_eq!(shown(&s, 12, 12), Rgba8::WHITE, "now it can be painted on");
        s.run_script("Undo(); Undo()").unwrap();
        assert!(s.doc.active_frame().layers[1].live.is_some(), "undo brings the settings back");
        // Apply effects on a Live layer rasterizes it too.
        s.run_script("ApplyEffects(1)").unwrap();
        let l = &s.doc.active_frame().layers[1];
        assert!(l.live.is_none() && l.effects.is_empty());
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash(), look);
        // A locked Live layer is frozen; a Pixel layer has nothing to rasterize.
        s.run_script("Undo(); SetLayerLocked(1,true)").unwrap();
        let depth = s.doc.history.undo.len();
        s.run_script("RasterizeLayer(1); RasterizeLayer(0); RasterizeLayer(9)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        assert!(s.doc.active_frame().layers[1].live.is_some());
    }

    #[test]
    fn frame_and_batch_verbs_skip_live_layers_and_say_how_many() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); SetActiveLayer(0)").unwrap();
        // Layer 0 gets pixels of its own, so the frame verbs have something to change.
        s.run_script("SelectTool(Pencil); SetPrimaryColor(#00ff00); Tap(12,12)").unwrap();
        let live_px = s.doc.active_frame().layers[1].pixels.content_hash();
        for verb in ["InvertFrame()", "InvertLayers(0-1)", "FlipLayersV(0-1)", "ClearLayers(0-1)"] {
            let (seq0, _) = s.refusal_state();
            let pixel_before = s.doc.active_frame().layers[0].pixels.content_hash();
            s.run_script(verb).unwrap();
            assert_eq!(s.doc.active_frame().layers[1].pixels.content_hash(), live_px, "{} left the Live layer alone", verb);
            assert_ne!(s.doc.active_frame().layers[0].pixels.content_hash(), pixel_before, "{} changed the Pixel layer", verb);
            let (seq, why) = s.refusal_state();
            assert_eq!(seq, seq0 + 1, "{} says so once", verb);
            assert_eq!(why, Some("1 live layer left unchanged, rasterize to change"), "{}", verb);
            s.run_script("Undo()").unwrap();
            assert_eq!(s.doc.active_frame().layers[0].pixels.content_hash(), pixel_before);
        }
        // A verb that would only have touched Live layers records nothing.
        let depth = s.doc.history.undo.len();
        s.run_script("InvertLayers(1)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        // The frame-scope Eraser erases the Pixel layers and skips the Live one.
        s.run_script("SelectTool(Eraser); SetEraseScope(Frame); SetBrushSize(16); Tap(8,8)").unwrap();
        assert_eq!(s.doc.active_frame().layers[1].pixels.content_hash(), live_px);
        assert!(s.doc.active_frame().layers[0].pixels.opaque_bounds().is_none(), "the Pixel layer is erased");
    }

    #[test]
    fn merges_make_pixels_and_copies_stay_live() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive(); DuplicateLayer(1); DuplicateFrame(0)").unwrap();
        assert!(s.doc.frames[0].layers[2].live.is_some(), "a duplicate is Live too");
        assert!(s.doc.frames[1].layers[1].live.is_some());
        let look = render::composite_frame(&s.doc.frames[0], s.doc.storage_rect()).content_hash();
        s.run_script("SetActiveFrame(0); MergeDown(2)").unwrap();
        assert!(s.doc.frames[0].layers[1].live.is_none(), "merged onto: now pixels");
        s.run_script("FlattenFrames(0)").unwrap();
        assert_eq!(s.doc.frames[0].layers.len(), 1);
        assert!(s.doc.frames[0].layers[0].live.is_none());
        assert_eq!(render::composite_frame(&s.doc.frames[0], s.doc.storage_rect()).content_hash(), look);
    }

    #[test]
    fn resize_and_crop_keep_live_layers_and_canvas_transforms_rasterize_them() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        // Growing the canvas from the center moves the origin: the figure keeps its place in
        // the picture and stays Live.
        s.run_script("ResizeCanvas(20,20,center)").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,4,4,7,7,"));
        assert_eq!(shown(&s, 5, 5), RED);
        s.run_script("CropCanvas(2,2,10,10)").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,2,2,5,5,"));
        assert_eq!(shown(&s, 3, 3), RED);
        s.run_script("Undo(); Undo()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Rectangle,2,2,5,5,"));
        assert_eq!(s.size(), (16, 16));
        // Flipping the whole canvas cannot leave the layer behind: it is rasterized, and said.
        let (seq0, _) = s.refusal_state();
        s.run_script("FlipCanvasH()").unwrap();
        assert!(s.doc.active_frame().layers[1].live.is_none());
        assert_eq!(shown(&s, 12, 3), RED, "flipped with the rest");
        let (seq, why) = s.refusal_state();
        assert_eq!(seq, seq0 + 1);
        assert_eq!(why, Some("1 live layer was rasterized by this change"));
        s.run_script("Undo()").unwrap();
        assert!(s.doc.active_frame().layers[1].live.is_some(), "one undo brings it back Live");
    }

    // A 3×2 mask ("#.#" / ".#.") and a 2×1 sprite (red, blue).
    const MASK: &str = "3,2,15";
    const SPRITE: &str = "2,1,ff0000ff0000ffff";

    #[test]
    fn text_and_emoji_keep_live_make_layers_and_edit_in_place() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("MaskKeepLive(2,3,{},#00ff00,6869)", MASK)).unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (2, 1));
        assert_eq!(f.layers[1].name, "Text");
        assert_eq!(spec(&s, 1).unwrap(), "text,2,3,6869");
        assert_eq!(shown(&s, 2, 3), Rgba8::rgb(0, 255, 0));
        assert_eq!(shown(&s, 3, 3), Rgba8::TRANSPARENT);
        assert_eq!(shown(&s, 3, 4), Rgba8::rgb(0, 255, 0));
        // With the Text layer under edit the same verb replaces what it holds.
        let depth = s.doc.history.undo.len();
        s.run_script(&format!("LiveEdit(); MaskDraft(8,8,{})", MASK)).unwrap();
        let preview = s.held_edit_preview_frame().expect("a Text layer is under edit");
        let flat = render::composite_frame(&preview, s.doc.canvas_rect());
        assert!(flat.get(8, 8).a != 0 && flat.get(2, 3).a == 0, "the layer is drawn from the Draft alone");
        s.run_script(&format!("MaskKeepLive(8,8,{},#ff0000,686f)", MASK)).unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2);
        assert_eq!(spec(&s, 1).unwrap(), "text,8,8,686f");
        assert_eq!(shown(&s, 8, 8), RED);
        assert_eq!(shown(&s, 2, 3), Rgba8::TRANSPARENT);
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        // The same settings with new pixels (a font was redrawn) is still an edit, not a paint.
        s.run_script(&format!("LiveEdit(); MaskKeepLive(8,8,{},#0000ff,686f)", MASK)).unwrap();
        assert_eq!(shown(&s, 8, 8), Rgba8::rgb(0, 0, 255));
        assert_eq!(s.doc.history.undo.len(), depth + 2);
        s.run_script(&format!("LiveEdit(); MaskKeepLive(8,8,{},#0000ff,686f)", MASK)).unwrap();
        assert_eq!(s.doc.history.undo.len(), depth + 2, "identical: no step");
        // The commit ended the edit: the same verb now makes another Text layer (ADR 0073).
        s.run_script(&format!("MaskKeepLive(0,0,{},#0000ff,6869)", MASK)).unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        assert_eq!(spec(&s, 1).unwrap(), "text,8,8,686f");
        s.run_script("Undo()").unwrap();
        // An emoji: a layer above the active Text layer; with it under edit, a second one
        // replaces what it holds.
        s.run_script(&format!("SpriteKeepLive(1,1,2,{},f09f9880)", SPRITE)).unwrap();
        let f = s.doc.active_frame();
        assert_eq!((f.layers.len(), f.active_layer), (3, 2));
        assert_eq!(f.layers[2].name, "Emoji");
        assert_eq!(spec(&s, 2).unwrap(), "emoji,1,1,f09f9880");
        assert_eq!(shown(&s, 2, 2), RED, "scaled twice: the red pixel covers (1..3, 1..3)");
        assert_eq!(shown(&s, 3, 1), Rgba8::rgb(0, 0, 255));
        s.run_script(&format!("LiveEdit(); SpriteKeepLive(5,5,1,{},f09f9880)", SPRITE)).unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        assert_eq!(spec(&s, 2).unwrap(), "emoji,5,5,f09f9880");
        s.run_script("SelectTool(Pencil); Tap(0,0)").unwrap();
        assert_eq!(s.refusal_state().1, Some("this is an emoji layer, rasterize it to paint on it"));
    }

    #[test]
    fn a_text_layer_moves_as_a_pure_shift_and_survives_a_resize() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("MaskKeepLive(14,3,{},#00ff00,6869); SetActiveLayer(1)", MASK)).unwrap();
        // Half off the canvas: the rest is parked in the gutter, and Wrap does not fold it.
        s.run_script("SetWrapMode(both); NudgeLayers(-4,0)").unwrap();
        assert_eq!(spec(&s, 1).unwrap(), "text,10,3,6869");
        assert_eq!(shown(&s, 12, 3), Rgba8::rgb(0, 255, 0), "the third column came back from the gutter");
        s.run_script("NudgeLayers(-12,0)").unwrap();
        assert_eq!(shown(&s, 0, 3), Rgba8::rgb(0, 255, 0));
        assert_eq!(shown(&s, 15, 3), Rgba8::TRANSPARENT, "no wrap-around: a redraw would not make one");
        s.run_script("SetWrapMode(off); ResizeCanvas(20,20,center)").unwrap();
        assert_eq!(spec(&s, 1).unwrap(), "text,0,5,6869");
        assert_eq!(shown(&s, 2, 5), Rgba8::rgb(0, 255, 0));
    }

    #[test]
    fn keep_live_arms_repeat_and_echo() {
        // A Shape layer: Repeat makes another on the frame in view; Echo over a span, one each.
        let mut s = Session::new(16, 16);
        s.run_script("AddFrame(); AddFrame(); SetActiveFrame(0); SelectTool(Rectangle); ShapeSet(2,2,5,5); ShapeKeepLive()").unwrap();
        assert!(s.can_repeat());
        s.run_script("SetActiveFrame(1); Repeat()").unwrap();
        assert_eq!(spec(&s, 1), spec_at(&s, 0, 1));
        assert_eq!(s.doc.frames[1].layers.len(), 2);
        let depth = s.doc.history.undo.len();
        s.run_script("Echo(0,layer,after)").unwrap();
        assert_eq!(s.doc.frames[2].layers.len(), 2, "the frame after got its own");
        assert_eq!(s.doc.history.undo.len(), depth + 1, "one undo step for the span");
        // In Frame scope it is still one layer per frame, not one per layer.
        s.run_script("SetActiveFrame(2); Echo(0,frame,this)").unwrap();
        assert_eq!(s.doc.frames[2].layers.len(), 3);
        // Text and Emoji layers too; an in-place edit arms nothing new.
        s.run_script(&format!("SetActiveFrame(0); SetActiveLayer(0); MaskKeepLive(2,3,{},#00ff00,6869); SetActiveFrame(1); SetActiveLayer(0); Repeat()", MASK)).unwrap();
        assert_eq!(spec_at(&s, 1, 1).unwrap(), "text,2,3,6869");
        assert_eq!(s.doc.frames[1].layers[1].pixels.content_hash(), s.doc.frames[0].layers[1].pixels.content_hash());
        s.run_script(&format!("SpriteKeepLive(1,1,2,{},f09f9880); SetActiveFrame(2); SetActiveLayer(0); Repeat()", SPRITE)).unwrap();
        assert_eq!(spec_at(&s, 2, 1).unwrap(), "emoji,1,1,f09f9880");
        assert!(s.state_json().contains("\"op\":\"live-emoji\""), "the strip names it");
    }

    #[test]
    fn nothing_repaints_a_live_layer_behind_the_guard() {
        // Three paths that record a frame on their own, past `keep_live_pixels` (review 2026-12-05).
        let mut s = Session::new(16, 16);
        s.run_script(&format!("Tap(1,1); MaskKeepLive(2,3,{},#00ff00,6869)", MASK)).unwrap();
        let text = |s: &Session| s.doc.active_frame().layers[1].pixels.content_hash();
        let before = text(&s);
        // A frame rotation, by verb and by Draft, and a frame scale: the Text layer stays.
        s.run_script("RotateFrame(1)").unwrap();
        assert_eq!(text(&s), before);
        assert_eq!(s.refusal_state().1, Some("1 live layer left unchanged, rasterize to change"));
        s.run_script("RotateDraftBeginFrame(); RotateDraftSetAngle(700); RotateDraftCommit()").unwrap();
        s.run_script("ScaleDraftBeginFrame(); ScaleDraftSet(2000,2000); ScaleDraftCommit(); ScaleFrame(500,500)").unwrap();
        assert_eq!(text(&s), before);
        assert_eq!(spec(&s, 1).unwrap(), "text,2,3,6869");
        // The Move tool's pointer drag does not take a Live layer (the Move Draft and the nudge do).
        s.run_script("SetActiveLayer(1); SelectTool(Move); Stroke([(2,2),(7,7)])").unwrap();
        assert_eq!(text(&s), before);
        // A Move Draft that outlives an undo commits against what the layer holds now.
        s.run_script("NudgeLayers(3,1); MoveDraftBegin(); MoveDraftMove(2,0); Undo(); MoveDraftCommit()").unwrap();
        assert_eq!(spec(&s, 1).unwrap(), "text,4,3,6869", "the nudge was undone, the Draft's move applied");
        assert_eq!(shown(&s, 4, 3), Rgba8::rgb(0, 255, 0), "and the pixels sit where the settings say");
        assert_eq!(shown(&s, 2, 3), Rgba8::TRANSPARENT);
        // On a Pixel layer the pointer drag carries the layer's Effects along.
        let mut t = Session::new(16, 16);
        t.run_script("Tap(4,4); AddEffect(0,transform,8,8,0,0,1000,1000,1571,0,0,none,plain,1000); SelectTool(Move); Stroke([(2,2),(5,4)])").unwrap();
        assert_eq!(t.doc.active_frame().layers[0].effects[0].kind.spec(), "transform,14,12,0,0,1000,1000,1571,0,0,none,plain,1000");
    }

    #[test]
    fn redraw_replaces_the_working_copy_only_before_any_history() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("MaskKeepLive(2,3,{},#00ff00,6869)", MASK)).unwrap();
        // With history, a redraw is ignored.
        s.run_script("LiveRedrawMask(0,1,1,1,01,#ff0000)").unwrap();
        assert_eq!(shown(&s, 2, 3), Rgba8::rgb(0, 255, 0));
        // After a load (v11) the history is empty: the shell redraws from its settings.
        let bytes = crate::io::save_to_bytes_as(&s.doc, crate::io::FORMAT_VERSION_LIVE);
        let mut t = Session::new(1, 1);
        t.doc = crate::io::load_from_bytes_tolerant_as(&bytes, crate::document::MEM_HARD_BUDGET, true).unwrap().doc;
        let depth = t.doc.history.undo.len();
        t.run_script("LiveRedrawMask(0,1,1,1,01,#ff0000)").unwrap();
        assert_eq!(shown(&t, 2, 3), RED, "one pixel, where the text sits");
        assert_eq!(shown(&t, 3, 4), Rgba8::TRANSPARENT);
        assert_eq!(t.doc.history.undo.len(), depth, "no undo step");
        // The kind must match; a Pixel layer is never redrawn.
        t.run_script(&format!("LiveRedrawSprite(0,1,1,{}); LiveRedrawMask(0,0,1,1,01,#ff0000)", SPRITE)).unwrap();
        assert_eq!(shown(&t, 2, 3), RED);
        assert!(t.doc.frames[0].layers[0].pixels.is_empty());
    }

    #[test]
    fn a_live_layer_round_trips_in_v11_and_becomes_pixels_in_v10() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let hard = crate::document::MEM_HARD_BUDGET;
        let v11 = crate::io::save_to_bytes_as(&s.doc, crate::io::FORMAT_VERSION_LIVE);
        let back = crate::io::load_from_bytes_tolerant_as(&v11, hard, true).unwrap();
        assert!(back.warnings.is_empty());
        assert_eq!(back.doc.frames[0].layers[1].live, s.doc.frames[0].layers[1].live);
        assert_eq!(crate::io::save_to_bytes_as(&back.doc, crate::io::FORMAT_VERSION_LIVE), v11);
        let v10 = crate::io::save_to_bytes_as(&s.doc, crate::io::FORMAT_VERSION);
        let plain = crate::io::load_from_bytes(&v10).unwrap();
        assert!(plain.frames[0].layers[1].live.is_none());
        assert_eq!(
            render::composite_frame(&plain.frames[0], plain.canvas_rect()).content_hash(),
            render::composite_frame(&s.doc.frames[0], s.doc.canvas_rect()).content_hash(),
            "an older reader gets the layer as drawn"
        );
    }

    /// The four kinds the engine draws, each kept live on a 32x24 canvas and left active.
    const FLIPPABLE: [&str; 5] = [
        "SelectTool(Triangle); SetShapeFill(false); ShapeSet(4,3,17,12); SetTriangleTip(400); SetShapeRotation(349); ShapeKeepLive()",
        "SelectTool(Rectangle); ShapeSet(4,3,17,12); SetShapeRotation(1571); ShapeKeepLive()",
        "SelectTool(Line); SetLineWidth(2); ShapeSet(2,3,20,9); ShapeKeepLive()",
        "SelectTool(Gradient); SetGradientType(Conical); SetGradientStops([#ff0000@0,#0000ff@1]); ShapeSet(5,9,24,17); ShapeKeepLive()",
        "SetLineWidth(3); CurveKeepLive(00,48,320,96,32,352,64,432,288)",
    ];

    #[test]
    fn the_flip_tool_mirrors_a_live_layer_by_its_settings_and_flips_back() {
        for make in FLIPPABLE {
            let mut s = Session::new(32, 24);
            s.run_script(make).unwrap();
            let li = s.doc.active_frame().active_layer;
            let made = spec(&s, li).unwrap();
            let px = s.doc.active_frame().layers[li].pixels.content_hash();
            for verb in ["FlipH()", "FlipV()"] {
                let depth = s.doc.history.undo.len();
                let (seq0, _) = s.refusal_state();
                s.run_script(verb).unwrap();
                assert_eq!(s.refusal_state().0, seq0, "{make}: {verb} is not refused");
                assert_ne!(spec(&s, li).unwrap(), made, "{make}: {verb} changed the settings");
                assert_eq!(s.doc.history.undo.len(), depth + 1, "one undo step");
                assert_eq!(s.repeat_label(), Some("Flip"));
                // The same flip again: the very settings, and so the very pixels.
                s.run_script(verb).unwrap();
                assert_eq!(spec(&s, li).unwrap(), made, "{make}: two of {verb} are no change");
                assert_eq!(s.doc.active_frame().layers[li].pixels.content_hash(), px);
                // Repeat flips it once more; Undo takes that back.
                s.run_script("Repeat()").unwrap();
                assert_ne!(spec(&s, li).unwrap(), made);
                s.run_script("Undo()").unwrap();
                assert_eq!(spec(&s, li).unwrap(), made);
            }
        }
    }

    #[test]
    fn a_flip_about_the_layers_own_center_leaves_it_where_it_is() {
        let mut s = Session::new(32, 24);
        s.run_script("SelectTool(Line); SetPrimaryColor(#ff0000); ShapeSet(2,3,20,9); ShapeKeepLive()").unwrap();
        s.run_script("FlipH()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Line,20,3,2,9,"), "the ends changed sides");
        assert_eq!((shown(&s, 20, 3), shown(&s, 2, 9)), (RED, RED));
        s.run_script("FlipV()").unwrap();
        assert!(spec(&s, 1).unwrap().starts_with("shape,Line,20,9,2,3,"));
        // A triangle flipped top to bottom points down, within the same box.
        let mut s = Session::new(32, 24);
        s.run_script("SelectTool(Triangle); SetShapeFill(true); SetPrimaryColor(#ff0000); ShapeSet(4,3,16,11); ShapeKeepLive()").unwrap();
        assert_eq!((shown(&s, 10, 3), shown(&s, 4, 3)), (RED, Rgba8::TRANSPARENT), "made with its apex up");
        s.run_script("FlipV()").unwrap();
        assert_eq!((shown(&s, 10, 10), shown(&s, 5, 10)), (RED, Rgba8::TRANSPARENT), "the apex is below now");
        assert_eq!(shown(&s, 5, 3), RED, "and the base above");
    }

    #[test]
    fn the_flip_tool_is_refused_where_a_live_layer_has_no_points_or_may_not_change() {
        let mut s = drafted();
        s.run_script("ShapeKeepLive()").unwrap();
        let made = spec(&s, 1).unwrap();
        // Locked, or with a selection (a selection on a Live layer is pixels).
        s.run_script("SetLayerLocked(1,true); FlipH()").unwrap();
        assert_eq!(s.refusal_state().1, Some("the layer is locked, unlock it to change it"));
        s.run_script("SetLayerLocked(1,false); SelectAll(); FlipV()").unwrap();
        assert_eq!(s.refusal_state().1, Some("this is a shape layer, rasterize it to paint on it"));
        assert_eq!(spec(&s, 1).unwrap(), made);
        // Text and Emoji layers hold a bitmap the shell made: refused, as paint is.
        let mut s = Session::new(16, 16);
        s.run_script(&format!("MaskKeepLive(8,8,{},#0000ff,686f)", MASK)).unwrap();
        let before = s.doc.content_hash();
        s.run_script("FlipH()").unwrap();
        assert_eq!(s.refusal_state().1, Some("this is a text layer, rasterize it to paint on it"));
        s.run_script(&format!("SpriteKeepLive(1,1,2,{},f09f9880)", SPRITE)).unwrap();
        let before2 = s.doc.content_hash();
        s.run_script("FlipV()").unwrap();
        assert_eq!(s.refusal_state().1, Some("this is an emoji layer, rasterize it to paint on it"));
        assert_eq!(s.doc.content_hash(), before2);
        assert_ne!(before, before2);
    }

    #[test]
    fn a_frame_flip_takes_live_layers_along_across_the_canvas() {
        // Figures a redraw mirrors exactly: the frame flipped Live shows what it shows flipped
        // as pixels. The second was made with Mirror on an axis off the center, which goes
        // across with it.
        for make in [
            "SelectTool(Line); ShapeSet(2,3,20,9); ShapeKeepLive()",
            "SelectTool(Rectangle); SetShapeFill(false); SetSymmetry(h,20,c); ShapeSet(3,4,7,12); ShapeKeepLive()",
            "CurveKeepLive(00,48,320,96,32,352,64,432,288)",
        ] {
            for verb in ["FlipFrameH()", "FlipFrameV()"] {
                let mut s = Session::new(32, 24);
                s.run_script("SetPrimaryColor(#00ff00); SelectTool(Pencil); Tap(1,1); SetPrimaryColor(#ff0000)").unwrap();
                s.run_script(make).unwrap();
                let made = spec(&s, 1).unwrap();
                let mut p = Session::new(32, 24);
                p.run_script("SetPrimaryColor(#00ff00); SelectTool(Pencil); Tap(1,1); SetPrimaryColor(#ff0000)").unwrap();
                p.run_script(make).unwrap();
                p.run_script(&format!("RasterizeLayer(1); {verb}")).unwrap();
                let (seq0, _) = s.refusal_state();
                s.run_script(verb).unwrap();
                assert_eq!(s.refusal_state().0, seq0, "nothing was skipped");
                assert!(s.doc.active_frame().layers[1].live.is_some(), "{make}: still Live after {verb}");
                assert_eq!(frame_hash(&s), frame_hash(&p), "{make}: {verb} shows the mirror image");
                s.run_script(verb).unwrap();
                assert_eq!(spec(&s, 1).unwrap(), made, "{make}: two of {verb} are no change");
                s.run_script("Undo(); Undo()").unwrap();
                assert_eq!(spec(&s, 1).unwrap(), made);
            }
        }
        // A Text layer has no points: it stays, and that is said.
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Pencil); Tap(1,1)").unwrap();
        s.run_script(&format!("MaskKeepLive(8,8,{},#0000ff,686f)", MASK)).unwrap();
        let text_px = s.doc.active_frame().layers[1].pixels.content_hash();
        s.run_script("FlipFrameH()").unwrap();
        assert_eq!(s.doc.active_frame().layers[1].pixels.content_hash(), text_px);
        assert_eq!(s.refusal_state().1, Some("1 live layer left unchanged, rasterize to change"));
        assert_ne!(shown(&s, 14, 1), Rgba8::TRANSPARENT, "the Pixel layer flipped");
    }
}
