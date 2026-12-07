//! The sprite stamp (ADR 0059): a small full-color sprite, enlarged by a whole-number scale and
//! composited onto the active layer. The shell picks an emoji and hands over its pixels; the
//! engine never learns what the sprite depicts.
//!
//! The same two halves as the mask stamp (`session/mask.rs`):
//!
//! * **The draft** (`SpriteDraft` / `SpriteDraftMove` / `SpriteDraftCancel`) is a display-only
//!   preview. It is never journaled, so nothing may depend on it: it is not part of checkpoints
//!   or of `is_quiescent`, and a replay never sees it.
//! * **The stamp** (`SpriteStamp`) is self-contained: its own position, scale and pixels, so
//!   the Journal holds one line per committed sprite and replay needs no draft before it.
//!
//! A stamp obeys the selection and symmetry. It does NOT pass through the pattern gate (user
//! decision 2026-12-03: a dithered sprite is a pass of the patterned Eraser afterwards). Like
//! the mask stamp it may write into the off-canvas gutter (ADR 0030), unless Wrap folds those
//! pixels back in (ADR 0057).

use std::collections::BTreeMap;

use super::{RepeatOp, Session};
use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::Frame;
use crate::geom::{IRect, Point};
use crate::selection::Mask;
use crate::tool::{self, Mirror, PaintMode};

/// The largest side a sprite may have at native size, and the largest scale. Together they
/// bound the scaled result at 1024 px a side, so a hostile DSL line cannot ask for an unbounded
/// amount of work.
pub const SPRITE_MAX_SIDE: u32 = 64;
pub const SPRITE_MAX_SCALE: u32 = 16;

/// A rectangular straight-alpha RGBA sprite at native size, row-major.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Sprite {
    w: u32,
    h: u32,
    px: Vec<Rgba8>,
}

impl Sprite {
    pub fn width(&self) -> u32 {
        self.w
    }
    pub fn height(&self) -> u32 {
        self.h
    }

    #[inline]
    pub fn get(&self, x: u32, y: u32) -> Rgba8 {
        self.px[(y * self.w + x) as usize]
    }

    /// Parse `w, h, hex`: exactly `8 * w * h` hex digits, pixel by pixel in row-major order,
    /// each pixel as `RRGGBBAA`.
    pub fn parse(w: u32, h: u32, hex: &str) -> Result<Sprite, String> {
        if !(1..=SPRITE_MAX_SIDE).contains(&w) || !(1..=SPRITE_MAX_SIDE).contains(&h) {
            return Err(format!("sprite side out of range (1..={})", SPRITE_MAX_SIDE));
        }
        let n = w as usize * h as usize;
        let hex = hex.trim().as_bytes();
        if hex.len() != n * 8 {
            return Err(format!("sprite pixels: expected {} hex digits, got {}", n * 8, hex.len()));
        }
        let digit = |c: u8| (c as char).to_digit(16).map(|d| d as u8).ok_or_else(|| format!("sprite pixels: bad hex digit '{}'", c as char));
        let byte = |p: &[u8]| -> Result<u8, String> { Ok(digit(p[0])? << 4 | digit(p[1])?) };
        let mut px = Vec::with_capacity(n);
        for q in hex.chunks_exact(8) {
            px.push(Rgba8 { r: byte(&q[0..2])?, g: byte(&q[2..4])?, b: byte(&q[4..6])?, a: byte(&q[6..8])? });
        }
        Ok(Sprite { w, h, px })
    }

    /// The hex form [`Sprite::parse`] reads back.
    pub fn to_hex(&self) -> String {
        let mut s = String::with_capacity(self.px.len() * 8);
        for c in &self.px {
            s.push_str(&format!("{:02x}{:02x}{:02x}{:02x}", c.r, c.g, c.b, c.a));
        }
        s
    }

    /// Visit every pixel of the sprite enlarged `scale` times that is not fully transparent,
    /// as (x, y, color) relative to the scaled sprite's top-left, row-major.
    pub(super) fn for_each_scaled(&self, scale: u32, mut f: impl FnMut(i32, i32, Rgba8)) {
        for y in 0..self.h {
            for x in 0..self.w {
                let c = self.get(x, y);
                if c.a == 0 {
                    continue;
                }
                for sy in 0..scale {
                    for sx in 0..scale {
                        f((x * scale + sx) as i32, (y * scale + sy) as i32, c);
                    }
                }
            }
        }
    }
}

/// Parse a scale argument: a whole number in `1..=SPRITE_MAX_SCALE`.
pub fn parse_scale(scale: u32) -> Result<u32, String> {
    if (1..=SPRITE_MAX_SCALE).contains(&scale) {
        Ok(scale)
    } else {
        Err(format!("sprite scale out of range (1..={})", SPRITE_MAX_SCALE))
    }
}

/// The open sprite draft: the sprite, its scale, and its top-left in CANVAS coordinates. A
/// storage-geometry change cancels it (`cancel_transform_drafts`), so the position never needs
/// re-basing.
pub struct SpriteDraft {
    pub(super) sprite: Sprite,
    pub(super) scale: u32,
    pub(super) pos: Point,
}

impl Session {
    /// Open or replace the sprite draft at canvas (x, y). Display-only: the document is
    /// untouched and nothing is recorded.
    pub fn sprite_draft_set(&mut self, x: i32, y: i32, scale: u32, sprite: Sprite) {
        self.sprite_draft = Some(SpriteDraft { sprite, scale, pos: Point::new(x, y) });
    }

    /// Translate the open sprite draft by whole pixels. No-op without one.
    pub fn sprite_draft_move(&mut self, dx: i32, dy: i32) {
        if let Some(d) = &mut self.sprite_draft {
            d.pos.x = d.pos.x.saturating_add(dx);
            d.pos.y = d.pos.y.saturating_add(dy);
        }
    }

    /// Discard the sprite draft without drawing anything.
    pub fn sprite_draft_cancel(&mut self) {
        self.sprite_draft = None;
    }

    /// The sprite draft's scaled rect in canvas coordinates, if one is open, for the state probe.
    pub fn sprite_draft_rect(&self) -> Option<IRect> {
        self.sprite_draft.as_ref().map(|d| IRect::new(d.pos.x, d.pos.y, d.sprite.w * d.scale, d.sprite.h * d.scale))
    }

    /// Stamp `sprite` at canvas (x, y), enlarged `scale` times, onto the active layer as one
    /// undo step, and arm Repeat (ADR 0060). Self-contained: any open draft is dropped, never
    /// read. A silent no-op on a hidden or locked layer, the silence the mask stamp keeps.
    pub fn sprite_stamp(&mut self, x: i32, y: i32, scale: u32, sprite: Sprite) {
        self.sprite_draft = None;
        self.live_edit = None;
        let pos = Point::new(x, y);
        if self.over_live() {
            // Nothing paints on a Live layer: the emoji goes on a new Pixel layer above (ADR 0073).
            let ctx = self.sprite_ctx();
            if !self.paint_above_live("SpriteStamp", |s| ctx.stamp(&mut s.doc.active_frame_mut().active_layer_mut().pixels, &sprite, scale, pos)) {
                return;
            }
            self.arm_repeat(RepeatOp::Sprite { sprite, scale, pos });
            return;
        }
        if !self.active_writable() {
            return;
        }
        self.stamp_sprite_recorded(&sprite, scale, pos);
        self.arm_repeat(RepeatOp::Sprite { sprite, scale, pos });
    }

    /// One recorded stamp against the live target: the shared body of the commit and of Repeat.
    pub(super) fn stamp_sprite_recorded(&mut self, sprite: &Sprite, scale: u32, pos: Point) {
        let before = self.begin_edit();
        let ctx = self.sprite_ctx();
        ctx.stamp(&mut self.doc.active_frame_mut().active_layer_mut().pixels, sprite, scale, pos);
        self.commit_edit(before);
    }

    /// Everything a stamp reads from the session, frozen so the layer can be borrowed mutably.
    fn sprite_ctx(&self) -> SpriteCtx {
        SpriteCtx {
            origin: self.doc.origin(),
            clip: tool::Clip::new(self.doc.storage_rect(), self.doc.canvas_rect(), self.settings.edge_wrap),
            sel: self.selection_clone(),
            mirror: self.mirror(),
        }
    }

    /// The display-time preview of the open sprite draft: a clone of the active frame with the
    /// sprite stamped exactly as a commit would stamp it, so layer opacity, blend modes, layers
    /// above, the selection, and symmetry all show true. `None` without a draft, or on an
    /// uneditable layer (see [`Session::sprite_draft_paint_raw`]).
    pub(super) fn sprite_draft_preview_frame(&self) -> Option<Frame> {
        let d = self.sprite_draft.as_ref()?;
        if !self.active_editable() {
            return None;
        }
        let mut frame = self.doc.active_frame().clone();
        let li = frame.active_layer;
        self.sprite_ctx().stamp(&mut frame.layers[li].pixels, &d.sprite, d.scale, d.pos);
        Some(frame)
    }

    /// On a hidden or locked layer a commit would do nothing, but the artist still has to see
    /// what they are placing: paint the bare sprite over the finished display instead.
    pub(super) fn sprite_draft_paint_raw(&self, display: &mut RgbaBuffer) {
        let d = match &self.sprite_draft {
            // An Emoji layer under edit shows through its own preview frame (session/live.rs).
            Some(d) if !self.active_editable() && self.held_target(false).is_none() => d,
            _ => return,
        };
        let o = self.doc.origin();
        d.sprite.for_each_scaled(d.scale, |x, y, c| {
            display.blend_over(d.pos.x.saturating_add(o.x).saturating_add(x), d.pos.y.saturating_add(o.y).saturating_add(y), c);
        });
    }
}

/// The live selection, symmetry, and Wrap a sprite is written under. The clip is the whole
/// storage, not the canvas: off-canvas pixels are parked in the gutter (ADR 0030), unless Wrap
/// folds them back in at the opposite edge (ADR 0057).
struct SpriteCtx {
    origin: Point,
    clip: tool::Clip,
    sel: Option<Mask>,
    mirror: Mirror,
}

impl SpriteCtx {
    /// Write `sprite` at canvas `pos` into `buf` (a layer's storage buffer). Under symmetry or
    /// Wrap every destination pixel is composited once: the sprite itself is laid down first,
    /// then each reflection fills only the pixels still free, so where a sprite straddles an
    /// axis the artist's own copy wins over its mirror image.
    fn stamp(&self, buf: &mut RgbaBuffer, sprite: &Sprite, scale: u32, pos: Point) {
        let (bx, by) = (pos.x.saturating_add(self.origin.x), pos.y.saturating_add(self.origin.y));
        let (sel, clip) = (self.sel.as_ref(), self.clip);
        if self.mirror.is_none() && !clip.wrap.any() {
            sprite.for_each_scaled(scale, |x, y, c| {
                tool::plot(buf, sel, None, clip, bx.saturating_add(x), by.saturating_add(y), c, PaintMode::Over);
            });
            return;
        }
        let mut map: BTreeMap<(i32, i32), Rgba8> = BTreeMap::new();
        for r in self.mirror.reflections() {
            sprite.for_each_scaled(scale, |x, y, c| {
                let q = self.mirror.apply(r, Point::new(bx.saturating_add(x), by.saturating_add(y)));
                if let Some((fx, fy)) = clip.admit(q.x, q.y) {
                    map.entry((fy, fx)).or_insert(c);
                }
            });
        }
        for ((y, x), c) in map {
            tool::plot(buf, sel, None, clip.rect, x, y, c, PaintMode::Over);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tool::{SymMode, Symmetry};

    fn px(s: &Session, x: i32, y: i32) -> Rgba8 {
        let o = s.doc.origin();
        s.doc.active_frame().active_layer().pixels.get(x + o.x, y + o.y)
    }

    const RED: Rgba8 = Rgba8 { r: 255, g: 0, b: 0, a: 255 };
    const BLUE: Rgba8 = Rgba8 { r: 0, g: 0, b: 255, a: 255 };
    // A 2x1 sprite: red, blue.
    const RB: &str = "ff0000ff0000ffff";
    // A 2x2 sprite: red, clear / clear, blue.
    const DIAG: &str = "ff0000ff0000000000000000" /* row 0 */;

    fn diag() -> String {
        format!("{}{}", DIAG, "0000ffff")
    }

    #[test]
    fn hex_round_trips_and_rejects_bad_input() {
        let s = Sprite::parse(2, 1, RB).unwrap();
        assert_eq!((s.get(0, 0), s.get(1, 0)), (RED, BLUE));
        assert_eq!(Sprite::parse(2, 1, &s.to_hex()).unwrap(), s);
        assert!(Sprite::parse(2, 1, "ff0000ff").is_err(), "too few digits");
        assert!(Sprite::parse(0, 1, "").is_err());
        assert!(Sprite::parse(SPRITE_MAX_SIDE + 1, 1, "").is_err());
        assert!(Sprite::parse(1, 1, "gg0000ff").is_err());
        assert!(parse_scale(0).is_err() && parse_scale(SPRITE_MAX_SCALE + 1).is_err());
    }

    #[test]
    fn stamp_writes_the_sprite_colors_as_one_undo_step() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SpriteStamp(2, 3, 1, 2, 2, {})", diag())).unwrap();
        assert_eq!(px(&s, 2, 3), RED);
        assert_eq!(px(&s, 3, 4), BLUE);
        assert_eq!(px(&s, 3, 3).a, 0, "a clear sprite pixel leaves the layer alone");
        s.run_script("Undo()").unwrap();
        assert_eq!(px(&s, 2, 3).a, 0);
        assert_eq!(px(&s, 3, 4).a, 0);
    }

    #[test]
    fn scale_enlarges_by_whole_pixels() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SpriteStamp(1, 1, 3, 2, 1, {})", RB)).unwrap();
        for y in 1..4 {
            for x in 1..4 {
                assert_eq!(px(&s, x, y), RED);
                assert_eq!(px(&s, x + 3, y), BLUE);
            }
        }
        assert_eq!(px(&s, 7, 1).a, 0);
        assert_eq!(px(&s, 1, 4).a, 0);
    }

    #[test]
    fn stamp_composites_over_and_ignores_the_primary_color_and_the_pattern() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8 { r: 0, g: 255, b: 0, a: 255 };
        // A half-transparent red over opaque blue blends; the pattern gate plays no part.
        s.run_script(&format!("SpriteStamp(0, 0, 1, 2, 1, {}); SetPattern(2,1,1); SpriteStamp(1, 0, 1, 1, 1, ff000080)", RB)).unwrap();
        assert_eq!(px(&s, 0, 0), RED);
        let c = px(&s, 1, 0);
        assert!(c.a == 255 && c.r > 100 && c.b > 100 && c.g == 0, "blended over the blue, got {:?}", c);
        s.run_script(&format!("SpriteStamp(4, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!(px(&s, 4, 0), RED);
        assert_eq!(px(&s, 5, 0), BLUE, "an OFF pattern cell does not gate a sprite");
    }

    #[test]
    fn stamp_is_self_contained_and_drops_the_draft() {
        let mut s = Session::new(16, 16);
        s.run_script("SpriteDraft(0, 0, 2, 1, 1, ff0000ff); SpriteDraftMove(5, 5)").unwrap();
        assert_eq!(s.sprite_draft_rect(), Some(IRect::new(5, 5, 2, 2)));
        assert_eq!(px(&s, 5, 5).a, 0, "a draft never touches the document");
        s.run_script("SpriteStamp(1, 1, 1, 1, 1, ff0000ff)").unwrap();
        assert!(s.sprite_draft_rect().is_none());
        assert_eq!(px(&s, 1, 1), RED);
        assert_eq!(px(&s, 5, 5).a, 0, "the stamp lands where IT says, not where the draft was");
    }

    #[test]
    fn draft_previews_exactly_what_the_stamp_writes() {
        let mut s = Session::new(16, 16);
        s.run_script("SetSymmetry(h,c,c); SelectTool(SelectRect); PointerDown(0,0); PointerMove(15,9); PointerUp()").unwrap();
        s.run_script(&format!("SpriteDraft(1, 1, 2, 2, 2, {})", diag())).unwrap();
        let preview = s.display_bytes(false, false, false);
        s.run_script(&format!("SpriteStamp(1, 1, 2, 2, 2, {})", diag())).unwrap();
        assert_eq!(s.display_bytes(false, false, false), preview);
    }

    #[test]
    fn stamp_obeys_selection_and_symmetry() {
        let mut s = Session::new(16, 16);
        s.settings.symmetry = Symmetry { mode: SymMode::H, ..Symmetry::OFF };
        s.run_script(&format!("SpriteStamp(0, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!((px(&s, 0, 0), px(&s, 1, 0)), (RED, BLUE));
        assert_eq!((px(&s, 15, 0), px(&s, 14, 0)), (RED, BLUE), "the mirror image is flipped");
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SelectTool(SelectRect); PointerDown(0,0); PointerMove(0,0); PointerUp(); SpriteStamp(0, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!(px(&s, 0, 0), RED);
        assert_eq!(px(&s, 1, 0).a, 0, "outside the selection");
    }

    #[test]
    fn a_sprite_across_the_axis_keeps_its_own_pixels_over_the_mirror_image() {
        let mut s = Session::new(16, 16);
        s.settings.symmetry = Symmetry { mode: SymMode::H, ..Symmetry::OFF };
        // Columns 7 and 8 straddle the centered axis: the mirror of red (7) lands on 8 and the
        // mirror of blue (8) lands on 7. The artist's own copy wins on both.
        s.run_script(&format!("SpriteStamp(7, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!((px(&s, 7, 0), px(&s, 8, 0)), (RED, BLUE));
    }

    #[test]
    fn off_canvas_pixels_are_parked_in_the_gutter_or_wrapped() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SpriteStamp(-1, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!(px(&s, 0, 0), BLUE);
        assert_eq!(px(&s, -1, 0), RED, "kept off-canvas, like a paste (ADR 0030)");
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SetWrapMode(h); SpriteStamp(-1, 0, 1, 2, 1, {})", RB)).unwrap();
        assert_eq!(px(&s, 0, 0), BLUE);
        assert_eq!(px(&s, 15, 0), RED, "Wrap folds it back in at the opposite edge (ADR 0057)");
    }

    #[test]
    fn locked_layer_refuses_silently_and_far_positions_do_not_panic() {
        let mut s = Session::new(16, 16);
        s.run_script("SetLayerLocked(0, true); SpriteStamp(0, 0, 1, 1, 1, ff0000ff)").unwrap();
        assert_eq!(px(&s, 0, 0).a, 0);
        assert!(!s.can_repeat());
        let mut s = Session::new(16, 16);
        s.run_script("SpriteStamp(2147483647, -2147483648, 16, 1, 1, ff0000ff); SpriteDraft(2147483647, 2147483647, 16, 1, 1, ff0000ff); SpriteDraftMove(2147483647, 2147483647)").unwrap();
        let _ = s.display_bytes(false, false, false);
    }

    #[test]
    fn repeat_restamps_the_same_sprite_with_the_live_symmetry() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SpriteStamp(0, 0, 2, 2, 1, {}); AddFrame(); SetSymmetry(h,c,c); Repeat()", RB)).unwrap();
        assert_eq!(s.repeat_label(), Some("Sprite"));
        assert_eq!((px(&s, 0, 0), px(&s, 2, 0)), (RED, BLUE), "same sprite, same scale, same place");
        assert_eq!(px(&s, 15, 0), RED, "symmetry is the one in force at Repeat time");
    }

    #[test]
    fn the_echo_swatch_carries_the_sprite() {
        let mut s = Session::new(16, 16);
        s.run_script(&format!("SpriteStamp(0, 0, 3, 2, 1, {})", RB)).unwrap();
        let state = s.state_json();
        assert!(state.contains(&format!("\"op\":\"Sprite\",\"pin\":false,\"n\":[3],\"c\":[],\"s\":[2,1,\"{}\"]", RB)), "{}", state);
    }
}
