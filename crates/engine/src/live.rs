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
use crate::tool::{self, Clip, PaintMode, SymMode, Symmetry, ToolKind};

/// How far (canvas pixels) a shape endpoint may lie from the canvas origin: a Draft's endpoints
/// may leave the canvas, and a Move may carry them further.
pub const MAX_LIVE_COORD: i32 = 4096;
/// Line width cap of a Live shape (the tool's own setting is a `u16`; this keeps a hand-written
/// spec from asking for unbounded work).
pub const MAX_LIVE_LINE_WIDTH: u16 = 512;

/// Bytes of shell-owned settings a Text or Emoji layer may carry (the words of a long text
/// fit many times over).
pub const MAX_HELD_DATA: usize = 64 * 1024;

#[derive(Clone, Debug, PartialEq)]
pub enum Live {
    Shape(ShapeSpec),
    /// Typed words. The engine does not lay text out (the shell does, ADR 0039), so it holds
    /// what it needs and no more: where the text sits, and the shell's own settings (words,
    /// font, color…) as bytes it never reads.
    Text(Held),
    /// One emoji at a whole-number scale; held the same way (ADR 0059).
    Emoji(Held),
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
        Some(out)
    }

    /// The pivot a figure turns and scales about by its own tools: its center, in canvas half
    /// pixels (the unit a Transform's pivot is kept in).
    pub fn center2(&self) -> (i32, i32) {
        (self.a.x + self.b.x + 1, self.a.y + self.b.y + 1)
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
        let axis =|a: Option<i32>| a.map(|v| v.to_string()).unwrap_or_else(|| "c".to_string());
        format!(
            "shape,{},{},{},{},{},{},{},{},{},{},{},{},{},{},{}",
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
            self.symmetry.mode.token(),
            axis(self.symmetry.ax),
            axis(self.symmetry.ay),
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
        let axis = |i: usize| -> Result<Option<i32>, String> {
            if t[i] == "c" {
                Ok(None)
            } else {
                Ok(Some(int(i)?.clamp(0, 2 * (crate::geom::MAX_DIM as i32 - 1))))
            }
        };
        let kind = shape_kind_parse(t[1]).ok_or_else(|| format!("shape: bad kind '{}'", t[1]))?;
        let fill = match t[9] {
            "fill" => true,
            "hollow" => false,
            o => return Err(format!("shape: 'fill' or 'hollow', got '{}'", o)),
        };
        let aa = match t[11] {
            "aa" => true,
            "crisp" => false,
            o => return Err(format!("shape: 'aa' or 'crisp', got '{}'", o)),
        };
        let mode = match t[12] {
            "off" => SymMode::Off,
            "h" => SymMode::H,
            "v" => SymMode::V,
            "both" => SymMode::Both,
            o => return Err(format!("shape: bad symmetry '{}'", o)),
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
            aa,
            symmetry: Symmetry { mode, ax: axis(13)?, ay: axis(14)? },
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
        }
    }

    /// The canonical spec (see the module doc).
    pub fn spec(&self) -> String {
        match self {
            Live::Shape(s) => s.spec(),
            Live::Text(h) => h.spec("text"),
            Live::Emoji(h) => h.spec("emoji"),
        }
    }

    /// Parse spec tokens (already split on commas, trimmed). Strict; values are clamped to
    /// their ranges so every parsed Live is one the engine can draw.
    pub fn parse(tokens: &[&str]) -> Result<Live, String> {
        match tokens.first().copied() {
            Some("shape") => Ok(Live::Shape(ShapeSpec::parse(tokens)?)),
            Some("text") => Ok(Live::Text(Held::parse(tokens)?)),
            Some("emoji") => Ok(Live::Emoji(Held::parse(tokens)?)),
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
            Live::Shape(_) => true,
            Live::Text(_) | Live::Emoji(_) => false,
        }
    }

    /// The pixels the settings draw, when the engine can draw them itself.
    pub fn render(&self, storage: Size, canvas: IRect) -> Option<RgbaBuffer> {
        match self {
            Live::Shape(s) => Some(s.render(storage, canvas)),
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
        }
    }

    /// `{"kind":"shape","spec":"shape,…"}` for the state probe.
    pub fn json(&self) -> String {
        format!("{{\"kind\":\"{}\",\"spec\":\"{}\"}}", self.name(), self.spec())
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
        assert_eq!(wide.spec(), "shape,Line,0,0,4096,0,0,0,#FF0000FF,hollow,512,crisp,off,c,c,off");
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
}
