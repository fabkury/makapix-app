//! The reference CPU compositor (SPEC §18) — the canonical image. Flattens a frame's
//! visible layers bottom→top with per-layer opacity and blend mode (`color::composite`,
//! integer-exact in sRGB). Any GPU fast-path in the shell is golden-tested against this.

use crate::buffer::{RgbaBuffer, Tile, TILE};
use crate::coat::StrokeCoat;
use crate::color::{self, Rgba8};
use crate::document::{BlendMode, Document, Frame, Layer};
use crate::geom::{IRect, Point};
use std::borrow::Cow;
use std::sync::Arc;

/// What the frame shows for a layer that has a look (ADR 0064), or `None` for the common layer
/// that shows its own pixels. A live coat on such a layer is flattened into a scratch copy
/// first, so the Effects follow the stroke as it forms: the look is a function of the whole
/// layer (an outline ring lies outside the coat's bounds), so it cannot be resolved per pixel
/// the way a plain layer's coat is.
fn look_of<'a>(frame: &Frame, layer: &'a Layer, coat: Option<&StrokeCoat>) -> Option<Cow<'a, RgbaBuffer>> {
    if !layer.has_look() {
        return None;
    }
    match coat.filter(|c| c.covers_layer(frame.id, layer.id) && c.bbox().is_some()) {
        Some(c) => {
            let mut scratch = layer.pixels.clone(); // copy-on-write: only the stroked tiles copy
            let whole = IRect::new(0, 0, scratch.width(), scratch.height());
            c.commit_into(&mut scratch, whole);
            Some(Cow::Owned(layer.shown_with(&scratch)))
        }
        None => Some(layer.shown()),
    }
}

/// Run `f(x, y)` over every present (materialized) pixel of `src` **within `rect`** (buffer/storage
/// coordinates), skipping absent (fully-transparent) tiles entirely. Each pixel is visited exactly
/// once, so callers that compute a per-pixel result independent of visit order get identical output
/// to a full row scan — at a fraction of the cost when most of `src` is empty. [audit F-13]
#[inline]
fn for_present_pixels_in(src: &RgbaBuffer, rect: IRect, mut f: impl FnMut(i32, i32)) {
    for ty in 0..src.tiles_y() {
        for tx in 0..src.tiles_x() {
            if !src.tile_present(tx, ty) {
                continue;
            }
            let (tx0, ty0) = ((tx * TILE) as i32, (ty * TILE) as i32);
            // Clip the tile to `rect` so we never read outside the requested window.
            let x0 = tx0.max(rect.x);
            let y0 = ty0.max(rect.y);
            let x1 = (tx0 + TILE as i32).min(rect.right());
            let y1 = (ty0 + TILE as i32).min(rect.bottom());
            for y in y0..y1 {
                for x in x0..x1 {
                    f(x, y);
                }
            }
        }
    }
}

/// Flatten the visible layers of `frame` into a single straight-RGBA buffer covering `src` (a rect
/// in storage coordinates). The output is `src.w × src.h`, indexed from `(0,0)`: a layer pixel at
/// storage `(src.x+lx, src.y+ly)` lands at output `(lx, ly)`. Pass [`Document::canvas_rect`] for the
/// canvas image (display/export/thumbnails) or [`Document::storage_rect`] for the overscan view.
pub fn composite_frame(frame: &Frame, src: IRect) -> RgbaBuffer {
    composite_frame_ov(frame, src, None)
}

/// [`composite_frame`] with a live single-coat stroke previewed at its layer's position in the
/// stack — under that layer's blend mode and opacity (ADR 0007). The coat is matched to `frame`
/// and to its layer **by id**, so a mid-stroke frame/layer reorder or deletion degrades to a
/// plain composite instead of painting the wrong layer [audit F-29]. A frame-scope erase
/// (ADR 0043) previews on every layer of its frozen list, each through the same `resolve`.
pub fn composite_frame_ov(frame: &Frame, src: IRect, coat: Option<&StrokeCoat>) -> RgbaBuffer {
    composite_frame_under(frame, src, coat, None)
}

/// A picture slipped into a frame's layer stack for display only: the onion skin's ghosts.
/// `pixels` is `src`-sized (output coordinates) and is laid, as a Normal layer at full opacity,
/// just beneath the layer at index `at`; an `at` past the top lays it over the whole frame.
#[derive(Clone, Copy)]
pub struct Underlay<'a> {
    pub at: usize,
    pub pixels: &'a RgbaBuffer,
}

fn lay_under(out: &mut RgbaBuffer, pixels: &RgbaBuffer) {
    let all = IRect::new(0, 0, out.width(), out.height());
    for_present_pixels_in(pixels, all, |x, y| {
        let s = pixels.get(x, y);
        if s.a != 0 {
            let dst = out.get(x, y);
            out.set(x, y, color::composite(BlendMode::Normal, s, dst, 255));
        }
    });
}

/// [`composite_frame_ov`] with an [`Underlay`] in the stack. The layers above it blend against
/// it as they would against a layer.
pub fn composite_frame_under(frame: &Frame, src: IRect, coat: Option<&StrokeCoat>, under: Option<Underlay>) -> RgbaBuffer {
    composite_frame_cached(frame, src, coat, under, None)
}

/// The blended tiles of the last picture drawn, so a redraw blends only what changed (ADR 0092).
/// Each cell remembers the exact tiles, blend modes and opacities its result was made from. It
/// holds those tiles alive, so pointer equality proves the inputs are the same pixels, and no
/// edit has to announce itself. Cells that need no blending are not remembered.
#[derive(Default)]
pub struct CompositeCache {
    src: Option<IRect>,
    cells: Vec<Option<CachedCell>>,
}

struct CachedCell {
    parts: Vec<(Arc<Tile>, BlendMode, u8)>,
    out: Option<Arc<Tile>>,
}

/// One thing in the stack: a layer (its own pixels or its look) or the underlay.
struct Sheet<'a> {
    px: Cow<'a, RgbaBuffer>,
    /// The tile of `px` that output tile (0, 0) reads.
    first: (u32, u32),
    blend: BlendMode,
    opacity: u8,
    /// The live coat and its bounds in storage coordinates, when the stroke is on this layer.
    coat: Option<(&'a StrokeCoat, IRect)>,
}

/// [`composite_frame_under`], reusing and refilling `cache` when one is given. Works a tile at a
/// time: a tile that shows through alone is shared with the layer, not copied.
pub fn composite_frame_cached(
    frame: &Frame,
    src: IRect,
    coat: Option<&StrokeCoat>,
    under: Option<Underlay>,
    cache: Option<&mut CompositeCache>,
) -> RgbaBuffer {
    let t = TILE as i32;
    if src.x < 0 || src.y < 0 || src.x % t != 0 || src.y % t != 0 {
        return composite_by_pixel(frame, src, coat, under);
    }
    let first = ((src.x / t) as u32, (src.y / t) as u32);
    let laid = |u: Underlay| Sheet {
        px: Cow::Owned(u.pixels.clone()), // a table bump
        first: (0, 0),
        blend: BlendMode::Normal,
        opacity: 255,
        coat: None,
    };
    let mut sheets: Vec<Sheet> = Vec::with_capacity(frame.layers.len() + 1);
    for (index, layer) in frame.layers.iter().enumerate() {
        if let Some(u) = under.filter(|u| u.at == index) {
            sheets.push(laid(u));
        }
        if !layer.visible || layer.opacity == 0 {
            continue;
        }
        // A layer with Effects shows its look, the coat already inside it (ADR 0064).
        let look = look_of(frame, layer, coat);
        let coat = match coat {
            Some(c) if look.is_none() && c.covers_layer(frame.id, layer.id) => c.bbox().map(|b| (c, b)),
            _ => None,
        };
        let px = look.unwrap_or(Cow::Borrowed(&layer.pixels));
        sheets.push(Sheet { px, first, blend: layer.blend, opacity: layer.opacity, coat });
    }
    if let Some(u) = under.filter(|u| u.at >= frame.layers.len()) {
        sheets.push(laid(u));
    }

    let mut out = RgbaBuffer::new(src.w, src.h);
    let (nx, ny) = (out.tiles_x(), out.tiles_y());
    let mut cells = cache.map(|c| {
        if c.src != Some(src) {
            c.src = Some(src);
            c.cells.clear();
            c.cells.resize_with((nx * ny) as usize, || None);
        }
        &mut c.cells
    });
    let mut parts: Vec<(&Sheet, Option<&Arc<Tile>>)> = Vec::with_capacity(sheets.len());
    for ty in 0..ny {
        for tx in 0..nx {
            let cell = (ty * nx + tx) as usize;
            // The cell in storage coordinates, and how much of it lies inside `src`.
            let at = Point::new(src.x + (tx * TILE) as i32, src.y + (ty * TILE) as i32);
            let (cw, ch) = ((src.w - tx * TILE).min(TILE), (src.h - ty * TILE).min(TILE));
            parts.clear();
            let mut live = false;
            for s in &sheets {
                let tile = s.px.tile_at(tx + s.first.0, ty + s.first.1);
                let coated = s.coat.is_some_and(|(c, _)| c.covers_tile(at.x / t, at.y / t));
                live |= coated;
                if tile.is_some() || coated {
                    parts.push((s, tile));
                }
            }
            let mut keep = None;
            let result = if live {
                blend_cell(&parts, at, cw, ch)
            } else if cw == TILE && ch == TILE {
                // Nothing under an opaque tile shows: start at the topmost one.
                let solid = |(s, t): &(&Sheet, Option<&Arc<Tile>>)| {
                    s.blend == BlendMode::Normal && s.opacity == 255 && t.is_some_and(|t| t.0.iter().all(|p| p.a == 255))
                };
                let parts = &parts[parts.iter().rposition(solid).unwrap_or(0)..];
                match parts {
                    [] => None,
                    // Over nothing, every blend mode is plain paint and a pixel comes out as it
                    // is, but for color left in a transparent one, which comes out clear.
                    [(s, Some(t))] if s.opacity == 255 && t.0.iter().all(|p| p.a != 0 || *p == Rgba8::TRANSPARENT) => {
                        t.0.iter().any(|p| p.a != 0).then(|| Arc::clone(t))
                    }
                    _ => {
                        let known = cells.as_mut().and_then(|c| c[cell].take()).filter(|k| k.made_from(parts));
                        let made = known.unwrap_or_else(|| CachedCell {
                            parts: parts.iter().filter_map(|(s, t)| t.map(|t| (Arc::clone(t), s.blend, s.opacity))).collect(),
                            out: blend_cell(parts, at, cw, ch),
                        });
                        let tile = made.out.clone();
                        keep = Some(made);
                        tile
                    }
                }
            } else {
                blend_cell(&parts, at, cw, ch)
            };
            // Whatever was not used again is let go, so the cache never outgrows one picture.
            if let Some(c) = cells.as_mut() {
                c[cell] = keep;
            }
            if result.is_some() {
                out.set_tile(cell, result);
            }
        }
    }
    out
}

impl CachedCell {
    fn made_from(&self, parts: &[(&Sheet, Option<&Arc<Tile>>)]) -> bool {
        self.parts.len() == parts.len()
            && self.parts.iter().zip(parts).all(|((tile, blend, opacity), (s, t))| {
                t.is_some_and(|t| Arc::ptr_eq(tile, t)) && *blend == s.blend && *opacity == s.opacity
            })
    }
}

/// Blend one cell, bottom to top: the `cw`×`ch` corner of the tile whose top left is at storage
/// `at`. `None` when nothing in it is visible, so an empty cell stays absent.
fn blend_cell(parts: &[(&Sheet, Option<&Arc<Tile>>)], at: Point, cw: u32, ch: u32) -> Option<Arc<Tile>> {
    let mut out = Tile([Rgba8::TRANSPARENT; (TILE * TILE) as usize]);
    for (sheet, tile) in parts {
        for y in 0..ch {
            let row = (y * TILE) as usize..(y * TILE + cw) as usize;
            for i in row {
                let mut s = tile.map_or(Rgba8::TRANSPARENT, |t| t.0[i]);
                if let Some((c, b)) = sheet.coat {
                    let p = Point::new(at.x + (i as u32 % TILE) as i32, at.y + y as i32);
                    if b.contains(p) {
                        s = c.resolve(p.x, p.y, s);
                    }
                }
                if s.a != 0 {
                    out.0[i] = color::composite(sheet.blend, s, out.0[i], sheet.opacity);
                }
            }
        }
    }
    out.0.iter().any(|p| p.a != 0).then(|| Arc::new(out))
}

/// The pixel-by-pixel compositor: the path for a `src` that does not start on the tile grid (the
/// canvas window of a small canvas), and the reference the tile path is tested against.
fn composite_by_pixel(frame: &Frame, src: IRect, coat: Option<&StrokeCoat>, under: Option<Underlay>) -> RgbaBuffer {
    let mut out = RgbaBuffer::new(src.w, src.h);
    for (index, layer) in frame.layers.iter().enumerate() {
        if let Some(u) = under.filter(|u| u.at == index) {
            lay_under(&mut out, u.pixels);
        }
        if !layer.visible || layer.opacity == 0 {
            continue;
        }
        // A layer with Effects shows its look, the coat already inside it (ADR 0064).
        let look = look_of(frame, layer, coat);
        let coat = if look.is_some() { None } else { coat };
        let px: &RgbaBuffer = look.as_deref().unwrap_or(&layer.pixels);
        // The coat's dirty bbox (clipped to src), when this is a layer the stroke applies to
        // (a foreign frame gets no preview). Pixels inside it take the dense pass below; the
        // fast tile walk skips them so no pixel composites twice. Outside the bbox the coat
        // has no coverage and the fast path is untouched.
        let bbox = match coat {
            Some(c) if c.covers_layer(frame.id, layer.id) => c.bbox().and_then(|b| {
                let x0 = b.x.max(src.x);
                let y0 = b.y.max(src.y);
                let x1 = b.right().min(src.right());
                let y1 = b.bottom().min(src.bottom());
                (x0 < x1 && y0 < y1).then(|| IRect::new(x0, y0, (x1 - x0) as u32, (y1 - y0) as u32))
            }),
            _ => None,
        };
        for_present_pixels_in(px, src, |sx, sy| {
            if let Some(b) = bbox {
                if b.contains(Point::new(sx, sy)) {
                    return; // the dense coat pass owns this pixel
                }
            }
            let s = px.get(sx, sy);
            if s.a == 0 {
                return;
            }
            let (lx, ly) = (sx - src.x, sy - src.y);
            let dst = out.get(lx, ly);
            out.set(lx, ly, color::composite(layer.blend, s, dst, layer.opacity));
        });
        if let (Some(c), Some(b)) = (coat, bbox) {
            // Dense pass over the coat's bounds: absent tiles and transparent pixels included —
            // both would be skipped by the tile walk, yet the coat can cover them.
            for sy in b.y..b.bottom() {
                for sx in b.x..b.right() {
                    let s = c.resolve(sx, sy, px.get(sx, sy));
                    if s.a == 0 {
                        continue;
                    }
                    let (lx, ly) = (sx - src.x, sy - src.y);
                    let dst = out.get(lx, ly);
                    out.set(lx, ly, color::composite(layer.blend, s, dst, layer.opacity));
                }
            }
        }
    }
    if let Some(u) = under.filter(|u| u.at >= frame.layers.len()) {
        lay_under(&mut out, u.pixels);
    }
    out
}

/// How onion skin draws its ghosts. View state: the shell owns the values and sets them through
/// `Session::set_onion`; never journaled, never saved, no part of the document.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OnionSkin {
    /// How many frames before the active one are ghosted, `0..=ONION_MAX`.
    pub prev: u8,
    /// How many frames after it.
    pub next: u8,
    /// The opacity of the nearest ghost, in 255ths. A ghost `d` frames away shows at `1/d` of it.
    pub opacity: u8,
    /// Pull the ghosts' colors halfway to red (before) and blue (after), so the two sides read
    /// apart. Off shows the frames' own colors.
    pub tint: bool,
    /// Ghost one layer of each neighbor, the one at the active layer's place in the stack,
    /// instead of the whole frame.
    pub layer_only: bool,
    /// Lay the ghosts over the frame instead of beneath it (beneath the active layer when
    /// `layer_only`): the only placement that shows on a frame with no transparency.
    pub front: bool,
}

/// The most frames onion skin ghosts on one side.
pub const ONION_MAX: u8 = 3;

impl Default for OnionSkin {
    fn default() -> Self {
        OnionSkin { prev: 1, next: 1, opacity: 128, tint: true, layer_only: true, front: false }
    }
}

/// One neighbor frame to ghost.
pub struct Ghost<'a> {
    pub frame: &'a Frame,
    /// After the active frame (blue when tinted); false is before it (red).
    pub next: bool,
    /// How many played frames away, from 1.
    pub dist: u8,
}

const ONION_PREV_TINT: (u8, u8, u8) = (255, 64, 64);
const ONION_NEXT_TINT: (u8, u8, u8) = (64, 96, 255);

/// The ghosts of `ghosts`, flattened into one `src`-sized picture: each frame's own pixels at
/// the opacity its distance earns, farthest first so the nearest lies on top (a frame before
/// over the one after at the same distance). `layer` is the stack index to ghost when
/// `skin.layer_only`; a neighbor with no layer there, or a hidden one, adds nothing.
pub fn onion_ghosts(ghosts: &[Ghost], layer: usize, skin: &OnionSkin, src: IRect) -> RgbaBuffer {
    let mut out = RgbaBuffer::new(src.w, src.h);
    let mut order: Vec<&Ghost> = ghosts.iter().filter(|g| g.dist != 0).collect();
    order.sort_by_key(|g| (std::cmp::Reverse(g.dist), !g.next));
    for g in order {
        let alpha = skin.opacity as u32 / g.dist as u32;
        if alpha == 0 {
            continue;
        }
        let tint = if g.next { ONION_NEXT_TINT } else { ONION_PREV_TINT };
        let mut put = |x: i32, y: i32, c: Rgba8, alpha: u32| {
            let a = (c.a as u32 * alpha + 127) / 255;
            if a == 0 {
                return;
            }
            let half = |v: u8, t: u8| (v as u16 + t as u16).div_ceil(2) as u8;
            let c = if skin.tint {
                Rgba8::new(half(c.r, tint.0), half(c.g, tint.1), half(c.b, tint.2), a as u8)
            } else {
                Rgba8::new(c.r, c.g, c.b, a as u8)
            };
            let dst = out.get(x, y);
            out.set(x, y, color::composite(BlendMode::Normal, c, dst, 255));
        };
        if skin.layer_only {
            let Some(l) = g.frame.layers.get(layer).filter(|l| l.visible && l.opacity != 0) else {
                continue;
            };
            let alpha = (alpha * l.opacity as u32 + 127) / 255;
            let px = l.shown();
            for_present_pixels_in(&px, src, |sx, sy| put(sx - src.x, sy - src.y, px.get(sx, sy), alpha));
        } else {
            let flat = composite_frame(g.frame, src);
            for_present_pixels_in(&flat, IRect::new(0, 0, src.w, src.h), |x, y| put(x, y, flat.get(x, y), alpha));
        }
    }
    out
}

/// A point sampler over a frame's composite: [`sample`](Self::sample) returns the very pixel
/// [`composite_frame_ov`] would put at storage `(sx, sy)` — one `color::composite` per
/// contributing layer in stack order, the live coat resolved on its own layer — without
/// flattening anything. A thumbnail reads a few thousand samples of a frame that may hold
/// hundreds of thousands of pixels, so this is the Frames page's contact-sheet path (ADR 0031);
/// the byte-equality with the full composite is pinned by
/// `sampler_matches_full_composite_on_random_documents`.
pub struct FrameSampler<'a> {
    frame: &'a Frame,
    /// The coat, when it applies to `frame` at all (matched by frame id; the layers it covers
    /// are matched by id per sample, as the full path does).
    coat: Option<&'a StrokeCoat>,
    /// The coat's dirty bounds — the only pixels where `resolve` can differ from the layer.
    bbox: Option<IRect>,
    /// Per layer, its look when it has one (ADR 0064), resolved once up front (coat included):
    /// a look is a whole-layer function, far too costly to derive per sample.
    looks: Vec<Option<Cow<'a, RgbaBuffer>>>,
}

impl<'a> FrameSampler<'a> {
    pub fn new(frame: &'a Frame, coat: Option<&'a StrokeCoat>) -> Self {
        let coat = coat.filter(|c| c.ctx.fid == frame.id);
        let bbox = coat.and_then(|c| c.bbox());
        let looks = frame
            .layers
            .iter()
            .map(|l| if l.visible && l.opacity != 0 { look_of(frame, l, coat) } else { None })
            .collect();
        FrameSampler { frame, coat, bbox, looks }
    }

    /// The composite at storage `(sx, sy)`; transparent outside every layer's buffer.
    pub fn sample(&self, sx: i32, sy: i32) -> Rgba8 {
        let p = Point::new(sx, sy);
        let mut out = Rgba8::TRANSPARENT;
        for (layer, look) in self.frame.layers.iter().zip(&self.looks) {
            if !layer.visible || layer.opacity == 0 {
                continue;
            }
            let s = if let Some(look) = look {
                look.get(sx, sy)
            } else {
                let under = layer.pixels.get(sx, sy);
                match (self.coat, self.bbox) {
                    (Some(c), Some(b)) if b.contains(p) && c.covers_layer(self.frame.id, layer.id) => {
                        c.resolve(sx, sy, under)
                    }
                    _ => under,
                }
            };
            if s.a == 0 {
                continue;
            }
            out = color::composite(layer.blend, s, out, layer.opacity);
        }
        out
    }
}

/// Composite the canvas window of the active frame of a document.
pub fn composite_active(doc: &Document) -> RgbaBuffer {
    composite_frame(doc.active_frame(), doc.canvas_rect())
}

/// Overlay options for display rendering (engine-side; the shell may also draw these).
#[derive(Clone, Default)]
pub struct Overlays<'a> {
    /// The onion skin's ghosts ([`onion_ghosts`]) and where in the stack they lie.
    pub onion: Option<Underlay<'a>>,
    pub grid: bool,
    pub checker_bg: bool,
    /// Precision-mode reticle position (off-finger draw-by-button). Drawn last, on top.
    pub cursor: Option<Point>,
    /// The live single-coat stroke, previewed inside the frame composite at its layer's stack
    /// position (never for onion frames). See [`composite_frame_ov`].
    pub coat: Option<&'a StrokeCoat>,
}

/// Render a frame to a display buffer with optional overlays (onion skin, grid, checker
/// background, precision cursor, live coat). Selection marching ants are NOT drawn here —
/// the shell animates them from `mkpx_outline_mask`.
/// Used by the shell's canvas and the `render` probe. `src` (storage
/// coordinates) selects the window: the canvas rect for the normal view, the full storage rect for
/// the overscan view. The output is `src.w × src.h` and everything is drawn output-relative.
pub fn render_display(frame: &Frame, src: IRect, ov: &Overlays) -> RgbaBuffer {
    render_display_cached(frame, src, ov, None)
}

/// [`render_display`] with the [`CompositeCache`] of the picture drawn before this one.
pub fn render_display_cached(frame: &Frame, src: IRect, ov: &Overlays, cache: Option<&mut CompositeCache>) -> RgbaBuffer {
    let w = src.w;
    let h = src.h;
    let flat = composite_frame_cached(frame, src, ov.coat, ov.onion, cache);
    let mut out = if ov.checker_bg { RgbaBuffer::new(w, h) } else { flat.clone() };

    if ov.checker_bg {
        for y in 0..h as i32 {
            for x in 0..w as i32 {
                let c = if ((x / 8) + (y / 8)) % 2 == 0 {
                    Rgba8::rgb(200, 200, 200)
                } else {
                    Rgba8::rgb(160, 160, 160)
                };
                out.set(x, y, c);
            }
        }
        for_present_pixels_in(&flat, IRect::new(0, 0, w, h), |x, y| {
            let c = flat.get(x, y);
            if c.a != 0 {
                out.blend_over(x, y, c);
            }
        });
    }

    if ov.grid && w <= 64 && h <= 64 {
        for y in 0..h as i32 {
            for x in 0..w as i32 {
                if x % 8 == 0 || y % 8 == 0 {
                    out.blend_over(x, y, Rgba8::new(0, 0, 0, 40));
                }
            }
        }
    }
    if let Some(cur) = ov.cursor {
        // The reticle position arrives in storage coords; draw it output-relative.
        draw_reticle(&mut out, Point::new(cur.x - src.x, cur.y - src.y));
    }
    out
}

/// A crosshair reticle that points at the target pixel without covering it (the target
/// pixel and its immediate ring stay visible — that's the point of precision mode).
fn draw_reticle(out: &mut RgbaBuffer, c: Point) {
    let mut put = |x: i32, y: i32| {
        // alternating black/white for contrast on any background
        let on = (x + y) % 2 == 0;
        out.set(x, y, if on { Rgba8::BLACK } else { Rgba8::WHITE });
    };
    // arms start at distance 2 so the center pixel + 1-ring remain visible
    for d in 2..=4 {
        put(c.x, c.y - d);
        put(c.x, c.y + d);
        put(c.x - d, c.y);
        put(c.x + d, c.y);
    }
    // four corner ticks of a box at distance 2 to frame the target
    for &(dx, dy) in &[(-2, -2), (2, -2), (-2, 2), (2, 2)] {
        put(c.x + dx, c.y + dy);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coat::PaintCtx;
    use crate::document::Document;
    use crate::tool::{BrushShape, ToolKind};

    /// The tile path against the pixel path (ADR 0092): the same picture and the same present
    /// tiles, for random stacks that are edited between draws through one cache, with a live
    /// stroke, an underlay, and windows that end inside a tile.
    #[test]
    fn tile_composite_matches_the_pixel_path() {
        let mut rng = crate::util::SeededRng::new(0x71E5);
        let mut pick = |n: u64| rng.next_u64() % n;
        for trial in 0..30u64 {
            let (w, h) = (1 + pick(90) as u16, if trial % 3 == 0 { 64 } else { 1 + pick(90) as u16 });
            let mut d = Document::new(w, h);
            let st = d.storage();
            for i in 0..pick(5) {
                let l = d.new_layer(format!("L{i}"));
                d.active_frame_mut().layers.push(l);
            }
            let mut cache = CompositeCache::default();
            for step in 0..12 {
                // One edit: paint, erase to clear-with-color, an attribute, or a reorder.
                let n = d.active_frame().layers.len() as u64;
                let alpha = [0u8, 90, 255, 255][pick(4) as usize];
                let c = Rgba8::new(pick(256) as u8, pick(256) as u8, pick(256) as u8, alpha);
                let r = IRect::new(pick(st.w as u64) as i32, pick(st.h as u64) as i32, 1 + pick(120) as u32, 1 + pick(120) as u32);
                let (li, what, v) = (pick(n) as usize, pick(8), pick(256) as u8);
                let layers = &mut d.active_frame_mut().layers;
                match what {
                    0 => layers[li].opacity = [0, 1, 128, 255][v as usize % 4],
                    1 => layers[li].blend = BlendMode::from_u8(v % 11),
                    2 => layers[li].visible = v % 4 != 0,
                    3 => layers.rotate_left(li),
                    _ => layers[li].pixels.fill_rect(r, c),
                }
                let frame = d.active_frame();
                let mut ghosts = RgbaBuffer::new(st.w as u32, st.h as u32);
                ghosts.fill_rect(IRect::new(3, 5, 50, 40), Rgba8::new(9, 200, 30, 77));
                let under = (step % 3 == 0).then(|| Underlay { at: pick(n + 1) as usize, pixels: &ghosts });
                let ctx = PaintCtx {
                    tool: ToolKind::Brush,
                    color: Rgba8::new(250, 10, 10, 180),
                    size: 7,
                    shape: BrushShape::Round,
                    intensity: 255,
                    aa: true,
                    pattern: None,
                    mirror: crate::tool::Mirror::NONE,
                    wrap: crate::geom::EdgeWrap::OFF,
                    dv: 0.0,
                    seed: 1,
                    fid: frame.id,
                    lid: frame.layers[li].id,
                    frame_lids: None,
                };
                let mut coat = StrokeCoat::new(d.canvas_rect(), ctx);
                let o = d.origin();
                coat.segment(None, o, Point::new(o.x + w as i32 - 1, o.y + h as i32 - 1));
                let coat = (step % 4 == 1).then_some(&coat);
                let tall = IRect::new(0, 32, st.w as u32, (st.h as u32).saturating_sub(40).max(1));
                for src in [d.storage_rect(), tall] {
                    let under = under.filter(|_| src == d.storage_rect());
                    let want = composite_by_pixel(frame, src, coat, under);
                    let plain = composite_frame_under(frame, src, coat, under);
                    let cached = composite_frame_cached(frame, src, coat, under, Some(&mut cache));
                    let twice = composite_frame_cached(frame, src, coat, under, Some(&mut cache));
                    let label = format!("trial {trial} step {step} {w}x{h} {src:?}");
                    assert_eq!(plain.content_hash(), want.content_hash(), "{label}");
                    assert_eq!(cached.content_hash(), want.content_hash(), "{label}, cached");
                    assert_eq!(twice.content_hash(), want.content_hash(), "{label}, cached again");
                    assert_eq!(plain.to_rgba_bytes(), want.to_rgba_bytes(), "{label}, bytes");
                }
            }
        }
    }

    /// A tile shows through alone: the picture shares it, and drawing on the picture copies it.
    #[test]
    fn a_lone_tile_is_shared_and_never_written_through() {
        let mut d = Document::new(64, 64);
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(7, 8, 9));
        let frame = d.active_frame();
        let before = frame.layers[0].pixels.content_hash_uncached();
        let mut shown = composite_frame(frame, d.storage_rect());
        assert!(Arc::ptr_eq(shown.tile_at(0, 0).unwrap(), frame.layers[0].pixels.tile_at(0, 0).unwrap()));
        shown.set(0, 0, Rgba8::WHITE);
        assert_eq!(frame.layers[0].pixels.content_hash_uncached(), before);
    }

    /// THE sampler invariant (ADR 0031): at every storage pixel, `FrameSampler::sample` equals
    /// the full composite — over random sizes (square and not), 1–5 layers with every blend
    /// mode, edge opacities, hidden layers, gutter content, materialized-transparent tiles, and
    /// a live coat of every coat tool (sometimes on a foreign frame, which must not preview).
    #[test]
    fn sampler_matches_full_composite_on_random_documents() {
        let mut rng = crate::util::SeededRng::new(0x5EED_F00D);
        let opacities = [0u8, 1, 7, 128, 254, 255];
        let tools = [
            ToolKind::Brush,
            ToolKind::Airbrush,
            ToolKind::AirbrushMist,
            ToolKind::AirbrushSoft,
            ToolKind::Eraser,
            ToolKind::Dodge,
            ToolKind::Blur,
        ];
        for trial in 0..40u32 {
            let w = 1 + (rng.next_u64() % 48) as u16;
            let h = if trial.is_multiple_of(3) { w } else { 1 + (rng.next_u64() % 48) as u16 };
            let mut d = Document::new(w, h);
            let storage = d.storage();
            let nl = 1 + (rng.next_u64() % 5) as usize;
            for li in 0..nl {
                if li > 0 {
                    let l = d.new_layer(format!("L{}", li));
                    d.active_frame_mut().layers.push(l);
                }
                let layer = &mut d.active_frame_mut().layers[li];
                layer.blend = crate::document::BlendMode::from_u8((rng.next_u64() % 11) as u8);
                layer.opacity = opacities[(rng.next_u64() % opacities.len() as u64) as usize];
                layer.visible = !rng.next_u64().is_multiple_of(5);
                for _ in 0..(1 + rng.next_u64() % 4) {
                    let x = (rng.next_u64() % storage.w as u64) as i32;
                    let y = (rng.next_u64() % storage.h as u64) as i32;
                    let rw = 1 + (rng.next_u64() % 40) as u32;
                    let rh = 1 + (rng.next_u64() % 40) as u32;
                    let c = Rgba8::new(
                        (rng.next_u64() & 255) as u8,
                        (rng.next_u64() & 255) as u8,
                        (rng.next_u64() & 255) as u8,
                        if rng.next_u64().is_multiple_of(4) { 255 } else { (rng.next_u64() & 255) as u8 },
                    );
                    layer.pixels.fill_rect(IRect::new(x, y, rw, rh), c);
                }
                // A materialized transparent pixel keeps its tile present.
                let (tx, ty) = ((rng.next_u64() % storage.w as u64) as i32, (rng.next_u64() % storage.h as u64) as i32);
                layer.pixels.set(tx, ty, Rgba8::rgb(1, 2, 3));
                layer.pixels.set(tx, ty, Rgba8::TRANSPARENT);
            }
            let frame = d.active_frame();
            let li = (rng.next_u64() % nl as u64) as usize;
            let foreign = trial % 7 == 6;
            let tool = tools[(rng.next_u64() % tools.len() as u64) as usize];
            let ctx = PaintCtx {
                tool,
                color: Rgba8::new(
                    (rng.next_u64() & 255) as u8,
                    (rng.next_u64() & 255) as u8,
                    (rng.next_u64() & 255) as u8,
                    1 + (rng.next_u64() % 255) as u8,
                ),
                size: 1 + (rng.next_u64() % 9) as u16,
                shape: if rng.next_u64().is_multiple_of(2) { BrushShape::Round } else { BrushShape::Square },
                intensity: 1 + (rng.next_u64() % 255) as u8,
                aa: rng.next_u64().is_multiple_of(2),
                pattern: None,
                mirror: crate::tool::Mirror::NONE,
                wrap: crate::geom::EdgeWrap::OFF,
                dv: if matches!(tool, ToolKind::Dodge) { 0.3 } else { 0.0 },
                seed: rng.next_u64(),
                fid: if foreign { frame.id + 1000 } else { frame.id },
                lid: frame.layers[li].id,
                // Every third trial is a frame-scope coat over the even-indexed layers (ADR 0043).
                frame_lids: (trial % 3 == 0).then(|| frame.layers.iter().step_by(2).map(|l| l.id).collect()),
            };
            let o = d.origin();
            let mut coat = crate::coat::StrokeCoat::new(d.canvas_rect(), ctx);
            let a = Point::new(o.x + (rng.next_u64() % w as u64) as i32, o.y + (rng.next_u64() % h as u64) as i32);
            let b = Point::new(o.x + (rng.next_u64() % w as u64) as i32, o.y + (rng.next_u64() % h as u64) as i32);
            coat.segment(None, a, b);
            coat.prime_blur(&frame.layers[li].pixels, d.canvas_rect()); // no-op unless Blur
            let coat_opt = if trial % 5 == 4 { None } else { Some(&coat) };

            let sampler = FrameSampler::new(frame, coat_opt);
            let full_storage = composite_frame_ov(frame, d.storage_rect(), coat_opt);
            for y in 0..storage.h as i32 {
                for x in 0..storage.w as i32 {
                    assert_eq!(full_storage.get(x, y), sampler.sample(x, y), "trial {} storage ({}, {})", trial, x, y);
                }
            }
            let full_canvas = composite_frame_ov(frame, d.canvas_rect(), coat_opt);
            for ly in 0..h as i32 {
                for lx in 0..w as i32 {
                    assert_eq!(
                        full_canvas.get(lx, ly),
                        sampler.sample(o.x + lx, o.y + ly),
                        "trial {} canvas ({}, {})",
                        trial,
                        lx,
                        ly
                    );
                }
            }
        }
    }

    /// A coat over a blend-mode+opacity layer, spanning painted pixels, materialized-transparent
    /// pixels, and wholly absent tiles. THE invariant: previewing the coat composites exactly
    /// like committing it first — which simultaneously proves blend/opacity ordering, the
    /// absent-tile and transparent-pixel gaps, and that no pixel composites twice.
    #[test]
    fn coat_preview_equals_committed_composite() {
        let mut d = Document::new(16, 16);
        let o = d.origin();
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(120, 140, 160));
        let mut top = d.new_layer("top");
        top.blend = crate::document::BlendMode::Multiply;
        top.opacity = 200;
        d.active_frame_mut().layers.push(top);
        d.active_frame_mut().active_layer = 1;
        // Partial content on the stroke layer: opaque patch + a materialized transparent pixel
        // (set then cleared keeps the tile present); the rest of the canvas is absent tiles.
        for dy in 0..4 {
            for dx in 0..4 {
                d.active_frame_mut().layers[1].pixels.set(o.x + dx, o.y + dy, Rgba8::rgb(250, 90, 30));
            }
        }
        d.active_frame_mut().layers[1].pixels.set(o.x + 2, o.y + 2, Rgba8::TRANSPARENT);
        let (fid, lid) = (d.active_frame().id, d.active_frame().layers[1].id);
        let ctx = PaintCtx {
            tool: ToolKind::AirbrushSoft,
            color: Rgba8::new(255, 0, 0, 180),
            size: 5,
            shape: BrushShape::Round,
            intensity: 220,
            aa: false,
            pattern: None,
            mirror: crate::tool::Mirror::NONE,
            wrap: crate::geom::EdgeWrap::OFF,
            dv: 0.0,
            seed: 9,
            fid,
            lid,
            frame_lids: None,
        };
        let mut coat = crate::coat::StrokeCoat::new(d.canvas_rect(), ctx);
        coat.segment(None, Point::new(o.x + 1, o.y + 2), Point::new(o.x + 13, o.y + 11));
        let preview = composite_frame_ov(d.active_frame(), d.canvas_rect(), Some(&coat));
        assert_ne!(
            preview.content_hash(),
            composite_frame(d.active_frame(), d.canvas_rect()).content_hash(),
            "the coat must be visible in the preview"
        );
        let mut committed_frame = d.active_frame().clone();
        coat.commit_into(&mut committed_frame.layers[1].pixels, d.canvas_rect());
        let committed = composite_frame(&committed_frame, d.canvas_rect());
        assert_eq!(preview.content_hash(), committed.content_hash(), "preview must equal commit");
    }

    /// The Eraser twin of the invariant above (ADR 0008: the Eraser rides the coat): an erasing
    /// coat over a blend-mode+opacity layer must PREVIEW exactly like committing it — including
    /// full-coverage punch-through (the layer stops contributing, lower layers show) and a
    /// fractional AA-style rim pixel (reduced alpha still composites under blend/opacity).
    #[test]
    fn eraser_coat_preview_equals_committed_composite() {
        let mut d = Document::new(16, 16);
        let o = d.origin();
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(120, 140, 160));
        let mut top = d.new_layer("top");
        top.blend = crate::document::BlendMode::Multiply;
        top.opacity = 200;
        d.active_frame_mut().layers.push(top);
        d.active_frame_mut().active_layer = 1;
        for dy in 0..8 {
            for dx in 0..8 {
                d.active_frame_mut().layers[1].pixels.set(o.x + dx, o.y + dy, Rgba8::new(250, 90, 30, 230));
            }
        }
        let (fid, lid) = (d.active_frame().id, d.active_frame().layers[1].id);
        let ctx = PaintCtx {
            tool: ToolKind::Eraser,
            color: Rgba8::WHITE, // ignored by the erase resolve
            size: 4,
            shape: BrushShape::Round,
            intensity: 255,
            aa: false,
            pattern: None,
            mirror: crate::tool::Mirror::NONE,
            wrap: crate::geom::EdgeWrap::OFF,
            dv: 0.0,
            seed: 0,
            fid,
            lid,
            frame_lids: None,
        };
        let mut coat = crate::coat::StrokeCoat::new(d.canvas_rect(), ctx);
        coat.segment(None, Point::new(o.x + 2, o.y + 2), Point::new(o.x + 6, o.y + 6));
        coat.raise_for_test(o.x + 7, o.y + 1, 100); // a fractional AA-style rim pixel
        let preview = composite_frame_ov(d.active_frame(), d.canvas_rect(), Some(&coat));
        assert_ne!(
            preview.content_hash(),
            composite_frame(d.active_frame(), d.canvas_rect()).content_hash(),
            "the erase must be visible in the preview"
        );
        let mut committed_frame = d.active_frame().clone();
        coat.commit_into(&mut committed_frame.layers[1].pixels, d.canvas_rect());
        let committed = composite_frame(&committed_frame, d.canvas_rect());
        assert_eq!(preview.content_hash(), committed.content_hash(), "erase preview must equal commit");
        // Punch-through: where the erase covers fully, only the bottom layer shows (the
        // composite buffer is canvas-local — no gutter origin).
        assert_eq!(preview.get(3, 3), Rgba8::rgb(120, 140, 160), "full erase shows the layer below");
    }

    /// A coat pinned to a different frame id (or a deleted layer id) must degrade to a plain
    /// composite — never paint the wrong frame/layer [F-29].
    #[test]
    fn coat_on_foreign_frame_or_missing_layer_is_ignored() {
        let mut d = Document::new(8, 8);
        let o = d.origin();
        d.active_frame_mut().layers[0].pixels.set(o.x + 3, o.y + 3, Rgba8::WHITE);
        let (fid, lid) = (d.active_frame().id, d.active_frame().layers[0].id);
        let mk = |fid, lid| {
            let ctx = PaintCtx {
                tool: ToolKind::Brush,
                color: Rgba8::rgb(255, 0, 0),
                size: 3,
                shape: BrushShape::Round,
                intensity: 255,
                aa: false,
                pattern: None,
                mirror: crate::tool::Mirror::NONE,
                wrap: crate::geom::EdgeWrap::OFF,
                dv: 0.0,
                seed: 0,
                fid,
                lid,
                frame_lids: None,
            };
            let mut c = crate::coat::StrokeCoat::new(d.canvas_rect(), ctx);
            c.dab(None, Point::new(o.x + 3, o.y + 3));
            c
        };
        let plain = composite_frame(d.active_frame(), d.canvas_rect()).content_hash();
        let wrong_frame = mk(fid + 999, lid);
        let wrong_layer = mk(fid, lid + 999);
        let right = mk(fid, lid);
        assert_eq!(
            composite_frame_ov(d.active_frame(), d.canvas_rect(), Some(&wrong_frame)).content_hash(),
            plain
        );
        assert_eq!(
            composite_frame_ov(d.active_frame(), d.canvas_rect(), Some(&wrong_layer)).content_hash(),
            plain
        );
        assert_ne!(
            composite_frame_ov(d.active_frame(), d.canvas_rect(), Some(&right)).content_hash(),
            plain
        );
    }

    #[test]
    fn composite_single_layer_passthrough() {
        let mut d = Document::new(8, 8);
        let o = d.origin();
        d.active_frame_mut().active_layer_mut().pixels.set(o.x + 1, o.y + 1, Rgba8::WHITE);
        let flat = composite_active(&d);
        assert_eq!(flat.get(1, 1), Rgba8::WHITE);
    }

    #[test]
    fn composite_opaque_top_hides_bottom() {
        let mut d = Document::new(8, 8);
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(0, 255, 0));
        let top = d.new_layer("top");
        d.active_frame_mut().layers.push(top);
        d.active_frame_mut().layers[1].pixels.fill_all(Rgba8::rgb(255, 0, 0));
        let flat = composite_active(&d);
        assert_eq!(flat.get(4, 4), Rgba8::rgb(255, 0, 0));
    }

    #[test]
    fn invisible_layer_skipped() {
        let mut d = Document::new(8, 8);
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(0, 255, 0));
        let mut top = d.new_layer("top");
        top.visible = false;
        top.pixels.fill_all(Rgba8::rgb(255, 0, 0));
        d.active_frame_mut().layers.push(top);
        let flat = composite_active(&d);
        assert_eq!(flat.get(4, 4), Rgba8::rgb(0, 255, 0));
    }

    #[test]
    fn composite_multiply_layer_darkens() {
        // The flattened pixel must equal the color-level oracle exactly (opaque backdrop →
        // pure B(cb, cs): mul255(100, 200) = 78 per channel).
        let mut d = Document::new(8, 8);
        d.active_frame_mut().layers[0].pixels.fill_all(Rgba8::rgb(100, 100, 100));
        let mut top = d.new_layer("top");
        top.blend = crate::document::BlendMode::Multiply;
        top.pixels.fill_all(Rgba8::rgb(200, 200, 200));
        d.active_frame_mut().layers.push(top);
        let flat = composite_active(&d);
        assert_eq!(flat.get(4, 4), Rgba8::rgb(78, 78, 78));
        // Where the multiply layer has no backdrop below... both layers are filled here, so
        // instead check the oracle equivalence directly against color::composite.
        assert_eq!(
            flat.get(4, 4),
            color::composite(
                crate::document::BlendMode::Multiply,
                Rgba8::rgb(200, 200, 200),
                Rgba8::rgb(100, 100, 100),
                255
            )
        );
    }
}
