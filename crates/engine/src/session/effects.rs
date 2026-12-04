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
//! **The preview** (`PreviewEffect` / `CancelEffectPreview`) is display-only, like every draft:
//! it lives on the session, never in the document, so a save, an undo, or an export during a
//! slider drag sees the committed list. It shows through `display_bytes` alone and dies when any
//! other verb runs. `SetEffect` / `AddEffect` then commit ONE undo step from the true "before".

use super::{LayerSet, Session};
use crate::document::Frame;
use crate::fx::{Effect, EffectKind, MAX_EFFECTS};

/// A pending, uncommitted change to one Effect of one layer (see the module doc). `index` equal
/// to the list's length previews an Effect about to be added.
#[derive(Clone, Debug)]
pub(crate) struct EffectPreview {
    fid: u32,
    lid: u32,
    index: usize,
    kind: EffectKind,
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
        self.edit_frame(|s| s.doc.active_frame_mut().layers[li].effects.push(Effect::new(kind)));
    }

    /// `SetEffect(layer, index, spec…)`: replace an Effect's settings (its switch is kept).
    pub fn set_effect(&mut self, layer: usize, index: usize, kind: EffectKind) {
        self.effect_preview = None;
        let Some(li) = self.effect_target(layer) else { return };
        match self.doc.active_frame().layers[li].effects.get(index) {
            Some(e) if e.kind != kind => {}
            _ => return, // out of range, or already so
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

    /// Re-point every Palettize effect after the palette list changed shape: `f` maps an old
    /// palette index to its new one, or to `None` when that palette is gone (the effect then
    /// keeps its colors and follows nothing).
    pub(super) fn remap_palettize(&mut self, f: impl Fn(usize) -> Option<usize>) {
        for l in self.doc.frames.iter_mut().flat_map(|fr| fr.layers.iter_mut()) {
            for e in l.effects.iter_mut() {
                if let EffectKind::Palettize { palette, .. } = &mut e.kind {
                    if *palette >= 0 {
                        *palette = f(*palette as usize).map_or(-1, |p| p as i32);
                    }
                }
            }
        }
    }

    /// Make every Palettize effect hold the current colors of the palette it follows (user
    /// decision, ADR 0064: editing a palette color recolors the layers that follow it). Runs
    /// after every verb. Like the palette itself this is outside undo: an Effect restored by an
    /// undo is brought back in line here, so a followed palette and its followers never differ.
    /// An index past the palette list (a hand-written script, a stale snapshot) follows nothing.
    pub(super) fn sync_palettize(&mut self) {
        let palettes = &self.doc.palettes;
        for l in self.doc.frames.iter_mut().flat_map(|fr| fr.layers.iter_mut()) {
            for e in l.effects.iter_mut() {
                if let EffectKind::Palettize { palette, colors, .. } = &mut e.kind {
                    if *palette < 0 {
                        continue;
                    }
                    match palettes.get(*palette as usize) {
                        Some(p) => {
                            if p.colors[..] != colors[..] {
                                *colors = p.colors.clone().into();
                            }
                        }
                        None => *palette = -1,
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
