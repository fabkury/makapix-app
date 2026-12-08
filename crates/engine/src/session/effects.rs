//! The Effect verbs (ADR 0064): a layer's list of Effects, edited one undo step at a time.
//!
//! Every verb names a layer of the ACTIVE frame by index (0-based, bottom first, like every
//! layer verb) and, where it applies, an Effect by its index in that layer's list. All of them
//! go through `edit_frame`, so each is one frame-content record and obeys the memory budget.
//!
//! Rules (user decisions, ADR 0064):
//!
//! * **A lock freezes the look.** No Effect verb changes a locked layer; it is refused with a
//!   message. A hidden layer may be edited: its Effects are settings, not paint.
//! * **Sixteen per layer** ([`MAX_EFFECTS`]); the seventeenth is refused.
//! * **A no-op records nothing**: setting an Effect to what it already is, moving it onto
//!   itself, switching it to the state it has.
//!
//! **Copy and paste** (`CopyEffects` / `PasteEffects` / `ClearEffects`) are how a look is
//! reused, since a layer belongs to one frame: copy one layer's list, then paste it onto any
//! set of layers of whichever frame is active. A paste REPLACES each member's list (pasting
//! twice changes nothing more). The two set verbs follow the layer-set rules (ADR 0033): one
//! undo step, all-or-nothing, a locked member refuses the whole set. The copied list lives on
//! the session, not in the document; it dies with the document like the Repeat record and
//! rides replay checkpoints, so a journaled paste replays as it happened.
//!
//! **Keep live on a Draft** (`RotateDraftKeepLive`, `ScaleDraftKeepLive`, `HsvKeepLive`,
//! `BcKeepLive`, `LevelsKeepLive`, `GradientKeepLive`): the Commit pill's third choice on a
//! Draft that would change the active layer's pixels turns the Draft into an Effect on that
//! layer instead, so it can be tuned or removed later. An Effect covers the whole layer, so
//! these do nothing while a selection exists or the Draft is in Frame scope (the shell shows
//! no third choice then). A layer has ONE Transform: a second rotate or scale Draft adds its
//! angle, factors, and offset to the one already there.
//!
//! **The preview** (`PreviewEffect` / `CancelEffectPreview`) is display-only, like every draft:
//! it lives on the session, never in the document, so a save, an undo, or an export during a
//! slider drag sees the committed list. It shows through `display_bytes` alone and dies when any
//! other verb runs. `SetEffect` / `AddEffect` then commit ONE undo step from the true "before".

use super::{LayerSet, Session};
use crate::document::Frame;
use crate::fx::{Effect, EffectKind, Transform, MAX_EFFECTS};
use crate::tool::ToolKind;

/// A pending, uncommitted change to one Effect of one layer (see the module doc). `index` equal
/// to the list's length previews an Effect about to be added.
#[derive(Clone, Debug)]
pub(crate) struct EffectPreview {
    fid: u32,
    lid: u32,
    index: usize,
    kind: EffectKind,
}

/// What a rotate or scale Draft did, for [`Session::fold_draft`]: its pivot (canvas half
/// pixels), the change, and the whole-pixel move made after it.
struct DraftMap {
    pivot2: (i32, i32),
    change: DraftChange,
    off: crate::geom::Point,
    clean: bool,
    clean_width: i32,
}

enum DraftChange {
    /// Milliradians, clockwise.
    Rotate(i32),
    /// Thousandths, per axis.
    Scale(i32, i32),
}

impl Session {
    /// Validate the target of an Effect verb. `None` (after registering a refusal where one is
    /// due) when the verb must do nothing: a layer index out of range is silently ignored, like
    /// every single-layer verb; a locked layer is refused.
    fn effect_target(&mut self, layer: usize) -> Option<usize> {
        let layers = &self.doc.active_frame().layers;
        if layer >= layers.len() {
            return None;
        }
        if layers[layer].locked {
            self.refuse("effects: the layer is locked, unlock it first");
            return None;
        }
        Some(layer)
    }

    /// `AddEffect(layer, spec…)`: append an Effect, switched on.
    pub fn add_effect(&mut self, layer: usize, kind: EffectKind) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        if self.doc.active_frame().layers[li].effects.len() >= MAX_EFFECTS {
            self.refuse(&format!("effects: this layer already has {} effects", MAX_EFFECTS));
            return;
        }
        // One Transform per layer (ADR 0064): two would resample the content twice.
        if matches!(kind, EffectKind::Transform(_)) && self.transform_index(li).is_some() {
            self.refuse("effects: this layer already has a transform");
            return;
        }
        let kind = self.settled(kind);
        self.edit_frame(|s| s.doc.active_frame_mut().layers[li].effects.push(Effect::new(kind)));
    }

    /// An Effect as the session holds it: every value inside its range (so the file format
    /// writes and reads it back unchanged), and a Palettize bound to its palette's uid with
    /// that palette's colors, so no later undo can restore a copy that names the palette only
    /// by an index that has since moved.
    fn settled(&self, kind: EffectKind) -> EffectKind {
        match kind.canonical() {
            EffectKind::Palettize { palette, dither, colors, link: 0 } if palette >= 0 => {
                match self.doc.palettes.get(palette as usize) {
                    Some(p) => EffectKind::Palettize { palette, dither, colors: p.colors.clone().into(), link: p.uid },
                    None => EffectKind::Palettize { palette: -1, dither, colors, link: 0 },
                }
            }
            k => k,
        }
    }

    /// Give the active layer `kind`: what Repeat and Echo do with a Draft that was kept live as
    /// an Effect (ADR 0066). A Transform replaces the one the layer already has.
    pub(super) fn give_effect(&mut self, kind: EffectKind) {
        let li = self.doc.active_frame().active_layer;
        match (matches!(kind, EffectKind::Transform(_)), self.transform_index(li)) {
            (true, Some(i)) => self.set_effect(li, i, kind),
            _ => self.add_effect(li, kind),
        }
    }

    /// Arm Repeat with the Effect a Keep live just left at `index` of layer `li`.
    fn arm_effect(&mut self, li: usize, index: usize) {
        if let Some(e) = self.doc.active_frame().layers.get(li).and_then(|l| l.effects.get(index)) {
            self.arm_repeat(super::RepeatOp::Effect(e.kind.clone()));
        }
    }

    /// Where the Transform sits in a layer's list, if it has one.
    fn transform_index(&self, layer: usize) -> Option<usize> {
        self.doc.active_frame().layers[layer].effects.iter().position(|e| matches!(e.kind, EffectKind::Transform(_)))
    }

    /// Whether a selection exists (an Effect cannot be limited to one).
    pub(super) fn has_selection(&self) -> bool {
        self.doc.selection.as_ref().and_then(|s| s.bounds()).is_some()
    }

    /// Turn a rotate or scale Draft on layer `li` into its Transform, adding one when it has
    /// none. The Draft showed its change made to the pixels, with the layer's Transform (if
    /// any) applied after: so the kept Transform is the old one AFTER the Draft's map, as one
    /// matrix about the old pivot. One undo step; nothing when the result is what is there.
    ///
    /// The settings stay the artist's own numbers wherever the product has that shape: a scale
    /// multiplies the scales; a rotation adds to (under one flip, subtracts from) the angle of
    /// a Transform with no skew and even scale. Otherwise they are worked out again from the
    /// matrix (`Transform::set_matrix`). The offset is whole pixels, so after a Transform that
    /// is itself between pixels the result can sit up to half a pixel from what the Draft showed.
    fn fold_draft(&mut self, li: usize, d: DraftMap) -> bool {
        if self.effect_target(li).is_none() {
            return false;
        }
        let at = self.transform_index(li);
        let t1 = match at {
            Some(i) => match &self.doc.active_frame().layers[li].effects[i].kind {
                EffectKind::Transform(t) => *t,
                _ => unreachable!("transform_index names a Transform"),
            },
            None => Transform::identity(d.pivot2),
        };
        let wrap = |v: i64| v.rem_euclid(6283) as i32;
        // One turn is every angle; and the sine routine wants a UI-scale angle.
        let d = DraftMap { change: match d.change { DraftChange::Rotate(r) => DraftChange::Rotate(wrap(r as i64)), c => c }, ..d };
        let m1 = t1.matrix();
        let m2 = match d.change {
            DraftChange::Rotate(mrad) => Transform { rot: mrad, ..Transform::identity((0, 0)) }.matrix(),
            DraftChange::Scale(sx, sy) => [sx as f64 / 1000.0, 0.0, 0.0, sy as f64 / 1000.0],
        };
        let m = [
            m1[0] * m2[0] + m1[1] * m2[2],
            m1[0] * m2[1] + m1[1] * m2[3],
            m1[2] * m2[0] + m1[3] * m2[2],
            m1[2] * m2[1] + m1[3] * m2[3],
        ];
        let mut t = t1;
        match d.change {
            DraftChange::Scale(sx, sy) => {
                let mul = |a: i32, b: i32| (a as i64 * b as i64 / 1000).clamp(0, i32::MAX as i64) as i32;
                t.scale = (mul(t.scale.0, sx), mul(t.scale.1, sy));
            }
            DraftChange::Rotate(mrad) if t.skew == (0, 0) && t.scale.0 == t.scale.1 => {
                let r = if t.flip_h == t.flip_v { mrad as i64 } else { -(mrad as i64) };
                t.rot = wrap(t.rot as i64 + r);
            }
            DraftChange::Rotate(_) => {
                if !t.set_matrix(m) {
                    self.refuse("effects: this layer already has a transform");
                    return false;
                }
            }
        }
        // offset' = o1 + M1·o2 + (M − M1)·(p1 − p2), with the pivots in pixels.
        let (o2x, o2y) = (d.off.x as f64, d.off.y as f64);
        let (px, py) = ((t1.pivot2.0 - d.pivot2.0) as f64 / 2.0, (t1.pivot2.1 - d.pivot2.1) as f64 / 2.0);
        let ox = t1.offset.0 as f64 + m1[0] * o2x + m1[1] * o2y + (m[0] - m1[0]) * px + (m[1] - m1[1]) * py;
        let oy = t1.offset.1 as f64 + m1[2] * o2x + m1[3] * o2y + (m[2] - m1[2]) * px + (m[3] - m1[3]) * py;
        t.offset = (ox.round() as i32, oy.round() as i32); // a float-to-int cast saturates
        t.clean = d.clean;
        t.clean_width = d.clean_width;
        let t = t.clamped();
        match at {
            Some(i) => {
                self.set_effect(li, i, EffectKind::Transform(t));
                self.arm_effect(li, i);
                true
            }
            None if t.is_identity() => true, // a Draft that changed nothing leaves no Effect
            None => {
                let n = self.doc.active_frame().layers[li].effects.len();
                self.add_effect(li, EffectKind::Transform(t));
                let added = self.doc.active_frame().layers[li].effects.len() > n;
                if added {
                    self.arm_effect(li, n);
                }
                added
            }
        }
    }

    /// The layer a whole-layer transform Draft of frame `fid` lifted, as an index into the
    /// active frame: `None` unless that frame is the active one and the layer is still there.
    fn draft_layer(&self, fid: u32, lid: u32) -> Option<usize> {
        let f = self.doc.active_frame();
        (f.id == fid).then(|| f.layer_index_by_id(lid)).flatten()
    }

    /// A Draft's pivot (storage coordinates, continuous) as canvas half-pixels.
    fn pivot2_of(&self, pivot: crate::geom::PointF) -> (i32, i32) {
        let o = self.doc.origin();
        (((pivot.x - o.x as f32) * 2.0).round() as i32, ((pivot.y - o.y as f32) * 2.0).round() as i32)
    }

    /// `RotateDraftKeepLive()`: the open rotate Draft becomes (or adds to) the layer's
    /// Transform, and the Draft closes. Nothing for a selection or Frame-scope Draft.
    pub fn rotate_draft_keep_live(&mut self) {
        let Some(d) = self.rotate_draft.as_ref() else { return };
        if d.live.is_some() {
            return self.rotate_draft_commit(); // a Shape layer keeps the turn in its own settings (ADR 0072)
        }
        if d.is_selection || d.frame_scope || d.layers.len() != 1 {
            return;
        }
        let Some(li) = self.draft_layer(d.fid, d.layers[0].lid) else { return };
        let (pivot2, mrad, off) = (self.pivot2_of(d.pivot), (d.angle * 1000.0).round() as i32, d.off);
        let (clean, width) = (d.clean_edge, (d.clean_edge_width * 1000.0).round() as i32);
        self.rotate_draft = None; // the Draft never touched the document: closing it is enough
        self.fold_draft(li, DraftMap { pivot2, change: DraftChange::Rotate(mrad), off, clean, clean_width: width });
    }

    /// `ScaleDraftKeepLive()`: likewise for the scale Draft (the Resize tool).
    pub fn scale_draft_keep_live(&mut self) {
        let Some(d) = self.scale_draft.as_ref() else { return };
        if d.live.is_some() {
            return self.scale_draft_commit(); // as the rotate Draft
        }
        if d.is_selection || d.frame_scope || d.layers.len() != 1 {
            return;
        }
        let Some(li) = self.draft_layer(d.fid, d.layers[0].lid) else { return };
        let (pivot2, off) = (self.pivot2_of(d.pivot), d.off);
        let (sx, sy) = ((d.scale_x * 1000.0).round() as i32, (d.scale_y * 1000.0).round() as i32);
        let (clean, width) = (d.clean_edge, (d.clean_edge_width * 1000.0).round() as i32);
        self.scale_draft = None;
        self.fold_draft(li, DraftMap { pivot2, change: DraftChange::Scale(sx, sy), off, clean, clean_width: width });
    }

    /// Add `kind` to the active layer for an adjustment Draft's Keep live. Returns whether it
    /// was added (the caller then drops the pending adjustment, as Apply does).
    fn keep_adjustment(&mut self, frame_scope: bool, kind: EffectKind) -> bool {
        if frame_scope || self.has_selection() {
            return false;
        }
        let f = self.doc.active_frame();
        let (li, n) = (f.active_layer, f.active_layer().effects.len());
        self.add_effect(li, kind);
        let added = self.doc.active_frame().layers[li].effects.len() > n;
        if added {
            self.arm_effect(li, n);
        }
        added
    }

    /// `HsvKeepLive()`: the pending HSV adjustment becomes an HSV Effect on the active layer and
    /// is consumed (so the display never shows it twice). Nothing for an identity adjustment.
    pub fn hsv_keep_live(&mut self) {
        let (dh, ds, dv) = self.settings.hsv;
        if dh == 0.0 && ds == 0.0 && dv == 0.0 {
            return;
        }
        // The hue is an angle: a shift of 200° is one of -160°, the Effect's own range.
        let h = ((dh * 10.0).round() as i64 + 1800).rem_euclid(3600) as i32 - 1800;
        let kind = EffectKind::Hsv { h, s: (ds * 1000.0).round() as i32, v: (dv * 1000.0).round() as i32 };
        if self.keep_adjustment(self.settings.hsv_frame, kind) {
            self.settings.hsv = (0.0, 0.0, 0.0);
        }
    }

    /// `BcKeepLive()`: likewise for Brightness/Contrast.
    pub fn bc_keep_live(&mut self) {
        let (db, cf) = self.settings.bc;
        if db == 0 && cf == 1.0 {
            return;
        }
        let kind = EffectKind::BrightnessContrast { brightness: db.clamp(-255, 255), contrast: ((cf * 1000.0).round() as i32).clamp(0, 4000) };
        if self.keep_adjustment(self.settings.bc_frame, kind) {
            self.settings.bc = (0, 1.0);
        }
    }

    /// `LevelsKeepLive()`: likewise for Levels.
    pub fn levels_keep_live(&mut self) {
        let (lo, g, hi) = self.settings.levels;
        if lo == 0 && g == 1000 && hi == 255 {
            return;
        }
        let lo = lo.min(254);
        let kind = EffectKind::Levels { lo, gamma: g.clamp(100, 10_000), hi: hi.max(lo + 1) };
        if self.keep_adjustment(self.settings.levels_frame, kind) {
            self.settings.levels = (0, 1000, 255);
        }
    }

    /// `GradientKeepLive()`: the open gradient Draft becomes a Gradient overlay on the active
    /// layer (full opacity, Normal), with the Gradient tool's current settings and the Draft's
    /// endpoints. The Draft closes when the Effect was added.
    ///
    /// The shell no longer sends this: since ADR 0074 Keep live on a gradient Draft is
    /// `ShapeKeepLive()`, which makes a Gradient layer. The verb stays, with this meaning, for
    /// the journals that hold it.
    pub fn gradient_keep_live(&mut self) {
        let Some((a, b)) = self.shape_draft else { return };
        if self.tool != ToolKind::Gradient || self.has_selection() {
            return;
        }
        let (o, g) = (self.doc.origin(), &self.settings.gradient);
        let lim = crate::fx::MAX_GRADIENT_COORD;
        let pt = |p: crate::geom::Point| ((p.x - o.x).clamp(-lim, lim), (p.y - o.y).clamp(-lim, lim));
        let kind = EffectKind::GradientOverlay {
            kind: g.kind,
            p0: pt(a),
            p1: pt(b),
            opacity: 255,
            blend: crate::document::BlendMode::Normal,
            smooth: g.smoothstep,
            dither: g.dither,
            stops: g.stops.iter().take(crate::fx::MAX_GRADIENT_STOPS).map(|s| (s.color, (s.t * 1000.0).round() as u16)).collect(),
        };
        let f = self.doc.active_frame();
        let (li, n) = (f.active_layer, f.active_layer().effects.len());
        self.add_effect(li, kind);
        if self.doc.active_frame().layers[li].effects.len() > n {
            self.shape_draft = None;
            self.arm_effect(li, n);
        }
    }

    // ---- a Gradient overlay edited through a gradient Draft (ADR 0075) ----

    /// The active layer's index and the place of the Gradient overlay under edit: the Gradient
    /// tool is in hand and `EffectEdit` named this layer and an overlay that is still there.
    pub(super) fn fx_edit_target(&self) -> Option<(usize, usize)> {
        let index = self.fx_edit?;
        if self.tool != ToolKind::Gradient || !self.live_edit_here() {
            return None;
        }
        let f = self.doc.active_frame();
        matches!(f.active_layer().effects.get(index).map(|e| &e.kind), Some(EffectKind::GradientOverlay { .. }))
            .then_some((f.active_layer, index))
    }

    /// The overlay the open Draft would make of the one under edit: the Draft's endpoints and
    /// the Gradient tool's settings, with the opacity and blend mode the overlay already has
    /// (those belong to the Effects sheet). `None` without a Draft, or with fewer than two stops.
    fn fx_edit_kind(&self) -> Option<(usize, usize, EffectKind)> {
        let (li, index) = self.fx_edit_target()?;
        let (a, b) = self.shape_draft?;
        let g = &self.settings.gradient;
        if g.stops.len() < 2 {
            return None;
        }
        let EffectKind::GradientOverlay { opacity, blend, .. } = self.doc.active_frame().layers[li].effects[index].kind else {
            return None;
        };
        let o = self.doc.origin();
        let lim = crate::fx::MAX_GRADIENT_COORD;
        let pt = |p: crate::geom::Point| ((p.x - o.x).clamp(-lim, lim), (p.y - o.y).clamp(-lim, lim));
        let kind = EffectKind::GradientOverlay {
            kind: g.kind,
            p0: pt(a),
            p1: pt(b),
            opacity,
            blend,
            smooth: g.smoothstep,
            dither: g.dither,
            stops: g.stops.iter().take(crate::fx::MAX_GRADIENT_STOPS).map(|s| (s.color, (s.t * 1000.0).round() as u16)).collect(),
        };
        Some((li, index, kind.canonical()))
    }

    /// The active frame with the Gradient overlay under edit drawn from the open Draft, for
    /// the display. `None` when no such edit is under way.
    pub(super) fn fx_edit_preview_frame(&self) -> Option<Frame> {
        let (li, index, kind) = self.fx_edit_kind()?;
        let mut frame = self.doc.active_frame().clone(); // copy-on-write: no pixel is copied
        frame.layers[li].effects[index].kind = kind;
        Some(frame)
    }

    /// Write the open gradient Draft back to the Gradient overlay under edit: one undo step,
    /// nothing when the overlay already is exactly that. Returns false when no overlay is under
    /// edit, so the caller goes on to its own work. A lock freezes a layer's Effects: refused,
    /// the Draft kept.
    pub(super) fn fx_commit_in_place(&mut self) -> bool {
        if self.fx_edit_target().is_none() {
            return false;
        }
        if let Some((li, index, kind)) = self.fx_edit_kind() {
            if self.doc.active_frame().layers[li].locked {
                self.refuse("effects: the layer is locked, unlock it first");
                return true;
            }
            self.set_effect(li, index, kind);
        }
        self.shape_draft = None;
        self.live_edit = None;
        self.fx_edit = None;
        true
    }

    /// `SetEffect(layer, index, spec…)`: replace an Effect's settings (its switch is kept).
    pub fn set_effect(&mut self, layer: usize, index: usize, kind: EffectKind) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        let kind = self.settled(kind);
        match self.doc.active_frame().layers[li].effects.get(index) {
            Some(e) if e.kind != kind => {}
            _ => return, // out of range, or already so
        }
        // One Transform per layer, by this door too.
        if matches!(kind, EffectKind::Transform(_)) && self.transform_index(li).is_some_and(|i| i != index) {
            self.refuse("effects: this layer already has a transform");
            return;
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[li].effects[index].kind = kind);
    }

    /// `RemoveEffect(layer, index)`.
    pub fn remove_effect(&mut self, layer: usize, index: usize) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        if index >= self.doc.active_frame().layers[li].effects.len() {
            return;
        }
        self.edit_frame(|s| {
            s.doc.active_frame_mut().layers[li].effects.remove(index);
        });
    }

    /// `MoveEffect(layer, from, to)`: reorder; `to` is the index the Effect ends up at.
    pub fn move_effect(&mut self, layer: usize, from: usize, to: usize) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        let n = self.doc.active_frame().layers[li].effects.len();
        if from >= n || to >= n || from == to {
            return;
        }
        self.edit_frame(|s| {
            let list = &mut s.doc.active_frame_mut().layers[li].effects;
            let e = list.remove(from);
            list.insert(to, e);
        });
    }

    /// `SetEffectOn(layer, index, bool)`: switch an Effect without removing it.
    pub fn set_effect_on(&mut self, layer: usize, index: usize, on: bool) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        match self.doc.active_frame().layers[li].effects.get(index) {
            Some(e) if e.on != on => {}
            _ => return,
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[li].effects[index].on = on);
    }

    /// `ApplyEffects(layer)`: paint the layer's look into its pixels and empty its list. The
    /// frame looks the same before and after. A list with nothing switched on is simply
    /// emptied. No list, no step.
    pub fn apply_effects(&mut self, layer: usize) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        if self.doc.active_frame().layers[li].effects.is_empty() {
            return;
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[li].bake_effects());
    }

    /// `CopyEffects(layer)`: remember a layer's Effect list (switches included) for
    /// `PasteEffects`. Reading is not changing: a locked layer can be copied from. A layer
    /// without Effects copies an empty list, which pastes as "no Effects".
    pub fn copy_effects(&mut self, layer: usize) {
        if let Some(l) = self.doc.active_frame().layers.get(layer) {
            self.effects_clipboard = Some(l.effects.clone());
        }
    }

    /// Whether `PasteEffects` has anything to paste.
    pub fn can_paste_effects(&self) -> bool {
        self.effects_clipboard.is_some()
    }

    /// `PasteEffects(set)`: give every member the copied list, replacing its own. Nothing
    /// copied, or every member already has exactly that list: nothing happens.
    pub fn paste_effects(&mut self, set: &LayerSet) {
        self.effect_preview = None;
        let Some(list) = self.effects_clipboard.clone() else { return };
        self.replace_effects("PasteEffects", set, list);
    }

    /// `ClearEffects(set)`: remove every Effect from every member.
    pub fn clear_effects(&mut self, set: &LayerSet) {
        self.effect_preview = None;
        self.replace_effects("ClearEffects", set, Vec::new());
    }

    fn replace_effects(&mut self, verb: &str, set: &LayerSet, list: Vec<Effect>) {
        if !self.layer_set_ok(verb, set) || !self.no_locked_members(verb, set) {
            return;
        }
        let layers = &self.doc.active_frame().layers;
        if set.indices().iter().all(|&i| layers[i].effects == list) {
            return;
        }
        self.edit_frame(|s| {
            let f = s.doc.active_frame_mut();
            for &i in set.indices() {
                f.layers[i].effects = list.clone();
            }
        });
    }

    /// Make every Palettize effect name the palette it follows by its current index and hold
    /// its current colors (user decision, ADR 0064: editing a palette color recolors the layers
    /// that follow it). Runs after every verb and after a load.
    ///
    /// An effect follows a palette by uid (`Palette::uid`), not by index: palettes are outside
    /// undo, so an Effect an undo restores may carry an index from before a palette was moved
    /// or deleted, and only the uid still says which palette it meant. An effect whose palette
    /// is gone keeps its colors and follows nothing. An effect not yet bound (fresh from a
    /// file) is bound by its index here.
    pub(super) fn sync_palettize(&mut self) {
        let palettes = &self.doc.palettes;
        for l in self.doc.frames.iter_mut().flat_map(|fr| fr.layers.iter_mut()) {
            for e in l.effects.iter_mut() {
                let EffectKind::Palettize { palette, colors, link, .. } = &mut e.kind else { continue };
                if *link == 0 {
                    if *palette < 0 {
                        continue;
                    }
                    match palettes.get(*palette as usize) {
                        Some(p) => *link = p.uid,
                        None => {
                            *palette = -1;
                            continue;
                        }
                    }
                }
                match palettes.iter().position(|p| p.uid == *link) {
                    Some(i) => {
                        *palette = i as i32;
                        if palettes[i].colors[..] != colors[..] {
                            *colors = palettes[i].colors.clone().into();
                        }
                    }
                    None => {
                        *palette = -1;
                        *link = 0;
                    }
                }
            }
        }
    }

    /// `PreviewEffect(layer, index, spec…)`: show an Effect's settings without committing them.
    /// Never recorded, never journaled. A locked layer or a bad index previews nothing (and is
    /// not refused: a preview is not an edit).
    pub fn preview_effect(&mut self, layer: usize, index: usize, kind: EffectKind) {
        let f = self.doc.active_frame();
        self.effect_preview = match f.layers.get(layer) {
            Some(l) if !l.locked && index <= l.effects.len() && index < MAX_EFFECTS => {
                Some(EffectPreview { fid: f.id, lid: l.id, index, kind })
            }
            _ => None,
        };
    }

    /// `CancelEffectPreview()`.
    pub fn cancel_effect_preview(&mut self) {
        self.effect_preview = None;
    }

    /// The active frame with the pending Effect preview applied, for the display. `None` when
    /// there is none, or its layer is gone or no longer in the active frame.
    pub(super) fn effect_preview_frame(&self) -> Option<Frame> {
        let p = self.effect_preview.as_ref()?;
        let f = self.doc.active_frame();
        if f.id != p.fid {
            return None;
        }
        let li = f.layer_index_by_id(p.lid)?;
        let mut frame = f.clone(); // copy-on-write: no pixel is copied
        let list = &mut frame.layers[li].effects;
        if p.index < list.len() {
            list[p.index].kind = p.kind.clone();
        } else if p.index == list.len() {
            list.push(Effect::new(p.kind.clone()));
        } else {
            return None;
        }
        Some(frame)
    }
}

#[cfg(test)]
mod tests {
    use crate::color::Rgba8;
    use crate::fx::MAX_EFFECTS;
    use crate::render;
    use crate::session::Session;

    const OUTLINE: &str = "outline,#FF0000,outside,round,1";

    /// An 16×16 drawing with one white pixel at (8, 8) on the only layer.
    fn dot() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Pencil); SetPrimaryColor(#ffffff); Tap(8,8)").unwrap();
        s
    }

    fn shown(s: &Session, x: i32, y: i32) -> Rgba8 {
        render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect()).get(x, y)
    }

    fn effects(s: &Session) -> Vec<String> {
        s.doc.active_frame().layers[0].effects.iter().map(|e| format!("{}:{}", e.on, e.kind.spec())).collect()
    }

    #[test]
    fn add_effect_shows_in_the_composite_and_leaves_the_pixels_alone() {
        let mut s = dot();
        let before = s.doc.active_frame().layers[0].pixels.content_hash();
        s.run_script(&format!("AddEffect(0,{})", OUTLINE)).unwrap();
        assert_eq!(shown(&s, 7, 8), Rgba8::rgb(255, 0, 0), "the ring shows");
        assert_eq!(shown(&s, 8, 8), Rgba8::WHITE);
        assert_eq!(s.doc.active_frame().layers[0].pixels.content_hash(), before, "non-destructive");
        assert!(s.doc.active_frame().layers[0].look.is_some(), "the look is cached after the verb");
        s.run_script("Undo()").unwrap();
        assert_eq!(shown(&s, 7, 8), Rgba8::TRANSPARENT);
        assert!(effects(&s).is_empty());
        s.run_script("Redo()").unwrap();
        assert_eq!(shown(&s, 7, 8), Rgba8::rgb(255, 0, 0));
    }

    #[test]
    fn the_look_follows_later_painting_and_undo() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{})", OUTLINE)).unwrap();
        s.run_script("Tap(2,2)").unwrap();
        assert_eq!(shown(&s, 1, 2), Rgba8::rgb(255, 0, 0), "a new pixel gets its ring");
        s.run_script("Undo()").unwrap();
        assert_eq!(shown(&s, 1, 2), Rgba8::TRANSPARENT, "and loses it with the pixel");
        assert_eq!(shown(&s, 7, 8), Rgba8::rgb(255, 0, 0));
    }

    #[test]
    fn set_switch_move_remove_are_each_one_step_and_no_ops_record_nothing() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{}); AddEffect(0,shadow,#000000,2,0)", OUTLINE)).unwrap();
        let depth = s.doc.history.undo.len();
        // No-ops.
        s.run_script(&format!("SetEffect(0,0,{}); SetEffectOn(0,0,true); MoveEffect(0,1,1); RemoveEffect(0,9)", OUTLINE))
            .unwrap();
        s.run_script("SetEffect(0,9,shadow,#000,1,1); MoveEffect(0,0,5); SetEffectOn(0,7,false)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        s.run_script("SetEffect(0,0,outline,#00FF00,outside,square,2)").unwrap();
        assert_eq!(effects(&s)[0], "true:outline,#00FF00FF,outside,square,2");
        s.run_script("SetEffectOn(0,0,false)").unwrap();
        assert_eq!(shown(&s, 7, 8), Rgba8::TRANSPARENT, "switched off draws nothing");
        assert_eq!(effects(&s)[0], "false:outline,#00FF00FF,outside,square,2", "but stays in the list");
        s.run_script("MoveEffect(0,0,1)").unwrap();
        assert!(effects(&s)[0].starts_with("true:shadow"));
        s.run_script("RemoveEffect(0,0)").unwrap();
        assert_eq!(effects(&s).len(), 1);
        assert_eq!(s.doc.history.undo.len(), depth + 4);
        s.run_script("UndoSteps(4)").unwrap();
        assert_eq!(effects(&s), vec![format!("true:{}", "outline,#FF0000FF,outside,round,1"), "true:shadow,#000000FF,2,0".to_string()]);
    }

    #[test]
    fn apply_effects_keeps_the_look_and_empties_the_list() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{}); AddEffect(0,shadow,#0000FF,3,3)", OUTLINE)).unwrap();
        let look = render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash();
        s.run_script("ApplyEffects(0)").unwrap();
        assert!(effects(&s).is_empty());
        assert!(s.doc.active_frame().layers[0].look.is_none());
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash(), look);
        let o = s.doc.origin();
        assert_eq!(s.doc.active_frame().layers[0].pixels.get(o.x + 7, o.y + 8), Rgba8::rgb(255, 0, 0), "now pixels");
        s.run_script("Undo()").unwrap();
        assert_eq!(effects(&s).len(), 2);
        assert_eq!(s.doc.active_frame().layers[0].pixels.get(o.x + 7, o.y + 8), Rgba8::TRANSPARENT);
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash(), look);
        // Nothing to apply: no step.
        let mut plain = dot();
        let depth = plain.doc.history.undo.len();
        plain.run_script("ApplyEffects(0)").unwrap();
        assert_eq!(plain.doc.history.undo.len(), depth);
    }

    #[test]
    fn a_locked_layer_refuses_every_effect_verb() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{}); SetLayerLocked(0,true)", OUTLINE)).unwrap();
        let (seq0, _) = s.refusal_state();
        let depth = s.doc.history.undo.len();
        for (i, verb) in [
            "AddEffect(0,shadow,#000,1,1)",
            "SetEffect(0,0,shadow,#000,1,1)",
            "RemoveEffect(0,0)",
            "SetEffectOn(0,0,false)",
            "ApplyEffects(0)",
        ]
        .iter()
        .enumerate()
        {
            s.run_script(verb).unwrap();
            let (seq, why) = s.refusal_state();
            assert_eq!(seq, seq0 + 1 + i as u64, "{} is refused", verb);
            assert_eq!(why, Some("effects: the layer is locked, unlock it first"));
        }
        assert_eq!(s.doc.history.undo.len(), depth);
        assert_eq!(effects(&s).len(), 1);
        // A preview on a locked layer shows nothing and refuses nothing.
        s.run_script("PreviewEffect(0,0,outline,#00FF00,outside,round,3)").unwrap();
        assert!(s.effect_preview_frame().is_none());
        assert_eq!(s.refusal_state().0, seq0 + 5);
    }

    #[test]
    fn the_seventeenth_effect_is_refused() {
        let mut s = dot();
        for _ in 0..MAX_EFFECTS {
            s.run_script("AddEffect(0,shadow,#000000,1,0)").unwrap();
        }
        assert_eq!(effects(&s).len(), MAX_EFFECTS);
        let (seq0, _) = s.refusal_state();
        s.run_script("AddEffect(0,shadow,#000000,1,0)").unwrap();
        assert_eq!(effects(&s).len(), MAX_EFFECTS);
        let (seq, why) = s.refusal_state();
        assert_eq!(seq, seq0 + 1);
        assert_eq!(why, Some("effects: this layer already has 16 effects"));
    }

    #[test]
    fn preview_is_display_only_and_dies_with_the_next_verb() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{})", OUTLINE)).unwrap();
        let depth = s.doc.history.undo.len();
        let doc_hash = s.doc.content_hash();
        let committed = s.display_bytes(false, false, false);
        s.run_script("PreviewEffect(0,0,outline,#00FF00,outside,round,1)").unwrap();
        let previewed = s.display_bytes(false, false, false);
        assert_ne!(previewed, committed, "the display shows the preview");
        assert_eq!(s.doc.content_hash(), doc_hash, "the document does not");
        assert_eq!(s.composite_frame_bytes(0), {
            let mut plain = dot();
            plain.run_script(&format!("AddEffect(0,{})", OUTLINE)).unwrap();
            plain.composite_frame_bytes(0)
        });
        assert_eq!(s.doc.history.undo.len(), depth);
        // A preview of an Effect about to be added (index == length).
        s.run_script("PreviewEffect(0,1,shadow,#0000FF,2,2)").unwrap();
        assert_eq!(s.effect_preview_frame().unwrap().layers[0].effects.len(), 2);
        // Any other verb drops it.
        s.run_script("SetPrimaryColor(#123456)").unwrap();
        assert!(s.effect_preview_frame().is_none());
        assert_eq!(s.display_bytes(false, false, false), committed);
        // The commit is one step from the true before.
        s.run_script("PreviewEffect(0,0,outline,#00FF00,outside,round,1)").unwrap();
        s.run_script("SetEffect(0,0,outline,#00FF00,outside,round,1)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        assert_eq!(s.display_bytes(false, false, false), previewed);
        s.run_script("Undo()").unwrap();
        assert_eq!(s.display_bytes(false, false, false), committed, "undo is not a no-op");
    }

    #[test]
    fn a_live_stroke_previews_with_its_effects() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("AddEffect(0,{}); SelectTool(Brush); SetBrushSize(1); SetPrimaryColor(#ffffff)", OUTLINE))
            .unwrap();
        s.run_script("PointerDown(4,4); PointerMove(9,4)").unwrap();
        let mid = s.composite_frame_bytes(0);
        s.run_script("PointerUp()").unwrap();
        assert_eq!(s.composite_frame_bytes(0), mid, "preview equals commit, effects included");
        assert_eq!(shown(&s, 6, 3), Rgba8::rgb(255, 0, 0), "the ring follows the stroke");
    }

    #[test]
    fn copy_then_paste_replaces_the_lists_of_a_set_in_one_step() {
        let mut s = dot();
        s.run_script("AddLayer(); AddLayer()").unwrap();
        s.run_script(&format!("AddEffect(0,{}); AddEffect(0,shadow,#000000,1,1); SetEffectOn(0,1,false)", OUTLINE))
            .unwrap();
        s.run_script("AddEffect(2,shadow,#FF00FF,4,4)").unwrap();
        let depth = s.doc.history.undo.len();
        // Nothing copied yet: a paste does nothing.
        s.run_script("PasteEffects(1-2)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        s.run_script("CopyEffects(0); PasteEffects(1-2)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth + 1, "copy records nothing, the paste one step");
        let f = s.doc.active_frame();
        assert_eq!(f.layers[1].effects, f.layers[0].effects);
        assert_eq!(f.layers[2].effects, f.layers[0].effects, "replaced, not appended");
        assert!(!f.layers[2].effects[1].on, "switches travel with the list");
        // Pasting again changes nothing and records nothing.
        s.run_script("PasteEffects(1-2)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        s.run_script("Undo()").unwrap();
        assert!(s.doc.active_frame().layers[1].effects.is_empty());
        assert_eq!(s.doc.active_frame().layers[2].effects.len(), 1);
        // The copy crosses frames (a layer belongs to one frame; this is how a look is reused).
        s.run_script("AddFrame(); SetActiveFrame(1); PasteEffects(0)").unwrap();
        assert_eq!(s.doc.frames[1].layers[0].effects, s.doc.frames[0].layers[0].effects);
    }

    #[test]
    fn clear_effects_and_the_locked_member_rule() {
        let mut s = dot();
        s.run_script("AddLayer()").unwrap();
        s.run_script(&format!("AddEffect(0,{}); AddEffect(1,{}); CopyEffects(0)", OUTLINE, OUTLINE)).unwrap();
        s.run_script("SetLayerLocked(1,true)").unwrap();
        let (seq0, _) = s.refusal_state();
        s.run_script("ClearEffects(0-1)").unwrap();
        let (seq, why) = s.refusal_state();
        assert_eq!(seq, seq0 + 1);
        assert_eq!(why, Some("ClearEffects: 1 selected layer is locked — unlock it first"));
        assert_eq!(s.doc.active_frame().layers[0].effects.len(), 1, "all or nothing");
        s.run_script("PasteEffects(0-1)").unwrap();
        assert_eq!(s.refusal_state().0, seq0 + 2);
        s.run_script("ClearEffects(0-5)").unwrap();
        assert_eq!(s.refusal_state().0, seq0 + 3, "a set past the stack is refused");
        s.run_script("SetLayerLocked(1,false); ClearEffects(0-1)").unwrap();
        assert!(s.doc.active_frame().layers.iter().all(|l| l.effects.is_empty() && l.look.is_none()));
        let depth = s.doc.history.undo.len();
        s.run_script("ClearEffects(0-1)").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth, "nothing to clear, no step");
    }

    #[test]
    fn the_copied_list_dies_with_the_document_and_rides_checkpoints() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{}); CopyEffects(0)", OUTLINE)).unwrap();
        assert!(s.can_paste_effects());
        let id = s.take_checkpoint().expect("quiescent");
        s.run_script("AddEffect(0,shadow,#000000,2,2); CopyEffects(0)").unwrap();
        assert!(s.restore_checkpoint(id));
        s.run_script("AddLayer(); PasteEffects(1)").unwrap();
        assert_eq!(s.doc.active_frame().layers[1].effects.len(), 1, "the list as it was at the checkpoint");
        let bytes = s.save_bytes();
        s.load_bytes(&bytes).unwrap();
        assert!(!s.can_paste_effects());
    }

    #[test]
    fn palettize_follows_its_palette_through_edits_moves_and_deletion() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Pencil); SetPrimaryColor(#808080); Tap(8,8)").unwrap();
        // Palette 1 = black and white; the effect is added by index alone and picks its colors up.
        s.run_script("NewPalette(BW); ClearPalette(); AddPaletteColor(#000000); AddPaletteColor(#ffffff)").unwrap();
        s.run_script("AddEffect(0,palettize,1,plain)").unwrap();
        let spec = |s: &Session| s.doc.active_frame().layers[0].effects[0].kind.spec();
        assert_eq!(spec(&s), "palettize,1,plain,#000000FF,#FFFFFFFF");
        let first = shown(&s, 8, 8);
        assert!(first == Rgba8::BLACK || first == Rgba8::WHITE);
        // Editing a palette color recolors the layer at once.
        let slot = if first == Rgba8::BLACK { 0 } else { 1 };
        s.run_script(&format!("EditPaletteColor({},#ff0000)", slot)).unwrap();
        assert_eq!(shown(&s, 8, 8), Rgba8::rgb(255, 0, 0));
        // The effect follows the palette object when the list is reordered...
        s.run_script("MovePalette(1,0)").unwrap();
        assert!(spec(&s).starts_with("palettize,0,"));
        s.run_script("DuplicatePalette(0); MovePalette(0,1)").unwrap();
        assert!(spec(&s).starts_with("palettize,1,"));
        // ...and keeps its colors, following nothing, once the palette is deleted.
        let colors_before = spec(&s);
        s.run_script("DeletePalette(1)").unwrap();
        assert_eq!(spec(&s), colors_before.replacen("palettize,1,", "palettize,-1,", 1));
        assert_eq!(shown(&s, 8, 8), Rgba8::rgb(255, 0, 0));
        s.run_script("EditPaletteColor(0,#00ff00)").unwrap();
        assert_eq!(shown(&s, 8, 8), Rgba8::rgb(255, 0, 0), "detached: later palette edits do not reach it");
    }

    #[test]
    fn a_gradient_draft_opened_from_an_overlay_edits_it_in_place() {
        // ADR 0075. A white block with a red-to-blue overlay across it, half opacity, Multiply.
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(2,2,9,9); ShapeCommit()")
            .unwrap();
        s.run_script("AddEffect(0,gradient,Linear,2,2,9,2,128,Multiply,linear,0,#FF0000FF@0,#0000FFFF@1000)").unwrap();
        let pixels = s.doc.active_frame().layers[0].pixels.content_hash();
        let depth = s.doc.history.undo.len();
        // The shell opens the overlay as a Draft of the Gradient tool, here turned upside down
        // and made green to black.
        s.run_script("SelectTool(Gradient); SetGradientStops([#00ff00@0,#000000@1]); ShapeSet(9,2,2,2); EffectEdit(0,0)").unwrap();
        let preview = s.fx_edit_preview_frame().expect("an overlay is under edit");
        assert_eq!(
            preview.layers[0].effects[0].kind.spec(),
            "gradient,Linear,9,2,2,2,128,Multiply,linear,0,#00FF00FF@0,#000000FF@1000",
            "the Draft's ends and the tool's colors, the overlay's own opacity and blend"
        );
        assert!(s.gradient_preview_frame().is_none(), "the Draft is not also painted on the layer");
        assert_eq!(list(&s)[0], "gradient,Linear,2,2,9,2,128,Multiply,linear,0,#FF0000FF@0,#0000FFFF@1000", "the document waits");
        s.run_script("ShapeCommit()").unwrap();
        assert_eq!(list(&s), ["gradient,Linear,9,2,2,2,128,Multiply,linear,0,#00FF00FF@0,#000000FF@1000"]);
        assert_eq!(s.doc.active_frame().layers[0].pixels.content_hash(), pixels, "nothing was painted");
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        assert_eq!(s.doc.history.undo.len(), depth + 1, "one undo step");
        assert!(s.shape_draft().is_none());
        // The edit is over: the next Draft is an ordinary gradient, painted on the layer.
        s.run_script("ShapeSet(0,0,15,0); ShapeCommit()").unwrap();
        assert_ne!(s.doc.active_frame().layers[0].pixels.content_hash(), pixels);
        s.run_script("Undo(); Undo()").unwrap();
        assert_eq!(list(&s)[0], "gradient,Linear,2,2,9,2,128,Multiply,linear,0,#FF0000FF@0,#0000FFFF@1000");
        // The same settings record nothing; a cancel leaves the overlay; so does a Draft drawn
        // fresh afterwards, which is not an edit.
        let depth = s.doc.history.undo.len();
        s.run_script("SetGradientStops([#ff0000@0,#0000ff@1]); ShapeSet(2,2,9,2); EffectEdit(0,0); ShapeCommit()").unwrap();
        assert_eq!(s.doc.history.undo.len(), depth);
        s.run_script("ShapeSet(0,0,5,5); EffectEdit(0,0); ShapeCancel(); ShapeSet(0,0,5,5)").unwrap();
        assert!(s.fx_edit_preview_frame().is_none());
        s.run_script("ShapeCancel()").unwrap();
        // Only a Gradient overlay of the active layer can be under edit, and a lock keeps it.
        s.run_script("ShapeSet(0,0,5,5); EffectEdit(0,3)").unwrap();
        assert!(s.fx_edit_preview_frame().is_none());
        s.run_script("ShapeCancel(); ShapeSet(0,0,5,5); EffectEdit(0,0); SetLayerLocked(0,true); ShapeCommit()").unwrap();
        assert_eq!(list(&s)[0], "gradient,Linear,2,2,9,2,128,Multiply,linear,0,#FF0000FF@0,#0000FFFF@1000");
        assert!(s.shape_draft().is_some(), "refused, the Draft is kept");
        // On a Gradient layer the overlay is edited, not the layer.
        let mut g = Session::new(16, 16);
        g.run_script("SelectTool(Gradient); SetGradientStops([#ffffff@0,#ffffff@1]); ShapeSet(0,0,15,0); ShapeKeepLive()").unwrap();
        g.run_script("AddEffect(1,gradient,Linear,0,0,15,0,255,Normal,linear,0,#FF0000FF@0,#0000FFFF@1000)").unwrap();
        let layer = g.doc.active_frame().layers[1].live.clone();
        g.run_script("ShapeSet(0,0,0,15); EffectEdit(1,0); ShapeCommit()").unwrap();
        assert_eq!(g.doc.active_frame().layers[1].live, layer);
        assert!(list(&g)[0].starts_with("gradient,Linear,0,0,0,15,255,Normal,"));
        assert_eq!(g.doc.active_frame().layers.len(), 2);
    }

    #[test]
    fn a_layer_move_carries_its_gradient_overlay() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(2,2,5,5); ShapeCommit()")
            .unwrap();
        s.run_script("AddEffect(0,gradient,Linear,2,2,5,2,255,Normal,linear,0,#FF0000FF@0,#0000FFFF@1000)").unwrap();
        assert_eq!(shown(&s, 2, 3), Rgba8::rgb(255, 0, 0));
        assert_eq!(shown(&s, 5, 3), Rgba8::rgb(0, 0, 255));
        s.run_script("NudgeLayers(6,4)").unwrap();
        assert_eq!(shown(&s, 8, 7), Rgba8::rgb(255, 0, 0), "the overlay moved with the pixels");
        assert_eq!(shown(&s, 11, 7), Rgba8::rgb(0, 0, 255));
        s.run_script("Undo()").unwrap();
        assert_eq!(shown(&s, 2, 3), Rgba8::rgb(255, 0, 0));
        // The Move tool's draft: the preview and the commit agree.
        s.run_script("SelectTool(Move); MoveDraftBegin(); MoveDraftMove(3,0)").unwrap();
        let preview = s.move_draft_preview_frame().expect("a draft is open");
        let preview = render::composite_frame(&preview, s.doc.canvas_rect()).content_hash();
        s.run_script("MoveDraftCommit()").unwrap();
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect()).content_hash(), preview);
        assert_eq!(shown(&s, 5, 3), Rgba8::rgb(255, 0, 0));
    }

    /// The canvas pixels the display washes over `preview` (the draft's preview frame), after
    /// checking that they are exactly the ones layer 0 of that frame shows.
    fn washed(s: &Session, preview: &crate::document::Frame) -> Vec<(i32, i32)> {
        let (cr, o) = (s.doc.canvas_rect(), s.doc.origin());
        let display = s.display_bytes(false, false, false);
        let plain = render::render_display(preview, s.doc.storage_rect(), &render::Overlays::default()).to_rgba_bytes_rect(cr);
        let look = preview.layers[0].shown();
        let mut out = Vec::new();
        for y in 0..cr.h as i32 {
            for x in 0..cr.w as i32 {
                let i = (y * cr.w as i32 + x) as usize * 4;
                let tinted = display[i..i + 4] != plain[i..i + 4];
                assert_eq!(tinted, look.get(o.x + x, o.y + y).a != 0, "wash and look disagree at ({x},{y})");
                if tinted {
                    out.push((x, y));
                }
            }
        }
        out
    }

    #[test]
    fn a_draft_washes_what_the_layer_shows() {
        // A bar under a Transform (an eighth of a turn) and an Outline: the look is neither
        // where nor as large as the stored pixels.
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(4,7,11,8); ShapeCommit()")
            .unwrap();
        s.run_script("AddEffect(0,transform,8,8,0,0,1000,1000,785,0,0,none,plain,1000); AddEffect(0,outline,#FF0000,outside,round,1)")
            .unwrap();
        let stored = 16;
        s.run_script("SelectTool(Move); MoveDraftBegin(); MoveDraftMove(1,2)").unwrap();
        let n = washed(&s, &s.move_draft_preview_frame().unwrap()).len();
        assert!(n > stored, "the outline is washed too ({n})");
        s.run_script("MoveDraftCancel(); RotateDraftBegin(); RotateDraftSetAngle(400)").unwrap();
        assert!(washed(&s, &s.rotate_draft_preview_frame().unwrap()).len() > stored);
        s.run_script("RotateDraftCancel(); ScaleDraftBegin(); ScaleDraftSet(1500,1000)").unwrap();
        assert!(washed(&s, &s.scale_draft_preview_frame().unwrap()).len() > stored);
        s.run_script("ScaleDraftCancel()").unwrap();
        // A selection move washes the lifted piece as the Effects show it, and nothing else.
        let mut s = dot();
        s.run_script(&format!("Tap(2,2); AddEffect(0,{OUTLINE}); SelectTool(SelectRect); Stroke([(7,7),(9,9)]); SelectTool(Move); MoveDraftBegin(); MoveDraftMove(3,0)"))
            .unwrap();
        let cr = s.doc.canvas_rect();
        let display = s.display_bytes(false, false, false);
        let preview = s.move_draft_preview_frame().unwrap();
        let plain = render::render_display(&preview, s.doc.storage_rect(), &render::Overlays::default()).to_rgba_bytes_rect(cr);
        let tinted = |x: usize, y: usize| {
            let i = (y * cr.w as usize + x) * 4;
            display[i..i + 4] != plain[i..i + 4]
        };
        assert!(tinted(11, 8) && tinted(12, 8) && tinted(11, 7), "the piece and its outline");
        assert!(!tinted(8, 8) && !tinted(2, 2) && !tinted(3, 2), "not where it was, nor what stayed");
    }

    fn list(s: &Session) -> Vec<String> {
        s.doc.active_frame().active_layer().effects.iter().map(|e| e.kind.spec()).collect()
    }

    #[test]
    fn painting_on_a_layer_shown_through_a_transform_is_refused() {
        const WHY: &str = "this layer has a transform, apply effects to paint on it";
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ff0000); Stroke([(4,6),(11,9)])").unwrap();
        // A quarter turn about the canvas center.
        s.run_script("AddEffect(0,transform,8,8,0,0,1000,1000,1571,0,0,none,plain,1000)").unwrap();
        let before = s.doc.content_hash();
        let (seq0, _) = s.refusal_state();
        let attempts = [
            "SelectTool(Eraser); PointerDown(8,3); PointerMove(8,12); PointerUp()",
            "SelectTool(Pencil); Tap(8,8)",
            "SelectTool(Bucket); Tap(8,8)",
            "SelectTool(Blur); BlurLayer()",
        ];
        for (i, a) in attempts.iter().enumerate() {
            s.run_script(a).unwrap();
            assert_eq!(s.doc.content_hash(), before, "{} changed nothing", a);
            let (seq, why) = s.refusal_state();
            assert!(seq > seq0 + i as u64, "{} was refused", a);
            assert_eq!(why, Some(WHY), "{}", a);
        }
        // Switched off, the Transform shows the pixels where they are: painting is back.
        s.run_script("SetEffectOn(0,0,false); SelectTool(Pencil); Tap(0,0)").unwrap();
        assert_ne!(s.doc.content_hash(), before);
        s.run_script("Undo(); SetEffectOn(0,0,true)").unwrap();
        // Applied, the layer is plain pixels again.
        s.run_script("ApplyEffects(0)").unwrap();
        assert!(s.doc.active_frame().layers[0].effects.is_empty());
        let (seq1, applied) = (s.refusal_state().0, s.doc.content_hash());
        s.run_script("SelectTool(Pencil); Tap(0,0)").unwrap();
        assert_eq!(s.refusal_state().0, seq1, "not refused");
        assert_ne!(s.doc.content_hash(), applied);
    }

    #[test]
    fn a_frame_scope_erase_skips_a_layer_shown_through_a_transform() {
        let mut s = Session::new(16, 16);
        // Layer 0: a red block, turned a quarter. Layer 1: a plain blue block.
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ff0000); Stroke([(4,6),(11,9)])").unwrap();
        s.run_script("AddEffect(0,transform,8,8,0,0,1000,1000,1571,0,0,none,plain,1000)").unwrap();
        s.run_script("AddLayer(); SetPrimaryColor(#0000ff); Stroke([(0,0),(15,3)])").unwrap();
        let turned = s.doc.active_frame().layers[0].content_hash();
        let plain = s.doc.active_frame().layers[1].content_hash();
        s.run_script("SelectTool(Eraser); SetEraseScope(Frame); PointerDown(8,0); PointerMove(8,15); PointerUp()").unwrap();
        let f = s.doc.active_frame();
        assert_eq!(f.layers[0].content_hash(), turned, "the transformed layer is left alone");
        assert_ne!(f.layers[1].content_hash(), plain, "the plain layer is erased");
        assert_eq!(s.refusal_state().1, Some("1 layer left unchanged, rasterize or apply effects to change"));
        // Repeat takes the same layers.
        let again = s.doc.active_frame().layers[1].content_hash();
        s.run_script("Undo(); Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().layers[0].content_hash(), turned);
        assert_eq!(s.doc.active_frame().layers[1].content_hash(), again);
        // With nothing else to erase, the stroke does nothing and says the same.
        s.run_script("SetLayerLocked(1,true)").unwrap();
        let (seq0, before) = (s.refusal_state().0, s.doc.content_hash());
        s.run_script("PointerDown(8,0); PointerMove(8,15); PointerUp()").unwrap();
        assert_eq!(s.doc.content_hash(), before);
        assert!(s.refusal_state().0 > seq0);
        assert_eq!(s.refusal_state().1, Some("1 layer left unchanged, rasterize or apply effects to change"));
    }

    #[test]
    fn a_rotate_or_scale_draft_kept_live_becomes_one_transform() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(4,4,7,5); ShapeCommit()").unwrap();
        s.run_script("SetCleanEdge(false); SetScaleCleanEdge(false)").unwrap();
        let pixels = s.doc.active_frame().layers[0].pixels.content_hash();
        // A quarter turn, previewed then kept: the look is the preview's, the pixels untouched.
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(1571); RotateDraftMove(2,0)").unwrap();
        let preview = s.rotate_draft_preview_frame().expect("a rotate draft is open");
        let preview = render::composite_frame(&preview, s.doc.canvas_rect()).content_hash();
        let depth = s.doc.history.undo.len();
        s.run_script("RotateDraftKeepLive()").unwrap();
        // The pivot is the center of the 4×2 block (6, 5), in half pixels (ADR 0070).
        assert_eq!(list(&s), vec!["transform,12,10,2,0,1000,1000,1571,0,0,none,plain,1000"]);
        assert_eq!(s.doc.active_frame().layers[0].pixels.content_hash(), pixels);
        assert_eq!(render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect()).content_hash(), preview);
        assert_eq!(s.doc.history.undo.len(), depth + 1);
        // A scale Draft on the same layer folds into that Transform: still one, one resampling.
        // The scale Draft pivots on the same point, the block's center, so the offset stands.
        s.run_script("ScaleDraftBegin(); ScaleDraftSet(2000,2000); ScaleDraftKeepLive()").unwrap();
        assert_eq!(list(&s), vec!["transform,12,10,2,0,2000,2000,1571,0,0,none,plain,1000"]);
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(1571); RotateDraftKeepLive()").unwrap();
        assert_eq!(list(&s), vec!["transform,12,10,2,0,2000,2000,3142,0,0,none,plain,1000"]);
        // A second Transform cannot be added by hand either.
        s.run_script("AddEffect(0,transform,0,0,1,1,1000,1000,0,0,0,none,plain,1000)").unwrap();
        assert_eq!(list(&s).len(), 1);
        assert_eq!(s.refusal_state().1, Some("effects: this layer already has a transform"));
        // An untouched Draft leaves no Effect; a selection Draft is not kept at all.
        let mut t = Session::new(16, 16);
        t.run_script("SelectTool(Pencil); Tap(3,3); RotateDraftBegin(); RotateDraftKeepLive()").unwrap();
        assert!(list(&t).is_empty());
        t.run_script("SelectAll(); RotateDraftBegin(); RotateDraftSetAngle(500); RotateDraftKeepLive()").unwrap();
        assert!(list(&t).is_empty());
        assert!(t.rotate_draft_preview_frame().is_some(), "the selection Draft is still open");
    }

    #[test]
    fn a_second_draft_kept_live_shows_what_it_previewed() {
        // An L, so every orientation is distinct. Quarter turns and whole scales resample exactly,
        // so the preview (the Draft on the pixels, then the layer's Transform) and the one kept
        // Transform must agree to the pixel, whatever order the two came in.
        for script in [
            ["RotateDraftBegin(); RotateDraftSetAngle(1571)", "ScaleDraftBegin(); ScaleDraftSet(2000,1000)"],
            ["ScaleDraftBegin(); ScaleDraftSet(2000,1000)", "RotateDraftBegin(); RotateDraftSetAngle(1571)"],
            ["RotateDraftBegin(); RotateDraftSetAngle(1571); RotateDraftMove(3,-2)", "RotateDraftBegin(); RotateDraftSetAngle(3142); RotateDraftMove(1,1)"],
            ["ScaleDraftBegin(); ScaleDraftSet(2000,2000); ScaleDraftMove(2,0)", "ScaleDraftBegin(); ScaleDraftSet(1000,2000); ScaleDraftMove(0,-3)"],
        ] {
            let mut s = Session::new(32, 32);
            s.run_script("SetCleanEdge(false); SetScaleCleanEdge(false); SetPrimaryColor(#ff0000); Tap(14,14); Tap(15,14); SetPrimaryColor(#0000ff); Tap(14,15)").unwrap();
            let kept = |s: &mut Session, draft: &str, keep: &str| {
                s.run_script(draft).unwrap();
                let preview = s.rotate_draft_preview_frame().or_else(|| s.scale_draft_preview_frame()).expect("a draft is open");
                let preview = render::composite_frame(&preview, s.doc.canvas_rect());
                s.run_script(keep).unwrap();
                let now = render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect());
                for y in 0..32 {
                    for x in 0..32 {
                        assert_eq!(now.get(x, y), preview.get(x, y), "{} at ({}, {}); list {:?}", draft, x, y, list(s));
                    }
                }
            };
            let keep = |d: &str| if d.starts_with("Rotate") { "RotateDraftKeepLive()" } else { "ScaleDraftKeepLive()" };
            kept(&mut s, script[0], keep(script[0]));
            kept(&mut s, script[1], keep(script[1]));
            assert_eq!(list(&s).len(), 1, "one Transform");
        }
        // Overflowing sums saturate or wrap instead of panicking.
        let mut s = Session::new(16, 16);
        s.run_script("Tap(3,3); RotateDraftBegin(); RotateDraftSetAngle(500); RotateDraftKeepLive()").unwrap();
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(2147483647); RotateDraftMove(2147483000,0); RotateDraftKeepLive()").unwrap();
        s.run_script("RotateDraftBegin(); RotateDraftMove(2147483000,0); RotateDraftKeepLive()").unwrap();
        assert_eq!(list(&s).len(), 1);
    }

    #[test]
    fn undo_cannot_point_a_palettize_at_another_palette() {
        let mut s = Session::new(16, 16);
        s.run_script("Tap(8,8); NewPalette(A); AddPaletteColor(#00ff00); NewPalette(B); AddPaletteColor(#0000ff); NewPalette(C); AddPaletteColor(#ffff00)").unwrap();
        s.run_script("AddEffect(0,palettize,2,plain); SetLayerOpacity(0,200); DeletePalette(1)").unwrap();
        assert_eq!(list(&s), vec!["palettize,1,plain,#0000FFFF"], "still B, now at index 1");
        let hash = s.doc.content_hash();
        s.run_script("Undo()").unwrap(); // the opacity step: the Effect it restores still means B
        assert_eq!(list(&s), vec!["palettize,1,plain,#0000FFFF"]);
        s.run_script("Redo()").unwrap();
        assert_eq!(s.doc.content_hash(), hash);
        // A palette that came after the effect lost its own is not adopted by a Redo.
        s.run_script("DeletePalette(1)").unwrap();
        assert_eq!(list(&s), vec!["palettize,-1,plain,#0000FFFF"]);
        s.run_script("SetLayerOpacity(0,100); NewPalette(P); AddPaletteColor(#ff00ff); Undo(); Redo()").unwrap();
        assert_eq!(list(&s), vec!["palettize,-1,plain,#0000FFFF"]);
        // A duplicate is a palette of its own: the effect stays with the original.
        s.run_script("AddEffect(0,palettize,0,plain); DuplicatePalette(0); MovePalette(0,2)").unwrap();
        assert!(list(&s)[1].starts_with("palettize,2,"), "{:?}", list(&s));
    }

    #[test]
    fn a_draft_kept_as_an_effect_arms_repeat_and_echo() {
        let mut s = Session::new(16, 16);
        s.run_script("Tap(3,3); AddLayer(); Tap(5,5); AddLayer(); Tap(7,7); SetActiveLayer(0)").unwrap();
        s.run_script("SelectTool(HsvShift); SetHsvShift(90,0,0); HsvKeepLive()").unwrap();
        assert!(s.can_repeat());
        s.run_script("SetActiveLayer(1); Repeat()").unwrap();
        assert_eq!(list(&s), vec!["hsv,900,0,0"]);
        // Echo in Frame scope gives it to every visible, unlocked layer, Live ones included.
        s.run_script("SelectTool(Rectangle); ShapeSet(9,9,11,11); ShapeKeepLive(); SetLayerLocked(2,true)").unwrap();
        let slot = 1; // the Shape layer's swatch took slot 0
        s.run_script(&format!("Echo({},frame,this)", slot)).unwrap();
        let counts: Vec<usize> = s.doc.active_frame().layers.iter().map(|l| l.effects.len()).collect();
        assert_eq!(counts, vec![2, 2, 0, 1], "bottom, second, the locked Shape layer, top: {:?}", counts);
        // A Transform kept live replaces the one a layer has when repeated there.
        s.run_script("SetCleanEdge(false); SetActiveLayer(0); RotateDraftBegin(); RotateDraftSetAngle(1571); RotateDraftKeepLive()").unwrap();
        s.run_script("SetActiveLayer(1); Repeat(); Repeat()").unwrap();
        let transforms = s.doc.active_frame().layers[1].effects.iter().filter(|e| e.kind.name() == "transform").count();
        assert_eq!(transforms, 1);
        assert!(s.state_json().contains("\"op\":\"fx-transform\""));
    }

    #[test]
    fn looks_are_built_under_the_budget_not_past_it() {
        use crate::document::refresh_looks_within;
        // Sixteen layers, each with its own pixel and a Transform that blows it up 16 times
        // (256 pixels each way: 64 tiles of look per layer).
        let mut s = Session::new(64, 64);
        for i in 0..16 {
            s.run_script(&format!("AddLayer(); SetActiveLayer({0}); SetPrimaryColor(#{1:02x}0000); SelectTool(Rectangle); SetShapeFill(true); ShapeSet(24,24,39,39); ShapeCommit()", i + 1, i * 8 + 1)).unwrap();
        }
        let grow = "transform,64,64,0,0,16000,16000,0,0,0,none,plain,1000";
        let mut frames = s.doc.frames.clone();
        for l in frames[0].layers.iter_mut().skip(1) {
            l.effects.push(crate::fx::Effect::new(crate::fx::EffectKind::parse_spec(grow).unwrap()));
        }
        // With room for everything, every look is built.
        let mut all = frames.clone();
        assert_eq!(refresh_looks_within(&mut all, None, usize::MAX), (true, true));
        assert!(all[0].layers.iter().skip(1).all(|l| l.look.is_some()));
        let look_bytes = |fr: &[crate::document::Frame]| fr[0].layers.iter().filter_map(|l| l.look.as_ref()).map(|k| k.buf.present_tiles() * 4096).sum::<usize>();
        let full = look_bytes(&all);
        // With room for about a quarter of them, building stops there: it never held them all.
        let pixels: usize = frames[0].layers.iter().map(|l| l.pixels.present_tiles() * 4096 + l.pixels.tile_table_bytes()).sum();
        let hard = pixels + full / 4;
        let (within, changed) = refresh_looks_within(&mut frames, None, hard);
        assert!(!within && changed);
        assert!(look_bytes(&frames) <= full / 4, "{} of {}", look_bytes(&frames), full);
        assert!(frames[0].layers.iter().skip(1).any(|l| l.look.is_none()));
        // A layer left without its cached look still shows right.
        let (a, b) = (render::composite_frame(&frames[0], s.doc.canvas_rect()), render::composite_frame(&all[0], s.doc.canvas_rect()));
        assert_eq!(a.content_hash(), b.content_hash());
        // Layers that show the same thing share one look: a hundred of them cost one.
        let mut same = s.doc.frames.clone();
        let proto = same[0].layers[1].clone();
        same[0].layers = (0..100).map(|_| proto.clone()).collect();
        for l in same[0].layers.iter_mut() {
            l.effects.push(crate::fx::Effect::new(crate::fx::EffectKind::parse_spec(grow).unwrap()));
        }
        let one = proto.pixels.present_tiles() * 4096 + 100 * proto.pixels.tile_table_bytes() * 2 + full / 15 + 64 * 4096;
        assert!(refresh_looks_within(&mut same, None, one).0, "shared looks are billed once");
        // In the session: pasting the Effect onto every layer of a document near its budget is
        // refused and rolled back, not survived by luck.
        s.run_script(&format!("AddEffect(1,{}); CopyEffects(1)", grow)).unwrap();
        let hard = s.doc.budgeted_bytes() + full / 8;
        s.set_mem_budgets(hard, hard);
        let hash = s.doc.content_hash();
        s.run_script("PasteEffects(2-16)").unwrap();
        assert_eq!(s.doc.content_hash(), hash, "rolled back");
        assert!(s.refusal_state().1.is_some_and(|m| m.contains("memory budget")), "{:?}", s.refusal_state());
    }

    #[test]
    fn what_the_session_holds_the_file_takes_back() {
        // Tool settings outside an Effect's or a Live layer's own range, kept live: what is
        // stored must be something the strict v11 reader accepts (review 2026-12-05).
        for script in [
            "Tap(3,3); AddEffect(0,transform,10,10,0,0,2000,1000,0,0,0,none,plain,1000); AddEffect(0,invert); SetEffect(0,1,transform,10,10,0,0,1000,2000,0,0,0,none,plain,1000)",
            "SelectTool(Rectangle); SetShapeRotation(7000); ShapeSet(2,2,5,5); ShapeKeepLive()",
            "SelectTool(Rectangle); SetSymmetry(h,5000,c); ShapeSet(2,2,5,5); ShapeKeepLive()",
            "SelectTool(Rectangle); SetSymmetry(h,-3,c); ShapeSet(2,2,5,5); ShapeKeepLive()",
            "Tap(3,3); SelectTool(HsvShift); SetHsvShift(200,0,0); HsvKeepLive(); SetHsvShift(0,2,0); HsvKeepLive(); SetHsvShift(0,0,-3); HsvKeepLive()",
            "Tap(3,3); SelectTool(BrightnessContrast); SetBrightnessContrast(900,9); BcKeepLive()",
            "Tap(3,3); SelectTool(Levels); SetLevels(255,99999,0); LevelsKeepLive()",
            "MaskKeepLive(5000,-5000,3,2,2f,#ff0000ff,00)",
            "SpriteKeepLive(-5000,5000,2,2,1,ff0000ff0000ffff,00)",
            "Tap(3,3); RotateDraftBegin(); RotateDraftSetAngle(99999); RotateDraftMove(9999,-9999); RotateDraftKeepLive()",
            "Tap(3,3); ScaleDraftBegin(); ScaleDraftSet(8000,100); ScaleDraftKeepLive(); ScaleDraftBegin(); ScaleDraftSet(8000,100); ScaleDraftKeepLive()",
        ] {
            let mut s = Session::new(16, 16);
            s.run_script(script).unwrap();
            let bytes = crate::io::save_to_bytes_as(&s.doc, crate::io::FORMAT_VERSION_LIVE);
            let back = crate::io::load_from_bytes_tolerant_as(&bytes, crate::document::MEM_HARD_BUDGET, true)
                .unwrap_or_else(|e| panic!("{}: {:?}", script, e));
            assert!(back.warnings.is_empty(), "{}", script);
            assert_eq!(crate::io::save_to_bytes_as(&back.doc, crate::io::FORMAT_VERSION_LIVE), bytes, "{}", script);
            let transforms = s.doc.active_frame().layers[0].effects.iter().filter(|e| matches!(e.kind, crate::fx::EffectKind::Transform(_))).count();
            assert!(transforms <= 1, "{}", script);
        }
    }

    #[test]
    fn adjustment_and_gradient_drafts_kept_live_become_effects() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#c86432); ShapeSet(2,2,9,9); ShapeCommit()").unwrap();
        let pixels = s.doc.active_frame().layers[0].pixels.content_hash();
        s.run_script("SelectTool(HsvShift); SetHsvShift(120,-0.25,0.1)").unwrap();
        let preview = s.display_bytes(false, false, false);
        s.run_script("HsvKeepLive()").unwrap();
        assert_eq!(list(&s), vec!["hsv,1200,-250,100"]);
        assert_eq!(s.display_bytes(false, false, false), preview, "kept: the display is what the Draft showed, once");
        s.run_script("SelectTool(BrightnessContrast); SetBrightnessContrast(20,1.5); BcKeepLive()").unwrap();
        s.run_script("SelectTool(Levels); SetLevels(10,1400,240); LevelsKeepLive()").unwrap();
        assert_eq!(list(&s), vec!["hsv,1200,-250,100", "bc,20,1500", "levels,10,1400,240"]);
        // Identity adjustments, Frame scope, and a selection keep nothing.
        s.run_script("HsvKeepLive(); SetHsvScope(frame); SetHsvShift(10,0,0); HsvKeepLive()").unwrap();
        s.run_script("SetHsvScope(layer); SelectAll(); HsvKeepLive(); SelectNone()").unwrap();
        assert_eq!(list(&s).len(), 3);
        s.run_script("SetHsvShift(0,0,0)").unwrap();
        // The gradient Draft: endpoints and the tool's stops, as an overlay on the content only.
        s.run_script("SelectTool(Gradient); SetGradientStops([#ff0000@0,#0000ff@1]); ShapeSet(2,2,9,2); GradientKeepLive()").unwrap();
        assert_eq!(list(&s)[3], "gradient,Linear,2,2,9,2,255,Normal,linear,0,#FF0000FF@0,#0000FFFF@1000");
        assert!(s.shape_draft().is_none());
        assert_eq!(shown(&s, 0, 0), Rgba8::TRANSPARENT, "an overlay tints the content only");
        assert_eq!(s.doc.active_frame().layers[0].pixels.content_hash(), pixels, "nothing was painted");
    }

    #[test]
    fn duplicates_and_merges_carry_or_bake_the_effects() {
        let mut s = dot();
        s.run_script(&format!("AddEffect(0,{})", OUTLINE)).unwrap();
        s.run_script("DuplicateLayer(0)").unwrap();
        assert_eq!(s.doc.active_frame().layers[1].effects.len(), 1, "a duplicate carries them");
        s.run_script("DuplicateFrame(0)").unwrap();
        assert_eq!(s.doc.frames[1].layers[0].effects.len(), 1);
        let look = render::composite_frame(s.doc.active_frame(), s.doc.storage_rect()).content_hash();
        s.run_script("MergeDown(1)").unwrap();
        let f = s.doc.active_frame();
        assert_eq!(f.layers.len(), 1);
        assert!(f.layers[0].effects.is_empty(), "a merge makes pixels");
        assert_eq!(render::composite_frame(f, s.doc.storage_rect()).content_hash(), look, "look unchanged");
    }
}
