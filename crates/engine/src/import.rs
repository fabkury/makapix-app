//! Pure import logic (SPEC §13): place decoded frames into the document by scaling or
//! cropping to the canvas size, starting at any frame, optionally as a new layer in each
//! existing frame. `makapix-codec` produces the `DecodedFrame`s; this stays dependency-free
//! and oracle-testable.
//!
//! Since ADR 0030 (2026-09-09) an import rasterizes straight into a **storage-sized** layer
//! buffer: whatever part of the placed image hangs off the canvas is parked in the off-canvas
//! gutter (recoverable with the Move tool, like a moved or pasted pixel) instead of being
//! dropped. Only the storage boundary clips. `Stretch` and the anchored `Crop` still fill exactly
//! the canvas; `Native` places the whole source 1:1 — and, combined with an explicit `crop_rect`
//! (ADR 0034, 2026-09-15), places the cropped region 1:1 where the plain crop path would have
//! downscaled it to the canvas.

use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::{BlendMode, Document, Frame};
use crate::geom::{IRect, Size};
use crate::session::Session;

/// A decoded source frame (straight RGBA, row-major). Produced by the codec crate.
#[derive(Clone)]
pub struct DecodedFrame {
    pub rgba: Vec<u8>,
    pub w: u32,
    pub h: u32,
    pub duration_us: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScaleMode {
    /// Resize the source to exactly fill the canvas (nearest-neighbor).
    Stretch,
    /// Fit preserving aspect ratio, centered, transparent padding.
    Fit,
    /// Take a canvas-sized crop from the source at the anchor.
    Crop,
    /// Place the whole source **1:1** (ADR 0030): centered on the canvas by default, or at
    /// `placement`; a source larger than the canvas overhangs into the gutter, clipped only at the
    /// storage boundary. The shell offers it for sources that fit within the storage area. With a
    /// `crop_rect` (ADR 0034) the region itself is placed 1:1 instead of downscaled to the canvas.
    Native,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Anchor {
    Center,
    TopLeft,
}

#[derive(Clone, Copy, Debug)]
pub struct ImportConfig {
    pub mode: ScaleMode,
    pub anchor: Anchor,
    pub start_frame: usize,
    pub as_layer: bool,
    /// Explicit source crop region (in source pixels) from the interactive crop widget. When set,
    /// that region is placed **1:1, centered** on the canvas — downscaled (aspect-preserved) only
    /// when larger than the canvas, never upscaled — overriding `mode`, with one exception: under
    /// `ScaleMode::Native` (ADR 0034) an oversize region is **not** downscaled; it lands 1:1 with
    /// the overhang parked in the gutter and clipped at the storage boundary, like a `Native`
    /// whole-source import.
    pub crop_rect: Option<IRect>,
    /// Explicit placement (ADR 0019): the top-left of the placed image in canvas pixels, replacing
    /// the centered anchor of the crop-rect, `Fit` and `Native` paths. May be negative or run past
    /// the far edge — the part outside the canvas lands in the off-canvas gutter (ADR 0030); only
    /// the part beyond the whole storage area is dropped. Ignored by `Stretch` (fills the canvas)
    /// and by the anchored `Crop` mode. `None` keeps today's centering.
    pub placement: Option<(i32, i32)>,
}

impl Default for ImportConfig {
    fn default() -> Self {
        ImportConfig {
            mode: ScaleMode::Fit,
            anchor: Anchor::Center,
            start_frame: 0,
            as_layer: true,
            crop_rect: None,
            placement: None,
        }
    }
}

/// Fit `(rw,rh)` inside `(cw,ch)` preserving aspect ratio, **never upscaling**. Integer-exact
/// (cross-multiply, floor division) so imports stay byte-deterministic across platforms.
fn fit_no_upscale(rw: u32, rh: u32, cw: u32, ch: u32) -> (u32, u32) {
    if rw <= cw && rh <= ch {
        return (rw, rh); // fits as-is → placed 1:1
    }
    // Downscale: pick the binding axis without floats. Width-bound when cw/rw <= ch/rh.
    if (rw as u64) * (ch as u64) >= (rh as u64) * (cw as u64) {
        (cw, ((rh as u64 * cw as u64) / rw as u64).max(1) as u32)
    } else {
        (((rw as u64 * ch as u64) / rh as u64).max(1) as u32, ch)
    }
}

fn src_get(rgba: &[u8], w: u32, h: u32, x: i32, y: i32) -> Rgba8 {
    if x < 0 || y < 0 || x as u32 >= w || y as u32 >= h {
        return Rgba8::TRANSPARENT;
    }
    let i = ((y as u32 * w + x as u32) * 4) as usize;
    if i + 3 < rgba.len() {
        Rgba8::new(rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3])
    } else {
        Rgba8::TRANSPARENT
    }
}

/// Where a `(dw, dh)` placed image lands on a `(cw, ch)` canvas: the explicit placement when
/// set, else centered (integer division, matching the pre-placement behavior exactly).
fn place_origin(cfg: &ImportConfig, cw: u32, ch: u32, dw: u32, dh: u32) -> (i32, i32) {
    cfg.placement.unwrap_or(((cw as i32 - dw as i32) / 2, (ch as i32 - dh as i32) / 2))
}

/// Set a pixel of the storage-sized output when it lies inside it — a placement may hang off
/// any edge of the canvas (into the gutter) and, past that, off the storage area (dropped).
/// `x, y` are canvas coordinates; `org` is the canvas origin within the buffer.
fn set_clipped(out: &mut RgbaBuffer, org: (i32, i32), x: i32, y: i32, c: Rgba8) {
    let (sx, sy) = (org.0 + x, org.1 + y);
    if sx >= 0 && sy >= 0 && (sx as u32) < out.width() && (sy as u32) < out.height() {
        out.set(sx, sy, c);
    }
}

/// Rasterize one decoded frame into a **canvas-sized** buffer per the config — the no-gutter
/// twin of [`frame_to_storage`] (everything off the canvas is dropped). Kept for oracle tests
/// and tools that want the canvas window alone.
pub fn frame_to_buffer(df: &DecodedFrame, cw: u32, ch: u32, cfg: &ImportConfig) -> RgbaBuffer {
    frame_to_storage(df, cw, ch, (0, 0), cfg)
}

/// Rasterize one decoded frame into a **storage-sized** buffer per the config (ADR 0030): the
/// canvas is `cw`×`ch` with a `gutter` of `(gw, gh)` pixels on every side, so the buffer is
/// `(cw + 2·gw) × (ch + 2·gh)` and the canvas top-left sits at `(gw, gh)`. `Stretch` and the
/// anchored `Crop` fill exactly the canvas; the crop-rect, `Fit` and `Native` paths place an
/// image whose off-canvas part is kept in the gutter and clipped only at the storage boundary.
/// An empty gutter costs nothing: the buffer is tiled and lazily allocated.
pub fn frame_to_storage(df: &DecodedFrame, cw: u32, ch: u32, gutter: (u32, u32), cfg: &ImportConfig) -> RgbaBuffer {
    let (gw, gh) = gutter;
    let mut out = RgbaBuffer::new(cw + 2 * gw, ch + 2 * gh);
    let org = (gw as i32, gh as i32);
    // Explicit interactive crop: place the chosen source region **1:1** — downscaling
    // (aspect-preserved, nearest-neighbor) only when the region is larger than the canvas, and
    // not even then under `Native` (ADR 0034: the region keeps its size, the overhang is parked).
    // Never upscaled; a smaller region lands centered unless `placement` says where.
    if let Some(cr) = cfg.crop_rect {
        let (rw, rh) = (cr.w.max(1), cr.h.max(1));
        let (dw, dh) = if cfg.mode == ScaleMode::Native { (rw, rh) } else { fit_no_upscale(rw, rh, cw, ch) };
        let (ox, oy) = place_origin(cfg, cw, ch, dw, dh);
        for y in 0..dh as i32 {
            for x in 0..dw as i32 {
                let sx = cr.x + (x as u64 * rw as u64 / dw as u64) as i32;
                let sy = cr.y + (y as u64 * rh as u64 / dh as u64) as i32;
                let c = src_get(&df.rgba, df.w, df.h, sx, sy);
                if c.a != 0 {
                    set_clipped(&mut out, org, ox + x, oy + y, c);
                }
            }
        }
        return out;
    }
    match cfg.mode {
        ScaleMode::Stretch if (df.w, df.h) == (cw, ch) => {
            // At its own size, as Open loads every frame: the same pixels, built tile by tile.
            return RgbaBuffer::from_fn(out.width(), out.height(), IRect::new(org.0, org.1, cw, ch), |x, y| {
                let c = src_get(&df.rgba, df.w, df.h, x - org.0, y - org.1);
                if c.a != 0 { c } else { Rgba8::TRANSPARENT }
            });
        }
        ScaleMode::Stretch => {
            for y in 0..ch as i32 {
                for x in 0..cw as i32 {
                    let sx = (x as u64 * df.w as u64 / cw.max(1) as u64) as i32;
                    let sy = (y as u64 * df.h as u64 / ch.max(1) as u64) as i32;
                    let c = src_get(&df.rgba, df.w, df.h, sx, sy);
                    if c.a != 0 {
                        out.set(org.0 + x, org.1 + y, c);
                    }
                }
            }
        }
        ScaleMode::Fit => {
            let scale = (cw as f32 / df.w as f32).min(ch as f32 / df.h as f32);
            let dw = (df.w as f32 * scale).round() as i32;
            let dh = (df.h as f32 * scale).round() as i32;
            let (ox, oy) = place_origin(cfg, cw, ch, dw.max(0) as u32, dh.max(0) as u32);
            for y in 0..dh {
                for x in 0..dw {
                    let sx = (x as f32 / scale) as i32;
                    let sy = (y as f32 / scale) as i32;
                    let c = src_get(&df.rgba, df.w, df.h, sx, sy);
                    if c.a != 0 {
                        set_clipped(&mut out, org, ox + x, oy + y, c);
                    }
                }
            }
        }
        ScaleMode::Crop => {
            let (ox, oy) = match cfg.anchor {
                Anchor::Center => ((df.w as i32 - cw as i32) / 2, (df.h as i32 - ch as i32) / 2),
                Anchor::TopLeft => (0, 0),
            };
            for y in 0..ch as i32 {
                for x in 0..cw as i32 {
                    let c = src_get(&df.rgba, df.w, df.h, ox + x, oy + y);
                    if c.a != 0 {
                        out.set(org.0 + x, org.1 + y, c);
                    }
                }
            }
        }
        ScaleMode::Native => {
            // The whole source at its own size; centered by the same truncating division the
            // shell's Place page mirrors, so an oversize source overhangs symmetrically.
            let (ox, oy) = place_origin(cfg, cw, ch, df.w, df.h);
            for y in 0..df.h as i32 {
                for x in 0..df.w as i32 {
                    let c = src_get(&df.rgba, df.w, df.h, x, y);
                    if c.a != 0 {
                        set_clipped(&mut out, org, ox + x, oy + y, c);
                    }
                }
            }
        }
    }
    out
}

/// One layer of a frame that is being imported.
pub struct LoadedLayer {
    /// `None` for flattened pixels, which take the name their destination gives them.
    pub name: Option<String>,
    pub visible: bool,
    pub locked: bool,
    pub opacity: u8,
    pub blend: BlendMode,
    pub pixels: RgbaBuffer,
}

impl LoadedLayer {
    /// Flattened pixels: one plain layer.
    fn flat(pixels: RgbaBuffer) -> LoadedLayer {
        LoadedLayer { name: None, visible: true, locked: false, opacity: 255, blend: BlendMode::Normal, pixels }
    }
}

/// One frame that is being imported: its layers bottom first (one, for flattened pixels).
pub struct LoadedFrame {
    pub layers: Vec<LoadedLayer>,
    pub duration_us: u32,
    pub hidden: bool,
}

/// Places the frames of a file one at a time, so the full-size pictures never pile up, and stores
/// what a frame repeats from the one before it once (ADR 0093). Needs no document: the shell runs it
/// on a background isolate and hands the result to the session at the end.
pub struct FrameLoader {
    canvas: Size,
    cfg: ImportConfig,
    limit: usize,
    held: usize,
    frames: Vec<LoadedFrame>,
}

/// The frames of a [`FrameLoader`], ready for [`Session::import_to`].
pub struct LoadedFrames {
    canvas: Size,
    frames: Vec<LoadedFrame>,
}

impl LoadedFrames {
    /// How many frames there are.
    pub fn len(&self) -> usize {
        self.frames.len()
    }
    pub fn is_empty(&self) -> bool {
        self.frames.is_empty()
    }
}

/// Where imported frames land in the open drawing (ADR 0098).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImportDest {
    /// Over the active layer's pixels, from the start frame on, making frames as needed. What Open
    /// uses to fill the drawing it has just made; no longer offered by the import dialog.
    Replace,
    /// As new layers on the frames from the start frame on, on top of each stack or under it. The
    /// roll is extended when the frames run out.
    NewLayers { bottom: bool },
    /// As new frames after the start frame. In a drawing that is still blank they take the place of
    /// its blank frame.
    NewFrames,
}

/// What became of an import. Anything but `Done` left the document as it was.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImportOutcome {
    Done,
    /// No frames, or frames placed for a canvas of another size.
    Nothing,
    /// A frame would hold this many layers more than a frame may.
    LayerCap(usize),
    /// The roll would hold this many frames more than it may.
    FrameCap(usize),
    /// Over the memory budget; a memory refusal is registered.
    Memory,
}

/// Why [`load_doc_frames`] gave nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoadStop {
    /// The frames hold more than the limit.
    OverBudget,
    Canceled,
    /// The frame set names no frame of the drawing.
    Empty,
}

fn held_bytes(buf: &RgbaBuffer) -> usize {
    buf.present_tiles() * std::mem::size_of::<crate::buffer::Tile>() + buf.tile_table_bytes()
}

impl FrameLoader {
    /// For a canvas of this size. `limit` bounds the bytes the frames may hold together.
    pub fn new(canvas: Size, cfg: ImportConfig, limit: usize) -> FrameLoader {
        FrameLoader { canvas, cfg, limit, held: 0, frames: Vec::new() }
    }

    fn place(&self, df: &DecodedFrame) -> RgbaBuffer {
        let gutter = Document::gutter_for(self.canvas);
        let (cw, ch) = (self.canvas.w as u32, self.canvas.h as u32);
        frame_to_storage(df, cw, ch, (gutter.w as u32, gutter.h as u32), &self.cfg)
    }

    /// Place the next frame. `false` when the frames no longer fit the limit.
    pub fn push(&mut self, df: &DecodedFrame) -> bool {
        self.push_flat(df, false)
    }

    /// [`push`](Self::push) for a frame that may be a hidden one.
    pub fn push_flat(&mut self, df: &DecodedFrame, hidden: bool) -> bool {
        let mut buf = self.place(df);
        self.held += match self.frames.last() {
            Some(LoadedFrame { layers, .. }) if layers.len() == 1 => buf.share_with(&layers[0].pixels),
            _ => held_bytes(&buf),
        };
        self.frames.push(LoadedFrame {
            layers: vec![LoadedLayer::flat(buf)],
            duration_us: Document::clamp_duration(df.duration_us.max(1)),
            hidden,
        });
        self.held <= self.limit
    }

    /// The next frame with its layers kept (ADR 0098), bottom first, already baked: Live layers
    /// rasterized and Effects applied. `own_size` says the source drawing has this canvas size and
    /// the layers land where they were, so each buffer is taken as it is, parked pixels included;
    /// otherwise the canvas window of each layer is placed like a picture.
    fn push_layers(&mut self, frame: &Frame, src: &Document, own_size: bool) -> bool {
        let org = src.origin();
        let (sw, sh) = (src.size.w as u32, src.size.h as u32);
        let mut layers = Vec::with_capacity(frame.layers.len());
        for l in &frame.layers {
            let mut baked = l.clone();
            baked.rasterize();
            baked.bake_effects();
            let pixels = if own_size {
                baked.pixels
            } else {
                let mut rgba = vec![0u8; (sw * sh * 4) as usize];
                for y in 0..sh {
                    for x in 0..sw {
                        let c = baked.pixels.get(org.x + x as i32, org.y + y as i32);
                        let o = ((y * sw + x) * 4) as usize;
                        rgba[o..o + 4].copy_from_slice(&[c.r, c.g, c.b, c.a]);
                    }
                }
                self.place(&DecodedFrame { rgba, w: sw, h: sh, duration_us: frame.duration_us })
            };
            self.held += held_bytes(&pixels);
            layers.push(LoadedLayer {
                name: Some(l.name.clone()),
                visible: l.visible,
                locked: l.locked,
                opacity: l.opacity,
                blend: l.blend,
                pixels,
            });
        }
        self.frames.push(LoadedFrame {
            layers,
            duration_us: Document::clamp_duration(frame.duration_us.max(1)),
            hidden: frame.hidden,
        });
        self.held <= self.limit
    }

    pub fn finish(self) -> LoadedFrames {
        LoadedFrames { canvas: self.canvas, frames: self.frames }
    }
}

/// The frames an import takes from another drawing (ADR 0098), placed for a `canvas`-sized one.
/// `set` names the frames, in the drawing's order; `None` takes them all. With `keep_layers` every
/// layer of a frame comes along, baked; without it each frame comes as the compositor shows it.
/// `limit` bounds the bytes the frames may hold together; `canceled` is asked before each frame.
pub fn load_doc_frames(
    src: &Document,
    set: Option<&[usize]>,
    keep_layers: bool,
    canvas: Size,
    cfg: ImportConfig,
    limit: usize,
    canceled: &dyn Fn() -> bool,
) -> Result<LoadedFrames, LoadStop> {
    // Layers that land where they were, in a drawing of the same size, move as they are.
    let own_size = keep_layers
        && canvas == src.size
        && cfg.mode == ScaleMode::Native
        && cfg.crop_rect.is_none()
        && matches!(cfg.placement, None | Some((0, 0)));
    let mut loader = FrameLoader::new(canvas, cfg, limit);
    let all: Vec<usize>;
    let picked = match set {
        Some(s) => s,
        None => {
            all = (0..src.frames.len()).collect();
            &all
        }
    };
    for &i in picked {
        let Some(frame) = src.frames.get(i) else { continue };
        if canceled() {
            return Err(LoadStop::Canceled);
        }
        let fits = if keep_layers {
            loader.push_layers(frame, src, own_size)
        } else {
            let rgba = crate::render::composite_frame(frame, src.canvas_rect()).to_rgba_bytes();
            let df = DecodedFrame { rgba, w: src.size.w as u32, h: src.size.h as u32, duration_us: frame.duration_us };
            loader.push_flat(&df, frame.hidden)
        };
        if !fits {
            return Err(LoadStop::OverBudget);
        }
    }
    if loader.frames.is_empty() {
        return Err(LoadStop::Empty);
    }
    Ok(loader.finish())
}

impl Session {
    /// Import decoded frames into the document (SPEC §13). Structural & undoable.
    ///
    /// Runs through [`Session::edit_doc`] — the shared document-mutation chokepoint — so an import
    /// that would push the unique tile payload past the hard memory budget is rolled back wholesale
    /// and registers a refusal, exactly like `add_frame`/`duplicate_frame`/paste. Before this the
    /// import hand-rolled `record_doc_structure` and so was the one structural op that could drive
    /// the document over budget (and produce a file its own loader then refuses on reload). [audit P-0]
    ///
    /// Returns `true` when the import committed; `false` when the input was empty or the budget
    /// gate rolled the whole import back (a refusal is registered) — so the shell can tell
    /// "nothing happened" apart from success instead of reading a refusal as an import.
    pub fn import_decoded(&mut self, frames: &[DecodedFrame], cfg: ImportConfig) -> bool {
        let mut loader = FrameLoader::new(self.doc.size, cfg, usize::MAX);
        for df in frames {
            loader.push(df);
        }
        self.import_loaded(loader.finish(), cfg.as_layer, cfg.start_frame)
    }

    /// [`import_decoded`](Self::import_decoded) for frames that are already placed. Also `false` when
    /// they were placed for a canvas of another size.
    pub fn import_loaded(&mut self, loaded: LoadedFrames, as_layer: bool, start_frame: usize) -> bool {
        let dest = if as_layer { ImportDest::NewLayers { bottom: false } } else { ImportDest::Replace };
        self.import_to(loaded, dest, start_frame) == ImportOutcome::Done
    }

    /// Whether the drawing is still blank: one frame holding one plain layer nobody painted on.
    fn doc_is_blank(&self) -> bool {
        match self.doc.frames.as_slice() {
            [f] => match f.layers.as_slice() {
                [l] => l.pixels.present_tiles() == 0 && l.live.is_none() && l.effects.is_empty(),
                _ => false,
            },
            _ => false,
        }
    }

    /// Put placed frames into the document at `dest` (ADR 0098), in one undo step. All or nothing:
    /// frames that would pass the layer cap, the frame cap or the memory budget change nothing.
    pub fn import_to(&mut self, loaded: LoadedFrames, dest: ImportDest, start_frame: usize) -> ImportOutcome {
        use crate::document::{MAX_FRAMES, MAX_LAYERS};
        if loaded.frames.is_empty() || loaded.canvas != self.doc.size {
            return ImportOutcome::Nothing;
        }
        let (n, len) = (loaded.frames.len(), self.doc.frames.len());
        let start = start_frame.min(len - 1);
        let blank = dest == ImportDest::NewFrames && self.doc_is_blank();
        let (mut layers_over, mut frames_over) = (0usize, 0usize);
        match dest {
            ImportDest::Replace => {}
            ImportDest::NewFrames => frames_over = (len - blank as usize + n).saturating_sub(MAX_FRAMES),
            ImportDest::NewLayers { .. } => {
                let on_existing = n.min(len - start);
                frames_over = (len + n - on_existing).saturating_sub(MAX_FRAMES);
                for (i, fr) in loaded.frames.iter().take(on_existing).enumerate() {
                    let total = self.doc.frames[start + i].layers.len() + fr.layers.len();
                    layers_over = layers_over.max(total.saturating_sub(MAX_LAYERS));
                }
            }
        }
        if layers_over > 0 {
            self.refuse(&format!("Import: {} layers more than the {} a frame can hold", layers_over, MAX_LAYERS));
            return ImportOutcome::LayerCap(layers_over);
        }
        if frames_over > 0 {
            self.refuse(&format!("Import: {} frames more than the {} a drawing can hold", frames_over, MAX_FRAMES));
            return ImportOutcome::FrameCap(frames_over);
        }
        let storage = self.doc.storage();

        /// A document layer from an imported one; flattened pixels take the name `flat`.
        fn layer_of(s: &mut Session, storage: Size, l: LoadedLayer, flat: &str) -> crate::document::Layer {
            let id = s.doc.layer_ids.alloc();
            let mut layer = crate::document::Layer::new(id, storage, l.name.unwrap_or_else(|| flat.to_string()));
            layer.visible = l.visible;
            layer.locked = l.locked;
            layer.opacity = l.opacity;
            layer.blend = l.blend;
            layer.pixels = l.pixels;
            layer
        }
        /// A new frame holding an imported frame's stack.
        fn frame_of(s: &mut Session, storage: Size, fr: LoadedFrame, hidden: bool) -> Frame {
            let id = s.doc.frame_ids.alloc();
            let layers: Vec<_> = fr.layers.into_iter().map(|l| layer_of(s, storage, l, "Layer 1")).collect();
            Frame { id, duration_us: fr.duration_us, active_layer: layers.len().saturating_sub(1), layers, hidden }
        }

        let refusals_before = self.mem_refusal_state().0;
        self.op = crate::history::Op::Import; // not a DSL verb: name the step here (ADR 0063)
        self.detail.clear();
        self.detail_tool = None;
        self.edit_doc("import", |s| match dest {
            ImportDest::Replace => {
                for (i, mut fr) in loaded.frames.into_iter().enumerate() {
                    let target = start_frame + i;
                    // ensure frames exist up to `target`
                    while s.doc.frames.len() <= target && s.doc.frames.len() < MAX_FRAMES {
                        let fid = s.doc.frame_ids.alloc();
                        let lid = s.doc.layer_ids.alloc();
                        let layer = crate::document::Layer::new(lid, storage, "Layer 1");
                        s.doc.frames.push(Frame {
                            id: fid,
                            duration_us: fr.duration_us,
                            layers: vec![layer],
                            active_layer: 0,
                            hidden: false,
                        });
                    }
                    if let (true, Some(l)) = (target < s.doc.frames.len(), fr.layers.pop()) {
                        let f = &mut s.doc.frames[target];
                        f.duration_us = fr.duration_us;
                        let al = f.active_layer;
                        f.layers[al].pixels = l.pixels;
                    }
                }
                s.doc.active_frame = start_frame.min(s.doc.frames.len() - 1);
            }
            ImportDest::NewLayers { bottom } => {
                for (i, fr) in loaded.frames.into_iter().enumerate() {
                    let target = start + i;
                    if target >= s.doc.frames.len() {
                        // Past the end of the roll: the frame is made of what was imported.
                        let f = frame_of(s, storage, fr, false);
                        s.doc.frames.push(f);
                        continue;
                    }
                    let flat = format!("Import {}", i + 1);
                    let stack: Vec<_> = fr.layers.into_iter().map(|l| layer_of(s, storage, l, &flat)).collect();
                    let f = &mut s.doc.frames[target];
                    let count = stack.len();
                    // The topmost imported layer becomes the active one, as a copied layer does (ADR 0088).
                    if bottom {
                        f.layers.splice(0..0, stack);
                        f.active_layer = count - 1;
                    } else {
                        f.layers.extend(stack);
                        f.active_layer = f.layers.len() - 1;
                    }
                }
                s.doc.active_frame = start;
            }
            ImportDest::NewFrames => {
                let at = if blank {
                    s.doc.frames.clear();
                    0
                } else {
                    start + 1
                };
                for (i, fr) in loaded.frames.into_iter().enumerate() {
                    let hidden = fr.hidden;
                    let f = frame_of(s, storage, fr, hidden);
                    s.doc.frames.insert(at + i, f);
                }
                // A roll always keeps one frame that is not hidden.
                if s.doc.frames.iter().all(|f| f.hidden) {
                    s.doc.frames[at].hidden = false;
                }
                s.doc.active_frame = at;
            }
        });
        if self.mem_refusal_state().0 == refusals_before {
            ImportOutcome::Done
        } else {
            ImportOutcome::Memory
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn checker(w: u32, h: u32) -> DecodedFrame {
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let i = ((y * w + x) * 4) as usize;
                let on = (x + y) % 2 == 0;
                rgba[i] = if on { 255 } else { 0 };
                rgba[i + 3] = 255;
            }
        }
        DecodedFrame { rgba, w, h, duration_us: 80_000 }
    }

    /// A `w`×`h` solid red frame.
    fn solid(w: u32, h: u32) -> DecodedFrame {
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for px in rgba.chunks_mut(4) {
            px[0] = 255;
            px[3] = 255;
        }
        DecodedFrame { rgba, w, h, duration_us: 80_000 }
    }

    fn crop_cfg(w: u32, h: u32, placement: Option<(i32, i32)>) -> ImportConfig {
        ImportConfig { crop_rect: Some(IRect::new(0, 0, w, h)), placement, ..Default::default() }
    }

    fn set_pixels(buf: &RgbaBuffer, w: u32, h: u32) -> Vec<(i32, i32)> {
        let mut v = Vec::new();
        for y in 0..h as i32 {
            for x in 0..w as i32 {
                if buf.get(x, y).a != 0 {
                    v.push((x, y));
                }
            }
        }
        v
    }

    #[test]
    fn placement_none_keeps_centering() {
        let df = solid(2, 2);
        let a = frame_to_buffer(&df, 6, 6, &crop_cfg(2, 2, None));
        let b = frame_to_buffer(&df, 6, 6, &crop_cfg(2, 2, Some((2, 2))));
        assert_eq!(set_pixels(&a, 6, 6), vec![(2, 2), (3, 2), (2, 3), (3, 3)]);
        assert_eq!(set_pixels(&a, 6, 6), set_pixels(&b, 6, 6), "explicit center == default center");
    }

    // Without a gutter the canvas boundary is the storage boundary, so the outside is dropped.
    #[test]
    fn placement_moves_and_clips_at_every_edge() {
        let df = solid(2, 2);
        assert_eq!(set_pixels(&frame_to_buffer(&df, 4, 4, &crop_cfg(2, 2, Some((0, 0)))), 4, 4),
            vec![(0, 0), (1, 0), (0, 1), (1, 1)]);
        // Hanging off the top-left: only the bottom-right source pixel lands.
        assert_eq!(set_pixels(&frame_to_buffer(&df, 4, 4, &crop_cfg(2, 2, Some((-1, -1)))), 4, 4), vec![(0, 0)]);
        // Hanging off the bottom-right.
        assert_eq!(set_pixels(&frame_to_buffer(&df, 4, 4, &crop_cfg(2, 2, Some((3, 3)))), 4, 4), vec![(3, 3)]);
        // Entirely outside: nothing, and no panic.
        assert!(set_pixels(&frame_to_buffer(&df, 4, 4, &crop_cfg(2, 2, Some((9, -9)))), 4, 4).is_empty());
    }

    #[test]
    fn placement_applies_to_fit_letterbox_but_not_stretch() {
        // 4×2 source into 4×4: Fit gives a 4×2 band, centered at y=1 by default, at y=0 when placed.
        let df = solid(4, 2);
        let centered = frame_to_buffer(&df, 4, 4, &ImportConfig { mode: ScaleMode::Fit, ..Default::default() });
        assert_eq!(set_pixels(&centered, 4, 4).iter().map(|p| p.1).min(), Some(1));
        let placed = frame_to_buffer(
            &df, 4, 4, &ImportConfig { mode: ScaleMode::Fit, placement: Some((0, 0)), ..Default::default() });
        assert_eq!(set_pixels(&placed, 4, 4).iter().map(|p| p.1).max(), Some(1));
        assert_eq!(set_pixels(&placed, 4, 4).len(), 8);
        let stretched = frame_to_buffer(
            &df, 4, 4, &ImportConfig { mode: ScaleMode::Stretch, placement: Some((2, 2)), ..Default::default() });
        assert_eq!(set_pixels(&stretched, 4, 4).len(), 16, "Stretch ignores placement");
    }

    /// Storage-space pixels of a frame_to_storage result, as canvas coordinates (gutter → negative).
    fn set_pixels_canvas(buf: &RgbaBuffer, gutter: (u32, u32)) -> Vec<(i32, i32)> {
        let mut v = Vec::new();
        for y in 0..buf.height() as i32 {
            for x in 0..buf.width() as i32 {
                if buf.get(x, y).a != 0 {
                    v.push((x - gutter.0 as i32, y - gutter.1 as i32));
                }
            }
        }
        v
    }

    // ADR 0030: with a gutter, the part of a placement that hangs off the canvas is parked there
    // instead of dropped; only the storage boundary clips.
    #[test]
    fn placement_parks_off_canvas_pixels_in_the_gutter_and_clips_at_storage() {
        let df = solid(2, 2);
        let g = (4, 4); // a 4×4 canvas with a full-canvas gutter → 12×12 storage
        // Hanging off the top-left: every source pixel survives, three of them in the gutter.
        let buf = frame_to_storage(&df, 4, 4, g, &crop_cfg(2, 2, Some((-1, -1))));
        assert_eq!(buf.width(), 12);
        assert_eq!(set_pixels_canvas(&buf, g), vec![(-1, -1), (0, -1), (-1, 0), (0, 0)]);
        // Entirely off the canvas but inside storage: all parked.
        let buf = frame_to_storage(&df, 4, 4, g, &crop_cfg(2, 2, Some((5, -4))));
        assert_eq!(set_pixels_canvas(&buf, g), vec![(5, -4), (6, -4), (5, -3), (6, -3)]);
        // Straddling the storage edge: the beyond-storage part is dropped, no panic.
        let buf = frame_to_storage(&df, 4, 4, g, &crop_cfg(2, 2, Some((7, 7))));
        assert_eq!(set_pixels_canvas(&buf, g), vec![(7, 7)]);
        // Entirely beyond storage: nothing lands.
        assert!(set_pixels_canvas(&frame_to_storage(&df, 4, 4, g, &crop_cfg(2, 2, Some((-9, 0)))), g).is_empty());
    }

    // `Native` places the whole source 1:1; an oversize source overhangs symmetrically (the same
    // truncating centering the Place page mirrors) and the overhang lives in the gutter.
    #[test]
    fn native_places_the_whole_source_1_to_1_with_the_overhang_in_the_gutter() {
        let df = solid(6, 2);
        let g = (4, 4);
        let cfg = ImportConfig { mode: ScaleMode::Native, ..Default::default() };
        let buf = frame_to_storage(&df, 4, 4, g, &cfg);
        let px = set_pixels_canvas(&buf, g);
        assert_eq!(px.len(), 12, "every source pixel lands");
        assert_eq!(px.iter().map(|p| p.0).min(), Some(-1), "(4-6)/2 = -1: one column parked left");
        assert_eq!(px.iter().map(|p| p.0).max(), Some(4), "one column parked right");
        assert_eq!(px.iter().map(|p| p.1).min(), Some(1));
        // Explicit placement moves it; the no-gutter twin drops the overhang.
        let placed = frame_to_storage(&df, 4, 4, g, &ImportConfig { placement: Some((0, 0)), ..cfg });
        assert_eq!(set_pixels_canvas(&placed, g).iter().map(|p| p.0).max(), Some(5));
        assert_eq!(set_pixels(&frame_to_buffer(&df, 4, 4, &cfg), 4, 4).len(), 8);
    }

    // Stretch and the anchored Crop still fill exactly the canvas: never a gutter pixel.
    #[test]
    fn stretch_and_anchored_crop_never_touch_the_gutter() {
        let df = checker(8, 8);
        let g = (4, 4);
        for mode in [ScaleMode::Stretch, ScaleMode::Crop] {
            let buf = frame_to_storage(&df, 4, 4, g, &ImportConfig { mode, placement: Some((-3, -3)), ..Default::default() });
            let px = set_pixels_canvas(&buf, g);
            assert!(!px.is_empty());
            assert!(px.iter().all(|&(x, y)| (0..4).contains(&x) && (0..4).contains(&y)), "{:?}", mode);
        }
    }

    // End to end: an import's overhang is in the document's gutter (canvas-relative negative
    // coordinates through `Session::pixel`), export-invisible, and undo takes it away again.
    #[test]
    fn import_decoded_parks_the_overhang_in_the_document_gutter() {
        let mut s = Session::new(4, 4);
        let ok = s.import_decoded(
            &[solid(6, 2)],
            ImportConfig { mode: ScaleMode::Native, as_layer: true, start_frame: 0, ..Default::default() },
        );
        assert!(ok);
        assert_eq!(s.pixel(0, 1, -1, 1).a, 255, "parked left of the canvas");
        assert_eq!(s.pixel(0, 1, 4, 1).a, 255, "parked right of the canvas");
        assert_eq!(s.pixel(0, 1, 0, 1).a, 255);
        assert_eq!(s.pixel(0, 1, -2, 1).a, 0);
        let composite = s.composite_frame_bytes(0);
        assert_eq!(composite.len(), 4 * 4 * 4, "export stays canvas-cropped");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.pixel(0, 0, -1, 1).a, 0, "undo removes the parked pixels with the layer");
    }

    #[test]
    fn stretch_fills_canvas() {
        let df = checker(4, 4);
        let buf = frame_to_buffer(&df, 16, 16, &ImportConfig { mode: ScaleMode::Stretch, ..Default::default() });
        assert!(buf.opaque_bounds().is_some());
    }

    #[test]
    fn import_as_new_frames() {
        let mut s = Session::new(16, 16);
        let frames = vec![checker(16, 16), checker(8, 8), checker(4, 4)];
        s.import_decoded(&frames, ImportConfig { as_layer: false, start_frame: 0, ..Default::default() });
        assert!(s.doc.frames.len() >= 3);
        assert!(s.doc.undo()); // structural import is undoable
    }

    #[test]
    fn fit_no_upscale_cases() {
        assert_eq!(fit_no_upscale(4, 8, 16, 16), (4, 8)); // fits → 1:1
        assert_eq!(fit_no_upscale(16, 16, 16, 16), (16, 16)); // equal → 1:1
        assert_eq!(fit_no_upscale(32, 16, 16, 16), (16, 8)); // wide, width-bound
        assert_eq!(fit_no_upscale(16, 32, 16, 16), (8, 16)); // tall, height-bound
        assert_eq!(fit_no_upscale(300, 100, 32, 32), (32, 10)); // width-bound, floor
    }

    #[test]
    fn crop_rect_places_region_1to1_centered() {
        // 8x8 source: left half red, right half blue. Crop just the right (blue) 4x8 half.
        let (w, h) = (8u32, 8u32);
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let i = ((y * w + x) * 4) as usize;
                if x < 4 {
                    rgba[i] = 255;
                } else {
                    rgba[i + 2] = 255;
                }
                rgba[i + 3] = 255;
            }
        }
        let df = DecodedFrame { rgba, w, h, duration_us: 100_000 };
        let cfg = ImportConfig { crop_rect: Some(IRect::new(4, 0, 4, 8)), ..Default::default() };
        let buf = frame_to_buffer(&df, 16, 16, &cfg);
        // 4x8 region ≤ 16x16 canvas → placed 1:1 at ox=(16-4)/2=6, oy=(16-8)/2=4.
        assert_eq!(buf.get(0, 0), Rgba8::TRANSPARENT); // padding stays clear
        assert_eq!(buf.get(6, 4), Rgba8::new(0, 0, 255, 255)); // top-left of the region: blue
        assert_eq!(buf.get(9, 11), Rgba8::new(0, 0, 255, 255)); // bottom-right of the region: blue
        assert_eq!(buf.get(15, 15), Rgba8::TRANSPARENT); // padding stays clear
    }

    #[test]
    fn crop_rect_downscales_when_larger_than_canvas() {
        // 32x16 opaque source, cropped whole, into a 16x16 canvas → downscaled to 16x8, centered.
        let (w, h) = (32u32, 16u32);
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for p in rgba.chunks_exact_mut(4) {
            p[2] = 255;
            p[3] = 255; // opaque blue
        }
        let df = DecodedFrame { rgba, w, h, duration_us: 100_000 };
        let cfg = ImportConfig { crop_rect: Some(IRect::new(0, 0, 32, 16)), ..Default::default() };
        let buf = frame_to_buffer(&df, 16, 16, &cfg);
        // dest 16x8 at oy=(16-8)/2=4: the band [4,12) is filled, rows above/below transparent.
        assert_eq!(buf.get(0, 0), Rgba8::TRANSPARENT);
        assert_eq!(buf.get(0, 4), Rgba8::new(0, 0, 255, 255));
        assert_eq!(buf.get(15, 11), Rgba8::new(0, 0, 255, 255));
        assert_eq!(buf.get(0, 12), Rgba8::TRANSPARENT);
    }

    // ADR 0034: the same oversize crop under `Native` is NOT downscaled — it lands 1:1 with the
    // overhang parked in the gutter, and the storage boundary is the only clip.
    #[test]
    fn crop_rect_under_native_places_the_region_1_to_1_into_the_gutter() {
        let df = solid(20, 8);
        let g = (4, 4); // 4×4 canvas, 12×12 storage
        // Crop the middle 10×2 band: wider than the canvas (4) but within storage (12).
        let cfg = ImportConfig {
            mode: ScaleMode::Native,
            crop_rect: Some(IRect::new(5, 3, 10, 2)),
            ..Default::default()
        };
        let px = set_pixels_canvas(&frame_to_storage(&df, 4, 4, g, &cfg), g);
        assert_eq!(px.len(), 20, "every cropped pixel lands, none downscaled away");
        assert_eq!(px.iter().map(|p| p.0).min(), Some(-3), "(4-10)/2 = -3: three columns parked left");
        assert_eq!(px.iter().map(|p| p.0).max(), Some(6), "three columns parked right");
        assert_eq!(px.iter().map(|p| p.1).min(), Some(1), "(4-2)/2 = 1");
        // The plain crop path downscales the same region to the canvas width.
        let fit = ImportConfig { mode: ScaleMode::Crop, ..cfg };
        let px = set_pixels_canvas(&frame_to_storage(&df, 4, 4, g, &fit), g);
        assert_eq!(px.iter().map(|p| p.0).min(), Some(0));
        assert_eq!(px.iter().map(|p| p.0).max(), Some(3));
        // Wider than storage: placement decides which part survives; the rest is dropped.
        let wide = ImportConfig { crop_rect: Some(IRect::new(0, 0, 20, 8)), placement: Some((-2, -2)), ..cfg };
        let px = set_pixels_canvas(&frame_to_storage(&df, 4, 4, g, &wide), g);
        assert_eq!(px.iter().map(|p| p.0).min(), Some(-2));
        assert_eq!(px.iter().map(|p| p.0).max(), Some(7), "columns past the storage edge are gone");
        assert_eq!(px.len(), 10 * 8, "10 of 20 columns survive; all 8 rows (-2..6) fit in storage");
    }

    #[test]
    fn import_as_layer_into_existing() {
        let mut s = Session::new(16, 16);
        s.add_frame(); // now 2 frames
        let frames = vec![checker(16, 16), checker(16, 16)];
        s.import_decoded(&frames, ImportConfig { as_layer: true, start_frame: 0, ..Default::default() });
        assert_eq!(s.doc.frames[0].layers.len(), 2);
        assert_eq!(s.doc.frames[1].layers.len(), 2);
    }

    // An import that would push the document past the hard memory budget is refused and rolled
    // back wholesale — the same invariant every other structural op holds. Before routing import
    // through `edit_doc` this import committed silently, driving the session over budget and
    // producing a file the loader then refused on reload. [audit P-0]
    #[test]
    fn import_over_budget_is_refused_and_rolled_back() {
        let mut s = Session::new(256, 256);
        // Tiny budget: a single fully-opaque 256×256 frame (64 tiles = 256 KiB) already exceeds it.
        s.set_mem_budgets(64 * 1024, 64 * 1024);
        let before_payload = s.doc.unique_payload_bytes();
        let before_frames = s.doc.frames.len();
        let before_refusals = s.mem_refusal_state().0;

        let big = checker(256, 256); // opaque → materializes all 64 canvas tiles
        s.import_decoded(
            &[big.clone(), big],
            ImportConfig { mode: ScaleMode::Stretch, as_layer: false, start_frame: 0, ..Default::default() },
        );

        assert_eq!(s.doc.frames.len(), before_frames, "refused import adds no frames");
        assert_eq!(s.doc.unique_payload_bytes(), before_payload, "payload unchanged after rollback");
        assert!(s.mem_refusal_state().0 > before_refusals, "the refusal is registered");
        assert!(!s.doc.can_undo(), "a refused import records no undo step");
    }

    // A within-budget import still commits and stays undoable (the rollback path must not catch
    // legitimate imports).
    #[test]
    fn import_within_budget_commits() {
        let mut s = Session::new(64, 64);
        s.set_mem_budgets(64 * 1024 * 1024, 64 * 1024 * 1024); // generous
        s.import_decoded(
            &[checker(64, 64)],
            ImportConfig { mode: ScaleMode::Stretch, as_layer: false, start_frame: 0, ..Default::default() },
        );
        assert!(s.doc.unique_payload_bytes() > 0, "import materialized pixels");
        assert!(s.doc.can_undo(), "a committed import is undoable");
        assert_eq!(s.mem_refusal_state().0, 0, "no refusal for a within-budget import");
    }

    #[test]
    fn repeated_areas_are_stored_once_and_the_limit_counts_what_is_left() {
        let (w, h) = (96u32, 64u32);
        let mut a = solid(w, h);
        a.rgba[0] = 7; // not all one color
        let mut b = a.clone();
        let at = ((40 * w + 70) * 4) as usize;
        b.rgba[at] = 99; // one tile differs
        let cfg = ImportConfig { mode: ScaleMode::Stretch, as_layer: false, ..Default::default() };
        let tile = std::mem::size_of::<crate::buffer::Tile>();
        let mut l = FrameLoader::new(Size::new(96, 64), cfg, usize::MAX);
        l.push(&a);
        let (table, first) = (l.frames[0].layers[0].pixels.tile_table_bytes(), l.held);
        assert_eq!(first, 6 * tile + table);
        l.push(&a.clone());
        assert_eq!(l.held, first, "a held frame costs nothing");
        assert_eq!(l.frames[0].layers[0].pixels.table_ptr(), l.frames[1].layers[0].pixels.table_ptr());
        l.push(&b);
        assert_eq!(l.held, first + tile + table);

        // The document holds exactly what the loader counted, and the pictures are right.
        let held = l.held;
        let mut s = Session::new(96, 64);
        assert!(s.import_loaded(l.finish(), false, 0));
        assert_eq!(s.doc.budgeted_bytes(), held);
        for (i, f) in [&a, &a, &b].into_iter().enumerate() {
            assert_eq!(s.layer_rgba_bytes(i, 0), f.rgba, "frame {i}");
        }

        // Over the limit: it stops there.
        let mut l = FrameLoader::new(Size::new(96, 64), cfg, first);
        assert!(l.push(&a) && l.push(&a));
        assert!(!l.push(&b));
        // Placed for another canvas: refused.
        assert!(!Session::new(64, 64).import_loaded(l.finish(), false, 0));
    }

    // ---- destinations and layered sources (ADR 0098) ----

    fn loaded(canvas: (u16, u16), frames: &[DecodedFrame]) -> LoadedFrames {
        let cfg = ImportConfig { mode: ScaleMode::Native, ..Default::default() };
        let mut l = FrameLoader::new(Size::new(canvas.0, canvas.1), cfg, usize::MAX);
        for f in frames {
            l.push(f);
        }
        l.finish()
    }

    /// A drawing of two frames; frame 0 holds two painted layers (the upper one named, half
    /// opaque, hidden), frame 1 one, and frame 1 is a hidden frame.
    fn source(w: u16, h: u16) -> Session {
        let mut s = Session::new(w, h);
        let cfg = ImportConfig { mode: ScaleMode::Stretch, as_layer: false, ..Default::default() };
        s.import_decoded(&[solid(w as u32, h as u32), checker(w as u32, h as u32)], cfg);
        s.doc.active_frame = 0;
        s.import_decoded(&[checker(w as u32, h as u32)], ImportConfig { mode: ScaleMode::Stretch, ..Default::default() });
        let top = &mut s.doc.frames[0].layers[1];
        top.name = "Shading".into();
        top.opacity = 128;
        top.visible = false;
        s.doc.frames[1].hidden = true;
        s
    }

    #[test]
    fn new_frames_land_after_the_start_frame() {
        let mut s = Session::new(16, 16);
        s.import_decoded(&[solid(16, 16)], ImportConfig { as_layer: false, ..Default::default() });
        s.add_frame();
        s.add_frame(); // 3 frames, the first painted
        let ids: Vec<u32> = s.doc.frames.iter().map(|f| f.id).collect();
        let out = s.import_to(loaded((16, 16), &[checker(16, 16), solid(16, 16)]), ImportDest::NewFrames, 0);
        assert_eq!(out, ImportOutcome::Done);
        assert_eq!(s.doc.frames.len(), 5);
        assert_eq!(s.doc.frames[0].id, ids[0]);
        assert_eq!(s.doc.frames[3].id, ids[1], "the old frames follow the new ones");
        assert_eq!(s.doc.active_frame, 1, "the first new frame is the active one");
        assert_eq!(s.doc.frames[1].layers.len(), 1);
        assert_eq!(s.doc.frames[1].duration_us, 80_000);
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.frames.len(), 3, "one undo step");
    }

    #[test]
    fn new_frames_replace_the_blank_frame_of_a_blank_drawing() {
        let mut s = Session::new(16, 16);
        let out = s.import_to(loaded((16, 16), &[checker(16, 16), solid(16, 16)]), ImportDest::NewFrames, 0);
        assert_eq!(out, ImportOutcome::Done);
        assert_eq!(s.doc.frames.len(), 2, "no empty frame is left in front");
        assert!(s.doc.frames[0].layers[0].pixels.present_tiles() > 0);
        assert_eq!(s.doc.active_frame, 0);
    }

    #[test]
    fn new_layers_go_on_top_or_under_and_extend_the_roll() {
        for bottom in [false, true] {
            let mut s = Session::new(16, 16);
            s.import_decoded(&[solid(16, 16)], ImportConfig { as_layer: false, ..Default::default() });
            let old = s.doc.frames[0].layers[0].id;
            let frames = loaded((16, 16), &[checker(16, 16), checker(16, 16)]);
            assert_eq!(s.import_to(frames, ImportDest::NewLayers { bottom }, 0), ImportOutcome::Done);
            assert_eq!(s.doc.frames.len(), 2, "the roll grew by the frame that did not fit");
            let f = &s.doc.frames[0];
            assert_eq!(f.layers.len(), 2);
            assert_eq!(f.layers[if bottom { 1 } else { 0 }].id, old);
            assert_eq!(f.layers[f.active_layer].name, "Import 1", "the imported layer is the active one");
            assert_eq!(s.doc.frames[1].layers.len(), 1);
            assert_eq!(s.doc.active_frame, 0);
        }
    }

    #[test]
    fn a_cap_refuses_the_whole_import() {
        use crate::document::{MAX_FRAMES, MAX_LAYERS};
        // Layer cap: the second frame is full, so the first gets nothing either.
        let mut s = Session::new(8, 8);
        s.add_frame();
        s.doc.active_frame = 1;
        while s.doc.frames[1].layers.len() < MAX_LAYERS {
            s.add_layer();
        }
        let before = s.doc.frames[0].layers.len();
        let out = s.import_to(loaded((8, 8), &[solid(8, 8), solid(8, 8)]), ImportDest::NewLayers { bottom: false }, 0);
        assert_eq!(out, ImportOutcome::LayerCap(1));
        assert_eq!(s.doc.frames[0].layers.len(), before, "nothing landed");
        // Frame cap.
        let mut s = Session::new(8, 8);
        while s.doc.frames.len() < MAX_FRAMES - 1 {
            s.add_frame();
        }
        s.import_decoded(&[solid(8, 8)], ImportConfig { as_layer: false, ..Default::default() });
        let three = [solid(8, 8), solid(8, 8), solid(8, 8)];
        assert_eq!(s.import_to(loaded((8, 8), &three), ImportDest::NewFrames, 0), ImportOutcome::FrameCap(2));
        assert_eq!(s.doc.frames.len(), MAX_FRAMES - 1);
        let last = MAX_FRAMES - 2;
        let out = s.import_to(loaded((8, 8), &three), ImportDest::NewLayers { bottom: false }, last);
        assert_eq!(out, ImportOutcome::FrameCap(1));
    }

    #[test]
    fn a_drawing_comes_flattened_as_the_compositor_shows_it() {
        let src = source(16, 16);
        let cfg = ImportConfig { mode: ScaleMode::Native, ..Default::default() };
        let got = load_doc_frames(&src.doc, None, false, Size::new(16, 16), cfg, usize::MAX, &|| false).ok().unwrap();
        assert_eq!(got.len(), 2);
        assert!(got.frames.iter().all(|f| f.layers.len() == 1));
        assert!(got.frames[1].hidden && !got.frames[0].hidden, "a hidden frame stays one");
        // The hidden upper layer of frame 0 is not in the picture: solid red everywhere.
        let org = src.doc.origin();
        let c = got.frames[0].layers[0].pixels.get(org.x + 1, org.y);
        assert_eq!((c.r, c.g, c.a), (255, 0, 255));
        // A frame set picks frames; one that names none of them gives nothing.
        let one = load_doc_frames(&src.doc, Some(&[1, 7]), false, Size::new(16, 16), cfg, usize::MAX, &|| false);
        assert_eq!(one.ok().unwrap().len(), 1);
        let none = load_doc_frames(&src.doc, Some(&[9]), false, Size::new(16, 16), cfg, usize::MAX, &|| false);
        assert_eq!(none.err(), Some(LoadStop::Empty));
        let stop = load_doc_frames(&src.doc, None, false, Size::new(16, 16), cfg, usize::MAX, &|| true);
        assert_eq!(stop.err(), Some(LoadStop::Canceled));
        let tight = load_doc_frames(&src.doc, None, true, Size::new(16, 16), cfg, 16, &|| false);
        assert_eq!(tight.err(), Some(LoadStop::OverBudget));
    }

    #[test]
    fn layers_are_kept_with_what_they_carry() {
        let src = source(16, 16);
        let cfg = ImportConfig { mode: ScaleMode::Native, ..Default::default() };
        let got = load_doc_frames(&src.doc, None, true, Size::new(16, 16), cfg, usize::MAX, &|| false).ok().unwrap();
        // Same size, same place: the buffers themselves.
        assert_eq!(got.frames[0].layers[0].pixels.table_ptr(), src.doc.frames[0].layers[0].pixels.table_ptr());
        let mut s = Session::new(16, 16);
        assert_eq!(s.import_to(got, ImportDest::NewFrames, 0), ImportOutcome::Done);
        assert_eq!(s.doc.frames.len(), 2);
        let top = &s.doc.frames[0].layers[1];
        assert_eq!((top.name.as_str(), top.opacity, top.visible), ("Shading", 128, false));
        assert!(s.doc.frames[1].hidden);
        assert_eq!(s.doc.frames[0].content_hash(), {
            let mut f = src.doc.frames[0].clone();
            f.id = s.doc.frames[0].id;
            for (a, b) in f.layers.iter_mut().zip(&s.doc.frames[0].layers) {
                a.id = b.id;
            }
            f.content_hash()
        });
    }

    #[test]
    fn layers_of_a_smaller_drawing_are_placed_one_to_one() {
        let src = source(8, 8);
        let cfg = ImportConfig { mode: ScaleMode::Native, placement: Some((20, 4)), ..Default::default() };
        let got = load_doc_frames(&src.doc, Some(&[0]), true, Size::new(32, 32), cfg, usize::MAX, &|| false).ok().unwrap();
        let mut s = Session::new(32, 32);
        assert_eq!(s.import_to(got, ImportDest::NewLayers { bottom: false }, 0), ImportOutcome::Done);
        let f = &s.doc.frames[0];
        assert_eq!(f.layers.len(), 3);
        assert_eq!(f.layers[2].name, "Shading");
        let org = s.doc.origin();
        let at = |l: usize, x: i32, y: i32| f.layers[l].pixels.get(org.x + x, org.y + y).a;
        assert_eq!((at(1, 20, 4), at(1, 27, 11), at(1, 28, 4), at(1, 19, 4)), (255, 255, 0, 0));
    }

    #[test]
    fn live_layers_and_effects_are_baked() {
        let mut src = source(16, 16);
        src.run_script("SetActiveFrame(0)\nSetActiveLayer(0)\nAddEffect(0, invert)").unwrap();
        assert!(!src.doc.frames[0].layers[0].effects.is_empty(), "the source layer has an Effect");
        let shown = src.doc.frames[0].layers[0].shown().into_owned();
        let cfg = ImportConfig { mode: ScaleMode::Native, ..Default::default() };
        let got = load_doc_frames(&src.doc, Some(&[0]), true, Size::new(16, 16), cfg, usize::MAX, &|| false).ok().unwrap();
        let mut s = Session::new(16, 16);
        s.import_to(got, ImportDest::NewFrames, 0);
        let l = &s.doc.frames[0].layers[0];
        assert!(l.effects.is_empty() && l.live.is_none());
        let org = s.doc.origin();
        assert_eq!(l.pixels.get(org.x + 3, org.y + 3), shown.get(org.x + 3, org.y + 3), "it looks the same");
    }
}
