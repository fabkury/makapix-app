//! The History list's details (ADR 0069): a step says how its operation was used, as a list
//! of `kind:value` parts after its name and frame in `history_json`. Driven through the DSL,
//! as the shell drives the engine.

use makapix_engine::Session;

fn run(src: &str) -> Session {
    let mut s = Session::new(16, 16);
    s.run_script(src).expect("script ok");
    s
}

/// The steps of `history_json`, each as it is written: `"flip",1,["k:h"]`.
fn steps(s: &Session) -> Vec<String> {
    let j = s.history_json();
    let body = j.split("\"steps\":[").nth(1).unwrap().strip_suffix("]}").unwrap();
    if body.is_empty() {
        return Vec::new();
    }
    let body = body.strip_prefix('[').unwrap().strip_suffix(']').unwrap();
    // Steps are separated by `],[`; a detail list closes with `]]`, so cut after either.
    let mut out = Vec::new();
    for raw in body.split("],[") {
        out.push(raw.trim_end_matches(']').to_string() + if raw.contains('[') { "]" } else { "" });
    }
    out
}

/// The newest step.
fn last(s: &Session) -> String {
    steps(s).pop().expect("a step")
}

const DOT: &str = "SetPrimaryColor(#FF0000FF); SetBrushSize(1); SelectTool(Pencil); Stroke([(2,2),(9,4)])";

const RED_1PX: &str = "[\"c:#FF0000FF\",\"px:1\"]";

#[test]
fn a_stroke_says_its_color_and_size() {
    assert_eq!(last(&run(DOT)), format!("\"pencil\",1,{RED_1PX}"));
    let s = run("SetPrimaryColor(#00FF00FF); SetBrushSize(5); SetBrushShape(Square); SelectTool(Brush); Stroke([(2,2),(9,4)])");
    assert_eq!(last(&s), "\"brush\",1,[\"c:#00FF00FF\",\"px:5\",\"k:square\"]");
}

/// Intensity is the point of the Airbrush, so it always shows; the Eraser's shows only off
/// its default, with its Frame scope.
#[test]
fn intensity_shows_where_it_matters() {
    let s = run("SetPrimaryColor(#FF0000FF); SetBrushSize(3); SetIntensity(120); SelectTool(Airbrush); Stroke([(2,2),(9,4)])");
    assert_eq!(last(&s), "\"airbrush\",1,[\"c:#FF0000FF\",\"px:3\",\"kv:intensity,120\"]");
    let s = run(&format!("{DOT}; SetBrushSize(4); SelectTool(Eraser); Stroke([(2,2),(9,4)])"));
    assert_eq!(last(&s), "\"eraser\",1,[\"px:4\"]");
    let s = run(&format!(
        "{DOT}; SetBrushSize(4); SetEraseIntensity(100); SetEraseScope(Frame); SelectTool(Eraser); Stroke([(2,2),(9,4)])"
    ));
    assert_eq!(last(&s), "\"eraser\",1,[\"px:4\",\"kv:intensity,100\",\"k:frame\"]");
}

#[test]
fn a_fill_says_its_color_and_the_options_off_their_default() {
    let s = run("SetPrimaryColor(#0000FFFF); SelectTool(Bucket); Tap(3,3)");
    assert_eq!(last(&s), "\"bucket\",1,[\"c:#0000FFFF\"]");
    let s = run(&format!("{DOT}; SetPrimaryColor(#0000FFFF); SetThreshold(12); SetContiguous(false); SelectTool(Bucket); Tap(3,3)"));
    assert_eq!(last(&s), "\"bucket\",1,[\"c:#0000FFFF\",\"kv:threshold,12\",\"k:not_contiguous\"]");
}

#[test]
fn a_figure_says_filled_or_its_line_width() {
    let fig = "SetPrimaryColor(#FF0000FF); SelectTool(Rectangle); ShapeSet(2,2,9,9); ShapeCommit()";
    assert_eq!(last(&run(&format!("SetShapeFill(true); {fig}"))), "\"rectangle\",1,[\"c:#FF0000FF\",\"k:fill\"]");
    assert_eq!(
        last(&run(&format!("SetShapeFill(false); SetLineWidth(2); {fig}"))),
        "\"rectangle\",1,[\"c:#FF0000FF\",\"px:2\"]"
    );
}

/// The stroke keeps the settings it was made with: a change after it does not rewrite it.
#[test]
fn a_later_setting_does_not_change_an_older_step() {
    let s = run(&format!("{DOT}; SetPrimaryColor(#00FF00FF); SetBrushSize(7); Stroke([(1,9),(9,9)])"));
    let all = steps(&s);
    assert_eq!(all[0], format!("\"pencil\",1,{RED_1PX}"));
    assert_eq!(all[1], "\"pencil\",1,[\"c:#00FF00FF\",\"px:7\"]");
}

#[test]
fn flip_says_its_axis_and_scope() {
    assert_eq!(last(&run(&format!("{DOT}; FlipH()"))), "\"flip\",1,[\"k:h\"]");
    assert_eq!(last(&run(&format!("{DOT}; FlipFrameV()"))), "\"flip\",0,[\"k:v\",\"k:frame\"]");
}

#[test]
fn rotate_says_its_angle_whichever_way_it_was_made() {
    assert_eq!(last(&run(&format!("{DOT}; RotateLayer(1)"))), "\"rotate\",1,[\"deg:90\"]");
    assert_eq!(
        last(&run(&format!("{DOT}; RotateDraftBegin(); RotateDraftSetAngle(785); RotateDraftCommit()"))),
        "\"rotate\",1,[\"deg:45\"]"
    );
}

#[test]
fn a_canvas_size_change_says_both_sizes() {
    assert_eq!(last(&run(&format!("{DOT}; ResizeCanvas(32,24,1,1)"))), "\"canvas_size\",0,[\"size2:16x16,32x24\"]");
}

#[test]
fn several_frames_or_layers_at_once_are_counted() {
    let s = run(&format!("{DOT}; AddFrame(); AddFrame(); RemoveFrames(1-2)"));
    assert_eq!(last(&s), "\"delete_frame\",0,[\"frames:2\"]");
    assert_eq!(steps(&s)[1], "\"add_frame\",0", "one frame is not counted");
}

#[test]
fn layer_options_say_which_option() {
    let s = run(&format!("{DOT}; SetLayerOpacity(0,128); SetLayerVisible(0,false); RenameLayer(0, Sky, \"blue\")"));
    let all = steps(&s);
    assert_eq!(all[1], "\"layer_settings\",1,[\"k:opacity\",\"n:128\"]");
    assert_eq!(all[2], "\"layer_settings\",1,[\"k:hide\"]");
    assert_eq!(all[3], "\"layer_settings\",1,[\"k:rename\",\"text:Sky, \\\"blue\\\"\"]");
}

#[test]
fn selection_steps_say_what_they_did() {
    let s = run("SelectAll(); InvertSelection()");
    assert_eq!(steps(&s)[0], "\"select\",0,[\"k:all\"]");
    let s = run("SelectTool(SelectRect); PointerDown(2,2); PointerMove(8,8); PointerUp()");
    assert_eq!(last(&s), "\"select\",0,[\"k:rect\"]");
}

#[test]
fn color_commands_carry_their_colors() {
    let s = run(&format!("{DOT}; ReplaceColor(#FF0000FF, #00FF00FF, layer, 0)"));
    assert_eq!(last(&s), "\"replace_color\",1,[\"c2:#FF0000FF,#00FF00FF\"]");
}

/// The note is for the next stamp: that one takes it, and the stamp after it has none. A
/// verb between the note and the stamp (the shell may pause playback there) leaves it be.
#[test]
fn a_step_note_names_the_next_stamp_only() {
    let s = run("SetPrimaryColor(#FF0000FF); StepNote(Hi, you); MaskStamp(2,2,2,2,0F); MaskStamp(8,8,2,2,0F)");
    let all = steps(&s);
    assert_eq!(all[0], "\"text\",1,[\"c:#FF0000FF\",\"text:Hi, you\"]");
    assert_eq!(all[1], "\"text\",1,[\"c:#FF0000FF\"]");
    let s = run("SetPrimaryColor(#FF0000FF); StepNote(kept); SetBrushSize(2); MaskStamp(2,2,2,2,0F)");
    assert_eq!(last(&s), "\"text\",1,[\"c:#FF0000FF\",\"text:kept\"]", "a verb in between leaves the note");
}

/// A stroke keeps the detail it began with: the verb that settles it does not lend its own.
#[test]
fn a_settled_stroke_does_not_take_the_settling_verbs_detail() {
    let s = run("SetPrimaryColor(#FF0000FF); SetBrushSize(1); SelectTool(Pencil); PointerDown(2,2); PointerMove(9,2); FlipH()");
    let all = steps(&s);
    assert_eq!(all[0], format!("\"pencil\",1,{RED_1PX}"));
    assert_eq!(all[1], "\"flip\",1,[\"k:h\"]");
}

#[test]
fn a_repeated_step_keeps_its_detail() {
    let s = run(&format!("{DOT}; FlipV(); Repeat()"));
    let all = steps(&s);
    assert_eq!(all[2], all[1]);
    assert_eq!(all[2], "\"flip\",1,[\"k:v\"]");
}

#[test]
fn undo_and_redo_keep_the_details() {
    let mut s = run(&format!("{DOT}; FlipH(); RotateLayer(2)"));
    let before = s.history_json();
    s.run_script("UndoSteps(2)").unwrap();
    assert_eq!(steps(&s)[1], "\"flip\",1,[\"k:h\"]");
    s.run_script("RedoSteps(2)").unwrap();
    assert_eq!(s.history_json(), before);
}
