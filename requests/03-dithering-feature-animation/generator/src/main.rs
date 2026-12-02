//! Request 03: "Dithering", an animated tour of the Makapix Editor's dithering feature, drawn
//! with the Editor's own engine.
//!
//!   dithering <out.mkpx> <script-out.txt>
//!
//! Four acts, one per place dithering lives in the Editor:
//!
//!   1. Gradient + Dither: a Linear gradient whose drag turns a full circle while the Dither
//!      walks all 16 families (`SetGradientDither`).
//!   2. Brush + Pattern, then Invert: a stroke through a checker tile, then a second stroke in
//!      another color through the inverted tile (`SetPattern`).
//!   3. Bucket + Pattern: nested outlined rings, each Bucket-filled through a denser Bayer tile.
//!   4. Eraser + Pattern: a solid block erased in bands through Bayer tiles, sparse to dense.
//!
//! The generator only WRITES an action script (the same DSL the app sends through `mkpx_run`)
//! and hands it to the engine. The backdrop is a Bucket fill through a drifting Pattern tile.

use makapix_engine::tool::{bayer_threshold, DitherKind, Pattern};
use makapix_engine::Session;
use std::fmt::Write as _;

const W: i32 = 128;

// The whole palette: every other shade on screen is two of these, dithered.
const NAVY: &str = "#1A1836FF";
const NAVY_LIGHT: &str = "#2A2658FF";
const INK: &str = "#0B0A1AFF";
const CREAM: &str = "#FFF1D0FF";
const ORANGE: &str = "#FF9F43FF";
const MAGENTA: &str = "#E84A8AFF";
const TEAL: &str = "#2EC4B6FF";

/// Every frame carries the same eight-layer stack, bottom to top. A layer a frame does not use
/// stays empty.
const LAYERS: [&str; 8] = ["Background", "Act tiles", "Stage", "Paint A", "Paint B", "Outlines", "Cursor", "Title"];
const L_BACKGROUND: usize = 0;
const L_TILES: usize = 1;
const L_STAGE: usize = 2;
const L_PAINT_A: usize = 3;
const L_PAINT_B: usize = 4;
const L_OUTLINES: usize = 5;
const L_CURSOR: usize = 6;
const L_TITLE: usize = 7;

type Rect = (i32, i32, i32, i32);
/// The stage every act plays on.
const PANEL: Rect = (16, 29, 111, 100);

const FRAME_MS: u32 = 120;
const ACT1: usize = 48; // 16 dither families x 3 frames
const ACT: usize = 32; // acts 2 and 4
const ACT3: usize = 48; // the ball, plus a hold without its outlines
const ACT_LEN: [usize; 4] = [ACT1, ACT, ACT3, ACT];
const FRAMES: usize = ACT1 + ACT + ACT3 + ACT;

struct Script(String);

impl Script {
    fn line(&mut self, s: &str) {
        self.0.push_str(s);
        self.0.push('\n');
    }
    fn layer(&mut self, l: usize) {
        writeln!(self.0, "SetActiveLayer({l})").unwrap();
    }
    fn rect(&mut self, mode: &str, r: Rect) {
        writeln!(self.0, "SetSelectionMode({mode}); SelectTool(SelectRect); Stroke([({},{}),({},{})])", r.0, r.1, r.2, r.3).unwrap();
    }
    fn circle(&mut self, mode: &str, c: (i32, i32, i32)) {
        writeln!(self.0, "SetSelectionMode({mode}); SelectTool(SelectCircle); Stroke([({},{}),({},{})])", c.0, c.1, c.0 + c.2, c.1).unwrap();
    }
    fn fill(&mut self, color: &str) {
        writeln!(self.0, "SetPrimaryColor({color}); FillSelection()").unwrap();
    }
    /// Select a rectangle with its four corner pixels cut off.
    fn rounded(&mut self, r: Rect) {
        self.rect("Replace", r);
        for (x, y) in [(r.0, r.1), (r.2, r.1), (r.0, r.3), (r.2, r.3)] {
            self.rect("Subtract", (x, y, x, y));
        }
    }
    /// Fill a bitmap (`#` = pixel) at `(x, y)`, each cell `scale` px, grown by `grow` px.
    fn bitmap(&mut self, rows: &[&str], x: i32, y: i32, scale: i32, grow: i32, first: &mut bool) {
        for (r, row) in rows.iter().enumerate() {
            let b = row.as_bytes();
            let mut c = 0;
            while c < b.len() {
                if b[c] != b'#' {
                    c += 1;
                    continue;
                }
                let start = c;
                while c < b.len() && b[c] == b'#' {
                    c += 1;
                }
                let run = (x + scale * start as i32, y + scale * r as i32, x + scale * c as i32 - 1, y + scale * (r as i32 + 1) - 1);
                self.rect(if *first { "Replace" } else { "Add" }, inset(run, -grow));
                *first = false;
            }
        }
    }
    /// A hollow 1 px marker (the tool cursor): cream ring on an ink ring.
    fn ring(&mut self, c: (i32, i32, i32)) {
        self.circle("Replace", (c.0, c.1, c.2 + 1));
        self.circle("Subtract", (c.0, c.1, c.2 - 2));
        self.fill(INK);
        self.circle("Replace", c);
        self.circle("Subtract", (c.0, c.1, c.2 - 1));
        self.fill(CREAM);
    }
}

fn inset(r: Rect, d: i32) -> Rect {
    (r.0 + d, r.1 + d, r.2 - d, r.3 - d)
}

/// The `SetPattern(w,h,hex)` line of a tile given as rows (`#` = ON).
fn pattern(rows: &[String]) -> String {
    let rows: Vec<&str> = rows.iter().map(String::as_str).collect();
    Pattern::from_rows(&rows).expect("tile").to_dsl()
}

/// The Bayer 4x4 tile of density `level`/16: the catalog's "Bayer" ramp.
fn bayer(level: u16) -> String {
    let rows: Vec<String> =
        (0..4).map(|y| (0..4).map(|x| if bayer_threshold(4, x, y) < level { '#' } else { '.' }).collect()).collect();
    pattern(&rows)
}

/// The backdrop: flat navy, then a Bucket fill through a sparse 8x8 tile of small plus signs.
/// The tile is shifted `t` px up and to the right (a shifted tile is a different pattern), so
/// the plus signs drift; the drift repeats every `DRIFT` px.
const DRIFT: i32 = 8;
fn backdrop(s: &mut Script, t: i32) {
    const TILE: [&str; 8] = ["...#....", "..###...", "...#....", "........", ".......#", "#.....##", ".......#", "........"];
    let t = t.rem_euclid(DRIFT);
    let rows: Vec<String> = (0..8)
        .map(|y| (0..8).map(|x| TILE[((y + t) % 8) as usize].as_bytes()[((x - t).rem_euclid(8)) as usize] as char).collect())
        .collect();
    s.line("SelectAll()");
    s.fill(NAVY);
    writeln!(s.0, "SelectNone(); SelectTool(Bucket); SetContiguous(true); SetPrimaryColor({NAVY_LIGHT}); {}; Tap(0,0); SetPattern(off)", pattern(&rows))
        .unwrap();
}

/// A lowercase pixel glyph: its rows, and the row it starts on (0 = ascender line, 2 = x-height,
/// 6 = baseline, 8 = bottom of a descender). The font of request 02, plus `d` and `h`.
fn glyph(ch: char) -> (&'static [&'static str], i32) {
    match ch {
        'd' => (&["....#", "....#", ".####", "#...#", "#...#", "#...#", ".####"], 0),
        'i' => (&["#", ".", "#", "#", "#", "#", "#"], 0),
        't' => (&[".#..", ".#..", "####", ".#..", ".#..", ".#..", "..##"], 0),
        'h' => (&["#....", "#....", "####.", "#...#", "#...#", "#...#", "#...#"], 0),
        'e' => (&[".###.", "#...#", "#####", "#....", ".####"], 2),
        'r' => (&["#.##", "##..", "#...", "#...", "#..."], 2),
        'n' => (&["####.", "#...#", "#...#", "#...#", "#...#"], 2),
        'g' => (&[".####", "#...#", "#...#", "#...#", ".####", "....#", ".###."], 2),
        _ => unreachable!(),
    }
}

/// The title at double size, each letter riding a whole-pixel triangle wave that travels along
/// the text and repeats every `WOBBLE` frames: every letter moves exactly 1 px every 2 frames,
/// each one 2 frames behind the letter before it (the even wobble settled in request 02).
const WOBBLE: usize = 16;
fn title(s: &mut Script, frame: usize) {
    const TEXT: &str = "dithering";
    const WAVE: [i32; 8] = [0, 1, 2, 1, 0, -1, -2, -1];
    let width: i32 = TEXT.chars().map(|c| 2 * (glyph(c).0[0].len() as i32 + 1)).sum::<i32>() - 2;
    for (grow, color) in [(1, INK), (0, CREAM)] {
        let mut x = (W - width) / 2;
        let mut first = true;
        for (i, ch) in TEXT.chars().enumerate() {
            let (rows, top) = glyph(ch);
            let step = (frame + WOBBLE * TEXT.len() - 2 * i) % WOBBLE / 2;
            s.bitmap(rows, x, 3 + 2 * top + WAVE[step], 2, grow, &mut first);
            x += 2 * (rows[0].len() as i32 + 1);
        }
        s.fill(color);
    }
}

/// The row of four act tiles (gradient, brush, bucket, eraser); `active` is lit. The gradient
/// icon is a real dithered gradient.
fn tiles(s: &mut Script, active: usize) {
    const BRUSH: [&str; 10] =
        ["........##", ".......###", "......###.", ".....###..", "....###...", "..#.##....", ".###......", ".###......", "###.......", "#........."];
    const BUCKET: [&str; 10] =
        ["....##....", "...#..#...", "..#....#..", ".########.", ".########.", ".########.", "..######.#", "...####..#", "....##...#", ".........."];
    const ERASER: [&str; 10] =
        ["......##..", ".....####.", "....######", "...######.", "..######..", ".##.###...", "####.#....", ".####.....", "..##......", ".........."];
    for m in 0..4 {
        let (x, y) = (23 + 22 * m as i32, 107);
        let (tile, icon) = if m == active { (CREAM, INK) } else { (INK, TEAL) };
        s.rounded((x, y, x + 15, y + 15));
        s.fill(tile);
        if m == 0 {
            s.rect("Replace", (x + 3, y + 3, x + 12, y + 12));
            writeln!(
                s.0,
                "SelectTool(Gradient); SetGradientType(Linear); SetGradientSmoothstep(false); SetGradientStops({icon}@0,{tile}@1); SetGradientDither(4); ShapeSet({},{},{},{}); ShapeCommit()",
                x + 2,
                y + 3,
                x + 13,
                y + 3
            )
            .unwrap();
        } else {
            s.bitmap(&[BRUSH, BUCKET, ERASER][m - 1], x + 3, y + 3, 1, 0, &mut true);
            s.fill(icon);
        }
    }
}

/// The dark panel acts 1-3 play on.
fn panel(s: &mut Script) {
    s.layer(L_STAGE);
    s.rounded(inset(PANEL, -1));
    s.fill(INK);
}

/// Act 1: Gradient + Dither. Three frames per family; the drag turns once per act.
fn act_gradient(s: &mut Script, f: usize) {
    let kind = DitherKind::ALL[1 + f / 3]; // [0] is Off
    let (from, to) = match kind {
        DitherKind::Bayer(_) => (MAGENTA, CREAM),
        DitherKind::BlueNoise | DitherKind::Halftone(_) => (ORANGE, INK),
        DitherKind::HLines(_) => (TEAL, CREAM),
        DitherKind::VLines(_) => (MAGENTA, INK),
        DitherKind::Diagonal(_) => (ORANGE, CREAM),
        _ => (TEAL, INK),
    };
    let a = std::f64::consts::TAU * f as f64 / ACT1 as f64;
    let (cx, cy) = ((PANEL.0 + PANEL.2 + 1) as f64 / 2.0, (PANEL.1 + PANEL.3 + 1) as f64 / 2.0);
    let end = |r: f64| ((cx + r * a.cos()).round() as i32, (cy + r * a.sin()).round() as i32);
    let (p0, p1) = (end(-30.0), end(30.0));
    panel(s);
    s.layer(L_PAINT_A);
    s.rect("Replace", PANEL);
    writeln!(
        s.0,
        "SelectTool(Gradient); SetGradientType(Linear); SetGradientSmoothstep(false); SetGradientStops({from}@0,{to}@1); SetGradientDither({}); ShapeSet({},{},{},{}); ShapeCommit()",
        kind.to_dsl(),
        p0.0,
        p0.1,
        p1.0,
        p1.1
    )
    .unwrap();
    // The drag itself: start and end handles.
    s.layer(L_CURSOR);
    for p in [p0, p1] {
        s.circle("Replace", (p.0, p.1, 3));
        s.fill(INK);
        s.circle("Replace", (p.0, p.1, 2));
        s.fill(CREAM);
    }
    s.circle("Replace", (p0.0, p0.1, 1));
    s.fill(INK);
}

/// Act 2: Brush + Pattern, then the same tile inverted. Two waves in antiphase; where they
/// cross, the complementary tiles interleave and neither stroke covers the other.
fn act_brush(s: &mut Script, f: usize) {
    const STEPS: usize = 12;
    const SIZE: i32 = 18;
    panel(s);
    let (x0, x1, cy) = (PANEL.0 + 10, PANEL.2 - 10, (PANEL.1 + PANEL.3) / 2);
    let wave = |x: i32, sign: f64| cy + (sign * 18.0 * (std::f64::consts::TAU * (x - x0) as f64 / (x1 - x0) as f64).sin()).round() as i32;
    let strokes = [(L_PAINT_A, TEAL, "SetPattern(2,2,9)", 1.0), (L_PAINT_B, ORANGE, "SetPattern(2,2,6)", -1.0)];
    for (k, (layer, color, tile, sign)) in strokes.into_iter().enumerate() {
        if f < k * STEPS {
            break;
        }
        let done = (f - k * STEPS + 1).min(STEPS) as i32;
        let head = x0 + (x1 - x0) * done / STEPS as i32;
        let pts: Vec<String> = (x0..=head).step_by(2).chain([head]).map(|x| format!("({x},{})", wave(x, sign))).collect();
        s.layer(layer);
        s.rect("Replace", PANEL);
        writeln!(
            s.0,
            "SelectTool(Brush); SetBrushShape(Round); SetBrushSize({SIZE}); SetAA(false); SetPrimaryColor({color}); {tile}; Stroke([{}]); SetPattern(off)",
            pts.join(",")
        )
        .unwrap();
        if f < (k + 1) * STEPS {
            s.layer(L_CURSOR);
            s.ring((head, wave(head, sign), SIZE / 2));
        }
    }
}

/// Act 3: Bucket + Pattern, with "All layers" on. The cream ball is on Paint A and its ink ring
/// outlines are on the Outlines layer above it. The Bucket reads the composite, so the outlines
/// bound each flood, but it paints on Paint A: each ring is filled through a sparser Bayer tile,
/// outside in, seven shades out of two colors. Once the ball is done the Outlines layer is
/// hidden and the bare dithered ball holds.
fn act_bucket(s: &mut Script, f: usize) {
    const RINGS: i32 = 7;
    const STEP: usize = 4; // frames per ring
    const LINES_OFF: usize = 34; // the Outlines layer is hidden from this frame on
    panel(s);
    // Each ring sits about 2 px up and to the left of the one around it (the highlight side).
    // Discs of even diameter, selected by their bounding box: no 1 px nubs at the four poles.
    let ring = |k: i32| (67 - (3 * k + 1) / 2, 66 - 3 * k / 2, 33 - 5 * k);
    let disc = |s: &mut Script, mode: &str, k: i32, grow: i32| {
        let (cx, cy, r) = ring(k);
        let r = r + grow;
        writeln!(s.0, "SetSelectionMode({mode}); SelectTool(SelectEllipse); Stroke([({},{}),({},{})])", cx - r, cy - r, cx + r - 1, cy + r - 1).unwrap();
    };
    s.layer(L_PAINT_A);
    disc(s, "Replace", 0, 0);
    s.fill(CREAM);
    s.layer(L_OUTLINES);
    for k in 0..RINGS {
        disc(s, if k == 0 { "Replace" } else { "Add" }, k, 0);
        disc(s, "Subtract", k, -1);
    }
    s.fill(INK);
    s.line("SelectNone()");
    s.layer(L_PAINT_A);
    for k in 0..RINGS {
        let at = STEP * (k as usize + 1);
        if f < at {
            break;
        }
        // A point inside ring k but outside ring k + 1: toward the lower right, where the
        // band is widest. The innermost disc takes its center.
        let (cx, cy, r) = ring(k);
        let d = if k == RINGS - 1 { 0 } else { ((r - 3) as f64 * std::f64::consts::FRAC_1_SQRT_2).round() as i32 };
        let (x, y) = (cx + d - 1, cy + d - 1);
        writeln!(
            s.0,
            "SelectTool(Bucket); SetContiguous(true); SetFillAllLayers(true); SetPrimaryColor({MAGENTA}); {}; Tap({x},{y}); SetPattern(off); SetFillAllLayers(false)",
            bayer(14 - 2 * k as u16)
        )
        .unwrap();
        if f < at + 2 {
            s.layer(L_CURSOR);
            s.ring((x, y, 3));
            s.line("SelectNone()");
            s.layer(L_PAINT_A);
        }
    }
    if f >= LINES_OFF {
        // The floods stopped at the outlines, so under each one Paint A is still a 1 px cream
        // seam. Each seam takes the tile of the ring it encloses (a non-contiguous fill clipped
        // to the seam), then the outlines are hidden.
        for k in 0..RINGS {
            let (cx, cy, r) = ring(k);
            disc(s, "Replace", k, 0);
            disc(s, "Subtract", k, -1);
            writeln!(
                s.0,
                "SelectTool(Bucket); SetContiguous(false); SetPrimaryColor({MAGENTA}); {}; Tap({},{cy}); SetPattern(off); SetContiguous(true)",
                bayer(14 - 2 * k as u16),
                cx - r + 1 // the disc's leftmost pixel: the oval tool keeps 1 px inside its box here
            )
            .unwrap();
        }
        writeln!(s.0, "SelectNone(); SetLayerVisible({L_OUTLINES}, false)").unwrap();
    }
}

/// Act 4: Eraser + Pattern. A solid block; the Eraser sweeps it band by band through denser
/// and denser Bayer tiles, so the block fades into the backdrop.
fn act_eraser(s: &mut Script, f: usize) {
    const BAND: i32 = 12;
    const STEPS: usize = 5;
    let block = inset(PANEL, -1);
    s.layer(L_PAINT_A);
    s.rounded(block);
    s.fill(INK);
    s.rect("Replace", PANEL);
    s.fill(TEAL);
    // Band 0 stays solid; bands 1..=5 are erased through 3/16 .. 15/16.
    for b in 1..=5usize {
        if f < (b - 1) * STEPS {
            break;
        }
        let done = (f - (b - 1) * STEPS + 1).min(STEPS) as i32;
        let (y0, y1) = (PANEL.1 + BAND * b as i32, (PANEL.1 + BAND * (b as i32 + 1) - 1).max(if b == 5 { block.3 } else { 0 }));
        let head = block.0 + (block.2 - block.0) * done / STEPS as i32;
        let mid = (y0 + y1) / 2;
        s.layer(L_PAINT_A);
        s.rect("Replace", (block.0, y0, head, y1));
        writeln!(
            s.0,
            "SelectTool(Eraser); SetBrushShape(Square); SetBrushSize(24); {}; Stroke([({},{mid}),({head},{mid})]); SetPattern(off)",
            bayer(3 * b as u16),
            block.0
        )
        .unwrap();
        if f < b * STEPS {
            // The eraser's square cursor at the head of the sweep.
            s.layer(L_CURSOR);
            let c = (head - BAND / 2, y0, head + BAND / 2 - 1, y0 + BAND - 1);
            s.rect("Replace", inset(c, -1));
            s.rect("Subtract", inset(c, 1));
            s.fill(INK);
            s.rect("Replace", c);
            s.rect("Subtract", inset(c, 1));
            s.fill(CREAM);
        }
    }
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() != 3 {
        eprintln!("usage: dithering <out.mkpx> <script-out.txt>");
        std::process::exit(2);
    }
    assert_eq!(ACT1, 3 * (DitherKind::ALL.len() - 1), "three frames per dither family");
    assert_eq!(FRAMES % WOBBLE, 0, "the title must loop");
    assert_eq!(FRAMES % (2 * DRIFT as usize), 0, "the backdrop must loop");

    let mut s = Script(String::new());
    for i in 0..FRAMES {
        if i > 0 {
            s.line("AddFrame()");
        }
        writeln!(s.0, "SetActiveFrame({i}); SetFrameDuration({i},{FRAME_MS})").unwrap();
        for _ in 1..LAYERS.len() {
            s.line("AddLayer()");
        }
        for (l, name) in LAYERS.iter().enumerate() {
            writeln!(s.0, "RenameLayer({l}, {name})").unwrap();
        }
        s.line("SetPattern(off)");
        s.layer(L_BACKGROUND);
        backdrop(&mut s, i as i32 / 2);
        s.layer(L_TITLE);
        title(&mut s, i);
        let (mut act, mut f) = (0, i);
        while f >= ACT_LEN[act] {
            f -= ACT_LEN[act];
            act += 1;
        }
        s.layer(L_TILES);
        tiles(&mut s, act);
        match act {
            0 => act_gradient(&mut s, f),
            1 => act_brush(&mut s, f),
            2 => act_bucket(&mut s, f),
            _ => act_eraser(&mut s, f),
        }
    }
    s.line("SelectNone(); SetPattern(off); SetSelectionMode(Replace); SetActiveFrame(0); SetActiveLayer(0)");

    let mut session = Session::new(W as u16, W as u16);
    session.run_script(&s.0).expect("script");
    assert_eq!(session.doc.frames.len(), FRAMES);
    assert!(session.doc.frames.iter().all(|f| f.layers.len() == LAYERS.len()));
    assert!(session.doc.frames.iter().all(|f| f.duration_us == FRAME_MS * 1000), "a duration was clamped");
    std::fs::write(&a[1], session.save_bytes()).expect("write mkpx");
    std::fs::write(&a[2], &s.0).expect("write script");
    println!("{W}x{W} frames={FRAMES} loop_ms={}", FRAMES as u32 * FRAME_MS);
}
