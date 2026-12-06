//! The History list (ADR 0063): every history record carries the name of what made it, the
//! list is exported oldest to newest with the applied count, and `UndoSteps` / `RedoSteps`
//! jump exactly as that many `Undo()` / `Redo()` would. Driven through the DSL, as the shell
//! drives the engine.

use makapix_engine::history::Op;
use makapix_engine::Session;

fn run(src: &str) -> Session {
    let mut s = Session::new(16, 16);
    s.run_script(src).expect("script ok");
    s
}

/// `(pos, [(code, frame)])` parsed back from `history_json`.
fn list(s: &Session) -> (usize, Vec<(String, usize)>) {
    let j = s.history_json();
    let pos: usize = j.split("\"pos\":").nth(1).unwrap().split(',').next().unwrap().parse().unwrap();
    let body = j.split("\"steps\":[").nth(1).unwrap().trim_end_matches("]}");
    let mut steps = Vec::new();
    for item in body.split("],[") {
        let item = item.trim_matches(|c| c == '[' || c == ']');
        if item.is_empty() {
            continue;
        }
        // A step may carry a third element, its detail (ADR 0069; tests/history_detail.rs).
        let mut fields = item.splitn(3, ',');
        let (code, frame) = (fields.next().unwrap(), fields.next().unwrap());
        steps.push((code.trim_matches('"').to_string(), frame.parse().unwrap()));
    }
    (pos, steps)
}

fn codes(s: &Session) -> Vec<String> {
    list(s).1.into_iter().map(|(c, _)| c).collect()
}

const DRAW: &str = "SetPrimaryColor(#FF0000FF); SetBrushSize(1)";

#[test]
fn an_empty_history_is_an_empty_list() {
    let s = Session::new(8, 8);
    assert_eq!(s.history_json(), "{\"pos\":0,\"steps\":[]}");
}

#[test]
fn op_codes_are_unique_and_lowercase() {
    let mut seen = std::collections::HashSet::new();
    for op in Op::ALL {
        let c = op.code();
        assert!(seen.insert(c), "duplicate code {c}");
        assert!(c.chars().all(|ch| ch.is_ascii_lowercase() || ch == '_'), "bad code {c}");
    }
}

#[test]
fn strokes_are_named_after_their_tool() {
    let s = run(&format!(
        "{DRAW}
         SelectTool(Pencil); Stroke([(1,1),(4,1)])
         SelectTool(Brush); Stroke([(1,3),(4,3)])
         SelectTool(Airbrush); SetIntensity(255); Stroke([(1,5),(6,5)])
         SelectTool(Eraser); Stroke([(1,1),(2,1)])
         SelectTool(Bucket); Tap(10,10)
         SetPrimaryColor(#0000FFFF); SelectTool(Line); Stroke([(0,8),(6,8)])
         SelectTool(Rectangle); Stroke([(8,1),(12,4)])
         SelectTool(SelectRect); Stroke([(2,2),(5,5)])"
    ));
    assert_eq!(codes(&s), ["pencil", "brush", "airbrush", "eraser", "bucket", "line", "rectangle", "select"]);
    assert_eq!(list(&s).0, 8, "all applied");
}

#[test]
fn commands_are_named_by_group() {
    let s = run(&format!(
        "{DRAW}
         SelectTool(Pencil); Stroke([(1,1),(6,4)])
         FlipH()
         Rotate(1)
         Invert()
         SetHsvShift(40,0,0); ApplyHsvShift()
         SetLevels(0,1000,128); ApplyLevels()
         SetBrightnessContrast(30,1.0); ApplyBrightnessContrast()
         AddLayer()
         SetLayerOpacity(1,128)
         DuplicateLayer(0)
         ReorderLayer(0,1)
         MergeDown(1)
         RemoveLayer(1)
         AddFrame()
         DuplicateFrame(0)
         ReorderFrame(0,1)
         SetFrameDuration(0,250)
         RemoveFrame(2)
         ResizeCanvas(20,20,center)
         CropCanvas(0,0,16,16)
         ScaleImage(32,32,false)
         SelectAll()
         ClearSelection()"
    ));
    assert_eq!(
        codes(&s),
        [
            "pencil",
            "flip",
            "rotate",
            "invert",
            "hsv",
            "levels",
            "brightness_contrast",
            "add_layer",
            "layer_settings",
            "duplicate_layer",
            "reorder_layers",
            "merge_layers",
            "delete_layer",
            "add_frame",
            "duplicate_frame",
            "reorder_frames",
            "frame_duration",
            "delete_frame",
            "canvas_size",
            "crop",
            "scale_image",
            "select",
            "clear",
        ]
    );
}

/// An edit keeps the name it began with: a stroke left open is committed by the next verb's
/// settle, and must still read as the stroke, not as that verb.
#[test]
fn a_stroke_settled_by_another_verb_keeps_its_name() {
    let s = run(&format!("{DRAW}; SelectTool(Brush); PointerDown(2,2); PointerMove(6,2); AddLayer()"));
    assert_eq!(codes(&s), ["brush", "add_layer"]);
}

/// A Stroke Draft commits when something else ends it; the step is still the tool's.
#[test]
fn a_stroke_draft_lands_as_its_tool() {
    let s = run(&format!(
        "{DRAW}; SelectTool(Brush); SetStrokeDraft(true); Stroke([(2,2),(6,2)]); Stroke([(2,4),(6,4)]); SetStrokeDraft(false)"
    ));
    assert_eq!(codes(&s), ["brush"], "one coat, one step, named after the tool");
}

#[test]
fn a_move_draft_commit_is_a_move() {
    let s = run(&format!(
        "{DRAW}; SelectTool(Pencil); Stroke([(1,1),(4,1)]); SelectTool(Move); MoveDraftBegin(); MoveDraftMove(3,3); MoveDraftCommit()"
    ));
    assert_eq!(codes(&s), ["pencil", "move"]);
}

/// A repeated or echoed step reads as what it did (user decision, ADR 0063).
#[test]
fn repeat_and_echo_read_as_the_operation() {
    let mut s = run(&format!("{DRAW}; SelectTool(Bucket); Tap(3,3); AddLayer(); SetPrimaryColor(#00FF00FF)"));
    s.run_script("Repeat()").unwrap();
    assert_eq!(codes(&s), ["bucket", "add_layer", "bucket"]);
    s.run_script("AddFrame(); Echo(0,layer)").unwrap();
    assert_eq!(codes(&s), ["bucket", "add_layer", "bucket", "add_frame", "bucket"]);
    // An Echo across frames is one document-wide step, still named after the operation.
    s.run_script("SetPrimaryColor(#0000FFFF); SelectTool(Bucket); Tap(3,3); Echo(0,layer,all)").unwrap();
    assert_eq!(codes(&s).last().map(String::as_str), Some("bucket"));
}

#[test]
fn steps_carry_the_frame_they_touched() {
    let s = run(&format!(
        "{DRAW}; SelectTool(Pencil); Stroke([(1,1),(4,1)]); AddFrame(); Stroke([(1,3),(4,3)]); SetActiveFrame(0); Stroke([(1,5),(4,5)])"
    ));
    let (_, steps) = list(&s);
    let frames: Vec<usize> = steps.iter().map(|(_, f)| *f).collect();
    assert_eq!(frames, [1, 0, 2, 1], "a frame-collection change names no frame");
}

#[test]
fn the_list_keeps_undone_steps_after_the_position() {
    let mut s = run(&format!(
        "{DRAW}; SelectTool(Pencil); Stroke([(1,1),(4,1)]); SelectTool(Brush); Stroke([(1,3),(4,3)]); FlipH()"
    ));
    s.run_script("Undo(); Undo()").unwrap();
    let (pos, steps) = list(&s);
    assert_eq!(pos, 1);
    let names: Vec<&str> = steps.iter().map(|(c, _)| c.as_str()).collect();
    assert_eq!(names, ["pencil", "brush", "flip"], "oldest to newest across the whole timeline");
}

fn busy() -> Session {
    run(&format!(
        "{DRAW}
         SelectTool(Pencil); Stroke([(1,1),(4,1)])
         SelectTool(Brush); Stroke([(1,3),(4,3)])
         AddLayer(); Stroke([(1,5),(9,5)])
         AddFrame(); Stroke([(3,3),(3,9)])
         FlipH()
         SelectTool(SelectRect); Stroke([(2,2),(5,5)])
         ResizeCanvas(24,24,center)"
    ))
}

/// `UndoSteps(n)` is exactly n `Undo()`: same document, same selection, same list.
#[test]
fn undo_steps_equals_that_many_undos() {
    for n in 0..=9 {
        let mut a = busy();
        let mut b = busy();
        a.run_script(&format!("UndoSteps({n})")).unwrap();
        for _ in 0..n {
            b.run_script("Undo()").unwrap();
        }
        assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "document after {n}");
        assert_eq!(a.doc.selection, b.doc.selection, "selection after {n}");
        assert_eq!(a.history_json(), b.history_json(), "list after {n}");
        assert_eq!(a.size(), b.size(), "canvas after {n}");
    }
}

#[test]
fn redo_steps_equals_that_many_redos_and_round_trips() {
    let full = busy();
    let total = list(&full).1.len();
    for n in 0..=total + 2 {
        let mut a = busy();
        let mut b = busy();
        a.run_script(&format!("UndoSteps({total}); RedoSteps({n})")).unwrap();
        b.run_script(&format!("UndoSteps({total})")).unwrap();
        for _ in 0..n {
            b.run_script("Redo()").unwrap();
        }
        assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "document after {n}");
        assert_eq!(a.history_json(), b.history_json(), "list after {n}");
    }
    let mut back = busy();
    back.run_script(&format!("UndoSteps({total}); RedoSteps({total})")).unwrap();
    assert_eq!(back.doc.content_hash(), full.doc.content_hash(), "all the way back and forth");
    assert_eq!(back.history_json(), full.history_json());
}

#[test]
fn a_jump_past_either_end_stops_there() {
    let mut s = busy();
    let total = list(&s).1.len();
    s.run_script("UndoSteps(9999)").unwrap();
    assert_eq!(list(&s).0, 0);
    s.run_script("RedoSteps(9999)").unwrap();
    assert_eq!(list(&s).0, total);
}

/// A jump with a stroke still open settles it first, as `Undo()` does, so the open stroke is
/// the first step taken back.
#[test]
fn a_jump_settles_an_open_stroke_first() {
    let mut s = run(&format!("{DRAW}; SelectTool(Pencil); Stroke([(1,1),(4,1)]); PointerDown(2,6); PointerMove(8,6)"));
    s.run_script("UndoSteps(1)").unwrap();
    let (pos, steps) = list(&s);
    assert_eq!((pos, steps.len()), (1, 2), "the open stroke became a step and was undone");
}
