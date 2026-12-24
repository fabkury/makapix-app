//! Canvas-level transforms — flip / rotate / resize / crop (SPEC §28.1). Split out of the
//! `session` god-file along the same `impl Session` seam `mod parse` already uses, so the methods
//! still share `Session`'s private state (begin_edit/commit_edit/edit_doc, doc, selection). [audit F-17]

use super::{RepeatOp, RotateDraft, RotateDraftLayer, ScaleDraft, ScaleDraftLayer, Session};
use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::Frame;
use crate::geom::{EdgeWrap, IRect, Point, PointF, Size};
use crate::selection::Mask;
use crate::util::floor_i32;
use std::sync::Arc;

impl Session {
    /// Whether a selection with at least one selected cell exists: the case in which a
    /// transform of an empty target still acts, on the marquee alone (ADR 0079).
    fn has_selection_bounds(&self) -> bool {
        self.doc.selection.as_ref().and_then(|m| m.bounds()).is_some()
    }

    pub fn flip_horizontal(&mut self) {
        self.flip_layer(true);
    }

    pub fn flip_vertical(&mut self) {
        self.flip_layer(false);
    }

    /// Mirror the active layer (or, when pixels are selected, just the selected pixels of the active
    /// layer) along the X axis (`horizontal`) or Y axis. With a selection the pixels mirror within
    /// the selection's bounding box and the selection mask mirrors with them (consistent with the
    /// Rotate tool); with none, the whole layer flips across the canvas. One undo step. With no
    /// selection, an empty layer is a no-op that arms nothing (ADR 0079).
    ///
    /// A Shape, Line, Gradient or Curve layer is flipped by its settings (ADR 0101): its points
    /// mirror about the layer's own center and it is drawn afresh, so it stays Live and a second
    /// flip gives back the settings it had. A Text or Emoji layer is refused, as paint is.
    pub(super) fn flip_layer(&mut self, horizontal: bool) {
        if let Some((live, _, _)) = self.live_draft_target() {
            if let Some(spec) = live.spec.flipped(horizontal, None) {
                let fid = self.doc.active_frame().id;
                self.live_draft_commit(fid, live.lid, spec, RepeatOp::Flip { horizontal });
                return;
            }
        }
        if !self.active_writable() {
            return;
        }
        if !self.has_selection_bounds() && self.doc.active_frame().active_layer().pixels.opaque_bounds().is_none() {
            return; // nothing to flip (ADR 0079)
        }
        self.arm_repeat(RepeatOp::Flip { horizontal }); // ADR 0017
        let before = self.begin_edit();

        // Selection present (and non-empty) → mirror only the masked pixels inside their bbox.
        if let Some(sel) = self.selection_clone() {
            if let Some(bb) = sel.bounds() {
                let (bw, bh) = (bb.w as i32, bb.h as i32);
                // Lift the masked pixels (remembering which bbox cells were masked) and clear them.
                let mut src = RgbaBuffer::new(bb.w, bb.h);
                let mut cell_masked = vec![false; (bw * bh) as usize];
                {
                    let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                    for j in 0..bh {
                        for i in 0..bw {
                            if sel.get(bb.x + i, bb.y + j) {
                                cell_masked[(j * bw + i) as usize] = true;
                                src.set(i, j, buf.get(bb.x + i, bb.y + j));
                                buf.set(bb.x + i, bb.y + j, Rgba8::TRANSPARENT);
                            }
                        }
                    }
                }
                // Place the mirrored pixels and build the mirrored selection mask. The reflection is
                // a bijection within the bbox, so nothing leaves the canvas.
                let storage = self.doc.storage();
                let mut new_mask = Mask::new(storage.w as u32, storage.h as u32);
                {
                    let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                    for j in 0..bh {
                        for i in 0..bw {
                            if !cell_masked[(j * bw + i) as usize] {
                                continue;
                            }
                            let (fi, fj) = if horizontal { (bw - 1 - i, j) } else { (i, bh - 1 - j) };
                            let c = src.get(i, j);
                            if c.a != 0 {
                                buf.blend_over(bb.x + fi, bb.y + fj, c);
                            }
                            new_mask.set(bb.x + fi, bb.y + fj, true);
                        }
                    }
                }
                self.doc.selection = Some(Arc::new(new_mask)); // the marquee mirrors with the pixels
                self.commit_edit(before);
                return;
            }
        }

        // No selection → flip the whole active layer across the **storage** dimensions. Because the
        // canvas is centered in storage, a whole-storage flip maps the canvas onto itself (flipping
        // its content) and flips the gutter along with it. [SPEC §8 gutter preserve+transform]
        let storage = self.doc.storage();
        let (w, h) = (storage.w as i32, storage.h as i32);
        flip_storage(&mut self.doc.active_frame_mut().active_layer_mut().pixels, w, h, horizontal);
        self.commit_edit(before);
    }

    /// Rotate the whole document by `quarter_turns` × 90° clockwise (SPEC §28.1). 90°/270°
    /// swap the canvas dimensions. Undoable (size travels with the edit).
    pub fn rotate(&mut self, quarter_turns: u8) {
        let q = quarter_turns % 4;
        if q == 0 {
            return;
        }
        self.settle_open_edits(); // the rebuild invalidates an open stroke's snapshot [fuzz FZ-1]
        let old = self.doc.size;
        let new_size = if q == 2 { old } else { Size::new(old.h, old.w) };
        // Rotate the whole storage grid (canvas + gutter); the centered canvas rotates onto the new
        // centered canvas. [SPEC §8 gutter preserve+transform]
        let old_storage = self.doc.storage();
        let (ow, oh) = (old_storage.w as i32, old_storage.h as i32);
        let new_margin = crate::document::Document::gutter_for(new_size);
        let new_storage = Size::new(new_size.w + 2 * new_margin.w, new_size.h + 2 * new_margin.h);
        let mut rasterized = 0;
        self.make_room_for_rewrite(None);
        self.edit_doc("rotate", |s| {
            rasterized = s.rasterize_all_live(); // they cannot be left behind (ADR 0064)
            rewrite_layers(s.doc.frames.iter_mut().flat_map(|f| &mut f.layers), |src| {
                let (w, h) = (new_storage.w as u32, new_storage.h as u32);
                let Some(b) = src.opaque_bounds() else { return RgbaBuffer::new(w, h) };
                let window = match q {
                    1 => IRect::new(oh - b.bottom(), b.x, b.h, b.w),
                    2 => IRect::new(ow - b.right(), oh - b.bottom(), b.w, b.h),
                    _ => IRect::new(b.y, ow - b.right(), b.h, b.w),
                };
                RgbaBuffer::from_fn(w, h, window, |x, y| match q {
                    1 => src.get(y, oh - 1 - x),
                    2 => src.get(ow - 1 - x, oh - 1 - y),
                    _ => src.get(ow - 1 - y, x),
                })
            });
            s.doc.set_canvas_size(new_size);
            s.doc.selection = None; // the old mask is wrong-sized now; clearing rides this undo step
        });
        self.note_live_rasterized(rasterized);
    }

    /// Flip the whole document (every frame + every layer) across the X axis (`horizontal`) or Y
    /// axis — the canvas-wide Flip reached from the timeline ☰ menu. The **Flip tool**
    /// (`flip_horizontal`/`flip_vertical`) flips only the active layer / selection; this is the
    /// document-wide transform. Dimension-preserving, so the selection mask mirrors with the pixels
    /// (the marquee stays aligned). One undo step.
    pub fn flip_document(&mut self, horizontal: bool) {
        // Flip the whole storage (canvas + gutter); the centered canvas maps onto itself.
        let storage = self.doc.storage();
        let (w, h) = (storage.w as i32, storage.h as i32);
        let mut rasterized = 0;
        self.make_room_for_rewrite(None);
        self.edit_doc("flip", |s| {
            rasterized = s.rasterize_all_live(); // they cannot be left behind (ADR 0064)
            rewrite_layers(s.doc.frames.iter_mut().flat_map(|f| &mut f.layers), |src| flipped(src, w, h, horizontal));
            if let Some(m) = s.selection_clone() {
                let mut nm = Mask::new(w as u32, h as u32);
                for y in 0..h {
                    for x in 0..w {
                        if m.get(x, y) {
                            let (fx, fy) = if horizontal { (w - 1 - x, y) } else { (x, h - 1 - y) };
                            nm.set(fx, fy, true);
                        }
                    }
                }
                s.doc.selection = Some(Arc::new(nm)); // the mask mirrors with the pixels
            }
        });
        self.note_live_rasterized(rasterized);
    }

    /// Flip every layer of the ACTIVE frame (the Flip tool's "Frame" scope) across the X axis
    /// (`horizontal`) or Y axis. Same storage-wide mirror as `flip_document`, one frame only,
    /// ignoring the selection scope (frame mode acts on everything); the selection mask mirrors
    /// with the pixels so the marquee stays aligned. One undo step. With no selection, a frame
    /// whose layers are all empty is a no-op (ADR 0079).
    ///
    /// A Shape, Line, Gradient or Curve layer goes with the frame by its settings (ADR 0101):
    /// its points mirror across the canvas, as the pixels of the other layers do, and it stays
    /// Live. Text and Emoji layers are left as they are, and said (ADR 0064).
    pub fn flip_frame(&mut self, horizontal: bool) {
        if !self.has_selection_bounds()
            && self.doc.active_frame().layers.iter().all(|l| l.pixels.opaque_bounds().is_none())
        {
            return; // nothing to flip (ADR 0079)
        }
        let storage = self.doc.storage();
        let (w, h) = (storage.w as i32, storage.h as i32);
        let canvas = self.doc.canvas_rect();
        let across = if horizontal { canvas.w as i32 - 1 } else { canvas.h as i32 - 1 };
        self.edit_doc("flip_frame", |s| {
            for l in &mut s.doc.active_frame_mut().layers {
                match l.live.as_ref().and_then(|v| v.flipped(horizontal, Some(across))) {
                    Some(v) => {
                        l.live = Some(v.canonical());
                        l.render_live(canvas);
                    }
                    None => flip_storage(&mut l.pixels, w, h, horizontal),
                }
            }
            if let Some(m) = s.selection_clone() {
                let mut nm = Mask::new(w as u32, h as u32);
                for y in 0..h {
                    for x in 0..w {
                        if m.get(x, y) {
                            let (fx, fy) = if horizontal { (w - 1 - x, y) } else { (x, h - 1 - y) };
                            nm.set(fx, fy, true);
                        }
                    }
                }
                s.doc.selection = Some(Arc::new(nm)); // the mask mirrors with the pixels
            }
        });
    }

    /// Rotate every layer of the ACTIVE frame by `quarter_turns` × 90° clockwise about the canvas
    /// center (the Rotate tool's "Frame" scope) — canvas dimensions unchanged, content clips on a
    /// non-square canvas exactly like `rotate_layer`. Ignores the selection scope (frame mode acts
    /// on everything); the mask is cleared like the document-wide rotate. One undo step.
    ///
    /// Implemented by lifting → rotating → committing through the same frame-scope draft machinery
    /// the "Angle" mode uses (mirroring `rotate_layer`), so the instant buttons, the live preview,
    /// and the commit all rotate identically.
    pub fn rotate_frame(&mut self, quarter_turns: u8) {
        let q = quarter_turns % 4;
        if q == 0 {
            return;
        }
        self.rotate_draft = None; // never stack on a half-open Angle draft
        self.rotate_draft_begin_frame();
        if let Some(d) = self.rotate_draft.as_mut() {
            // On a Shape layer the draft holds the figure's own angle: the turn adds to it.
            d.angle = quarter_turn_mrad(q) as f32 / 1000.0 + d.live.as_ref().map_or(0.0, |l| l.base);
            self.rotate_draft_commit();
        }
    }

    /// Resize the canvas, pinning existing content to an anchor (SPEC §28.1): `ax`/`ay` pick
    /// which edge/corner of the old canvas coincides with the same edge/corner of the new one —
    /// 0 = left/top, 1 = center, 2 = right/bottom (9 anchors total).
    pub fn resize_canvas(&mut self, nw: u16, nh: u16, ax: u8, ay: u8) {
        let Some(new_size) = self.canvas_size_ok("ResizeCanvas", nw, nh) else { return };
        if new_size == self.doc.size {
            return;
        }
        self.settle_open_edits(); // the rebuild invalidates an open stroke's snapshot [fuzz FZ-1]
        self.shape_draft = None; // endpoints reference the old dimensions
        let old = self.doc.size;
        // Work in storage coords: shift the whole old storage (canvas + gutter) so the old canvas
        // top-left lands at the new canvas top-left (plus the anchor offset), clipping whatever no
        // longer fits. This preserves the gutter that still fits. [SPEC §8]
        let old_origin = self.doc.origin();
        let new_margin = crate::document::Document::gutter_for(new_size);
        let new_storage = Size::new(new_size.w + 2 * new_margin.w, new_size.h + 2 * new_margin.h);
        // Anchor offset: 0, half, or all of the size delta (per axis). Center keeps the historical
        // truncation of `(new - old) / 2`.
        let coff = (
            (new_size.w as i32 - old.w as i32) * ax.min(2) as i32 / 2,
            (new_size.h as i32 - old.h as i32) * ay.min(2) as i32 / 2,
        );
        let dx = new_margin.w as i32 + coff.0 - old_origin.x;
        let dy = new_margin.h as i32 + coff.1 - old_origin.y;
        self.make_room_for_rewrite(None);
        let (mut cut, refusals) = (false, self.mem_refusal_state().0);
        self.edit_doc("resize", |s| {
            rewrite_layers(s.doc.frames.iter_mut().flat_map(|f| &mut f.layers), |src| {
                cut |= leaves(src, new_storage, EdgeWrap::OFF, |x, y| (x + dx as f32, y + dy as f32));
                src.shifted(new_storage.w as u32, new_storage.h as u32, dx, dy)
            });
            s.doc.set_canvas_size(new_size);
            // The canvas origin moved under the drawing: Live layers and Gradient overlays
            // keep their place in the picture and stay editable (ADR 0064).
            s.shift_canvas_anchored(coff.0, coff.1);
            s.doc.selection = None; // the old mask is wrong-sized now; clearing rides this undo step
        });
        self.note_art_cut(cut, refusals);
    }

    /// Crop the canvas to the current selection's bounding box (SPEC §28.1). No-op without
    /// a selection.
    pub fn crop_to_selection(&mut self) {
        let bounds = match self.doc.selection.as_ref().and_then(|m| m.bounds()) {
            Some(b) => b,
            None => return,
        };
        self.crop_storage(bounds);
    }

    /// Crop the canvas to an explicit rectangle in **canvas coordinates** — the `CropCanvas(x, y,
    /// w, h)` verb behind the Crop canvas page (ADR 0027, 2026-09-06). The rectangle is clipped to
    /// the canvas; an empty result or one that covers the whole canvas is a no-op (no undo step),
    /// so an unchanged page closing with OK never dirties the history. Every frame and layer is
    /// cropped in one undo step; the selection is consumed like `crop_to_selection`.
    pub fn crop_canvas(&mut self, x: u16, y: u16, w: u16, h: u16) {
        let canvas = IRect::new(0, 0, self.doc.size.w as u32, self.doc.size.h as u32);
        let r = IRect::new(x as i32, y as i32, w as u32, h as u32).intersect(&canvas);
        if r.w == 0 || r.h == 0 || r == canvas {
            return;
        }
        let o = self.doc.origin();
        self.shape_draft = None; // endpoints reference the old dimensions
        self.crop_storage(IRect::new(r.x + o.x, r.y + o.y, r.w, r.h));
    }

    /// Bounding box of every non-transparent pixel on the canvas across all frames and layers, in
    /// canvas coordinates — what the Crop canvas page's "Trim to content" sets the rectangle to.
    /// Gutter content (pixels moved off-canvas) does not count: trimming is about what shows.
    /// `None` when the document is entirely transparent.
    pub fn content_bounds(&self) -> Option<IRect> {
        let o = self.doc.origin();
        let canvas = IRect::new(0, 0, self.doc.size.w as u32, self.doc.size.h as u32);
        let mut acc: Option<IRect> = None;
        for f in &self.doc.frames {
            for l in &f.layers {
                if let Some(b) = l.pixels.opaque_bounds() {
                    let b = IRect::new(b.x - o.x, b.y - o.y, b.w, b.h).intersect(&canvas);
                    if b.w == 0 || b.h == 0 {
                        continue;
                    }
                    acc = Some(match acc {
                        Some(a) => a.union(&b),
                        None => b,
                    });
                }
            }
        }
        acc
    }

    /// Bounding box of what one layer holds, in canvas coordinates: its own pixels, where they
    /// are stored, before any Effect (a Transform shows them somewhere else). It reaches into
    /// the gutter as negative or past-edge values. `None` for an empty layer or a bad index.
    /// Read-only: the shell frames a layer's content with it (the Transform box).
    pub fn layer_bounds(&self, frame: usize, layer: usize) -> Option<IRect> {
        let o = self.doc.origin();
        let b = self.doc.frames.get(frame)?.layers.get(layer)?.pixels.opaque_bounds()?;
        Some(IRect::new(b.x - o.x, b.y - o.y, b.w, b.h))
    }

    /// Shared crop: `bounds` is in **storage** coords. Shifts the whole old storage so the region's
    /// top-left lands at the new canvas top-left, keeping whatever surrounding gutter still fits.
    /// [SPEC §8]
    fn crop_storage(&mut self, bounds: IRect) {
        // A selection may reach into the off-canvas area, so it can be larger than any canvas.
        let Some(new_size) = self.canvas_size_ok("Crop", bounds.w as u16, bounds.h as u16) else { return };
        self.settle_open_edits(); // the rebuild invalidates an open stroke's snapshot [fuzz FZ-1]
        let old_origin = self.doc.origin();
        let new_margin = crate::document::Document::gutter_for(new_size);
        let new_storage = Size::new(new_size.w + 2 * new_margin.w, new_size.h + 2 * new_margin.h);
        let dx = new_margin.w as i32 - bounds.x;
        let dy = new_margin.h as i32 - bounds.y;
        self.make_room_for_rewrite(None);
        self.edit_doc("crop", |s| {
            rewrite_layers(s.doc.frames.iter_mut().flat_map(|f| &mut f.layers), |src| {
                src.shifted(new_storage.w as u32, new_storage.h as u32, dx, dy)
            });
            s.doc.set_canvas_size(new_size);
            // As `resize_canvas`: the new canvas origin is the crop's corner.
            s.shift_canvas_anchored(old_origin.x - bounds.x, old_origin.y - bounds.y);
            s.doc.selection = None; // crop consumes the selection; clearing rides this undo step
        });
    }

    /// Scale the whole image to `nw`×`nh` — the `ScaleImage(w, h[, clean])` verb behind ☰ → Canvas
    /// → Scale image… (ADR 0052). Unlike `resize_canvas`, which changes the canvas and leaves the
    /// pixels alone, this resamples **every layer of every frame** so the artwork fills the new
    /// canvas. One undo step; the selection is cleared (its mask is wrong-sized).
    ///
    /// The old canvas maps exactly onto the new one, and what is parked around it scales with it.
    /// Above 512 the off-canvas area no longer grows with the canvas (ADR 0092), so scaling up can
    /// push parked art past its edge; the artist is told.
    ///
    /// Sampling is nearest-neighbor with a pure-integer inverse map (destination pixel centers),
    /// so an integer upscale is exact block replication. With `clean`, an upscale (neither axis
    /// shrinks) samples the cleanEdge reconstruction at the Resize tool's line width instead;
    /// cleanEdge is not a minifier, so any shrinking axis falls back to nearest.
    pub fn scale_image(&mut self, nw: u16, nh: u16, clean: bool) {
        let Some(new_size) = self.canvas_size_ok("ScaleImage", nw, nh) else { return };
        let old = self.doc.size;
        if new_size == old {
            return;
        }
        self.settle_open_edits(); // the rebuild invalidates an open stroke's snapshot [fuzz FZ-1]
        self.shape_draft = None; // endpoints reference the old dimensions
        self.rotate_draft = None; // a transform draft holds positions in the old geometry
        self.scale_draft = None;
        let use_clean = clean && new_size.w >= old.w && new_size.h >= old.h;
        let width = self.settings.scale_clean_edge_width;
        let mut rasterized = 0;
        self.make_room_for_rewrite(None);
        let (mut cut, refusals) = (false, self.mem_refusal_state().0);
        self.edit_doc("scale image", |s| {
            rasterized = s.rasterize_all_live(); // a figure or text cannot be rescaled in place (ADR 0064)
            let (from, to) =
                (crate::document::Document::gutter_for(old), crate::document::Document::gutter_for(new_size));
            let st = Size::new(new_size.w + 2 * to.w, new_size.h + 2 * to.h);
            let (kx, ky) = (new_size.w as f32 / old.w as f32, new_size.h as f32 / old.h as f32);
            rewrite_layers(s.doc.frames.iter_mut().flat_map(|f| &mut f.layers), |src| {
                cut |= leaves(src, st, EdgeWrap::OFF, |x, y| {
                    ((x - from.w as f32) * kx + to.w as f32, (y - from.h as f32) * ky + to.h as f32)
                });
                scale_storage(src, old, new_size, use_clean, width)
            });
            s.doc.set_canvas_size(new_size);
            s.doc.selection = None; // the old mask is wrong-sized now; clearing rides this undo step
        });
        self.note_live_rasterized(rasterized);
        self.note_art_cut(cut, refusals);
    }

    // ---- layer / selection rotation (the Rotate tool — distinct from the whole-document `rotate`
    //      above, which is now reached from the timeline ☰ menu's "Rotate canvas") ----

    /// Rotate the active layer (or the selected pixels within it) by `quarter_turns` × 90° clockwise,
    /// about the layer/canvas center — or the selection's bounding-box center when pixels are
    /// selected. Content that would leave the canvas is clipped; lossless on a square canvas. When a
    /// selection drives it, the selection mask rotates with the pixels. One undo step.
    ///
    /// Implemented by lifting → rotating → committing through the same draft machinery the "Angle"
    /// mode uses, so the instant buttons, the live preview, and the commit all rotate identically.
    pub fn rotate_layer(&mut self, quarter_turns: u8) {
        let q = quarter_turns % 4;
        if q == 0 {
            return;
        }
        self.rotate_draft = None; // never stack on a half-open Angle draft
        self.rotate_draft_begin();
        if let Some(d) = self.rotate_draft.as_mut() {
            // On a Shape layer the draft holds the figure's own angle: the turn adds to it.
            d.angle = quarter_turn_mrad(q) as f32 / 1000.0 + d.live.as_ref().map_or(0.0, |l| l.base);
            self.rotate_draft_commit();
        }
    }

    /// Begin the Rotate tool's "Angle" draft: lift the active layer (or the selected pixels) so they
    /// can be previewed rotating non-destructively about the pivot. No-op if a draft is already open,
    /// the active layer isn't editable, or (no selection) the layer is empty (ADR 0079). The shell then drives `rotate_draft_set_angle` from the
    /// handle and finishes with `rotate_draft_commit`/`rotate_draft_cancel`.
    pub fn rotate_draft_begin(&mut self) {
        // Cross-guard: never open on top of ANY transform draft (the scale draft included) —
        // the shell cancels on tool switch, this keeps raw DSL streams safe too.
        if self.rotate_draft.is_some() || self.scale_draft.is_some() {
            return;
        }
        // A Shape or Line layer turns by its settings, not its pixels (ADR 0072).
        if let Some((live, pivot, handle)) = self.live_draft_target() {
            self.settle_open_edits();
            let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
            self.rotate_draft = Some(RotateDraft {
                fid: self.doc.active_frame().id,
                is_selection: false,
                frame_scope: false,
                sel_before: self.doc.selection.clone(),
                layers: Vec::new(),
                sw: cw,
                sh: ch,
                src_origin: Point::new(0, 0),
                src_mask: None,
                pivot,
                handle,
                angle: live.base,
                off: Point::new(0, 0),
                clean_edge: self.settings.clean_edge,
                clean_edge_width: self.settings.clean_edge_width,
                live: Some(live),
            });
            return;
        }
        if !self.active_writable() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let fid = self.doc.frames[fi].id;
        let lid = self.doc.frames[fi].active_layer().id;
        // Rotate over the whole storage about its center (= the canvas center for a centered gutter),
        // so the canvas rotates in place and the gutter rotates with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let sel_before = self.doc.selection.clone();

        // Selection present (and non-empty) → lift just the masked pixels, pivot on the bbox center.
        if let Some(sel) = self.selection_clone() {
            if let Some(bb) = sel.bounds() {
                let layer = &self.doc.frames[fi].active_layer().pixels;
                let mut src = RgbaBuffer::new(bb.w, bb.h);
                let mut src_mask = Mask::new(bb.w, bb.h);
                for j in 0..bb.h as i32 {
                    for i in 0..bb.w as i32 {
                        if sel.get(bb.x + i, bb.y + j) {
                            src.set(i, j, layer.get(bb.x + i, bb.y + j));
                            src_mask.set(i, j, true);
                        }
                    }
                }
                self.rotate_draft = Some(RotateDraft {
                    fid,
                    is_selection: true,
                    frame_scope: false,
                    sel_before,
                    layers: vec![RotateDraftLayer { lid, src }],
                    sw: bb.w as i32,
                    sh: bb.h as i32,
                    src_origin: Point::new(bb.x, bb.y),
                    src_mask: Some(src_mask),
                    pivot: PointF::new(bb.x as f32 + bb.w as f32 / 2.0, bb.y as f32 + bb.h as f32 / 2.0),
                    handle: bb,
                    angle: 0.0,
                    off: Point::new(0, 0),
                    clean_edge: self.settings.clean_edge,
                    clean_edge_width: self.settings.clean_edge_width,
                    live: None,
                });
                return;
            }
        }

        // No selection → lift the whole active layer, pivot on the center of what is drawn on
        // it (ADR 0070). An empty layer opens no draft: there is nothing to turn (ADR 0079).
        let src = self.doc.frames[fi].active_layer().pixels.clone();
        let bounds = src.opaque_bounds();
        if bounds.is_none() {
            return;
        }
        let (pivot, handle) = content_pivot(bounds, cw, ch);
        self.rotate_draft = Some(RotateDraft {
            fid,
            is_selection: false,
            frame_scope: false,
            sel_before,
            layers: vec![RotateDraftLayer { lid, src }],
            sw: cw,
            sh: ch,
            src_origin: Point::new(0, 0),
            src_mask: None,
            pivot,
            handle,
            angle: 0.0,
            off: Point::new(0, 0),
            clean_edge: self.settings.clean_edge,
            clean_edge_width: self.settings.clean_edge_width,
            live: None,
        });
    }

    /// Begin a frame-scope rotate draft: lift EVERY layer of the active frame so the whole frame
    /// can be previewed rotating non-destructively — the Rotate tool's "Angle" mode in Frame
    /// scope. The pivot is the center of the box around everything the lifted layers hold
    /// (hidden layers included: they turn too; ADR 0070). Matches `rotate_frame`'s quarter-turn policy: acts on
    /// everything (locks/visibility are not consulted) and ignores the selection, which commit
    /// clears. No-op if a draft is already open, or the lifted layers hold no pixels (ADR 0079).
    pub fn rotate_draft_begin_frame(&mut self) {
        if self.rotate_draft.is_some() || self.scale_draft.is_some() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let mut d = self.frame_rotate_draft(fi);
        let bounds = d.layers.iter().filter_map(|l| l.src.opaque_bounds()).reduce(|a, b| a.union(&b));
        // Live layers stay as they are (ADR 0064), and the artist is told.
        let live = self.doc.frames[fi].layers.iter().filter(|l| l.live.is_some()).count();
        self.note_live_skipped(live);
        if bounds.is_none() {
            return; // nothing to turn: no draft, as the Move tool's Frame mode (ADR 0079)
        }
        (d.pivot, d.handle) = content_pivot(bounds, d.sw, d.sh);
        self.rotate_draft = Some(d);
    }

    /// The frame-scope rotate draft of frame `fi` at angle 0: every layer lifted, pivot at the
    /// storage center, cleanEdge captured from the settings. Shared by `rotate_draft_begin_frame`
    /// (which then moves the pivot onto the frame's content, ADR 0070) and the batch verbs
    /// `RotateFrames` (ADR 0031) and `RotateLayers` (ADR 0033), which keep the storage center:
    /// a batch turns every member about the one point they all share, so an animation or a
    /// stack of layers stays in register.
    pub(super) fn frame_rotate_draft(&self, fi: usize) -> RotateDraft {
        let fid = self.doc.frames[fi].id;
        // Rotate over the whole storage about its center (= the canvas center for a centered gutter),
        // so the canvas rotates in place and the gutter rotates with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let layers = self.doc.frames[fi]
            .layers
            .iter()
            .filter(|l| l.live.is_none()) // nothing repaints a Live layer (ADR 0064)
            .map(|l| RotateDraftLayer { lid: l.id, src: l.pixels.clone() })
            .collect();
        RotateDraft {
            fid,
            is_selection: false,
            frame_scope: true,
            sel_before: self.doc.selection.clone(),
            layers,
            sw: cw,
            sh: ch,
            src_origin: Point::new(0, 0),
            src_mask: None,
            pivot: PointF::new(cw as f32 / 2.0, ch as f32 / 2.0),
            handle: IRect::new(0, 0, cw as u32, ch as u32),
            angle: 0.0,
            off: Point::new(0, 0),
            clean_edge: self.settings.clean_edge,
            clean_edge_width: self.settings.clean_edge_width,
            live: None,
        }
    }

    /// The Wrap in force for a Rotate or Resize draft (ADR 0057): read live, so the preview and
    /// the commit fold alike and Repeat folds under the mode in force when it runs.
    pub(super) fn transform_fold(&self) -> Fold {
        (self.doc.canvas_rect(), self.settings.edge_wrap)
    }

    /// Set the open rotate draft's angle (milliradians, clockwise — matching `SetShapeRotation`).
    /// No-op if no draft is open.
    pub fn rotate_draft_set_angle(&mut self, milliradians: i32) {
        if let Some(d) = self.rotate_draft.as_mut() {
            d.angle = milliradians as f32 / 1000.0;
        }
    }

    /// Nudge the open rotate draft by whole pixels (drag-to-move on the draft body). Relative,
    /// accumulating — the PasteMove convention. No-op if no draft is open.
    pub fn rotate_draft_move(&mut self, dx: i32, dy: i32) {
        if let Some(d) = self.rotate_draft.as_mut() {
            d.off = Point::new(d.off.x + dx, d.off.y + dy);
        }
    }

    /// Toggle cleanEdge resampling for the Rotate tool (see `crate::cleanedge`). Updates the
    /// sticky setting and any open rotate draft, so a pending Angle preview responds live —
    /// the same pattern as `rotate_draft_set_angle`.
    pub fn set_clean_edge(&mut self, on: bool) {
        self.settings.clean_edge = on;
        if let Some(d) = self.rotate_draft.as_mut() {
            d.clean_edge = on;
        }
    }

    /// Set cleanEdge's line width (thousandths, clamped to 0..=2000 = 0.0..=2.0 — the reference
    /// site's slider range; the sampler saturates the effective width to [0.45, 1.142] exactly
    /// like the upstream shader). Updates the sticky setting and any open rotate draft.
    pub fn set_clean_edge_width(&mut self, thousandths: i32) {
        let w = thousandths.clamp(0, 2000) as f32 / 1000.0;
        self.settings.clean_edge_width = w;
        if let Some(d) = self.rotate_draft.as_mut() {
            d.clean_edge_width = w;
        }
    }

    /// Commit the rotate draft into the document as one undo step (the selection mask rides along for
    /// a selection rotation). The ONLY path that makes the rotation permanent. A draft whose angle is
    /// effectively a no-op (0 / full turn) commits nothing.
    pub fn rotate_draft_commit(&mut self) {
        let d = match self.rotate_draft.take() {
            Some(d) => d,
            None => return,
        };
        if let Some(live) = &d.live {
            let mrad = ((d.angle - live.base) as f64 * 1000.0).round() as i64;
            let spec = live.spec.turned(mrad.rem_euclid(6283) as i32, d.off);
            let op = RepeatOp::Rotate {
                angle: d.angle - live.base,
                off: d.off,
                frame_scope: false,
                clean_edge: d.clean_edge,
                clean_edge_width: d.clean_edge_width,
            };
            self.live_draft_commit(d.fid, live.lid, spec, op);
            return;
        }
        let snapped = d.angle.rem_euclid(std::f32::consts::TAU);
        let no_turn = snapped < 1e-4 || (std::f32::consts::TAU - snapped) < 1e-4;
        if no_turn && d.off.x == 0 && d.off.y == 0 {
            return; // identity (no rotation, no move) → no document change, no undo step
        }
        let fi = match self.doc.frame_index_by_id(d.fid) {
            Some(fi) => fi,
            None => return,
        };
        // ADR 0017: the committed rotation (its resampling included) is the repeatable op —
        // covers the Angle commit AND the instant quarter-turns (`rotate_layer` routes here).
        self.arm_repeat(RepeatOp::Rotate {
            angle: d.angle,
            off: d.off,
            frame_scope: d.frame_scope,
            clean_edge: d.clean_edge,
            clean_edge_width: d.clean_edge_width,
        });
        // Rotate over the whole storage about its center (= the canvas center for a centered gutter),
        // so the canvas rotates in place and the gutter rotates with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let before = self.doc.frames[fi].clone();
        let fold = self.transform_fold();
        let rotated_mask = apply_rotation_to_frame(&d, &mut self.doc.frames[fi], cw, ch, fold);
        self.note_art_cut(rotation_cuts(&d, self.doc.storage(), fold.1), self.mem_refusal_state().0);
        if let Some(m) = rotated_mask {
            // The marquee follows the rotated pixels; rotated fully out of storage ⇒ empty ⇒ None.
            self.doc.selection = m.nonempty().map(Arc::new);
        } else if d.frame_scope {
            // Ambiguous across a whole frame; cleared like the quarter-turn `rotate_frame` (undo
            // restores it via `sel_before`).
            self.doc.selection = None;
        }
        let after = self.doc.frames[fi].clone();
        let tag = crate::history::Tag::new(crate::history::Op::Rotate, format!("deg:{}", super::det_degrees(d.angle)));
        self.doc.record_frame_content(d.fid, before, after, d.sel_before, tag);
    }

    /// Discard the rotate draft. The document was never touched while it was open, so this just drops
    /// the draft — no restore, no undo step. (Leaving the editor / a crash do the same implicitly.)
    pub fn rotate_draft_cancel(&mut self) {
        self.rotate_draft = None;
    }

    /// A clone of the active frame with the rotate draft applied, for the display preview — or `None`
    /// when no draft is open on the active frame. The document itself is never modified.
    pub(super) fn rotate_draft_preview_frame(&self) -> Option<Frame> {
        let d = self.rotate_draft.as_ref()?;
        let fi = self.doc.active_frame;
        if self.doc.frames[fi].id != d.fid {
            return None;
        }
        let mut frame = self.doc.frames[fi].clone();
        if let Some(live) = &d.live {
            let mrad = ((d.angle - live.base) as f64 * 1000.0).round() as i64;
            self.live_draft_show(&mut frame, live.lid, live.spec.turned(mrad.rem_euclid(6283) as i32, d.off));
            return Some(frame);
        }
        // Rotate over the whole storage about its center (= the canvas center for a centered gutter),
        // so the canvas rotates in place and the gutter rotates with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        apply_rotation_to_frame(d, &mut frame, cw, ch, self.transform_fold());
        Some(frame)
    }

    /// Wash the rotated footprint of an open draft with the soft "draft" tint (the preview frame
    /// already carries the rotated pixels at full color). Used by `draw_tool_preview`.
    pub(super) fn rotate_draft_wash_into(&self, buf: &mut RgbaBuffer, shown: &Frame) {
        let d = match self.rotate_draft.as_ref().filter(|d| d.fid == self.doc.active_frame().id) {
            Some(d) => d,
            None => return,
        };
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        // A whole layer is washed as the preview frame shows it, Effects included; a selection's
        // piece is resampled again, so the wash is the piece alone (see `wash_shown`).
        self.wash_shown(
            buf,
            shown,
            d.layers.iter().map(|entry| {
                let piece = d.is_selection.then(|| rotate_resample(d, &entry.src, cw, ch, self.transform_fold()).0);
                (entry.lid, piece)
            }),
        );
    }

    /// The rotated selection mask while a selection rotate draft is open (so the marquee follows the
    /// preview), else `None`. Used by `outline_mask`.
    pub(super) fn rotate_draft_outline(&self) -> Option<Mask> {
        let d = self.rotate_draft.as_ref().filter(|d| d.is_selection && d.fid == self.doc.active_frame().id)?;
        // Rotate over the whole storage about its center (= the canvas center for a centered gutter),
        // so the canvas rotates in place and the gutter rotates with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        // A selection draft lifts exactly one layer.
        let entry = d.layers.first()?;
        rotate_resample(d, &entry.src, cw, ch, self.transform_fold()).1
    }

    /// The box the open rotate draft turns about, in canvas coordinates (top-left + size): the
    /// selection's bounds, the bounds of the lifted content, or the whole storage when nothing is
    /// drawn — for the shell to size the rotate handle and know a draft is active.
    pub(super) fn rotate_draft_rect(&self) -> Option<IRect> {
        let d = self.rotate_draft.as_ref()?;
        let o = self.doc.origin();
        Some(IRect::new(d.handle.x - o.x, d.handle.y - o.y, d.handle.w, d.handle.h))
    }

    /// The open rotate draft's pivot in canvas **half pixels** (a box center is always a whole
    /// number of them), before the drag-to-move offset — for the shell to center the handle.
    pub(super) fn rotate_draft_pivot2(&self) -> Option<(i32, i32)> {
        let d = self.rotate_draft.as_ref()?;
        let o = self.doc.origin();
        Some((((d.pivot.x - o.x as f32) * 2.0).round() as i32, ((d.pivot.y - o.y as f32) * 2.0).round() as i32))
    }

    /// The rotate draft's current angle in milliradians, if one is open — for the shell's readout.
    pub(super) fn rotate_draft_angle_mrad(&self) -> Option<i32> {
        self.rotate_draft.as_ref().map(|d| (d.angle * 1000.0).round() as i32)
    }

    /// The rotate draft's whole-pixel move offset, if one is open — for the shell's overlay.
    pub(super) fn rotate_draft_offset(&self) -> Option<(i32, i32)> {
        self.rotate_draft.as_ref().map(|d| (d.off.x, d.off.y))
    }

    // ---- layer / selection / frame scaling (the Resize tool — engine verb "Scale" to avoid
    //      colliding with `ResizeCanvas`, which changes canvas dimensions, not content). The
    //      machinery is `RotateDraft`'s twin with X/Y scale factors instead of an angle. ----

    /// Begin the Resize tool's "Scale" draft: lift the active layer (or the selected pixels) so
    /// they can be previewed scaling non-destructively about the pivot. No-op if a transform
    /// draft is already open, the active layer isn't editable, or (no selection) the layer is
    /// empty (ADR 0079). The shell drives
    /// `scale_draft_set` from the corner handle / sliders and finishes with
    /// `scale_draft_commit`/`scale_draft_cancel`.
    pub fn scale_draft_begin(&mut self) {
        if self.scale_draft.is_some() || self.rotate_draft.is_some() {
            return;
        }
        // A Shape or Line layer is resized by its settings, not its pixels (ADR 0072).
        if let Some((live, pivot, handle)) = self.live_draft_target() {
            self.settle_open_edits();
            let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
            self.scale_draft = Some(ScaleDraft {
                fid: self.doc.active_frame().id,
                is_selection: false,
                frame_scope: false,
                sel_before: self.doc.selection.clone(),
                layers: Vec::new(),
                sw: cw,
                sh: ch,
                src_origin: Point::new(0, 0),
                src_mask: None,
                pivot,
                handle,
                scale_x: 1.0,
                scale_y: 1.0,
                off: Point::new(0, 0),
                clean_edge: self.settings.scale_clean_edge,
                clean_edge_width: self.settings.scale_clean_edge_width,
                live: Some(live),
            });
            return;
        }
        if !self.active_writable() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let fid = self.doc.frames[fi].id;
        let lid = self.doc.frames[fi].active_layer().id;
        // Scale over the whole storage about its center (= the canvas center for a centered
        // gutter), so the canvas scales in place and the gutter scales with it. [SPEC §8]
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let sel_before = self.doc.selection.clone();

        // Selection present (and non-empty) → lift just the masked pixels, pivot on the bbox center.
        if let Some(sel) = self.selection_clone() {
            if let Some(bb) = sel.bounds() {
                let layer = &self.doc.frames[fi].active_layer().pixels;
                let mut src = RgbaBuffer::new(bb.w, bb.h);
                let mut src_mask = Mask::new(bb.w, bb.h);
                for j in 0..bb.h as i32 {
                    for i in 0..bb.w as i32 {
                        if sel.get(bb.x + i, bb.y + j) {
                            src.set(i, j, layer.get(bb.x + i, bb.y + j));
                            src_mask.set(i, j, true);
                        }
                    }
                }
                self.scale_draft = Some(ScaleDraft {
                    fid,
                    is_selection: true,
                    frame_scope: false,
                    sel_before,
                    layers: vec![ScaleDraftLayer { lid, src }],
                    sw: bb.w as i32,
                    sh: bb.h as i32,
                    src_origin: Point::new(bb.x, bb.y),
                    src_mask: Some(src_mask),
                    pivot: PointF::new(bb.x as f32 + bb.w as f32 / 2.0, bb.y as f32 + bb.h as f32 / 2.0),
                    handle: bb,
                    scale_x: 1.0,
                    scale_y: 1.0,
                    off: Point::new(0, 0),
                    clean_edge: self.settings.scale_clean_edge,
                    clean_edge_width: self.settings.scale_clean_edge_width,
                    live: None,
                });
                return;
            }
        }

        // No selection → lift the whole active layer, pivot on the center of what is drawn on
        // it (ADR 0070). An empty layer opens no draft: there is nothing to scale (ADR 0079).
        let src = self.doc.frames[fi].active_layer().pixels.clone();
        let bounds = src.opaque_bounds();
        if bounds.is_none() {
            return;
        }
        let (pivot, handle) = content_pivot(bounds, cw, ch);
        self.scale_draft = Some(ScaleDraft {
            fid,
            is_selection: false,
            frame_scope: false,
            sel_before,
            layers: vec![ScaleDraftLayer { lid, src }],
            sw: cw,
            sh: ch,
            src_origin: Point::new(0, 0),
            src_mask: None,
            pivot,
            handle,
            scale_x: 1.0,
            scale_y: 1.0,
            off: Point::new(0, 0),
            clean_edge: self.settings.scale_clean_edge,
            clean_edge_width: self.settings.scale_clean_edge_width,
            live: None,
        });
    }

    /// Begin a frame-scope scale draft: lift EVERY layer of the active frame — the Resize tool's
    /// "Scale" mode in Frame scope. Matches the rotate draft's policy: acts on everything
    /// (locks/visibility not consulted), pivots on the center of the box around everything the
    /// lifted layers hold (ADR 0070), and ignores the selection, which commit clears. No-op if
    /// a transform draft is already open, or the lifted layers hold no pixels (ADR 0079).
    pub fn scale_draft_begin_frame(&mut self) {
        if self.scale_draft.is_some() || self.rotate_draft.is_some() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let fid = self.doc.frames[fi].id;
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let layers = self.doc.frames[fi]
            .layers
            .iter()
            .filter(|l| l.live.is_none()) // nothing repaints a Live layer (ADR 0064)
            .map(|l| ScaleDraftLayer { lid: l.id, src: l.pixels.clone() })
            .collect::<Vec<_>>();
        let bounds = layers.iter().filter_map(|l| l.src.opaque_bounds()).reduce(|a, b| a.union(&b));
        let live = self.doc.frames[fi].layers.iter().filter(|l| l.live.is_some()).count();
        self.note_live_skipped(live);
        if bounds.is_none() {
            return; // nothing to scale: no draft, as the Move tool's Frame mode (ADR 0079)
        }
        let (pivot, handle) = content_pivot(bounds, cw, ch);
        self.scale_draft = Some(ScaleDraft {
            fid,
            is_selection: false,
            frame_scope: true,
            sel_before: self.doc.selection.clone(),
            layers,
            sw: cw,
            sh: ch,
            src_origin: Point::new(0, 0),
            src_mask: None,
            pivot,
            handle,
            scale_x: 1.0,
            scale_y: 1.0,
            off: Point::new(0, 0),
            clean_edge: self.settings.scale_clean_edge,
            clean_edge_width: self.settings.scale_clean_edge_width,
            live: None,
        });
    }

    /// Set the open scale draft's X/Y factors (thousandths, clamped to 100..=8000 = 0.1×..=8×).
    /// 1000 = identity. No-op if no draft is open.
    pub fn scale_draft_set(&mut self, sx_milli: i32, sy_milli: i32) {
        if let Some(d) = self.scale_draft.as_mut() {
            d.scale_x = sx_milli.clamp(100, 8000) as f32 / 1000.0;
            d.scale_y = sy_milli.clamp(100, 8000) as f32 / 1000.0;
        }
    }

    /// Nudge the open scale draft by whole pixels (drag-to-move on the draft body). Relative,
    /// accumulating — the PasteMove convention. No-op if no draft is open.
    pub fn scale_draft_move(&mut self, dx: i32, dy: i32) {
        if let Some(d) = self.scale_draft.as_mut() {
            d.off = Point::new(d.off.x + dx, d.off.y + dy);
        }
    }

    /// Toggle cleanEdge resampling for the Resize tool — independent from the Rotate tool's
    /// toggle. Updates the sticky setting and any open scale draft (live preview). The sampler
    /// only honors it when upscaling (both factors ≥ 1); downscaling is always nearest-neighbor.
    pub fn set_scale_clean_edge(&mut self, on: bool) {
        self.settings.scale_clean_edge = on;
        if let Some(d) = self.scale_draft.as_mut() {
            d.clean_edge = on;
        }
    }

    /// Set the Resize tool's cleanEdge line width (thousandths, clamped 0..=2000 = 0.0..=2.0;
    /// the sampler saturates the effective width to [0.45, 1.142] like the upstream shader).
    /// Independent from the Rotate tool's width. Updates the setting and any open scale draft.
    pub fn set_scale_clean_edge_width(&mut self, thousandths: i32) {
        let w = thousandths.clamp(0, 2000) as f32 / 1000.0;
        self.settings.scale_clean_edge_width = w;
        if let Some(d) = self.scale_draft.as_mut() {
            d.clean_edge_width = w;
        }
    }

    /// Commit the scale draft into the document as one undo step (the selection mask rides along
    /// for a selection scale). The ONLY path that makes the scale permanent. An identity draft
    /// (both factors 1.0) commits nothing.
    pub fn scale_draft_commit(&mut self) {
        let d = match self.scale_draft.take() {
            Some(d) => d,
            None => return,
        };
        if d.scale_x == 1.0 && d.scale_y == 1.0 && d.off.x == 0 && d.off.y == 0 {
            return; // identity (no scale, no move) → no document change, no undo step
        }
        if let Some(live) = &d.live {
            let (sx, sy) = ((d.scale_x * 1000.0).round() as i32, (d.scale_y * 1000.0).round() as i32);
            let op = RepeatOp::Scale {
                sx: d.scale_x,
                sy: d.scale_y,
                off: d.off,
                frame_scope: false,
                clean_edge: d.clean_edge,
                clean_edge_width: d.clean_edge_width,
            };
            self.live_draft_commit(d.fid, live.lid, live.spec.resized(sx, sy, d.off), op);
            return;
        }
        let fi = match self.doc.frame_index_by_id(d.fid) {
            Some(fi) => fi,
            None => return,
        };
        // ADR 0017: the committed scale is the repeatable op — covers the Resize-draft commit AND
        // the instant `scale_layer` (which routes here).
        self.arm_repeat(RepeatOp::Scale {
            sx: d.scale_x,
            sy: d.scale_y,
            off: d.off,
            frame_scope: d.frame_scope,
            clean_edge: d.clean_edge,
            clean_edge_width: d.clean_edge_width,
        });
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        let before = self.doc.frames[fi].clone();
        let fold = self.transform_fold();
        let scaled_mask = apply_scale_to_frame(&d, &mut self.doc.frames[fi], cw, ch, fold);
        self.note_art_cut(scale_cuts(&d, self.doc.storage(), fold.1), self.mem_refusal_state().0);
        if let Some(m) = scaled_mask {
            // The marquee follows the scaled pixels; shrunk to nothing ⇒ empty ⇒ None.
            self.doc.selection = m.nonempty().map(Arc::new);
        } else if d.frame_scope {
            // Ambiguous across a whole frame; cleared like the rotate draft (undo restores it).
            self.doc.selection = None;
        }
        let after = self.doc.frames[fi].clone();
        let tag = crate::history::Tag::new(
            crate::history::Op::Scale,
            format!("scale:{},{}", (d.scale_x * 1000.0).round() as i32, (d.scale_y * 1000.0).round() as i32),
        );
        self.doc.record_frame_content(d.fid, before, after, d.sel_before, tag);
    }

    /// Discard the scale draft. The document was never touched while it was open.
    pub fn scale_draft_cancel(&mut self) {
        self.scale_draft = None;
    }

    /// Scale the active layer (or selection) by fixed factors through the draft machinery —
    /// the row-1 ½×/2× preset buttons. Identity is a no-op (no undo step). One undo step.
    pub fn scale_layer(&mut self, sx_milli: i32, sy_milli: i32) {
        if sx_milli == 1000 && sy_milli == 1000 {
            return;
        }
        self.scale_draft = None; // never stack on a half-open Scale draft
        self.scale_draft_begin();
        if self.scale_draft.is_some() {
            self.scale_draft_set(sx_milli, sy_milli);
            self.scale_draft_commit();
        }
    }

    /// `scale_layer`'s Frame-scope twin: scale every layer of the active frame.
    pub fn scale_frame(&mut self, sx_milli: i32, sy_milli: i32) {
        if sx_milli == 1000 && sy_milli == 1000 {
            return;
        }
        self.scale_draft = None;
        self.scale_draft_begin_frame();
        if self.scale_draft.is_some() {
            self.scale_draft_set(sx_milli, sy_milli);
            self.scale_draft_commit();
        }
    }

    /// A clone of the active frame with the scale draft applied, for the display preview — or
    /// `None` when no draft is open on the active frame. The document itself is never modified.
    pub(super) fn scale_draft_preview_frame(&self) -> Option<Frame> {
        let d = self.scale_draft.as_ref()?;
        let fi = self.doc.active_frame;
        if self.doc.frames[fi].id != d.fid {
            return None;
        }
        let mut frame = self.doc.frames[fi].clone();
        if let Some(live) = &d.live {
            let (sx, sy) = ((d.scale_x * 1000.0).round() as i32, (d.scale_y * 1000.0).round() as i32);
            self.live_draft_show(&mut frame, live.lid, live.spec.resized(sx, sy, d.off));
            return Some(frame);
        }
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        apply_scale_to_frame(d, &mut frame, cw, ch, self.transform_fold());
        Some(frame)
    }

    /// Wash the scaled footprint of an open draft with the soft "draft" tint (the preview frame
    /// already carries the scaled pixels at full color). Used by `draw_tool_preview`.
    pub(super) fn scale_draft_wash_into(&self, buf: &mut RgbaBuffer, shown: &Frame) {
        let d = match self.scale_draft.as_ref().filter(|d| d.fid == self.doc.active_frame().id) {
            Some(d) => d,
            None => return,
        };
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        // As the rotate draft's wash: a whole layer as shown, a selection's piece alone.
        self.wash_shown(
            buf,
            shown,
            d.layers.iter().map(|entry| {
                let piece = d.is_selection.then(|| scale_resample(d, &entry.src, cw, ch, self.transform_fold()).0);
                (entry.lid, piece)
            }),
        );
    }

    /// The scaled selection mask while a selection scale draft is open (so the marquee follows
    /// the preview), else `None`. Used by `outline_mask`.
    pub(super) fn scale_draft_outline(&self) -> Option<Mask> {
        let d = self.scale_draft.as_ref().filter(|d| d.is_selection && d.fid == self.doc.active_frame().id)?;
        let (cw, ch) = { let s = self.doc.storage(); (s.w as i32, s.h as i32) };
        // A selection draft lifts exactly one layer.
        let entry = d.layers.first()?;
        scale_resample(d, &entry.src, cw, ch, self.transform_fold()).1
    }

    /// The scale draft's pre-scale region (top-left + size), if one is open — for the shell to
    /// place the corner handle and know a draft is active.
    pub(super) fn scale_draft_rect(&self) -> Option<IRect> {
        let d = self.scale_draft.as_ref()?;
        let o = self.doc.origin();
        Some(IRect::new(d.handle.x - o.x, d.handle.y - o.y, d.handle.w, d.handle.h))
    }

    /// The open scale draft's pivot in canvas **half pixels**, before the drag-to-move offset —
    /// for the shell to center the outline (`rotate_draft_pivot2`'s twin).
    pub(super) fn scale_draft_pivot2(&self) -> Option<(i32, i32)> {
        let d = self.scale_draft.as_ref()?;
        let o = self.doc.origin();
        Some((((d.pivot.x - o.x as f32) * 2.0).round() as i32, ((d.pivot.y - o.y as f32) * 2.0).round() as i32))
    }

    /// The scale draft's current X/Y factors in thousandths, if one is open — for the shell.
    pub(super) fn scale_draft_factors_milli(&self) -> Option<(i32, i32)> {
        self.scale_draft
            .as_ref()
            .map(|d| ((d.scale_x * 1000.0).round() as i32, (d.scale_y * 1000.0).round() as i32))
    }

    /// The scale draft's whole-pixel move offset, if one is open — for the shell's overlay.
    pub(super) fn scale_draft_offset(&self) -> Option<(i32, i32)> {
        self.scale_draft.as_ref().map(|d| (d.off.x, d.off.y))
    }

    // ---- Rotate and Resize on a Shape, Line, or Gradient layer (ADR 0072, 0074): the draft
    //      changes the layer's settings, and it is drawn afresh; no pixel is resampled. ----

    /// The active layer as the target of such a draft: its settings, the pivot (its
    /// [`center2`](crate::live::Live::center2), in storage coordinates), and the box around its
    /// two ends for the shell's handle. `None` unless the layer is one the engine draws (Shape,
    /// Line, Gradient, Curve) that may change (visible, not locked) and nothing is selected: a selection on a Live layer is
    /// pixels, and those stay refused.
    fn live_draft_target(&self) -> Option<(super::LiveDraft, PointF, IRect)> {
        let l = self.doc.active_frame().active_layer();
        let has_sel = self.doc.selection.as_ref().and_then(|s| s.bounds()).is_some();
        if !l.visible || l.locked || has_sel {
            return None;
        }
        let spec = l.live.as_ref()?;
        let (a, b) = spec.ends()?;
        let o = self.doc.origin();
        let (c2x, c2y) = spec.center2()?;
        let pivot = PointF::new(o.x as f32 + c2x as f32 / 2.0, o.y as f32 + c2y as f32 / 2.0);
        let handle = IRect::new(o.x + a.x.min(b.x), o.y + a.y.min(b.y), (a.x - b.x).unsigned_abs() + 1, (a.y - b.y).unsigned_abs() + 1);
        // A Line or a gradient has no angle of its own: its draft opens at zero.
        let base = spec.own_angle();
        Some((super::LiveDraft { lid: l.id, spec: spec.clone(), base }, pivot, handle))
    }

    /// Draw layer `lid` of the preview `frame` from `spec`.
    fn live_draft_show(&self, frame: &mut Frame, lid: u32, spec: crate::live::Live) {
        if let Some(li) = frame.layer_index_by_id(lid) {
            frame.layers[li].live = Some(spec);
            frame.layers[li].render_live(self.doc.canvas_rect());
        }
    }

    /// Write a rotate or scale draft's result to its Shape or Line layer: one undo step, and
    /// `op` armed for Repeat. Nothing when the layer is gone, was locked meanwhile, or already
    /// holds exactly that figure.
    fn live_draft_commit(&mut self, fid: u32, lid: u32, spec: crate::live::Live, op: RepeatOp) {
        let f = self.doc.active_frame();
        if f.id != fid {
            return;
        }
        let Some(li) = f.layer_index_by_id(lid) else { return };
        if f.layers[li].locked {
            self.refuse("the layer is locked, unlock it to change it");
            return;
        }
        let live = spec.canonical();
        if f.layers[li].live.as_ref() == Some(&live) {
            return;
        }
        self.arm_repeat(op);
        let canvas = self.doc.canvas_rect();
        self.edit_frame(|s| {
            let l = &mut s.doc.active_frame_mut().layers[li];
            l.live = Some(live);
            l.render_live(canvas);
        });
    }
}

/// The pivot and handle box of a whole-layer or whole-frame rotate or scale draft (ADR 0070): the
/// geometric center of `bounds`, the box around the lifted non-transparent pixels (alpha 1
/// counts), in storage coordinates. The geometric center, not a "center pixel": a box of even
/// width has none, and the geometric center is what makes art that fills the canvas turn about
/// the canvas center exactly as it always did. With nothing drawn, the storage center (no caller
/// passes that since ADR 0079: an empty target opens no draft).
fn content_pivot(bounds: Option<IRect>, cw: i32, ch: i32) -> (PointF, IRect) {
    match bounds {
        Some(b) => (PointF::new(b.x as f32 + b.w as f32 / 2.0, b.y as f32 + b.h as f32 / 2.0), b),
        None => (PointF::new(cw as f32 / 2.0, ch as f32 / 2.0), IRect::new(0, 0, cw as u32, ch as u32)),
    }
}

/// The part of a lifted source a resample has to visit, as `(x, y, w, h)` in storage coordinates.
/// A masked source keeps its whole region, because the mask turns with it. Without one only pixels
/// count, so the rest of the storage (nine canvases) is left out; the margin covers the cells
/// cleanEdge colors just outside the content, and float rounding at the edge. `None`: no pixels.
fn resample_region(src: &RgbaBuffer, masked: bool, origin: Point, sw: i32, sh: i32) -> Option<(f32, f32, f32, f32)> {
    if masked {
        return Some((origin.x as f32, origin.y as f32, sw as f32, sh as f32));
    }
    const MARGIN: i32 = 3;
    let b = src.opaque_bounds()?;
    Some((
        (origin.x + b.x - MARGIN) as f32,
        (origin.y + b.y - MARGIN) as f32,
        (b.w as i32 + 2 * MARGIN) as f32,
        (b.h as i32 + 2 * MARGIN) as f32,
    ))
}

/// Whether a placement cuts art off: some visible pixel of `src` lands, by the map `to` of its
/// center, outside a storage plane of size `st`. An axis that wraps loses nothing. Looks at the
/// pixels only when the box around them reaches out.
pub(super) fn leaves(src: &RgbaBuffer, st: Size, wrap: EdgeWrap, to: impl Fn(f32, f32) -> (f32, f32)) -> bool {
    let out = |x: f32, y: f32| {
        (!wrap.x && (x < 0.0 || x >= st.w as f32)) || (!wrap.y && (y < 0.0 || y >= st.h as f32))
    };
    let Some(b) = src.opaque_bounds() else { return false };
    let (x0, y0) = (b.x as f32 + 0.5, b.y as f32 + 0.5);
    let (x1, y1) = (b.right() as f32 - 0.5, b.bottom() as f32 - 0.5);
    if ![(x0, y0), (x1, y0), (x0, y1), (x1, y1)].iter().any(|&(x, y)| {
        let (x, y) = to(x, y);
        out(x, y)
    }) {
        return false; // the maps are affine: the corners inside means all of it is
    }
    let mut cut = false;
    src.for_each_opaque(|x, y, _| {
        if !cut {
            let (x, y) = to(x as f32 + 0.5, y as f32 + 0.5);
            cut = out(x, y);
        }
    });
    cut
}

/// [`leaves`] for every layer a rotate draft holds.
pub(super) fn rotation_cuts(d: &RotateDraft, st: Size, wrap: EdgeWrap) -> bool {
    let (sin, cos) = (d.angle.sin(), d.angle.cos());
    d.layers.iter().any(|l| {
        leaves(&l.src, st, wrap, |x, y| {
            let (dx, dy) = (x + d.src_origin.x as f32 - d.pivot.x, y + d.src_origin.y as f32 - d.pivot.y);
            (d.pivot.x + cos * dx - sin * dy + d.off.x as f32, d.pivot.y + sin * dx + cos * dy + d.off.y as f32)
        })
    })
}

/// [`leaves`] for every layer a scale draft holds.
fn scale_cuts(d: &ScaleDraft, st: Size, wrap: EdgeWrap) -> bool {
    d.layers.iter().any(|l| {
        leaves(&l.src, st, wrap, |x, y| {
            (
                d.pivot.x + (x + d.src_origin.x as f32 - d.pivot.x) * d.scale_x + d.off.x as f32,
                d.pivot.y + (y + d.src_origin.y as f32 - d.pivot.y) * d.scale_y + d.off.y as f32,
            )
        })
    })
}

/// Put the result of a whole-layer transform in place of the layer's pixels, or of a selection's
/// transform over what the lift left behind.
fn place_resampled(buf: &mut RgbaBuffer, out: RgbaBuffer, lifted: Option<&Mask>) {
    let Some(m) = lifted else {
        *buf = out;
        return;
    };
    if let Some(b) = m.bounds() {
        for y in b.y..b.bottom() {
            for x in b.x..b.right() {
                if m.get(x, y) {
                    buf.set(x, y, Rgba8::TRANSPARENT);
                }
            }
        }
    }
    // Alpha-over, so it composites onto any pixels left behind.
    if let Some(b) = out.opaque_bounds() {
        for y in b.y..b.bottom() {
            for x in b.x..b.right() {
                buf.blend_over(x, y, out.get(x, y));
            }
        }
    }
}

/// Wrap for the Rotate and Resize drafts (ADR 0057): the canvas rect (storage coordinates) and
/// the axes to fold around it. See [`fold_placed`].
pub(super) type Fold = (IRect, EdgeWrap);

/// The placed pixels and region mask of a rotate or scale resample, with whatever landed past a
/// wrapping edge of the canvas folded back in at the opposite one (Wrap, ADR 0057) instead of
/// parked in the gutter. Identity with Wrap off. Where folded content laps itself the later
/// pixel (row-major) wins, the Move tool's rule.
fn fold_placed(out: RgbaBuffer, mask: Option<Mask>, (canvas, wrap): Fold) -> (RgbaBuffer, Option<Mask>) {
    if !wrap.any() {
        return (out, mask);
    }
    let mut folded = RgbaBuffer::new(out.width(), out.height());
    folded.blit_wrapped(&out, 0, 0, canvas, wrap);
    (folded, mask.map(|m| m.translated_wrapped(0, 0, canvas, wrap)))
}

/// Rotation of one lifted source `src` (a `sw`×`sh` region whose pixel (0,0) sits at
/// `src_origin` in canvas coords; optionally masked by `src_mask`) by `angle` radians clockwise
/// about `pivot`, into a `cw`×`ch` canvas-sized buffer, clipped to the canvas. Samples
/// nearest-neighbor, or the cleanEdge reconstruction when the draft's toggle is on (same
/// inverse mapping — cleanEdge only changes which neighborhood color a sample point takes).
/// Returns the placed pixels and, for a masked source, a 1-bit mask of where they landed. Integer-exact and
/// deterministic: at multiples of 90° on a square region it reproduces the lossless
/// quarter-turn (the snap below makes that exact for both sampling modes).
fn rotate_resample(d: &RotateDraft, src: &RgbaBuffer, cw: i32, ch: i32, fold: Fold) -> (RgbaBuffer, Option<Mask>) {
    let (sw, sh, src_origin, src_mask, pivot, angle) =
        (d.sw, d.sh, d.src_origin, d.src_mask.as_ref(), d.pivot, d.angle);
    // Whole-pixel drag-to-move offset, applied AFTER the rotation (integer, so it never
    // disturbs the identity/quarter-turn exactness — it only shifts which cell receives what).
    let (offx, offy) = (d.off.x as f32, d.off.y as f32);
    let mut out_mask = src_mask.map(|_| Mask::new(cw as u32, ch as u32));
    let Some((rx, ry, rw, rh)) = resample_region(src, src_mask.is_some(), src_origin, sw, sh) else {
        return (RgbaBuffer::new(cw as u32, ch as u32), out_mask);
    };
    // Quarter-turn snap: quarter turns arrive as rounded milliradians (1570/1571, 3141/3142, …),
    // never exact multiples of π/2, so cos/sin carry ~1e-4 of drift that walks sample points off
    // pixel centers on large canvases. Snapping inside a ±2 mrad window makes 90° multiples
    // literally exact — for NN (which only relied on floor absorbing the drift) and for
    // cleanEdge (whose identity margin at minimum line width is thinner than that drift).
    let quarter = (angle / std::f32::consts::FRAC_PI_2).round();
    let (cos, sin) = if (angle - quarter * std::f32::consts::FRAC_PI_2).abs() < 2e-3 {
        match (quarter as i32).rem_euclid(4) {
            0 => (1.0, 0.0),
            1 => (0.0, 1.0),
            2 => (-1.0, 0.0),
            _ => (0.0, -1.0),
        }
    } else {
        (angle.cos(), angle.sin())
    };

    // Destination scan window = the canvas-clipped bounding box of the rotated source corners, so we
    // touch only pixels that can possibly receive content.
    let fwd = |px: f32, py: f32| {
        let (dx, dy) = (px - pivot.x, py - pivot.y);
        (pivot.x + cos * dx - sin * dy + offx, pivot.y + sin * dx + cos * dy + offy)
    };
    let (mut minx, mut miny, mut maxx, mut maxy) = (f32::MAX, f32::MAX, f32::MIN, f32::MIN);
    for (px, py) in [(rx, ry), (rx + rw, ry), (rx, ry + rh), (rx + rw, ry + rh)] {
        let (fx, fy) = fwd(px, py);
        minx = minx.min(fx);
        miny = miny.min(fy);
        maxx = maxx.max(fx);
        maxy = maxy.max(fy);
    }
    let x0 = (minx.floor() as i32).max(0);
    let y0 = (miny.floor() as i32).max(0);
    let x1 = (maxx.ceil() as i32).min(cw);
    let y1 = (maxy.ceil() as i32).min(ch);

    let window = IRect::new(x0, y0, (x1 - x0).max(0) as u32, (y1 - y0).max(0) as u32);
    let out = RgbaBuffer::from_fn(cw as u32, ch as u32, window, |dx, dy| {
        // Inverse-rotate the destination pixel center back into source space (undo the move
        // offset first, then R(-angle)).
        let (ddx, ddy) = (dx as f32 + 0.5 - offx - pivot.x, dy as f32 + 0.5 - offy - pivot.y);
        let sxf = pivot.x + cos * ddx + sin * ddy;
        let syf = pivot.y - sin * ddx + cos * ddy;
        let lx = floor_i32(sxf - src_origin.x as f32);
        let ly = floor_i32(syf - src_origin.y as f32);
        if lx < 0 || ly < 0 || lx >= sw || ly >= sh {
            return Rgba8::TRANSPARENT;
        }
        // The mask follows the rotated *region* (every masked source cell), independent of pixel
        // opacity — so a selection's marquee rotates as a whole, not just its opaque pixels.
        if let Some(m) = src_mask {
            if !m.get(lx, ly) {
                return Rgba8::TRANSPARENT;
            }
        }
        if let Some(m) = out_mask.as_mut() {
            m.set(dx, dy, true);
        }
        // The pixel buffer only carries opaque content (transparent source leaves a hole).
        if d.clean_edge {
            // cleanEdge: sample the edge-aware reconstruction at the continuous source
            // point (it reduces to the same cell as NN wherever no edge slice fires).
            crate::cleanedge::sample(
                src,
                sxf - src_origin.x as f32,
                syf - src_origin.y as f32,
                d.clean_edge_width,
            )
        } else {
            src.get(lx, ly)
        }
    });
    fold_placed(out, out_mask, fold)
}

/// Replace the pixels of every layer with `f` of them. Layers that share pixels, as the copies of a
/// duplicated frame do, share the result: a flip of a thousand held frames is one flip, and makes
/// one picture instead of a thousand before the memory budget can look (ADR 0092).
pub(super) fn rewrite_layers<'a>(
    layers: impl Iterator<Item = &'a mut crate::document::Layer>,
    mut f: impl FnMut(&RgbaBuffer) -> RgbaBuffer,
) {
    // By tile table. The old pixels are kept too, so that no address is used twice.
    let mut done: std::collections::HashMap<*const (), (RgbaBuffer, RgbaBuffer)> = Default::default();
    for l in layers {
        let (_, new) = done.entry(l.pixels.table_ptr()).or_insert_with(|| (l.pixels.clone(), f(&l.pixels)));
        l.pixels = new.clone();
    }
}

/// [`flip_storage`] into a new buffer.
pub(super) fn flipped(src: &RgbaBuffer, w: i32, h: i32, horizontal: bool) -> RgbaBuffer {
    let mut out = src.clone();
    flip_storage(&mut out, w, h, horizontal);
    out
}

/// Mirror a storage-sized layer buffer in place across the X axis (`horizontal`) or the Y axis:
/// the loop `flip_document` / `flip_frame` always ran, shared with the frame-set `FlipFramesH/V`
/// (ADR 0031) so a batch flip is byte-identical to the single verb.
pub(super) fn flip_storage(buf: &mut RgbaBuffer, w: i32, h: i32, horizontal: bool) {
    let Some(b) = buf.opaque_bounds() else {
        buf.clear();
        return;
    };
    let window = if horizontal {
        IRect::new(w - b.right(), b.y, b.w, b.h)
    } else {
        IRect::new(b.x, h - b.bottom(), b.w, b.h)
    };
    let src = buf.clone();
    *buf = RgbaBuffer::from_fn(w as u32, h as u32, window, |x, y| {
        if horizontal {
            src.get(w - 1 - x, y)
        } else {
            src.get(x, h - 1 - y)
        }
    });
}

/// Resample one storage-sized layer buffer for `scale_image`.
/// Only the destination window that the source's opaque bounds can reach is visited, so a sparse
/// layer stays cheap and its untouched tiles stay unallocated.
///
/// `old` and `new` are **canvas** sizes: the old canvas maps exactly onto the new one, about the two
/// canvas origins, and what is parked around it follows at the same ratio as far as it fits.
fn scale_storage(src: &RgbaBuffer, old: Size, new: Size, clean: bool, clean_width: f32) -> RgbaBuffer {
    let (old_gutter, new_gutter) =
        (crate::document::Document::gutter_for(old), crate::document::Document::gutter_for(new));
    let (gx, gy) = (old_gutter.w as i64, old_gutter.h as i64);
    let (hx, hy) = (new_gutter.w as i64, new_gutter.h as i64);
    let (sw, sh) = (new.w as u32 + 2 * new_gutter.w as u32, new.h as u32 + 2 * new_gutter.h as u32);
    let b = match src.opaque_bounds() {
        Some(b) => b,
        None => return RgbaBuffer::new(sw, sh),
    };
    let (ow, oh, nw, nh) = (old.w as i64, old.h as i64, new.w as i64, new.h as i64);
    // cleanEdge reads a small neighborhood, so its slices can color cells just outside the
    // opaque bounds: widen the window by two source pixels on each side for it.
    let pad: i64 = if clean { 2 } else { 0 };
    let left = hx + ((b.x as i64 - gx - pad) * nw).div_euclid(ow);
    let top = hy + ((b.y as i64 - gy - pad) * nh).div_euclid(oh);
    let right = hx + ((b.right() as i64 - gx + pad) * nw + ow - 1).div_euclid(ow);
    let bottom = hy + ((b.bottom() as i64 - gy + pad) * nh + oh - 1).div_euclid(oh);
    let window = IRect::new(left as i32, top as i32, (right - left) as u32, (bottom - top) as u32);
    // With a full canvas parked on each side before and after, storage maps onto storage by the
    // same ratio, and the float sample points are taken that way: it is how every drawing up to
    // 512 has been scaled.
    let whole = (gx, gy, hx, hy) == (ow, oh, nw, nh);
    RgbaBuffer::from_fn(sw, sh, window, |dx, dy| {
        if clean {
            // The destination pixel center in continuous source space. Plain IEEE mul/div
            // (no transcendentals), so it is the same on every platform.
            let (sx, sy) = if whole {
                (
                    (dx as f32 + 0.5) * (3 * ow) as f32 / (3 * nw) as f32,
                    (dy as f32 + 0.5) * (3 * oh) as f32 / (3 * nh) as f32,
                )
            } else {
                (
                    (dx as f32 + 0.5 - hx as f32) * ow as f32 / nw as f32 + gx as f32,
                    (dy as f32 + 0.5 - hy as f32) * oh as f32 / nh as f32 + gy as f32,
                )
            };
            crate::cleanedge::sample(src, sx, sy, clean_width)
        } else {
            // floor((d + 0.5) * old / new) from the canvas origin, in integers.
            let sx = gx + ((2 * (dx as i64 - hx) + 1) * ow).div_euclid(2 * nw);
            let sy = gy + ((2 * (dy as i64 - hy) + 1) * oh).div_euclid(2 * nh);
            src.get(sx as i32, sy as i32)
        }
    })
}

/// The rotate draft's angle for `q` quarter turns, in the milliradians `rotate_draft_set_angle`
/// takes — one conversion for the instant Rotate buttons and the frame-set `RotateFrames`.
pub(super) fn quarter_turn_mrad(q: u8) -> i32 {
    (q as f32 * std::f32::consts::FRAC_PI_2 * 1000.0).round() as i32
}

/// Apply a rotate draft to `frame`: for each lifted layer, clear the origin pixels (the selected
/// pixels, or the whole layer) and blit the resampled, rotated content alpha-over. Shared by the
/// display preview (on a throwaway clone), `rotate_draft_commit` (on the real frame), and the
/// frame-set `RotateFrames` so all render identically. Returns the rotated selection mask for a
/// selection rotation, else `None`.
pub(super) fn apply_rotation_to_frame(d: &RotateDraft, frame: &mut Frame, cw: i32, ch: i32, fold: Fold) -> Option<Mask> {
    let mut rotated_mask = None;
    for entry in &d.layers {
        let li = match frame.layer_index_by_id(entry.lid) {
            Some(i) => i,
            None => continue,
        };
        let (out, out_mask) = rotate_resample(d, &entry.src, cw, ch, fold);
        let lifted = if d.is_selection { d.sel_before.as_deref() } else { None };
        place_resampled(&mut frame.layers[li].pixels, out, lifted);
        if d.is_selection {
            rotated_mask = out_mask;
        }
    }
    rotated_mask
}

/// Scaling of one lifted source `src` (a `sw`×`sh` region whose pixel (0,0) sits at
/// `src_origin` in canvas coords; optionally masked by `src_mask`) by the draft's X/Y factors
/// about `pivot`, into a `cw`×`ch` canvas-sized buffer, clipped to the canvas. Samples
/// nearest-neighbor, or the cleanEdge reconstruction when the draft's toggle is on AND both
/// factors upscale (≥ 1, not both exactly 1) — cleanEdge is a reconstruction sampler, not a
/// minifier, so any shrinking axis forces plain NN. Factors are milli-exact (1000 → 1.0,
/// 2000 → 2.0 with zero float drift), so identity and integer scales are integer-exact: 1× is
/// the identity and 2× NN is exact 2×2 block replication. Returns the placed pixels and, for a
/// masked source, a 1-bit region mask (`rotate_resample`'s twin).
fn scale_resample(d: &ScaleDraft, src: &RgbaBuffer, cw: i32, ch: i32, fold: Fold) -> (RgbaBuffer, Option<Mask>) {
    let (sw, sh, src_origin, src_mask, pivot) =
        (d.sw, d.sh, d.src_origin, d.src_mask.as_ref(), d.pivot);
    let (sx, sy) = (d.scale_x, d.scale_y);
    // Whole-pixel drag-to-move offset, applied AFTER the scale (integer — identity and integer
    // factors stay exact under a moved draft).
    let (offx, offy) = (d.off.x as f32, d.off.y as f32);
    let mut out_mask = src_mask.map(|_| Mask::new(cw as u32, ch as u32));
    let Some((rx, ry, rw, rh)) = resample_region(src, src_mask.is_some(), src_origin, sw, sh) else {
        return (RgbaBuffer::new(cw as u32, ch as u32), out_mask);
    };
    let use_clean = d.clean_edge && sx >= 1.0 && sy >= 1.0 && !(sx == 1.0 && sy == 1.0);

    // Destination scan window = the canvas-clipped bbox of the scaled source rect. The map is
    // axis-aligned with positive factors, so the two extreme corners suffice.
    let fwd =
        |px: f32, py: f32| (pivot.x + (px - pivot.x) * sx + offx, pivot.y + (py - pivot.y) * sy + offy);
    let (minx, miny) = fwd(rx, ry);
    let (maxx, maxy) = fwd(rx + rw, ry + rh);
    let x0 = (minx.floor() as i32).max(0);
    let y0 = (miny.floor() as i32).max(0);
    let x1 = (maxx.ceil() as i32).min(cw);
    let y1 = (maxy.ceil() as i32).min(ch);

    let window = IRect::new(x0, y0, (x1 - x0).max(0) as u32, (y1 - y0).max(0) as u32);
    let out = RgbaBuffer::from_fn(cw as u32, ch as u32, window, |dx, dy| {
        // Inverse-scale the destination pixel center back into source space (undo the move
        // offset first).
        let sxf = pivot.x + (dx as f32 + 0.5 - offx - pivot.x) / sx;
        let syf = pivot.y + (dy as f32 + 0.5 - offy - pivot.y) / sy;
        let lx = floor_i32(sxf - src_origin.x as f32);
        let ly = floor_i32(syf - src_origin.y as f32);
        if lx < 0 || ly < 0 || lx >= sw || ly >= sh {
            return Rgba8::TRANSPARENT;
        }
        // The mask follows the scaled *region* (every masked source cell), independent of
        // pixel opacity — so a selection's marquee scales as a whole. Inverse mapping keeps
        // the region solid at any factor (membership only, no holes).
        if let Some(m) = src_mask {
            if !m.get(lx, ly) {
                return Rgba8::TRANSPARENT;
            }
        }
        if let Some(m) = out_mask.as_mut() {
            m.set(dx, dy, true);
        }
        // The pixel buffer only carries opaque content (transparent source leaves a hole).
        if use_clean {
            crate::cleanedge::sample(
                src,
                sxf - src_origin.x as f32,
                syf - src_origin.y as f32,
                d.clean_edge_width,
            )
        } else {
            src.get(lx, ly)
        }
    });
    fold_placed(out, out_mask, fold)
}

/// Apply a scale draft to `frame`: for each lifted layer, clear the origin pixels (the selected
/// pixels, or the whole layer) and blit the resampled, scaled content alpha-over. Shared by the
/// display preview (on a throwaway clone) and `scale_draft_commit` (on the real frame) so both
/// render identically. Returns the scaled selection mask for a selection scale, else `None`.
/// (`apply_rotation_to_frame`'s twin.)
fn apply_scale_to_frame(d: &ScaleDraft, frame: &mut Frame, cw: i32, ch: i32, fold: Fold) -> Option<Mask> {
    let mut scaled_mask = None;
    for entry in &d.layers {
        let li = match frame.layer_index_by_id(entry.lid) {
            Some(i) => i,
            None => continue,
        };
        let (out, out_mask) = scale_resample(d, &entry.src, cw, ch, fold);
        let lifted = if d.is_selection { d.sel_before.as_deref() } else { None };
        place_resampled(&mut frame.layers[li].pixels, out, lifted);
        if d.is_selection {
            scaled_mask = out_mask;
        }
    }
    scaled_mask
}
