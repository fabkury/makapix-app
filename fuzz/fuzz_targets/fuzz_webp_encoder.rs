#![no_main]
//! The lossless WebP encoder itself, oxideav-webp (ADR 0097), WITHOUT the safety net the app
//! puts in front of it. The app decodes every frame oxideav writes and falls back to
//! image-webp when it is wrong, so a wrong stream never reaches a user; but the app is built
//! with `panic = "abort"`, so a panic inside the encoder would crash it, and a fallback hides
//! an encoder bug the app should still know about. This target calls
//! `makapix_codec::webp_primary_vp8l` directly and demands, for every image:
//!
//! - no panic (libFuzzer reports it);
//! - an encode: `None` for a valid image is a finding;
//! - exactness: the stream decodes, with image-webp's decoder (`makapix_codec::decode`, the
//!   app's importer), to the input byte for byte, the RGB of fully transparent pixels included;
//! - the same pixels in libwebp (the reference decoder, vendored via `webp-animation`), where
//!   fully transparent pixels count as equal whatever their RGB.
//!
//! Images are small (1..=64 on each axis): the encoder's decisions depend on content, not size.
//! Half the inputs draw from a small palette, like pixel art; the rest are raw bytes.

use arbitrary::Arbitrary;
use libfuzzer_sys::fuzz_target;

#[derive(Arbitrary, Debug)]
struct Image {
    w: u8,
    h: u8,
    /// 0: raw RGBA bytes; 1: indices into `palette`; 2: indices, every alpha forced to 255.
    mode: u8,
    palette: Vec<[u8; 4]>,
    data: Vec<u8>,
}

fn riff(vp8l: &[u8]) -> Vec<u8> {
    let mut v = Vec::with_capacity(vp8l.len() + 21);
    v.extend_from_slice(b"RIFF");
    v.extend_from_slice(&((4 + 8 + vp8l.len() + (vp8l.len() & 1)) as u32).to_le_bytes());
    v.extend_from_slice(b"WEBPVP8L");
    v.extend_from_slice(&(vp8l.len() as u32).to_le_bytes());
    v.extend_from_slice(vp8l);
    if vp8l.len() & 1 == 1 {
        v.push(0);
    }
    v
}

fuzz_target!(|img: Image| {
    let w = (img.w as u32 % 64) + 1;
    let h = (img.h as u32 % 64) + 1;
    let n = (w * h) as usize;
    if img.data.is_empty() {
        return;
    }
    let mut rgba = Vec::with_capacity(n * 4);
    match img.mode % 3 {
        0 => {
            for i in 0..n * 4 {
                rgba.push(img.data[i % img.data.len()]);
            }
        }
        m => {
            if img.palette.is_empty() {
                return;
            }
            for i in 0..n {
                let mut c = img.palette[img.data[i % img.data.len()] as usize % img.palette.len()];
                if m == 2 {
                    c[3] = 255;
                }
                rgba.extend_from_slice(&c);
            }
        }
    }

    let vp8l = makapix_codec::webp_primary_vp8l(w, h, &rgba)
        .unwrap_or_else(|| panic!("oxideav refused a valid {w}x{h} image"));
    let file = riff(&vp8l);

    let ours = makapix_codec::decode(&file).unwrap_or_else(|e| panic!("image-webp cannot decode oxideav's {w}x{h} stream: {e:?}"));
    assert_eq!(ours.len(), 1);
    assert_eq!((ours[0].w, ours[0].h), (w, h));
    assert!(ours[0].rgba == rgba, "oxideav's {w}x{h} stream is not exact (image-webp decoder)");

    // libwebp's animation decoder also reads a still file, as a single frame.
    let dec = webp_animation::Decoder::new(&file).unwrap_or_else(|e| panic!("libwebp rejected oxideav's {w}x{h} stream: {e:?}"));
    let frames: Vec<Vec<u8>> = dec.into_iter().map(|f| f.data().to_vec()).collect();
    assert_eq!(frames.len(), 1, "libwebp: one frame");
    let same = frames[0].len() == rgba.len()
        && frames[0].chunks_exact(4).zip(rgba.chunks_exact(4)).all(|(a, b)| a == b || (a[3] == 0 && b[3] == 0));
    assert!(same, "libwebp decodes oxideav's {w}x{h} stream to other pixels");
});
