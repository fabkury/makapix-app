//! Scenario, property, and stress tests driven through the public DSL/Session API —
//! the same surface the Flutter shell uses (SPEC §22.3).

use makapix_engine::document::BlendMode;
use makapix_engine::io;
use makapix_engine::render;
use makapix_engine::util::SeededRng;
use makapix_engine::Rgba8;
use makapix_engine::Session;

fn run(src: &str) -> Session {
    let mut s = Session::empty();
    s.run_script(src).expect("script ok");
    s
}

#[test]
fn pencil_outline_shape_and_undo() {
    let s = run(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF)
        Stroke([(1,1),(4,1),(4,4),(1,4),(1,1)])
    "#,
    );
    assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::rgb(255, 0, 0));
    assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::rgb(255, 0, 0));
    assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT); // hollow interior
}

// A staircase drag (single-step moves) whose turns each produce a "corner double". Without
// pixel-perfect the corners (2,1) and (3,2) are painted; with it on they are dropped, leaving a
// clean 1px diagonal through (1,1),(2,2),(3,3).
const STAIRCASE: &str = "Stroke([(1,1),(2,1),(2,2),(3,2),(3,3)])";
const RED: Rgba8 = Rgba8 { r: 255, g: 0, b: 0, a: 255 };

#[test]
fn pencil_pixel_perfect_removes_corner() {
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF); SetBrushSize(1); SetPixelPerfect(true)
        {STAIRCASE}
    "#
    ));
    // Kept diagonal.
    assert_eq!(s.pixel(0, 0, 1, 1), RED);
    assert_eq!(s.pixel(0, 0, 2, 2), RED);
    assert_eq!(s.pixel(0, 0, 3, 3), RED);
    // Corner doubles removed.
    assert_eq!(s.pixel(0, 0, 2, 1), Rgba8::TRANSPARENT);
    assert_eq!(s.pixel(0, 0, 3, 2), Rgba8::TRANSPARENT);
}

#[test]
fn pencil_pixel_perfect_off_keeps_corner() {
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF); SetBrushSize(1); SetPixelPerfect(false)
        {STAIRCASE}
    "#
    ));
    // Every stepped pixel, corners included, is painted (today's behavior — regression guard).
    assert_eq!(s.pixel(0, 0, 2, 1), RED);
    assert_eq!(s.pixel(0, 0, 3, 2), RED);
}

// ---- AA (anti-aliased edges, ADR 0008) ----

#[test]
fn aa_brush_lays_a_full_core_and_a_fractional_rim() {
    let s = run(
        r#"
        NewDocument(24,24)
        SelectTool(Brush); SetPrimaryColor(#FF0000FF); SetBrushShape(Round); SetBrushSize(7); SetAA(true)
        Stroke([(12,12)])
    "#,
    );
    assert_eq!(s.pixel(0, 0, 12, 12), RED, "the dab core is fully opaque");
    // The rim carries partial alpha somewhere — that's the anti-aliasing.
    let mut partial = 0;
    for y in 0..24 {
        for x in 0..24 {
            let a = s.pixel(0, 0, x, y).a;
            if a > 0 && a < 255 {
                partial += 1;
            }
        }
    }
    assert!(partial > 0, "an AA dab must have fractional rim pixels");
}

#[test]
fn aa_stroke_is_drag_speed_independent() {
    // The same geometric path in 1 segment vs 4 segments must land identical pixels — coverage
    // max-combines, so over-stamping the rim never deepens it (ADR 0007 meets ADR 0008).
    let base = "NewDocument(24,24)\nSelectTool(Brush); SetPrimaryColor(#00AA55FF); SetBrushShape(Round); SetBrushSize(5); SetAA(true)";
    let fast = run(&format!("{base}\nStroke([(4,12),(20,12)])"));
    let slow = run(&format!("{base}\nStroke([(4,12),(8,12),(12,12),(16,12),(20,12)])"));
    assert_eq!(fast.hash_hex_active_layer(), slow.hash_hex_active_layer());
}

#[test]
fn aa_is_a_no_op_at_size_1_and_for_the_square_brush() {
    // ADR 0008's explicit no-list: a size-1 round brush and the Square brush stay hard.
    for setup in [
        "SetBrushShape(Round); SetBrushSize(1)",
        "SetBrushShape(Square); SetBrushSize(4)",
    ] {
        let base = format!("NewDocument(24,24)\nSelectTool(Brush); SetPrimaryColor(#FF0000FF); {setup}");
        let off = run(&format!("{base}; SetAA(false)\nStroke([(4,4),(16,10)])"));
        let on = run(&format!("{base}; SetAA(true)\nStroke([(4,4),(16,10)])"));
        assert_eq!(off.hash_hex_active_layer(), on.hash_hex_active_layer(), "{setup}");
    }
}

#[test]
fn aa_eraser_erases_a_full_core_and_a_fractional_rim() {
    let s = run(
        r#"
        NewDocument(24,24)
        SetPrimaryColor(#0000FFFF); SelectAll(); FillSelection(); SelectNone()
        SelectTool(Eraser); SetBrushShape(Round); SetBrushSize(7); SetAA(true)
        Stroke([(12,12)])
    "#,
    );
    assert_eq!(s.pixel(0, 0, 12, 12), Rgba8::TRANSPARENT, "the core erases fully");
    let mut partial = 0;
    for y in 0..24 {
        for x in 0..24 {
            let p = s.pixel(0, 0, x, y);
            if p.a > 0 && p.a < 255 {
                // A partially-erased rim pixel keeps its RGB.
                assert_eq!((p.r, p.g, p.b), (0, 0, 255), "rim keeps RGB at ({x},{y})");
                partial += 1;
            }
        }
    }
    assert!(partial > 0, "an AA erase must have fractional rim pixels");
}

#[test]
fn aa_hard_clips_at_the_selection_boundary() {
    // The 1-bit mask clips the AA gradient exactly at its edge (ADR 0008: selections stay
    // pixel-exact) — nothing lands outside, full coverage still lands inside.
    let s = run(
        r#"
        NewDocument(24,24)
        SelectTool(SelectRect); PointerDown(6,6); PointerMove(15,15); PointerUp()
        SelectTool(Brush); SetPrimaryColor(#FF0000FF); SetBrushShape(Round); SetBrushSize(7); SetAA(true)
        Stroke([(6,10),(15,10)])
    "#,
    );
    for y in 0..24 {
        for x in 0..24 {
            let inside = (6..=15).contains(&x) && (6..=15).contains(&y);
            if !inside {
                assert_eq!(s.pixel(0, 0, x, y), Rgba8::TRANSPARENT, "leaked outside the selection at ({x},{y})");
            }
        }
    }
    assert_eq!(s.pixel(0, 0, 10, 10), RED, "the stroke core inside the selection is full");
}

#[test]
fn aa_shapes_have_fractional_edges_and_round_trip() {
    // A rotated AA rectangle commits fractional edge pixels, and the document (off-palette rim
    // shades included) survives the .mkpx save/load byte-exactly.
    let mut s = run(
        r#"
        NewDocument(24,24)
        SelectTool(Rectangle); SetPrimaryColor(#FF0000FF); SetShapeFill(true); SetAA(true)
        ShapeSet(3,3,20,16); SetShapeRotation(300); ShapeCommit()
    "#,
    );
    let mut partial = 0;
    for y in 0..24 {
        for x in 0..24 {
            let a = s.pixel(0, 0, x, y).a;
            if a > 0 && a < 255 {
                partial += 1;
            }
        }
    }
    assert!(partial > 0, "an AA shape must have fractional edge pixels");
    let bytes = s.save_bytes();
    let mut back = Session::empty();
    back.load_bytes(&bytes).unwrap();
    assert_eq!(s.doc.content_hash(), back.doc.content_hash(), "AA pixels round-trip byte-exactly");
}

#[test]
fn aa_shape_preview_equals_its_commit() {
    // The live draft preview and the commit share tool::shape_cover_aa — assert it end-to-end:
    // every canvas pixel of the previewed display equals the committed display.
    let mut s = run(
        r#"
        NewDocument(24,24)
        SelectTool(Ellipse); SetPrimaryColor(#227799FF); SetShapeFill(false); SetLineWidth(2); SetAA(true)
        ShapeSet(3,3,20,16); SetShapeRotation(300)
    "#,
    );
    let preview = s.display_bytes(false, false, false);
    s.run_script("ShapeCommit()").unwrap();
    let committed = s.display_bytes(false, false, false);
    assert_eq!(preview, committed, "AA shape preview must equal its commit pixel-for-pixel");
}

#[test]
fn aa_frozen_at_stroke_start() {
    // ADR 0007 doctrine: a mid-stroke SetAA applies from the NEXT stroke — the live coat keeps
    // the ctx it froze at pointer_down.
    let base = "NewDocument(24,24)\nSelectTool(Brush); SetPrimaryColor(#FF0000FF); SetBrushShape(Round); SetBrushSize(5)";
    let mid = run(&format!(
        "{base}; SetAA(false)\nPointerDown(4,12)\nSetAA(true)\nPointerMove(20,12)\nPointerUp()"
    ));
    let off = run(&format!("{base}; SetAA(false)\nStroke([(4,12),(20,12)])"));
    assert_eq!(mid.hash_hex_active_layer(), off.hash_hex_active_layer(), "mid-stroke SetAA must not reroute the coat");
}

#[test]
fn pencil_pixel_perfect_restores_underlying() {
    // Pre-fill the corner pixel green, then draw the pixel-perfect staircase over it. The removed
    // corner must be restored to the underlying green, not punched out to transparent.
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#00FF00FF); SetBrushSize(1); SetPixelPerfect(false)
        Tap(2,1)
        SetPrimaryColor(#FF0000FF); SetPixelPerfect(true)
        {STAIRCASE}
    "#
    ));
    assert_eq!(s.pixel(0, 0, 2, 1), Rgba8::rgb(0, 255, 0));
    assert_eq!(s.pixel(0, 0, 2, 2), RED); // rest of the stroke still drawn
}

#[test]
fn pencil_pixel_perfect_only_at_size_1() {
    // Above 1px the filter is a no-op: the corner is still painted.
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF); SetBrushSize(2); SetPixelPerfect(true)
        {STAIRCASE}
    "#
    ));
    assert_eq!(s.pixel(0, 0, 2, 1), RED);
}

#[test]
fn pencil_pixel_perfect_undo_restores_blank() {
    // The whole pixel-perfect stroke is one undo record; undo returns the canvas to blank.
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF); SetBrushSize(1); SetPixelPerfect(true)
        {STAIRCASE}
        Undo()
    "#
    ));
    for (x, y) in [(1, 1), (2, 2), (3, 3), (2, 1), (3, 2)] {
        assert_eq!(s.pixel(0, 0, x, y), Rgba8::TRANSPARENT, "({x},{y}) should be blank after undo");
    }
}

// The same staircase drawn with the precision pen (off-finger reticle, Hold on): entering Hold
// stamps + commits (1,1), then ONE drag segment steps the reticle through (2,1)→(2,2)→(3,2)→(3,3).
const PEN_STAIRCASE: &str = "SetCursor(1,1); CursorPenDown(); CursorStrokeBegin(); \
    MoveCursor(1,0); MoveCursor(0,1); MoveCursor(1,0); MoveCursor(0,1); CursorStrokeEnd(); CursorPenUp()";

#[test]
fn pencil_pixel_perfect_applies_to_precision_pen_line() {
    // Perfect + Precision together: the pen-held reticle path runs the same corner-double filter
    // as a finger stroke (it used to be ignored on the pen path).
    let s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#FF0000FF); SetBrushSize(1); SetPixelPerfect(true)
        {PEN_STAIRCASE}
    "#
    ));
    // Kept diagonal.
    assert_eq!(s.pixel(0, 0, 1, 1), RED);
    assert_eq!(s.pixel(0, 0, 2, 2), RED);
    assert_eq!(s.pixel(0, 0, 3, 3), RED);
    // Corner doubles removed.
    assert_eq!(s.pixel(0, 0, 2, 1), Rgba8::TRANSPARENT);
    assert_eq!(s.pixel(0, 0, 3, 2), Rgba8::TRANSPARENT);
}

#[test]
fn pencil_pixel_perfect_pen_line_restores_underlying_and_undo_splits_dab_and_drag() {
    // A removed corner restores the pre-line pixel (green); the Hold dab and the drag segment
    // are SEPARATE undo steps — undo mid-Hold reverts the last drag, not everything.
    let mut s = run(&format!(
        r#"
        NewDocument(8,8)
        SelectTool(Pencil); SetPrimaryColor(#00FF00FF); SetBrushSize(1); SetPixelPerfect(false)
        Tap(2,1)
        SetPrimaryColor(#FF0000FF); SetPixelPerfect(true)
        {PEN_STAIRCASE}
    "#
    ));
    assert_eq!(s.pixel(0, 0, 2, 1), Rgba8::rgb(0, 255, 0));
    assert_eq!(s.pixel(0, 0, 2, 2), RED); // rest of the line still drawn
    assert!(s.doc.undo()); // undo the drag segment: the Hold dab at (1,1) survives
    assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
    assert_eq!(s.pixel(0, 0, 1, 1), RED);
    assert_eq!(s.pixel(0, 0, 2, 1), Rgba8::rgb(0, 255, 0)); // the earlier green dot is intact
    assert!(s.doc.undo()); // undo the Hold dab
    assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT);
}

#[test]
fn undo_redo_is_identity_over_random_script() {
    // Property: after N random edits, undo all then redo all returns the exact document.
    let mut rng = SeededRng::new(123);
    let mut s = Session::new(24, 24);
    let colors = ["#FF0000FF", "#00FF00FF", "#0000FFFF", "#FFFFFFFF"];
    let mut hashes = vec![s.doc.content_hash()];
    for _ in 0..40 {
        let c = colors[rng.below(colors.len() as u32) as usize];
        let x = rng.below(24) as i32;
        let y = rng.below(24) as i32;
        s.run_script(&format!("SelectTool(Pencil); SetPrimaryColor({}); Tap({},{})", c, x, y))
            .unwrap();
        hashes.push(s.doc.content_hash());
    }
    let final_hash = s.doc.content_hash();
    // undo everything
    while s.doc.undo() {}
    assert_eq!(s.doc.content_hash(), hashes[0]);
    // redo everything
    while s.doc.redo() {}
    assert_eq!(s.doc.content_hash(), final_hash);
}

#[test]
fn save_load_roundtrip_many_frames() {
    let mut s = Session::new(64, 64);
    for i in 0..50 {
        s.run_script(&format!("SetPrimaryColor(#10{:02X}30FF); SelectTool(Bucket); Tap(1,1)", i % 256))
            .unwrap();
        s.add_frame();
    }
    let bytes = s.save_bytes();
    let mut s2 = Session::empty();
    s2.load_bytes(&bytes).unwrap();
    assert_eq!(s2.doc.content_hash(), s.doc.content_hash());
    assert_eq!(s2.doc.frames.len(), 51);
}

#[test]
fn selection_invert_twice_is_identity() {
    let mut s = Session::new(16, 16);
    s.run_script("SelectTool(SelectRect); Stroke([(2,2),(8,8)])").unwrap();
    let before = s.bounds_of_selection();
    s.invert_selection();
    s.invert_selection();
    assert_eq!(s.bounds_of_selection(), before);
}

#[test]
fn copy_paste_in_place_is_noop() {
    let mut s = Session::new(20, 20);
    s.run_script(
        r#"
        SelectTool(Pencil); SetPrimaryColor(#ABCDEFFF)
        Stroke([(3,3),(9,3),(9,9)])
        SelectAll(); Copy()
    "#,
    )
    .unwrap();
    let h = s.doc.content_hash();
    s.paste();
    assert_eq!(s.doc.content_hash(), h, "paste in place over identical pixels is a no-op");
}

#[test]
fn cross_frame_layer_duplicate() {
    let mut s = Session::new(16, 16);
    s.run_script(
        r#"
        SelectTool(Bucket); SetPrimaryColor(#225588FF); Tap(0,0)
        AddFrame(); AddFrame(); AddFrame()
        SetActiveFrame(0)
        DuplicateLayerToFrames(1, 2, 3)
    "#,
    )
    .unwrap();
    // frames 1..3 should each now have 2 layers, the second matching frame 0's content
    for f in 1..4 {
        assert_eq!(s.doc.frames[f].layers.len(), 2);
        assert_eq!(s.pixel(f, 1, 5, 5), Rgba8::rgb(0x22, 0x55, 0x88));
    }
}

#[test]
fn per_frame_undo_cap_compaction() {
    // Exceed 128 edits on one frame; undo stack for that frame must cap at 128.
    let mut s = Session::new(16, 16);
    for i in 0..200 {
        let x = i % 16;
        let y = (i / 16) % 16;
        s.run_script(&format!("SetPrimaryColor(#FFFFFFFF); Tap({},{})", x, y)).unwrap();
    }
    let fid = s.doc.active_frame().id;
    assert!(s.doc.history.frame_depth(fid) <= 128, "depth={}", s.doc.history.frame_depth(fid));
}

#[test]
fn stress_hundreds_of_frames_tens_of_layers_no_crash() {
    // SPEC §23: create a large animation, draw on it, composite — must not crash and must
    // stay within a sane memory bound thanks to sparse tiles + COW.
    let mut s = Session::new(64, 64);
    let frames = 300;
    let layers_per_frame = 12;
    for f in 0..frames {
        if f > 0 {
            s.add_frame();
        }
        for l in 0..layers_per_frame {
            if l > 0 {
                s.add_layer();
            }
            // a small stroke per layer (sparse — only a few tiles touched)
            let x = (f * 7 + l * 3) % 60;
            let y = (f * 5 + l * 2) % 60;
            s.settings.primary = Rgba8::rgb((f % 256) as u8, (l * 20) as u8, 128);
            s.tool = makapix_engine::tool::ToolKind::Pencil;
            s.settings.brush_size = 2;
            s.stroke_path(&[(x as i32, y as i32), (x as i32 + 4, y as i32 + 4)]);
        }
    }
    assert_eq!(s.doc.frames.len(), frames);
    assert_eq!(s.doc.active_frame().layers.len(), layers_per_frame);

    // composite every frame — must not panic
    let mut total = 0u64;
    for f in &s.doc.frames {
        let flat = render::composite_frame(f, s.doc.canvas_rect());
        total += flat.to_rgba_bytes().len() as u64;
    }
    assert!(total > 0);

    // memory must stay reasonable (sparse): far below the 16 GiB dense worst case.
    let mb = s.doc.memory_bytes() / (1024 * 1024);
    println!("stress: {} frames x {} layers, resident ~{} MiB", frames, layers_per_frame, mb);
    assert!(mb < 512, "resident {} MiB exceeded budget", mb);

    // round-trip the whole thing
    let bytes = s.save_bytes();
    let mut s2 = Session::empty();
    s2.load_bytes(&bytes).unwrap();
    assert_eq!(s2.doc.content_hash(), s.doc.content_hash());
    println!("stress: .mkpx size {} KiB", bytes.len() / 1024);
}

#[test]
fn tiny_canvases_draw_resize_crop_roundtrip() {
    // The canvas minimum is 1×1: every 1..8 size must create, draw, composite, and round-trip.
    for (w, h) in [(1u16, 1u16), (1, 7), (5, 1), (3, 3), (2, 6)] {
        let s = run(&format!(
            "NewDocument({w},{h})\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nTap(0,0)"
        ));
        assert_eq!(s.doc.size, makapix_engine::geom::Size::new(w, h));
        assert_eq!(s.pixel(0, 0, 0, 0), RED);
        let flat = render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect());
        assert_eq!(flat.to_rgba_bytes().len(), w as usize * h as usize * 4);
        let bytes = s.save_bytes();
        let mut s2 = Session::empty();
        s2.load_bytes(&bytes).unwrap();
        assert_eq!(s2.doc.content_hash(), s.doc.content_hash());
    }

    // Resize below the old minimum, then back up: pixels shifted per anchor, no clamp to 8.
    let mut s = run("NewDocument(16,16)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nTap(0,0)");
    s.resize_canvas(1, 1, 0, 0);
    assert_eq!(s.doc.size, makapix_engine::geom::Size::new(1, 1));
    assert_eq!(s.pixel(0, 0, 0, 0), RED);
    s.resize_canvas(4, 4, 0, 0);
    assert_eq!(s.pixel(0, 0, 0, 0), RED);

    // NewDocument(0,0) clamps up to the 1×1 minimum, not 8×8.
    let s = run("NewDocument(0,0)");
    assert_eq!(s.doc.size, makapix_engine::geom::Size::new(1, 1));
}

// ---- FillNoise + mem probe (memory stress enablers) ----

#[test]
fn fill_noise_is_deterministic_dense_and_roundtrips() {
    let a = run("NewDocument(64,64)\nFillNoise(42)");
    let b = run("NewDocument(64,64)\nFillNoise(42)");
    let c = run("NewDocument(64,64)\nFillNoise(43)");
    assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "same seed => same content");
    assert_ne!(a.doc.content_hash(), c.doc.content_hash(), "different seed => different content");
    // Every canvas pixel non-transparent; the full canvas tile grid is materialized.
    for y in 0..64 {
        for x in 0..64 {
            assert_ne!(a.pixel(0, 0, x, y).a, 0, "({},{}) transparent", x, y);
        }
    }
    let r = makapix_engine::probe::mem_report(&a.doc, &[]);
    assert_eq!(r.doc_tiles, 4, "64x64 canvas = 2x2 tiles, all present");
    // Incompressible content must still round-trip .mkpx byte-exactly.
    let bytes = a.save_bytes();
    let mut back = Session::empty();
    back.load_bytes(&bytes).expect("load noise .mkpx");
    assert_eq!(back.doc.content_hash(), a.doc.content_hash(), "noise roundtrip");
}

#[test]
fn mem_report_sees_cow_sharing_and_history_retention() {
    let s = run("NewDocument(64,64)\nFillNoise(7)\nDuplicateFrame(0)");
    let r = makapix_engine::probe::mem_report(&s.doc, &[]);
    assert_eq!(r.doc_tiles, 8, "two frames x 4 present tiles (with multiplicity)");
    assert_eq!(r.doc_unique_tiles, 4, "duplicate frame shares tiles via Arc");
    assert_eq!(r.history_tiles, 0, "history references the same live tiles");

    // Diverge one tile on the duplicate: unique count grows by exactly one.
    let mut s = s;
    s.run_script("SetActiveFrame(1)\nSelectTool(Pencil)\nSetPrimaryColor(#00FF00FF)\nStroke([(1,1),(1,1)])")
        .unwrap();
    let r = makapix_engine::probe::mem_report(&s.doc, &[]);
    assert_eq!(r.doc_tiles, 8);
    assert_eq!(r.doc_unique_tiles, 5, "one tile COW-diverged");

    // Undo the noise fill entirely: the live doc empties but history retains the noise tiles.
    let s2 = run("NewDocument(64,64)\nFillNoise(9)\nUndo()");
    let r2 = makapix_engine::probe::mem_report(&s2.doc, &[]);
    assert_eq!(r2.doc_tiles, 0, "undo restored the empty layer");
    assert_eq!(r2.history_tiles, 4, "the noise generation is retained by the redo side");
    assert!(r2.total_bytes() >= 4 * 4096);
}

#[test]
fn history_table_retention_is_linear_not_quadratic() {
    // Before the Arc'd tile table (memlab M1), DocStructure records cloned every layer's
    // tile-slot table: building F frames retained 4608·F² bytes of tables (18.9 MB at F=64).
    // With COW tables the snapshots share the live tables until they diverge, so retention is
    // O(F) — a few table generations per frame, not F copies of the whole vector.
    let mut s = Session::empty();
    let mut script = String::from("NewDocument(256,256)\n");
    let frames = 64;
    for f in 0..frames {
        if f > 0 {
            script.push_str("AddFrame()\n");
        }
        script.push_str(&format!("FillNoise({})\n", f + 1));
    }
    s.run_script(&script).unwrap();
    let r = makapix_engine::probe::mem_report(&s.doc, &[]);
    let per_table = 576 * 8; // 24×24 storage slots × pointer size at 256×256
    let quadratic = per_table * frames * frames; // what the old code retained
    assert!(
        r.history_table_bytes <= 6 * frames * per_table,
        "history tables {} bytes — expected O(frames), old quadratic was {}",
        r.history_table_bytes,
        quadratic
    );
    // Sanity: the undo timeline still works end-to-end after the change (each frame produced
    // two records: AddFrame + FillNoise).
    for _ in 0..2 * frames {
        s.run_script("Undo()").unwrap();
    }
    assert_eq!(s.doc.frames.len(), 1, "undo chain rewinds the AddFrames");
}

#[test]
fn history_byte_budget_evicts_oldest_but_keeps_floor() {
    // 20 full-canvas noise repaints at 256x256: each Pixels record weighs ~528 KB (64 tiles x 2
    // sides). A 4 MiB budget holds ~7 of those, but the MIN_RECORDS floor (8) wins.
    let mut s = run("NewDocument(256,256)");
    s.doc.history.set_byte_budget(Some(4 * 1024 * 1024));
    for i in 0..20 {
        s.run_script(&format!("FillNoise({})", i + 1)).unwrap();
    }
    assert_eq!(s.doc.history.undo.len(), makapix_engine::history::MIN_RECORDS);
    // The surviving records still undo cleanly.
    for _ in 0..makapix_engine::history::MIN_RECORDS {
        assert!(s.doc.undo(), "records within the floor must undo");
    }
    assert!(!s.doc.undo(), "evicted records are gone");

    // A generous budget retains everything (count caps permitting).
    let mut s2 = run("NewDocument(256,256)");
    s2.doc.history.set_byte_budget(Some(64 * 1024 * 1024));
    for i in 0..20 {
        s2.run_script(&format!("FillNoise({})", i + 1)).unwrap();
    }
    assert_eq!(s2.doc.history.undo.len(), 20);
    assert!(s2.doc.history.retained_bytes() > 10 * 1024 * 1024);
}

/// What the history really keeps alive beyond the document: the pointer-deduped census.
fn history_held(s: &Session) -> usize {
    makapix_engine::probe::mem_report(&s.doc, &[]).history_tiles * 4096
}

/// ADR 0091: a verb that replaces a whole frame is billed for the pixels its step keeps. It was
/// billed 256 bytes per layer, so 128 whole-frame moves of a 10 MiB drawing held 1.3 GiB while
/// the history counted 0.6 MiB.
#[test]
fn whole_frame_steps_are_billed_for_the_pixels_they_keep() {
    const BUDGET: usize = 4 * 1024 * 1024;
    let verbs = [
        "MoveDraftBeginFrame(); MoveDraftMove(1,0); MoveDraftCommit()",
        "RotateFrame(1)",
        "ScaleFrame(900,900); FillNoise(3)",
        "InvertFrame()",
        "FlipFrameH()",
    ];
    for verb in verbs {
        let mut s = run("NewDocument(128,128); FillNoise(1); AddLayer(); FillNoise(2); ClearHistory()");
        s.doc.history.set_byte_budget(Some(BUDGET));
        for _ in 0..60 {
            s.run_script(verb).unwrap();
            let held = history_held(&s);
            assert!(held <= BUDGET, "{verb}: the history holds {held} bytes over a {BUDGET} budget");
            assert!(
                s.doc.history.retained_bytes() >= held,
                "{verb}: billed {} for {held} held",
                s.doc.history.retained_bytes()
            );
        }
        let depth = s.doc.history.undo.len();
        assert!(depth >= 8, "{verb}: only {depth} steps left");
        for _ in 0..depth {
            assert!(s.doc.undo(), "{verb}: every step kept must undo");
        }
        assert!(!s.doc.undo());
        for _ in 0..depth {
            assert!(s.doc.redo(), "{verb}: and redo");
        }
    }
}

/// The other side of that bill: a frame edit that replaces no pixels costs next to nothing, so a
/// long run of them still reaches the 128-step cap.
#[test]
fn frame_steps_that_keep_no_pixels_stay_cheap() {
    let mut s = run("NewDocument(256,256); FillNoise(1); ClearHistory()");
    s.doc.history.set_byte_budget(Some(1024 * 1024));
    for i in 0..200 {
        s.run_script(&format!("SetLayerOpacity(0,{})", 10 + i)).unwrap();
    }
    assert_eq!(s.doc.history.undo.len(), makapix_engine::history::PER_FRAME_CAP);
    assert!(s.doc.history.retained_bytes() < 256 * 1024);
}

/// ADR 0092: a whole-animation edit lets undo steps go before it starts when the document, the
/// history and its new pixels would not fit together; its own step is always there after.
#[test]
fn a_whole_animation_edit_makes_room_first() {
    const MB: usize = 1024 * 1024;
    let build = |peak: usize| {
        let mut s = run("NewDocument(128,128); FillNoise(1); AddFrame(); FillNoise(2); ClearHistory()");
        s.doc.history.set_rewrite_peak(Some(peak));
        s.run_script("FlipCanvasH(); FlipFramesV(0-1); RotateFrames(0-1,1); InvertFrames(0-1)").unwrap();
        s
    };
    assert_eq!(build(64 * MB).doc.history.undo.len(), 4, "room for all");
    let mut s = build(MB / 4);
    assert_eq!(s.doc.history.undo.len(), 1, "no room: each edit dropped the step before it");
    assert!(s.doc.undo());
    // A step that rewrites nothing keeps the ones before it.
    let mut s = build(MB / 4);
    s.run_script("SetAllDurations(50)").unwrap();
    assert_eq!(s.doc.history.undo.len(), 2);
}

/// ADR 0092: frames that share their pixels still share them after a whole-animation edit.
#[test]
fn held_frames_stay_shared_through_canvas_transforms() {
    let mut s = run("NewDocument(64,96); FillNoise(1)");
    for _ in 0..30 {
        s.run_script("DuplicateFrame(0)").unwrap();
    }
    let one = s.doc.unique_payload_bytes();
    for verb in ["FlipCanvasH()", "FlipFramesV(0-30)", "Rotate(1)", "CropCanvas(0,0,64,64)", "ResizeCanvas(96,96,1,1)", "ScaleImage(48,48)"] {
        s.run_script(verb).unwrap();
        assert!(s.doc.unique_payload_bytes() <= one * 2, "{verb} unshared them");
        let first = s.doc.frames[0].content_hash();
        assert!(s.doc.frames.iter().all(|f| f.content_hash() == first), "{verb}");
    }
}

fn art_cuts(s: &Session) -> u32 {
    let json = s.state_json();
    let at = json.find("\"art_cuts\":").unwrap() + 11;
    json[at..].chars().take_while(|c| c.is_ascii_digit()).collect::<String>().parse().unwrap()
}

/// ADR 0092: every edit that pushes painted pixels past the off-canvas area counts as a cut, and
/// one that keeps them all does not, up to the last pixel.
#[test]
fn edits_that_cut_art_off_say_so() {
    // 16x16 canvas, so the off-canvas area is 16 wide; a full layer may move by 16.
    let full = "NewDocument(16,16); FillNoise(1); ";
    let cases: [(&str, u32); 19] = [
        ("MoveDraftBegin(); MoveDraftMove(16,-16); MoveDraftCommit()", 0),
        ("MoveDraftBegin(); MoveDraftMove(17,0); MoveDraftCommit()", 1),
        ("MoveDraftBeginFrame(); MoveDraftMove(0,-17); MoveDraftCommit()", 1),
        ("SetWrapMode(both); MoveDraftBegin(); MoveDraftMove(17,0); MoveDraftCommit()", 0),
        ("NudgeLayers(16,0)", 0),
        ("NudgeLayers(17,0)", 1),
        ("SelectAll(); NudgeMove(17,0)", 1),
        ("SelectAll(); MoveDraftBegin(); MoveDraftMove(0,16); MoveDraftCommit()", 0),
        ("SelectAll(); MoveDraftBegin(); MoveDraftMove(0,17); MoveDraftCommit()", 1),
        ("SelectAll(); Copy(); PasteDraft(); PasteMove(16,16); PasteCommit()", 0),
        ("SelectAll(); Copy(); PasteDraft(); PasteMove(16,17); PasteCommit()", 1),
        ("ScaleLayer(3000,3000)", 0),
        ("ScaleLayer(4000,1000)", 1),
        ("RotateLayer(1); RotateFrame(1); RotateDraftBegin(); RotateDraftSetAngle(785); RotateDraftCommit()", 0),
        ("NudgeLayers(16,0); RotateFrames(0,1)", 0),
        ("ResizeCanvas(4,4,0,0)", 1), // 16 wide, but only 4 + 4 fit to the right
        ("ResizeCanvas(40,40,1,1)", 0),
        ("NudgeLayers(16,16); ScaleImage(32,32)", 0),
        ("FlipH(); Rotate(1); CropCanvas(0,0,8,8)", 0), // a crop cuts on purpose
    ];
    for (verbs, want) in cases {
        let mut s = run(&format!("{full}{verbs}"));
        assert_eq!(art_cuts(&s), want, "{verbs}");
        if want > 0 {
            assert!(s.doc.undo(), "{verbs}: and Undo brings it back");
        }
    }
    // Turning a wide canvas's parked art about the storage center takes it out at the top.
    let s = run("NewDocument(64,16); FillNoise(1); NudgeLayers(64,0); RotateFrames(0,1)");
    assert_eq!(art_cuts(&s), 1);
}

/// ADR 0092: 4096 on a side and 4 megapixels in all. Over the area nothing changes, and it says so.
#[test]
fn a_canvas_is_limited_by_side_and_by_area() {
    let mut s = run("NewDocument(4096,1024)");
    assert_eq!(s.size(), (4096, 1024));
    let before = s.doc.content_hash();
    for (n, verb) in ["NewDocument(4096,1025)", "ResizeCanvas(2049,2048,1,1)", "ScaleImage(4096,4096)"].iter().enumerate() {
        let seq = s.refusal_state().0;
        s.run_script(verb).unwrap();
        assert_eq!(s.refusal_state().0, seq + 1, "{verb} ({n})");
        assert!(s.refusal_state().1.unwrap().ends_with("is over the limit of 4194304 pixels"));
        assert_eq!(s.doc.content_hash(), before, "{verb}");
    }
    s.run_script("ResizeCanvas(2048,2048,1,1)").unwrap();
    assert_eq!(s.size(), (2048, 2048));
    // A side past its own limit still clamps, as it always has.
    s.run_script("NewDocument(9999,16)").unwrap();
    assert_eq!(s.size(), (4096, 16));
    // The largest storage there is, saved with a selection and loaded back.
    let back = makapix_engine::io::load_from_bytes(&makapix_engine::io::save_to_bytes(&s.doc)).unwrap();
    assert_eq!(back.size, s.doc.size);
}

/// ADR 0091: the eight-step floor may pass the byte budget only while the document and the
/// history fit the shared limit; past that the newest step alone is sure to stay.
#[test]
fn history_floor_yields_to_the_limit_shared_with_the_document() {
    const MB: usize = 1024 * 1024;
    // Eight frames of noise at 128x128: 512 KiB of pixels, all replaced by every flip.
    let build = |limit: usize| {
        let mut s = run("NewDocument(128,128); FillNoise(1)");
        for i in 2..=8 {
            s.run_script(&format!("AddFrame(); FillNoise({i})")).unwrap();
        }
        s.run_script("ClearHistory()").unwrap();
        s.doc.history.set_byte_budget(Some(MB / 4));
        s.doc.history.set_shared_limit(Some(limit));
        for _ in 0..12 {
            s.run_script("FlipCanvasH()").unwrap();
            let total = s.doc.budgeted_bytes() + s.doc.history.retained_bytes();
            assert!(total <= limit || s.doc.history.undo.len() == 1, "{total} over {limit}");
        }
        s
    };
    // Room for all: the floor of eight. Room for a few: as many as fit. No room: the last one.
    assert_eq!(build(64 * MB).doc.history.undo.len(), 8);
    let some = build(3 * MB).doc.history.undo.len();
    assert!((2..8).contains(&some), "{some} steps");
    let mut one = build(MB / 2);
    assert_eq!(one.doc.history.undo.len(), 1);
    let flipped = one.doc.frames[0].content_hash();
    assert!(one.doc.undo(), "the newest step always undoes");
    assert_ne!(one.doc.frames[0].content_hash(), flipped);
    assert!(!one.doc.undo());
    assert!(one.doc.redo());
    assert_eq!(one.doc.frames[0].content_hash(), flipped);
}

// ---- document memory budget (SPEC §8.2b, enforcement M3) ----

#[test]
fn mem_budget_rolls_back_pixel_edits_past_hard() {
    // 4 MiB hard budget = 16 full-noise 256x256 layers. Growing layer by layer, the fills that
    // would cross the cap are rolled back (layer stays empty), the session never exceeds it,
    // and refusals are counted for the shell.
    let mut s = run("NewDocument(256,256)\nSetMemBudget(3145728,4194304)\nFillNoise(1)");
    for i in 0..24 {
        s.run_script(&format!("AddLayer()\nFillNoise({})", i + 2)).unwrap();
    }
    let unique = s.doc.unique_payload_bytes();
    assert!(unique <= 4 * 1024 * 1024, "unique payload {} exceeds the hard budget", unique);
    let (refusals, last) = s.mem_refusal_state();
    assert!(refusals >= 9, "expected ~9 refused fills, got {}", refusals);
    assert!(last.unwrap().contains("memory budget"));
    assert!(s.state_json().contains("\"mem_soft_exceeded\":true"));
    // The layers refused their fill are still present (AddLayer is free) but empty.
    let last_layer = s.doc.frames[0].layers.last().unwrap();
    assert_eq!(last_layer.pixels.present_tiles(), 0);
    // Undo still rewinds the accepted fills cleanly.
    while s.doc.undo() {}
    assert_eq!(s.doc.unique_payload_bytes(), 0);
}

#[test]
fn mem_budget_rolls_back_structural_edits_past_hard() {
    // Two noise layers, then an artificially tiny budget: MergeDown would materialize a fresh
    // merged buffer over the cap, so the whole frame mutation is rolled back.
    let mut s = run("NewDocument(256,256)\nFillNoise(1)\nAddLayer()\nFillNoise(2)");
    assert_eq!(s.doc.frames[0].layers.len(), 2);
    s.run_script("SetMemBudget(65536,131072)").unwrap();
    s.run_script("MergeDown(1)").unwrap();
    assert_eq!(s.doc.frames[0].layers.len(), 2, "merge must be rolled back over budget");
    let (refusals, _) = s.mem_refusal_state();
    assert!(refusals >= 1);
}

#[test]
fn mem_budget_counts_tile_tables() {
    // Empty layers carry zero tile payload but a full ~4608 B tile-slot table each (the fatal
    // ~4 KiB allocator class). The budget counts those, so a many-empty-layers document is refused
    // on tables alone — invisible to a payload-only cap. [audit P-2/#7]
    let mut s = run("NewDocument(256,256)");
    let per_table = s.doc.live_table_bytes(); // one layer's table
    assert!(per_table > 0 && s.doc.unique_payload_bytes() == 0, "empty doc: tables>0, payload 0");
    // A budget only tables can breach: room for ~4 tables, refuse beyond.
    s.run_script(&format!("SetMemBudget({},{})", per_table * 3, per_table * 4)).unwrap();
    let before = s.mem_refusal_state().0;
    for _ in 0..20 {
        s.run_script("AddLayer()").unwrap();
    }
    assert!(s.mem_refusal_state().0 > before, "empty layers refused on the table budget alone");
    assert!(s.doc.frames[0].layers.len() <= 4, "capped near the table budget, layers={}", s.doc.frames[0].layers.len());
    assert_eq!(s.doc.unique_payload_bytes(), 0, "no tile payload was ever added");
    assert!(s.state_json().contains("\"mem_table_bytes\":"), "table bytes surfaced to the shell");
}

#[test]
fn mem_budget_refuses_over_budget_files_at_load() {
    // A 64-tile noise doc saves fine, then a session with a tiny budget refuses to load it
    // before materializing anything; the default budget loads it.
    let s = run("NewDocument(256,256)\nFillNoise(7)");
    let bytes = s.save_bytes();
    let mut tiny = Session::empty();
    tiny.run_script("SetMemBudget(65536,65536)").unwrap();
    assert!(
        matches!(tiny.load_bytes(&bytes), Err(io::IoError::OverBudget)),
        "a 64 KiB budget must refuse the file with the typed budget error"
    );
    let mut normal = Session::empty();
    normal.load_bytes(&bytes).unwrap();
    assert_eq!(normal.doc.content_hash(), s.doc.content_hash());
}

#[test]
fn tolerant_session_load_matches_strict_on_clean_files() {
    // Same document through both paths: no warnings, same content, and the session tail
    // (clipboard/draft/layer-group resets) ran for the tolerant twin too.
    let s = run("NewDocument(64,64)\nSelectTool(Pencil); SetPrimaryColor(#FF0000FF)\nStroke([(5,5),(20,20)])");
    let bytes = s.save_bytes();
    let mut t = run("NewDocument(16,16)\nAddLayer()\nSetMoveGroup(0,1)");
    let warnings = t.load_bytes_tolerant(&bytes).unwrap();
    assert!(warnings.is_empty(), "a clean file loads without warnings");
    assert_eq!(t.doc.content_hash(), s.doc.content_hash());
    assert!(t.move_group.is_empty(), "the Move group does not cross documents");
}

#[test]
fn blend_mode_roundtrips_through_mkpx_and_undo() {
    let mut s = run(
        "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#646464FF)\nStroke([(2,2)])\nAddLayer()\nSetPrimaryColor(#C8C8C8FF)\nStroke([(2,2)])\nSetLayerBlend(1, Multiply)",
    );
    let flat = render::composite_active(&s.doc);
    assert_eq!(flat.get(2, 2), Rgba8::rgb(78, 78, 78), "multiply of 200 over 100");
    // The mode survives the .mkpx round trip and keeps compositing identically.
    let bytes = s.save_bytes();
    let mut back = Session::empty();
    back.load_bytes(&bytes).unwrap();
    assert_eq!(back.doc.active_frame().layers[1].blend, BlendMode::Multiply);
    assert_eq!(render::composite_active(&back.doc).get(2, 2), Rgba8::rgb(78, 78, 78));
    // One undo on the live session reverts just the blend change.
    assert!(s.doc.undo());
    assert_eq!(s.doc.active_frame().layers[1].blend, BlendMode::Normal);
    assert_eq!(render::composite_active(&s.doc).get(2, 2), Rgba8::rgb(200, 200, 200));
}

#[test]
fn levels_end_to_end() {
    // A gray staircase through the DSL, a Levels bake, oracle'd pixels, one-step undo, and
    // byte determinism (two identical runs hash identically).
    const SCRIPT: &str = "NewDocument(8,8)\n\
        SelectTool(Pencil)\n\
        SetPrimaryColor(#000000FF); Stroke([(0,0)])\n\
        SetPrimaryColor(#404040FF); Stroke([(1,0)])\n\
        SetPrimaryColor(#808080FF); Stroke([(2,0)])\n\
        SetPrimaryColor(#C0C0C0FF); Stroke([(3,0)])\n\
        SetPrimaryColor(#FFFFFFFF); Stroke([(4,0)])\n\
        SelectTool(Levels); SetLevels(32, 2200, 224); ApplyLevels()";
    let mut s = run(SCRIPT);
    let lut = makapix_engine::color::levels_lut(32, 2200, 224);
    // Endpoints crushed/blown, midtones brightened per the γ = 2.2 curve.
    assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::rgb(0, 0, 0));
    assert_eq!(s.pixel(0, 0, 4, 0), Rgba8::rgb(255, 255, 255));
    for (x, v) in [(1usize, 0x40u8), (2, 0x80), (3, 0xC0)] {
        let want = lut[v as usize];
        assert_eq!(s.pixel(0, 0, x as i32, 0), Rgba8::rgb(want, want, want), "x={x}");
        assert!(want > v, "γ > 1 brightens the midtone at x={x}");
    }
    // Untouched pixels stay transparent (map_region skips a == 0).
    assert_eq!(s.pixel(0, 0, 5, 0), Rgba8::TRANSPARENT);
    // ONE undo reverts the whole bake.
    let baked = s.doc.content_hash();
    assert!(s.doc.undo());
    assert_eq!(s.pixel(0, 0, 2, 0), Rgba8::rgb(0x80, 0x80, 0x80));
    assert!(s.doc.redo());
    assert_eq!(s.doc.content_hash(), baked);
    // Determinism: an identical run produces the identical document.
    assert_eq!(run(SCRIPT).doc.content_hash(), baked);
}

#[test]
fn doc_structure_records_bill_retained_tiles() {
    // ADR 0031: a structural record is billed by the payload it pins — the tables and tiles of
    // the layers it replaced or removed — not just the 256 B/layer metadata floor. A frame-set
    // flip over painted frames retains every old tile; a reorder retains nothing.
    let mut s = run("NewDocument(64,64)\nFillNoise(1)\nDuplicateFrames(0)\nDuplicateFrames(0-1)");
    assert_eq!(s.doc.frames.len(), 4);
    // Give every frame its own tiles (the duplicates share until written).
    for i in 0..4 {
        s.run_script(&format!("SetActiveFrame({})\nFillNoise({})", i, i + 2)).unwrap();
    }
    let per_frame = s.doc.frames[0].layers[0].pixels.memory_bytes();
    assert!(per_frame >= 4 * 4096, "a 64x64 noise fill materializes four tiles");

    let before = s.doc.history.retained_bytes();
    s.run_script("FlipFramesH(0-3)").unwrap();
    let flip = s.doc.history.retained_bytes() - before;
    assert!(flip >= 4 * per_frame, "flip record pins four frames of old tiles: {} < {}", flip, 4 * per_frame);

    let before = s.doc.history.retained_bytes();
    s.run_script("ShiftFrames(0-1, 2)").unwrap();
    let shift = s.doc.history.retained_bytes() - before;
    assert!(shift < per_frame, "a reorder pins no tiles: {} >= {}", shift, per_frame);

    let before = s.doc.history.retained_bytes();
    s.run_script("RemoveFrames(0-1)").unwrap();
    let remove = s.doc.history.retained_bytes() - before;
    assert!(remove >= 2 * per_frame, "removal pins the removed frames' tiles: {} < {}", remove, 2 * per_frame);

    // The whole chain still undoes cleanly.
    for _ in 0..3 {
        assert!(s.doc.undo());
    }
    assert_eq!(s.doc.frames.len(), 4);
}

/// ADR 0032: the per-frame layer cap is 128, and reaching it is a refusal the shell can narrate
/// (`refusal_seq` / `last_refusal`), not a silent no-op. The document is untouched either way.
#[test]
fn layer_cap_refuses_with_a_reason() {
    use makapix_engine::document::MAX_LAYERS;
    assert_eq!(MAX_LAYERS, 128);
    let mut s = Session::new(8, 8);
    while s.doc.active_frame().layers.len() < MAX_LAYERS {
        s.add_layer();
    }
    let (seq, _) = s.refusal_state();
    let hash = s.doc.content_hash();
    let depth = s.doc.history.frame_depth(s.doc.active_frame().id);

    s.add_layer();
    assert_eq!(s.doc.active_frame().layers.len(), MAX_LAYERS);
    assert_eq!(s.refusal_state().0, seq + 1);
    assert!(s.refusal_state().1.unwrap().contains("128 layers"), "{:?}", s.refusal_state().1);

    s.run_script("AddLayerAt(3)").unwrap();
    assert_eq!(s.refusal_state().0, seq + 2);
    s.run_script("DuplicateLayer(0)").unwrap();
    assert_eq!(s.refusal_state().0, seq + 3);
    assert!(s.refusal_state().1.unwrap().starts_with("DuplicateLayer:"));

    assert_eq!(s.doc.active_frame().layers.len(), MAX_LAYERS);
    assert_eq!(s.doc.content_hash(), hash, "a refusal changes nothing");
    assert_eq!(s.doc.history.frame_depth(s.doc.active_frame().id), depth, "no undo record for a refused verb");
}
