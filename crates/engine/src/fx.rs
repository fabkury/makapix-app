//! Effects (ADR 0064): looks attached to a layer and redrawn from its pixels as they change.
//!
//! An [`Effect`] is a pure function `buffer -> buffer`; a layer's list is applied in order
//! ([`apply`]). Nothing here knows about documents, sessions, or undo: `document::Layer` owns
//! the list and a self-validating cache of the result (its *look*), and the compositor reads the
//! look in place of the pixels.
//!
//! One text form, the **spec**, serves the DSL, the `.mkpx` file, the content hash, and the
//! state JSON: comma-separated tokens whose first is the kind (`outline,#000000FF,outside,
//! round,1`). It is canonical: [`Effect::spec`] of a parsed spec is byte-identical for equal
//! effects, which the file's byte determinism relies on.
//!
//! Effects are computed over the whole storage buffer, gutter included, so a look does not
//! change when its layer is moved partly off the canvas; the display crops it at the canvas edge.

use crate::buffer::RgbaBuffer;
use crate::color::{self, Rgba8};
use crate::document::BlendMode;
use crate::geom::{IRect, Point};
use crate::tool::{self, DitherKind, GradientKind, Stop};
use crate::util::Hasher;
use std::sync::Arc;

/// Effects one layer may carry (user decision, ADR 0064).
pub const MAX_EFFECTS: usize = 16;
/// Outline width cap, as the Outline tool's.
pub const MAX_OUTLINE_WIDTH: u8 = 64;
/// Drop shadow offset cap per axis (a full canvas).
pub const MAX_SHADOW_OFFSET: i32 = 512;
/// Gradient overlay: stops per gradient, and how far (canvas pixels) an endpoint may lie.
pub const MAX_GRADIENT_STOPS: usize = 16;
pub const MAX_GRADIENT_COORD: i32 = 2048;
/// Colors a Palettize effect carries (a palette's cap).
pub const MAX_PALETTIZE_COLORS: usize = 256;

#[derive(Clone, Debug, PartialEq)]
pub enum EffectKind {
    /// A ring of `color` around (or just inside) the layer's content: `width` steps of the
    /// 4-neighborhood (`square == false`, round corners) or the 8-neighborhood. Content is every
    /// pixel whose alpha is above zero. The ring is written, not blended.
    Outline { color: Rgba8, inside: bool, square: bool, width: u8 },
    /// The content's silhouette in `color`, shifted by `(dx, dy)`, under the content. Hard-edged:
    /// a shadow pixel's alpha is the content pixel's alpha times the color's alpha.
    Shadow { color: Rgba8, dx: i32, dy: i32 },
    /// `color` laid over the layer's own pixels with a blend mode; the color's alpha is the
    /// overlay's opacity. A pixel keeps its alpha, so the layer's shape never changes.
    ColorOverlay { color: Rgba8, blend: BlendMode },
    /// A gradient laid over the layer's own pixels, like [`ColorOverlay`](Self::ColorOverlay).
    /// The endpoints are canvas coordinates (the Gradient tool's drag); a stop is a color and
    /// its position in thousandths. The dither is anchored to the canvas, as the tool's is.
    GradientOverlay {
        kind: GradientKind,
        p0: (i32, i32),
        p1: (i32, i32),
        opacity: u8,
        blend: BlendMode,
        smooth: bool,
        dither: DitherKind,
        stops: Vec<(Rgba8, u16)>,
    },
    /// The HSV adjustment: hue in tenths of a degree, saturation and value in thousandths.
    Hsv { h: i32, s: i32, v: i32 },
    /// The Levels adjustment: black point, gamma in thousandths, white point.
    Levels { lo: u8, gamma: i32, hi: u8 },
    /// Brightness (-255..255) and contrast (a multiplier in thousandths, 1000 = unchanged).
    BrightnessContrast { brightness: i32, contrast: i32 },
    Invert,
    /// Every pixel snapped to a palette. `colors` is that palette as the Effect last saw it;
    /// `palette` is the index of the document palette it follows (the session keeps `colors`
    /// equal to it), or -1 once that palette is gone and the colors are simply kept.
    Palettize { palette: i32, dither: bool, colors: Arc<[Rgba8]> },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Effect {
    /// A switched-off effect stays in the list and in the file, and draws nothing.
    pub on: bool,
    pub kind: EffectKind,
}

impl EffectKind {
    /// The kind token: the first token of a spec, and the name the shell shows a translation for.
    pub fn name(&self) -> &'static str {
        match self {
            EffectKind::Outline { .. } => "outline",
            EffectKind::Shadow { .. } => "shadow",
            EffectKind::ColorOverlay { .. } => "color",
            EffectKind::GradientOverlay { .. } => "gradient",
            EffectKind::Hsv { .. } => "hsv",
            EffectKind::Levels { .. } => "levels",
            EffectKind::BrightnessContrast { .. } => "bc",
            EffectKind::Invert => "invert",
            EffectKind::Palettize { .. } => "palettize",
        }
    }

    /// The canonical spec (see the module doc).
    pub fn spec(&self) -> String {
        match self {
            EffectKind::ColorOverlay { color, blend } => return format!("color,{},{}", color.to_hex(), blend.name()),
            EffectKind::GradientOverlay { kind, p0, p1, opacity, blend, smooth, dither, stops } => {
                let mut s = format!(
                    "gradient,{},{},{},{},{},{},{},{},{}",
                    kind.token(),
                    p0.0,
                    p0.1,
                    p1.0,
                    p1.1,
                    opacity,
                    blend.name(),
                    if *smooth { "smooth" } else { "linear" },
                    dither.to_dsl()
                );
                for (c, t) in stops {
                    s.push_str(&format!(",{}@{}", c.to_hex(), t));
                }
                return s;
            }
            EffectKind::Hsv { h, s, v } => return format!("hsv,{},{},{}", h, s, v),
            EffectKind::Levels { lo, gamma, hi } => return format!("levels,{},{},{}", lo, gamma, hi),
            EffectKind::BrightnessContrast { brightness, contrast } => return format!("bc,{},{}", brightness, contrast),
            EffectKind::Invert => return "invert".to_string(),
            EffectKind::Palettize { palette, dither, colors } => {
                let mut s = format!("palettize,{},{}", palette, if *dither { "dither" } else { "plain" });
                for c in colors.iter() {
                    s.push(',');
                    s.push_str(&c.to_hex());
                }
                return s;
            }
            _ => {}
        }
        match *self {
            EffectKind::Outline { color, inside, square, width } => format!(
                "outline,{},{},{},{}",
                color.to_hex(),
                if inside { "inside" } else { "outside" },
                if square { "square" } else { "round" },
                width
            ),
            EffectKind::Shadow { color, dx, dy } => format!("shadow,{},{},{}", color.to_hex(), dx, dy),
            _ => unreachable!("handled above"),
        }
    }

    /// Parse spec tokens (already split on commas, trimmed). Strict: scripts fail loudly. Values
    /// are clamped to their ranges so every parsed effect is one the engine can draw.
    pub fn parse(tokens: &[&str]) -> Result<EffectKind, String> {
        let kind = *tokens.first().ok_or("effect needs a kind")?;
        let arg = |i: usize| -> Result<&str, String> {
            tokens.get(i).copied().ok_or_else(|| format!("effect '{}' needs argument {}", kind, i))
        };
        let color = |i: usize| -> Result<Rgba8, String> {
            Rgba8::from_hex(arg(i)?).ok_or_else(|| format!("effect '{}': bad color '{}'", kind, tokens[i]))
        };
        let int = |i: usize| -> Result<i32, String> {
            arg(i)?.parse::<i32>().map_err(|_| format!("effect '{}': bad number '{}'", kind, tokens[i]))
        };
        let blend = |i: usize| -> Result<BlendMode, String> {
            BlendMode::from_name(arg(i)?).ok_or_else(|| format!("effect '{}': bad blend mode '{}'", kind, tokens[i]))
        };
        let want = |n: usize| -> Result<(), String> {
            if tokens.len() == n {
                Ok(())
            } else {
                Err(format!("effect '{}' takes {} arguments, got {}", kind, n - 1, tokens.len() - 1))
            }
        };
        match kind {
            "outline" => {
                want(5)?;
                let inside = match arg(2)? {
                    "inside" => true,
                    "outside" => false,
                    o => return Err(format!("outline: 'inside' or 'outside', got '{}'", o)),
                };
                let square = match arg(3)? {
                    "square" => true,
                    "round" => false,
                    o => return Err(format!("outline: 'round' or 'square', got '{}'", o)),
                };
                let width = int(4)?.clamp(1, MAX_OUTLINE_WIDTH as i32) as u8;
                Ok(EffectKind::Outline { color: color(1)?, inside, square, width })
            }
            "shadow" => {
                want(4)?;
                let lim = MAX_SHADOW_OFFSET;
                Ok(EffectKind::Shadow { color: color(1)?, dx: int(2)?.clamp(-lim, lim), dy: int(3)?.clamp(-lim, lim) })
            }
            "color" => {
                want(3)?;
                Ok(EffectKind::ColorOverlay { color: color(1)?, blend: blend(2)? })
            }
            "gradient" => {
                if tokens.len() < 12 {
                    return Err("gradient: kind, x0, y0, x1, y1, opacity, blend, linear|smooth, dither, then 2 or more stops".into());
                }
                let gk = GradientKind::parse(arg(1)?).ok_or_else(|| format!("gradient: bad kind '{}'", tokens[1]))?;
                let lim = MAX_GRADIENT_COORD;
                let pt = |i: usize| -> Result<(i32, i32), String> { Ok((int(i)?.clamp(-lim, lim), int(i + 1)?.clamp(-lim, lim))) };
                let smooth = match arg(8)? {
                    "smooth" => true,
                    "linear" => false,
                    o => return Err(format!("gradient: 'linear' or 'smooth', got '{}'", o)),
                };
                let dither = DitherKind::parse(arg(9)?).ok_or_else(|| format!("gradient: bad dither '{}'", tokens[9]))?;
                let mut stops = Vec::new();
                for tok in &tokens[10..] {
                    let (c, t) = tok.split_once('@').ok_or_else(|| format!("gradient: stop '{}' needs @position", tok))?;
                    let c = Rgba8::from_hex(c).ok_or_else(|| format!("gradient: bad stop color '{}'", c))?;
                    let t = t.parse::<i32>().map_err(|_| format!("gradient: bad stop position '{}'", t))?;
                    stops.push((c, t.clamp(0, 1000) as u16));
                }
                if stops.len() > MAX_GRADIENT_STOPS {
                    return Err(format!("gradient: at most {} stops", MAX_GRADIENT_STOPS));
                }
                Ok(EffectKind::GradientOverlay {
                    kind: gk,
                    p0: pt(2)?,
                    p1: pt(4)?,
                    opacity: int(6)?.clamp(0, 255) as u8,
                    blend: blend(7)?,
                    smooth,
                    dither,
                    stops,
                })
            }
            "hsv" => {
                want(4)?;
                Ok(EffectKind::Hsv { h: int(1)?.clamp(-1800, 1800), s: int(2)?.clamp(-1000, 1000), v: int(3)?.clamp(-1000, 1000) })
            }
            "levels" => {
                want(4)?;
                let lo = int(1)?.clamp(0, 254);
                let hi = int(3)?.clamp(lo + 1, 255);
                Ok(EffectKind::Levels { lo: lo as u8, gamma: int(2)?.clamp(100, 10_000), hi: hi as u8 })
            }
            "bc" => {
                want(3)?;
                Ok(EffectKind::BrightnessContrast { brightness: int(1)?.clamp(-255, 255), contrast: int(2)?.clamp(0, 4000) })
            }
            "invert" => {
                want(1)?;
                Ok(EffectKind::Invert)
            }
            "palettize" => {
                if tokens.len() < 3 {
                    return Err("palettize: palette index, plain|dither, then the colors".into());
                }
                let dither = match arg(2)? {
                    "dither" => true,
                    "plain" => false,
                    o => return Err(format!("palettize: 'plain' or 'dither', got '{}'", o)),
                };
                let mut colors = Vec::new();
                for tok in &tokens[3..] {
                    colors.push(Rgba8::from_hex(tok).ok_or_else(|| format!("palettize: bad color '{}'", tok))?);
                }
                if colors.len() > MAX_PALETTIZE_COLORS {
                    return Err(format!("palettize: at most {} colors", MAX_PALETTIZE_COLORS));
                }
                Ok(EffectKind::Palettize { palette: int(1)?.clamp(-1, 255), dither, colors: colors.into() })
            }
            other => Err(format!("unknown effect '{}'", other)),
        }
    }

    /// [`parse`](Self::parse) of a whole comma-separated spec string.
    pub fn parse_spec(spec: &str) -> Result<EffectKind, String> {
        let toks: Vec<&str> = spec.split(',').map(|t| t.trim()).collect();
        EffectKind::parse(&toks)
    }

    fn apply(&self, src: &RgbaBuffer) -> RgbaBuffer {
        match self {
            EffectKind::Outline { color, inside, square, width } => outline(src, *color, *inside, *square, *width),
            EffectKind::Shadow { color, dx, dy } => shadow(src, *color, *dx, *dy),
            EffectKind::ColorOverlay { color, blend } => {
                let (color, blend) = (*color, *blend);
                map_pixels(src, |_, _, p| lay_over(p, color, blend, 255))
            }
            EffectKind::GradientOverlay { kind, p0, p1, opacity, blend, smooth, dither, stops } => {
                let o = origin_of(src);
                let mut sorted: Vec<Stop> = stops.iter().map(|&(c, t)| Stop::new(c, t as f32 / 1000.0)).collect();
                if sorted.len() < 2 {
                    return src.clone(); // nothing to interpolate between
                }
                sorted.sort_by(|a, b| a.t.total_cmp(&b.t));
                let (a, b) = (Point::new(o.x + p0.0, o.y + p0.1), Point::new(o.x + p1.0, o.y + p1.1));
                let d = dither.at(o);
                map_pixels(src, |x, y, p| {
                    let g = tool::gradient_eval_sorted(*kind, &sorted, a, b, x, y, *smooth, d);
                    lay_over(p, g, *blend, *opacity)
                })
            }
            EffectKind::Hsv { h, s, v } => {
                let (dh, ds, dv) = (*h as f32 / 10.0, *s as f32 / 1000.0, *v as f32 / 1000.0);
                map_pixels(src, |_, _, p| color::hsv_shift(p, dh, ds, dv))
            }
            EffectKind::Levels { lo, gamma, hi } => {
                let lut = color::levels_lut(*lo, *gamma, *hi);
                map_pixels(src, |_, _, p| color::apply_levels_lut(p, &lut))
            }
            EffectKind::BrightnessContrast { brightness, contrast } => {
                let (db, cf) = (*brightness, *contrast as f32 / 1000.0);
                map_pixels(src, |_, _, p| color::brightness_contrast(p, db, cf))
            }
            EffectKind::Invert => map_pixels(src, |_, _, p| color::invert(p)),
            EffectKind::Palettize { dither, colors, .. } => match tool::Palettizer::new(colors, *dither, origin_of(src)) {
                Some(mut pz) => map_pixels(src, |x, y, p| pz.map(x, y, p)),
                None => src.clone(), // an empty palette changes nothing
            },
        }
    }
}

impl Effect {
    pub fn new(kind: EffectKind) -> Effect {
        Effect { on: true, kind }
    }
}

/// Shift every position an Effect list holds in canvas coordinates by `(dx, dy)`: today the
/// endpoints of a Gradient overlay. Called when a whole layer is moved, so an overlay travels
/// with the pixels it tints.
pub fn translate(effects: &mut [Effect], dx: i32, dy: i32) {
    let lim = MAX_GRADIENT_COORD;
    for e in effects.iter_mut() {
        if let EffectKind::GradientOverlay { p0, p1, .. } = &mut e.kind {
            for p in [p0, p1] {
                *p = ((p.0 + dx).clamp(-lim, lim), (p.1 + dy).clamp(-lim, lim));
            }
        }
    }
}

/// Whether any effect of the list draws: the test for "this layer has a look of its own".
pub fn any_on(effects: &[Effect]) -> bool {
    effects.iter().any(|e| e.on)
}

/// Feed the list into a hash: the switch and the canonical spec of every effect, in order.
pub fn hash_into(effects: &[Effect], h: &mut Hasher) {
    h.write_u32(effects.len() as u32);
    for e in effects {
        h.write(&[e.on as u8]);
        let s = e.kind.spec();
        h.write_u32(s.len() as u32);
        h.write(s.as_bytes());
    }
}

/// The look: `src` with every switched-on effect applied in list order. With none on, a cheap
/// (copy-on-write) clone of `src`.
pub fn apply(src: &RgbaBuffer, effects: &[Effect]) -> RgbaBuffer {
    let mut cur = src.clone();
    for e in effects.iter().filter(|e| e.on) {
        cur = e.kind.apply(&cur);
    }
    cur
}

/// The list as a JSON array for the state probe: `[{"on":true,"spec":"outline,…"}, …]`.
pub fn json(effects: &[Effect]) -> String {
    let mut s = String::from("[");
    for (i, e) in effects.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        s.push_str(&format!("{{\"on\":{},\"spec\":\"{}\"}}", e.on, e.kind.spec()));
    }
    s.push(']');
    s
}

// ---- Per-pixel effects ----

/// The storage coordinate of canvas (0, 0) for a layer buffer: the gutter is a full canvas on
/// every side (`Document::gutter_for`), so storage is three canvases wide and tall.
fn origin_of(buf: &RgbaBuffer) -> Point {
    Point::new((buf.width() / 3) as i32, (buf.height() / 3) as i32)
}

/// `src` with every content pixel (alpha above zero) replaced by `f(x, y, pixel)`, in storage
/// coordinates. Copy-on-write: tiles `f` leaves alone stay shared with `src`.
fn map_pixels(src: &RgbaBuffer, mut f: impl FnMut(i32, i32, Rgba8) -> Rgba8) -> RgbaBuffer {
    let mut out = src.clone();
    let Some(b) = src.opaque_bounds() else { return out };
    for y in b.y..b.bottom() {
        for x in b.x..b.right() {
            let p = src.get(x, y);
            if p.a == 0 {
                continue;
            }
            let q = f(x, y, p);
            if q != p {
                out.set(x, y, q);
            }
        }
    }
    out
}

/// One pixel of an overlay: `top` laid over the pixel's color with a blend mode and opacity,
/// the pixel's own alpha kept. The pixel is treated as opaque for the blend, so the overlay
/// tints it in full and the layer's edge softness is untouched.
fn lay_over(p: Rgba8, top: Rgba8, blend: BlendMode, opacity: u8) -> Rgba8 {
    let c = color::composite(blend, top, Rgba8::rgb(p.r, p.g, p.b), opacity);
    Rgba8::new(c.r, c.g, c.b, p.a)
}

// ---- Outline ----

/// Distance (capped at `cap`) from every cell of a `w × h` grid to the nearest seed cell, in
/// steps of the 4-neighborhood (L1) or, with `square`, the 8-neighborhood (L∞). The classic
/// two-pass chamfer, exact for both metrics, O(cells) whatever the distance: `n` morphological
/// steps of the Outline tool are exactly "distance ≤ n". `edge_is_seed` treats everything beyond
/// the grid as seeds (an erosion sees the outside of the buffer as empty).
fn distance(seed: &[bool], w: usize, h: usize, square: bool, cap: u16, edge_is_seed: bool) -> Vec<u16> {
    let far = cap.saturating_add(1);
    let mut d: Vec<u16> = seed.iter().map(|&s| if s { 0 } else { far }).collect();
    let outside = if edge_is_seed { 0u16 } else { far };
    let at = |d: &[u16], x: isize, y: isize| -> u16 {
        if x < 0 || y < 0 || x >= w as isize || y >= h as isize {
            outside
        } else {
            d[y as usize * w + x as usize]
        }
    };
    for y in 0..h as isize {
        for x in 0..w as isize {
            let i = y as usize * w + x as usize;
            if d[i] == 0 {
                continue;
            }
            let mut m = at(&d, x - 1, y).min(at(&d, x, y - 1));
            if square {
                m = m.min(at(&d, x - 1, y - 1)).min(at(&d, x + 1, y - 1));
            }
            d[i] = d[i].min(m.saturating_add(1)).min(far);
        }
    }
    for y in (0..h as isize).rev() {
        for x in (0..w as isize).rev() {
            let i = y as usize * w + x as usize;
            if d[i] == 0 {
                continue;
            }
            let mut m = at(&d, x + 1, y).min(at(&d, x, y + 1));
            if square {
                m = m.min(at(&d, x + 1, y + 1)).min(at(&d, x - 1, y + 1));
            }
            d[i] = d[i].min(m.saturating_add(1)).min(far);
        }
    }
    d
}

fn outline(src: &RgbaBuffer, color: Rgba8, inside: bool, square: bool, width: u8) -> RgbaBuffer {
    let mut out = src.clone();
    let Some(bounds) = src.opaque_bounds() else { return out };
    let width = width.clamp(1, MAX_OUTLINE_WIDTH) as i32;
    let full = IRect::new(0, 0, src.width(), src.height());
    // The work window: the content's bounds, grown by the ring for an outside outline.
    let grow = if inside { 0 } else { width };
    let win = IRect::new(
        bounds.x - grow,
        bounds.y - grow,
        bounds.w + 2 * grow as u32,
        bounds.h + 2 * grow as u32,
    )
    .intersect(&full);
    let (w, h) = (win.w as usize, win.h as usize);
    let mut mask = vec![false; w * h];
    for y in 0..h {
        for x in 0..w {
            mask[y * w + x] = src.get(win.x + x as i32, win.y + y as i32).a > 0;
        }
    }
    if inside {
        // Distance to the nearest empty pixel. The window is the content's exact bounds, so
        // everything beyond it is empty (or beyond the buffer, which counts as empty too).
        let empty: Vec<bool> = mask.iter().map(|&m| !m).collect();
        let d = distance(&empty, w, h, square, width as u16, true);
        for y in 0..h {
            for x in 0..w {
                let i = y * w + x;
                if mask[i] && d[i] as i32 <= width {
                    out.set(win.x + x as i32, win.y + y as i32, color);
                }
            }
        }
    } else {
        let d = distance(&mask, w, h, square, width as u16, false);
        for y in 0..h {
            for x in 0..w {
                let i = y * w + x;
                if !mask[i] && d[i] as i32 <= width {
                    out.set(win.x + x as i32, win.y + y as i32, color);
                }
            }
        }
    }
    out
}

// ---- Drop shadow ----

fn shadow(src: &RgbaBuffer, color: Rgba8, dx: i32, dy: i32) -> RgbaBuffer {
    let mut out = src.clone();
    if color.a == 0 || (dx == 0 && dy == 0) {
        return out; // nothing shows: the shadow is transparent or wholly under its content
    }
    let Some(b) = src.opaque_bounds() else { return out };
    let (bw, bh) = (src.width() as i32, src.height() as i32);
    for y in b.y..b.bottom() {
        for x in b.x..b.right() {
            let p = src.get(x, y);
            if p.a == 0 {
                continue;
            }
            let (tx, ty) = (x + dx, y + dy);
            if tx < 0 || ty < 0 || tx >= bw || ty >= bh {
                continue;
            }
            let a = ((color.a as u32 * p.a as u32 + 127) / 255) as u8;
            let sh = Rgba8::new(color.r, color.g, color.b, a);
            // Each target is written once (the shift is a bijection), so reading `src` there
            // gives the content that lies over this shadow pixel.
            out.set(tx, ty, color::over(src.get(tx, ty), sh));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dot(w: u32, h: u32, pts: &[(i32, i32)]) -> RgbaBuffer {
        let mut b = RgbaBuffer::new(w, h);
        for &(x, y) in pts {
            b.set(x, y, Rgba8::WHITE);
        }
        b
    }

    /// The Outline tool's own algorithm (iterated one-step dilate/erode), kept here as the
    /// oracle the distance transform must match.
    fn outline_by_steps(src: &RgbaBuffer, color: Rgba8, inside: bool, square: bool, width: u8) -> RgbaBuffer {
        let (w, h) = (src.width() as i32, src.height() as i32);
        let idx = |x: i32, y: i32| (y * w + x) as usize;
        let mut mask = vec![false; (w * h) as usize];
        for y in 0..h {
            for x in 0..w {
                mask[idx(x, y)] = src.get(x, y).a > 0;
            }
        }
        let step = |s: &[bool], dilate: bool| -> Vec<bool> {
            let mut o = vec![false; s.len()];
            let at = |x: i32, y: i32| x >= 0 && y >= 0 && x < w && y < h && s[idx(x, y)];
            for y in 0..h {
                for x in 0..w {
                    let mut n = vec![at(x - 1, y), at(x + 1, y), at(x, y - 1), at(x, y + 1)];
                    if square {
                        n.extend([at(x - 1, y - 1), at(x + 1, y - 1), at(x - 1, y + 1), at(x + 1, y + 1)]);
                    }
                    let me = s[idx(x, y)];
                    o[idx(x, y)] = if dilate { me || n.iter().any(|&b| b) } else { me && n.iter().all(|&b| b) };
                }
            }
            o
        };
        let mut g = mask.clone();
        for _ in 0..width {
            g = step(&g, !inside);
        }
        let mut out = src.clone();
        for y in 0..h {
            for x in 0..w {
                let i = idx(x, y);
                if if inside { mask[i] && !g[i] } else { g[i] && !mask[i] } {
                    out.set(x, y, color);
                }
            }
        }
        out
    }

    #[test]
    fn outline_matches_the_stepwise_oracle_on_random_content() {
        let mut rng = crate::util::SeededRng::new(0xF00D_FACE);
        for trial in 0..60u32 {
            let w = 4 + (rng.next_u64() % 40) as u32;
            let h = 4 + (rng.next_u64() % 40) as u32;
            let mut b = RgbaBuffer::new(w, h);
            for _ in 0..(1 + rng.next_u64() % 5) {
                let r = IRect::new(
                    (rng.next_u64() % w as u64) as i32,
                    (rng.next_u64() % h as u64) as i32,
                    1 + (rng.next_u64() % 12) as u32,
                    1 + (rng.next_u64() % 12) as u32,
                );
                b.fill_rect(r, Rgba8::new(10, 200, 30, 1 + (rng.next_u64() % 255) as u8));
            }
            for _ in 0..(rng.next_u64() % 20) {
                b.set((rng.next_u64() % w as u64) as i32, (rng.next_u64() % h as u64) as i32, Rgba8::TRANSPARENT);
            }
            let inside = trial % 2 == 0;
            let square = trial % 3 == 0;
            let width = 1 + (rng.next_u64() % 5) as u8;
            let c = Rgba8::rgb(255, 0, 255);
            let got = outline(&b, c, inside, square, width);
            let want = outline_by_steps(&b, c, inside, square, width);
            assert_eq!(
                got.content_hash_uncached(),
                want.content_hash_uncached(),
                "trial {} ({}x{}, inside {}, square {}, width {})",
                trial,
                w,
                h,
                inside,
                square,
                width
            );
        }
    }

    #[test]
    fn outline_round_is_a_plus_and_square_is_a_box() {
        let b = dot(9, 9, &[(4, 4)]);
        let c = Rgba8::rgb(1, 2, 3);
        let round = outline(&b, c, false, false, 1);
        assert_eq!(round.get(3, 4), c);
        assert_eq!(round.get(4, 3), c);
        assert_eq!(round.get(3, 3), Rgba8::TRANSPARENT, "no diagonal for the 4-neighborhood");
        assert_eq!(round.get(4, 4), Rgba8::WHITE, "the content is untouched");
        let square = outline(&b, c, false, true, 1);
        assert_eq!(square.get(3, 3), c);
        assert_eq!(square.get(2, 4), Rgba8::TRANSPARENT);
    }

    #[test]
    fn shadow_lies_under_the_content_and_scales_alpha() {
        let mut b = RgbaBuffer::new(8, 8);
        b.set(2, 2, Rgba8::WHITE);
        b.set(3, 2, Rgba8::new(255, 255, 255, 128));
        let s = shadow(&b, Rgba8::new(0, 0, 0, 200), 1, 0);
        assert_eq!(s.get(2, 2), Rgba8::WHITE);
        // (3,2) holds half-transparent content over the shadow of the opaque (2,2).
        assert_eq!(s.get(3, 2), color::over(Rgba8::new(255, 255, 255, 128), Rgba8::new(0, 0, 0, 200)));
        // (4,2) is the shadow of the half-transparent pixel alone.
        assert_eq!(s.get(4, 2), Rgba8::new(0, 0, 0, ((200u32 * 128 + 127) / 255) as u8));
        assert_eq!(shadow(&b, Rgba8::BLACK, 0, 0).content_hash_uncached(), b.content_hash_uncached());
    }

    #[test]
    fn effects_apply_in_list_order() {
        let b = dot(12, 12, &[(5, 5)]);
        let o = Effect::new(EffectKind::Outline { color: Rgba8::rgb(255, 0, 0), inside: false, square: false, width: 1 });
        let s = Effect::new(EffectKind::Shadow { color: Rgba8::BLACK, dx: 3, dy: 0 });
        let outline_then_shadow = apply(&b, &[o.clone(), s.clone()]);
        let shadow_then_outline = apply(&b, &[s.clone(), o.clone()]);
        assert_ne!(outline_then_shadow.content_hash_uncached(), shadow_then_outline.content_hash_uncached());
        // Outline first: the shadow is the outlined shape's, so (9,5) (the shifted right arm) is black.
        assert_eq!(outline_then_shadow.get(9, 5), Rgba8::BLACK);
        // Shadow first: the outline also rings the shadow, so (9,5) is red.
        assert_eq!(shadow_then_outline.get(9, 5), Rgba8::rgb(255, 0, 0));
        let mut off = o.clone();
        off.on = false;
        assert_eq!(apply(&b, &[off]).content_hash_uncached(), b.content_hash_uncached());
    }

    fn fx1(src: &RgbaBuffer, spec: &str) -> RgbaBuffer {
        apply(src, &[Effect::new(EffectKind::parse_spec(spec).unwrap())])
    }

    /// A 12×12 canvas (36×36 storage) with a 4×4 block at canvas (2,2), half of it translucent.
    fn block() -> (RgbaBuffer, Point) {
        let mut b = RgbaBuffer::new(36, 36);
        let o = origin_of(&b);
        b.fill_rect(IRect::new(o.x + 2, o.y + 2, 4, 2), Rgba8::rgb(200, 100, 50));
        b.fill_rect(IRect::new(o.x + 2, o.y + 4, 4, 2), Rgba8::new(200, 100, 50, 128));
        (b, o)
    }

    #[test]
    fn overlays_tint_the_pixels_and_keep_the_shape() {
        let (b, o) = block();
        let full = fx1(&b, "color,#0000FFFF,Normal");
        assert_eq!(full.get(o.x + 2, o.y + 2), Rgba8::rgb(0, 0, 255));
        assert_eq!(full.get(o.x + 2, o.y + 4), Rgba8::new(0, 0, 255, 128), "alpha is the pixel's own");
        assert_eq!(full.get(o.x, o.y), Rgba8::TRANSPARENT, "nothing appears outside the content");
        let half = fx1(&b, "color,#0000FF80,Normal");
        assert_eq!(half.get(o.x + 2, o.y + 2), color::over(Rgba8::new(0, 0, 255, 128), Rgba8::rgb(200, 100, 50)));
        let mul = fx1(&b, "color,#808080FF,Multiply");
        assert_eq!(
            mul.get(o.x + 2, o.y + 2),
            color::composite(BlendMode::Multiply, Rgba8::rgb(128, 128, 128), Rgba8::rgb(200, 100, 50), 255)
        );
        // A gradient across the block: left end red, right end green, exact at the endpoints.
        let g = fx1(&b, "gradient,Linear,2,2,5,2,255,Normal,linear,0,#FF0000FF@0,#00FF00FF@1000");
        assert_eq!(g.get(o.x + 2, o.y + 2), Rgba8::rgb(255, 0, 0));
        assert_eq!(g.get(o.x + 5, o.y + 2), Rgba8::rgb(0, 255, 0));
        assert_eq!(g.get(o.x + 5, o.y + 5).a, 128);
        assert_eq!(fx1(&b, "gradient,Linear,2,2,5,2,0,Normal,linear,0,#FF0000FF@0,#00FF00FF@1000").content_hash_uncached(), b.content_hash_uncached());
    }

    #[test]
    fn adjustments_match_the_destructive_tools() {
        let (b, o) = block();
        let p = Rgba8::rgb(200, 100, 50);
        assert_eq!(fx1(&b, "hsv,1200,-250,100").get(o.x + 2, o.y + 2), color::hsv_shift(p, 120.0, -0.25, 0.1));
        assert_eq!(fx1(&b, "bc,20,1500").get(o.x + 2, o.y + 2), color::brightness_contrast(p, 20, 1.5));
        let lut = color::levels_lut(10, 1400, 240);
        assert_eq!(fx1(&b, "levels,10,1400,240").get(o.x + 2, o.y + 2), color::apply_levels_lut(p, &lut));
        assert_eq!(fx1(&b, "invert").get(o.x + 2, o.y + 4), Rgba8::new(55, 155, 205, 128));
        // Identities change nothing (and share every tile with the source).
        for id in ["hsv,0,0,0", "bc,0,1000", "levels,0,1000,255"] {
            assert_eq!(fx1(&b, id).content_hash_uncached(), b.content_hash_uncached(), "{}", id);
        }
    }

    #[test]
    fn palettize_snaps_to_its_colors_and_an_empty_palette_is_inert() {
        let (b, o) = block();
        let snapped = fx1(&b, "palettize,0,plain,#000000FF,#FFFFFFFF,#C86432FF");
        assert_eq!(snapped.get(o.x + 2, o.y + 2), Rgba8::rgb(200, 100, 50), "an exact entry is kept");
        let bw = fx1(&b, "palettize,0,plain,#000000FF,#FFFFFFFF");
        let c = bw.get(o.x + 2, o.y + 2);
        assert!(c == Rgba8::BLACK || c == Rgba8::WHITE);
        assert_eq!(bw.get(o.x + 2, o.y + 4).a, 128, "alpha is kept");
        assert_eq!(fx1(&b, "palettize,-1,plain").content_hash_uncached(), b.content_hash_uncached());
    }

    #[test]
    fn spec_round_trips_and_is_strict() {
        for spec in [
            "color,#11223344,HardLight",
            "gradient,Radial,-3,4,20,21,200,Screen,smooth,blue,#FF0000FF@0,#00FF0080@500,#0000FFFF@1000",
            "hsv,-1800,1000,-5",
            "levels,3,2500,200",
            "bc,-40,750",
            "invert",
            "palettize,2,dither,#000000FF,#FFFFFFFF",
            "palettize,-1,plain",
        ] {
            let k = EffectKind::parse_spec(spec).unwrap();
            assert_eq!(k.spec(), spec);
        }
        assert_eq!(EffectKind::parse_spec("levels,250,50,10").unwrap().spec(), "levels,250,100,251", "clamped to a drawable Levels");
        assert!(EffectKind::parse_spec("color,#000,Shiny").is_err());
        assert!(EffectKind::parse_spec("gradient,Linear,0,0,1,1,255,Normal,linear,0,#000@0").is_err(), "one stop is not a gradient");
        assert!(EffectKind::parse_spec("gradient,Spiral,0,0,1,1,255,Normal,linear,0,#000@0,#fff@1000").is_err());
        assert!(EffectKind::parse_spec("invert,1").is_err());
        assert!(EffectKind::parse_spec("palettize,0,sometimes").is_err());
        for spec in ["outline,#11223344,inside,square,7", "shadow,#000000C8,-3,12"] {
            let k = EffectKind::parse_spec(spec).unwrap();
            assert_eq!(k.spec(), spec);
        }
        assert_eq!(EffectKind::parse_spec("outline, #000, outside, round, 999").unwrap().spec(), "outline,#000000FF,outside,round,64");
        assert!(EffectKind::parse_spec("outline,#000,sideways,round,1").is_err());
        assert!(EffectKind::parse_spec("outline,#000,inside,round").is_err());
        assert!(EffectKind::parse_spec("glow,#000").is_err());
        assert!(EffectKind::parse_spec("shadow,#000,1,2,3").is_err());
    }
}
