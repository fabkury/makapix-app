//! Single-coat stroke overlay (ADR 0007, SPEC §11). While a Brush/Airbrush/Dodge/Burn stroke is
//! live, its dabs combine into a per-stroke coverage buffer with **max** — never blend — and the
//! document layer stays pristine. The compositor previews the coat at display time (under the
//! layer's blend mode and opacity); `pointer_up` resolves the same coat into the layer once.
//! Repainting inside one stroke therefore never deepens; over-stamping is visually free, which is
//! why the Spacing parameter no longer exists: dabs land at every path pixel.
//!
//! Preview and commit share one integer path — [`StrokeCoat::resolve`] — so what the artist sees
//! mid-stroke is bit-identical to what lands in the layer.

use crate::color::{self, Rgba8};
use crate::geom::{IRect, Point};
use crate::raster;
use crate::selection::Mask;
use crate::tool::{BrushShape, Footprint, Mirror, PatternGate, ToolKind};
use crate::util::hash_xy;

/// Mist speck alpha band (pre-color-alpha). Each pixel draws its own depth from the hash: alpha
/// ranges from `MIST_ALPHA_FLOOR` up to a per-pixel ceiling that scales with the local density
/// envelope — which already carries both Intensity and the distance-to-path falloff, so
/// high-Intensity strokes are denser AND deeper, and rim specks are faint. With the ceiling at
/// the full 255, the deepest specks of a full-Intensity stroke reach opaque; most stay
/// translucent. These two constants are the main feel-tuning knobs for Mist.
const MIST_ALPHA_FLOOR: u32 = 24;
const MIST_ALPHA_CEIL_MAX: u32 = 255; // 160 → 224 → 255 across the 2026-08-15 feel passes

/// Fraction of the Dots footprint radius that is fully dense before the rim feather begins —
/// at Intensity 255 the core is solid (a user decision) and only the fringe scatters.
const DOTS_CORE: f32 = 0.5;

/// The paint settings a stroke froze at its start (ADR 0007: mid-stroke `Set*` verbs apply from
/// the next stroke). Dispatch during the stroke keys off `tool` here, never off the session's
/// live tool — a journaled mid-stroke `SelectTool` must not reroute or strand the coat.
#[derive(Clone, Debug)]
pub struct PaintCtx {
    pub tool: ToolKind,
    pub color: Rgba8,
    pub size: u16,
    pub shape: BrushShape,
    pub intensity: u8,
    /// Anti-aliased dabs (ADR 0008): fractional rim coverage from `raster::disc_aa`. Frozen at
    /// stroke start like every ctx field (a mid-stroke `SetAA` applies from the next stroke);
    /// only ever true for a round Brush/Eraser of size > 1 (see `Session::open_coat`).
    pub aa: bool,
    /// The pattern gate (ADR 0025) frozen at stroke start — `Some` only for a Brush/Eraser
    /// stroke begun with a pattern on. Applied in `raise`, so the display-time preview and
    /// `commit_into` agree by construction (the ADR 0007 invariant needs no extra work).
    pub pattern: Option<PatternGate>,
    /// The mirror (ADR 0026) frozen at stroke start: every dab lands once per image, into the
    /// same coat, so overlap at the axis max-combines and the AA rim stays exact. The speckle
    /// field hashes the canonical image so the airbrush mirror is pixel-exact.
    pub mirror: Mirror,
    /// Dodge/Burn signed value shift; 0.0 for the paint tools.
    pub dv: f32,
    /// Per-stroke speckle-field seed (Dots/Mist; 0 otherwise). Drawn from the session RNG —
    /// exactly one draw per scatter stroke, on the live and replay paths alike.
    pub seed: u64,
    /// The stroke's frame/layer, pinned by id [audit F-29].
    pub fid: u32,
    pub lid: u32,
    /// Frame-scope Eraser (ADR 0043): the layers of `fid`, by id, this coat applies to — the
    /// frame's visible, unlocked layers as they stood at stroke start. `None` for every other
    /// coat, which applies to `lid` alone. One coverage buffer serves all of them: `resolve`
    /// is a pure function of the pixel under it, so each layer previews and commits through
    /// the same path.
    pub frame_lids: Option<Vec<u32>>,
}

/// The per-stroke coverage buffer. `cover` is pre-color-alpha coverage over the canvas rect that
/// was current at stroke start (storage coordinates; the gutter can hold no coverage because the
/// paint clip is the canvas window). The selection mask applies at *write* time, so preview and
/// commit can never disagree about clipping.
pub struct StrokeCoat {
    rect: IRect,
    cover: Vec<u8>,
    /// Dirty bounds in storage coordinates (`None` until the first covered pixel).
    bbox: Option<IRect>,
    pub ctx: PaintCtx,
}

impl StrokeCoat {
    pub fn new(canvas_rect: IRect, ctx: PaintCtx) -> Self {
        StrokeCoat {
            rect: canvas_rect,
            cover: vec![0; (canvas_rect.w * canvas_rect.h) as usize],
            bbox: None,
            ctx,
        }
    }

    /// Whether `tool` paints through a coat. The Eraser joined the single-coat families with
    /// ADR 0008 (pixel-identical for hard erase — erasing is idempotent — and the substrate AA
    /// fractional erase needs); Pencil is the one remaining continuous direct-write tool.
    pub fn tool_uses_coat(tool: ToolKind) -> bool {
        matches!(tool, ToolKind::Brush | ToolKind::Eraser | ToolKind::Dodge | ToolKind::Burn) || tool.is_airbrush()
    }

    /// Whether this coat applies to layer `lid` of frame `fid`: its own layer, or any layer
    /// of a frame-scope erase's frozen list (ADR 0043).
    pub fn covers_layer(&self, fid: u32, lid: u32) -> bool {
        self.ctx.fid == fid
            && match &self.ctx.frame_lids {
                Some(lids) => lids.contains(&lid),
                None => self.ctx.lid == lid,
            }
    }

    #[inline]
    fn index(&self, x: i32, y: i32) -> Option<usize> {
        if !self.rect.contains(Point::new(x, y)) {
            return None;
        }
        Some(((y - self.rect.y) as u32 * self.rect.w + (x - self.rect.x) as u32) as usize)
    }

    /// Coverage at a storage coordinate (0 outside the coat's rect).
    #[inline]
    pub fn cover_at(&self, x: i32, y: i32) -> u8 {
        self.index(x, y).map_or(0, |i| self.cover[i])
    }

    /// Dirty bounds in storage coordinates.
    pub fn bbox(&self) -> Option<IRect> {
        self.bbox
    }

    /// Max-combine `v` into the coverage at (x, y), honoring the selection mask.
    #[inline]
    fn raise(&mut self, sel: Option<&Mask>, x: i32, y: i32, v: u8) {
        if v == 0 {
            return;
        }
        let Some(i) = self.index(x, y) else { return };
        if let Some(m) = sel {
            if !m.get(x, y) {
                return;
            }
        }
        if let Some(g) = self.ctx.pattern {
            if !g.admits(x, y) {
                return;
            }
        }
        if self.cover[i] < v {
            self.cover[i] = v;
        }
        self.bbox = Some(match self.bbox {
            None => IRect::new(x, y, 1, 1),
            Some(b) => {
                let x0 = b.x.min(x);
                let y0 = b.y.min(y);
                let x1 = b.right().max(x + 1);
                let y1 = b.bottom().max(y + 1);
                IRect::new(x0, y0, (x1 - x0) as u32, (y1 - y0) as u32)
            }
        });
    }

    /// One dab of the frozen tool at `p` (storage coordinates) — and at every image of `p`
    /// under the frozen mirror (ADR 0026).
    pub fn dab(&mut self, sel: Option<&Mask>, p: Point) {
        for (q, fp) in self.ctx.mirror.stamps(p, self.ctx.size) {
            self.dab_one(sel, q, fp);
        }
    }

    /// One dab of the frozen tool at exactly `p` (storage coordinates), over the footprint `fp`
    /// (the stamp families; the airbrush family ignores it — its footprint is radius = size).
    fn dab_one(&mut self, sel: Option<&Mask>, p: Point, fp: Footprint) {
        let size = self.ctx.size.max(1);
        match self.ctx.tool {
            // Brush, Eraser, and Dodge/Burn share the stamp footprint convention (exactly `size`
            // wide, ADR 0036; shape honored); their coverage is binary — the swept union.
            ToolKind::Brush | ToolKind::Eraser | ToolKind::Dodge | ToolKind::Burn => {
                match self.ctx.shape {
                    BrushShape::Round => {
                        if size <= 1 {
                            // Size 1 is the precision instrument: a hard pixel even with AA on
                            // (ADR 0008's explicit no).
                            self.raise(sel, p.x, p.y, 255);
                        } else if self.ctx.aa {
                            // AA dab: fractional rim coverage; max-combine along the path makes
                            // the stroke edge independent of drag speed.
                            let mut pts = Vec::new();
                            raster::stamp_disc_aa(p, fp.x, fp.y, |x, y, c| pts.push((x, y, c)));
                            for (x, y, c) in pts {
                                self.raise(sel, x, y, c);
                            }
                        } else {
                            let mut pts = Vec::new();
                            raster::stamp_disc(p, fp.x, fp.y, &mut |x, y| pts.push((x, y)));
                            for (x, y) in pts {
                                self.raise(sel, x, y, 255);
                            }
                        }
                    }
                    BrushShape::Square => {
                        for dy in fp.y.lo..=fp.y.hi {
                            for dx in fp.x.lo..=fp.x.hi {
                                self.raise(sel, p.x + dx, p.y + dy, 255);
                            }
                        }
                    }
                }
            }
            // Airbrush family: radial profiles over radius = size (the airbrush footprint
            // convention). Max over dense dab centers = the profile of distance-to-path.
            ToolKind::AirbrushSoft => self.radial_dab(sel, p, smoothstep),
            ToolKind::AirbrushMist => self.radial_dab(sel, p, smoothstep),
            ToolKind::Airbrush => self.radial_dab(sel, p, |t| {
                // Flat dense core (d ≤ radius·DOTS_CORE), smoothstepping to 0 at the rim.
                // t is 1 at the center, 0 at the rim, so the core is t ≥ 1 − DOTS_CORE.
                let fringe = 1.0 - DOTS_CORE;
                if t >= fringe {
                    1.0
                } else {
                    smoothstep(t / fringe)
                }
            }),
            _ => {}
        }
    }

    /// Radial coverage stamp: profile(t) with t = 1 − d/radius, quantized like `soft_dab`
    /// ((x + 0.5) truncation) and scaled by the frozen Intensity.
    fn radial_dab(&mut self, sel: Option<&Mask>, p: Point, profile: impl Fn(f32) -> f32) {
        let radius = self.ctx.size.max(1) as i32;
        let rf = radius as f32;
        let peak = self.ctx.intensity as f32;
        for dy in -radius..=radius {
            for dx in -radius..=radius {
                let d = ((dx * dx + dy * dy) as f32).sqrt();
                if d >= rf {
                    continue;
                }
                let v = (peak * profile(1.0 - d / rf) + 0.5) as u32;
                self.raise(sel, p.x + dx, p.y + dy, v.min(255) as u8);
            }
        }
    }

    /// Test-only fractional raise (the AA brush is the production writer of partial coverage;
    /// invariant tests in render.rs need one before it exists on a given path).
    #[cfg(test)]
    pub(crate) fn raise_for_test(&mut self, x: i32, y: i32, v: u8) {
        self.raise(None, x, y, v);
    }

    /// Dense dab trail from `a` to `b` (storage coordinates): a dab at every line pixel.
    /// Max-composition makes the over-stamping free — this is why Spacing no longer exists.
    pub fn segment(&mut self, sel: Option<&Mask>, a: Point, b: Point) {
        let mut pts = Vec::new();
        raster::line(a, b, |x, y| pts.push(Point::new(x, y)));
        for p in pts {
            self.dab(sel, p);
        }
    }

    /// Whether the speckle field has a speck at (x, y) for local density `c`. `c == 255` is
    /// exactly solid (plain `hash < c` would miss 1/256 of pixels at full Intensity).
    #[inline]
    fn speck(&self, x: i32, y: i32, c: u8) -> bool {
        c == 255 || (self.field_hash(x, y) & 0xFF) < c as u64
    }

    /// The speckle-field hash at (x, y): of the canonical image under the frozen mirror, so
    /// mirrored specks are a pixel-exact reflection (ADR 0026). Identity without a mirror.
    #[inline]
    fn field_hash(&self, x: i32, y: i32) -> u64 {
        let (cx, cy) = self.ctx.mirror.canonical(x, y);
        hash_xy(cx, cy, self.ctx.seed)
    }

    /// THE shared preview/commit path: the layer pixel at (x, y) after this coat applies to
    /// `under`. Identity where the coat has no effect. The compositor calls this per pixel to
    /// preview; `commit_into` calls it to flatten — bit-identical by construction.
    pub fn resolve(&self, x: i32, y: i32, under: Rgba8) -> Rgba8 {
        let c = self.cover_at(x, y);
        if c == 0 {
            return under;
        }
        match self.ctx.tool {
            ToolKind::Dodge | ToolKind::Burn => {
                if under.a == 0 {
                    under
                } else {
                    color::hsv_shift(under, 0.0, 0.0, self.ctx.dv)
                }
            }
            // Dots: coverage is the density envelope; specks land at the color's own alpha.
            ToolKind::Airbrush => {
                if self.speck(x, y, c) {
                    color::over(self.ctx.color, under)
                } else {
                    under
                }
            }
            // Mist: multi-level speckle — the same hash decides both WHETHER a pixel is a speck
            // (low byte vs the density envelope) and HOW DEEP it is (the next byte picks an
            // alpha between the floor and a ceiling scaled by the envelope). Purely geometric
            // and idempotent like everything else in the coat; the grainy varied-opacity look
            // that accumulation used to produce now comes from the field itself.
            ToolKind::AirbrushMist => {
                let h = self.field_hash(x, y);
                if c == 255 || (h & 0xFF) < c as u64 {
                    let ceil = MIST_ALPHA_FLOOR + ((MIST_ALPHA_CEIL_MAX - MIST_ALPHA_FLOOR) * c as u32) / 255;
                    let v = ((h >> 8) & 0xFF) as u32;
                    let raw = MIST_ALPHA_FLOOR + ((ceil - MIST_ALPHA_FLOOR) * v) / 255;
                    let a = (raw * self.ctx.color.a as u32 + 127) / 255;
                    if a == 0 {
                        return under;
                    }
                    let src = Rgba8::new(self.ctx.color.r, self.ctx.color.g, self.ctx.color.b, a.min(255) as u8);
                    color::over(src, under)
                } else {
                    under
                }
            }
            // Eraser: coverage is how much alpha the stroke removes — full coverage erases the
            // pixel outright (255 ⇒ TRANSPARENT exactly, the pre-ADR-0008 hard erase), and a
            // fractional AA rim scales the pixel's alpha down proportionally. `ctx.color` is
            // deliberately ignored. RGB is kept while any alpha remains (a premultiplied-free
            // straight-alpha scale), dropped only at full erase.
            ToolKind::Eraser => {
                let a = (under.a as u32 * (255 - c as u32) + 127) / 255;
                if a == 0 {
                    Rgba8::TRANSPARENT
                } else {
                    Rgba8::new(under.r, under.g, under.b, a as u8)
                }
            }
            // Brush (c = 255 ⇒ alpha = color.a) and Soft (c = the falloff envelope): one coat
            // of the color at coverage × the color's own alpha.
            _ => {
                let a = (c as u32 * self.ctx.color.a as u32 + 127) / 255;
                if a == 0 {
                    return under;
                }
                let src = Rgba8::new(self.ctx.color.r, self.ctx.color.g, self.ctx.color.b, a as u8);
                color::over(src, under)
            }
        }
    }

    /// Flatten the coat into `buf` (the stroke's layer), clipped to `clip` — the intersection of
    /// the coat's frozen rect and the CURRENT canvas rect, so a journaled mid-stroke canvas
    /// resize can't write out of bounds (ADR 0007).
    pub fn commit_into(&self, buf: &mut crate::buffer::RgbaBuffer, clip: IRect) {
        let Some(b) = self.bbox else { return };
        let x0 = b.x.max(clip.x);
        let y0 = b.y.max(clip.y);
        let x1 = b.right().min(clip.right());
        let y1 = b.bottom().min(clip.bottom());
        for y in y0..y1 {
            for x in x0..x1 {
                let under = buf.get(x, y);
                let out = self.resolve(x, y, under);
                if out != under {
                    buf.set(x, y, out);
                }
            }
        }
    }

    /// The coverage this coat holds, cropped to its dirty bounds and packed: what a Repeat
    /// record keeps of an Eraser stroke (ADR 0044). `None` for a coat that covered nothing.
    pub fn shape(&self) -> Option<CoatShape> {
        let b = self.bbox?;
        let (w, h) = (b.w as usize, b.h as usize);
        let row = |j: usize| {
            let start = ((b.y - self.rect.y) as usize + j) * self.rect.w as usize + (b.x - self.rect.x) as usize;
            &self.cover[start..start + w]
        };
        // A hard stroke only ever holds 0 and 255: one bit per pixel, rows byte-aligned so a
        // pattern-gated stroke (a repeating bit pattern per row) still packs into runs.
        let bits = (0..h).all(|j| row(j).iter().all(|&v| v == 0 || v == 255));
        let raw = if bits {
            let stride = w.div_ceil(8);
            let mut raw = vec![0u8; stride * h];
            for j in 0..h {
                for (i, &v) in row(j).iter().enumerate() {
                    if v != 0 {
                        raw[j * stride + i / 8] |= 1 << (i % 8);
                    }
                }
            }
            raw
        } else {
            (0..h).flat_map(|j| row(j).iter().copied()).collect()
        };
        Some(CoatShape {
            x: b.x - self.rect.x,
            y: b.y - self.rect.y,
            w: b.w,
            h: b.h,
            bits,
            packed: pack_runs(&raw).into_boxed_slice(),
        })
    }

    /// A coat over `canvas_rect` holding `shape` again, at the same CANVAS pixels it was drawn
    /// on, under `ctx`. `sel` clips it like a live stroke's dabs; whatever falls outside the
    /// rect (the canvas shrank since) is dropped.
    pub fn from_shape(canvas_rect: IRect, ctx: PaintCtx, shape: &CoatShape, sel: Option<&Mask>) -> Self {
        let mut coat = StrokeCoat::new(canvas_rect, ctx);
        let (w, h) = (shape.w as usize, shape.h as usize);
        let stride = if shape.bits { w.div_ceil(8) } else { w };
        let raw = unpack_runs(&shape.packed, stride * h);
        let (ox, oy) = (canvas_rect.x + shape.x, canvas_rect.y + shape.y);
        for j in 0..h {
            for i in 0..w {
                let v = if shape.bits {
                    if raw[j * stride + i / 8] >> (i % 8) & 1 == 1 {
                        255
                    } else {
                        0
                    }
                } else {
                    raw[j * stride + i]
                };
                coat.raise(sel, ox + i as i32, oy + j as i32, v);
            }
        }
        coat
    }

    /// Put the coverage back exactly as `shape` recorded it from THIS coat (`None` = nothing
    /// covered): how a Stroke Draft takes its latest stroke back (ADR 0046). Written verbatim —
    /// neither the selection nor the pattern gate is asked again, because the recorded coverage
    /// already passed the ones in force when it was laid.
    pub fn restore(&mut self, shape: Option<&CoatShape>) {
        self.cover.fill(0);
        self.bbox = None;
        let Some(shape) = shape else { return };
        let (w, h) = (shape.w as usize, shape.h as usize);
        let stride = if shape.bits { w.div_ceil(8) } else { w };
        let raw = unpack_runs(&shape.packed, stride * h);
        let (ox, oy) = (self.rect.x + shape.x, self.rect.y + shape.y);
        for j in 0..h {
            for i in 0..w {
                let v = if shape.bits {
                    if raw[j * stride + i / 8] >> (i % 8) & 1 == 1 {
                        255
                    } else {
                        0
                    }
                } else {
                    raw[j * stride + i]
                };
                if let Some(k) = self.index(ox + i as i32, oy + j as i32) {
                    self.cover[k] = v;
                }
            }
        }
        // The recorded bounds were this coat's own dirty bounds, so they fit its rect.
        self.bbox = Some(IRect::new(ox, oy, shape.w, shape.h));
    }
}

/// A finished coat's coverage, cropped to its bounds and packed (see [`StrokeCoat::shape`]).
/// The position is CANVAS-relative: storage coordinates hang off the gutter origin, which a
/// canvas resize moves. A hard stroke costs one bit per pixel before the run packing, so a
/// typical record is a few hundred bytes and the worst case (a pattern-gated stroke over a
/// whole 512×512 canvas) about 33 KiB; an anti-aliased one is byte-per-pixel only along its rim.
#[derive(Debug, PartialEq, Eq)]
pub struct CoatShape {
    x: i32,
    y: i32,
    w: u32,
    h: u32,
    /// `true`: one bit per pixel, rows byte-aligned, coverage 0 or 255. `false`: one byte each.
    bits: bool,
    packed: Box<[u8]>,
}

impl CoatShape {
    /// Heap + inline bytes this shape retains, for the checkpoint byte budget.
    pub fn retained_bytes(&self) -> usize {
        self.packed.len() + std::mem::size_of::<CoatShape>()
    }
}

/// Run-pack `raw`. Tokens: `0x00..=0x7F` = that many + 1 literal bytes follow; `0x80..=0xFE`
/// = the next byte repeated (token − 0x80 + 3) times, 3..=129; `0xFF` = a u32 LE count, then
/// the byte to repeat. Never more than `raw.len() * 129 / 128 + 1` bytes.
fn pack_runs(raw: &[u8]) -> Vec<u8> {
    fn flush(out: &mut Vec<u8>, lit: &[u8]) {
        for chunk in lit.chunks(128) {
            out.push((chunk.len() - 1) as u8);
            out.extend_from_slice(chunk);
        }
    }
    let mut out = Vec::new();
    let (mut lit, mut i) = (0usize, 0usize);
    while i < raw.len() {
        let v = raw[i];
        let mut j = i + 1;
        while j < raw.len() && raw[j] == v {
            j += 1;
        }
        let run = j - i;
        if run >= 3 {
            flush(&mut out, &raw[lit..i]);
            if run <= 129 {
                out.push(0x80 + (run - 3) as u8);
            } else {
                out.push(0xFF);
                out.extend_from_slice(&(run as u32).to_le_bytes());
            }
            out.push(v);
            lit = j;
        }
        i = j;
    }
    flush(&mut out, &raw[lit..]);
    out
}

/// Inverse of [`pack_runs`], to exactly `n` bytes. Total on any input: a short or malformed
/// stream yields zeros (no coverage) for what it does not describe, never a panic.
fn unpack_runs(packed: &[u8], n: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(n);
    let mut i = 0usize;
    while i < packed.len() && out.len() < n {
        let t = packed[i];
        i += 1;
        if t < 0x80 {
            let end = (i + t as usize + 1).min(packed.len());
            let take = (end - i).min(n - out.len());
            out.extend_from_slice(&packed[i..i + take]);
            i = end;
        } else {
            let run = if t == 0xFF {
                let Some(b) = packed.get(i..i + 4) else { break };
                i += 4;
                u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as usize
            } else {
                t as usize - 0x80 + 3
            };
            let Some(&v) = packed.get(i) else { break };
            i += 1;
            let len = out.len() + run.min(n - out.len());
            out.resize(len, v);
        }
    }
    out.resize(n, 0);
    out
}

/// Hermite smoothstep of t ∈ [0, 1] — polynomial only, deterministic on every platform.
#[inline]
fn smoothstep(t: f32) -> f32 {
    t * t * (3.0 - 2.0 * t)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ctx(tool: ToolKind) -> PaintCtx {
        PaintCtx {
            tool,
            color: Rgba8::WHITE,
            size: 4,
            shape: BrushShape::Round,
            intensity: 200,
            aa: false,
            pattern: None,
            mirror: Mirror::NONE,
            dv: 0.1,
            seed: 42,
            fid: 0,
            lid: 0,
            frame_lids: None,
        }
    }
    fn rect() -> IRect {
        IRect::new(0, 0, 32, 32)
    }

    #[test]
    fn brush_coat_is_flat_and_idempotent() {
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::Brush));
        c.segment(None, Point::new(4, 8), Point::new(20, 8));
        c.segment(None, Point::new(20, 8), Point::new(4, 8)); // scrub back
        let one = c.resolve(10, 8, Rgba8::TRANSPARENT);
        assert_eq!(one.a, 255, "opaque brush lays an opaque coat");
        // Resolving twice over the first result must not deepen (single coat).
        assert_eq!(c.resolve(10, 8, one), one);
    }

    #[test]
    fn translucent_brush_lays_one_uniform_coat() {
        let mut k = ctx(ToolKind::Brush);
        k.color = Rgba8::new(255, 0, 0, 128);
        let mut c = StrokeCoat::new(rect(), k);
        c.segment(None, Point::new(4, 8), Point::new(20, 8));
        c.segment(None, Point::new(20, 8), Point::new(4, 8)); // self-crossing scrub
        let p = c.resolve(10, 8, Rgba8::TRANSPARENT);
        assert_eq!(p.a, 128, "no overlap darkening within one stroke");
    }

    #[test]
    fn soft_envelope_is_monotone_and_capped_at_intensity() {
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::AirbrushSoft));
        c.dab(None, Point::new(16, 16));
        assert_eq!(c.cover_at(16, 16), 200, "peak = frozen Intensity");
        let alphas: Vec<u8> = (0..=4).map(|dx| c.cover_at(16 + dx, 16)).collect();
        for w in alphas.windows(2) {
            assert!(w[0] >= w[1], "coverage must not increase outward: {alphas:?}");
        }
        assert_eq!(c.cover_at(16 + 4, 16), 0, "rim is untouched");
    }

    #[test]
    fn dots_is_solid_at_255_and_empty_at_0() {
        let mut k = ctx(ToolKind::Airbrush);
        k.intensity = 255;
        let mut c = StrokeCoat::new(rect(), k);
        c.dab(None, Point::new(16, 16));
        // The flat core (d ≤ r·(1−DOTS_CORE) = 2 for size 4) must be exactly solid.
        for dy in -2i32..=2 {
            for dx in -2i32..=2 {
                if dx * dx + dy * dy > 4 {
                    continue;
                }
                let p = c.resolve(16 + dx, 16 + dy, Rgba8::TRANSPARENT);
                assert_eq!(p.a, 255, "core pixel ({dx},{dy}) must be solid at Intensity 255");
            }
        }
        let mut k0 = ctx(ToolKind::Airbrush);
        k0.intensity = 0;
        let mut c0 = StrokeCoat::new(rect(), k0);
        c0.dab(None, Point::new(16, 16));
        assert!(c0.bbox().is_none(), "Intensity 0 lays nothing");
    }

    #[test]
    fn speckle_field_is_seed_deterministic() {
        let sample = |seed: u64| {
            let mut k = ctx(ToolKind::AirbrushMist);
            k.seed = seed;
            k.intensity = 120;
            let mut c = StrokeCoat::new(rect(), k);
            c.segment(None, Point::new(8, 16), Point::new(24, 16));
            let mut specks = Vec::new();
            for y in 0..32 {
                for x in 0..32 {
                    if c.resolve(x, y, Rgba8::TRANSPARENT).a > 0 {
                        specks.push((x, y));
                    }
                }
            }
            specks
        };
        assert_eq!(sample(7), sample(7), "same seed + path = identical specks");
        assert_ne!(sample(7), sample(8), "different seed = different field");
    }

    #[test]
    fn mist_specks_vary_in_depth_and_fade_outward() {
        // Multi-level speckle: each speck draws its own alpha from the hash (grainy varied
        // opacity WITHIN one stroke), every speck stays translucent, and depth fades with
        // distance from the path (the ceiling rides the density envelope).
        let mut k = ctx(ToolKind::AirbrushMist);
        k.intensity = 255;
        k.size = 8;
        let mut c = StrokeCoat::new(rect(), k);
        c.dab(None, Point::new(16, 16));
        let mut inner_max = 0u8;
        let mut outer_max = 0u8;
        let mut distinct = std::collections::BTreeSet::new();
        for y in 0..32 {
            for x in 0..32 {
                let a = c.resolve(x, y, Rgba8::TRANSPARENT).a;
                if a == 0 {
                    continue;
                }
                // With the ceiling at 255, the deepest full-Intensity specks may reach opaque —
                // but the rim, where the envelope is low, must stay translucent.
                let d2 = (x - 16) * (x - 16) + (y - 16) * (y - 16);
                if d2 >= 36 {
                    assert!(a < 255, "rim specks must stay translucent (got {a} at d²={d2})");
                }
                distinct.insert(a);
                if d2 <= 4 {
                    inner_max = inner_max.max(a);
                } else if d2 >= 36 {
                    outer_max = outer_max.max(a);
                }
            }
        }
        assert!(distinct.len() >= 4, "specks must vary in depth: {distinct:?}");
        assert!(outer_max > 0, "the rim still lands faint specks");
        assert!(
            inner_max > outer_max,
            "depth fades outward: inner max {inner_max} vs outer max {outer_max}"
        );
    }

    #[test]
    fn shift_applies_once_and_skips_transparent() {
        let c = {
            let mut c = StrokeCoat::new(rect(), ctx(ToolKind::Dodge));
            c.dab(None, Point::new(16, 16));
            c
        };
        let gray = Rgba8::rgb(100, 100, 100);
        let once = c.resolve(16, 16, gray);
        assert!(once.r > gray.r, "dodge lightens");
        assert_eq!(
            c.resolve(16, 16, Rgba8::TRANSPARENT),
            Rgba8::TRANSPARENT,
            "transparent pixels stay untouched"
        );
    }

    #[test]
    fn selection_clips_at_write_time() {
        let mut m = Mask::new(32, 32);
        for y in 0..32 {
            for x in 0..16 {
                m.set(x, y, true);
            }
        }
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::Brush));
        c.segment(Some(&m), Point::new(8, 8), Point::new(24, 8));
        assert!(c.cover_at(10, 8) > 0, "inside the selection");
        assert_eq!(c.cover_at(20, 8), 0, "outside the selection: no coverage ever written");
    }

    #[test]
    fn commit_matches_resolve_bit_for_bit() {
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::AirbrushSoft));
        c.segment(None, Point::new(8, 16), Point::new(24, 16));
        let mut buf = crate::buffer::RgbaBuffer::new(32, 32);
        buf.fill_all(Rgba8::rgb(40, 40, 40));
        // What preview would show for each pixel...
        let preview: Vec<Rgba8> =
            (0..32 * 32).map(|i| c.resolve(i % 32, i / 32, buf.get(i % 32, i / 32))).collect();
        // ...must equal what commit writes.
        c.commit_into(&mut buf, rect());
        for y in 0..32 {
            for x in 0..32 {
                assert_eq!(buf.get(x, y), preview[(y * 32 + x) as usize], "at ({x},{y})");
            }
        }
    }

    #[test]
    fn eraser_coat_full_coverage_is_exact_hard_erase() {
        // ADR 0008: the Eraser rides the coat, and hard erase must stay pixel-identical —
        // coverage 255 resolves to exactly TRANSPARENT, whatever was under it and whatever
        // color the ctx froze (the Eraser ignores its color).
        let mut k = ctx(ToolKind::Eraser);
        k.color = Rgba8::new(9, 9, 9, 77); // must be ignored
        let mut c = StrokeCoat::new(rect(), k);
        c.segment(None, Point::new(4, 8), Point::new(20, 8));
        c.segment(None, Point::new(20, 8), Point::new(4, 8)); // scrubbing must not matter
        for &under in &[Rgba8::WHITE, Rgba8::new(1, 2, 3, 4), Rgba8::new(200, 0, 0, 128)] {
            assert_eq!(c.resolve(10, 8, under), Rgba8::TRANSPARENT, "full-coverage erase of {under:?}");
        }
        // Identity where the stroke never passed, and on already-transparent pixels.
        assert_eq!(c.resolve(10, 20, Rgba8::WHITE), Rgba8::WHITE);
        assert_eq!(c.resolve(10, 8, Rgba8::TRANSPARENT), Rgba8::TRANSPARENT);
    }

    #[test]
    fn eraser_coat_fractional_coverage_scales_alpha_and_keeps_rgb() {
        // The AA substrate: partial coverage removes a proportional share of the pixel's alpha
        // and keeps its RGB (straight alpha — no color shift on the erased rim).
        let c = StrokeCoat::new(rect(), ctx(ToolKind::Eraser));
        let mut c = c;
        c.raise(None, 5, 5, 128);
        let out = c.resolve(5, 5, Rgba8::new(10, 20, 30, 200));
        assert_eq!((out.r, out.g, out.b), (10, 20, 30), "RGB survives a partial erase");
        assert_eq!(out.a, 100, "alpha 200 at coverage 128 → (200·(255−128)+127)/255 = 100");
        // Coverage 0 → untouched; coverage max-combines like every coat (re-raising is free).
        c.raise(None, 5, 5, 90);
        assert_eq!(c.cover_at(5, 5), 128, "raise is max-combine, never additive");
    }

    #[test]
    fn eraser_commit_matches_resolve_bit_for_bit() {
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::Eraser));
        c.segment(None, Point::new(8, 16), Point::new(24, 16));
        c.raise(None, 2, 2, 100); // a fractional (AA-style) rim pixel rides along
        let mut buf = crate::buffer::RgbaBuffer::new(32, 32);
        buf.fill_all(Rgba8::new(40, 40, 40, 220));
        let preview: Vec<Rgba8> =
            (0..32 * 32).map(|i| c.resolve(i % 32, i / 32, buf.get(i % 32, i / 32))).collect();
        c.commit_into(&mut buf, rect());
        for y in 0..32 {
            for x in 0..32 {
                assert_eq!(buf.get(x, y), preview[(y * 32 + x) as usize], "at ({x},{y})");
            }
        }
    }

    // ---- CoatShape: the packed coverage a Repeat record keeps (ADR 0044) ----

    fn cover_of(c: &StrokeCoat) -> Vec<u8> {
        (0..32 * 32).map(|i| c.cover_at(i % 32, i / 32)).collect()
    }

    #[test]
    fn run_packing_round_trips_and_stays_near_raw_at_worst() {
        let cases: Vec<Vec<u8>> = vec![
            vec![],
            vec![7],
            vec![1, 2, 3, 4, 5],
            vec![9; 3],
            vec![9; 129],
            vec![9; 130],
            vec![0; 300_000],
            (0..1000u32).map(|i| (i * 37 % 251) as u8).collect(), // no runs at all
            [vec![1, 2], vec![5; 40], vec![3], vec![0; 500], vec![8, 8]].concat(),
        ];
        for raw in cases {
            let packed = pack_runs(&raw);
            assert_eq!(unpack_runs(&packed, raw.len()), raw);
            assert!(packed.len() <= raw.len() + raw.len() / 128 + 1, "{} -> {}", raw.len(), packed.len());
        }
        assert_eq!(pack_runs(&vec![0; 300_000]).len(), 6, "one long run is one token");
        // Malformed or short input is total: zeros for the rest, never a panic.
        assert_eq!(unpack_runs(&[0x05, 1, 2], 4), vec![1, 2, 0, 0]);
        assert_eq!(unpack_runs(&[0xFF, 1], 3), vec![0, 0, 0]);
        assert_eq!(unpack_runs(&[0x80], 3), vec![0, 0, 0]);
    }

    #[test]
    fn shape_round_trips_a_hard_and_an_aa_stroke_exactly() {
        for aa in [false, true] {
            let mut k = ctx(ToolKind::Eraser);
            k.size = 7;
            k.aa = aa;
            let mut c = StrokeCoat::new(rect(), k.clone());
            c.segment(None, Point::new(6, 9), Point::new(22, 20));
            let shape = c.shape().expect("the stroke covered pixels");
            assert_eq!(shape.bits, !aa, "a hard stroke packs as bits, an AA one as bytes");
            let back = StrokeCoat::from_shape(rect(), k, &shape, None);
            assert_eq!(cover_of(&back), cover_of(&c));
            assert_eq!(back.bbox(), c.bbox());
        }
        assert!(StrokeCoat::new(rect(), ctx(ToolKind::Eraser)).shape().is_none(), "nothing covered, nothing kept");
    }

    #[test]
    fn shape_is_small_and_canvas_relative() {
        // A hard size-8 stroke across a 512-wide canvas: a few hundred bytes, not 256 KiB.
        let big = IRect::new(512, 512, 512, 512); // the canvas window inside its gutter
        let mut k = ctx(ToolKind::Eraser);
        k.size = 8;
        let mut c = StrokeCoat::new(big, k.clone());
        c.segment(None, Point::new(522, 700), Point::new(1000, 700));
        let shape = c.shape().unwrap();
        assert!(shape.retained_bytes() < 512, "got {}", shape.retained_bytes());
        assert_eq!((shape.x, shape.y), (7, 185), "canvas pixels, not storage ones");
        // Re-applied on a canvas whose gutter origin moved, it lands on the same canvas pixels;
        // on a smaller canvas the part past the edge is dropped.
        let moved = StrokeCoat::from_shape(IRect::new(100, 100, 512, 512), k.clone(), &shape, None);
        assert_eq!(moved.cover_at(110, 288), 255);
        assert_eq!(moved.cover_at(522, 700), 0);
        let small = StrokeCoat::from_shape(IRect::new(0, 0, 64, 512), k, &shape, None);
        assert_eq!(small.cover_at(20, 188), 255);
        assert_eq!(small.bbox().unwrap().right(), 64);
    }

    #[test]
    fn from_shape_honors_the_selection() {
        let mut c = StrokeCoat::new(rect(), ctx(ToolKind::Eraser));
        c.segment(None, Point::new(4, 8), Point::new(20, 8));
        let shape = c.shape().unwrap();
        let sel = Mask::from_plot(32, 32, |plot| crate::raster::rect_filled(Point::new(0, 0), Point::new(9, 31), plot));
        let clipped = StrokeCoat::from_shape(rect(), ctx(ToolKind::Eraser), &shape, Some(&sel));
        assert_eq!(clipped.cover_at(6, 8), 255);
        assert_eq!(clipped.cover_at(12, 8), 0, "outside the live selection");
    }
}
