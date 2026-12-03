//! The Wrap tool (ADR 0057): with `SetWrapMode(h|v|both)` on, what a tool writes past a wrapping
//! edge of the canvas re-enters at the opposite edge. Honored by the strokes, the figures, the
//! Bucket, Outline, Blur, Move, paste, the Rotate and Resize drafts, and the Text stamp. The
//! retired `SetWrap(bool)` chip verb keeps its old meaning, Move only, so journals replay.

use makapix_engine::{Rgba8, Session};

fn run(src: &str) -> Session {
    let mut s = Session::empty();
    s.run_script(src).expect("script ok");
    s
}

const CLEAR: Rgba8 = Rgba8::TRANSPARENT;

/// Every non-transparent pixel of layer 0 in the window `x0..x1` by `y0..y1` (canvas
/// coordinates; the gutter is the part outside `0..w` by `0..h`).
fn painted_in(s: &Session, x0: i32, y0: i32, x1: i32, y1: i32) -> Vec<(i32, i32)> {
    let mut v = Vec::new();
    for y in y0..y1 {
        for x in x0..x1 {
            if s.pixel(0, 0, x, y) != CLEAR {
                v.push((x, y));
            }
        }
    }
    v
}

fn painted(s: &Session) -> Vec<(i32, i32)> {
    painted_in(s, -8, -8, 16, 16)
}

const PENCIL: &str = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\n";

#[test]
fn off_is_the_default_and_strokes_clip_at_the_edge() {
    let s = run(&format!("{PENCIL}Stroke(6,3, 9,3)"));
    assert_eq!(painted(&s), vec![(6, 3), (7, 3)]);
    assert!(s.state_json().contains("\"wrap\":\"off\""));
}

#[test]
fn pencil_wraps_only_on_the_axes_the_mode_names() {
    let h = run(&format!("{PENCIL}SetWrapMode(h)\nStroke(6,3, 9,3)"));
    assert_eq!(painted(&h), vec![(0, 3), (1, 3), (6, 3), (7, 3)]);
    assert!(h.state_json().contains("\"wrap\":\"h\""));
    // V alone does not wrap a stroke that leaves through the right edge...
    let v = run(&format!("{PENCIL}SetWrapMode(v)\nStroke(6,3, 9,3)"));
    assert_eq!(painted(&v), vec![(6, 3), (7, 3)]);
    // ...but wraps one that leaves through the bottom.
    let v = run(&format!("{PENCIL}SetWrapMode(v)\nStroke(3,6, 3,9)"));
    assert_eq!(painted(&v), vec![(3, 0), (3, 1), (3, 6), (3, 7)]);
    // Both: a diagonal out of the corner comes back in at the opposite corner.
    let b = run(&format!("{PENCIL}SetWrapMode(both)\nStroke(6,6, 9,9)"));
    assert_eq!(painted(&b), vec![(0, 0), (1, 1), (6, 6), (7, 7)]);
}

#[test]
fn pixel_perfect_pencil_wraps_and_still_drops_corners() {
    let s = run(&format!("{PENCIL}SetWrapMode(h); SetPixelPerfect(true)\nStroke(6,3, 8,3, 8,5)"));
    // The elbow at (8,3), folded to (0,3), is the dropped corner.
    assert_eq!(painted(&s), vec![(6, 3), (7, 3), (0, 4), (0, 5)]);
}

#[test]
fn brush_and_eraser_coats_wrap() {
    let brush = "NewDocument(8,8)\nSelectTool(Brush); SetPrimaryColor(#FF0000FF); SetBrushSize(1); SetAA(false)\n";
    let s = run(&format!("{brush}SetWrapMode(h)\nStroke(6,3, 9,3)"));
    assert_eq!(painted(&s), vec![(0, 3), (1, 3), (6, 3), (7, 3)]);
    // The eraser, started inside and dragged out the left edge, erases the far right.
    let s = run(&format!(
        "{brush}Stroke(0,3, 7,3)\nSelectTool(Eraser); SetBrushSize(1); SetWrapMode(h)\nStroke(1,3, -2,3)"
    ));
    assert_eq!(painted(&s), vec![(2, 3), (3, 3), (4, 3), (5, 3)]);
}

#[test]
fn a_wrapped_translucent_stroke_that_laps_itself_composites_once() {
    // A 20-pixel run on an 8-wide canvas covers every column more than twice; one coat means
    // one layer of paint, the same as a stroke that simply spans the row.
    let brush = "NewDocument(8,8)\nSelectTool(Brush); SetPrimaryColor(#FF000080); SetBrushSize(1); SetAA(false)\n";
    let lapped = run(&format!("{brush}SetWrapMode(h)\nStroke(0,3, 19,3)"));
    let plain = run(&format!("{brush}Stroke(0,3, 7,3)"));
    for x in 0..8 {
        assert_eq!(lapped.pixel(0, 0, x, 3), plain.pixel(0, 0, x, 3), "column {x}");
    }
}

#[test]
fn line_figure_wraps_and_overlap_composites_once() {
    let line = "NewDocument(8,8)\nSelectTool(Line); SetPrimaryColor(#FF000080); SetLineWidth(1); SetAA(false)\n";
    let s = run(&format!("{line}SetWrapMode(h)\nStroke(6,3, 9,3)"));
    assert_eq!(painted(&s), vec![(0, 3), (1, 3), (6, 3), (7, 3)]);
    let lapped = run(&format!("{line}SetWrapMode(h)\nStroke(0,3, 19,3)"));
    let plain = run(&format!("{line}Stroke(0,3, 7,3)"));
    for x in 0..8 {
        assert_eq!(lapped.pixel(0, 0, x, 3), plain.pixel(0, 0, x, 3), "column {x}");
    }
}

#[test]
fn bucket_flood_crosses_a_wrapping_edge() {
    // Walls at columns 2 and 5 split the canvas into three bands.
    let walls = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#000000FF)\nStroke(2,0, 2,7)\nStroke(5,0, 5,7)\n\
                 SelectTool(Bucket); SetPrimaryColor(#FF0000FF)\n";
    let red = Rgba8::new(255, 0, 0, 255);
    let off = run(&format!("{walls}Tap(0,0)"));
    assert_eq!(off.pixel(0, 0, 1, 4), red);
    assert_eq!(off.pixel(0, 0, 6, 4), CLEAR);
    let on = run(&format!("{walls}SetWrapMode(h)\nTap(0,0)"));
    assert_eq!(on.pixel(0, 0, 1, 4), red);
    assert_eq!(on.pixel(0, 0, 6, 4), red, "the left band and the right band are one region");
    assert_eq!(on.pixel(0, 0, 3, 4), CLEAR, "the middle band is still walled off");
    // V wrap does not join left and right.
    let v = run(&format!("{walls}SetWrapMode(v)\nTap(0,0)"));
    assert_eq!(v.pixel(0, 0, 6, 4), CLEAR);
}

#[test]
fn outline_continues_across_a_wrapping_edge() {
    let dot = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nTap(0,3)\nSetPrimaryColor(#000000FF)\n";
    let off = run(&format!("{dot}Outline(#000000FF, outside, square, 1)"));
    assert_eq!(off.pixel(0, 0, 7, 3), CLEAR);
    let on = run(&format!("{dot}SetWrapMode(h)\nOutline(#000000FF, outside, square, 1)"));
    assert_eq!(on.pixel(0, 0, 7, 3), Rgba8::new(0, 0, 0, 255));
    assert_eq!(on.pixel(0, 0, 1, 3), Rgba8::new(0, 0, 0, 255));
}

#[test]
fn move_wraps_per_axis() {
    let dot = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nTap(6,6)\nSelectTool(Move)\n";
    // H: x wraps, y leaves the canvas and is parked in the gutter.
    let h = run(&format!("{dot}SetWrapMode(h)\nMoveDraftBegin()\nMoveDraftMove(3,3)\nMoveDraftCommit()"));
    assert_eq!(painted(&h), vec![(1, 9)]);
    let b = run(&format!("{dot}SetWrapMode(both)\nMoveDraftBegin()\nMoveDraftMove(3,3)\nMoveDraftCommit()"));
    assert_eq!(painted(&b), vec![(1, 1)]);
    let off = run(&format!("{dot}MoveDraftBegin()\nMoveDraftMove(3,3)\nMoveDraftCommit()"));
    assert_eq!(painted(&off), vec![(9, 9)]);
}

#[test]
fn the_retired_chip_verb_still_wraps_move_only() {
    let dot = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nTap(6,6)\n";
    let s = run(&format!("{dot}SetWrap(true)\nStroke(6,3, 9,3)\nSelectTool(Move)\nMoveDraftBegin()\nMoveDraftMove(3,3)\nMoveDraftCommit()"));
    // The stroke clipped at the edge (no fold), then everything moved with both axes wrapping.
    assert_eq!(painted(&s), vec![(1, 1), (1, 6), (2, 6)]);
    assert!(s.state_json().contains("\"wrap\":\"off\""), "the chip verb is not the Wrap tool's mode");
    // SetWrapMode retires the chip flag: off means off.
    let s = run(&format!("{dot}SetWrap(true); SetWrapMode(off)\nSelectTool(Move)\nMoveDraftBegin()\nMoveDraftMove(3,3)\nMoveDraftCommit()"));
    assert_eq!(painted(&s), vec![(9, 9)]);
}

#[test]
fn paste_wraps_at_commit() {
    let src = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nStroke(0,0, 1,0)\n\
               SelectTool(SelectRect)\nStroke(0,0, 1,0)\nCopy()\nSelectAll()\nClearSelection()\nSelectNone()\n";
    let off = run(&format!("{src}PasteDraft()\nPasteMove(7,2)\nPasteCommit()"));
    let on = run(&format!("{src}SetWrapMode(h)\nPasteDraft()\nPasteMove(7,2)\nPasteCommit()"));
    // The same two pixels, shifted alike: one lands on the canvas, the other past the right
    // edge, parked without Wrap and folded to the left edge with it.
    let (a, b) = (painted(&off), painted(&on));
    assert_eq!(a.len(), 2);
    assert_eq!(b.len(), 2);
    assert!(a.iter().any(|&(x, _)| x >= 8), "without Wrap a pixel is parked: {a:?}");
    assert!(b.iter().all(|&(x, _)| (0..8).contains(&x)), "with Wrap both are on the canvas: {b:?}");
    let folded: Vec<(i32, i32)> = {
        let mut v: Vec<_> = a.iter().map(|&(x, y)| (x.rem_euclid(8), y)).collect();
        v.sort_by_key(|&(x, y)| (y, x));
        v
    };
    assert_eq!(b, folded);
}

#[test]
fn rotate_draft_folds_what_leaves_the_canvas() {
    // A full-width bar on an 8x4 canvas, turned a quarter and nudged down: it is 8 tall on a
    // 4-tall canvas, so half of it leaves through the top and bottom.
    let bar = "NewDocument(8,4)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nStroke(0,1, 7,1)\n";
    let turn = "RotateDraftBegin()\nRotateDraftSetAngle(1571)\nRotateDraftMove(0,3)\nRotateDraftCommit()";
    let off = run(&format!("{bar}{turn}"));
    let on = run(&format!("{bar}SetWrapMode(v)\n{turn}"));
    let on_canvas = |s: &Session| painted_in(s, 0, 0, 8, 4).len();
    let parked = |s: &Session| painted_in(s, -8, -4, 16, 8).len() - on_canvas(s);
    assert!(parked(&off) > 0, "without Wrap the overflow is parked");
    assert_eq!(parked(&on), 0, "with Wrap nothing is left outside the canvas");
    assert!(on_canvas(&on) > on_canvas(&off));
}

#[test]
fn scale_draft_folds_what_leaves_the_canvas() {
    let bar = "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nStroke(2,3, 5,3)\n";
    let grow = "ScaleDraftBegin()\nScaleDraftSet(3000,1000)\nScaleDraftCommit()";
    let off = run(&format!("{bar}{grow}"));
    let on = run(&format!("{bar}SetWrapMode(h)\n{grow}"));
    let parked = |s: &Session| painted(s).len() - painted_in(s, 0, 0, 8, 8).len();
    assert!(parked(&off) > 0);
    assert_eq!(parked(&on), 0);
    assert_eq!(painted_in(&on, 0, 0, 8, 8).len(), 8, "the 12-pixel bar covers the whole row");
}

#[test]
fn text_stamp_folds_and_laps_once() {
    let ink = "NewDocument(8,8)\nSetPrimaryColor(#FF000080)\n";
    // A 4x1 run of set bits stamped two pixels short of the right edge.
    let off = run(&format!("{ink}MaskStamp(6, 3, 4, 1, 0f)"));
    assert_eq!(painted(&off), vec![(6, 3), (7, 3), (8, 3), (9, 3)]);
    let on = run(&format!("{ink}SetWrapMode(h)\nMaskStamp(6, 3, 4, 1, 0f)"));
    assert_eq!(painted(&on), vec![(0, 3), (1, 3), (6, 3), (7, 3)]);
    assert_eq!(on.pixel(0, 0, 0, 3), on.pixel(0, 0, 6, 3));
}

#[test]
fn wrap_mode_is_undone_with_nothing_and_survives_undo() {
    // A setting, not an edit: Undo() takes back the stroke, the mode stays.
    let mut s = run(&format!("{PENCIL}SetWrapMode(both)\nStroke(6,3, 9,3)"));
    s.run_script("Undo()").unwrap();
    assert!(painted(&s).is_empty());
    assert!(s.state_json().contains("\"wrap\":\"both\""));
    s.run_script("Redo()").unwrap();
    assert_eq!(painted(&s), vec![(0, 3), (1, 3), (6, 3), (7, 3)]);
}

#[test]
fn bad_mode_is_a_parse_error() {
    assert!(Session::empty().run_script("SetWrapMode(sideways)").is_err());
}

#[test]
fn blur_reads_across_a_wrapping_edge() {
    // A red column at the left edge; the Blur is dabbed at the right edge. Without Wrap the
    // edge pixel repeats, so the empty right side stays empty. With Wrap the kernel sees the
    // red column next door and bleeds it in.
    let col = "NewDocument(32,8)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nStroke(0,0, 0,7)\n\
               SelectTool(Blur); SetBrushSize(1); SetIntensity(128)\n";
    let off = run(&format!("{col}Tap(31,3)"));
    assert_eq!(off.pixel(0, 0, 31, 3), CLEAR);
    let on = run(&format!("{col}SetWrapMode(h)\nTap(31,3)"));
    let p = on.pixel(0, 0, 31, 3);
    assert!(p.a > 0 && p.r == 255, "red bled across the seam: {p:?}");
    let v = run(&format!("{col}SetWrapMode(v)\nTap(31,3)"));
    assert_eq!(v.pixel(0, 0, 31, 3), CLEAR);
}
