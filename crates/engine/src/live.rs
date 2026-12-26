//! Live layers (ADR 0064): a layer that holds one re-editable thing instead of painted pixels.
//!
//! A [`Live`] is the thing's settings. The layer's `pixels` are then **derived**: what the
//! settings draw. For a shape or a line the engine draws them itself ([`ShapeSpec::render`]),
//! so the pixels can always be rebuilt and are rebuilt whenever the settings change.
//!
//! Like an Effect, a Live has one canonical text form, the **spec**, shared by the DSL, the
//! `.mkpx` file, the content hash, and the state JSON.
//!
//! Positions are **canvas coordinates** (a Draft's endpoints minus the canvas origin), so they
//! mean the same thing whatever the gutter is.

use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::fx::Transform;
use crate::geom::{EdgeWrap, IRect, Point, Size};
use crate::raster::CURVE_UNIT;
use crate::tool::{self, Clip, DitherKind, GradientKind, GradientSpec, PaintMode, Stop, SymMode, Symmetry, ToolKind};

/// How far (canvas pixels) a shape endpoint may lie from the canvas origin: a Draft's endpoints
/// may leave the canvas, and a Move may carry them further.
pub const MAX_LIVE_COORD: i32 = 8192;
/// Line width cap of a Live shape (the tool's own setting is a `u16`; this keeps a hand-written
/// spec from asking for unbounded work).
pub const MAX_LIVE_LINE_WIDTH: u16 = 512;

/// Bytes of shell-owned settings a Text or Emoji layer may carry (the words of a long text
/// fit many times over).
pub const MAX_HELD_DATA: usize = 64 * 1024;

/// How far (canvas pixels) a point or control point of a Live curve may lie from the canvas
/// origin. Wider than [`MAX_LIVE_COORD`]: a control point reaches further than the curve it
/// steers, and holding one back would bend the part in view.
pub const MAX_LIVE_CURVE_COORD: i32 = 32_768;
/// The most segments one curve may have. Bounds the work a hostile DSL line or file can ask
/// for; the shell stops adding points well before it.
pub const CURVE_MAX_SEGMENTS: usize = 256;

#[derive(Clone, Debug, PartialEq)]
pub enum Live {
    Shape(ShapeSpec),
    /// Typed words. The engine does not lay text out (the shell does, ADR 0039), so it holds
    /// what it needs and no more: where the text sits, and the shell's own settings (words,
    /// font, color…) as bytes it never reads.
    Text(Held),
    /// One emoji at a whole-number scale; held the same way (ADR 0059).
    Emoji(Held),
    /// A gradient across the whole canvas, with the Gradient tool's settings (ADR 0074).
    Gradient(GradientLive),
    /// A curve through any number of points, open or closed (ADR 0095).
    Curve(CurveLive),
}

/// Stops a Gradient layer may hold, as a Gradient overlay's.
pub const MAX_LIVE_GRADIENT_STOPS: usize = crate::fx::MAX_GRADIENT_STOPS;

/// A gradient of the Gradient tool with every setting that shaped it (ADR 0074). It fills the
/// canvas, as the tool's commit does with nothing selected; a stop keeps its own alpha, so a
/// gradient that fades to nothing shows the layers below.
#[derive(Clone, Debug, PartialEq)]
pub struct GradientLive {
    pub kind: GradientKind,
    /// The Draft's two endpoints, canvas coordinates.
    pub a: Point,
    pub b: Point,
    pub smooth: bool,
    pub dither: DitherKind,
    /// A stop is a color and its position in millionths (the tool keeps a fraction; a
    /// thousandth would move a dithered edge on a large canvas).
    pub stops: Vec<(Rgba8, u32)>,
}

/// Where a Transform sends the pixel `p`: its center is mapped, and the pixel that center lands
/// in is the answer.
fn sent(p: Point, t: &Transform) -> Point {
    let m = t.matrix();
    let (px, py) = (t.pivot2.0 as f64 / 2.0, t.pivot2.1 as f64 / 2.0);
    let (ox, oy) = (t.offset.0 as f64, t.offset.1 as f64);
    let half_up = |v: f64| (v + 0.5).floor();
    let lim = MAX_LIVE_COORD as f64;
    let (dx, dy) = (p.x as f64 + 0.5 - px, p.y as f64 + 0.5 - py);
    Point::new(
        half_up(px + ox + m[0] * dx + m[1] * dy - 0.5).clamp(-lim, lim) as i32,
        half_up(py + oy + m[2] * dx + m[3] * dy - 0.5).clamp(-lim, lim) as i32,
    )
}

/// A Mirror axis after the canvas is reflected (`x' = across - x`). An axis is kept as the sum
/// of the two pixels it pairs, so it goes to twice `across` less itself; a centered one stays.
fn mirrored_axis(sym: Symmetry, horizontal: bool, across: i32) -> Symmetry {
    let m = |a: Option<i32>| a.map(|v| 2 * across - v);
    if horizontal {
        Symmetry { ax: m(sym.ax), ..sym }
    } else {
        Symmetry { ay: m(sym.ay), ..sym }
    }
}

impl GradientLive {
    /// The gradient as the Gradient tool's own settings.
    pub fn tool_spec(&self) -> GradientSpec {
        GradientSpec {
            kind: self.kind,
            stops: self.stops.iter().map(|&(c, t)| Stop::new(c, t as f32 / 1_000_000.0)).collect(),
            smoothstep: self.smooth,
            dither: self.dither,
        }
    }

    /// Draw the gradient into a fresh layer buffer of `storage` size: the whole canvas, exactly
    /// as the tool's commit paints an empty layer.
    pub fn render(&self, storage: Size, canvas: IRect) -> RgbaBuffer {
        let mut buf = RgbaBuffer::from_size(storage);
        let o = Point::new(canvas.x, canvas.y);
        let (a, b) = (Point::new(self.a.x + o.x, self.a.y + o.y), Point::new(self.b.x + o.x, self.b.y + o.y));
        tool::apply_gradient(&mut buf, None, canvas, &self.tool_spec(), a, b, o);
        buf
    }

    /// The gradient with a Transform done to its endpoints (ADR 0074): each goes where the
    /// Transform sends it, and the gradient is drawn afresh between them. Endpoints cannot say
    /// everything a Transform can: a Conical gradient that is flipped keeps sweeping the same
    /// way round, and a stretch along one axis leaves a Radial gradient round (user decision:
    /// the closest endpoints, and the layer stays live).
    pub fn transformed(&self, t: &Transform) -> GradientLive {
        GradientLive { a: sent(self.a, t), b: sent(self.b, t), ..self.clone() }
    }

    /// Twice the midpoint of the two endpoints, in the unit a Transform's pivot is kept in.
    pub fn center2(&self) -> (i32, i32) {
        (self.a.x + self.b.x + 1, self.a.y + self.b.y + 1)
    }

    /// The endpoints mirrored left to right (`horizontal`) or top to bottom: the Flip tool
    /// (ADR 0101). `across` is the canvas reflection (`x' = across - x`); without one they
    /// mirror about their own midpoint, which swaps them along that axis. Whole pixels either
    /// way, so two flips give back the same endpoints. A Conical gradient keeps sweeping the
    /// same way round, as under a Transform.
    pub fn flipped(&self, horizontal: bool, across: Option<i32>) -> GradientLive {
        let sum = |a: i32, b: i32| across.unwrap_or(a + b);
        let lim = MAX_LIVE_COORD;
        let (a, b) = if horizontal {
            let k = sum(self.a.x, self.b.x);
            (Point::new(k - self.a.x, self.a.y), Point::new(k - self.b.x, self.b.y))
        } else {
            let k = sum(self.a.y, self.b.y);
            (Point::new(self.a.x, k - self.a.y), Point::new(self.b.x, k - self.b.y))
        };
        if [a.x, a.y, b.x, b.y].iter().any(|v| v.abs() > lim) {
            return self.clone(); // past the range a spec holds: clamping would not flip back
        }
        GradientLive { a, b, ..self.clone() }
    }

    /// The endpoints turned by `mrad` (clockwise) about their midpoint, then moved by `off`.
    ///
    /// A quarter turn about the exact midpoint lands between pixels whenever the endpoints are
    /// an odd number of pixels apart on one axis and an even number on the other, and rounding
    /// that would creep: four turns would not bring the gradient back. So the pivot then sits
    /// half a pixel off the midpoint, toward `b` along the odd axis. That half pixel turns with
    /// the gradient, so the pivot is the same point before and after every quarter turn: two
    /// turns reverse the gradient exactly and four are no change.
    pub fn turned(&self, mrad: i32, off: Point) -> GradientLive {
        if mrad.rem_euclid(6283) == 0 && off == Point::new(0, 0) {
            return self.clone();
        }
        let (vx, vy) = (self.b.x - self.a.x, self.b.y - self.a.y);
        let (mut cx, mut cy) = self.center2();
        if (vx & 1) != (vy & 1) {
            if vx & 1 != 0 {
                cx += vx.signum();
            } else {
                cy += vy.signum();
            }
        }
        self.transformed(&Transform { rot: mrad.rem_euclid(6283), offset: (off.x, off.y), ..Transform::identity((cx, cy)) })
    }

    /// The endpoints moved apart about their midpoint by the factors (thousandths) along the
    /// canvas axes, then moved by `off`: as a Line's are.
    pub fn resized(&self, sx_milli: i32, sy_milli: i32, off: Point) -> GradientLive {
        if (sx_milli, sy_milli) == (1000, 1000) && off == Point::new(0, 0) {
            return self.clone();
        }
        let (sx, sy) = (sx_milli as f64 / 1000.0, sy_milli as f64 / 1000.0);
        let half_up = |v: f64| (v + 0.5).floor();
        let lim = MAX_LIVE_COORD as f64;
        let pt = |x: f64, y: f64| Point::new((x + off.x as f64).clamp(-lim, lim) as i32, (y + off.y as f64).clamp(-lim, lim) as i32);
        let (c2x, c2y) = ((self.a.x + self.b.x) as f64, (self.a.y + self.b.y) as f64);
        let (vx, vy) = ((self.b.x - self.a.x) as f64, (self.b.y - self.a.y) as f64);
        GradientLive {
            a: pt(half_up((c2x - sx * vx) / 2.0), half_up((c2y - sy * vy) / 2.0)),
            b: pt(half_up((c2x + sx * vx) / 2.0), half_up((c2y + sy * vy) / 2.0)),
            ..self.clone()
        }
    }

    fn spec(&self) -> String {
        let mut s = format!(
            "gradient,{},{},{},{},{},{},{}",
            self.kind.token(),
            self.a.x,
            self.a.y,
            self.b.x,
            self.b.y,
            if self.smooth { "smooth" } else { "linear" },
            self.dither.to_dsl()
        );
        for (c, t) in &self.stops {
            s.push_str(&format!(",{}@{}", c.to_hex(), t));
        }
        s
    }

    fn parse(t: &[&str]) -> Result<GradientLive, String> {
        if t.len() < 10 {
            return Err("gradient: kind, x0, y0, x1, y1, linear|smooth, dither, then 2 or more stops".into());
        }
        let lim = MAX_LIVE_COORD;
        let coord = |i: usize| -> Result<i32, String> {
            t[i].parse::<i32>().map(|v| v.clamp(-lim, lim)).map_err(|_| format!("gradient: bad number '{}'", t[i]))
        };
        let smooth = match t[6] {
            "smooth" => true,
            "linear" => false,
            o => return Err(format!("gradient: 'linear' or 'smooth', got '{}'", o)),
        };
        let mut stops = Vec::new();
        for tok in &t[8..] {
            let (c, at) = tok.split_once('@').ok_or_else(|| format!("gradient: stop '{}' needs @position", tok))?;
            let c = Rgba8::from_hex(c).ok_or_else(|| format!("gradient: bad stop color '{}'", c))?;
            let at = at.parse::<i64>().map_err(|_| format!("gradient: bad stop position '{}'", at))?;
            stops.push((c, at.clamp(0, 1_000_000) as u32));
        }
        if stops.len() > MAX_LIVE_GRADIENT_STOPS {
            return Err(format!("gradient: at most {} stops", MAX_LIVE_GRADIENT_STOPS));
        }
        Ok(GradientLive {
            kind: GradientKind::parse(t[1]).ok_or_else(|| format!("gradient: bad kind '{}'", t[1]))?,
            a: Point::new(coord(2)?, coord(3)?),
            b: Point::new(coord(4)?, coord(5)?),
            smooth,
            dither: DitherKind::parse(t[7]).ok_or_else(|| format!("gradient: bad dither '{}'", t[7]))?,
            stops,
        })
    }
}

/// What the engine keeps of a Live layer whose pixels the SHELL draws: the top-left of the
/// drawn block in canvas coordinates, and the shell's settings, opaque. The layer's pixels are
/// the block stamped plain at `pos`: no selection, pattern, mirror, or wrap, so the shell can
/// redraw it bit for bit from its settings and a Move is a pure shift.
#[derive(Clone, Debug, PartialEq)]
pub struct Held {
    pub pos: Point,
    pub data: Vec<u8>,
}

fn hex_of(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        s.push_str(&format!("{:02x}", b));
    }
    s
}

/// Lowercase hex, an even number of digits, at most [`MAX_HELD_DATA`] bytes.
pub fn parse_hex_bytes(hex: &str) -> Result<Vec<u8>, String> {
    let h = hex.as_bytes();
    if !h.len().is_multiple_of(2) || h.len() / 2 > MAX_HELD_DATA {
        return Err("live data: bad length".into());
    }
    let digit = |c: u8| match c {
        b'0'..=b'9' => Ok(c - b'0'),
        b'a'..=b'f' => Ok(c - b'a' + 10),
        _ => Err(format!("live data: bad hex digit '{}'", c as char)),
    };
    h.chunks_exact(2).map(|p| Ok(digit(p[0])? << 4 | digit(p[1])?)).collect()
}

impl Held {
    fn spec(&self, kind: &str) -> String {
        format!("{},{},{},{}", kind, self.pos.x, self.pos.y, hex_of(&self.data))
    }

    fn parse(t: &[&str]) -> Result<Held, String> {
        if t.len() != 4 {
            return Err(format!("{} takes 3 arguments, got {}", t[0], t.len().saturating_sub(1)));
        }
        let lim = MAX_LIVE_COORD;
        let int = |i: usize| -> Result<i32, String> {
            t[i].parse::<i32>().map(|v| v.clamp(-lim, lim)).map_err(|_| format!("{}: bad number '{}'", t[0], t[i]))
        };
        Ok(Held { pos: Point::new(int(1)?, int(2)?), data: parse_hex_bytes(t[3])? })
    }
}

/// A figure of the Shape or Line tool with every setting that shaped it, including the Mirror
/// and Wrap settings in force when it was made (user decision, ADR 0064): the layer keeps
/// drawing its mirrored and wrapped copies whatever the tools are set to later.
#[derive(Clone, Debug, PartialEq)]
pub struct ShapeSpec {
    /// `Line`, `Rectangle`, `Ellipse`, or `Triangle`.
    pub kind: ToolKind,
    pub a: Point,
    pub b: Point,
    /// Rotation in milliradians and the Triangle's apex skew in thousandths: the integers the
    /// `SetShapeRotation` / `SetTriangleTip` verbs carry, so a redraw is bit-identical.
    pub rot_mrad: i32,
    pub tip_milli: i32,
    pub color: Rgba8,
    pub fill: bool,
    pub line_width: u16,
    pub aa: bool,
    pub symmetry: Symmetry,
    pub wrap: EdgeWrap,
}

/// The flat `x, y, x, y, …` list of a chain of cubic segments: the first point, then two control
/// points and an end per segment. Anything else is refused.
pub fn parse_chain(args: &[&str]) -> Result<Vec<Point>, String> {
    let n = args.len();
    if n < 2 || !(n - 2).is_multiple_of(6) {
        return Err(format!("curve: expected 2 + 6 numbers per segment, got {}", n));
    }
    if (n - 2) / 6 > CURVE_MAX_SEGMENTS {
        return Err(format!("curve: more than {} segments", CURVE_MAX_SEGMENTS));
    }
    let num = |s: &str| s.parse::<i32>().map_err(|_| format!("curve: bad number '{}'", s));
    args.chunks_exact(2).map(|p| Ok(Point::new(num(p[0])?, num(p[1])?))).collect()
}

/// The `nodes` token that goes with a chain: one digit per point of the curve (see
/// [`CurveLive::nodes`]). One more than there are segments, or as many for a closed curve, which
/// must then end where it began.
pub fn parse_nodes(s: &str, pts: &[Point]) -> Result<Vec<u8>, String> {
    let nodes = s.bytes().map(|b| if (b'0'..=b'7').contains(&b) { Ok(b - b'0') } else { Err(format!("curve: bad nodes '{}'", s)) });
    let nodes = nodes.collect::<Result<Vec<u8>, String>>()?;
    let segments = (pts.len() - 1) / 3;
    let closed = segments > 0 && nodes.len() == segments && pts.first() == pts.last();
    if !closed && nodes.len() != segments + 1 {
        return Err(format!("curve: {} nodes do not fit {} segments", nodes.len(), segments));
    }
    Ok(nodes)
}

/// A curve of the Curve tool with every setting that shaped it, Mirror and Wrap included, as a
/// [`ShapeSpec`] (ADR 0095).
///
/// The control points are the truth, kept in `1/CURVE_UNIT` pixel steps (a whole pixel is that
/// pixel's center): a Transform, the Rotate tool and the Resize tool move THEM, and the curve is
/// drawn afresh. A cubic is carried exactly by its control points through any of those, a skew
/// and an uneven scale too, so nothing about a curve ever has to be resampled.
#[derive(Clone, Debug, PartialEq)]
pub struct CurveLive {
    /// How the curve passes through each of its points, for the shell to open it again as the
    /// Draft it was. 0: smooth, arms worked out from the neighbors. Otherwise the arms in the
    /// chain the artist set: 1 toward the previous point, 2 toward the next, 3 both; plus 4 at a
    /// corner.
    pub nodes: Vec<u8>,
    /// The chain: the first point, then two control points and an end per segment.
    pub pts: Vec<Point>,
    pub color: Rgba8,
    pub line_width: u16,
    pub aa: bool,
    pub symmetry: Symmetry,
    pub wrap: EdgeWrap,
}

impl CurveLive {
    /// Draw the curve into a fresh layer buffer of `storage` size, clipped to the canvas, as
    /// [`ShapeSpec::render`] does a figure.
    pub fn render(&self, storage: Size, canvas: IRect) -> RgbaBuffer {
        let mut buf = RgbaBuffer::from_size(storage);
        let lim = MAX_LIVE_CURVE_COORD * CURVE_UNIT;
        let (ox, oy) = (canvas.x * CURVE_UNIT, canvas.y * CURVE_UNIT);
        let pts: Vec<Point> = self.pts.iter().map(|p| Point::new(p.x.clamp(-lim, lim) + ox, p.y.clamp(-lim, lim) + oy)).collect();
        let clip = Clip::new(canvas, canvas, self.wrap);
        tool::curve_cover(clip, self.symmetry.resolve(canvas), &pts, self.line_width.max(1) as i32, self.aa).for_each(|x, y, c| {
            if let Some(src) = tool::cover_color(self.color, c) {
                buf.set(x, y, src);
            }
        });
        buf
    }

    /// The box around the curve itself, control points left out, in `1/CURVE_UNIT` pixels:
    /// left, top, right, bottom.
    fn bounds(&self) -> [f64; 4] {
        let xy = |p: &Point| [p.x as f64, p.y as f64];
        let first = xy(&self.pts[0]);
        let mut b = [first[0], first[1], first[0], first[1]];
        for s in 0..(self.pts.len() - 1) / 3 {
            let q = [0, 1, 2, 3].map(|k| xy(&self.pts[s * 3 + k]));
            for axis in 0..2 {
                let [p0, p1, p2, p3] = q.map(|v| v[axis]);
                let mut take = |t: f64| {
                    let u = 1.0 - t;
                    let v = u * u * u * p0 + 3.0 * u * u * t * p1 + 3.0 * u * t * t * p2 + t * t * t * p3;
                    b[axis] = b[axis].min(v);
                    b[axis + 2] = b[axis + 2].max(v);
                };
                take(1.0);
                // Where the derivative, a·t² + b·t + c, is zero.
                let (qa, qb, qc) = (p3 - 3.0 * p2 + 3.0 * p1 - p0, 2.0 * (p2 - 2.0 * p1 + p0), p1 - p0);
                let disc = qb * qb - 4.0 * qa * qc;
                let roots = if qa == 0.0 {
                    [if qb == 0.0 { -1.0 } else { -qc / qb }, -1.0]
                } else if disc < 0.0 {
                    [-1.0; 2]
                } else {
                    let r = disc.sqrt(); // IEEE square root: exact on every platform
                    [(-qb - r) / (2.0 * qa), (-qb + r) / (2.0 * qa)]
                };
                for t in roots.into_iter().filter(|t| *t > 0.0 && *t < 1.0) {
                    take(t);
                }
            }
        }
        b
    }

    /// The corner pixels of the box around the curve.
    pub fn corners(&self) -> (Point, Point) {
        let b = self.bounds().map(|v| (v / CURVE_UNIT as f64 + 0.5).floor() as i32);
        (Point::new(b[0], b[1]), Point::new(b[2], b[3]))
    }

    /// The point the Rotate and Resize tools work about: the middle of the box around the
    /// curve, in the half pixels a Transform's pivot is kept in.
    ///
    /// Not every half pixel will do. A quarter turn keeps whole pixels whole only about a pixel
    /// center or a pixel corner, so the middle goes to the nearest of those; a point exactly
    /// between two goes to the side the curve starts on. That side turns with the curve, so
    /// the next quarter turn finds the same pivot, and four of them are no change.
    pub fn center2(&self) -> (i32, i32) {
        let b = self.bounds();
        // Half pixels from the first pixel's center, the noise of the box's roots rounded off.
        let mid = |lo: f64, hi: f64| ((lo + hi) / CURVE_UNIT as f64 * 4096.0).round() / 4096.0;
        let (mx, my) = (mid(b[0], b[2]), mid(b[1], b[3]));
        let near = |v: f64, side: &dyn Fn(f64, f64) -> f64| {
            let f = v.floor();
            if v - f != 0.5 {
                return (v + 0.5).floor();
            }
            let lean = self.pts.iter().map(|p| side(p.x as f64 * 2.0 / CURVE_UNIT as f64 - mx, p.y as f64 * 2.0 / CURVE_UNIT as f64 - my));
            let up = lean.into_iter().find(|s| *s != 0.0).is_some_and(|s| s > 0.0);
            if up { f + 1.0 } else { f }
        };
        let s = near((mx + my) / 2.0, &|x, y| x + y);
        let d = near((mx - my) / 2.0, &|x, y| x - y);
        ((s + d) as i32 + 1, (s - d) as i32 + 1)
    }

    /// Every control point sent through the Transform: exactly what the Transform does to the
    /// curve, whatever it is. The line width stays (the rule of ADR 0072).
    ///
    /// Turned by a quarter or flipped, whole pixels stay whole, so the line is as crisp as
    /// before. Where the Transform is a turn, a flip, or one scale for both axes, arms worked out
    /// from the neighbors are still what the shell would work out, and stay so; a stretch or a
    /// skew makes every arm one the artist set.
    pub fn transformed(&self, t: &Transform) -> CurveLive {
        let m = t.matrix();
        let half_up = |v: f64| (v + 0.5).floor();
        let unit = CURVE_UNIT as f64;
        // In pixel indices (a center is a whole number): q = m·p + shift.
        let (px, py) = (t.pivot2.0 as f64 / 2.0 - 0.5, t.pivot2.1 as f64 / 2.0 - 0.5);
        let mut shift = [px + t.offset.0 as f64 - (m[0] * px + m[1] * py), py + t.offset.1 as f64 - (m[2] * px + m[3] * py)];
        if m.iter().all(|v| *v == 0.0 || v.abs() == 1.0) {
            shift = shift.map(half_up);
        }
        let lim = (MAX_LIVE_CURVE_COORD * CURVE_UNIT) as f64;
        let at = |v: f64| half_up(v).clamp(-lim, lim) as i32;
        let mut out = self.clone();
        for p in &mut out.pts {
            let (x, y) = (p.x as f64, p.y as f64);
            *p = Point::new(at(m[0] * x + m[1] * y + shift[0] * unit), at(m[2] * x + m[3] * y + shift[1] * unit));
        }
        if t.skew != (0, 0) || t.scale.0 != t.scale.1 {
            for n in &mut out.nodes {
                // A corner whose arms were never set has them along its stretches, which a
                // stretch or a skew keeps.
                if *n != 4 {
                    *n |= 3;
                }
            }
        }
        out
    }

    /// The curve turned by `mrad` (clockwise) about its [`center2`](Self::center2), then moved.
    pub fn turned(&self, mrad: i32, off: Point) -> CurveLive {
        self.about_center(Transform { rot: mrad.rem_euclid(6283), offset: (off.x, off.y), ..Transform::identity((0, 0)) })
    }

    /// The curve stretched about its [`center2`](Self::center2) by the factors (thousandths)
    /// along the canvas axes, then moved.
    pub fn resized(&self, sx_milli: i32, sy_milli: i32, off: Point) -> CurveLive {
        self.about_center(Transform { scale: (sx_milli, sy_milli), offset: (off.x, off.y), ..Transform::identity((0, 0)) })
    }

    /// The curve mirrored left to right (`horizontal`) or top to bottom: the Flip tool (ADR
    /// 0101). Every point goes to `k - point` on that axis and the arms stay as they were, so
    /// two flips give back the same points, digit for digit.
    ///
    /// `across` is the canvas reflection in pixels (`x' = across - x`), the Frame scope. Without
    /// one the curve flips about the middle of the box around it as drawn. That middle is taken
    /// to the nearest pixel center or pixel edge, so that whole pixels stay whole; one exactly
    /// between two goes toward the side the curve starts on, a side that flips with the curve,
    /// so the next flip finds the same axis.
    pub fn flipped(&self, horizontal: bool, across: Option<i32>) -> CurveLive {
        let axis = if horizontal { 0 } else { 1 };
        let at = |p: &Point| if horizontal { p.x } else { p.y };
        let k = match across {
            Some(s) => s as i64 * CURVE_UNIT as i64,
            None => {
                let b = self.bounds();
                // The two sides of the box added up, the noise of its roots rounded off.
                let sum = ((b[axis] + b[axis + 2]) * 256.0).round() / 256.0;
                let n = sum / CURVE_UNIT as f64;
                let whole = if n - n.floor() != 0.5 {
                    (n + 0.5).floor()
                } else {
                    match self.pts.iter().map(|p| 2.0 * at(p) as f64 - sum).find(|v| *v != 0.0) {
                        Some(lean) if lean > 0.0 => n.floor() + 1.0,
                        Some(_) => n.floor(),
                        None => return self.clone(), // every point is on the axis
                    }
                };
                whole as i64 * CURVE_UNIT as i64
            }
        };
        let lim = (MAX_LIVE_CURVE_COORD * CURVE_UNIT) as i64;
        if self.pts.iter().any(|p| (k - at(p) as i64).abs() > lim) {
            return self.clone(); // past the range a spec holds: clamping would not flip back
        }
        let mut out = self.clone();
        for p in &mut out.pts {
            if horizontal {
                p.x = (k - p.x as i64) as i32;
            } else {
                p.y = (k - p.y as i64) as i32;
            }
        }
        if let Some(s) = across {
            out.symmetry = mirrored_axis(self.symmetry, horizontal, s);
        }
        out
    }

    fn about_center(&self, t: Transform) -> CurveLive {
        if t.is_identity() {
            return self.clone();
        }
        self.transformed(&Transform { pivot2: self.center2(), ..t })
    }

    fn spec(&self) -> String {
        let nodes: String = self.nodes.iter().map(|n| (b'0' + n) as char).collect();
        let mut s = format!(
            "curve,{},{},{},{},{},{}",
            nodes,
            self.color.to_hex(),
            self.line_width,
            if self.aa { "aa" } else { "crisp" },
            symmetry_spec(&self.symmetry),
            self.wrap.token()
        );
        for p in &self.pts {
            s.push_str(&format!(",{},{}", p.x, p.y));
        }
        s
    }

    fn parse(t: &[&str]) -> Result<CurveLive, String> {
        if t.len() < 11 {
            return Err("curve: nodes, color, width, aa|crisp, symmetry, its two axes, wrap, then the points".into());
        }
        let lim = MAX_LIVE_CURVE_COORD * CURVE_UNIT;
        let mut pts = parse_chain(&t[9..])?;
        let nodes = parse_nodes(t[1], &pts)?;
        for p in &mut pts {
            *p = Point::new(p.x.clamp(-lim, lim), p.y.clamp(-lim, lim));
        }
        Ok(CurveLive {
            nodes,
            pts,
            color: Rgba8::from_hex(t[2]).ok_or_else(|| format!("curve: bad color '{}'", t[2]))?,
            line_width: t[3].parse::<i32>().map_err(|_| format!("curve: bad number '{}'", t[3]))?.clamp(1, MAX_LIVE_LINE_WIDTH as i32) as u16,
            aa: parse_aa(t[4])?,
            symmetry: parse_symmetry(&t[5..8])?,
            wrap: EdgeWrap::from_token(t[8]).ok_or_else(|| format!("curve: bad wrap '{}'", t[8]))?,
        })
    }
}

/// `mode,ax,ay` of a Mirror setting; an axis at the canvas center is `c`.
fn symmetry_spec(s: &Symmetry) -> String {
    let axis = |a: Option<i32>| a.map(|v| v.to_string()).unwrap_or_else(|| "c".to_string());
    format!("{},{},{}", s.mode.token(), axis(s.ax), axis(s.ay))
}

/// The inverse of [`symmetry_spec`], from its three tokens.
fn parse_symmetry(t: &[&str]) -> Result<Symmetry, String> {
    let axis = |s: &str| -> Result<Option<i32>, String> {
        if s == "c" {
            return Ok(None);
        }
        let v = s.parse::<i32>().map_err(|_| format!("live layer: bad axis '{}'", s))?;
        Ok(Some(v.clamp(0, 2 * (crate::geom::MAX_DIM as i32 - 1))))
    };
    let mode = match t[0] {
        "off" => SymMode::Off,
        "h" => SymMode::H,
        "v" => SymMode::V,
        "both" => SymMode::Both,
        o => return Err(format!("live layer: bad symmetry '{}'", o)),
    };
    Ok(Symmetry { mode, ax: axis(t[1])?, ay: axis(t[2])? })
}

fn parse_aa(s: &str) -> Result<bool, String> {
    match s {
        "aa" => Ok(true),
        "crisp" => Ok(false),
        o => Err(format!("live layer: 'aa' or 'crisp', got '{}'", o)),
    }
}

fn shape_kind_token(k: ToolKind) -> Option<&'static str> {
    Some(match k {
        ToolKind::Line => "Line",
        ToolKind::Rectangle => "Rectangle",
        ToolKind::Ellipse => "Ellipse",
        ToolKind::Triangle => "Triangle",
        _ => return None,
    })
}

fn shape_kind_parse(s: &str) -> Option<ToolKind> {
    Some(match s {
        "Line" => ToolKind::Line,
        "Rectangle" => ToolKind::Rectangle,
        "Ellipse" => ToolKind::Ellipse,
        "Triangle" => ToolKind::Triangle,
        _ => return None,
    })
}

impl ShapeSpec {
    /// Whether `kind` is a figure a Shape layer can hold.
    pub fn holds(kind: ToolKind) -> bool {
        shape_kind_token(kind).is_some()
    }

    /// Draw the figure into a fresh layer buffer of `storage` size, clipped to the canvas like
    /// every paint tool: a figure that reaches past the edge is cut there, and comes back when
    /// the layer is moved, because it is redrawn from its settings.
    pub fn render(&self, storage: Size, canvas: IRect) -> RgbaBuffer {
        let mut buf = RgbaBuffer::from_size(storage);
        let o = Point::new(canvas.x, canvas.y);
        tool::draw_shape(
            &mut buf,
            None,
            Clip::new(canvas, canvas, self.wrap),
            self.symmetry.resolve(canvas),
            self.kind,
            Point::new(self.a.x + o.x, self.a.y + o.y),
            Point::new(self.b.x + o.x, self.b.y + o.y),
            self.rot_mrad as f32 / 1000.0,
            (self.tip_milli as f32 / 1000.0).clamp(-1.0, 1.0),
            self.color,
            self.fill,
            self.line_width,
            PaintMode::Over,
            self.aa,
        );
        buf
    }

    /// The figure with a Transform done to its SETTINGS instead of to its pixels (ADR 0072): the
    /// center moves, the corners turn and scale about it, the angle is added. Drawn from the
    /// result, the figure is as crisp as one made at that place and angle, where resampling its
    /// pixels would break its lines.
    ///
    /// `None` for a Transform a figure cannot take: a skew, or different scales on X and Y (a
    /// skewed rectangle is not a rectangle). The caller resamples then, as for any layer.
    ///
    /// What does not change: the line width (user decision), the color, and the Mirror and Wrap
    /// the figure was made with, which are applied to the turned figure (user decision: the
    /// copies are mirrored again, they do not turn with it as one picture).
    ///
    /// Corners are whole pixels, as the Shape tool's are, so the result can sit up to half a
    /// pixel from where the resampled pixels would. A Rectangle or Ellipse that ends on a
    /// quarter turn is given angle 0: its corners already say everything, and the axis-aligned
    /// rasterizers are exact where the rotated one, fed a rounded angle, drops edge pixels.
    pub fn transformed(&self, t: &Transform) -> Option<ShapeSpec> {
        if t.skew != (0, 0) || t.scale.0 != t.scale.1 {
            return None;
        }
        let m = t.matrix();
        let (px, py) = (t.pivot2.0 as f64 / 2.0, t.pivot2.1 as f64 / 2.0);
        let (ox, oy) = (t.offset.0 as f64, t.offset.1 as f64);
        // A pixel index is the pixel's top-left; its center is half a pixel on. `half_up` so a
        // tie rounds the same way on both sides of zero.
        let half_up = |v: f64| (v + 0.5).floor();
        let lim = MAX_LIVE_COORD as f64;
        let pt = |x: f64, y: f64| Point::new(x.clamp(-lim, lim) as i32, y.clamp(-lim, lim) as i32);
        let mut out = self.clone();
        if self.kind == ToolKind::Line {
            // A line is its two ends: each goes where the Transform sends its pixel's center.
            let map = |p: Point| {
                let (dx, dy) = (p.x as f64 + 0.5 - px, p.y as f64 + 0.5 - py);
                pt(half_up(px + ox + m[0] * dx + m[1] * dy - 0.5), half_up(py + oy + m[2] * dx + m[3] * dy - 0.5))
            };
            out.a = map(self.a);
            out.b = map(self.b);
            return Some(out);
        }
        // Twice the center, in pixel indices, so a center between two pixels stays exact.
        let (dx, dy) = ((self.a.x + self.b.x + 1) as f64 / 2.0 - px, (self.a.y + self.b.y + 1) as f64 / 2.0 - py);
        let c2x = half_up(2.0 * (px + ox + m[0] * dx + m[1] * dy) - 1.0);
        let c2y = half_up(2.0 * (py + oy + m[2] * dx + m[3] * dy) - 1.0);
        // The corner-to-corner vector turns and scales; `b` is rounded and `a` mirrors it about
        // the center, so the center is exactly the one computed.
        let (mut vx, mut vy) = ((self.b.x - self.a.x) as f64, (self.b.y - self.a.y) as f64);
        if t.scale.0 != 1000 {
            // Scale what the figure covers, not the distance between its corner pixels: in
            // the figure's own frame, turned back afterwards. `m` scales once more below.
            let s = t.scale.0 as f64 / 1000.0;
            let (lx, ly) = self.grown(vx, vy, s, s);
            (vx, vy) = (lx / s, ly / s);
        }
        let bx = half_up((c2x + m[0] * vx + m[1] * vy) / 2.0);
        let by = half_up((c2y + m[2] * vx + m[3] * vy) / 2.0);
        out.b = pt(bx, by);
        out.a = pt(c2x - bx, c2y - by);
        // The angle: a flip mirrors the figure's own turn. Flipped top to bottom, a figure is
        // the left-to-right flip of itself turned half way round, which matters to a Triangle
        // (its apex) and to nothing else.
        let turn = if t.flip_h == t.flip_v { self.rot_mrad as f64 } else { -(self.rot_mrad as f64) };
        let half = if t.flip_v { std::f64::consts::PI } else { 0.0 };
        let rot = ((t.rot as f64 + turn) / 1000.0 + half).rem_euclid(std::f64::consts::TAU);
        out.rot_mrad = (rot * 1000.0).round() as i32 % 6283;
        if t.flip_h != t.flip_v {
            out.tip_milli = -self.tip_milli;
        }
        if matches!(self.kind, ToolKind::Rectangle | ToolKind::Ellipse) {
            let q = rot / std::f64::consts::FRAC_PI_2;
            if (q - q.round()).abs() * std::f64::consts::FRAC_PI_2 < 2e-3 {
                out.rot_mrad = 0;
            }
        }
        // A circle turned is the same circle (ADR 0102): it keeps angle 0 and a square box of
        // whole pixels about the center it was sent to, so it is drawn by the exact
        // axis-aligned rasterizer. Left to the corners above, rounded each on its own, its box
        // would come out a pixel off square at most angles, and the circle with it.
        if t.rot.rem_euclid(6283) != 0 && self.is_circle() {
            let n = ((self.b.x - self.a.x).abs() + 1) as f64;
            let d = (t.scale.0 as f64 / 1000.0 * n - 1.0).max(0.0).round();
            let corner = |c2: f64| ((c2 - d) / 2.0).floor();
            let (ax, ay) = (corner(c2x), corner(c2y));
            out.a = pt(ax, ay);
            out.b = pt(ax + d, ay + d);
            out.rot_mrad = 0;
        }
        Some(out)
    }

    /// Whether the figure is an Ellipse in a square box along the canvas axes: a circle.
    fn is_circle(&self) -> bool {
        self.kind == ToolKind::Ellipse && self.rot_mrad == 0 && (self.b.x - self.a.x).abs() == (self.b.y - self.a.y).abs()
    }

    /// The pivot a figure turns and scales about by its own tools: its center, in canvas half
    /// pixels (the unit a Transform's pivot is kept in).
    pub fn center2(&self) -> (i32, i32) {
        (self.a.x + self.b.x + 1, self.a.y + self.b.y + 1)
    }

    /// The figure mirrored left to right (`horizontal`) or top to bottom: the Flip tool (ADR
    /// 0101). `across` is the canvas reflection in pixels (`x' = across - x`), the Frame scope;
    /// without one the figure flips about its own center, which swaps its corners along that
    /// axis. Corners stay whole pixels, so two flips give back the same figure, digit for digit.
    ///
    /// A Triangle's turn and apex are mirrored as a Transform's flip mirrors them. A Rectangle
    /// or an Ellipse is its own mirror image turned the other way, so only its angle changes
    /// sign: it is not rewritten to 0 on a quarter turn as [`transformed`](Self::transformed)
    /// does, which would not flip back.
    pub fn flipped(&self, horizontal: bool, across: Option<i32>) -> ShapeSpec {
        let (cx, cy) = self.center2();
        // A reflection `x' = s - x` of pixel indices has its axis at `s + 1` half pixels.
        let pivot2 = match (across, horizontal) {
            (Some(s), true) => (s + 1, cy),
            (Some(s), false) => (cx, s + 1),
            (None, _) => (cx, cy),
        };
        let t = Transform { flip_h: horizontal, flip_v: !horizontal, ..Transform::identity(pivot2) };
        let Some(mut out) = self.transformed(&t) else { return self.clone() };
        let back = |p: Point, q: Point| if horizontal { p.y == q.y } else { p.x == q.x };
        if !back(out.a, self.a) || !back(out.b, self.b) || {
            let s = across.unwrap_or(if horizontal { self.a.x + self.b.x } else { self.a.y + self.b.y });
            let m = |p: Point, q: Point| if horizontal { p.x != s - q.x } else { p.y != s - q.y };
            m(out.a, self.a) || m(out.b, self.b)
        } {
            return self.clone(); // clamped at the range a spec holds: it would not flip back
        }
        if matches!(self.kind, ToolKind::Rectangle | ToolKind::Ellipse) {
            out.rot_mrad = (6283 - self.rot_mrad.rem_euclid(6283)) % 6283;
            out.tip_milli = self.tip_milli;
        }
        if let Some(s) = across {
            out.symmetry = mirrored_axis(self.symmetry, horizontal, s);
        }
        out
    }

    /// The figure turned by `mrad` (clockwise) about its own center and then moved by `off`:
    /// what the Rotate tool does to a Shape or Line layer.
    pub fn turned(&self, mrad: i32, off: Point) -> ShapeSpec {
        if mrad.rem_euclid(6283) == 0 && off == Point::new(0, 0) {
            return self.clone();
        }
        let t = Transform { rot: mrad.rem_euclid(6283), offset: (off.x, off.y), ..Transform::identity(self.center2()) };
        self.transformed(&t).unwrap_or_else(|| self.clone())
    }

    /// The figure scaled about its own center and then moved by `off`: what the Resize tool
    /// does to a Shape or Line layer. The factors (thousandths) stretch the figure's OWN width
    /// and height, so a turned rectangle stays a rectangle; a Line's ends move apart along the
    /// canvas axes. The line width stays.
    pub fn resized(&self, sx_milli: i32, sy_milli: i32, off: Point) -> ShapeSpec {
        if (sx_milli, sy_milli) == (1000, 1000) && off == Point::new(0, 0) {
            return self.clone();
        }
        let (sx, sy) = (sx_milli as f64 / 1000.0, sy_milli as f64 / 1000.0);
        let half_up = |v: f64| (v + 0.5).floor();
        let lim = MAX_LIVE_COORD as f64;
        let pt = |x: f64, y: f64| Point::new((x + off.x as f64).clamp(-lim, lim) as i32, (y + off.y as f64).clamp(-lim, lim) as i32);
        let (c2x, c2y) = ((self.a.x + self.b.x) as f64, (self.a.y + self.b.y) as f64);
        let (vx, vy) = ((self.b.x - self.a.x) as f64, (self.b.y - self.a.y) as f64);
        let mut out = self.clone();
        if self.kind == ToolKind::Line {
            out.a = pt(half_up((c2x - sx * vx) / 2.0), half_up((c2y - sy * vy) / 2.0));
            out.b = pt(half_up((c2x + sx * vx) / 2.0), half_up((c2y + sy * vy) / 2.0));
            return out;
        }
        let (wx, wy) = self.grown(vx, vy, sx, sy);
        let (bx, by) = (half_up((c2x + wx) / 2.0), half_up((c2y + wy) / 2.0));
        out.b = pt(bx, by);
        out.a = pt(c2x - bx, c2y - by);
        out
    }

    /// The corner-to-corner vector `(vx, vy)` of this figure after its own width and height
    /// are scaled by `sx` and `sy`. A figure whose corners are `n` pixels apart covers `n + 1`
    /// pixels, and it is the cover that scales: a box 4 wide doubled is 8 wide, not 7. Worked
    /// in the figure's own frame (the vector turned back by its angle), then turned forward.
    fn grown(&self, vx: f64, vy: f64, sx: f64, sy: f64) -> (f64, f64) {
        let grow = |l: f64, s: f64| (s * (l.abs() + 1.0) - 1.0).max(0.0).copysign(l);
        if self.rot_mrad == 0 {
            return (grow(vx, sx), grow(vy, sy));
        }
        let (sin, cos) = crate::util::det_sincos(self.rot_mrad as f64 / 1000.0);
        let (lx, ly) = (grow(cos * vx + sin * vy, sx), grow(-sin * vx + cos * vy, sy));
        (cos * lx - sin * ly, sin * lx + cos * ly)
    }

    fn spec(&self) -> String {
        format!(
            "shape,{},{},{},{},{},{},{},{},{},{},{},{},{}",
            shape_kind_token(self.kind).unwrap_or("Rectangle"),
            self.a.x,
            self.a.y,
            self.b.x,
            self.b.y,
            self.rot_mrad,
            self.tip_milli,
            self.color.to_hex(),
            if self.fill { "fill" } else { "hollow" },
            self.line_width,
            if self.aa { "aa" } else { "crisp" },
            symmetry_spec(&self.symmetry),
            self.wrap.token()
        )
    }

    fn parse(t: &[&str]) -> Result<ShapeSpec, String> {
        if t.len() != 16 {
            return Err(format!("shape takes 15 arguments, got {}", t.len().saturating_sub(1)));
        }
        let int = |i: usize| -> Result<i32, String> { t[i].parse::<i32>().map_err(|_| format!("shape: bad number '{}'", t[i])) };
        let lim = MAX_LIVE_COORD;
        let coord = |i: usize| -> Result<i32, String> { Ok(int(i)?.clamp(-lim, lim)) };
        let kind = shape_kind_parse(t[1]).ok_or_else(|| format!("shape: bad kind '{}'", t[1]))?;
        let fill = match t[9] {
            "fill" => true,
            "hollow" => false,
            o => return Err(format!("shape: 'fill' or 'hollow', got '{}'", o)),
        };
        Ok(ShapeSpec {
            kind,
            a: Point::new(coord(2)?, coord(3)?),
            b: Point::new(coord(4)?, coord(5)?),
            // A full turn either way is every angle there is; the tip is a fraction of the edge.
            rot_mrad: int(6)?.clamp(-6284, 6284),
            tip_milli: int(7)?.clamp(-1000, 1000),
            color: Rgba8::from_hex(t[8]).ok_or_else(|| format!("shape: bad color '{}'", t[8]))?,
            fill,
            line_width: int(10)?.clamp(1, MAX_LIVE_LINE_WIDTH as i32) as u16,
            aa: parse_aa(t[11])?,
            symmetry: parse_symmetry(&t[12..15])?,
            wrap: EdgeWrap::from_token(t[15]).ok_or_else(|| format!("shape: bad wrap '{}'", t[15]))?,
        })
    }
}

impl Live {
    /// The kind token the shell shows a translated name for: `line` for a Line, `shape` for
    /// the other figures.
    pub fn name(&self) -> &'static str {
        match self {
            Live::Shape(s) if s.kind == ToolKind::Line => "line",
            Live::Shape(_) => "shape",
            Live::Text(_) => "text",
            Live::Emoji(_) => "emoji",
            Live::Gradient(_) => "gradient",
            Live::Curve(_) => "curve",
        }
    }

    /// The default name of a new layer of this kind (user decision: named by kind). English, as
    /// every engine-made layer name is; the shell translates it for display.
    pub fn default_layer_name(&self) -> &'static str {
        match self {
            Live::Shape(s) if s.kind == ToolKind::Line => "Line",
            Live::Shape(_) => "Shape",
            Live::Text(_) => "Text",
            Live::Emoji(_) => "Emoji",
            Live::Gradient(_) => "Gradient",
            Live::Curve(_) => "Curve",
        }
    }

    /// The canonical spec (see the module doc).
    pub fn spec(&self) -> String {
        match self {
            Live::Shape(s) => s.spec(),
            Live::Text(h) => h.spec("text"),
            Live::Emoji(h) => h.spec("emoji"),
            Live::Gradient(g) => g.spec(),
            Live::Curve(c) => c.spec(),
        }
    }

    /// Parse spec tokens (already split on commas, trimmed). Strict; values are clamped to
    /// their ranges so every parsed Live is one the engine can draw.
    pub fn parse(tokens: &[&str]) -> Result<Live, String> {
        match tokens.first().copied() {
            Some("shape") => Ok(Live::Shape(ShapeSpec::parse(tokens)?)),
            Some("text") => Ok(Live::Text(Held::parse(tokens)?)),
            Some("emoji") => Ok(Live::Emoji(Held::parse(tokens)?)),
            Some("gradient") => Ok(Live::Gradient(GradientLive::parse(tokens)?)),
            Some("curve") => Ok(Live::Curve(CurveLive::parse(tokens)?)),
            Some(other) => Err(format!("unknown live layer kind '{}'", other)),
            None => Err("a live layer needs a kind".into()),
        }
    }

    /// The same settings as the parser would hold them (see `fx::EffectKind::canonical`).
    pub fn canonical(self) -> Live {
        Live::parse_spec(&self.spec()).unwrap_or(self)
    }

    pub fn parse_spec(spec: &str) -> Result<Live, String> {
        let toks: Vec<&str> = spec.split(',').map(|t| t.trim()).collect();
        Live::parse(&toks)
    }

    /// Whether the engine draws this kind itself ([`render`](Self::render) returns pixels).
    pub fn engine_drawn(&self) -> bool {
        match self {
            Live::Shape(_) | Live::Gradient(_) | Live::Curve(_) => true,
            Live::Text(_) | Live::Emoji(_) => false,
        }
    }

    /// The two points a Rotate or Resize of the layer works on (ADR 0072, 0074): a figure's
    /// corners or a line's ends, a gradient's endpoints, the corners of the box around a curve.
    /// `None` for a kind the shell draws.
    pub fn ends(&self) -> Option<(Point, Point)> {
        match self {
            Live::Shape(s) => Some((s.a, s.b)),
            Live::Gradient(g) => Some((g.a, g.b)),
            Live::Curve(c) => Some(c.corners()),
            Live::Text(_) | Live::Emoji(_) => None,
        }
    }

    /// The point those two tools work about, in canvas half pixels: the middle of the
    /// [`ends`](Self::ends), or a curve's own [`center2`](CurveLive::center2).
    pub fn center2(&self) -> Option<(i32, i32)> {
        match self {
            Live::Curve(c) => Some(c.center2()),
            _ => self.ends().map(|(a, b)| (a.x + b.x + 1, a.y + b.y + 1)),
        }
    }

    /// The angle (radians) a rotate draft of the layer opens at: a figure's own. A Line, a
    /// gradient and a curve have none; their points say it all.
    pub fn own_angle(&self) -> f32 {
        match self {
            Live::Shape(s) if s.kind != ToolKind::Line => s.rot_mrad as f32 / 1000.0,
            _ => 0.0,
        }
    }

    /// The layer turned about its [`center2`](Self::center2), then moved: the Rotate tool.
    pub fn turned(&self, mrad: i32, off: Point) -> Live {
        match self {
            Live::Shape(s) => Live::Shape(s.turned(mrad, off)),
            Live::Gradient(g) => Live::Gradient(g.turned(mrad, off)),
            Live::Curve(c) => Live::Curve(c.turned(mrad, off)),
            other => other.clone(),
        }
    }

    /// The layer resized about its [`center2`](Self::center2), then moved: the Resize tool.
    pub fn resized(&self, sx_milli: i32, sy_milli: i32, off: Point) -> Live {
        match self {
            Live::Shape(s) => Live::Shape(s.resized(sx_milli, sy_milli, off)),
            Live::Gradient(g) => Live::Gradient(g.resized(sx_milli, sy_milli, off)),
            Live::Curve(c) => Live::Curve(c.resized(sx_milli, sy_milli, off)),
            other => other.clone(),
        }
    }

    /// The settings mirrored left to right (`horizontal`) or top to bottom: the Flip tool (ADR
    /// 0101). With `across`, the canvas reflection in pixels (`x' = across - x`): the Frame
    /// scope, where the Mirror axis a figure or curve was made with is mirrored too. Without,
    /// about the layer's own center. Flipping twice gives back the same settings. `None` for a
    /// kind the shell draws (Text, Emoji): there are no points to mirror.
    pub fn flipped(&self, horizontal: bool, across: Option<i32>) -> Option<Live> {
        match self {
            Live::Shape(s) => Some(Live::Shape(s.flipped(horizontal, across))),
            Live::Gradient(g) => Some(Live::Gradient(g.flipped(horizontal, across))),
            Live::Curve(c) => Some(Live::Curve(c.flipped(horizontal, across))),
            Live::Text(_) | Live::Emoji(_) => None,
        }
    }

    /// The settings with a Transform done to them instead of to the pixels (ADR 0072, 0074).
    /// `None` when the kind, or this Transform on it, has to be resampled as pixels.
    pub fn transformed(&self, t: &Transform) -> Option<Live> {
        match self {
            Live::Shape(s) => s.transformed(t).map(Live::Shape),
            Live::Gradient(g) => Some(Live::Gradient(g.transformed(t))),
            Live::Curve(c) => Some(Live::Curve(c.transformed(t))),
            Live::Text(_) | Live::Emoji(_) => None,
        }
    }

    /// The pixels the settings draw, when the engine can draw them itself.
    pub fn render(&self, storage: Size, canvas: IRect) -> Option<RgbaBuffer> {
        match self {
            Live::Shape(s) => Some(s.render(storage, canvas)),
            Live::Gradient(g) => Some(g.render(storage, canvas)),
            Live::Curve(c) => Some(c.render(storage, canvas)),
            Live::Text(_) | Live::Emoji(_) => None,
        }
    }

    /// Shift every position by `(dx, dy)` canvas pixels: a Move of the layer, or a canvas resize
    /// or crop that moved the canvas origin under it.
    pub fn translate(&mut self, dx: i32, dy: i32) {
        let lim = MAX_LIVE_COORD;
        let shift = |p: &mut Point| *p = Point::new((p.x + dx).clamp(-lim, lim), (p.y + dy).clamp(-lim, lim));
        match self {
            Live::Shape(s) => {
                shift(&mut s.a);
                shift(&mut s.b);
            }
            Live::Text(h) | Live::Emoji(h) => shift(&mut h.pos),
            Live::Gradient(g) => {
                shift(&mut g.a);
                shift(&mut g.b);
            }
            Live::Curve(c) => {
                // Held back as a whole: one point stopped at the limit would bend the curve.
                let lim = MAX_LIVE_CURVE_COORD;
                let held = |d: i32, at: &dyn Fn(&Point) -> i32| {
                    let (lo, hi) = c.pts.iter().map(at).fold((i32::MAX, i32::MIN), |(l, h), v| (l.min(v), h.max(v)));
                    let d = d.clamp(-2 * lim, 2 * lim) * CURVE_UNIT;
                    d.clamp((-lim * CURVE_UNIT - lo).min(0), (lim * CURVE_UNIT - hi).max(0)) / CURVE_UNIT * CURVE_UNIT
                };
                let (dx, dy) = (held(dx, &|p| p.x), held(dy, &|p| p.y));
                for p in &mut c.pts {
                    *p = Point::new(p.x + dx, p.y + dy);
                }
            }
        }
    }

    /// `{"kind":"shape","spec":"shape,…","c2":[x,y]}` for the state probe; `c2` is
    /// [`center2`](Self::center2), on the kinds that have one.
    pub fn json(&self) -> String {
        let c2 = self.center2().map_or(String::new(), |(x, y)| format!(",\"c2\":[{},{}]", x, y));
        format!("{{\"kind\":\"{}\",\"spec\":\"{}\"{}}}", self.name(), self.spec(), c2)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RECT: &str = "shape,Rectangle,2,3,9,8,0,0,#FF0000FF,fill,1,crisp,off,c,c,off";

    #[test]
    fn spec_round_trips_and_is_strict() {
        for spec in [
            RECT,
            "shape,Line,-4,0,30,31,0,0,#00FF0080,hollow,3,aa,h,c,c,off",
            "shape,Triangle,0,0,5,5,785,-250,#0000FFFF,hollow,2,crisp,both,7,c,both",
            "shape,Ellipse,1,1,2,2,-3141,0,#FFFFFFFF,fill,1,aa,v,c,12,h",
        ] {
            assert_eq!(Live::parse_spec(spec).unwrap().spec(), spec);
        }
        assert!(Live::parse_spec("shape,Hexagon,2,3,9,8,0,0,#FF0000FF,fill,1,crisp,off,c,c,off").is_err());
        assert!(Live::parse_spec("shape,Rectangle,2,3,9,8,0,0,#FF0000FF,solid,1,crisp,off,c,c,off").is_err());
        assert!(Live::parse_spec("shape,Rectangle,2,3,9,8").is_err());
        assert!(Live::parse_spec("sticker,1").is_err());
        for spec in ["text,3,-2,68656c6c6f", "emoji,0,0,", "text,4096,-4096,00ff"] {
            assert_eq!(Live::parse_spec(spec).unwrap().spec(), spec);
        }
        assert!(Live::parse_spec("text,1,2,ABCD").is_err(), "data hex is lowercase");
        assert!(Live::parse_spec("text,1,2,abc").is_err());
        assert!(Live::parse_spec("emoji,1,2").is_err());
        assert_eq!(Live::parse_spec("text,1,2,").unwrap().name(), "text");
        assert!(!Live::parse_spec("emoji,1,2,").unwrap().engine_drawn());
        // Out-of-range numbers are clamped, never refused: the result is drawable.
        let wide = Live::parse_spec("shape,Line,0,0,99999,0,0,0,#FF0000FF,hollow,60000,crisp,off,c,c,off").unwrap();
        assert_eq!(wide.spec(), "shape,Line,0,0,8192,0,0,0,#FF0000FF,hollow,512,crisp,off,c,c,off");
    }

    #[test]
    fn render_draws_on_the_canvas_and_clips_at_its_edge() {
        let (storage, canvas) = (Size::new(48, 48), IRect::new(16, 16, 16, 16));
        let l = Live::parse_spec(RECT).unwrap();
        let px = l.render(storage, canvas).unwrap();
        assert_eq!(px.get(16 + 2, 16 + 3), Rgba8::rgb(255, 0, 0));
        assert_eq!(px.get(16 + 9, 16 + 8), Rgba8::rgb(255, 0, 0));
        assert_eq!(px.get(16 + 10, 16 + 8), Rgba8::TRANSPARENT);
        // Moved mostly off the canvas, the figure is cut at the edge; moved back, it is whole.
        let mut moved = l.clone();
        moved.translate(10, 0);
        let cut = moved.render(storage, canvas).unwrap();
        assert_eq!(cut.get(16 + 15, 16 + 5), Rgba8::rgb(255, 0, 0));
        assert_eq!(cut.get(16 + 16, 16 + 5), Rgba8::TRANSPARENT, "nothing is drawn in the gutter");
        moved.translate(-10, 0);
        assert_eq!(moved, l);
        assert_eq!(moved.render(storage, canvas).unwrap().content_hash(), px.content_hash());
    }

    const GRAD: &str = "gradient,Linear,0,0,15,0,linear,0,#FF0000FF@0,#0000FF00@1000000";

    #[test]
    fn a_gradient_spec_round_trips_and_draws_the_canvas() {
        for spec in [GRAD, "gradient,Conical,-3,4,20,21,smooth,blue,#FF0000FF@0,#00FF0080@333333,#0000FFFF@1000000"] {
            assert_eq!(Live::parse_spec(spec).unwrap().spec(), spec);
        }
        assert!(Live::parse_spec("gradient,Linear,0,0,1,1,linear,0,#000@0").is_err(), "one stop is not a gradient");
        assert!(Live::parse_spec("gradient,Spiral,0,0,1,1,linear,0,#000@0,#fff@1000000").is_err());
        // The stop cap: 32 round-trip, the 33rd is refused.
        let many = |n: usize| {
            let stops: Vec<String> = (0..n).map(|i| format!("#{:02X}0000FF@{}", i, i * 1_000_000 / (n - 1))).collect();
            format!("gradient,Linear,0,0,31,0,linear,0,{}", stops.join(","))
        };
        assert_eq!(MAX_LIVE_GRADIENT_STOPS, 32);
        assert_eq!(Live::parse_spec(&many(32)).unwrap().spec(), many(32));
        assert!(Live::parse_spec(&many(33)).is_err());
        assert!(Live::parse_spec("gradient,Linear,0,0,1,1,wavy,0,#000@0,#fff@1000000").is_err());
        let l = Live::parse_spec(GRAD).unwrap();
        assert_eq!((l.name(), l.default_layer_name(), l.engine_drawn()), ("gradient", "Gradient", true));
        let (storage, canvas) = (Size::new(48, 48), IRect::new(16, 16, 16, 16));
        let px = l.render(storage, canvas).unwrap();
        assert_eq!(px.get(16, 16), Rgba8::rgb(255, 0, 0));
        assert_eq!(px.get(16, 31), Rgba8::rgb(255, 0, 0), "every row of the canvas");
        assert_eq!(px.get(31, 20).a, 0, "a stop keeps its own alpha");
        assert_eq!(px.get(15, 16).a, 0, "nothing is drawn in the gutter");
        // It is what the tool's commit paints on an empty layer.
        let Live::Gradient(g) = &l else { unreachable!() };
        let mut want = RgbaBuffer::from_size(storage);
        tool::apply_gradient(&mut want, None, canvas, &g.tool_spec(), Point::new(16, 16), Point::new(31, 16), Point::new(16, 16));
        assert_eq!(px.content_hash(), want.content_hash());
    }

    #[test]
    fn a_gradient_turns_and_stretches_by_its_endpoints() {
        let Live::Gradient(g) = Live::parse_spec(GRAD).unwrap() else { unreachable!() };
        let mut moved = Live::Gradient(g.clone());
        moved.translate(3, -2);
        assert_eq!(moved.ends(), Some((Point::new(3, -2), Point::new(18, -2))));
        // A quarter turn about the midpoint stands the gradient up; four bring it back.
        let up = g.turned(1571, Point::new(0, 0));
        assert_eq!((up.a, up.b), (Point::new(8, -8), Point::new(8, 7)), "both ends on one column, as far apart");
        let over = up.turned(1571, Point::new(0, 0));
        assert_eq!((over.a, over.b), (Point::new(16, 0), Point::new(1, 0)), "two turns reverse it, about the same point");
        let mut round = g.clone();
        for _ in 0..4 {
            round = round.turned(1571, Point::new(0, 0));
        }
        assert_eq!(round, g);
        // Doubled, the ends are twice as far apart about the same midpoint; halved, back.
        let wide = g.resized(2000, 1000, Point::new(0, 0));
        assert_eq!((wide.a, wide.b), (Point::new(-7, 0), Point::new(23, 0)));
        assert_eq!(g.resized(1000, 1000, Point::new(2, 1)).a, Point::new(2, 1));
        // A flip mirrors the ends; any Transform is taken, a skew too.
        let flipped = g.transformed(&tf("transform,16,1,0,0,1000,1000,0,0,0,h,plain,1000"));
        assert_eq!((flipped.a, flipped.b), (Point::new(15, 0), Point::new(0, 0)));
        assert!(Live::Gradient(g).transformed(&tf("transform,16,1,0,0,2000,1000,0,250,0,none,plain,1000")).is_some());
    }

    fn tf(spec: &str) -> Transform {
        match crate::fx::EffectKind::parse_spec(spec).unwrap() {
            crate::fx::EffectKind::Transform(t) => t,
            _ => unreachable!(),
        }
    }

    fn shape(spec: &str) -> ShapeSpec {
        match Live::parse_spec(spec).unwrap() {
            Live::Shape(s) => s,
            _ => unreachable!(),
        }
    }

    fn spec_of(s: &ShapeSpec) -> String {
        Live::Shape(s.clone()).spec()
    }

    #[test]
    fn a_transform_goes_into_the_settings() {
        let r = shape("shape,Rectangle,2,2,9,5,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
        // A move is a move.
        let moved = r.transformed(&tf("transform,0,0,3,-2,1000,1000,0,0,0,none,plain,1000")).unwrap();
        assert_eq!(spec_of(&moved), "shape,Rectangle,5,0,12,3,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
        // A quarter turn about its own center (12, 8 in half pixels): 8×4 becomes 4×8 in the
        // same place, and a rectangle on a quarter turn needs no angle.
        let turned = r.transformed(&tf("transform,12,8,0,0,1000,1000,1571,0,0,none,plain,1000")).unwrap();
        assert_eq!((turned.a.x.min(turned.b.x), turned.a.x.max(turned.b.x)), (4, 7));
        assert_eq!((turned.a.y.min(turned.b.y), turned.a.y.max(turned.b.y)), (0, 7));
        assert_eq!(turned.rot_mrad, 0);
        // A free angle is added to the figure's own, and the center stays.
        let free = r.transformed(&tf("transform,12,8,0,0,1000,1000,349,0,0,none,plain,1000")).unwrap();
        assert_eq!(free.rot_mrad, 349);
        assert_eq!((free.a.x + free.b.x, free.a.y + free.b.y), (11, 7));
        assert_eq!(free.transformed(&tf("transform,12,8,0,0,1000,1000,436,0,0,none,plain,1000")).unwrap().rot_mrad, 785);
        // Doubled, it covers twice the pixels; the line width is not touched.
        let big = r.transformed(&tf("transform,12,8,0,0,2000,2000,0,0,0,none,plain,1000")).unwrap();
        assert_eq!(spec_of(&big), "shape,Rectangle,-2,0,13,7,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
        // A skew or an uneven scale is not something a figure can take.
        assert!(r.transformed(&tf("transform,12,8,0,0,1000,1000,0,250,0,none,plain,1000")).is_none());
        assert!(r.transformed(&tf("transform,12,8,0,0,2000,1000,0,0,0,none,plain,1000")).is_none());
        // A line is its two ends.
        let l = shape("shape,Line,0,0,10,0,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
        let up = l.transformed(&tf("transform,11,1,0,0,1000,1000,1571,0,0,none,plain,1000")).unwrap();
        assert_eq!(spec_of(&up), "shape,Line,5,-5,5,5,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
    }

    /// ADR 0102: a circle turned by any angle is still a circle of the same size, with no
    /// angle, where its corners rounded one by one made its box a pixel off square.
    #[test]
    fn a_turned_circle_stays_a_circle() {
        for (x0, y0, n) in [(3, 4, 12), (3, 4, 13), (-6, 2, 2), (0, 0, 31)] {
            let c = shape(&format!("shape,Ellipse,{x0},{y0},{},{},0,0,#FF0000FF,hollow,1,crisp,off,c,c,off", x0 + n - 1, y0 + n - 1));
            for mrad in [1, 349, 524, 785, 1000, 1570, 2618, 4000, 6000] {
                // About its own center: the very same circle.
                assert_eq!(spec_of(&c.turned(mrad, Point::new(0, 0))), spec_of(&c), "{n} px turned {mrad}");
                // About another point: the same size and no angle, wherever it lands.
                let (px, py) = (2 * x0 + 7, 2 * y0 - 5);
                let t = c.transformed(&tf(&format!("transform,{px},{py},0,0,1000,1000,{mrad},0,0,none,plain,1000"))).unwrap();
                assert_eq!((t.b.x - t.a.x, t.b.y - t.a.y, t.rot_mrad), (n - 1, n - 1, 0), "{n} px about ({px},{py}) by {mrad}");
            }
            // Turned and doubled at once: twice the pixels, still square.
            let big = c.transformed(&tf(&format!("transform,{},{},0,0,2000,2000,524,0,0,none,plain,1000", 2 * x0 + n, 2 * y0 + n))).unwrap();
            assert_eq!((big.b.x - big.a.x, big.b.y - big.a.y, big.rot_mrad), (2 * n - 1, 2 * n - 1, 0));
            // An odd circle doubled is even, and cannot sit on the same center: half a pixel off.
            let off = (big.a.x + big.b.x - c.a.x - c.b.x, big.a.y + big.b.y - c.a.y - c.b.y);
            assert!(off == (0, 0) || (n % 2 == 1 && off == (-1, -1)), "{n} px: the center moved by {off:?} half pixels");
        }
        // An oval is not a circle: it keeps its angle.
        let oval = shape("shape,Ellipse,3,4,14,9,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off");
        assert_eq!(oval.turned(524, Point::new(0, 0)).rot_mrad, 524);
    }

    #[test]
    fn a_flipped_triangle_keeps_its_apex_on_the_right_side() {
        let (storage, canvas) = (Size::new(96, 96), IRect::new(32, 32, 32, 32));
        let t = shape("shape,Triangle,4,4,14,12,0,400,#FF0000FF,hollow,1,crisp,off,c,c,off");
        let at = |s: &ShapeSpec, x: i32, y: i32| s.render(storage, canvas).get(32 + x, 32 + y).a != 0;
        assert!(at(&t, 11, 4) && !at(&t, 7, 4), "the apex leans right");
        let h = t.transformed(&tf("transform,19,17,0,0,1000,1000,0,0,0,h,plain,1000")).unwrap();
        assert!(at(&h, 7, 4) && !at(&h, 11, 4), "flipped left to right, it leans left");
        assert!(at(&h, 4, 12) && at(&h, 14, 12), "the base stays below");
        let v = t.transformed(&tf("transform,19,17,0,0,1000,1000,0,0,0,v,plain,1000")).unwrap();
        assert!(at(&v, 11, 12) && !at(&v, 7, 12), "flipped top to bottom, the apex is below, still leaning right");
        assert!(at(&v, 4, 4) && at(&v, 14, 4), "and the base above");
        let both = t.transformed(&tf("transform,19,17,0,0,1000,1000,0,0,0,both,plain,1000")).unwrap();
        assert!(at(&both, 7, 12) && !at(&both, 11, 12), "both flips are a half turn");
    }

    #[test]
    fn rotate_and_resize_by_the_settings() {
        let r = shape("shape,Rectangle,2,2,5,5,0,0,#FF0000FF,fill,1,crisp,off,c,c,off");
        assert_eq!(r.turned(0, Point::new(0, 0)), r);
        assert_eq!(r.resized(1000, 1000, Point::new(0, 0)), r);
        let big = r.resized(2000, 2000, Point::new(0, 0));
        assert_eq!((big.a, big.b), (Point::new(0, 0), Point::new(7, 7)), "4×4 doubled is 8×8 about the same center");
        assert_eq!(big.resized(500, 500, Point::new(0, 0)), r, "and halves back");
        let wide = r.resized(2000, 1000, Point::new(1, 0));
        assert_eq!((wide.a, wide.b), (Point::new(1, 2), Point::new(8, 5)), "the Resize tool may stretch one side");
        // Four quarter turns bring a figure back, an odd-by-even one too.
        let odd = shape("shape,Ellipse,2,2,8,5,0,0,#FF0000FF,fill,1,crisp,off,c,c,off");
        let mut s = odd.clone();
        for _ in 0..4 {
            s = s.turned(1571, Point::new(0, 0));
        }
        let (storage, canvas) = (Size::new(96, 96), IRect::new(32, 32, 32, 32));
        assert_eq!(s.render(storage, canvas).content_hash(), odd.render(storage, canvas).content_hash());
    }

    fn curve(spec: &str) -> CurveLive {
        match Live::parse_spec(spec).unwrap() {
            Live::Curve(c) => c,
            _ => unreachable!(),
        }
    }

    #[test]
    fn a_curve_spec_round_trips_and_is_strict() {
        for spec in [
            "curve,0,#FF0000FF,1,crisp,off,c,c,off,32,48",
            "curve,02,#FF0000FF,3,aa,h,7,c,both,0,0,16,-40,90,33,160,0",
            "curve,07,#FF0000FF,1,crisp,off,c,c,off,0,0,16,16,32,16,48,0,32,-16,16,-16,0,0",
        ] {
            assert_eq!(Live::parse_spec(spec).unwrap().spec(), spec);
        }
        let l = Live::parse_spec("curve,0,#FF0000FF,1,crisp,off,c,c,off,32,48").unwrap();
        assert_eq!((l.name(), l.default_layer_name(), l.engine_drawn()), ("curve", "Curve", true));
        assert!(Live::parse_spec("curve,00,#FF0000FF,1,crisp,off,c,c,off,32,48").is_err(), "a node too many");
        assert!(Live::parse_spec("curve,0,#FF0000FF,1,crisp,off,c,c,off,0,0,1,1,2,2,3,3").is_err(), "open, so a node too few");
        assert!(Live::parse_spec("curve,0,#FF0000FF,1,crisp,off,c,c,off").is_err());
        let far = Live::parse_spec("curve,0,#FF0000FF,0,crisp,off,c,c,off,99999999,0").unwrap();
        assert_eq!(far.spec(), "curve,0,#FF0000FF,1,crisp,off,c,c,off,524288,0");
    }

    /// The pivot is the middle of the curve, not of its control points, and quarter turns
    /// about it always come back, whatever the sides of the box.
    #[test]
    fn a_curve_turns_about_its_own_middle() {
        // An arch over y 0 whose control points reach twice as high as it does.
        let arch = curve("curve,00,#FF0000FF,1,crisp,off,c,c,off,0,0,0,-128,128,-128,128,0");
        assert_eq!(arch.corners(), (Point::new(0, -6), Point::new(8, 0)));
        assert_eq!(arch.center2(), (9, -5), "box 0..8 by -6..0, its middle at (4, -3)");
        for spec in [
            "curve,00,#FF0000FF,1,crisp,off,c,c,off,0,0,0,0,64,16,64,16",
            "curve,00,#FF0000FF,1,crisp,off,c,c,off,64,16,64,16,0,0,0,0",
            "curve,000,#FF0000FF,1,crisp,off,c,c,off,0,0,16,80,80,-48,48,16,40,0,100,30,80,64",
            "curve,00,#FF0000FF,1,crisp,off,c,c,off,8,0,8,0,72,24,72,24",
        ] {
            let c = curve(spec);
            let mut t = c.clone();
            for _ in 0..4 {
                t = t.turned(1571, Point::new(0, 0));
                assert_eq!(t.center2(), c.center2(), "{spec}");
            }
            assert_eq!(t, c, "{spec}");
        }
        assert_eq!(arch.turned(0, Point::new(0, 0)), arch);
        assert_eq!(arch.resized(2000, 2000, Point::new(0, 0)).resized(500, 500, Point::new(0, 0)), arch);
    }

    /// A curve far past the canvas draws the pixels in view, and quickly.
    #[test]
    fn a_huge_curve_is_drawn_through_its_window() {
        let canvas = IRect::new(16, 16, 32, 32);
        let mut pts = String::new();
        for i in 0..24 {
            let s = if i % 2 == 0 { 1 } else { -1 };
            pts.push_str(&format!(",{},{},{},{},{},{}", s * 900, 40 * i, -s * 1400, 30 * i, s * 1000, 700 - 50 * i));
        }
        for look in ["1,crisp", "7,crisp", "1,aa", "6,aa"] {
            for (sym, wrap) in [("off,c,c", "off"), ("both,20,c", "off"), ("off,c,c", "h")] {
                let c = curve(&format!("curve,{},#FF0000FF,{look},{sym},{wrap},8,8{pts}", "0".repeat(25)));
                // The same chain with nothing passed over.
                let shifted: Vec<Point> = c.pts.iter().map(|p| Point::new(p.x + 256, p.y + 256)).collect();
                let clip = Clip::new(canvas, canvas, c.wrap);
                let mut want = RgbaBuffer::new(64, 64);
                let mut put = |x: i32, y: i32, a: u8| {
                    for q in c.symmetry.resolve(canvas).images(Point::new(x, y)) {
                        if let Some((x, y)) = clip.admit(q.x, q.y) {
                            if want.get(x, y).a < a {
                                want.set(x, y, Rgba8::new(255, 0, 0, a));
                            }
                        }
                    }
                };
                if c.aa {
                    crate::raster::curve_aa(crate::raster::Window::ALL, &shifted, c.line_width as i32, &mut put);
                } else {
                    crate::raster::curve(crate::raster::Window::ALL, &shifted, c.line_width as i32, |_| false, |x, y| put(x, y, 255));
                }
                assert_eq!(c.render(Size::new(64, 64), canvas).content_hash(), want.content_hash(), "{look} {sym} {wrap}");
            }
        }
    }

    #[test]
    fn a_shape_keeps_the_mirror_it_was_made_with() {
        let (storage, canvas) = (Size::new(48, 48), IRect::new(16, 16, 16, 16));
        let l = Live::parse_spec("shape,Rectangle,1,1,2,2,0,0,#FF0000FF,fill,1,crisp,h,c,c,off").unwrap();
        let px = l.render(storage, canvas).unwrap();
        assert_eq!(px.get(16 + 1, 16 + 1), Rgba8::rgb(255, 0, 0));
        assert_eq!(px.get(16 + 14, 16 + 1), Rgba8::rgb(255, 0, 0), "the mirrored copy across the center");
        assert_eq!(l.name(), "shape");
        assert_eq!(Live::parse_spec("shape,Line,0,0,3,3,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off").unwrap().name(), "line");
    }

    #[test]
    fn two_flips_give_back_the_same_settings() {
        let specs = [
            "shape,Triangle,4,4,14,12,349,400,#FF0000FF,hollow,1,crisp,off,c,c,off",
            "shape,Triangle,4,4,14,12,0,0,#FF0000FF,hollow,1,crisp,off,c,c,off",
            // On a quarter turn a Transform rewrites the angle to 0; a flip must not.
            "shape,Rectangle,13,0,22,8,1571,0,#FF0000FF,fill,2,crisp,off,c,c,off",
            "shape,Ellipse,3,4,18,12,3142,0,#FF0000FF,hollow,1,crisp,h,20,c,off",
            "shape,Line,2,3,21,9,0,0,#FF0000FF,hollow,2,crisp,off,c,c,off",
            "gradient,Conical,-3,4,20,21,smooth,blue,#FF0000FF@0,#00FF0080@333333,#0000FFFF@1000000",
            "curve,00,#FF0000FF,3,crisp,off,c,c,off,48,320,96,32,352,64,432,288",
            // The middle of this one lies exactly between a pixel center and a pixel edge.
            "curve,00,#FF0000FF,1,crisp,off,c,c,off,0,0,8,0,16,0,24,8",
            // Every point on the axis of a left-to-right flip.
            "curve,00,#FF0000FF,1,crisp,off,c,c,off,4,0,4,8,4,16,4,40",
        ];
        for spec in specs {
            let made = Live::parse_spec(spec).unwrap();
            for across in [None, Some(31), Some(32)] {
                for horizontal in [true, false] {
                    let once = made.flipped(horizontal, across).unwrap().canonical();
                    let twice = once.flipped(horizontal, across).unwrap().canonical();
                    assert_eq!(twice.spec(), made.spec(), "{spec} {across:?} {horizontal}");
                }
            }
        }
        // Whole pixels stay whole: a curve on whole pixels has none between them afterwards.
        let c = Live::parse_spec("curve,00,#FF0000FF,1,crisp,off,c,c,off,48,320,96,32,352,64,432,288").unwrap();
        let Live::Curve(f) = c.flipped(true, None).unwrap() else { unreachable!() };
        assert!(f.pts.iter().all(|p| p.x % CURVE_UNIT == 0 && p.y % CURVE_UNIT == 0));
        // Text and Emoji have no points.
        assert!(Live::parse_spec("text,8,8,686f").unwrap().flipped(true, None).is_none());
    }

    #[test]
    fn a_flip_across_the_canvas_takes_the_mirror_axis_along() {
        let made = shape("shape,Rectangle,3,4,7,12,0,0,#FF0000FF,hollow,1,crisp,h,20,c,off");
        let own = made.flipped(true, None);
        assert_eq!(own.symmetry.ax, Some(20), "about its own center, the axis stays");
        let across = made.flipped(true, Some(31));
        assert_eq!((across.a.x.min(across.b.x), across.a.x.max(across.b.x)), (24, 28));
        assert_eq!(across.symmetry.ax, Some(42), "x = 10 went to x = 21");
        assert_eq!(made.flipped(false, Some(23)).symmetry.ax, Some(20), "top to bottom leaves it");
    }
}
