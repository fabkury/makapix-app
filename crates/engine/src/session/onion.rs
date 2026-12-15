//! Onion skin (ADR 0087): the neighbor frames ghosted on the editing display, and the flip
//! that shows one of them alone. View state only: nothing here is a verb, nothing is
//! journaled, undone, saved or exported. The shell sets [`OnionSkin`] through
//! [`Session::set_onion`] and asks for the ghosts with `display_bytes(onion = true, ..)`.

use super::Session;
use crate::buffer::RgbaBuffer;
use crate::document::Frame;
use crate::render::{self, Ghost, OnionSkin, ONION_MAX};
use crate::util::{Hash, Hasher};

/// The ghosts last drawn, kept so a stroke on the active frame (which redraws the display at
/// every pointer move) does not flatten the same neighbors again. Keyed by everything the
/// picture is made from.
pub(super) struct OnionCache {
    key: Hash,
    ghosts: RgbaBuffer,
}

impl Session {
    /// Set how onion skin draws. Counts clamp to `0..=ONION_MAX`.
    pub fn set_onion(&mut self, skin: OnionSkin) {
        self.onion = OnionSkin { prev: skin.prev.min(ONION_MAX), next: skin.next.min(ONION_MAX), ..skin };
    }

    pub fn onion(&self) -> OnionSkin {
        self.onion
    }

    /// The frames that play, walking away from the active one on one side and wrapping around
    /// the roll (all animations are loops): nearest first, hidden frames stepped over
    /// (ADR 0082), the active frame never among them.
    fn onion_walk(&self, forward: bool) -> impl Iterator<Item = usize> + '_ {
        let af = self.doc.active_frame;
        let n = self.doc.frames.len();
        (1..n).map(move |d| if forward { (af + d) % n } else { (af + n - d) % n }).filter(|&i| !self.doc.frames[i].hidden)
    }

    /// The frames onion skin ghosts, as `(frame index, is after, distance)`. A frame is ghosted
    /// once: in a short roll the walk before and the walk after meet, and the nearer side keeps
    /// the frame (before wins a tie).
    pub fn onion_ghost_frames(&self) -> Vec<(usize, bool, u8)> {
        let prev: Vec<usize> = self.onion_walk(false).take(self.onion.prev as usize).collect();
        let next: Vec<usize> = self.onion_walk(true).take(self.onion.next as usize).collect();
        let mut out: Vec<(usize, bool, u8)> = Vec::new();
        for d in 0..ONION_MAX as usize {
            for (side, is_next) in [(&prev, false), (&next, true)] {
                if let Some(&i) = side.get(d) {
                    if !out.iter().any(|g| g.0 == i) {
                        out.push((i, is_next, d as u8 + 1));
                    }
                }
            }
        }
        out
    }

    /// The ghosts for the display of `frame` (the active frame, or its preview clone), with the
    /// stack index they lie beneath. `None` when there is nothing to ghost.
    pub(super) fn onion_underlay(&self, frame: &Frame) -> Option<(usize, RgbaBuffer)> {
        let picks = self.onion_ghost_frames();
        if picks.is_empty() || self.onion.opacity == 0 {
            return None;
        }
        let skin = self.onion;
        let layer = frame.active_layer;
        let src = self.doc.storage_rect();
        let at = match (skin.front, skin.layer_only) {
            (true, _) => usize::MAX,
            (false, true) => layer,
            (false, false) => 0,
        };
        let mut h = Hasher::new();
        h.write(&[skin.prev, skin.next, skin.opacity, skin.tint as u8, skin.layer_only as u8]);
        h.write_u32(src.w);
        h.write_u32(src.h);
        h.write_u32(if skin.layer_only { layer as u32 } else { u32::MAX });
        for &(i, is_next, dist) in &picks {
            let f = &self.doc.frames[i];
            h.write(&[is_next as u8, dist]);
            match f.layers.get(layer).filter(|_| skin.layer_only) {
                Some(l) => h.write(&l.content_hash().to_le_bytes()),
                None if skin.layer_only => h.write(&[0]),
                None => h.write(&f.content_hash().to_le_bytes()),
            }
        }
        let key = h.finish();
        if let Some(c) = self.onion_cache.borrow().as_ref().filter(|c| c.key == key) {
            return Some((at, c.ghosts.clone())); // a table of shared tiles: no pixel is copied
        }
        let ghosts: Vec<Ghost> =
            picks.iter().map(|&(i, next, dist)| Ghost { frame: &self.doc.frames[i], next, dist }).collect();
        let buf = render::onion_ghosts(&ghosts, layer, &skin, src);
        *self.onion_cache.borrow_mut() = Some(OnionCache { key, ghosts: buf.clone() });
        Some((at, buf))
    }

    /// The flip (hold to compare): the nearest frame that plays before the active one (after
    /// it when `next`), alone and at full strength, in the shape `display_bytes` returns. With
    /// no other frame playing it is the active frame, plain.
    pub fn flip_bytes(&self, next: bool, checker: bool) -> Vec<u8> {
        let i = self.onion_walk(next).next().unwrap_or(self.doc.active_frame);
        let ov = render::Overlays { checker_bg: checker, ..Default::default() };
        let buf = render::render_display(&self.doc.frames[i], self.doc.storage_rect(), &ov);
        let (buf, window) = self.finish_display(buf);
        buf.to_rgba_bytes_rect(window)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color::Rgba8;

    /// Canvas pixel `(x, y)` of a display buffer of a `w`-wide canvas.
    fn at(px: &[u8], w: usize, x: usize, y: usize) -> [u8; 4] {
        let i = (y * w + x) * 4;
        [px[i], px[i + 1], px[i + 2], px[i + 3]]
    }

    /// Six frames on an 8×8 canvas, frame `i` holding one green pixel at `(i, 0)`; frame 2 active.
    fn roll() -> Session {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::new(0, 200, 0, 255);
        s.tap(0, 0);
        for i in 1..6 {
            s.run_script("AddFrame()").unwrap();
            s.tap(i, 0);
        }
        s.run_script("SetActiveFrame(2)").unwrap();
        s
    }

    fn skin() -> OnionSkin {
        OnionSkin { prev: 1, next: 1, opacity: 128, tint: false, layer_only: false, front: false }
    }

    #[test]
    fn a_ghost_shows_the_frames_own_colors() {
        let mut s = roll();
        s.set_onion(skin());
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 0), [0, 200, 0, 128], "the frame before, its own green at the set opacity");
        assert_eq!(at(&px, 8, 3, 0), [0, 200, 0, 128], "the frame after, likewise");
        assert_eq!(at(&px, 8, 2, 0), [0, 200, 0, 255], "the active frame is untouched");
        assert_eq!(at(&px, 8, 0, 0), [0, 0, 0, 0], "two frames away is out of range");
    }

    #[test]
    fn tint_pulls_each_side_toward_its_color() {
        let mut s = roll();
        s.set_onion(OnionSkin { tint: true, ..skin() });
        let px = s.display_bytes(true, false, false);
        let (before, after) = (at(&px, 8, 1, 0), at(&px, 8, 3, 0));
        assert!(before[0] > before[2], "before leans red: {before:?}");
        assert!(after[2] > after[0], "after leans blue: {after:?}");
        assert!(before[1] > 100 && after[1] > 100, "and the green of the frame is still there");
    }

    #[test]
    fn range_reaches_further_and_fades_with_distance() {
        let mut s = roll();
        s.set_onion(OnionSkin { prev: 2, next: 3, opacity: 240, ..skin() });
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 0)[3], 240);
        assert_eq!(at(&px, 8, 0, 0)[3], 120, "two away: half");
        assert_eq!(at(&px, 8, 3, 0)[3], 240);
        assert_eq!(at(&px, 8, 4, 0)[3], 120);
        assert_eq!(at(&px, 8, 5, 0)[3], 80, "three away: a third");
        s.set_onion(OnionSkin { prev: 0, next: 1, ..skin() });
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 0), [0, 0, 0, 0], "a side set to 0 is off");
        assert_ne!(at(&px, 8, 3, 0), [0, 0, 0, 0]);
    }

    #[test]
    fn a_short_roll_ghosts_each_frame_once() {
        let mut s = roll();
        s.run_script("RemoveFrame(5); RemoveFrame(4); RemoveFrame(3)").unwrap(); // frames 0, 1, 2
        s.run_script("SetActiveFrame(0)").unwrap();
        s.set_onion(OnionSkin { prev: 3, next: 3, ..skin() });
        // Before: 2, 1. After: 1, 2. Each kept once, on the side that is nearer (before on a tie).
        assert_eq!(s.onion_ghost_frames(), vec![(2, false, 1), (1, true, 1)]);
        s.run_script("SetFramesHidden(1, 1)").unwrap();
        assert_eq!(s.onion_ghost_frames(), vec![(2, false, 1)], "a hidden frame is stepped over");
    }

    #[test]
    fn behind_is_hidden_by_paint_and_in_front_is_not() {
        let mut s = roll();
        // Paint the active frame over where the frame before has its pixel.
        s.settings.primary = Rgba8::new(255, 255, 255, 255);
        s.tap(1, 0);
        s.set_onion(skin());
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 0), [255, 255, 255, 255], "behind: the frame's own paint covers the ghost");
        s.set_onion(OnionSkin { front: true, ..skin() });
        let px = s.display_bytes(true, false, false);
        let c = at(&px, 8, 1, 0);
        assert!(c[1] > c[0] && c[3] == 255, "in front: the green ghost shows over the white paint: {c:?}");
    }

    #[test]
    fn layer_scope_ghosts_one_layer_beneath_the_active_one() {
        // Two frames, each a filled background layer and a figure layer above it.
        let mut s = Session::new(8, 8);
        s.run_script("SetPrimaryColor(#202020ff); SelectTool(Bucket); Tap(0,0)").unwrap();
        s.run_script("AddLayer(); SetPrimaryColor(#00c800ff); SelectTool(Pencil); Tap(1,1)").unwrap();
        s.run_script("DuplicateFrame(0)").unwrap();
        // On the second frame the figure moves: erase (1,1), draw (5,5).
        s.run_script("SelectTool(Eraser); Tap(1,1); SelectTool(Pencil); Tap(5,5)").unwrap();
        s.set_onion(OnionSkin { next: 0, ..skin() });
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 1), [32, 32, 32, 255], "frame scope: the background covers every ghost");
        s.set_onion(OnionSkin { next: 0, layer_only: true, ..skin() });
        let px = s.display_bytes(true, false, false);
        let c = at(&px, 8, 1, 1);
        assert!(c[1] > 100 && c[3] == 255, "layer scope: the figure's ghost lies over the background: {c:?}");
        assert_eq!(at(&px, 8, 3, 3), [32, 32, 32, 255], "and the neighbor's background is not ghosted");
        assert_eq!(at(&px, 8, 5, 5), [0, 200, 0, 255], "the active layer's own paint is on top");
        // With the background active, its neighbor is what is ghosted: under it, so unseen.
        s.run_script("SetActiveLayer(0)").unwrap();
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 1), [32, 32, 32, 255]);
    }

    #[test]
    fn the_ghosts_follow_an_edit_of_a_neighbor() {
        // The cache must not outlive what it was made from.
        let mut s = roll();
        s.set_onion(skin());
        let before = s.display_bytes(true, false, false);
        assert_eq!(s.display_bytes(true, false, false), before, "a second fetch is the same picture");
        s.run_script("SetActiveFrame(1)").unwrap();
        s.tap(1, 4);
        s.run_script("SetActiveFrame(2)").unwrap();
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 8, 1, 4), [0, 200, 0, 128], "the new pixel of the frame before is ghosted");
        s.set_onion(OnionSkin { opacity: 64, ..skin() });
        assert_eq!(at(&s.display_bytes(true, false, false), 8, 1, 4)[3], 64, "and a setting change redraws");
    }

    #[test]
    fn onion_never_touches_the_document_or_its_exports() {
        let mut s = roll();
        let doc = s.doc.content_hash();
        let frame = s.composite_frame_bytes(2);
        s.set_onion(OnionSkin { prev: 3, next: 3, front: true, ..skin() });
        let _ = s.display_bytes(true, false, false);
        assert_eq!(s.doc.content_hash(), doc);
        assert_eq!(s.composite_frame_bytes(2), frame);
        assert_eq!(s.display_bytes(false, false, false), frame, "onion off: the display is the frame");
    }

    #[test]
    fn flip_shows_the_neighbor_alone() {
        let mut s = roll();
        assert_eq!(s.flip_bytes(false, false), s.composite_frame_bytes(1));
        assert_eq!(s.flip_bytes(true, false), s.composite_frame_bytes(3));
        s.run_script("SetFramesHidden(1, 1)").unwrap();
        assert_eq!(s.flip_bytes(false, false), s.composite_frame_bytes(0), "hidden frames are stepped over");
        s.run_script("SetOverscanView(1)").unwrap();
        assert_eq!(s.flip_bytes(false, false).len(), s.display_bytes(false, false, false).len());
        let mut one = Session::new(4, 4);
        one.tap(0, 0);
        assert_eq!(one.flip_bytes(false, false), one.display_bytes(false, false, false), "one frame: itself");
    }
}
