//! The curve stamp (ADR 0094): a chain of cubic Bézier segments drawn onto the active layer as
//! a line of the current Width. The shell holds the curve's points and arms and decides what a
//! touch does to them; the engine only ever receives the finished chain.
//!
//! The same two halves as the mask stamp (`session/mask.rs`):
//!
//! * **The draft** (`CurveDraft` / `CurveDraftCancel`) is a display-only preview. It is never
//!   journaled, so nothing may depend on it: it is not part of checkpoints or of
//!   `is_quiescent`, and a replay never sees it.
//! * **The stamp** (`CurveStamp`) carries the whole chain, so the Journal holds one line per
//!   committed curve and replay needs no draft before it. The color, the Width and AA are the
//!   session's, as for a figure: their own verbs precede it in the Journal.
//!
//! A curve writes where a Line does: inside the canvas (it parks nothing in the gutter), under
//! the selection, Mirror and Wrap, and never through the pattern gate.

use super::{RepeatOp, Session};
use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::Frame;
use crate::geom::Point;
use crate::raster::{self, CURVE_UNIT};
use crate::selection::Mask;
use crate::tool::{self, CoverMap, Mirror, PaintMode};

/// The most segments one curve may have. Bounds the work a hostile DSL line can ask for; the
/// shell stops adding points well before it.
pub const CURVE_MAX_SEGMENTS: usize = 256;

/// A chain of cubic segments in `1/CURVE_UNIT` pixel steps, canvas-relative, where a whole
/// pixel coordinate is that pixel's center: the first point, then two control points and an end
/// point per segment. A chain of one point is a dot. Closed when it ends where it began.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Curve {
    pts: Vec<Point>,
}

impl Curve {
    /// Parse the flat `x, y, x, y, …` argument list of the curve verbs.
    pub fn parse(args: &[&str]) -> Result<Curve, String> {
        let n = args.len();
        if n < 2 || !(n - 2).is_multiple_of(6) {
            return Err(format!("curve: expected 2 + 6 numbers per segment, got {}", n));
        }
        if (n - 2) / 6 > CURVE_MAX_SEGMENTS {
            return Err(format!("curve: more than {} segments", CURVE_MAX_SEGMENTS));
        }
        let num = |s: &str| s.parse::<i32>().map_err(|_| format!("curve: bad number '{}'", s));
        let pts = args.chunks_exact(2).map(|p| Ok(Point::new(num(p[0])?, num(p[1])?))).collect::<Result<_, String>>()?;
        Ok(Curve { pts })
    }

    pub fn segments(&self) -> usize {
        (self.pts.len() - 1) / 3
    }

    pub fn is_closed(&self) -> bool {
        self.pts.len() > 1 && self.pts.first() == self.pts.last()
    }
}

impl Session {
    /// Open or replace the curve draft. Display-only: the document is untouched and nothing is
    /// recorded.
    pub fn curve_draft_set(&mut self, curve: Curve) {
        self.curve_draft = Some(curve);
    }

    /// Discard the curve draft without drawing anything.
    pub fn curve_draft_cancel(&mut self) {
        self.curve_draft = None;
    }

    /// How many segments the open curve draft has, for the state probe.
    pub fn curve_draft_segments(&self) -> Option<usize> {
        self.curve_draft.as_ref().map(Curve::segments)
    }

    /// Draw `curve` on the active layer in the primary color as one undo step, and arm Repeat.
    /// Self-contained: any open draft is dropped, never read. Over a Live layer it goes on a new
    /// Pixel layer above (ADR 0073).
    pub fn curve_stamp(&mut self, curve: Curve) {
        self.curve_draft = None;
        self.live_edit = None;
        let (color, lw, aa) = (self.settings.primary, self.settings.line_width, self.settings.aa);
        if self.over_live() {
            let ctx = self.curve_ctx();
            if !self.paint_above_live("CurveStamp", |s| ctx.stamp(&mut s.doc.active_frame_mut().active_layer_mut().pixels, &curve, color, lw, aa)) {
                return;
            }
        } else {
            if !self.active_writable() {
                return;
            }
            self.stamp_curve_recorded(&curve, color, lw, aa);
        }
        self.arm_repeat(RepeatOp::Curve { curve, color, lw, aa });
    }

    /// One recorded stamp against the live target: the shared body of the commit and of Repeat.
    pub(super) fn stamp_curve_recorded(&mut self, curve: &Curve, color: Rgba8, lw: u16, aa: bool) {
        let before = self.begin_edit();
        let ctx = self.curve_ctx();
        ctx.stamp(&mut self.doc.active_frame_mut().active_layer_mut().pixels, curve, color, lw, aa);
        self.commit_edit(before);
    }

    /// Everything a stamp reads from the session beyond its own look, frozen so the layer can be
    /// borrowed mutably.
    fn curve_ctx(&self) -> CurveCtx {
        CurveCtx {
            origin: self.doc.origin(),
            size: Point::new(self.doc.size.w as i32, self.doc.size.h as i32),
            clip: self.write_clip(),
            sel: self.selection_clone(),
            mirror: self.mirror(),
        }
    }

    /// The display-time preview of the open curve draft: a clone of the active frame with the
    /// curve stamped exactly as a commit would stamp it. `None` without a draft, or on an
    /// uneditable layer (see [`Session::curve_draft_paint_raw`]).
    pub(super) fn curve_draft_preview_frame(&self) -> Option<Frame> {
        let curve = self.curve_draft.as_ref()?;
        if !self.active_editable() {
            return None;
        }
        let mut frame = self.doc.active_frame().clone();
        let li = frame.active_layer;
        let s = &self.settings;
        self.curve_ctx().stamp(&mut frame.layers[li].pixels, curve, s.primary, s.line_width, s.aa);
        Some(frame)
    }

    /// On a hidden, locked or Live layer the artist still has to see what they are placing:
    /// paint the curve over the finished display instead.
    pub(super) fn curve_draft_paint_raw(&self, display: &mut RgbaBuffer) {
        let curve = match &self.curve_draft {
            Some(c) if !self.active_editable() => c,
            _ => return,
        };
        let s = &self.settings;
        self.curve_ctx().cover(curve, s.line_width, s.aa).for_each(|x, y, c| {
            if let Some(src) = tool::cover_color(s.primary, c) {
                display.blend_over(x, y, src);
            }
        });
    }
}

/// The live selection, Mirror and Wrap a curve is written under.
struct CurveCtx {
    origin: Point,
    size: Point,
    clip: tool::Clip,
    sel: Option<Mask>,
    mirror: Mirror,
}

impl CurveCtx {
    /// Every pixel the curve and its mirror images cover, each once: a curve may cross itself,
    /// and a translucent color must not deepen where it does.
    fn cover(&self, curve: &Curve, lw: u16, aa: bool) -> CoverMap {
        // Points reach one canvas past each edge, as every pointer coordinate does, and arms
        // two: that bounds the work, and the shell keeps to the same limits.
        let (w, h) = (self.size.x * CURVE_UNIT, self.size.y * CURVE_UNIT);
        let place = |i: usize, p: &Point| {
            let m = if i.is_multiple_of(3) { 1 } else { 2 };
            Point::new(
                p.x.clamp(-m * w, (m + 1) * w) + self.origin.x * CURVE_UNIT,
                p.y.clamp(-m * h, (m + 1) * h) + self.origin.y * CURVE_UNIT,
            )
        };
        let pts: Vec<Point> = curve.pts.iter().enumerate().map(|(i, p)| place(i, p)).collect();
        let mut map = CoverMap::new(self.clip.rect);
        let lw = lw.max(1) as i32;
        if aa {
            raster::curve_aa(&pts, lw, |x, y, c| map.raise_clipped(self.clip, self.mirror, x, y, c));
        } else {
            raster::curve(&pts, lw, |x, y| map.raise_clipped(self.clip, self.mirror, x, y, 255));
        }
        map
    }

    fn stamp(&self, buf: &mut RgbaBuffer, curve: &Curve, color: Rgba8, lw: u16, aa: bool) {
        self.cover(curve, lw, aa).for_each(|x, y, c| {
            if let Some(src) = tool::cover_color(color, c) {
                tool::plot(buf, self.sel.as_ref(), None, self.clip.rect, x, y, src, PaintMode::Over);
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cells(s: &Session) -> Vec<(i32, i32)> {
        let d = s.doc.size;
        let mut v = Vec::new();
        for y in 0..d.h as i32 {
            for x in 0..d.w as i32 {
                if s.pixel(0, 0, x, y).a > 0 {
                    v.push((x, y));
                }
            }
        }
        v
    }

    fn session(script: &str) -> Session {
        let mut s = Session::new(32, 32);
        s.run_script("SetPrimaryColor(#ff0000)").unwrap();
        s.run_script(script).unwrap();
        s
    }

    /// Whole-pixel coordinates to the wire's units.
    fn args(v: &[i32]) -> String {
        v.iter().map(|n| (n * CURVE_UNIT).to_string()).collect::<Vec<_>>().join(",")
    }

    #[test]
    fn a_straight_chain_draws_a_line() {
        let s = session(&format!("CurveStamp({})", args(&[2, 5, 4, 5, 6, 5, 8, 5])));
        assert_eq!(cells(&s), (2..=8).map(|x| (x, 5)).collect::<Vec<_>>());
        let dot = session(&format!("CurveStamp({})", args(&[3, 4])));
        assert_eq!(cells(&dot), vec![(3, 4)]);
    }

    #[test]
    fn a_thin_curve_has_no_corner_pixels_and_no_gaps() {
        let s = session(&format!("CurveStamp({})", args(&[2, 28, 2, -4, 29, -4, 29, 28])));
        let on: std::collections::BTreeSet<_> = cells(&s).into_iter().collect();
        for &(x, y) in &on {
            let n = (-1..=1).flat_map(|b| (-1..=1).map(move |a| (a, b))).filter(|&d| d != (0, 0) && on.contains(&(x + d.0, y + d.1)));
            assert_eq!(n.count(), if (x, y) == (2, 28) || (x, y) == (29, 28) { 1 } else { 2 }, "at {x},{y}");
        }
    }

    /// Closed loops at every width and with AA off must hold a 4-connected fill.
    #[test]
    fn a_loop_holds_paint() {
        let ring = args(&[16, 4, 26, 4, 28, 10, 28, 16, 28, 26, 22, 28, 16, 28, 6, 28, 4, 22, 4, 16, 4, 8, 8, 4, 16, 4]);
        for w in 1..=4 {
            let s = session(&format!(
                "SetLineWidth({w}); CurveStamp({ring}); SetPrimaryColor(#00ff00); SelectTool(Bucket); Tap(16,16)"
            ));
            assert_eq!(s.pixel(0, 0, 16, 16), Rgba8::rgb(0, 255, 0));
            assert_eq!(s.pixel(0, 0, 0, 0).a, 0, "leaked at width {w}");
        }
    }

    /// A curve that crosses itself in a translucent color lays one coat.
    #[test]
    fn a_crossing_does_not_deepen() {
        let x = args(&[4, 4, 40, 28, -8, 28, 28, 4]);
        for aa in [false, true] {
            let s = session(&format!("SetPrimaryColor(#ff000080); SetLineWidth(3); SetAA({aa}); CurveStamp({x})"));
            let max = cells(&s).iter().map(|&(x, y)| s.pixel(0, 0, x, y).a).max();
            assert_eq!(max, Some(0x80));
        }
    }

    #[test]
    fn widths_are_exact_and_aa_agrees_with_them() {
        for w in 1..=9i32 {
            for aa in [false, true] {
                let s = session(&format!("SetLineWidth({w}); SetAA({aa}); CurveStamp({})", args(&[2, 15, 12, 15, 20, 15, 29, 15])));
                let col: Vec<i32> = cells(&s).into_iter().filter(|c| c.0 == 16).map(|c| c.1).collect();
                assert_eq!(col, (15 - (w - 1) / 2..=15 + w / 2).collect::<Vec<_>>(), "width {w} aa {aa}");
                assert!(col.iter().all(|&y| s.pixel(0, 0, 16, y).a == 255));
            }
        }
    }

    #[test]
    fn the_preview_is_the_commit() {
        let c = args(&[3, 20, 10, -6, 20, 40, 28, 9]);
        for setup in ["SetLineWidth(1)", "SetLineWidth(4); SetAA(true)", "SetSymmetry(h,c,c); SetWrapMode(both)"] {
            let mut s = session(&format!("{setup}; CurveDraft({c})"));
            assert_eq!(cells(&s), vec![], "a draft writes nothing");
            assert_eq!(s.curve_draft_segments(), Some(1));
            let shown = s.display_bytes(false, false, false);
            s.run_script(&format!("CurveStamp({c})")).unwrap();
            assert_eq!(s.curve_draft_segments(), None);
            let done = s.display_bytes(false, false, false);
            assert!(shown == done, "{setup}");
        }
    }

    #[test]
    fn one_undo_step_and_a_repeat_on_the_next_frame() {
        let mut s = session(&format!("CurveStamp({})", args(&[2, 2, 6, 2, 9, 2, 12, 2])));
        let drawn = cells(&s);
        s.run_script("Undo()").unwrap();
        assert_eq!(cells(&s), vec![]);
        s.run_script("Redo(); AddFrame(); Repeat()").unwrap();
        let again: Vec<_> = drawn.iter().filter(|c| s.pixel(1, 0, c.0, c.1).a > 0).copied().collect();
        assert_eq!(again, drawn);
        assert!(s.history_json().contains("curve"));
    }

    #[test]
    fn refuses_what_it_cannot_draw() {
        let mut s = Session::new(8, 8);
        for bad in ["CurveStamp()", "CurveStamp(1)", "CurveStamp(1,2,3,4)", "CurveStamp(1,x)"] {
            assert!(s.run_script(bad).is_err(), "{bad}");
        }
        let long = vec!["0"; 2 + 6 * (CURVE_MAX_SEGMENTS + 1)].join(",");
        assert!(s.run_script(&format!("CurveStamp({long})")).is_err());
        // Far-out numbers are clamped, never overflow.
        s.run_script("SetLineWidth(40); SetAA(true); CurveStamp(2147483647,-2147483648,0,0,-2147483648,2147483647,5,5)").unwrap();
        s.run_script("SetAA(false); CurveStamp(2147483647,-2147483648,0,0,-2147483648,2147483647,5,5)").unwrap();
        s.run_script("Undo(); Undo(); SetLayerLocked(0,true); CurveStamp(16,16)").unwrap();
        assert_eq!(cells(&s), vec![]);
    }
}
