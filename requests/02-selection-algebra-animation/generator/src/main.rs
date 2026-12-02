//! Request 02: "Selection algebra", an animated artwork drawn with the Makapix Editor's engine.
//!
//!   selection-algebra <out.mkpx> <script-out.txt>
//!
//! Four acts, one per selection mode (Replace, Add, Subtract, Intersect). Each act starts with
//! the circle A selected, a square marquee B sweeps in, and the selection becomes `A <mode> B`.
//! The generator only WRITES an action script (the same DSL the app sends through `mkpx_run`)
//! and hands it to the engine. Every pixel is a `FillSelection()` of a mask built with the
//! selection tools and the four combine modes: the shapes, the dim "ghosts", the marching ants
//! (ring = shape Subtract shrunken shape; dashes = ring Subtract pie wedges), the mode glyphs.

use makapix_engine::Session;
use std::fmt::Write as _;

const W: i32 = 128;
// A: circle. B: square (final resting place; it sweeps in from the right).
const A: (i32, i32, i32) = (50, 50, 30); // cx, cy, r
const B: (i32, i32, i32, i32) = (58, 42, 108, 92); // x0, y0, x1, y1

const BG: &str = "#12122AFF";
const GHOST_A: &str = "#1D4F63FF";
const GHOST_B: &str = "#5B2759FF";
const MARQUEE: &str = "#FF5FCFFF";
const SELECTED: &str = "#FFD447FF";
const FLASH: &str = "#FFFFFFFF";
const ANT_DARK: &str = "#000000FF";
const ANT_LIGHT: &str = "#FFFFFFFF";
const TILE_OFF: &str = "#24244AFF";
const GLYPH_OFF: &str = "#6A6AA0FF";

const MODES: [&str; 4] = ["Replace", "Add", "Subtract", "Intersect"];

struct Script(String);

impl Script {
    fn line(&mut self, s: &str) {
        self.0.push_str(s);
        self.0.push('\n');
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
    // One act = 3 + 5 + 1 + 8 = 17 frames.
    let mut act: Vec<(Phase, u32)> = Vec::new();
    act.extend((0..3).map(|_| (Phase::Before, 130)));
    act.extend([56, 32, 16, 6, 0].map(|dx| (Phase::Sweep(dx), 110)));
    act.push((Phase::Flash, 150));
    act.extend((0..8).map(|k| (Phase::Hold, if k == 7 { 800 } else { 140 })));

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
            s.line("SelectAll()");
            s.fill(BG);
            tiles(&mut s, m);
            match phase {
                Phase::Before | Phase::Sweep(_) => {
                    s.circle("Replace", A);
                    s.fill(SELECTED);
                    ants(&mut s, None, march);
                    if let Phase::Sweep(dx) = phase {
                        // The marquee being dragged: a 2 px hollow square.
                        s.rect("Replace", shift(B, *dx));
                        s.rect("Subtract", inset(shift(B, *dx), 2));
                        s.fill(MARQUEE);
                    }
                }
                Phase::Flash | Phase::Hold => {
                    // Ghosts: where A and B were.
                    s.circle("Replace", A);
                    s.fill(GHOST_A);
                    s.rect("Replace", B);
                    s.fill(GHOST_B);
                    // The act itself: the selection is A, then B is combined in with the mode.
                    s.circle("Replace", A);
                    s.rect(mode, B);
                    if matches!(phase, Phase::Flash) {
                        s.fill(FLASH);
                    } else {
                        s.fill(SELECTED);
                        ants(&mut s, Some(m), march);
                    }
                }
            }
            durations.push(*ms);
        }
    }
    s.line("SelectNone(); SetSelectionMode(Replace); SetActiveFrame(0)");

    let mut session = Session::new(W as u16, W as u16);
    session.run_script(&s.0).expect("script");
    assert_eq!(session.doc.frames.len(), durations.len());
    for (f, &ms) in session.doc.frames.iter().zip(&durations) {
        assert_eq!(f.duration_us, ms * 1000, "a duration was clamped");
    }
    std::fs::write(&a[1], session.save_bytes()).expect("write mkpx");
    std::fs::write(&a[2], &s.0).expect("write script");
    println!("{W}x{W} frames={} loop_ms={}", durations.len(), durations.iter().sum::<u32>());
}
