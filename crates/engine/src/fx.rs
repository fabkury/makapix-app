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
/// Gradient overlay: stops per gradient (16 until 2026-12-07; a build from before then refuses
/// a file that holds more), and how far (canvas pixels) an endpoint may lie.
pub const MAX_GRADIENT_STOPS: usize = 32;
pub const MAX_GRADIENT_COORD: i32 = 2048;
/// Transform: how far (canvas pixels) the pivot and the offset may lie, the scale range in
/// thousandths (the Resize tool's 0.1 to 8, widened to 16), and the skew range in thousandths.
pub const MAX_TRANSFORM_COORD: i32 = 2048;
pub const MIN_TRANSFORM_SCALE: i32 = 100;
pub const MAX_TRANSFORM_SCALE: i32 = 16_000;
pub const MAX_TRANSFORM_SKEW: i32 = 4000;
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
    Palettize {
        palette: i32,
        dither: bool,
        colors: Arc<[Rgba8]>,
        /// The uid of the palette followed (`Palette::uid`), 0 for none or not yet bound. A
        /// session matter: the spec, the file, and the hash carry the index only.
        link: u64,
    },
    /// The layer's content moved, scaled, rotated, flipped, and skewed about a pivot, in ONE
    /// resampling (a chain of separate transforms would each soften pixel art). A layer carries
    /// at most one. See [`Transform`].
    Transform(Transform),
}

/// The settings of the Transform effect. A content point `p` lands at
/// `pivot + offset + R(rot) · K(skew) · S(scale, flips) · (p − pivot)`.
///
/// Integers throughout, so the spec is canonical and a redraw is bit-identical on every
/// platform (the trigonometry goes through `util::det_sincos`): the pivot in **half pixels**
/// of canvas coordinates (a content box of even width has its center between two pixels), the
/// offset in pixels, the scales and skews in thousandths, the rotation in milliradians,
/// clockwise. `clean` resamples with cleanEdge (at `clean_width` thousandths) when no axis
/// shrinks; otherwise, and always when shrinking, nearest neighbor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Transform {
    pub pivot2: (i32, i32),
    pub offset: (i32, i32),
    pub scale: (i32, i32),
    pub rot: i32,
    pub skew: (i32, i32),
    pub flip_h: bool,
    pub flip_v: bool,
    pub clean: bool,
    pub clean_width: i32,
}

impl Transform {
    /// The transform that changes nothing, about `pivot2`.
    pub fn identity(pivot2: (i32, i32)) -> Transform {
        Transform {
            pivot2,
            offset: (0, 0),
            scale: (1000, 1000),
            rot: 0,
            skew: (0, 0),
            flip_h: false,
            flip_v: false,
            clean: false,
            clean_width: 1000,
        }
    }

    /// Whether the content is left exactly where and as it is.
    pub fn is_identity(&self) -> bool {
        self.offset == (0, 0) && self.scale == (1000, 1000) && self.rot == 0 && self.skew == (0, 0) && !self.flip_h && !self.flip_v
    }

    /// The linear part `R(rot) · K(skew) · S(scale, flips)`, row-major `[m11, m12, m21, m22]`.
    /// Quarter turns are exact (as the Rotate tool's are): a rounded milliradian value is never
    /// precisely a multiple of π/2, and the drift would walk samples off pixel centers.
    pub fn matrix(&self) -> [f64; 4] {
        let angle = self.rot as f64 / 1000.0;
        let quarter = (angle / std::f64::consts::FRAC_PI_2).round();
        let (sin, cos) = if (angle - quarter * std::f64::consts::FRAC_PI_2).abs() < 2e-3 {
            match (quarter as i64).rem_euclid(4) {
                0 => (0.0, 1.0),
                1 => (1.0, 0.0),
                2 => (0.0, -1.0),
                _ => (-1.0, 0.0),
            }
        } else {
            crate::util::det_sincos(angle)
        };
        let sx = self.scale.0 as f64 / 1000.0 * if self.flip_h { -1.0 } else { 1.0 };
        let sy = self.scale.1 as f64 / 1000.0 * if self.flip_v { -1.0 } else { 1.0 };
        let (kx, ky) = (self.skew.0 as f64 / 1000.0, self.skew.1 as f64 / 1000.0);
        // K = [[1, kx], [ky, 1]], S = diag(sx, sy).
        let (k11, k12, k21, k22) = (sx, kx * sy, ky * sx, sy);
        [cos * k11 - sin * k21, cos * k12 - sin * k22, sin * k11 + cos * k21, sin * k12 + cos * k22]
    }

    /// Set rotation, skew, scale, and flips to the ones whose [`matrix`](Self::matrix) is `m`
    /// (to the precision of the settings): the rotation takes the first column's direction,
    /// the skew is horizontal only, and a mirrored `m` flips vertically. Returns false, and
    /// changes nothing, for a matrix that flattens the plane.
    pub fn set_matrix(&mut self, m: [f64; 4]) -> bool {
        let [a, b, c, d] = m;
        let sx = (a * a + c * c).sqrt(); // IEEE square root: exact on every platform
        if !sx.is_finite() || sx < 1e-9 {
            return false;
        }
        let rot = crate::util::det_atan2(c, a);
        let (sin, cos) = crate::util::det_sincos(rot);
        let sy = -sin * b + cos * d;
        if !sy.is_finite() || sy.abs() < 1e-9 {
            return false;
        }
        let kx = (cos * b + sin * d) / sy;
        self.rot = (rot * 1000.0).round() as i32;
        self.scale = ((sx * 1000.0).round() as i32, (sy.abs() * 1000.0).round() as i32);
        self.skew = ((kx * 1000.0).round() as i32, 0);
        self.flip_h = false;
        self.flip_v = sy < 0.0;
        true
    }

    /// Bring every setting into its range (see the constants). Rotation wraps to one turn.
    pub fn clamped(mut self) -> Transform {
        let c = MAX_TRANSFORM_COORD;
        self.pivot2 = (self.pivot2.0.clamp(-2 * c, 2 * c), self.pivot2.1.clamp(-2 * c, 2 * c));
        self.offset = (self.offset.0.clamp(-c, c), self.offset.1.clamp(-c, c));
        let s = |v: i32| v.clamp(MIN_TRANSFORM_SCALE, MAX_TRANSFORM_SCALE);
        self.scale = (s(self.scale.0), s(self.scale.1));
        self.rot = self.rot.rem_euclid(6283);
        let k = MAX_TRANSFORM_SKEW;
        self.skew = (self.skew.0.clamp(-k, k), self.skew.1.clamp(-k, k));
        self.clean_width = self.clean_width.clamp(0, 2000);
        self
    }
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
            EffectKind::Transform(_) => "transform",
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
            EffectKind::Transform(t) => {
                return format!(
                    "transform,{},{},{},{},{},{},{},{},{},{},{},{}",
                    t.pivot2.0,
                    t.pivot2.1,
                    t.offset.0,
                    t.offset.1,
                    t.scale.0,
                    t.scale.1,
                    t.rot,
                    t.skew.0,
                    t.skew.1,
                    match (t.flip_h, t.flip_v) {
                        (false, false) => "none",
                        (true, false) => "h",
                        (false, true) => "v",
                        (true, true) => "both",
                    },
                    if t.clean { "clean" } else { "plain" },
                    t.clean_width
                )
            }
            EffectKind::Palettize { palette, dither, colors, .. } => {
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
            "transform" => {
                want(13)?;
                let (flip_h, flip_v) = match arg(10)? {
                    "none" => (false, false),
                    "h" => (true, false),
                    "v" => (false, true),
                    "both" => (true, true),
                    o => return Err(format!("transform: bad flip '{}'", o)),
                };
                let clean = match arg(11)? {
                    "clean" => true,
                    "plain" => false,
                    o => return Err(format!("transform: 'plain' or 'clean', got '{}'", o)),
                };
                Ok(EffectKind::Transform(
                    Transform {
                        pivot2: (int(1)?, int(2)?),
                        offset: (int(3)?, int(4)?),
                        scale: (int(5)?, int(6)?),
                        rot: int(7)?,
                        skew: (int(8)?, int(9)?),
                        flip_h,
                        flip_v,
                        clean,
                        clean_width: int(12)?,
                    }
                    .clamped(),
                ))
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
                Ok(EffectKind::Palettize { palette: int(1)?.clamp(-1, 255), dither, colors: colors.into(), link: 0 })
            }
            other => Err(format!("unknown effect '{}'", other)),
        }
    }

    /// The same settings as the parser would hold them: every value inside its range. A verb
    /// that builds an Effect from tool settings passes it through here, so what the session
    /// holds is always something the file format can write and read back unchanged.
    pub fn canonical(self) -> EffectKind {
        let link = match &self {
            EffectKind::Palettize { link, .. } => *link,
            _ => 0,
        };
        match EffectKind::parse_spec(&self.spec()) {
            Ok(EffectKind::Palettize { palette, dither, colors, .. }) => EffectKind::Palettize { palette, dither, colors, link },
            Ok(k) => k,
            Err(_) => self,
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
            EffectKind::Transform(t) => transform(src, t),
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
        match &mut e.kind {
            EffectKind::GradientOverlay { p0, p1, .. } => {
                for p in [p0, p1] {
                    *p = ((p.0 + dx).clamp(-lim, lim), (p.1 + dy).clamp(-lim, lim));
                }
            }
            // The pivot travels with the content, so the transformed result shifts by exactly
            // the move (T about p+d of content+d = T about p of content, +d).
            EffectKind::Transform(t) => {
                t.pivot2 = (t.pivot2.0 + 2 * dx, t.pivot2.1 + 2 * dy);
                *t = t.clamped();
            }
            _ => {}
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

/// [`apply`] without the effect at `skip`: for a Shape layer whose Transform went into the
/// shape's own settings before `src` was drawn (ADR 0072), so it must not be done again.
pub fn apply_but(src: &RgbaBuffer, effects: &[Effect], skip: usize) -> RgbaBuffer {
    let mut cur = src.clone();
    for (_, e) in effects.iter().enumerate().filter(|(i, e)| e.on && *i != skip) {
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

// ---- Transform ----

fn transform(src: &RgbaBuffer, t: &Transform) -> RgbaBuffer {
    if t.is_identity() {
        return src.clone();
    }
    let mut out = RgbaBuffer::new(src.width(), src.height());
    let Some(b) = src.opaque_bounds() else { return out };
    let o = origin_of(src);
    let (pvx, pvy) = (o.x as f64 + t.pivot2.0 as f64 / 2.0, o.y as f64 + t.pivot2.1 as f64 / 2.0);
    let (ox, oy) = (t.offset.0 as f64, t.offset.1 as f64);
    let [m11, m12, m21, m22] = t.matrix();
    let det = m11 * m22 - m12 * m21;
    if det.abs() < 1e-9 {
        return out; // the two skews cancel the plane into a line: nothing shows
    }
    let (i11, i12, i21, i22) = (m22 / det, -m12 / det, -m21 / det, m11 / det);
    let fwd = |px: f64, py: f64| {
        let (dx, dy) = (px - pvx, py - pvy);
        (pvx + ox + m11 * dx + m12 * dy, pvy + oy + m21 * dx + m22 * dy)
    };
    let (mut minx, mut miny, mut maxx, mut maxy) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
    for (px, py) in [
        (b.x as f64, b.y as f64),
        (b.right() as f64, b.y as f64),
        (b.x as f64, b.bottom() as f64),
        (b.right() as f64, b.bottom() as f64),
    ] {
        let (fx, fy) = fwd(px, py);
        minx = minx.min(fx);
        miny = miny.min(fy);
        maxx = maxx.max(fx);
        maxy = maxy.max(fy);
    }
    // cleanEdge reads a small neighborhood and can color a cell just outside the mapped box.
    let use_clean = t.clean && t.scale.0 >= 1000 && t.scale.1 >= 1000;
    let pad = if use_clean { 2 } else { 0 };
    let x0 = (minx.floor() as i64 - pad).max(0) as i32;
    let y0 = (miny.floor() as i64 - pad).max(0) as i32;
    let x1 = (maxx.ceil() as i64 + pad).min(src.width() as i64) as i32;
    let y1 = (maxy.ceil() as i64 + pad).min(src.height() as i64) as i32;
    let width = t.clean_width as f32 / 1000.0;
    for dy in y0..y1 {
        for dx in x0..x1 {
            let (ddx, ddy) = (dx as f64 + 0.5 - ox - pvx, dy as f64 + 0.5 - oy - pvy);
            let sxf = pvx + i11 * ddx + i12 * ddy;
            let syf = pvy + i21 * ddx + i22 * ddy;
            let c = if use_clean {
                crate::cleanedge::sample(src, sxf as f32, syf as f32, width)
            } else {
                src.get(sxf.floor() as i32, syf.floor() as i32)
            };
            if c.a != 0 {
                out.set(dx, dy, c);
            }
        }
    }
    out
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

    /// A 12×12 canvas with an L of three pixels: (4,4) red, (5,4) green, (4,5) blue. Its box
    /// is (4,4)-(6,6), center (5,5) = half-pixel pivot (10,10).
    fn ell() -> (RgbaBuffer, Point) {
        let mut b = RgbaBuffer::new(36, 36);
        let o = origin_of(&b);
        b.set(o.x + 4, o.y + 4, Rgba8::rgb(255, 0, 0));
        b.set(o.x + 5, o.y + 4, Rgba8::rgb(0, 255, 0));
        b.set(o.x + 4, o.y + 5, Rgba8::rgb(0, 0, 255));
        (b, o)
    }

    fn at(buf: &RgbaBuffer, o: Point, x: i32, y: i32) -> Rgba8 {
        buf.get(o.x + x, o.y + y)
    }

    #[test]
    fn transform_is_exact_for_moves_flips_quarter_turns_and_whole_scales() {
        let (b, o) = ell();
        let (r, g, bl) = (Rgba8::rgb(255, 0, 0), Rgba8::rgb(0, 255, 0), Rgba8::rgb(0, 0, 255));
        assert_eq!(fx1(&b, "transform,10,10,0,0,1000,1000,0,0,0,none,plain,1000").content_hash_uncached(), b.content_hash_uncached());
        let moved = fx1(&b, "transform,10,10,3,-2,1000,1000,0,0,0,none,plain,1000");
        assert_eq!((at(&moved, o, 7, 2), at(&moved, o, 8, 2), at(&moved, o, 7, 3)), (r, g, bl));
        assert_eq!(at(&moved, o, 4, 4), Rgba8::TRANSPARENT, "the content is not also where it was");
        let flipped = fx1(&b, "transform,10,10,0,0,1000,1000,0,0,0,h,plain,1000");
        assert_eq!((at(&flipped, o, 5, 4), at(&flipped, o, 4, 4), at(&flipped, o, 5, 5)), (r, g, bl));
        // A quarter turn clockwise about the box center: (4,4)→(5,4), (5,4)→(5,5), (4,5)→(4,4).
        let turned = fx1(&b, "transform,10,10,0,0,1000,1000,1571,0,0,none,plain,1000");
        assert_eq!((at(&turned, o, 5, 4), at(&turned, o, 5, 5), at(&turned, o, 4, 4)), (r, g, bl));
        // Twice the size about the center: each pixel becomes a 2×2 block; the box (4..6) maps to (3..7).
        let doubled = fx1(&b, "transform,10,10,0,0,2000,2000,0,0,0,none,plain,1000");
        for (x, y) in [(3, 3), (4, 3), (3, 4), (4, 4)] {
            assert_eq!(at(&doubled, o, x, y), r, "({}, {})", x, y);
        }
        assert_eq!(at(&doubled, o, 5, 3), g);
        assert_eq!(at(&doubled, o, 3, 6), bl);
        assert_eq!(at(&doubled, o, 6, 6), Rgba8::TRANSPARENT, "the L's empty corner stays empty");
        // Four quarter turns chained as four effects equal one identity (resampling is exact).
        let quarter = Effect::new(EffectKind::parse_spec("transform,10,10,0,0,1000,1000,1571,0,0,none,plain,1000").unwrap());
        let four = apply(&b, &[quarter.clone(), quarter.clone(), quarter.clone(), quarter]);
        assert_eq!(four.content_hash_uncached(), b.content_hash_uncached());
    }

    #[test]
    fn transform_skews_rotates_freely_and_adds_no_colors() {
        let mut b = RgbaBuffer::new(72, 72);
        let o = origin_of(&b);
        b.fill_rect(IRect::new(o.x + 8, o.y + 8, 8, 8), Rgba8::rgb(10, 20, 30));
        // A horizontal skew of 1 shifts each row by its distance from the pivot row.
        let skewed = fx1(&b, "transform,24,24,0,0,1000,1000,0,1000,0,none,plain,1000");
        assert_eq!(skewed.get(o.x + 4, o.y + 8), Rgba8::rgb(10, 20, 30), "the top row slid left");
        assert_eq!(skewed.get(o.x + 15, o.y + 8), Rgba8::TRANSPARENT);
        assert_eq!(skewed.get(o.x + 18, o.y + 15), Rgba8::rgb(10, 20, 30), "the bottom row slid right");
        // A free rotation, with and without cleanEdge: only colors that were there, and a square
        // keeps its area within a pixel or two of rounding per edge.
        for spec in ["transform,24,24,0,0,1000,1000,400,0,0,none,plain,1000", "transform,24,24,0,0,1500,1500,400,0,0,none,clean,1000"] {
            let r = fx1(&b, spec);
            let mut n = 0;
            for y in 0..72 {
                for x in 0..72 {
                    let c = r.get(x, y);
                    if c.a != 0 {
                        assert_eq!(c, Rgba8::rgb(10, 20, 30), "{}", spec);
                        n += 1;
                    }
                }
            }
            let want = if spec.contains("1500") { 144 } else { 64 };
            assert!((n as i32 - want).abs() <= want / 4, "{}: {} pixels", spec, n);
        }
        // Skews that cancel the plane show nothing rather than panic.
        assert!(fx1(&b, "transform,24,24,0,0,1000,1000,0,1000,1000,none,plain,1000").opaque_bounds().is_none());
    }

    #[test]
    fn a_matrix_goes_back_to_settings_that_make_it() {
        for spec in [
            "transform,0,0,0,0,1000,1000,0,0,0,none,plain,1000",
            "transform,0,0,0,0,2000,500,785,0,0,none,plain,1000",
            "transform,0,0,0,0,1500,1500,4000,250,0,v,plain,1000",
            "transform,0,0,0,0,700,1300,1571,-500,300,h,plain,1000",
            "transform,0,0,0,0,1000,3000,3142,0,1000,both,plain,1000",
        ] {
            let EffectKind::Transform(t) = EffectKind::parse_spec(spec).unwrap() else { unreachable!() };
            let mut back = Transform::identity((0, 0));
            assert!(back.set_matrix(t.matrix()), "{}", spec);
            let (m, n) = (t.matrix(), back.clamped().matrix());
            for i in 0..4 {
                assert!((m[i] - n[i]).abs() < 4e-3, "{}: m[{}] {} vs {}", spec, i, m[i], n[i]);
            }
        }
        assert!(!Transform::identity((0, 0)).set_matrix([1.0, 1.0, 1.0, 1.0]), "a flattened plane has no settings");
    }

    #[test]
    fn a_move_carries_the_transform_pivot() {
        let (b, o) = ell();
        let t = Effect::new(EffectKind::parse_spec("transform,10,10,0,0,1000,1000,1571,0,0,none,plain,1000").unwrap());
        let before = apply(&b, std::slice::from_ref(&t));
        // Shift the content by (3, 1) and the effect with it: the result is the old one, shifted.
        let mut moved = RgbaBuffer::new(36, 36);
        for (x, y) in [(4, 4), (5, 4), (4, 5)] {
            moved.set(o.x + x + 3, o.y + y + 1, b.get(o.x + x, o.y + y));
        }
        let mut list = vec![t];
        translate(&mut list, 3, 1);
        let after = apply(&moved, &list);
        for y in 0..12 {
            for x in 0..12 {
                assert_eq!(at(&after, o, x + 3, y + 1), at(&before, o, x, y), "({}, {})", x, y);
            }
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
            "transform,10,-7,3,-2,1500,750,785,250,-125,both,clean,1250",
        ] {
            let k = EffectKind::parse_spec(spec).unwrap();
            assert_eq!(k.spec(), spec);
        }
        assert_eq!(EffectKind::parse_spec("levels,250,50,10").unwrap().spec(), "levels,250,100,251", "clamped to a drawable Levels");
        assert_eq!(
            EffectKind::parse_spec("transform,0,0,0,0,5,99999,-1571,9000,0,none,plain,5000").unwrap().spec(),
            "transform,0,0,0,0,100,16000,4712,4000,0,none,plain,2000",
            "clamped; a negative angle wraps to the same turn"
        );
        assert!(EffectKind::parse_spec("transform,0,0,0,0,1000,1000,0,0,0,sideways,plain,1000").is_err());
        assert!(EffectKind::parse_spec("color,#000,Shiny").is_err());
        assert!(EffectKind::parse_spec("gradient,Linear,0,0,1,1,255,Normal,linear,0,#000@0").is_err(), "one stop is not a gradient");
        assert!(EffectKind::parse_spec("gradient,Spiral,0,0,1,1,255,Normal,linear,0,#000@0,#fff@1000").is_err());
        // The stop cap: 32 round-trip, the 33rd is refused.
        let many = |n: usize| {
            let stops: Vec<String> = (0..n).map(|i| format!("#{:02X}0000FF@{}", i, i * 1000 / (n - 1))).collect();
            format!("gradient,Linear,0,0,31,0,255,Normal,linear,0,{}", stops.join(","))
        };
        assert_eq!(MAX_GRADIENT_STOPS, 32);
        assert_eq!(EffectKind::parse_spec(&many(32)).unwrap().spec(), many(32));
        assert!(EffectKind::parse_spec(&many(33)).is_err());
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
