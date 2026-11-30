//! Request 01: build the Blur showcase animation with the Makapix Editor's engine.
//!
//!   blur-showcase <image> <out.mkpx> <out.webp> <script-out.txt>
//!
//! Decodes <image>, imports it 1:1 onto a canvas of its own size (the same decode + import path
//! as the app's `mkpx_import`), then drives the engine with an action script (the same DSL the
//! app sends through `mkpx_run`): 22 frames, each blurred frame one `BlurLayer()` coat over the
//! ORIGINAL image at its own Intensity. The engine caps a frame at 1000 ms, so each 3 s hold is
//! three identical 1000 ms frames. Saves the `.mkpx` and the lossless animated WebP, and
//! writes the script it ran next to them.

use makapix_engine::import::{Anchor, ImportConfig, ScaleMode};
use makapix_engine::Session;
use std::fmt::Write as _;

const HOLD_MS: u32 = 1000; // the engine's maximum frame duration (MAX_DURATION_US)
const HOLD_FRAMES: usize = 3; // 3 x 1000 ms = the 3 s hold, sharp and fully blurred
const RAMP_MS: u32 = 375; // 8 ramp frames x 375 ms = 3 s
const RAMP: u32 = 8; // frames per ramp
const PEAK: u32 = 255; // Intensity of the fully blurred frame (a 32 px radius, ADR 0047)

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() != 5 {
        eprintln!("usage: blur-showcase <image> <out.mkpx> <out.webp> <script-out.txt>");
        std::process::exit(2);
    }
    let frames = makapix_codec::decode(&std::fs::read(&a[1]).expect("read image")).expect("decode image");
    let (w, h) = (frames[0].w as u16, frames[0].h as u16);
    let mut s = Session::new(w, h);
    s.import_decoded(
        &frames[..1],
        ImportConfig { mode: ScaleMode::Native, anchor: Anchor::Center, start_frame: 0, as_layer: false, crop_rect: None, placement: None },
    );

    // Intensity per frame: 0 (sharp), 8 even slider steps up, the peak, 8 even steps down.
    let step = |k: u32| (PEAK * k + (RAMP + 1) / 2) / (RAMP + 1); // round(PEAK * k / 9)
    let mut plan: Vec<(u32, u32)> = vec![(0, HOLD_MS); HOLD_FRAMES];
    plan.extend((1..=RAMP).map(|k| (step(k), RAMP_MS)));
    plan.extend([(PEAK, HOLD_MS); HOLD_FRAMES]);
    plan.extend((1..=RAMP).rev().map(|k| (step(k), RAMP_MS)));

    let mut script = String::new();
    // Copies of the unmodified frame first, so every blur reads the original pixels.
    for _ in 1..plan.len() {
        writeln!(script, "DuplicateFrame(0)").unwrap();
    }
    for (i, &(intensity, ms)) in plan.iter().enumerate() {
        writeln!(script, "SetFrameDuration({i},{ms})").unwrap();
        if intensity > 0 {
            writeln!(script, "SetActiveFrame({i})").unwrap();
            writeln!(script, "SetIntensity({intensity})").unwrap();
            writeln!(script, "BlurLayer()").unwrap();
        }
    }
    writeln!(script, "SetActiveFrame(0)").unwrap();
    s.run_script(&script).expect("script");
    assert_eq!(s.doc.frames.len(), plan.len());
    for (f, &(_, ms)) in s.doc.frames.iter().zip(&plan) {
        assert_eq!(f.duration_us, ms * 1000, "a duration was clamped");
    }

    std::fs::write(&a[2], s.save_bytes()).expect("write mkpx");
    let anim: Vec<(Vec<u8>, u32)> =
        (0..s.doc.frames.len()).map(|i| (s.composite_frame_bytes(i), s.doc.frames[i].duration_us)).collect();
    let webp = makapix_codec::encode_animated_webp(w as u32, h as u32, &anim).expect("encode webp");
    std::fs::write(&a[3], webp).expect("write webp");
    std::fs::write(&a[4], &script).expect("write script");
    let total: u64 = s.doc.frames.iter().map(|f| f.duration_us as u64).sum();
    println!("{}x{} frames={} loop_ms={}", w, h, s.doc.frames.len(), total / 1000);
}
