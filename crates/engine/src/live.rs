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

    fn spec(&self) -> String {
        let axis = |a: Option<i32>| a.map(|v| v.to_string()).unwrap_or_else(|| "c".to_string());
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
