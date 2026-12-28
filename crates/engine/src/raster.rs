//! Deterministic rasterization primitives shared by shape-drawing tools and selection
//! tools (SPEC §11.6, §12, §28.1). Everything is expressed as integer plotting into a
//! `plot(x, y)` callback so the same code rasterizes pixels, masks, and previews.

use crate::geom::Point;

/// The pixels a figure rasterizer has to visit, inclusive. A figure may be far larger than the
/// canvas (a Live shape's corners reach 8192 px out), so walking its whole box to draw the few
/// pixels in view can take minutes [fuzz FZ-10]. Every pixel is decided on its own, so a window
/// leaves pixels out and changes none. A 1 px outline is traced, not scanned, and ignores it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Window {
    pub x0: i32,
    pub y0: i32,
    pub x1: i32,
    pub y1: i32,
}

impl Window {
    pub const ALL: Window = Window { x0: i32::MIN, y0: i32::MIN, x1: i32::MAX, y1: i32::MAX };
    fn cols(self, x0: i32, x1: i32) -> std::ops::RangeInclusive<i32> {
        x0.max(self.x0)..=x1.min(self.x1)
    }
    fn rows(self, y0: i32, y1: i32) -> std::ops::RangeInclusive<i32> {
        y0.max(self.y0)..=y1.min(self.y1)
    }
    /// Whether everything within `reach` pixels of `(x, y)` is outside.
    fn misses(self, (x, y): (f64, f64), reach: f64) -> bool {
        x + reach < self.x0 as f64 || x - reach > self.x1 as f64 || y + reach < self.y0 as f64 || y - reach > self.y1 as f64
    }
}

/// A convex region (half-planes or an ellipse), for telling from its geometry which pixels of a
/// row need no test: under Wrap a figure of 16384x16384 pixels has no [`Window`] to cut it down
/// to, and testing each of them takes minutes [fuzz FZ-10]. The answers leave a margin of a pixel
/// or more, so rounding can never make them disagree with the exact test, which keeps the pixels
/// near an edge. Ranges are inclusive; an empty one has its ends swapped.
enum Region {
    /// `a*x + b*y >= c` for each, `(a, b)` of length 1.
    Planes(Vec<(f64, f64, f64)>),
    Ellipse { cx: f64, cy: f64, sn: f64, cs: f64, hw: f64, hh: f64 },
}

const NOWHERE: (i32, i32) = (i32::MAX, i32::MIN);

impl Region {
    /// The box of half-sides `hw`, `hh` turned about its center.
    fn turned_box(cx: f64, cy: f64, sn: f64, cs: f64, hw: f64, hh: f64) -> Region {
        let (u, v) = (cs * cx + sn * cy, -sn * cx + cs * cy);
        Region::Planes(vec![(cs, sn, u - hw), (-cs, -sn, -u - hw), (-sn, cs, v - hh), (sn, -cs, -v - hh)])
    }

    /// The x range of the region on the horizontal line `y`.
    fn chord(&self, y: f64) -> Option<(f64, f64)> {
        match self {
            Region::Planes(planes) => {
                let (mut lo, mut hi) = (f64::MIN, f64::MAX);
                for &(a, b, c) in planes {
                    let k = c - b * y;
                    if a > 1e-10 {
                        lo = lo.max(k / a);
                    } else if a < -1e-10 {
                        hi = hi.min(k / a);
                    } else if k > 0.0 {
                        return None;
                    }
                }
                (lo <= hi).then_some((lo, hi))
            }
            &Region::Ellipse { cx, cy, sn, cs, hw, hh } => {
                let v = y - cy;
                let (p, q) = (1.0 / (hw * hw), 1.0 / (hh * hh));
                let a = cs * cs * p + sn * sn * q;
                let d = a - v * v * p * q;
                if d < 0.0 {
                    return None;
                }
                let (mid, half) = (cx - cs * sn * v * (p - q) / a, d.sqrt() / a);
                Some((mid - half, mid + half))
            }
        }
    }

    /// Pixels of row `y` (squares from their index to the next) that lie wholly inside.
    fn deep(&self, y: i32) -> (i32, i32) {
        match (self.chord(y as f64), self.chord(y as f64 + 1.0)) {
            (Some(a), Some(b)) => ((a.0.max(b.0) + 1.0).ceil() as i32, (a.1.min(b.1) - 2.0).floor() as i32),
            _ => NOWHERE,
        }
    }

    /// Pixels of row `y` that may touch the region: every other one lies wholly outside.
    fn reach(&self, y: i32) -> (i32, i32) {
        let (y0, y1) = (y as f64, y as f64 + 1.0);
        let ends = match self {
            // A pixel's corner is less than 2 from all of it, so it is in the region grown by 2.
            Region::Planes(planes) => Region::Planes(planes.iter().map(|&(a, b, c)| (a, b, c - 2.0)).collect()).chord(y0),
            &Region::Ellipse { cy, sn, cs, hw, hh, .. } => {
                let top = (sn * sn * hw * hw + cs * cs * hh * hh).sqrt();
                // The heights of the leftmost and rightmost points, either side of the center.
                let side = cs * sn * (hw * hw - hh * hh) / (cs * cs * hw * hw + sn * sn * hh * hh).sqrt();
                let inner = top * (1.0 - 1e-12);
                let (lo, hi) = (y0.max(cy - inner), y1.min(cy + inner));
                if y0 > cy + top + 1.0 || y1 < cy - top - 1.0 {
                    None
                } else {
                    [lo, hi, cy - side, cy + side]
                        .into_iter()
                        .filter_map(|v| self.chord(v.max(lo.min(hi)).min(hi.max(lo)).max(cy - inner).min(cy + inner)))
                        .reduce(|a, b| (a.0.min(b.0), a.1.max(b.1)))
                }
            }
        };
        ends.map_or(NOWHERE, |(lo, hi)| ((lo.floor() as i32).saturating_sub(2), (hi.ceil() as i32).saturating_add(2)))
    }

    /// Pixels of row `y` whose center index (`x`, `y`) lies inside by a pixel or more sideways.
    fn within(&self, y: i32) -> (i32, i32) {
        self.chord(y as f64).map_or(NOWHERE, |(lo, hi)| ((lo + 1.0).ceil() as i32, (hi - 1.0).floor() as i32))
    }
}

#[cfg(test)]
thread_local! {
    /// Tests set this to draw by the exact test alone and compare.
    static TEST_EVERY_PIXEL: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}
fn test_every_pixel() -> bool {
    #[cfg(test)]
    return TEST_EVERY_PIXEL.with(|t| t.get());
    #[cfg(not(test))]
    false
}

/// Call `f` for `x0..=x1` without the pixels of `hole`.
fn each_outside(hole: (i32, i32), cols: std::ops::RangeInclusive<i32>, mut f: impl FnMut(i32)) {
    let (x0, x1) = (*cols.start(), *cols.end());
    if hole.0 > hole.1 || test_every_pixel() {
        cols.for_each(f);
        return;
    }
    (x0..=x1.min(hole.0.saturating_sub(1))).for_each(&mut f);
    (x0.max(hole.1.saturating_add(1))..=x1).for_each(&mut f);
}

/// Bresenham line from `a` to `b`, inclusive of both endpoints.
pub fn line(a: Point, b: Point, mut plot: impl FnMut(i32, i32)) {
    let (mut x0, mut y0) = (a.x, a.y);
    let (x1, y1) = (b.x, b.y);
    let dx = (x1 - x0).abs();
    let dy = -(y1 - y0).abs();
    let sx = if x0 < x1 { 1 } else { -1 };
    let sy = if y0 < y1 { 1 } else { -1 };
    let mut err = dx + dy;
    loop {
        plot(x0, y0);
        if x0 == x1 && y0 == y1 {
            break;
        }
        let e2 = 2 * err;
        if e2 >= dy {
            err += dy;
            x0 += sx;
        }
        if e2 <= dx {
            err += dx;
            y0 += sy;
        }
    }
}

/// A line of the given pixel `thickness`: a `thickness × thickness` block swept along the Bresenham
/// line (thickness 1 = a plain hairline). Used by the outline stroker; the Line tool is round
/// ([`round_line`]).
/// The block is sized to the *exact* thickness so every unit adds one pixel of width — a centered
/// odd-radius stamp (side `2r+1`) would instead collapse each even thickness onto the odd below it.
/// Even widths bias half a pixel toward +x/+y, the closest the integer grid allows to centered.
pub fn thick_line(a: Point, b: Point, thickness: i32, mut plot: impl FnMut(i32, i32)) {
    let t = thickness.max(1);
    if t == 1 {
        line(a, b, plot);
        return;
    }
    let Span { lo, hi } = Span::of(t);
    let mut pts = Vec::new();
    line(a, b, |x, y| pts.push(Point::new(x, y)));
    for p in pts {
        for dy in lo..=hi {
            for dx in lo..=hi {
                plot(p.x + dx, p.y + dy);
            }
        }
    }
}

/// Stroke a closed polyline: each consecutive pair of points (wrapping last→first) is drawn as a
/// `thick_line`, so the union is a single connected curve. The building block of **Approach A** —
/// an outline is traced as a polyline then rasterised with Bresenham, giving uniform `thickness`-px
/// lines with no gaps or doubled pixels (unlike a per-pixel distance-band test).
fn stroke_polyline(pts: &[Point], thickness: i32, mut plot: impl FnMut(i32, i32)) {
    match pts.len() {
        0 => {}
        1 => plot(pts[0].x, pts[0].y),
        n => {
            for i in 0..n {
                thick_line(pts[i], pts[(i + 1) % n], thickness, &mut plot);
            }
        }
    }
}

/// Outline of a Rectangle (`kind` 0) or Ellipse (`kind` 1), axis-aligned or rotated by `rot`
/// radians, drawn with **Approach A**: trace the exact boundary in the shape's local frame,
/// rotate the boundary points into place, then stroke the connected polyline. `a`,`b` are the two
/// (already-rotated) opposite corners of the box; `thickness` is the outline width. Because the
/// curve is rasterised as Bresenham segments — not by testing each pixel's distance to the boundary
/// — the result is a continuous `thickness`-px line with no gaps or doubled pixels.
pub fn shape_outline(a: Point, b: Point, rot: f32, kind: u8, thickness: i32, plot: impl FnMut(i32, i32)) {
    let cx = (a.x + b.x) as f32 / 2.0;
    let cy = (a.y + b.y) as f32 / 2.0;
    let (sn, cs) = rot.sin_cos();
    // Local half-extents = the un-rotated vector from the center to corner `b`.
    let (vbx, vby) = (b.x as f32 - cx, b.y as f32 - cy);
    let hw = (cs * vbx + sn * vby).abs().max(0.5);
    let hh = (-sn * vbx + cs * vby).abs().max(0.5);
    // Map a local (lx,ly) to a world pixel, applying R(rot) about the center.
    let to_world = |lx: f32, ly: f32| {
        Point::new(
            (cx + cs * lx - sn * ly).round() as i32,
            (cy + sn * lx + cs * ly).round() as i32,
        )
    };
    let mut pts: Vec<Point> = Vec::new();
    match kind {
        0 => {
            pts.push(to_world(-hw, -hh));
            pts.push(to_world(hw, -hh));
            pts.push(to_world(hw, hh));
            pts.push(to_world(-hw, hh));
        }
        _ => {
            // Sample the parametric ellipse densely enough (~1px between samples) that the Bresenham
            // segments join into a smooth curve; skip a sample that repeats the previous pixel.
            let n = (std::f32::consts::TAU * hw.max(hh)).ceil().clamp(24.0, 8192.0) as usize;
            pts.reserve(n);
            for i in 0..n {
                let t = std::f32::consts::TAU * i as f32 / n as f32;
                let (st, ct) = t.sin_cos();
                let p = to_world(hw * ct, hh * st);
                if pts.last() != Some(&p) {
                    pts.push(p);
                }
            }
            if pts.len() > 1 && pts.first() == pts.last() {
                pts.pop();
            }
            // A 1px ellipse outline is the one case where sampling+Bresenham leaves staircase
            // "doubles"; trace it as a single ordered loop and drop those redundant corners.
            if thickness <= 1 {
                stroke_thin_loop(&pts, plot);
                return;
            }
        }
    }
    stroke_polyline(&pts, thickness, plot);
}

/// Trace a closed 1px curve through the ordered boundary `samples` and remove "doubles". First build
/// one ordered, de-duplicated, 8-connected pixel chain (a single Bresenham walk, not independent
/// segments). Then drop any pixel whose two chain-neighbors are themselves 8-adjacent: the curve can
/// step diagonally straight between them, so that pixel is a redundant orthogonal corner — exactly a
/// pixel-art "double". Removing it keeps the loop connected (the neighbors were already adjacent) and
/// leaves clean diagonal runs (whose neighbors are 2+ apart) untouched. Used for the 1px ellipse
/// outline, where a rotated thin ring otherwise looks locally 2px-thick at every staircase corner.
fn stroke_thin_loop(samples: &[Point], mut plot: impl FnMut(i32, i32)) {
    let n = samples.len();
    if n == 0 {
        return;
    }
    let mut chain: Vec<Point> = Vec::new();
    for i in 0..n {
        line(samples[i], samples[(i + 1) % n], |x, y| {
            let p = Point::new(x, y);
            if chain.last() != Some(&p) {
                chain.push(p);
            }
        });
    }
    if chain.len() > 1 && chain.first() == chain.last() {
        chain.pop();
    }
    let adj = |a: &Point, b: &Point| (a.x - b.x).abs() <= 1 && (a.y - b.y).abs() <= 1;
    // Iterate to convergence: removing one corner can expose the next along the loop.
    let mut changed = true;
    while changed && chain.len() >= 4 {
        changed = false;
        let mut i = 0;
        while i < chain.len() && chain.len() >= 4 {
            let len = chain.len();
            let prev = chain[(i + len - 1) % len];
            let next = chain[(i + 1) % len];
            if adj(&prev, &next) {
                chain.remove(i); // recheck the pixel that shifted into i (don't advance)
                changed = true;
            } else {
                i += 1;
            }
        }
    }
    for p in &chain {
        plot(p.x, p.y);
    }
}

/// The pixel window of an `N`-wide stamp along one axis, relative to the anchor pixel (ADR
/// 0036): `lo = -(N-1)/2 ..= hi = N/2`, so every unit of `N` adds exactly one pixel. Odd `N` is
/// the centered window `-r ..= r`; even `N` has no center pixel and keeps the anchor as the
/// top-left of the central 2×2 (the extra column/row lands toward +x/+y — `thick_line`'s
/// convention). `flipped` is the window's mirror image, for a stamp landing under a reflection
/// (a mirrored even stamp leans the other way, so the images are true reflections).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Span {
    pub lo: i32,
    pub hi: i32,
}

impl Span {
    pub fn of(size: i32) -> Span {
        let t = size.max(1);
        Span { lo: -(t - 1) / 2, hi: t / 2 }
    }
    pub fn flipped(self) -> Span {
        Span { lo: -self.hi, hi: -self.lo }
    }
    pub fn flip_if(self, f: bool) -> Span {
        if f {
            self.flipped()
        } else {
            self
        }
    }
    /// The stamp width this window spans.
    pub fn width(self) -> i32 {
        self.hi - self.lo + 1
    }
}

/// A filled disc of `radius` (in pixels) centered at `c` — the odd-width round stamp
/// (`stamp_disc` over the centered `2·radius + 1` window).
pub fn disc(c: Point, radius: i32, plot: impl FnMut(i32, i32)) {
    let s = Span::of(2 * radius.max(0) + 1);
    stamp_disc(c, s, s, plot);
}

/// A filled square of half-extent `radius` centered at `c` — the odd-width square stamp.
pub fn square(c: Point, radius: i32, plot: impl FnMut(i32, i32)) {
    let s = Span::of(2 * radius.max(0) + 1);
    stamp_square(c, s, s, plot);
}

/// The round brush/eraser stamp over the windows `sx × sy` (both `N` wide) anchored at `c`
/// (ADR 0036). Odd `N` is the classic pixel disc: centers within `r = (N-1)/2` of the anchor
/// (`dx² + dy² ≤ r²`) — byte-identical to every pre-ADR stamp. Even `N` measures from the
/// window's center, which sits on a pixel corner, in doubled units (`u = 2dx − (lo+hi)`, odd):
/// `u² + v² ≤ N² − N`, i.e. within `N/2 − 1/4` of the corner — the same "pointy" tightness as
/// the odd rule, so areas grow monotonically with `N` (1, 4, 5, 12, 13, 24, 29, 44, 49, …).
/// `N ≤ 1` plots the anchor alone.
pub fn stamp_disc(c: Point, sx: Span, sy: Span, mut plot: impl FnMut(i32, i32)) {
    let n = sx.width();
    if n <= 1 {
        plot(c.x, c.y);
        return;
    }
    let limit = if n % 2 == 1 { (n - 1) * (n - 1) } else { n * n - n };
    let (ox, oy) = (sx.lo + sx.hi, sy.lo + sy.hi);
    for dy in sy.lo..=sy.hi {
        let v = 2 * dy - oy;
        for dx in sx.lo..=sx.hi {
            let u = 2 * dx - ox;
            if u * u + v * v <= limit {
                plot(c.x + dx, c.y + dy);
            }
        }
    }
}

/// The square brush/eraser stamp: the full `sx × sy` window anchored at `c` (ADR 0036).
pub fn stamp_square(c: Point, sx: Span, sy: Span, mut plot: impl FnMut(i32, i32)) {
    for dy in sy.lo..=sy.hi {
        for dx in sx.lo..=sx.hi {
            plot(c.x + dx, c.y + dy);
        }
    }
}

/// Filled axis-aligned rectangle covering the two corner points (inclusive).
pub fn rect_filled(win: Window, a: Point, b: Point, mut plot: impl FnMut(i32, i32)) {
    let (x0, x1) = (a.x.min(b.x), a.x.max(b.x));
    let (y0, y1) = (a.y.min(b.y), a.y.max(b.y));
    for y in win.rows(y0, y1) {
        for x in win.cols(x0, x1) {
            plot(x, y);
        }
    }
}

/// Rectangle outline. 1px → Approach A (a clean traced 1px loop); thicker → an inward distance band
/// (`rotated_shape`) so the frame grows inward instead of bulging out.
pub fn rect_outline(win: Window, a: Point, b: Point, thickness: i32, plot: impl FnMut(i32, i32)) {
    rotated_shape(win, a, b, 0.0, 0, false, thickness, plot);
}

/// The ellipse inscribed in a box of `w` x `h` whole pixels, as the left inset of each of its
/// `h` rows: row `i` covers the columns `inset[i] ..= w - 1 - inset[i]` (ADR 0102). Every
/// axis-aligned ellipse the engine draws hard-edged comes from this one list (the fill is the
/// rows, the 1 px outline their rim, a thick outline the rows less a smaller ellipse's), so
/// the three always agree.
///
/// The curve is the midpoint ellipse of a box (after A. Zingl, "A Rasterizing Algorithm for
/// Drawing Curves", 2012), in whole numbers only. The same four mirrored pixels are stepped
/// together, so the list reads the same from both ends and each row is centered: the figure
/// is its own mirror image left to right and top to bottom, at even sizes as at odd ones. It
/// reaches all four sides of the box. A box taller than wide is traced on its side, which
/// makes a circle its own mirror image across the diagonals too.
///
/// The shell has a twin, `ellipseInsets` in `app/lib/editor/oval_select.dart`, for the Select
/// Oval Draft's preview. Change both together (its test pins it to this function's output).
fn ellipse_insets(w: i32, h: i32) -> Vec<i32> {
    let (w, h) = (w.max(1), h.max(1));
    if w >= h {
        return ellipse_insets_wide(w, h);
    }
    // Traced on its side: `top[x]` is how far column `x` starts below the top of the box, and
    // it falls toward the middle column. A row starts at the first column that reaches it.
    let top = ellipse_insets_wide(h, w);
    let mut out = vec![0i32; h as usize];
    let mut x = 0usize;
    while top[x] > 0 {
        x += 1;
    }
    for i in 0..(h as usize).div_ceil(2) {
        while x > 0 && top[x - 1] <= i as i32 {
            x -= 1;
        }
        out[i] = x as i32;
        out[h as usize - 1 - i] = x as i32;
    }
    out
}

/// [`ellipse_insets`] for a box at least as wide as it is tall.
fn ellipse_insets_wide(w: i32, h: i32) -> Vec<i32> {
    let mut inset = vec![w; h as usize];
    // 128 bits: the error terms grow with the square of both sides, and a figure may be
    // several canvases wide.
    let (mut a, b) = ((w - 1) as i128, (h - 1) as i128);
    let odd = b & 1;
    let (mut x0, mut x1) = (0i32, w - 1);
    let mut dx = 4 * (1 - a) * b * b;
    let mut dy = 4 * (odd + 1) * a * a;
    let mut err = dx + dy + odd * a * a;
    let mut y0 = ((b + 1) / 2) as i32; // the lower of the two rows being stepped
    let mut y1 = y0 - odd as i32; // the upper
    a *= 8 * a;
    let b8 = 8 * b * b;
    let mut put = |y: i32, x: i32| {
        if let Some(v) = inset.get_mut(y as usize) {
            *v = (*v).min(x);
        }
    };
    loop {
        put(y0, x0);
        put(y1, x0);
        let e2 = 2 * err;
        if e2 <= dy {
            y0 += 1;
            y1 -= 1;
            dy += a;
            err += dy;
        }
        if e2 >= dx || 2 * err > dy {
            x0 += 1;
            x1 -= 1;
            dx += b8;
            err += dx;
        }
        if x0 > x1 {
            break;
        }
    }
    // A flat ellipse runs out of columns before it has reached its top and bottom rows.
    while y0 - y1 < h - 1 {
        put(y0, x0 - 1);
        put(y1, x0 - 1);
        y0 += 1;
        y1 -= 1;
    }
    inset
}

/// The pixel box of the two corner points: its top-left corner and its size in pixels.
fn pixel_box(a: Point, b: Point) -> (i32, i32, i32, i32) {
    let (x0, y0) = (a.x.min(b.x), a.y.min(b.y));
    let w = (a.x.max(b.x) as i64 - x0 as i64 + 1).min(i32::MAX as i64 / 2) as i32;
    let h = (a.y.max(b.y) as i64 - y0 as i64 + 1).min(i32::MAX as i64 / 2) as i32;
    (x0, y0, w, h)
}

/// Filled ellipse inscribed in the pixel box of the two corner points ([`ellipse_insets`]).
pub fn ellipse_filled(win: Window, a: Point, b: Point, mut plot: impl FnMut(i32, i32)) {
    let (x0, y0, w, h) = pixel_box(a, b);
    let inset = ellipse_insets(w, h);
    for y in win.rows(y0, y0 + h - 1) {
        let l = inset[(y - y0) as usize];
        for x in win.cols(x0 + l, x0 + w - 1 - l) {
            plot(x, y);
        }
    }
}

/// Ellipse outline in the pixel box of the two corner points, each pixel plotted once.
///
/// 1 px: the rim of the filled ellipse, i.e. its pixels with a side on the outside. That is
/// the midpoint curve itself: one pixel wide, joined corner to corner, with no doubled corner
/// pixels. Thicker: the filled ellipse less the ellipse of the box shrunk by `thickness` on
/// every side (and never less than the 1 px outline), so the ring grows inward and a
/// circle's ring is as wide all the way round. Past the radius it is the filled ellipse.
pub fn ellipse_outline(win: Window, a: Point, b: Point, thickness: i32, mut plot: impl FnMut(i32, i32)) {
    let (x0, y0, w, h) = pixel_box(a, b);
    let t = thickness.max(1);
    let inset = ellipse_insets(w, h);
    let inner = (t > 1 && w > 2 * t && h > 2 * t).then(|| ellipse_insets(w - 2 * t, h - 2 * t));
    for y in win.rows(y0, y0 + h - 1) {
        let i = y - y0;
        let l = inset[i as usize];
        let r = w - 1 - l;
        // `e`: the last column of the row's left run (the right run mirrors it).
        let at = |j: i32| if j < 0 || j >= h { w } else { inset[j as usize] };
        let rim = l.max(at(i - 1).max(at(i + 1)) - 1);
        let e = if t <= 1 {
            rim
        } else {
            match &inner {
                // Never less than the rim: at the tips of a long thin ellipse the smaller
                // one comes closer than a pixel, and the ring would break there.
                Some(inner) if i >= t && i < h - t => rim.max(t + inner[(i - t) as usize] - 1),
                _ => r,
            }
        };
        if e >= w - 1 - e - 1 {
            // The two runs meet: one run, so no pixel is plotted twice.
            for x in win.cols(x0 + l, x0 + r) {
                plot(x, y);
            }
        } else {
            for x in win.cols(x0 + l, x0 + e) {
                plot(x, y);
            }
            for x in win.cols(x0 + w - 1 - e, x0 + r) {
                plot(x, y);
            }
        }
    }
}

/// Whether `rot` (radians) is a quarter turn, or none, as closely as the wire can say it: an
/// angle travels in whole milliradians, which cannot spell 90 degrees. A Rectangle or an
/// Ellipse turned so lies along the canvas axes again, with `a` and `b` its corners.
pub fn is_quarter_turn(rot: f32) -> bool {
    let q = rot as f64 / std::f64::consts::FRAC_PI_2;
    (q - q.round()).abs() * std::f64::consts::FRAC_PI_2 < 6e-4
}

/// The three world-space vertices of the triangle inscribed in the box of `a`,`b`, rotated by `rot`
/// radians and with its apex skewed horizontally by `tip` ∈ [-1, 1] along the top edge (0 = centered
/// isosceles; ±1 = apex over a base corner = a right triangle). Base runs along the bottom edge.
fn triangle_vertices(a: Point, b: Point, rot: f32, tip: f32) -> [Point; 3] {
    let cx = (a.x + b.x) as f32 / 2.0;
    let cy = (a.y + b.y) as f32 / 2.0;
    let (sn, cs) = rot.sin_cos();
    // Local half-extents = the un-rotated vector from the center to corner `b`.
    let (vbx, vby) = (b.x as f32 - cx, b.y as f32 - cy);
    let hw = (cs * vbx + sn * vby).abs().max(0.5);
    let hh = (-sn * vbx + cs * vby).abs().max(0.5);
    let to_world = |lx: f32, ly: f32| {
        Point::new(
            (cx + cs * lx - sn * ly).round() as i32,
            (cy + sn * lx + cs * ly).round() as i32,
        )
    };
    let t = tip.clamp(-1.0, 1.0);
    [
        to_world(t * hw, -hh), // apex (skewable along the top edge)
        to_world(-hw, hh),     // bottom-left
        to_world(hw, hh),      // bottom-right
    ]
}

/// Filled triangle (rotated by `rot`, apex skewed by `tip`).
pub fn triangle_filled(win: Window, a: Point, b: Point, rot: f32, tip: f32, plot: impl FnMut(i32, i32)) {
    polygon_filled(win, &triangle_vertices(a, b, rot, tip), plot);
}

/// Triangle outline (rotated by `rot`, apex skewed by `tip`). 1px → the three edges stroked as a
/// clean Bresenham polyline; thicker → an **inward distance band**: pixels inside the triangle and
/// within `thickness` of one of the three edges, so the ring follows the silhouette and grows inward
/// (a fat-brushed centerline would instead bulge out and round the corners off into a blob).
pub fn triangle_outline(win: Window, a: Point, b: Point, rot: f32, tip: f32, thickness: i32, mut plot: impl FnMut(i32, i32)) {
    let v = triangle_vertices(a, b, rot, tip);
    if thickness <= 1 {
        stroke_polyline(&v, thickness, plot);
        return;
    }
    let lw = thickness.max(1) as f32;
    let vf = [
        (v[0].x as f32, v[0].y as f32),
        (v[1].x as f32, v[1].y as f32),
        (v[2].x as f32, v[2].y as f32),
    ];
    let len = |i: usize, j: usize| ((vf[j].0 - vf[i].0).powi(2) + (vf[j].1 - vf[i].1).powi(2)).sqrt().max(1e-6);
    let (l01, l12, l20) = (len(0, 1), len(1, 2), len(2, 0));
    let (x0, x1) = (v.iter().map(|p| p.x).min().unwrap(), v.iter().map(|p| p.x).max().unwrap());
    let (y0, y1) = (v.iter().map(|p| p.y).min().unwrap(), v.iter().map(|p| p.y).max().unwrap());
    // Deeper than the ring is wide: nothing to draw there.
    let orient = {
        let e = |i: usize| (vf[i].0 as f64, vf[i].1 as f64);
        let (p, q, r) = (e(0), e(1), e(2));
        if (q.0 - p.0) * (r.1 - p.1) - (q.1 - p.1) * (r.0 - p.0) >= 0.0 { 1.0 } else { -1.0 }
    };
    let hollow = Region::Planes(
        [(0, 1), (1, 2), (2, 0)]
            .into_iter()
            .map(|(i, j)| {
                let (ox, oy) = (vf[i].0 as f64, vf[i].1 as f64);
                let (ex, ey) = (vf[j].0 as f64 - ox, vf[j].1 as f64 - oy);
                let l = (ex * ex + ey * ey).sqrt().max(1e-6);
                let (a, b) = (-orient * ey / l, orient * ex / l);
                (a, b, a * ox + b * oy + lw as f64 + 1.0)
            })
            .collect(),
    );
    for y in win.rows(y0, y1) {
        each_outside(hollow.within(y), win.cols(x0, x1), |x| {
            let (px, py) = (x as f32, y as f32);
            // Signed edge functions: |value| / edge_length = perpendicular distance to that edge.
            let cross = |i: usize, j: usize| (vf[j].0 - vf[i].0) * (py - vf[i].1) - (vf[j].1 - vf[i].1) * (px - vf[i].0);
            let (e0, e1, e2) = (cross(0, 1), cross(1, 2), cross(2, 0));
            let inside = (e0 >= 0.0 && e1 >= 0.0 && e2 >= 0.0) || (e0 <= 0.0 && e1 <= 0.0 && e2 <= 0.0);
            if inside && (e0.abs() / l01).min(e1.abs() / l12).min(e2.abs() / l20) < lw {
                plot(x, y);
            }
        });
    }
}

/// Draw a Rectangle (`kind` 0) or Ellipse (`kind` 1), axis-aligned or rotated by `rot` (Triangle has
/// its own rot+tip path). `a`,`b` are the two (already-rotated) opposite corners.
///
/// - **1px outline** (`!fill && thickness <= 1`): traced as a Bresenham polyline (`shape_outline`,
///   Approach A) — a pixel-perfect, gap- and double-free 1px curve.
/// - **fill** / **thick outline**: inverse-rotate every candidate pixel into the shape's local frame
///   and test the exact predicate there (so rotation is mathematically perfect, never a post-hoc
///   rotation of drawn pixels). A thick outline is the **inward distance band** — pixels inside the
///   shape and within `thickness` of the boundary — so the ring follows the true silhouette, keeps a
///   uniform width, grows inward, and degrades to a clean fill once `thickness` exceeds the inset
///   (instead of a fat-brushed centerline bulging out into a blocky blob).
#[allow(clippy::too_many_arguments)]
pub fn rotated_shape(
    win: Window,
    a: Point,
    b: Point,
    rot: f32,
    kind: u8,
    fill: bool,
    thickness: i32,
    mut plot: impl FnMut(i32, i32),
) {
    if kind == 1 && is_quarter_turn(rot) {
        // On a quarter turn the ellipse lies along the axes, and `a`, `b` are its corners:
        // the same pixels as one never turned (ADR 0102).
        if fill {
            ellipse_filled(win, a, b, plot);
        } else {
            ellipse_outline(win, a, b, thickness, plot);
        }
        return;
    }
    if !fill && thickness <= 1 {
        shape_outline(a, b, rot, kind, thickness, plot);
        return;
    }
    let cx = (a.x + b.x) as f32 / 2.0;
    let cy = (a.y + b.y) as f32 / 2.0;
    let (sn, cs) = rot.sin_cos();
    // Local half-extents = the un-rotated vector from the center to corner `b`.
    let (vbx, vby) = (b.x as f32 - cx, b.y as f32 - cy);
    // The corners are pixel centers, and the ellipse covers their pixels whole: its half-axes
    // reach half a pixel past them (ADR 0102; the AA ellipse's geometry). Measured to the
    // corner centers it came out a pixel short on every side.
    let grow = if kind == 1 { 0.5 } else { 0.0 };
    let hw = (cs * vbx + sn * vby).abs().max(0.5) + grow;
    let hh = (-sn * vbx + cs * vby).abs().max(0.5) + grow;
    let lw = thickness.max(1) as f32;
    // World AABB of the rotated box.
    let ax = cs.abs() * hw + sn.abs() * hh;
    let ay = sn.abs() * hw + cs.abs() * hh;
    let (x0, x1) = ((cx - ax).floor() as i32, (cx + ax).ceil() as i32);
    let (y0, y1) = ((cy - ay).floor() as i32, (cy + ay).ceil() as i32);
    // Deeper than the ring is wide: nothing to draw there. For the ellipse the distance below is
    // at least `lw` wherever `1 - q >= lw * 2 / (short half-axis)`, a smaller ellipse like it.
    let (dcx, dcy, dsn, dcs) = (cx as f64, cy as f64, sn as f64, cs as f64);
    let hollow = if fill {
        None
    } else if kind == 0 {
        let (w, h) = ((hw - lw) as f64 - 1.0, (hh - lw) as f64 - 1.0);
        (w > 0.0 && h > 0.0).then(|| Region::turned_box(dcx, dcy, dsn, dcs, w, h))
    } else {
        let k = 1.0 - 2.0 * lw as f64 / hw.min(hh) as f64 - 1e-3;
        (k > 0.0).then(|| {
            let k = k.sqrt();
            Region::Ellipse { cx: dcx, cy: dcy, sn: dsn, cs: dcs, hw: hw as f64 * k, hh: hh as f64 * k }
        })
    };
    for y in win.rows(y0, y1) {
        each_outside(hollow.as_ref().map_or(NOWHERE, |h| h.within(y)), win.cols(x0, x1), |x| {
            let (dx, dy) = (x as f32 - cx, y as f32 - cy);
            let lx = cs * dx + sn * dy; // R(-rot)·(P - C)
            let ly = -sn * dx + cs * dy;
            let hit = if kind == 0 {
                let inside = lx.abs() <= hw && ly.abs() <= hh;
                // Inward distance to the nearest box edge = min(hw-|lx|, hh-|ly|) — exact, uniform.
                inside && (fill || (hw - lx.abs()).min(hh - ly.abs()) < lw)
            } else {
                let q = (lx / hw).powi(2) + (ly / hh).powi(2);
                if q > 1.0 {
                    false
                } else if fill {
                    true
                } else {
                    // Gradient-normalized distance to the ellipse boundary |f|/|∇f|, with f = q-1:
                    // a near-uniform perpendicular inward distance, no closed form needed. |∇f| is
                    // floored so the deep interior reports a finite distance (no center pinhole at
                    // huge thickness) while the near-boundary band — where the floor never binds —
                    // stays uniform. Degrades to a clean fill once thickness exceeds the radius.
                    let (gx, gy) = (lx / (hw * hw), ly / (hh * hh));
                    let grad = (2.0 * (gx * gx + gy * gy).sqrt()).max(1.0 / hw.max(hh));
                    (1.0 - q) / grad < lw
                }
            };
            if hit {
                plot(x, y);
            }
        });
    }
}

/// Circle inscribed centered at `center` with `radius` to `edge` point.
pub fn circle_filled(center: Point, edge: Point, mut plot: impl FnMut(i32, i32)) {
    let r = (((edge.x - center.x).pow(2) + (edge.y - center.y).pow(2)) as f32).sqrt();
    let r2 = r * r;
    let ri = r.ceil() as i32;
    for dy in -ri..=ri {
        for dx in -ri..=ri {
            if (dx * dx + dy * dy) as f32 <= r2 {
                plot(center.x + dx, center.y + dy);
            }
        }
    }
}

/// Scanline polygon fill (even-odd rule) over a closed polygon given by `pts`.
pub fn polygon_filled(win: Window, pts: &[Point], mut plot: impl FnMut(i32, i32)) {
    if pts.len() < 3 {
        return;
    }
    let miny = pts.iter().map(|p| p.y).min().unwrap();
    let maxy = pts.iter().map(|p| p.y).max().unwrap();
    for y in win.rows(miny, maxy) {
        let yf = y as f32 + 0.5;
        let mut xs: Vec<f32> = Vec::new();
        for i in 0..pts.len() {
            let p0 = pts[i];
            let p1 = pts[(i + 1) % pts.len()];
            let (y0, y1) = (p0.y as f32, p1.y as f32);
            if (y0 <= yf && y1 > yf) || (y1 <= yf && y0 > yf) {
                let t = (yf - y0) / (y1 - y0);
                xs.push(p0.x as f32 + t * (p1.x as f32 - p0.x as f32));
            }
        }
        xs.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let mut i = 0;
        while i + 1 < xs.len() {
            let xa = xs[i].ceil() as i32;
            let xb = xs[i + 1].floor() as i32;
            for x in win.cols(xa, xb) {
                plot(x, y);
            }
            i += 2;
        }
    }
}

// ---------------------------------------------------------------------------------------------
// AA (coverage) rasterizers — ADR 0008 / docs/aa-brush/DESIGN.md. Additive twins of the binary
// rasterizers above with a `plot(x, y, cover)` convention (`cover` 0..=255); the binary
// `FnMut(i32, i32)` functions stay untouched because they also build 1-bit selection masks.
//
// Model: each shape is a CONTINUOUS region in pixel-center space (the binary rasterizers sample
// pixel indices against centers at integer midpoints, so the continuous twin shifts by +0.5 and
// pads its extents by +0.5 — which makes an axis-aligned shape's full-coverage silhouette equal
// the binary one). Coverage = the fraction of a pixel's 16×16 subsample grid (centers at
// p + (2k+1)/32) inside the region — 257 levels, effectively exact at 8-bit. Thick outlines are
// coverage DIFFERENCES of two nested convex regions (outer minus inner), so a ring never
// double-counts and needs no non-convex predicate.
//
// Determinism: predicates are fixed-order f64 arithmetic over dyadic-rational sample points —
// only IEEE-exact ops (+ − × ÷, sqrt, floor, comparisons; never `mul_add`), with rotation from
// `util::det_sincos`, never libm `sin_cos` (the det_log2 doctrine, util.rs).

/// Subsample count of pixel `(x, y)` inside a CONVEX `inside` region (0..=256). Fast path: a
/// convex region containing all four pixel corners contains every interior subsample.
fn cover_convex(x: i32, y: i32, inside: &dyn Fn(f64, f64) -> bool) -> u32 {
    let (xf, yf) = (x as f64, y as f64);
    if inside(xf, yf) && inside(xf + 1.0, yf) && inside(xf, yf + 1.0) && inside(xf + 1.0, yf + 1.0) {
        return 256;
    }
    let mut cnt = 0u32;
    for j in 0..16 {
        let sy = yf + (2 * j + 1) as f64 / 32.0;
        for i in 0..16 {
            let sx = xf + (2 * i + 1) as f64 / 32.0;
            if inside(sx, sy) {
                cnt += 1;
            }
        }
    }
    cnt
}

/// Subsample count → 8-bit coverage: 0 → 0, 256 → 255, linear (rounded) between.
fn cover_to_alpha(cnt: u32) -> u8 {
    ((cnt * 255 + 128) >> 8) as u8
}

/// Plot the coverage of `outer` (minus `inner`, when given — `inner` MUST be a subset of
/// `outer`, as every ring here is a shrunk copy) over the pixel AABB. `shape` is the geometry of
/// the same two regions, to settle whole runs of pixels without sampling them.
fn plot_aa(
    win: Window,
    (x0, y0, x1, y1): (i32, i32, i32, i32),
    outer: &dyn Fn(f64, f64) -> bool,
    inner: Option<&dyn Fn(f64, f64) -> bool>,
    shape: Option<(Region, Option<Region>)>,
    plot: &mut dyn FnMut(i32, i32, u8),
) {
    let shape = shape.filter(|_| !test_every_pixel());
    for y in win.rows(y0, y1) {
        let (mut x0, mut x1) = (x0, x1);
        let (mut full, mut hole, mut rim) = (NOWHERE, NOWHERE, NOWHERE);
        if let Some((o, i)) = &shape {
            let r = o.reach(y);
            (x0, x1) = (x0.max(r.0), x1.min(r.1));
            full = o.deep(y);
            if let Some(i) = i {
                (hole, rim) = (i.deep(y), i.reach(y));
            }
        }
        each_outside(hole, win.cols(x0, x1), |x| {
            let within = |r: (i32, i32)| r.0 <= x && x <= r.1;
            if within(full) && !within(rim) {
                plot(x, y, 255);
                return;
            }
            let mut cnt = cover_convex(x, y, outer);
            if cnt > 0 {
                if let Some(inn) = inner {
                    cnt = cnt.saturating_sub(cover_convex(x, y, inn));
                }
            }
            let a = cover_to_alpha(cnt);
            if a > 0 {
                plot(x, y, a);
            }
        });
    }
}

/// AA disc: the coverage twin of [`disc`] — continuous radius `radius + 0.5` around the pixel
/// center of `c`, so its axial full-coverage extent matches the binary disc.
pub fn disc_aa(c: Point, radius: i32, plot: impl FnMut(i32, i32, u8)) {
    let s = Span::of(2 * radius.max(1) + 1);
    stamp_disc_aa(c, s, s, plot);
}

/// AA round stamp over the windows `sx × sy` (ADR 0036): the coverage twin of [`stamp_disc`] —
/// a continuous disc of diameter `N` (radius `N/2`) around the window's center (a pixel center
/// for odd `N`, a pixel corner for even), so its silhouette is exactly `N` wide. Odd `N` is the
/// pre-ADR `disc_aa`, byte for byte.
pub fn stamp_disc_aa(c: Point, sx: Span, sy: Span, mut plot: impl FnMut(i32, i32, u8)) {
    let r = sx.width().max(2) as f64 / 2.0;
    let (cx, cy) = (c.x as f64 + 0.5 + (sx.lo + sx.hi) as f64 / 2.0, c.y as f64 + 0.5 + (sy.lo + sy.hi) as f64 / 2.0);
    let r2 = r * r;
    let inside = move |sx: f64, sy: f64| {
        let (dx, dy) = (sx - cx, sy - cy);
        dx * dx + dy * dy <= r2
    };
    let bb = (
        (cx - r).floor() as i32,
        (cy - r).floor() as i32,
        (cx + r).ceil() as i32,
        (cy + r).ceil() as i32,
    );
    plot_aa(Window::ALL, bb, &inside, None, None, &mut plot);
}

/// The Line tool's line (ADR 0094, amended 2026-12-16): the round stamp of `thickness` swept
/// along the Bresenham line, so the line is as wide at every angle and round at both ends.
/// Thickness 1 is the plain hairline. Every pixel is plotted once.
pub fn round_line(win: Window, a: Point, b: Point, thickness: i32, mut plot: impl FnMut(i32, i32)) {
    if thickness <= 1 {
        line(a, b, plot);
        return;
    }
    let span = Span::of(thickness);
    let top = a.y.min(b.y) + span.lo;
    // The stamp is convex and the line straight, so each row it covers is one run of pixels.
    let mut rows = vec![(i32::MAX, i32::MIN); ((a.y - b.y).abs() + span.width()) as usize];
    let stamp = disc_rows(span);
    line(a, b, |x, y| {
        for (j, &(lo, hi)) in stamp.iter().enumerate() {
            let r = &mut rows[(y + span.lo - top) as usize + j];
            *r = (r.0.min(x + lo), r.1.max(x + hi));
        }
    });
    for (j, (lo, hi)) in rows.into_iter().enumerate() {
        let y = top + j as i32;
        if y < win.y0 || y > win.y1 {
            continue;
        }
        for x in win.cols(lo, hi) {
            plot(x, y);
        }
    }
}

/// The anti-aliased twin of [`round_line`], drawn as [`curve_aa`] draws its pieces. Every pixel
/// is plotted once.
pub fn round_line_aa(win: Window, a: Point, b: Point, thickness: i32, plot: impl FnMut(i32, i32, u8)) {
    band_aa(win, (a.x as f64, a.y as f64), (b.x as f64, b.y as f64), thickness, plot);
}

/// The round stamp over `span` as one run of pixels, `(lo, hi)` from the anchor, per row.
fn disc_rows(span: Span) -> Vec<(i32, i32)> {
    let mut rows = vec![(i32::MAX, i32::MIN); span.width() as usize];
    stamp_disc(Point::new(0, 0), span, span, |x, y| {
        let r = &mut rows[(y - span.lo) as usize];
        *r = (r.0.min(x), r.1.max(x));
    });
    rows
}

/// A straight band from `a` to `b` (pixel coordinates, a whole number is a pixel's center),
/// `thickness` wide and round at both ends. Coverage falls off over the one pixel around its
/// edge. An even thickness leans toward +x/+y as the round stamp does.
fn band_aa(win: Window, a: (f64, f64), b: (f64, f64), thickness: i32, mut plot: impl FnMut(i32, i32, u8)) {
    let t = thickness.max(1);
    let lean = if t % 2 == 0 { 0.5 } else { 0.0 };
    let (a, b) = ((a.0 + lean, a.1 + lean), (b.0 + lean, b.1 + lean));
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let l2 = dx * dx + dy * dy;
    let reach = t as f64 / 2.0 + 0.5;
    let (x0, x1) = ((a.0.min(b.0) - reach).floor() as i32, (a.0.max(b.0) + reach).ceil() as i32);
    // Only the pixels near the line: the box of a long diagonal is mostly empty.
    let near = (l2 > 1.0 && !test_every_pixel()).then(|| {
        let (nx, ny) = (-dy / l2.sqrt(), dx / l2.sqrt());
        let c = nx * a.0 + ny * a.1;
        Region::Planes(vec![(nx, ny, c - reach), (-nx, -ny, -c - reach)])
    });
    for y in win.rows((a.1.min(b.1) - reach).floor() as i32, (a.1.max(b.1) + reach).ceil() as i32) {
        let r = near.as_ref().map_or((x0, x1), |n| n.reach(y));
        for x in win.cols(x0.max(r.0), x1.min(r.1)) {
            let (px, py) = (x as f64 - a.0, y as f64 - a.1);
            let k = if l2 > 0.0 { ((px * dx + py * dy) / l2).clamp(0.0, 1.0) } else { 0.0 };
            let (ex, ey) = (px - k * dx, py - k * dy);
            let c = (reach - (ex * ex + ey * ey).sqrt()).min(1.0);
            if c > 0.0 {
                plot(x, y, (c * 255.0 + 0.5) as u8);
            }
        }
    }
}

/// How finely the curve verbs place a point: steps per pixel (ADR 0094).
pub const CURVE_UNIT: i32 = 16;

/// One cubic segment of a curve, in pixels. Plain f64 arithmetic in a fixed order, so every
/// platform lands on the same pixels.
struct Cubic([(f64, f64); 4]);

impl Cubic {
    fn all(pts: &[Point]) -> impl Iterator<Item = Cubic> + '_ {
        let f = |p: Point| (p.x as f64 / CURVE_UNIT as f64, p.y as f64 / CURVE_UNIT as f64);
        (0..(pts.len().max(1) - 1) / 3).map(move |i| Cubic([0, 1, 2, 3].map(|k| f(pts[i * 3 + k]))))
    }
    fn at(&self, t: f64) -> (f64, f64) {
        let u = 1.0 - t;
        let (a, b, c, d) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
        let p = &self.0;
        (a * p[0].0 + b * p[1].0 + c * p[2].0 + d * p[3].0, a * p[0].1 + b * p[1].1 + c * p[2].1 + d * p[3].1)
    }
    /// An upper bound of the distance covered per unit of `t`.
    fn speed(&self) -> f64 {
        let p = &self.0;
        let leg = |i: usize| { let (x, y) = (p[i + 1].0 - p[i].0, p[i + 1].1 - p[i].1); (x * x + y * y).sqrt() };
        3.0 * leg(0).max(leg(1)).max(leg(2))
    }
    /// An upper bound of the second derivative: how hard the segment bends.
    fn bend(&self) -> f64 {
        let p = &self.0;
        let d = |i: usize| {
            let (x, y) = (p[i].0 - 2.0 * p[i + 1].0 + p[i + 2].0, p[i].1 - 2.0 * p[i + 1].1 + p[i + 2].1);
            (x * x + y * y).sqrt()
        };
        6.0 * d(0).max(d(1))
    }
}

/// The pixels a curve passes through, in order, one step of at most one pixel apart. A pixel
/// that only turns a corner between two diagonal neighbors is left out, so the line stays one
/// pixel thin; what remains is 8-connected and still holds a 4-connected fill.
///
/// Stretches that stay more than `margin` pixels outside `win` are passed over: a Live curve can
/// be moved or enlarged far past the canvas (ADR 0095), and walking all of it would take
/// seconds. The cells in view are the same ones.
fn curve_cells(win: Window, margin: i32, pts: &[Point]) -> Vec<Point> {
    const RUN: u32 = 64;
    let cell = |(x, y): (f64, f64)| Point::new((x + 0.5).floor() as i32, (y + 0.5).floor() as i32);
    let Some(&first) = pts.first() else { return Vec::new() };
    let mut out = vec![cell((first.x as f64 / CURVE_UNIT as f64, first.y as f64 / CURVE_UNIT as f64))];
    let corner = |a: Point, b: Point, c: Point| {
        (a.x - c.x).abs() == 1 && (a.y - c.y).abs() == 1 && (b.x == a.x || b.y == a.y)
    };
    for s in Cubic::all(pts) {
        // Four samples a pixel: fine enough that no pixel the curve really crosses is missed.
        let n = (s.speed() * 4.0).ceil().max(1.0) as u32;
        let mut i = 0;
        while i < n {
            i += 1;
            // At the start of a run, look from its middle whether any of it can be in view: two
            // samples are at most a quarter of a pixel apart.
            if i % RUN == 1 && i + RUN <= n && win.misses(s.at((i + RUN / 2) as f64 / n as f64), (RUN / 4 + 4) as f64 + margin as f64) {
                i += RUN - 1;
            }
            let c = cell(s.at(i as f64 / n as f64));
            if out[out.len() - 1] == c {
                continue;
            }
            if out.len() >= 2 && corner(out[out.len() - 2], out[out.len() - 1], c) {
                out.pop();
            }
            out.push(c);
        }
    }
    // A loop starts and ends on one pixel, which may be such a corner too.
    let n = out.len();
    if n > 3 && out[0] == out[n - 1] && corner(out[n - 2], out[0], out[1]) {
        out.pop();
        out.remove(0);
    }
    out
}

/// A curve `thickness` pixels wide: the round stamp of that size swept along [`curve_cells`].
/// `pts` is a chain of cubic segments in [`CURVE_UNIT`] steps (one point, then three per
/// segment); one point alone is a dot. A pixel may be plotted more than once. `stamped` tells
/// that the stamp at a center has been plotted before and need not be again (under Wrap a
/// long curve laps the canvas many times).
pub fn curve(win: Window, pts: &[Point], thickness: i32, mut stamped: impl FnMut(Point) -> bool, mut plot: impl FnMut(i32, i32)) {
    let cells = curve_cells(win, thickness, pts);
    if thickness <= 1 {
        for c in cells {
            plot(c.x, c.y);
        }
        return;
    }
    let span = Span::of(thickness);
    let rows = disc_rows(span);
    let mut prev: Option<Point> = None;
    for c in cells {
        if win.misses((c.x as f64, c.y as f64), thickness as f64) {
            continue;
        }
        if stamped(c) {
            prev = Some(c);
            continue;
        }
        for (j, &(lo, hi)) in rows.iter().enumerate() {
            if lo > hi {
                continue;
            }
            let y = c.y + span.lo + j as i32;
            // Only what the stamp one pixel back did not already cover.
            let old = prev
                .and_then(|p: Point| rows.get(usize::try_from(y - span.lo - p.y).ok()?).map(|r| (r.0, r.1, p.x)))
                .filter(|r| r.0 <= r.1)
                .map(|(a, b, x)| (a + x, b + x));
            for x in c.x + lo..=c.x + hi {
                if old.is_none_or(|(a, b)| x < a || x > b) {
                    plot(x, y);
                }
            }
        }
        prev = Some(c);
    }
}

/// The anti-aliased twin of [`curve`]: coverage falls off over the one pixel around the edge
/// of a band `thickness` wide, round at both ends. Even widths lean toward +x/+y as the round
/// stamp does. A pixel may be plotted more than once; the highest coverage is the right one.
pub fn curve_aa(win: Window, pts: &[Point], thickness: i32, mut plot: impl FnMut(i32, i32, u8)) {
    if let [p, ..] = pts {
        let p = (p.x as f64 / CURVE_UNIT as f64, p.y as f64 / CURVE_UNIT as f64);
        band_aa(win, p, p, thickness, &mut plot);
    }
    for s in Cubic::all(pts) {
        // Straight pieces within 1/16 px of the curve, none much longer than the band is wide
        // (a long diagonal piece would visit a whole square of pixels it never touches).
        let flat = (s.bend() * 2.0).sqrt().ceil();
        let short = (s.speed() / (thickness.max(8) as f64)).ceil();
        let n = flat.max(short).max(1.0) as u32;
        let mut a = s.at(0.0);
        for i in 1..=n {
            let b = s.at(i as f64 / n as f64);
            band_aa(win, a, b, thickness, &mut plot);
            a = b;
        }
    }
}

/// Shared geometry of the AA Rectangle/Ellipse: continuous center (pixel centers), det-rotated
/// local frame, half-extents padded +0.5, and the world AABB. Mirrors [`rotated_shape`]'s
/// derivation (including the 0.5 floor) with `det_sincos` in place of libm.
struct AaBox {
    cx: f64,
    cy: f64,
    sn: f64,
    cs: f64,
    hw: f64,
    hh: f64,
    bb: (i32, i32, i32, i32),
}

fn aa_box(a: Point, b: Point, rot: f32) -> AaBox {
    let cx0 = (a.x + b.x) as f64 / 2.0;
    let cy0 = (a.y + b.y) as f64 / 2.0;
    let (sn, cs) = crate::util::det_sincos(rot as f64);
    let (vbx, vby) = (b.x as f64 - cx0, b.y as f64 - cy0);
    let hw0 = (cs * vbx + sn * vby).abs().max(0.5);
    let hh0 = (-sn * vbx + cs * vby).abs().max(0.5);
    let (hw, hh) = (hw0 + 0.5, hh0 + 0.5);
    let (cx, cy) = (cx0 + 0.5, cy0 + 0.5);
    let ax = cs.abs() * hw + sn.abs() * hh;
    let ay = sn.abs() * hw + cs.abs() * hh;
    AaBox {
        cx,
        cy,
        sn,
        cs,
        hw,
        hh,
        bb: (
            (cx - ax - 1.0).floor() as i32,
            (cy - ay - 1.0).floor() as i32,
            (cx + ax + 1.0).ceil() as i32,
            (cy + ay + 1.0).ceil() as i32,
        ),
    }
}

/// AA Rectangle (axis-aligned or rotated): fill, or a `thickness`-wide inward ring (coverage of
/// the box minus the box shrunk by `thickness` — the binary inward-band convention).
pub fn rect_aa(win: Window, a: Point, b: Point, rot: f32, fill: bool, thickness: i32, mut plot: impl FnMut(i32, i32, u8)) {
    let g = aa_box(a, b, rot);
    let (cx, cy, sn, cs, bb) = (g.cx, g.cy, g.sn, g.cs, g.bb);
    let box_inside = move |hw: f64, hh: f64| {
        move |sx: f64, sy: f64| {
            let (dx, dy) = (sx - cx, sy - cy);
            let lx = cs * dx + sn * dy;
            let ly = -sn * dx + cs * dy;
            lx.abs() <= hw && ly.abs() <= hh
        }
    };
    let outer = box_inside(g.hw, g.hh);
    let lw = thickness.max(1) as f64;
    let (ihw, ihh) = (g.hw - lw, g.hh - lw);
    if fill || ihw <= 0.0 || ihh <= 0.0 {
        plot_aa(win, bb, &outer, None, Some((Region::turned_box(cx, cy, sn, cs, g.hw, g.hh), None)), &mut plot);
    } else {
        let inner = box_inside(ihw, ihh);
        plot_aa(win, bb, &outer, Some(&inner), Some((Region::turned_box(cx, cy, sn, cs, g.hw, g.hh), Some(Region::turned_box(cx, cy, sn, cs, ihw, ihh)))), &mut plot);
    }
}

/// AA Ellipse (axis-aligned or rotated): fill, or a `thickness`-wide inward ring (outer ellipse
/// minus the ellipse with both semi-axes shrunk by `thickness`).
pub fn ellipse_aa(win: Window, a: Point, b: Point, rot: f32, fill: bool, thickness: i32, mut plot: impl FnMut(i32, i32, u8)) {
    // A quarter turn is drawn as no turn (the corners already say it), so its coverage is as
    // symmetric as an unturned ellipse's and not off by a rounded angle (ADR 0102).
    let g = aa_box(a, b, if is_quarter_turn(rot) { 0.0 } else { rot });
    let (cx, cy, sn, cs, bb) = (g.cx, g.cy, g.sn, g.cs, g.bb);
    let ell_inside = move |hw: f64, hh: f64| {
        move |sx: f64, sy: f64| {
            let (dx, dy) = (sx - cx, sy - cy);
            let lx = cs * dx + sn * dy;
            let ly = -sn * dx + cs * dy;
            (lx / hw) * (lx / hw) + (ly / hh) * (ly / hh) <= 1.0
        }
    };
    let outer = ell_inside(g.hw, g.hh);
    let lw = thickness.max(1) as f64;
    let (ihw, ihh) = (g.hw - lw, g.hh - lw);
    if fill || ihw <= 0.0 || ihh <= 0.0 {
        plot_aa(win, bb, &outer, None, Some((Region::Ellipse { cx, cy, sn, cs, hw: g.hw, hh: g.hh }, None)), &mut plot);
    } else {
        let inner = ell_inside(ihw, ihh);
        plot_aa(win, bb, &outer, Some(&inner), Some((Region::Ellipse { cx, cy, sn, cs, hw: g.hw, hh: g.hh }, Some(Region::Ellipse { cx, cy, sn, cs, hw: ihw, hh: ihh }))), &mut plot);
    }
}

/// AA Triangle (rotated by `rot`, apex skewed by `tip`): fill, or the `thickness`-wide inward
/// ring. Vertices are [`triangle_vertices`]' UNROUNDED continuous positions (det-rotated, in
/// pixel-center space); "inside at margin m" = signed distance ≥ −m from every edge, so the
/// outer region is the triangle padded 0.5 outward (matching the rect/ellipse pad) and the ring
/// inner region is the triangle shrunk by `thickness − 0.5` — both convex.
#[allow(clippy::too_many_arguments)]
pub fn triangle_aa(win: Window, a: Point, b: Point, rot: f32, tip: f32, fill: bool, thickness: i32, mut plot: impl FnMut(i32, i32, u8)) {
    let cx = (a.x + b.x) as f64 / 2.0 + 0.5;
    let cy = (a.y + b.y) as f64 / 2.0 + 0.5;
    let (sn, cs) = crate::util::det_sincos(rot as f64);
    let (vbx, vby) = ((b.x - a.x) as f64 / 2.0, (b.y - a.y) as f64 / 2.0);
    let hw = (cs * vbx + sn * vby).abs().max(0.5);
    let hh = (-sn * vbx + cs * vby).abs().max(0.5);
    let to_world = |lx: f64, ly: f64| (cx + cs * lx - sn * ly, cy + sn * lx + cs * ly);
    let t = (tip as f64).clamp(-1.0, 1.0);
    let v = [to_world(t * hw, -hh), to_world(-hw, hh), to_world(hw, hh)];
    // Per-edge (unit-normalizing) data: cross(p) / len = signed distance; orientation fixed by
    // the triangle's signed area so "inside" is margin-uniform regardless of rotation.
    let edge = |i: usize, j: usize| {
        let (ex, ey) = (v[j].0 - v[i].0, v[j].1 - v[i].1);
        (v[i].0, v[i].1, ex, ey, (ex * ex + ey * ey).sqrt().max(1e-9))
    };
    let edges = [edge(0, 1), edge(1, 2), edge(2, 0)];
    let area2 = edges[0].2 * (v[2].1 - v[0].1) - edges[0].3 * (v[2].0 - v[0].0);
    let orient = if area2 >= 0.0 { 1.0 } else { -1.0 };
    let inside_at = move |margin: f64| {
        move |sx: f64, sy: f64| {
            edges.iter().all(|&(ox, oy, ex, ey, len)| {
                let cross = ex * (sy - oy) - ey * (sx - ox);
                orient * cross >= margin * len
            })
        }
    };
    let region_at = |margin: f64| {
        Region::Planes(edges.iter().map(|&(ox, oy, ex, ey, len)| {
            let (a, b) = (-orient * ey / len, orient * ex / len);
            (a, b, a * ox + b * oy + margin)
        }).collect())
    };
    let xs = [v[0].0, v[1].0, v[2].0];
    let ys = [v[0].1, v[1].1, v[2].1];
    let bb = (
        (xs.iter().cloned().fold(f64::MAX, f64::min) - 2.0).floor() as i32,
        (ys.iter().cloned().fold(f64::MAX, f64::min) - 2.0).floor() as i32,
        (xs.iter().cloned().fold(f64::MIN, f64::max) + 2.0).ceil() as i32,
        (ys.iter().cloned().fold(f64::MIN, f64::max) + 2.0).ceil() as i32,
    );
    let outer = inside_at(-0.5);
    let lw = thickness.max(1) as f64;
    if fill {
        plot_aa(win, bb, &outer, None, Some((region_at(-0.5), None)), &mut plot);
    } else {
        let inner = inside_at(lw - 0.5);
        plot_aa(win, bb, &outer, Some(&inner), Some((region_at(-0.5), Some(region_at(lw - 0.5)))), &mut plot);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// [fuzz FZ-10] Skipping the pixels a figure's geometry settles changes none of them.
    #[test]
    fn settled_pixels_are_the_ones_the_exact_test_gives() {
        type Plots = Vec<(i32, i32, u8)>;
        let mut rng = 0x2545_F491u32;
        let mut next = move |n: u32| {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            (rng % n) as i32
        };
        let both = |draw: &dyn Fn(&mut dyn FnMut(i32, i32, u8))| -> (Plots, Plots) {
            let run = |every: bool| {
                TEST_EVERY_PIXEL.with(|t| t.set(every));
                let mut v = Vec::new();
                draw(&mut |x, y, c| v.push((x, y, c)));
                TEST_EVERY_PIXEL.with(|t| t.set(false));
                v
            };
            (run(false), run(true))
        };
        for round in 0..150 {
            // Sides from 1 px to 90, so thin, flat and round figures all come up.
            let (w, h) = ([1, 4, 20, 90][next(4) as usize], [1, 4, 20, 90][next(4) as usize]);
            // Far from the origin now and then, where f32 is coarsest.
            let far = [0, 0, -8100, 8000][next(4) as usize];
            let a = Point::new(far + next(9), next(9) - far);
            let b = Point::new(a.x + next(w as u32 + 1), a.y + next(h as u32 + 1));
            let rot = [0.0, 0.3, 1.5708, 0.7854, 3.0, -2.2, 0.001][next(7) as usize];
            let (tip, lw, fill) = (next(21) as f32 / 10.0 - 1.0, 1 + next(12), next(3) == 0);
            let say = format!("round {round}: {a:?} {b:?} rot {rot} tip {tip} lw {lw} fill {fill}");
            let check = |what: &str, draw: &dyn Fn(&mut dyn FnMut(i32, i32, u8))| {
                let (got, want) = both(draw);
                assert!(got == want, "{what}, {say}: {} plots, the exact test gives {}", got.len(), want.len());
            };
            check("rect aa", &|p| rect_aa(Window::ALL, a, b, rot, fill, lw, p));
            check("ellipse aa", &|p| ellipse_aa(Window::ALL, a, b, rot, fill, lw, p));
            check("triangle aa", &|p| triangle_aa(Window::ALL, a, b, rot, tip, fill, lw, p));
            check("line aa", &|p| round_line_aa(Window::ALL, a, b, lw, p));
            for kind in [0, 1] {
                check("crisp ring", &|p| rotated_shape(Window::ALL, a, b, rot, kind, false, lw, |x, y| p(x, y, 255)));
            }
            check("crisp triangle", &|p| triangle_outline(Window::ALL, a, b, rot, tip, lw, |x, y| p(x, y, 255)));
        }
    }

    #[test]
    fn line_hits_endpoints() {
        let mut pts = Vec::new();
        line(Point::new(0, 0), Point::new(3, 3), |x, y| pts.push((x, y)));
        assert_eq!(pts.first(), Some(&(0, 0)));
        assert_eq!(pts.last(), Some(&(3, 3)));
    }

    #[test]
    fn disc_radius_one_is_plus_shape_plus_center() {
        let mut n = 0;
        disc(Point::new(5, 5), 1, |_, _| n += 1);
        assert_eq!(n, 5); // center + 4 orthogonal neighbors
    }

    #[test]
    fn rect_filled_area() {
        let mut n = 0;
        rect_filled(Window::ALL, Point::new(0, 0), Point::new(2, 1), |_, _| n += 1);
        assert_eq!(n, 6);
    }

    #[test]
    fn thick_line_width_changes_every_unit() {
        // A horizontal line: its pixel height must equal the requested thickness for every t, so
        // widths 1,2,3,4,… are all distinct (the old centered-stamp made 2≡1, 4≡3, …).
        for t in 1..=8 {
            use std::collections::HashSet;
            let mut ys: HashSet<i32> = HashSet::new();
            thick_line(Point::new(0, 50), Point::new(10, 50), t, |_, y| {
                ys.insert(y);
            });
            assert_eq!(ys.len() as i32, t, "thickness {t} produced height {}", ys.len());
        }
    }

    #[test]
    fn rotated_thin_ellipse_outline_is_8_connected() {
        // A steep ~4:1 ellipse rotated ~30° — the exact case that left gaps under the old band test.
        // Approach A traces it as a Bresenham polyline, so every outline pixel must touch a neighbor
        // (no discontinuities) — and being a single 1px curve, no pixel is isolated.
        use std::collections::HashSet;
        let mut set: HashSet<(i32, i32)> = HashSet::new();
        shape_outline(Point::new(-20, -5), Point::new(20, 5), 0.52, 1, 1, |x, y| {
            set.insert((x, y));
        });
        assert!(set.len() > 30, "outline too sparse: {}", set.len());
        for &(x, y) in &set {
            let connected = (-1..=1).any(|dy| {
                (-1..=1).any(|dx| (dx, dy) != (0, 0) && set.contains(&(x + dx, y + dy)))
            });
            assert!(connected, "outline pixel ({x},{y}) is isolated — a gap");
        }
    }

    #[test]
    fn rotated_1px_ellipse_outline_has_no_doubles() {
        // A "double" = a fully-filled 2×2 block: the 1px ring is locally 2px-thick there. After the
        // chain corner-removal pass, a rotated thin ellipse must contain no such block.
        use std::collections::HashSet;
        let mut set: HashSet<(i32, i32)> = HashSet::new();
        shape_outline(Point::new(-18, -6), Point::new(18, 6), 0.5, 1, 1, |x, y| {
            set.insert((x, y));
        });
        assert!(set.len() > 30);
        for &(x, y) in &set {
            let block = set.contains(&(x + 1, y)) && set.contains(&(x, y + 1)) && set.contains(&(x + 1, y + 1));
            assert!(!block, "doubled (2×2) pixels at ({x},{y})");
        }
    }

    #[test]
    fn thick_ellipse_outline_follows_silhouette() {
        use std::collections::HashSet;
        let (a, b) = (Point::new(0, 0), Point::new(30, 18));
        let mut fill: HashSet<(i32, i32)> = HashSet::new();
        ellipse_filled(Window::ALL, a, b, |x, y| {
            fill.insert((x, y));
        });
        let mut ring: HashSet<(i32, i32)> = HashSet::new();
        ellipse_outline(Window::ALL, a, b, 5, |x, y| {
            ring.insert((x, y));
        });
        // No outline pixel bulges outside the silhouette, and the outer edge reaches it.
        for p in &ring {
            assert!(fill.contains(p), "thick outline pixel {p:?} bulged outside the ellipse");
        }
        assert!(ring.contains(&(0, 9)), "outer edge reaches the silhouette");
        assert!(!ring.contains(&(15, 9)), "center is hollow at moderate thickness");
    }

    #[test]
    fn over_thick_ellipse_outline_becomes_a_clean_fill() {
        use std::collections::HashSet;
        let (a, b) = (Point::new(0, 0), Point::new(20, 12));
        let mut fill: HashSet<(i32, i32)> = HashSet::new();
        ellipse_filled(Window::ALL, a, b, |x, y| {
            fill.insert((x, y));
        });
        let mut ring: HashSet<(i32, i32)> = HashSet::new();
        ellipse_outline(Window::ALL, a, b, 99, |x, y| {
            ring.insert((x, y));
        });
        assert_eq!(fill, ring, "a thickness past the radius fills the exact shape (no center pinhole)");
    }

    // ---- The axis-aligned ellipse (ADR 0102) ----

    fn set_of(f: impl FnOnce(&mut dyn FnMut(i32, i32))) -> std::collections::HashSet<(i32, i32)> {
        let mut set = std::collections::HashSet::new();
        f(&mut |x, y| {
            assert!(set.insert((x, y)), "pixel ({x},{y}) plotted twice");
        });
        set
    }

    /// The report this answers: a circle of an even size, or a large one, came out lopsided.
    /// Every box up to 48 x 48: the fill is its own mirror image both ways, reaches all four
    /// sides and stays inside the box; a circle is its own mirror image across the diagonal.
    #[test]
    fn an_ellipse_is_symmetric_and_fills_its_box_at_every_size() {
        for w in 1..=48 {
            for h in 1..=48 {
                let (a, b) = (Point::new(5, -3), Point::new(5 + w - 1, -3 + h - 1));
                let fill = set_of(|p| ellipse_filled(Window::ALL, a, b, p));
                let at = |x: i32, y: i32| fill.contains(&(a.x + x, a.y + y));
                for &(x, y) in &fill {
                    let (x, y) = (x - a.x, y - a.y);
                    assert!((0..w).contains(&x) && (0..h).contains(&y), "{w}x{h}: ({x},{y}) is outside the box");
                    assert!(at(w - 1 - x, y) && at(x, h - 1 - y), "{w}x{h}: not symmetric at ({x},{y})");
                    assert!(w != h || at(y, x), "{w}x{h}: a circle not symmetric across the diagonal at ({x},{y})");
                }
                assert!((0..w).any(|x| at(x, 0)) && (0..w).any(|x| at(x, h - 1)), "{w}x{h}: misses the top or bottom");
                assert!((0..h).any(|y| at(0, y)) && (0..h).any(|y| at(w - 1, y)), "{w}x{h}: misses a side");
                // Rows widen toward the middle and are whole runs: no notch, no hole.
                for y in 0..h {
                    let run: Vec<i32> = (0..w).filter(|&x| at(x, y)).collect();
                    assert_eq!(run.len() as i32, run[run.len() - 1] - run[0] + 1, "{w}x{h}: row {y} has a hole");
                    if y > 0 && y <= (h - 1) / 2 {
                        assert!(at(run[0], y) && (0..w).filter(|&x| at(x, y - 1)).all(|x| at(x, y)), "{w}x{h}: row {y} is narrower than the row above");
                    }
                }
            }
        }
    }

    /// The 1 px outline is the rim of the fill, and a thick one the fill less the ellipse of
    /// the box shrunk by the width, the rim always kept: outline and fill can never disagree
    /// about the shape.
    #[test]
    fn an_ellipse_outline_is_the_rim_of_its_fill() {
        for w in 1..=40 {
            for h in 1..=40 {
                let (a, b) = (Point::new(-7, 2), Point::new(-7 + w - 1, 2 + h - 1));
                let fill = set_of(|p| ellipse_filled(Window::ALL, a, b, p));
                let rim: std::collections::HashSet<(i32, i32)> = fill
                    .iter()
                    .copied()
                    .filter(|&(x, y)| [(1, 0), (-1, 0), (0, 1), (0, -1)].iter().any(|&(dx, dy)| !fill.contains(&(x + dx, y + dy))))
                    .collect();
                assert_eq!(set_of(|p| ellipse_outline(Window::ALL, a, b, 1, p)), rim, "{w}x{h}");
                for t in [2, 3, 5] {
                    let ring = set_of(|p| ellipse_outline(Window::ALL, a, b, t, p));
                    let want = if w > 2 * t && h > 2 * t {
                        let hole = set_of(|p| ellipse_filled(Window::ALL, Point::new(a.x + t, a.y + t), Point::new(b.x - t, b.y - t), p));
                        fill.difference(&hole).chain(rim.iter()).copied().collect()
                    } else {
                        fill.clone()
                    };
                    assert_eq!(ring, want, "{w}x{h} width {t}");
                    assert!(rim.is_subset(&ring), "{w}x{h} width {t}: the ring lost a rim pixel");
                }
            }
        }
    }

    /// A circle's 1 px outline has no doubled corner pixel (an L of three), at any size.
    #[test]
    fn a_circle_outline_has_no_doubles() {
        for n in 3..=64 {
            let ring = set_of(|p| ellipse_outline(Window::ALL, Point::new(0, 0), Point::new(n - 1, n - 1), 1, p));
            for &(x, y) in &ring {
                for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
                    assert!(!(ring.contains(&(x + dx, y)) && ring.contains(&(x, y + dy))), "{n}: doubled corner at ({x},{y})");
                }
            }
        }
    }

    /// The circles an artist knows by heart, row by row.
    #[test]
    fn small_circles_are_the_familiar_ones() {
        let rows = |n: i32| -> Vec<String> {
            let ring = set_of(|p| ellipse_outline(Window::ALL, Point::new(0, 0), Point::new(n - 1, n - 1), 1, p));
            (0..n).map(|y| (0..n).map(|x| if ring.contains(&(x, y)) { '#' } else { '.' }).collect()).collect()
        };
        assert_eq!(rows(1), ["#"]);
        assert_eq!(rows(2), ["##", "##"]);
        assert_eq!(rows(3), [".#.", "#.#", ".#."]);
        assert_eq!(rows(4), [".##.", "#..#", "#..#", ".##."]);
        assert_eq!(rows(6), ["..##..", ".#..#.", "#....#", "#....#", ".#..#.", "..##.."]);
        assert_eq!(rows(8), ["..####..", ".#....#.", "#......#", "#......#", "#......#", "#......#", ".#....#.", "..####.."]);
        assert_eq!(
            rows(12),
            [
                "....####....", "..##....##..", ".#........#.", ".#........#.", "#..........#", "#..........#",
                "#..........#", "#..........#", ".#........#.", ".#........#.", "..##....##..", "....####....",
            ]
        );
    }

    /// A window only cuts: the pixels inside it are the ones drawn without it.
    #[test]
    fn a_windowed_ellipse_is_the_whole_one_cut() {
        let win = Window { x0: 4, y0: -2, x1: 19, y1: 9 };
        let (a, b) = (Point::new(-3, -6), Point::new(27, 14));
        let cut = |s: std::collections::HashSet<(i32, i32)>| -> std::collections::HashSet<(i32, i32)> {
            s.into_iter().filter(|&(x, y)| x >= win.x0 && x <= win.x1 && y >= win.y0 && y <= win.y1).collect()
        };
        assert_eq!(set_of(|p| ellipse_filled(win, a, b, p)), cut(set_of(|p| ellipse_filled(Window::ALL, a, b, p))));
        for t in [1, 4] {
            assert_eq!(set_of(|p| ellipse_outline(win, a, b, t, p)), cut(set_of(|p| ellipse_outline(Window::ALL, a, b, t, p))));
        }
    }

    /// A figure several canvases wide is still traced exactly (the error terms need 128 bits).
    #[test]
    fn a_huge_ellipse_keeps_its_shape() {
        let inset = ellipse_insets(32768, 32767);
        assert_eq!(inset.len(), 32767);
        assert_eq!(inset[16383], 0, "the middle row spans the box");
        assert!(inset[0] > 16000 && inset[0] < 16384, "the top row is a short run in the middle: {}", inset[0]);
        assert!(inset.iter().eq(inset.iter().rev()));
        let tall = ellipse_insets(9, 20000);
        assert_eq!((tall[0], tall[10000]), (4, 0));
    }

    /// An ellipse on a quarter turn is the ellipse of its corners, hard-edged or anti-aliased;
    /// the angle is the nearest the wire can say (1571 mrad is not 90 degrees).
    #[test]
    fn a_quarter_turned_ellipse_is_the_unturned_one() {
        let (a, b) = (Point::new(2, 3), Point::new(15, 24));
        for mrad in [1571, 3142, 4712, -1571, 6283] {
            let rot = mrad as f32 / 1000.0;
            assert!(is_quarter_turn(rot), "{mrad}");
            assert_eq!(
                set_of(|p| rotated_shape(Window::ALL, a, b, rot, 1, true, 1, p)),
                set_of(|p| ellipse_filled(Window::ALL, a, b, p)),
                "fill at {mrad}"
            );
            for t in [1, 3] {
                assert_eq!(
                    set_of(|p| rotated_shape(Window::ALL, a, b, rot, 1, false, t, p)),
                    set_of(|p| ellipse_outline(Window::ALL, a, b, t, p)),
                    "outline {t} at {mrad}"
                );
            }
            assert_eq!(
                covers(|p| ellipse_aa(Window::ALL, a, b, rot, true, 1, |x, y, c| p(x, y, c))),
                covers(|p| ellipse_aa(Window::ALL, a, b, 0.0, true, 1, |x, y, c| p(x, y, c))),
                "AA fill at {mrad}"
            );
        }
        assert!(!is_quarter_turn(0.3) && !is_quarter_turn(1.569) && is_quarter_turn(0.0));
    }

    /// A turned filled ellipse covers the pixels of its corners, as the anti-aliased one does:
    /// barely turned, it spans the box it would span unturned (it came out a pixel short on
    /// every side).
    #[test]
    fn a_turned_filled_ellipse_reaches_its_corners_pixels() {
        let (a, b) = (Point::new(0, 0), Point::new(21, 11));
        let fill = set_of(|p| rotated_shape(Window::ALL, a, b, 0.002, 1, true, 1, p));
        let xs = fill.iter().map(|p| p.0);
        let ys = fill.iter().map(|p| p.1);
        assert_eq!((xs.clone().min(), xs.max(), ys.clone().min(), ys.max()), (Some(0), Some(21), Some(0), Some(11)));
    }

    // ---- AA (coverage) rasterizers ----

    fn covers(f: impl FnOnce(&mut dyn FnMut(i32, i32, u8))) -> std::collections::HashMap<(i32, i32), u8> {
        let mut m = std::collections::HashMap::new();
        f(&mut |x, y, c| {
            assert!(c > 0, "zero-coverage pixels must not be plotted");
            assert!(m.insert((x, y), c).is_none(), "pixel ({x},{y}) plotted twice");
        });
        m
    }

    #[test]
    fn disc_aa_brackets_the_binary_disc() {
        let c = Point::new(10, 10);
        let m = covers(|p| disc_aa(c, 4, |x, y, cv| p(x, y, cv)));
        let mut hard = std::collections::HashSet::new();
        disc(c, 4, |x, y| {
            hard.insert((x, y));
        });
        // Every binary pixel has AA coverage; every FULL AA pixel is a binary pixel.
        for p in &hard {
            assert!(m.contains_key(p), "binary disc pixel {p:?} lost by AA");
        }
        for (p, &cv) in &m {
            if cv == 255 {
                assert!(hard.contains(p), "AA-full pixel {p:?} outside the binary disc");
            }
        }
        // The rim actually anti-aliases: partial coverage exists, and the axial extremes match.
        assert!(m.values().any(|&c| c > 0 && c < 255), "no partial rim coverage");
        assert_eq!(m.get(&(14, 10)).copied(), Some(255), "axial extreme is full");
        assert!(!m.contains_key(&(16, 10)), "coverage ends past the rim");
    }

    #[test]
    fn disc_aa_coverage_decreases_outward() {
        let c = Point::new(12, 12);
        let m = covers(|p| disc_aa(c, 5, |x, y, cv| p(x, y, cv)));
        let row: Vec<u8> = (12..=19).map(|x| m.get(&(x, 12)).copied().unwrap_or(0)).collect();
        for w in row.windows(2) {
            assert!(w[0] >= w[1], "coverage must fall monotonically along the radius: {row:?}");
        }
    }

    #[test]
    fn round_line_aa_horizontal_matches_the_binary_band() {
        // A horizontal w1 line: the center row is full, the rows above/below empty (no smear on
        // the axis).
        let m = covers(|p| round_line_aa(Window::ALL, Point::new(2, 5), Point::new(9, 5), 1, |x, y, cv| p(x, y, cv)));
        for x in 2..=9 {
            assert_eq!(m.get(&(x, 5)).copied(), Some(255), "center row full at x={x}");
        }
        assert!(m.get(&(5, 4)).is_none() && m.get(&(5, 6)).is_none(), "w1 stays one row on-axis");
        // The diagonal case does anti-alias.
        let d = covers(|p| round_line_aa(Window::ALL, Point::new(0, 0), Point::new(9, 6), 1, |x, y, cv| p(x, y, cv)));
        assert!(d.values().any(|&c| c > 0 && c < 255), "diagonal line has partial rim coverage");
    }

    /// The Line tool's line is exactly the round stamp swept along Bresenham's line, each pixel
    /// plotted once (a translucent color must not deepen), at every width and angle.
    #[test]
    fn round_line_is_the_swept_round_stamp() {
        use std::collections::BTreeSet;
        let a = Point::new(40, 40);
        for t in 1..=12 {
            let s = Span::of(t);
            for (dx, dy) in [(0, 0), (17, 0), (0, -17), (15, 15), (-15, 15), (19, 7), (-19, 7), (5, -21), (-1, 13), (23, -1)] {
                let b = Point::new(a.x + dx, a.y + dy);
                let mut swept = BTreeSet::new();
                line(a, b, |x, y| stamp_disc(Point::new(x, y), s, s, |x, y| {
                    swept.insert((x, y));
                }));
                let mut got = Vec::new();
                round_line(Window::ALL, a, b, t, |x, y| got.push((x, y)));
                let set: BTreeSet<_> = got.iter().copied().collect();
                assert_eq!(set.len(), got.len(), "width {t} to {dx},{dy}: a pixel twice");
                assert_eq!(set, swept, "width {t} to {dx},{dy}");
            }
        }
    }

    #[test]
    fn rect_aa_axis_aligned_full_set_is_the_binary_rect() {
        let (a, b) = (Point::new(3, 4), Point::new(12, 9));
        let m = covers(|p| rect_aa(Window::ALL, a, b, 0.0, true, 1, |x, y, cv| p(x, y, cv)));
        let mut hard = std::collections::HashSet::new();
        rect_filled(Window::ALL, a, b, |x, y| {
            hard.insert((x, y));
        });
        let full: std::collections::HashSet<(i32, i32)> =
            m.iter().filter(|&(_, &c)| c == 255).map(|(&p, _)| p).collect();
        assert_eq!(full, hard, "axis-aligned AA rect's full-coverage silhouette == binary rect");
    }

    #[test]
    fn rect_aa_ring_is_hollow_and_inside_the_fill() {
        let (a, b) = (Point::new(2, 2), Point::new(17, 12));
        let fill = covers(|p| rect_aa(Window::ALL, a, b, 0.3, true, 1, |x, y, cv| p(x, y, cv)));
        let ring = covers(|p| rect_aa(Window::ALL, a, b, 0.3, false, 2, |x, y, cv| p(x, y, cv)));
        for (p, &c) in &ring {
            let f = fill.get(p).copied().unwrap_or(0);
            assert!(f >= c, "ring coverage exceeds fill coverage at {p:?} ({c} > {f})");
        }
        let (cx, cy) = ((2 + 17) / 2, (2 + 12) / 2);
        assert!(!ring.contains_key(&(cx, cy)), "ring center must be hollow");
        assert_eq!(fill.get(&(cx, cy)).copied(), Some(255), "fill center is full");
    }

    #[test]
    fn ellipse_aa_brackets_the_binary_ellipse() {
        let (a, b) = (Point::new(0, 0), Point::new(18, 10));
        let m = covers(|p| ellipse_aa(Window::ALL, a, b, 0.0, true, 1, |x, y, cv| p(x, y, cv)));
        let mut hard = std::collections::HashSet::new();
        ellipse_filled(Window::ALL, a, b, |x, y| {
            hard.insert((x, y));
        });
        for p in &hard {
            assert!(m.contains_key(p), "binary ellipse pixel {p:?} lost by AA");
        }
        assert!(m.values().any(|&c| c > 0 && c < 255), "no partial rim coverage");
    }

    #[test]
    fn triangle_aa_fills_solid_and_rings_hollow() {
        let (a, b) = (Point::new(2, 2), Point::new(20, 16));
        let fill = covers(|p| triangle_aa(Window::ALL, a, b, 0.0, 0.0, true, 1, |x, y, cv| p(x, y, cv)));
        // The centroid region is fully covered; the rim anti-aliases.
        assert_eq!(fill.get(&(11, 12)).copied(), Some(255), "deep interior is full");
        assert!(fill.values().any(|&c| c > 0 && c < 255), "no partial rim coverage");
        let ring = covers(|p| triangle_aa(Window::ALL, a, b, 0.0, 0.0, false, 2, |x, y, cv| p(x, y, cv)));
        assert!(!ring.contains_key(&(11, 12)), "ring interior must be hollow");
        for (p, &c) in &ring {
            let f = fill.get(p).copied().unwrap_or(0);
            assert!(f >= c, "ring coverage exceeds fill coverage at {p:?} ({c} > {f})");
        }
    }

    #[test]
    fn rotated_aa_shapes_are_deterministic_across_runs() {
        // Two evaluations must agree bit-for-bit (det_sincos + fixed-order f64 — no libm).
        let run = || {
            let mut v = Vec::new();
            rect_aa(Window::ALL, Point::new(3, 3), Point::new(20, 16), 0.3, false, 2, |x, y, c| v.push((x, y, c)));
            ellipse_aa(Window::ALL, Point::new(3, 3), Point::new(20, 16), 0.3, true, 1, |x, y, c| v.push((x, y, c)));
            triangle_aa(Window::ALL, Point::new(3, 3), Point::new(20, 18), 0.3, 0.4, true, 1, |x, y, c| v.push((x, y, c)));
            v
        };
        assert_eq!(run(), run());
    }

    #[test]
    fn thick_triangle_outline_stays_inside() {
        use std::collections::HashSet;
        let (a, b) = (Point::new(0, 0), Point::new(24, 20));
        let mut fill: HashSet<(i32, i32)> = HashSet::new();
        triangle_filled(Window::ALL, a, b, 0.0, 0.0, |x, y| {
            fill.insert((x, y));
        });
        let mut ring: HashSet<(i32, i32)> = HashSet::new();
        triangle_outline(Window::ALL, a, b, 0.0, 0.0, 4, |x, y| {
            ring.insert((x, y));
        });
        assert!(!ring.is_empty());
        // Within 1px of the filled silhouette — tolerant of the boundary-rasterisation difference
        // between polygon_filled and the cross-product test, but still catching a real outward bulge
        // (the old square-stamp stroke pushed pixels t/2 ≈ 2px beyond the edge).
        for &(x, y) in &ring {
            let near = (-1..=1).any(|dy| (-1..=1).any(|dx| fill.contains(&(x + dx, y + dy))));
            assert!(near, "thick triangle outline pixel ({x},{y}) bulged outside the triangle");
        }
    }

    #[test]
    fn ellipse_outline_is_hollow() {
        use std::collections::HashSet;
        let mut set: HashSet<(i32, i32)> = HashSet::new();
        ellipse_outline(Window::ALL, Point::new(0, 0), Point::new(20, 12), 1, |x, y| {
            set.insert((x, y));
        });
        assert!(!set.contains(&(10, 6)), "interior center should be hollow");
        assert!(set.contains(&(10, 0)) || set.contains(&(10, 12)), "top/bottom of ring present");
    }

    #[test]
    fn polygon_triangle_fills() {
        let tri = [Point::new(0, 0), Point::new(4, 0), Point::new(0, 4)];
        let mut n = 0;
        polygon_filled(Window::ALL, &tri, |_, _| n += 1);
        assert!(n > 5);
    }
}
