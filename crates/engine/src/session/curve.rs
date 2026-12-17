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
//!
//! **Kept live** (ADR 0095), the same chain goes on a Curve layer, with what the shell needs to
//! open it again as the Draft it was: [`CurveLive`]. With that layer under edit (`LiveEdit()`)
//! the curve draft is the layer, and `CurveKeepLive` writes it back.

use super::live::LiveSeed;
use super::{RepeatOp, Session};
use crate::buffer::RgbaBuffer;
use crate::color::Rgba8;
use crate::document::Frame;
use crate::geom::Point;
use crate::live::{CurveLive, Live, MAX_LIVE_LINE_WIDTH};
use crate::raster::CURVE_UNIT;
use crate::selection::Mask;
use crate::tool::{self, CoverMap, Mirror, PaintMode};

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
        Ok(Curve { pts: crate::live::parse_chain(args)? })
    }

    pub fn segments(&self) -> usize {
        (self.pts.len() - 1) / 3
    }

    pub fn is_closed(&self) -> bool {
        self.pts.len() > 1 && self.pts.first() == self.pts.last()
    }

    /// The `nodes` token of `CurveKeepLive`, checked against this chain.
    pub fn nodes(&self, token: &str) -> Result<Vec<u8>, String> {
        crate::live::parse_nodes(token, &self.pts)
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

    /// `curve` as a Curve layer's settings: the color, Width, AA, Mirror and Wrap are the
    /// session's.
    fn curve_live(&self, curve: &Curve, nodes: Vec<u8>) -> CurveLive {
        let s = &self.settings;
        CurveLive {
            nodes,
            pts: curve.pts.clone(),
            color: s.primary,
            line_width: s.line_width.clamp(1, MAX_LIVE_LINE_WIDTH),
            aa: s.aa,
            symmetry: s.symmetry,
            wrap: s.edge_wrap,
        }
    }

    /// The active layer's index when it is a Curve layer under edit (`LiveEdit()`, ADR 0073):
    /// the layer the curve draft edits in place.
    fn curve_target(&self) -> Option<usize> {
        let f = self.doc.active_frame();
        (matches!(f.active_layer().live, Some(Live::Curve(_))) && self.live_edit_here()).then_some(f.active_layer)
    }

    /// `CurveKeepLive(nodes, x, y, …)`: `curve` kept as a new Curve layer just above the active
    /// one (and Repeat is armed, ADR 0066), or, with a Curve layer under edit, written to that
    /// layer. One undo step. `nodes` says how the curve passes through each point; the engine
    /// keeps it for the shell.
    pub fn curve_keep_live(&mut self, nodes: Vec<u8>, curve: Curve) {
        let target = self.curve_target();
        self.curve_draft = None;
        self.live_edit = None; // the commit ends the edit
        let spec = self.curve_live(&curve, nodes);
        let Some(li) = target else {
            let layers = self.doc.active_frame().layers.len();
            let seed = LiveSeed::Curve(spec);
            self.plant_live(&seed, "CurveKeepLive");
            if self.doc.active_frame().layers.len() > layers {
                self.arm_repeat(RepeatOp::KeepLive(seed));
            }
            return;
        };
        if self.doc.active_frame().layers[li].locked {
            self.refuse("the layer is locked, unlock it to change it");
            return;
        }
        self.set_live(li, Live::Curve(spec));
    }

    /// The active frame with the Curve layer under edit drawn from the open draft, for the
    /// display. `None` when no such edit is under way.
    pub(super) fn curve_edit_preview_frame(&self) -> Option<Frame> {
        let curve = self.curve_draft.as_ref()?;
        let li = self.curve_target()?;
        let mut frame = self.doc.active_frame().clone(); // copy-on-write
        frame.layers[li].live = Some(Live::Curve(self.curve_live(curve, Vec::new())));
        frame.layers[li].render_live(self.doc.canvas_rect());
        Some(frame)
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
            // A Curve layer under edit shows through its own preview frame.
            Some(c) if !self.active_editable() && self.curve_target().is_none() => c,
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
        tool::curve_cover(self.clip, self.mirror, &pts, lw.max(1) as i32, aa)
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
    use crate::live::CURVE_MAX_SEGMENTS;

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

    fn spec(s: &Session, li: usize) -> String {
        s.doc.active_frame().layers[li].live.as_ref().map_or(String::new(), |l| l.spec())
    }

    #[test]
    fn keep_live_looks_like_the_commit_and_is_edited_in_place() {
        let c = args(&[3, 20, 10, -6, 20, 40, 28, 9]);
        for setup in ["SetLineWidth(1)", "SetLineWidth(4); SetAA(true)", "SetSymmetry(h,c,c); SetWrapMode(both)"] {
            let stamped = session(&format!("{setup}; CurveStamp({c})"));
            let mut s = session(&format!("{setup}; CurveDraft({c}); CurveKeepLive(02,{c})"));
            assert_eq!(s.display_bytes(false, false, false), stamped.display_bytes(false, false, false), "{setup}");
            let f = s.doc.active_frame();
            assert_eq!((f.layers.len(), f.active_layer, f.layers[1].name.as_str()), (2, 1, "Curve"));
            assert!(spec(&s, 1).starts_with("curve,02,#FF0000FF,") && spec(&s, 1).ends_with(&c));
            // Under edit the draft is the layer, in the preview and at the commit.
            let d = args(&[3, 20, 10, 30, 20, 2, 28, 9]);
            s.run_script(&format!("LiveEdit(); SetPrimaryColor(#00ff0080); CurveDraft({d})")).unwrap();
            let shown = s.display_bytes(false, false, false);
            s.run_script(&format!("CurveKeepLive(33,{d})")).unwrap();
            assert_eq!(s.doc.active_frame().layers.len(), 2);
            assert!(shown == s.display_bytes(false, false, false), "{setup}");
            assert!(spec(&s, 1).starts_with("curve,33,#00FF0080,"));
            // The commit ended the edit, and the same settings again are no step.
            assert!(s.curve_target().is_none());
            s.run_script("Undo()").unwrap();
            assert!(spec(&s, 1).starts_with("curve,02,"));
            s.run_script("Undo()").unwrap();
            assert_eq!(s.doc.active_frame().layers.len(), 1);
        }
    }

    #[test]
    fn a_kept_curve_repeats_refuses_paint_and_locks() {
        let c = args(&[2, 2, 6, 2, 9, 2, 12, 2]);
        let mut s = session(&format!("CurveKeepLive(00,{c}); AddFrame(); Repeat()"));
        assert_eq!(spec(&s, 1), spec_at(&s, 0, 1));
        assert!(s.history_json().contains("curve"));
        // A fresh curve over it goes on a new layer; the brush does not paint on it.
        s.run_script(&format!("CurveStamp({c})")).unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 3);
        s.run_script("SetActiveLayer(1); SelectTool(Pencil); Tap(20,20)").unwrap();
        assert_eq!(s.pixel(1, 1, 20, 20).a, 0);
        let was = spec(&s, 1);
        s.run_script(&format!("LiveEdit(); SetLayerLocked(1,true); CurveKeepLive(00,{})", args(&[9, 9, 9, 9, 9, 9, 9, 9]))).unwrap();
        assert_eq!(spec(&s, 1), was);
        s.run_script("SetLayerLocked(1,false); RasterizeLayer(1)").unwrap();
        assert_eq!(spec(&s, 1), "");
        assert!(s.pixel(1, 1, 6, 2).a > 0);
    }

    fn spec_at(s: &Session, fi: usize, li: usize) -> String {
        s.doc.frames[fi].layers[li].live.as_ref().unwrap().spec()
    }

    /// A Transform, the Rotate tool and the Resize tool move the control points: what is shown is
    /// the curve drawn at that place, never its pixels resampled.
    #[test]
    fn transforms_move_the_control_points() {
        let c = args(&[8, 20, 10, 6, 20, 30, 24, 12]);
        // Doubled about (16, 16), where a whole pixel lands on a half one; and a skew.
        for (fx, want) in [
            ("transform,32,32,0,0,2000,2000,0,0,0,none,plain,1000", |x: i32, y: i32| (2 * x - 248, 2 * y - 248)),
            ("transform,32,32,3,0,1000,1000,0,0,0,h,plain,1000", |x: i32, y: i32| (34 * 16 - x, y)),
            ("transform,32,32,0,0,1000,1000,1571,0,0,none,plain,1000", |x: i32, y: i32| (31 * 16 - y, x)),
            ("transform,32,32,0,0,1000,500,0,0,0,none,plain,1000", |x: i32, y: i32| (x, (y + 248 + 1) / 2)),
        ] as [(&str, fn(i32, i32) -> (i32, i32)); 4]
        {
            for look in ["SetLineWidth(1)", "SetLineWidth(3); SetAA(true)"] {
                let s = session(&format!("{look}; CurveKeepLive(00,{c}); AddEffect(1,{fx})"));
                let pts: Vec<i32> = c.split(',').map(|v| v.parse().unwrap()).collect();
                let there: Vec<String> = pts.chunks(2).map(|p| { let q = want(p[0], p[1]); format!("{},{}", q.0, q.1) }).collect();
                let drawn = session(&format!("{look}; CurveKeepLive(00,{})", there.join(",")));
                assert!(s.display_bytes(false, false, false) == drawn.display_bytes(false, false, false), "{fx} {look}");
                assert!(spec(&s, 1).ends_with(&c), "the settings stay as made");
            }
        }
        // The tools write the points; four quarter turns bring every one of them back.
        let mut s = session(&format!("CurveKeepLive(00,{c})"));
        let made = spec(&s, 1);
        s.run_script("RotateLayer(1)").unwrap();
        assert_ne!(spec(&s, 1), made);
        assert!(spec(&s, 1).split(',').skip(9).all(|v| v.parse::<i32>().unwrap() % 16 == 0), "whole pixels stay whole");
        s.run_script("RotateLayer(1); RotateLayer(1); RotateLayer(1)").unwrap();
        assert_eq!(spec(&s, 1), made);
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(500); RotateDraftCommit()").unwrap();
        assert!(spec(&s, 1).starts_with("curve,00,"), "turned, automatic arms stay automatic");
        s.run_script("ScaleDraftBegin(); ScaleDraftSet(2000,1000)").unwrap();
        let shown = s.display_bytes(false, false, false);
        s.run_script("ScaleDraftCommit()").unwrap();
        assert!(shown == s.display_bytes(false, false, false));
        assert!(spec(&s, 1).starts_with("curve,33,"), "stretched, they are pinned");
        // Moved off the canvas and back it is whole.
        let there = spec(&s, 1);
        s.run_script("MoveDraftBegin(); MoveDraftMove(12,0); MoveDraftCommit(); MoveDraftBegin(); MoveDraftMove(-12,0); MoveDraftCommit()").unwrap();
        assert_eq!(spec(&s, 1), there);
    }

    #[test]
    fn refuses_what_it_cannot_draw() {
        let mut s = Session::new(8, 8);
        for bad in [
            "CurveStamp()",
            "CurveStamp(1)",
            "CurveStamp(1,2,3,4)",
            "CurveStamp(1,x)",
            "CurveKeepLive()",
            "CurveKeepLive(0)",
            "CurveKeepLive(00,1,2)",
            "CurveKeepLive(8,1,2)",
            "CurveKeepLive(0,0,0,1,1,2,2,3,3)",
        ] {
            assert!(s.run_script(bad).is_err(), "{bad}");
        }
        let long = vec!["0"; 2 + 6 * (CURVE_MAX_SEGMENTS + 1)].join(",");
        assert!(s.run_script(&format!("CurveStamp({long})")).is_err());
        // Far-out numbers are clamped, never overflow.
        s.run_script("SetLineWidth(40); SetAA(true); CurveStamp(2147483647,-2147483648,0,0,-2147483648,2147483647,5,5)").unwrap();
        s.run_script("SetAA(false); CurveStamp(2147483647,-2147483648,0,0,-2147483648,2147483647,5,5)").unwrap();
        let mut far = session("CurveKeepLive(00,2147483647,-2147483648,0,0,-2147483648,2147483647,5,5)");
        far.run_script("MoveDraftBegin(); MoveDraftMove(2147483647,-2147483648); MoveDraftCommit(); RotateLayer(1)").unwrap();
        s.run_script("Undo(); Undo(); SetLayerLocked(0,true); CurveStamp(16,16)").unwrap();
        assert_eq!(cells(&s), vec![]);
    }
}
