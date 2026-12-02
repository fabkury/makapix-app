//! Request 02: "Selection algebra", an animated artwork drawn with the Makapix Editor's engine.
//!
//!   selection-algebra <out.mkpx> <script-out.txt>
//!
//! Four acts, one per selection mode (Replace, Add, Subtract, Intersect). Each act starts with
//! the circle A selected, a square marquee B sweeps in, and the selection becomes `A <mode> B`.
//! The generator only WRITES an action script (the same DSL the app sends through `mkpx_run`)
//! and hands it to the engine. Every pixel is a `FillSelection()` of a mask built with the
//! selection tools and the four combine modes: the shapes, the dim "ghosts", the marching ants
//! (ring = shape Subtract shrunken shape; dashes = ring Subtract pie wedges), the mode glyphs,
//! the drifting backdrop and the wobbling title.

use makapix_engine::Session;
use std::fmt::Write as _;

const W: i32 = 128;
// A: circle. B: square (final resting place; it sweeps in from the right).
const A: (i32, i32, i32) = (50, 50, 30); // cx, cy, r
const B: (i32, i32, i32, i32) = (58, 42, 108, 92); // x0, y0, x1, y1

const BG: &str = "#0F2A22FF";
const BG_PATTERN: &str = "#17392EFF";
const GHOST_A: &str = "#1D4F63FF";
const GHOST_B: &str = "#5B2759FF";
const MARQUEE: &str = "#FF5FCFFF";
const SELECTED: &str = "#FFD447FF";
const FLASH: &str = "#FFFFFFFF";
const ANT_DARK: &str = "#000000FF";
const ANT_LIGHT: &str = "#FFFFFFFF";
const TITLE: &str = "#FFF4D6FF";
const TITLE_OUTLINE: &str = "#000000FF";
const TILE_OFF: &str = "#1D4B3CFF";
const GLYPH_OFF: &str = "#62A68AFF";

/// Every frame carries the same seven-layer stack, bottom to top. A layer a frame does not use
/// (no marquee outside the sweep, no ghosts before the combine) stays empty.
const LAYERS: [&str; 7] = ["Background", "Mode tiles", "Ghosts", "Selection", "Ants", "Marquee", "Title"];
const L_BACKGROUND: usize = 0;
const L_TILES: usize = 1;
const L_GHOSTS: usize = 2;
const L_SELECTION: usize = 3;
const L_ANTS: usize = 4;
const L_MARQUEE: usize = 5;
const L_TITLE: usize = 6;

const MODES: [&str; 4] = ["Replace", "Add", "Subtract", "Intersect"];

struct Script(String);

impl Script {
    fn line(&mut self, s: &str) {
        self.0.push_str(s);
        self.0.push('\n');
    }
    fn layer(&mut self, l: usize) {
        writeln!(self.0, "SetActiveLayer({l})").unwrap();
    }
    fn rect(&mut self, mode: &str, r: (i32, i32, i32, i32)) {
        writeln!(self.0, "SetSelectionMode({mode}); SelectTool(SelectRect); Stroke([({},{}),({},{})])", r.0, r.1, r.2, r.3).unwrap();
    }
    fn circle(&mut self, mode: &str, c: (i32, i32, i32)) {
        writeln!(self.0, "SetSelectionMode({mode}); SelectTool(SelectCircle); Stroke([({},{}),({},{})])", c.0, c.1, c.0 + c.2, c.1).unwrap();
    }
    fn fill(&mut self, color: &str) {
        writeln!(self.0, "SetPrimaryColor({color}); FillSelection()").unwrap();
    }
    /// Subtract `n` pie wedges around `(cx, cy)` from the selection: what is left of a ring is
    /// `n` dashes. `phase` (0..4) rotates the wedges a quarter period per step: marching ants.
    fn dash(&mut self, cx: i32, cy: i32, n: u32, phase: u32) {
        let period = std::f64::consts::TAU / n as f64;
        let pt = |a: f64| ((cx as f64 + 90.0 * a.cos()).round() as i32, (cy as f64 + 90.0 * a.sin()).round() as i32);
        for k in 0..n {
            let a0 = period * (k as f64 + phase as f64 / 4.0);
            let (p, q) = (pt(a0), pt(a0 + period / 2.0));
            writeln!(
                self.0,
                "SetSelectionMode(Subtract); SelectTool(SelectPoly); Stroke([({cx},{cy}),({},{}),({},{})])",
                p.0, p.1, q.0, q.1
            )
            .unwrap();
        }
    }
}

fn inset(r: (i32, i32, i32, i32), d: i32) -> (i32, i32, i32, i32) {
    (r.0 + d, r.1 + d, r.2 - d, r.3 - d)
}
fn shrink(c: (i32, i32, i32), d: i32) -> (i32, i32, i32) {
    (c.0, c.1, c.2 - d)
}
fn shift(r: (i32, i32, i32, i32), dx: i32) -> (i32, i32, i32, i32) {
    (r.0 + dx, r.1, r.2 + dx, r.3)
}

/// Marching ants around the current selection, which is `A` (mode None) or `A <mode> B`.
/// Each piece selects one 1 px stretch of the outline; it is filled dark, then dashed and
/// filled light.
fn ants(s: &mut Script, mode: Option<usize>, phase: u32) {
    type Piece = fn(&mut Script);
    let (pieces, center, n): (Vec<Piece>, (i32, i32), u32) = match mode {
        None => (
            vec![|s| {
                s.circle("Replace", A);
                s.circle("Subtract", shrink(A, 1));
            }],
            (A.0, A.1),
            16,
        ),
        Some(0) => (
            vec![|s| {
                s.rect("Replace", B);
                s.rect("Subtract", inset(B, 1));
            }],
            ((B.0 + B.2) / 2, (B.1 + B.3) / 2),
            16,
        ),
        Some(1) => (
            vec![|s| {
                s.circle("Replace", A);
                s.rect("Add", B);
                s.circle("Subtract", shrink(A, 1));
                s.rect("Subtract", inset(B, 1));
            }],
            (64, 58),
            20,
        ),
        Some(2) => (
            vec![
                |s| {
                    s.circle("Replace", A);
                    s.circle("Subtract", shrink(A, 1));
                    s.rect("Subtract", B);
                },
                |s| {
                    s.rect("Replace", inset(B, -1));
                    s.rect("Subtract", B);
                    s.circle("Intersect", A);
                },
            ],
            (A.0 - 8, A.1 - 4),
            16,
        ),
        _ => (
            vec![
                |s| {
                    s.circle("Replace", A);
                    s.circle("Subtract", shrink(A, 1));
                    s.rect("Intersect", B);
                },
                |s| {
                    s.rect("Replace", B);
                    s.rect("Subtract", inset(B, 1));
                    s.circle("Intersect", A);
                },
            ],
            (68, 60),
            10,
        ),
    };
    for piece in pieces {
        piece(s);
        s.fill(ANT_DARK);
        s.dash(center.0, center.1, n, phase);
        s.fill(ANT_LIGHT);
    }
}

/// The backdrop: a lattice of small diamonds drifting upward, `t` px so far. Diagonal "/" bands
/// are Added into one mask, then the gaps between "\" bands are Subtracted, which leaves the
/// diamonds where the two families cross. The lattice repeats every `LATTICE` px of drift.
const LATTICE: i32 = 16;
const DIAMOND: i32 = 6;
fn backdrop(s: &mut Script, t: i32) {
    s.line("SelectAll()");
    s.fill(BG);
    let (y0, y1) = (-8, W + 8);
    let h = y1 - y0;
    let t = t.rem_euclid(LATTICE);
    // "/" bands: x + y in [c, c + DIAMOND).
    let mut first = true;
    let mut c = -LATTICE - t;
    while c < 2 * W + LATTICE {
        let (a, b) = (c - y0, c + DIAMOND - y0);
        writeln!(
            s.0,
            "SetSelectionMode({}); SelectTool(SelectPoly); Stroke([({a},{y0}),({b},{y0}),({},{y1}),({},{y1})])",
            if first { "Replace" } else { "Add" },
            b - h,
            a - h
        )
        .unwrap();
        first = false;
        c += LATTICE;
    }
    // Gaps between "\" bands: x - y in [d + DIAMOND, d + LATTICE).
    let mut d = -W - 2 * LATTICE + t;
    while d < W + LATTICE {
        let (a, b) = (d + DIAMOND + y0, d + LATTICE + y0);
        writeln!(
            s.0,
            "SetSelectionMode(Subtract); SelectTool(SelectPoly); Stroke([({a},{y0}),({b},{y0}),({},{y1}),({},{y1})])",
            b + h,
            a + h
        )
        .unwrap();
        d += LATTICE;
    }
    s.fill(BG_PATTERN);
}

/// A lowercase pixel glyph: its rows, and the row it starts on (0 = ascender line, 2 = x-height,
/// 6 = baseline, 8 = bottom of a descender).
fn glyph(ch: char) -> (&'static [&'static str], i32) {
    match ch {
        's' => (&[".####", "#....", ".###.", "....#", "####."], 2),
        'e' => (&[".###.", "#...#", "#####", "#....", ".####"], 2),
        'l' => (&["#.", "#.", "#.", "#.", "#.", "#.", ".#"], 0),
        'c' => (&[".####", "#....", "#....", "#....", ".####"], 2),
        't' => (&[".#..", ".#..", "####", ".#..", ".#..", ".#..", "..##"], 0),
        'i' => (&["#", ".", "#", "#", "#", "#", "#"], 0),
        'o' => (&[".###.", "#...#", "#...#", "#...#", ".###."], 2),
        'n' => (&["####.", "#...#", "#...#", "#...#", "#...#"], 2),
        'a' => (&[".###.", "....#", ".####", "#...#", ".####"], 2),
        'g' => (&[".####", "#...#", "#...#", "#...#", ".####", "....#", ".###."], 2),
        'b' => (&["#....", "#....", "####.", "#...#", "#...#", "#...#", "####."], 0),
        'r' => (&["#.##", "##..", "#...", "#...", "#..."], 2),
        _ => (&["...."], 0), // the word gap
    }
}

/// The title, each letter riding a vertical wave that travels along the text and repeats every
/// `WOBBLE` frames. Every letter is a set of pixel runs. The outline is the same runs, each grown
/// by 1 px on all sides and combined with Add; the letters are filled over it.
const WOBBLE: usize = 16;
fn title(s: &mut Script, frame: usize) {
    const TEXT: &str = "selection algebra";
    let width: i32 = TEXT.chars().map(|c| glyph(c).0[0].len() as i32 + 1).sum::<i32>() - 1;
    let mut runs: Vec<(i32, i32, i32, i32)> = Vec::new();
    let mut x = (W - width) / 2;
    for (i, ch) in TEXT.chars().enumerate() {
        let (rows, top) = glyph(ch);
        // A triangle wave in whole pixels: every letter moves exactly 1 px every 2 frames, and
        // each letter runs 2 frames (1 px) behind the one before it. (A rounded sine held some
        // heights for 2 frames and others for 3, and a fractional per-letter phase made the
        // letters step out of rhythm: it read as jitter.)
        const WAVE: [i32; 8] = [0, 1, 2, 1, 0, -1, -2, -1];
        let step = (frame + WOBBLE * TEXT.len() - 2 * i) % WOBBLE / 2;
        let y = 5 + top + WAVE[step];
        for (r, row) in rows.iter().enumerate() {
            let b = row.as_bytes();
            let mut c = 0;
            while c < b.len() {
                if b[c] == b'#' {
                    let start = c;
                    while c < b.len() && b[c] == b'#' {
                        c += 1;
                    }
                    runs.push((x + start as i32, y + r as i32, x + c as i32 - 1, y + r as i32));
                } else {
                    c += 1;
                }
            }
        }
        x += rows[0].len() as i32 + 1;
    }
    for (grow, color) in [(1, TITLE_OUTLINE), (0, TITLE)] {
        for (k, run) in runs.iter().enumerate() {
            s.rect(if k == 0 { "Replace" } else { "Add" }, inset(*run, -grow));
        }
        s.fill(color);
    }
}

/// The row of four mode tiles (= + - and the intersection sign); `active` is lit.
fn tiles(s: &mut Script, active: usize) {
    for m in 0..4 {
        let (x, y) = (23 + 22 * m as i32, 106);
        let r = |a: i32, b: i32, c: i32, d: i32| (x + a, y + b, x + c, y + d);
        // Tile: a square with its four corner pixels subtracted.
        s.rect("Replace", r(0, 0, 15, 15));
        for (cx, cy) in [(0, 0), (15, 0), (0, 15), (15, 15)] {
            s.rect("Subtract", r(cx, cy, cx, cy));
        }
        s.fill(if m == active { SELECTED } else { TILE_OFF });
        match m {
            0 => {
                s.rect("Replace", r(4, 5, 11, 6));
                s.rect("Add", r(4, 9, 11, 10));
            }
            1 => {
                s.rect("Replace", r(4, 7, 11, 8));
                s.rect("Add", r(7, 4, 8, 11));
            }
            2 => s.rect("Replace", r(4, 7, 11, 8)),
            _ => {
                s.rect("Replace", r(4, 4, 11, 11));
                s.rect("Subtract", r(6, 6, 9, 11));
                s.rect("Subtract", r(4, 4, 4, 4));
                s.rect("Subtract", r(11, 4, 11, 4));
            }
        }
        s.fill(if m == active { BG } else { GLYPH_OFF });
    }
}

enum Phase {
    Before,     // A is selected
    Sweep(i32), // the B marquee slides in, still `dx` px right of its resting place
    Flash,      // the combine lands
    Hold,       // A <mode> B is selected
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() != 3 {
        eprintln!("usage: selection-algebra <out.mkpx> <script-out.txt>");
        std::process::exit(2);
    }
    // Every frame lasts FRAME_MS, so the backdrop drifts at a constant speed. One act =
    // 3 + 5 + 1 + 15 = 24 frames; four acts = 96 frames, a whole number of ant cycles (4 frames)
    // and of lattice periods (the backdrop drifts 1 px every 2 frames: 48 px = 3 x LATTICE).
    const FRAME_MS: u32 = 120;
    let mut act: Vec<(Phase, u32)> = Vec::new();
    act.extend((0..3).map(|_| (Phase::Before, FRAME_MS)));
    act.extend([56, 32, 16, 6, 0].map(|dx| (Phase::Sweep(dx), FRAME_MS)));
    act.push((Phase::Flash, FRAME_MS));
    act.extend((0..15).map(|_| (Phase::Hold, FRAME_MS)));

    let mut s = Script(String::new());
    let mut durations = Vec::new();
    for (m, mode) in MODES.iter().enumerate() {
        for (phase, ms) in &act {
            let i = durations.len();
            if i > 0 {
                s.line("AddFrame()");
            }
            writeln!(s.0, "SetActiveFrame({i}); SetFrameDuration({i},{ms})").unwrap();
            let march = i as u32 % 4;
            for _ in 1..LAYERS.len() {
                s.line("AddLayer()");
            }
            for (l, name) in LAYERS.iter().enumerate() {
                writeln!(s.0, "RenameLayer({l}, {name})").unwrap();
            }
            s.layer(L_BACKGROUND);
            backdrop(&mut s, i as i32 / 2);
            s.layer(L_TITLE);
            title(&mut s, i);
            s.layer(L_TILES);
            tiles(&mut s, m);
            match phase {
                Phase::Before | Phase::Sweep(_) => {
                    s.layer(L_SELECTION);
                    s.circle("Replace", A);
                    s.fill(SELECTED);
                    s.layer(L_ANTS);
                    ants(&mut s, None, march);
                    if let Phase::Sweep(dx) = phase {
                        s.layer(L_MARQUEE);
                        // The marquee being dragged: a 2 px hollow square.
                        s.rect("Replace", shift(B, *dx));
                        s.rect("Subtract", inset(shift(B, *dx), 2));
                        s.fill(MARQUEE);
                    }
                }
                Phase::Flash | Phase::Hold => {
                    // Ghosts: where A and B were.
                    s.layer(L_GHOSTS);
                    s.circle("Replace", A);
                    s.fill(GHOST_A);
                    s.rect("Replace", B);
                    s.fill(GHOST_B);
                    // The act itself: the selection is A, then B is combined in with the mode.
                    s.layer(L_SELECTION);
                    s.circle("Replace", A);
                    s.rect(mode, B);
                    if matches!(phase, Phase::Flash) {
                        s.fill(FLASH);
                    } else {
                        s.fill(SELECTED);
                        s.layer(L_ANTS);
                        ants(&mut s, Some(m), march);
                    }
                }
            }
            durations.push(*ms);
        }
    }
    s.line("SelectNone(); SetSelectionMode(Replace); SetActiveFrame(0); SetActiveLayer(0)");

    let mut session = Session::new(W as u16, W as u16);
    session.run_script(&s.0).expect("script");
    assert_eq!(session.doc.frames.len(), durations.len());
    assert!(session.doc.frames.iter().all(|f| f.layers.len() == LAYERS.len()));
    assert_eq!(durations.len() % 4, 0, "the ants must loop");
    assert_eq!((durations.len() as i32 / 2) % LATTICE, 0, "the backdrop must loop");
    assert_eq!(durations.len() % WOBBLE, 0, "the title must loop");
    for (f, &ms) in session.doc.frames.iter().zip(&durations) {
        assert_eq!(f.duration_us, ms * 1000, "a duration was clamped");
    }
    std::fs::write(&a[1], session.save_bytes()).expect("write mkpx");
    std::fs::write(&a[2], &s.0).expect("write script");
    println!("{W}x{W} frames={} loop_ms={}", durations.len(), durations.iter().sum::<u32>());
}
