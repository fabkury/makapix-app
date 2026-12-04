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
use crate::geom::IRect;
use crate::util::Hasher;

/// Effects one layer may carry (user decision, ADR 0064).
pub const MAX_EFFECTS: usize = 16;
/// Outline width cap, as the Outline tool's.
pub const MAX_OUTLINE_WIDTH: u8 = 64;
/// Drop shadow offset cap per axis (a full canvas).
pub const MAX_SHADOW_OFFSET: i32 = 512;

#[derive(Clone, Debug, PartialEq)]
pub enum EffectKind {
    /// A ring of `color` around (or just inside) the layer's content: `width` steps of the
    /// 4-neighborhood (`square == false`, round corners) or the 8-neighborhood. Content is every
    /// pixel whose alpha is above zero. The ring is written, not blended.
    Outline { color: Rgba8, inside: bool, square: bool, width: u8 },
    /// The content's silhouette in `color`, shifted by `(dx, dy)`, under the content. Hard-edged:
    /// a shadow pixel's alpha is the content pixel's alpha times the color's alpha.
    Shadow { color: Rgba8, dx: i32, dy: i32 },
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
        }
    }

    /// The canonical spec (see the module doc).
    pub fn spec(&self) -> String {
        match *self {
            EffectKind::Outline { color, inside, square, width } => format!(
                "outline,{},{},{},{}",
                color.to_hex(),
                if inside { "inside" } else { "outside" },
                if square { "square" } else { "round" },
                width
            ),
            EffectKind::Shadow { color, dx, dy } => format!("shadow,{},{},{}", color.to_hex(), dx, dy),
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
            other => Err(format!("unknown effect '{}'", other)),
        }
    }

    /// [`parse`](Self::parse) of a whole comma-separated spec string.
    pub fn parse_spec(spec: &str) -> Result<EffectKind, String> {
        let toks: Vec<&str> = spec.split(',').map(|t| t.trim()).collect();
        EffectKind::parse(&toks)
    }

    fn apply(&self, src: &RgbaBuffer) -> RgbaBuffer {
        match *self {
            EffectKind::Outline { color, inside, square, width } => outline(src, color, inside, square, width),
            EffectKind::Shadow { color, dx, dy } => shadow(src, color, dx, dy),
        }
    }
}

impl Effect {
    pub fn new(kind: EffectKind) -> Effect {
        Effect { on: true, kind }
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

    #[test]
    fn spec_round_trips_and_is_strict() {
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
