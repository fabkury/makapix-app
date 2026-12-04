//! Palettize (ADR 0061): snap the artwork's colors to a palette, driven through the DSL as the
//! shell drives it.

use makapix_engine::{Rgba8, Session};

fn run(src: &str) -> Session {
    let mut s = Session::empty();
    s.run_script(src).expect("script ok");
    s
}

const BLACK: Rgba8 = Rgba8::new(0, 0, 0, 255);
const WHITE: Rgba8 = Rgba8::new(255, 255, 255, 255);
const RED: Rgba8 = Rgba8::new(255, 0, 0, 255);

fn count(s: &Session, f: usize, l: usize, w: i32, h: i32, c: Rgba8) -> usize {
    let mut n = 0;
    for y in 0..h {
        for x in 0..w {
            if s.pixel(f, l, x, y) == c {
                n += 1;
            }
        }
    }
    n
}

/// Palette 1 = black, white, pure red (palette 0 is the document's Default).
const PAL: &str = "NewPalette(t)\nAddPaletteColor(#000000FF)\nAddPaletteColor(#FFFFFFFF)\nAddPaletteColor(#FF0000FF)";

/// An 8×8 canvas filled with one color.
fn filled(hex: &str) -> String {
    format!("NewDocument(8,8)\nSelectTool(Bucket); SetPrimaryColor({hex}); Tap(0,0)\n{PAL}")
}

#[test]
fn nearest_snaps_each_color_and_is_one_undo_step() {
    let mut s = run(&format!(
        "{}\nSelectTool(Pencil); SetPrimaryColor(#102030FF); Tap(1,1)\nSetPrimaryColor(#F0E8E0FF); Tap(2,2)\nPalettize(1,layer,false)",
        filled("#E01020FF")
    ));
    assert_eq!(s.pixel(0, 0, 0, 0), RED, "a near-red becomes the red");
    assert_eq!(s.pixel(0, 0, 1, 1), BLACK, "a dark blue becomes black");
    assert_eq!(s.pixel(0, 0, 2, 2), WHITE, "an off-white becomes white");
    assert_eq!(count(&s, 0, 0, 8, 8, RED), 62);
    assert_eq!(s.repeat_label(), Some("Palettize"));
    s.run_script("Undo()").unwrap();
    assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(0xE0, 0x10, 0x20, 255), "one Undo reverts it all");
    assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::new(0x10, 0x20, 0x30, 255));
}

#[test]
fn alpha_is_kept_and_transparent_pixels_are_left_alone() {
    let s = run(&format!(
        "NewDocument(8,8)\nSelectTool(Pencil); SetPrimaryColor(#E0102080); Tap(3,3)\n{PAL}\nPalettize(1, layer, false)"
    ));
    assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::new(255, 0, 0, 0x80), "the color snaps, the alpha stays");
    assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT);
    assert_eq!(count(&s, 0, 0, 8, 8, Rgba8::TRANSPARENT), 63);
}

#[test]
fn dither_mixes_the_two_entries_a_color_sits_between() {
    // A mid gray between black and white: without dither it is one flat color, with it a mix.
    // (Palette 2 holds just the two: in OKLab the red of palette 1 is nearer to a mid gray.)
    let bw = format!("{}\nNewPalette(bw)\nAddPaletteColor(#000000FF)\nAddPaletteColor(#FFFFFFFF)", filled("#808080FF"));
    let flat = run(&format!("{bw}\nPalettize(2,layer,false)"));
    let (b, w) = (count(&flat, 0, 0, 8, 8, BLACK), count(&flat, 0, 0, 8, 8, WHITE));
    assert!(b == 64 || w == 64, "flat without dither: {b} black, {w} white");

    let mix = run(&format!("{bw}\nPalettize(2,layer,true)"));
    let (b, w) = (count(&mix, 0, 0, 8, 8, BLACK), count(&mix, 0, 0, 8, 8, WHITE));
    assert_eq!(b + w, 64, "only palette colors remain");
    assert!(b >= 16 && w >= 16, "a real mix: {b} black, {w} white");
    // The lattice is the 4×4 Bayer matrix anchored to the canvas: it repeats every 4 pixels.
    for y in 0..4 {
        for x in 0..4 {
            assert_eq!(mix.pixel(0, 0, x, y), mix.pixel(0, 0, x + 4, y + 4));
        }
    }
}

#[test]
fn a_color_already_in_the_palette_never_dithers() {
    let mut s = run(&format!("{}\nPalettize(1,layer,true)", filled("#FF0000FF")));
    assert_eq!(count(&s, 0, 0, 8, 8, RED), 64);
    // Nothing changed, so nothing was recorded: Undo reaches back to the fill itself.
    s.run_script("Undo()").unwrap();
    assert_eq!(count(&s, 0, 0, 8, 8, Rgba8::TRANSPARENT), 64);
}

#[test]
fn frame_and_all_scopes_write_every_editable_layer_in_one_undo_step() {
    let base = format!(
        "{}\nAddLayer()\nSelectTool(Pencil); SetPrimaryColor(#F0F0F0FF); Tap(0,0)\nAddFrame()\nSetPrimaryColor(#101010FF); Tap(5,5)\nSetActiveFrame(0)",
        filled("#E01020FF")
    );
    let mut f = run(&format!("{base}\nPalettize(1,frame,false)"));
    assert_eq!(f.pixel(0, 0, 3, 3), RED, "layer 0 of the active frame");
    assert_eq!(f.pixel(0, 1, 0, 0), WHITE, "layer 1 of the active frame");
    assert_eq!(f.pixel(1, 0, 5, 5), Rgba8::new(0x10, 0x10, 0x10, 255), "the other frame is untouched");
    f.run_script("Undo()").unwrap();
    assert_eq!(f.pixel(0, 0, 3, 3), Rgba8::new(0xE0, 0x10, 0x20, 255));
    assert_eq!(f.pixel(0, 1, 0, 0), Rgba8::new(0xF0, 0xF0, 0xF0, 255), "one Undo reverts both layers");

    let mut a = run(&format!("{base}\nPalettize(1,all,false)"));
    assert_eq!(a.pixel(0, 0, 3, 3), RED);
    assert_eq!(a.pixel(1, 0, 5, 5), BLACK, "every frame");
    a.run_script("Undo()").unwrap();
    assert_eq!(a.pixel(1, 0, 5, 5), Rgba8::new(0x10, 0x10, 0x10, 255));
    assert_eq!(a.pixel(0, 0, 3, 3), Rgba8::new(0xE0, 0x10, 0x20, 255));
}

#[test]
fn the_selection_clips_and_a_locked_layer_is_skipped() {
    let s = run(&format!(
        "{}\nSelectTool(SelectRect)\nStroke([(0,0),(3,7)])\nPalettize(1,layer,false)",
        filled("#E01020FF")
    ));
    assert_eq!(count(&s, 0, 0, 8, 8, RED), 32, "only the selected half");
    assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::new(0xE0, 0x10, 0x20, 255));

    let l = run(&format!("{}\nSetLayerLocked(0,true)\nPalettize(1,all,false)", filled("#E01020FF")));
    assert_eq!(count(&l, 0, 0, 8, 8, RED), 0, "a locked layer is never written");
}

#[test]
fn repeat_uses_the_colors_frozen_at_the_commit() {
    // Palettize, undo, then edit the palette: Repeat still snaps to the red it recorded.
    let s = run(&format!(
        "{}\nPalettize(1,layer,false)\nUndo()\nEditPaletteColor(2,#00FF00FF)\nRepeat()",
        filled("#E01020FF")
    ));
    assert_eq!(count(&s, 0, 0, 8, 8, RED), 64);
}

#[test]
fn a_missing_or_empty_palette_is_a_no_op_and_bad_arguments_are_errors() {
    let s = run(&format!("{}\nPalettize(9,layer,false)", filled("#E01020FF")));
    assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(0xE0, 0x10, 0x20, 255));
    assert_ne!(s.repeat_label(), Some("Palettize"), "a no-op never arms Repeat");
    let e = run(&format!("{}\nNewPalette(empty)\nPalettize(2,layer,false)", filled("#E01020FF")));
    assert_eq!(e.pixel(0, 0, 0, 0), Rgba8::new(0xE0, 0x10, 0x20, 255));

    let mut s = Session::empty();
    assert!(s.run_script("Palettize(0,everywhere,false)").is_err());
    assert!(s.run_script("Palettize(nope,layer,false)").is_err());
    assert!(s.run_script("Palettize(0,layer,maybe)").is_err());
    assert!(s.run_script("Palettize(0)").is_ok(), "scope and dither default to layer, off");
}

/// The metric is a replay contract (journals record `Palettize`): these literals are frozen.
/// A changed pin IS the bug.
#[test]
fn the_oklab_fixed_point_values_are_pinned() {
    use makapix_engine::color::oklab_fixed;
    assert_eq!(oklab_fixed(Rgba8::rgb(255, 255, 255)), [65536, 0, 0]);
    assert_eq!(oklab_fixed(Rgba8::rgb(0, 0, 0)), [0, 0, 0]);
    assert_eq!(oklab_fixed(Rgba8::rgb(255, 0, 0)), [41154, 14737, 8247]);
    assert_eq!(oklab_fixed(Rgba8::rgb(0, 255, 0)), [56783, -15328, 11764]);
    assert_eq!(oklab_fixed(Rgba8::rgb(0, 0, 255)), [29623, -2127, -20416]);
    assert_eq!(oklab_fixed(Rgba8::rgb(128, 128, 128)), [39313, 0, 0]);
    assert_eq!(oklab_fixed(Rgba8::rgb(1, 2, 3)), [5394, -257, -459]);
    assert_eq!(oklab_fixed(Rgba8::rgb(200, 100, 50)), [40228, 6583, 6602]);
    // Alpha plays no part.
    assert_eq!(oklab_fixed(Rgba8::new(200, 100, 50, 7)), oklab_fixed(Rgba8::rgb(200, 100, 50)));
}
