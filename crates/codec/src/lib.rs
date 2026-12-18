//! Image import/export (SPEC §16). Decodes GIF/PNG/APNG/JPEG/BMP/WebP into the engine's
//! `DecodedFrame`s (animated formats yield multiple frames with per-frame durations) and
//! encodes documents to PNG (per-frame / sprite-sheet) and animated GIF.
//!
//! Also hosts the `.mkpx` **compact** (DEFLATE) envelope ([`mkpx_compact`]) — the peripheral,
//! explicit/export save profile; the engine core reads/writes only the uncompressed `plain` form.

pub mod mkpx_compact;

use image::codecs::gif::{GifDecoder, GifEncoder};
use image::{AnimationDecoder, Delay, Frame as ImgFrame, ImageDecoder, ImageFormat, RgbaImage};
use makapix_engine::import::DecodedFrame;
use std::io::Cursor;

#[derive(Debug)]
pub enum CodecError {
    Decode(String),
    /// Valid input refused by the decode size gates (`MAX_DIM`, `MAX_DECODE_FRAMES`,
    /// `MAX_DECODE_TOTAL_BYTES`, `limits()`) — a real file that is simply too big, kept
    /// distinct from [`CodecError::Decode`] so callers can say "too large" instead of
    /// "corrupt".
    TooLarge(&'static str),
    Encode(String),
    /// The per-frame progress callback asked the encode to stop (user cancel).
    Canceled,
    Unsupported,
}

impl std::fmt::Display for CodecError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CodecError::Decode(s) => write!(f, "decode error: {}", s),
            CodecError::TooLarge(s) => write!(f, "too large: {}", s),
            CodecError::Encode(s) => write!(f, "encode error: {}", s),
            CodecError::Canceled => write!(f, "canceled"),
            CodecError::Unsupported => write!(f, "unsupported format"),
        }
    }
}

/// Per-frame progress hook for the multi-frame encoders: called as `progress(done, total)` after
/// each frame is encoded; return `false` to abort the encode with [`CodecError::Canceled`].
pub type EncodeProgress<'a> = &'a mut dyn FnMut(usize, usize) -> bool;

const MAX_DIM: u32 = 4096;
/// Hard cap on decoded animation frames — mirrors the engine's `MAX_FRAMES`. Untrusted GIF/APNG
/// frame counts are bounded *before* materializing them so a tiny file can't expand to gigabytes.
const MAX_DECODE_FRAMES: usize = makapix_engine::document::MAX_FRAMES;
/// Aggregate cap on decoded RGBA across ALL frames of one animation. The per-frame dimension cap
/// and the frame-count cap are independent, so their product is unbounded: a compositing decoder
/// (GIF/APNG both composite each sub-frame onto the full logical screen) turns a few-KB file of N
/// tiny sub-frames on a huge canvas into N × w × h × 4 bytes of accumulation. A 24 KB GIF measured
/// 1.7→6.5 GB in 7 s on-device before this cap (see `docs/memory-audit/REPORT.md` addendum, P-3; doc retired to git history 2026-09-16).
/// 384 MiB clears the largest legitimate import (1024 × 256² = 256 MiB) with headroom while killing
/// a bomb within a handful of frames. Only for [`decode`], which hands back every frame at once; the
/// app loads through [`decode_each`], where the document's budget takes its place (ADR 0093).
const MAX_DECODE_TOTAL_BYTES: usize = 384 * 1024 * 1024;

/// Decode limits applied to every decoder so over-size input fails *during* decode, before a huge
/// allocation happens (the dimension check used to run only after the full decode). [audit F-3]
fn limits() -> image::Limits {
    let mut l = image::Limits::default();
    l.max_image_width = Some(MAX_DIM);
    l.max_image_height = Some(MAX_DIM);
    l.max_alloc = Some(512 * 1024 * 1024); // ≈ MAX_DIM² RGBA with generous headroom
    l
}

/// Takes the frames of a file as they are decoded. An error from it ends the decode and is returned.
pub type FrameSink<'a> = &'a mut dyn FnMut(DecodedFrame) -> Result<(), CodecError>;

/// Decode an image file (by content) into one or more `DecodedFrame`s, all held at once.
pub fn decode(bytes: &[u8]) -> Result<Vec<DecodedFrame>, CodecError> {
    collect_capped(MAX_DECODE_TOTAL_BYTES, |sink| decode_each(bytes, sink))
}

/// Gather what `run` decodes, up to `total_cap` bytes over all frames. At most one frame of
/// overshoot. [P-3]
fn collect_capped(
    total_cap: usize,
    run: impl FnOnce(FrameSink) -> Result<(), CodecError>,
) -> Result<Vec<DecodedFrame>, CodecError> {
    let (mut out, mut total) = (Vec::new(), 0usize);
    run(&mut |f| {
        total = total.saturating_add(f.rgba.len());
        if total > total_cap {
            return Err(CodecError::TooLarge("animation too large"));
        }
        out.push(f);
        Ok(())
    })?;
    Ok(out)
}

/// Decode an image file (by content), handing over each frame as soon as it is ready and keeping
/// none, so a long animation needs the memory of one frame here (ADR 0093).
pub fn decode_each(bytes: &[u8], sink: FrameSink) -> Result<(), CodecError> {
    let format = image::guess_format(bytes).map_err(|e| CodecError::Decode(e.to_string()))?;
    match format {
        ImageFormat::Gif => {
            let mut dec = GifDecoder::new(Cursor::new(bytes)).map_err(de)?;
            dec.set_limits(limits()).map_err(de)?;
            decode_animated(dec, sink)
        }
        ImageFormat::WebP => {
            // Try animated; fall back to static.
            match image::codecs::webp::WebPDecoder::new(Cursor::new(bytes)) {
                Ok(mut dec) if dec.has_animation() => {
                    dec.set_limits(limits()).map_err(de)?;
                    decode_animated(dec, sink)
                }
                _ => sink(decode_static(bytes)?),
            }
        }
        ImageFormat::Png => {
            // APNG → animated; else static. Limits set before `apng()` so they carry into frames.
            let mut dec = image::codecs::png::PngDecoder::new(Cursor::new(bytes)).map_err(de)?;
            dec.set_limits(limits()).map_err(de)?;
            if dec.is_apng().map_err(de)? {
                decode_animated(dec.apng().map_err(de)?, sink)
            } else {
                sink(decode_static(bytes)?)
            }
        }
        _ => sink(decode_static(bytes)?),
    }
}

fn de(e: image::ImageError) -> CodecError {
    match e {
        // The decoder tripped `limits()` (dimensions or allocation): oversize, not corrupt.
        image::ImageError::Limits(_) => CodecError::TooLarge("decode limits exceeded"),
        e => CodecError::Decode(e.to_string()),
    }
}

fn decode_static(bytes: &[u8]) -> Result<DecodedFrame, CodecError> {
    // Decode through an ImageReader carrying `limits()` so dimensions/allocation are bounded
    // *during* decode rather than checked after a full materialization. [audit F-3]
    let mut reader = image::ImageReader::new(Cursor::new(bytes))
        .with_guessed_format()
        .map_err(|e| CodecError::Decode(e.to_string()))?;
    reader.limits(limits());
    let mut dec = reader.into_decoder().map_err(de)?;
    limits().reserve(dec.total_bytes()).map_err(de)?;
    // Phones store a photo as the sensor saw it, with a note on how to turn it upright. Flutter,
    // which the shell asks for the size, follows the note, so this has to as well.
    let turn = dec.orientation().unwrap_or(image::metadata::Orientation::NoTransforms);
    let mut img = image::DynamicImage::from_decoder(dec).map_err(de)?;
    img.apply_orientation(turn);
    let rgba = img.into_rgba8();
    let (w, h) = (rgba.width(), rgba.height());
    if w > MAX_DIM || h > MAX_DIM {
        return Err(CodecError::TooLarge("image too large"));
    }
    if w == 0 || h == 0 {
        return Err(CodecError::Decode("no pixels".into()));
    }
    Ok(DecodedFrame { rgba: rgba.into_raw(), w, h, duration_us: 100_000 })
}

fn decode_animated<'a>(decoder: impl AnimationDecoder<'a>, sink: FrameSink) -> Result<(), CodecError> {
    // Decode frames lazily, one at a time, capping the count BEFORE materializing more — never
    // `collect_frames()`, which would eagerly decode every frame of a bomb into memory. [F-3]
    let mut any = false;
    for (i, frame) in decoder.into_frames().enumerate() {
        if i >= MAX_DECODE_FRAMES {
            return Err(CodecError::TooLarge("too many frames"));
        }
        let fr = frame.map_err(de)?;
        let (num, den) = fr.delay().numer_denom_ms();
        let dur_ms = if den == 0 { 100 } else { num / den.max(1) };
        let buf: RgbaImage = fr.into_buffer();
        let (w, h) = (buf.width(), buf.height());
        if w > MAX_DIM || h > MAX_DIM {
            return Err(CodecError::TooLarge("frame too large"));
        }
        // A GIF may declare a screen with no pixels; nothing after this expects one. [fuzz FZ-9]
        if w == 0 || h == 0 {
            return Err(CodecError::Decode("no pixels".into()));
        }
        any = true;
        sink(DecodedFrame {
            rgba: buf.into_raw(),
            w,
            h,
            // Saturating: a hostile frame delay near u32::MAX ms must not overflow (the engine
            // clamps the duration on import anyway). [fuzz FZ-8]
            duration_us: dur_ms.max(1).saturating_mul(1000),
        })?;
    }
    if !any {
        return Err(CodecError::Decode("no frames".into()));
    }
    Ok(())
}

/// Shrink to `dw`×`dh` (each at most the source's side): every pixel is the average of the area it
/// covers, weighted by how much of each source pixel falls in it. Colors are averaged by alpha, so
/// transparent pixels lend no color to an edge. Integer throughout: the same on every platform.
pub fn shrink_average(w: u32, h: u32, rgba: &[u8], dw: u32, dh: u32) -> Vec<u8> {
    let (w, h) = (w as u64, h as u64);
    let (dw, dh) = ((dw as u64).clamp(1, w), (dh as u64).clamp(1, h));
    if (dw, dh) == (w, h) {
        return rgba.to_vec();
    }
    // On a grid `d` times finer than the source, source pixel i spans [i·d, (i+1)·d) and
    // destination pixel j spans [j·n, (j+1)·n). Yields (i, overlap).
    let spans = |j: u64, d: u64, n: u64| {
        let (from, to) = (j * n, (j + 1) * n);
        (from / d..to.div_ceil(d)).map(move |i| (i as usize, (to.min((i + 1) * d) - from.max(i * d))))
    };
    let columns: Vec<Vec<(usize, u64)>> = (0..dw).map(|x| spans(x, dw, w).collect()).collect();
    let area = w * h;
    let mut out = Vec::with_capacity((dw * dh * 4) as usize);
    let mut row = vec![[0u64; 4]; dw as usize];
    for y in 0..dh {
        row.fill([0; 4]);
        for (sy, wy) in spans(y, dh, h) {
            let src = &rgba[sy * w as usize * 4..][..w as usize * 4];
            for (acc, col) in row.iter_mut().zip(&columns) {
                for &(sx, wx) in col {
                    let p = &src[sx * 4..sx * 4 + 4];
                    let a = p[3] as u64 * wx * wy;
                    for c in 0..3 {
                        acc[c] += p[c] as u64 * a;
                    }
                    acc[3] += a;
                }
            }
        }
        for acc in &row {
            let a = acc[3];
            let alpha = (a + area / 2) / area;
            if alpha == 0 {
                out.extend([0; 4]);
            } else {
                out.extend([0, 1, 2].map(|c| ((acc[c] + a / 2) / a) as u8));
                out.push(alpha as u8);
            }
        }
    }
    out
}

/// Shrink to `dw`×`dh` by taking the pixel under the center of each new one: no new colors.
pub fn shrink_nearest(w: u32, h: u32, rgba: &[u8], dw: u32, dh: u32) -> Vec<u8> {
    let (dw, dh) = (dw.clamp(1, w), dh.clamp(1, h));
    let at = |d: u32, n: u32, dn: u32| ((2 * d as u64 + 1) * n as u64 / (2 * dn as u64)) as usize;
    let columns: Vec<usize> = (0..dw).map(|x| at(x, w, dw) * 4).collect();
    let mut out = Vec::with_capacity(dw as usize * dh as usize * 4);
    for y in 0..dh {
        let row = &rgba[at(y, h, dh) * w as usize * 4..][..w as usize * 4];
        for &x in &columns {
            out.extend_from_slice(&row[x..x + 4]);
        }
    }
    out
}

/// Integer nearest-neighbor upscale (each pixel becomes a `scale`×`scale` block) — crisp
/// pixel-art enlargement for the export paths. `scale` ≤ 1 returns a plain copy.
pub fn upscale_nearest(w: u32, h: u32, rgba: &[u8], scale: u32) -> Vec<u8> {
    if scale <= 1 {
        return rgba.to_vec();
    }
    let (w, h, s) = (w as usize, h as usize, scale as usize);
    let ow = w * s;
    let mut out = vec![0u8; ow * h * s * 4];
    let mut row = vec![0u8; ow * 4];
    for y in 0..h {
        // Expand one source row horizontally, then stamp it `s` times vertically (memcpy).
        for x in 0..w {
            let src = &rgba[(y * w + x) * 4..(y * w + x) * 4 + 4];
            for i in 0..s {
                row[(x * s + i) * 4..(x * s + i) * 4 + 4].copy_from_slice(src);
            }
        }
        for i in 0..s {
            let o = (y * s + i) * ow * 4;
            out[o..o + ow * 4].copy_from_slice(&row);
        }
    }
    out
}

/// Bounding rect `(x, y, w, h)` in source pixels of every RGBA pixel differing between two
/// same-size buffers, or `None` when they are byte-identical. Drives the animated-WebP delta
/// frames: rows are compared as whole slices first (cheap skip for unchanged rows), then the
/// first/last differing pixel of each changed row widens the box.
fn diff_rect(w: u32, h: u32, prev: &[u8], cur: &[u8]) -> Option<(u32, u32, u32, u32)> {
    let w = w as usize;
    let row_bytes = w * 4;
    let (mut min_x, mut max_x, mut min_y, mut max_y) = (usize::MAX, 0usize, usize::MAX, 0usize);
    for y in 0..h as usize {
        let a = &prev[y * row_bytes..(y + 1) * row_bytes];
        let b = &cur[y * row_bytes..(y + 1) * row_bytes];
        if a == b {
            continue;
        }
        let first = (0..w).find(|&x| a[x * 4..x * 4 + 4] != b[x * 4..x * 4 + 4]).unwrap();
        let last = (0..w).rfind(|&x| a[x * 4..x * 4 + 4] != b[x * 4..x * 4 + 4]).unwrap();
        min_x = min_x.min(first);
        max_x = max_x.max(last);
        if min_y == usize::MAX {
            min_y = y;
        }
        max_y = y;
    }
    if min_y == usize::MAX {
        return None;
    }
    Some((min_x as u32, min_y as u32, (max_x - min_x + 1) as u32, (max_y - min_y + 1) as u32))
}

/// Copy the `rw`×`rh` RGBA sub-rect at (`x`,`y`) out of a `w`-pixel-wide buffer (row memcpys).
fn crop_rgba(w: u32, rgba: &[u8], x: u32, y: u32, rw: u32, rh: u32) -> Vec<u8> {
    let (w, x, y, rw, rh) = (w as usize, x as usize, y as usize, rw as usize, rh as usize);
    let mut out = Vec::with_capacity(rw * rh * 4);
    for row in y..y + rh {
        let start = (row * w + x) * 4;
        out.extend_from_slice(&rgba[start..start + rw * 4]);
    }
    out
}

/// Fill a `dw`×`dh` RGBA canvas with `bg` and copy the `sw`×`sh` `src` centered onto it
/// (row memcpys). Offsets are `floor((d − s) / 2)`, additionally floored to EVEN values when
/// `even_align` (I420 chroma blocks are 2×2, so video frames keep the content on the chroma
/// grid). Preconditions (a caller bug otherwise): `dw >= sw`, `dh >= sh`,
/// `src.len() == sw*sh*4`.
pub fn center_pad_rgba(sw: u32, sh: u32, src: &[u8], dw: u32, dh: u32, bg: [u8; 4], even_align: bool) -> Vec<u8> {
    assert!(dw >= sw && dh >= sh);
    assert_eq!(src.len(), (sw as usize) * (sh as usize) * 4);
    let (sw, sh, dw, dh) = (sw as usize, sh as usize, dw as usize, dh as usize);
    let mut ox = (dw - sw) / 2;
    let mut oy = (dh - sh) / 2;
    if even_align {
        ox &= !1;
        oy &= !1;
    }
    let mut out = Vec::with_capacity(dw * dh * 4);
    for _ in 0..dw * dh {
        out.extend_from_slice(&bg);
    }
    for row in 0..sh {
        let d = ((oy + row) * dw + ox) * 4;
        let s = row * sw * 4;
        out[d..d + sw * 4].copy_from_slice(&src[s..s + sw * 4]);
    }
    out
}

/// Straight-alpha "source over" blit of an `sw`×`sh` RGBA `src` onto the `dw`×`dh` `dst` at
/// (`x`,`y`), CLIPPED to the destination (negative/overhanging positions draw the visible
/// part). Deterministic integer math: `out = src + dst·(255−sa)/255` per channel with +127
/// rounding; output alpha composes the same way.
pub fn blit_rgba_over(dw: u32, dh: u32, dst: &mut [u8], sw: u32, sh: u32, src: &[u8], x: i32, y: i32) {
    debug_assert_eq!(dst.len(), (dw as usize) * (dh as usize) * 4);
    debug_assert_eq!(src.len(), (sw as usize) * (sh as usize) * 4);
    let (dw, dh) = (dw as i64, dh as i64);
    for sy in 0..sh as i64 {
        let dy = y as i64 + sy;
        if dy < 0 || dy >= dh {
            continue;
        }
        for sx in 0..sw as i64 {
            let dx = x as i64 + sx;
            if dx < 0 || dx >= dw {
                continue;
            }
            let si = ((sy * sw as i64 + sx) * 4) as usize;
            let di = ((dy * dw + dx) * 4) as usize;
            let sa = src[si + 3] as u32;
            if sa == 0 {
                continue;
            }
            let inv = 255 - sa;
            for c in 0..4 {
                let s = src[si + c] as u32;
                let d = dst[di + c] as u32;
                dst[di + c] = (s + (d * inv + 127) / 255).min(255) as u8;
            }
        }
    }
}

/// Composite RGBA in place over an OPAQUE background color; output alpha becomes 255
/// everywhere. Used to flatten canvas transparency before video encode (video has no alpha).
/// Straight-alpha integer over with +127 rounding — deterministic.
pub fn flatten_over_bg(rgba: &mut [u8], bg: [u8; 3]) {
    for px in rgba.chunks_exact_mut(4) {
        let a = px[3] as u32;
        if a == 255 {
            continue;
        }
        let inv = 255 - a;
        for c in 0..3 {
            px[c] = ((px[c] as u32 * a + bg[c] as u32 * inv + 127) / 255) as u8;
        }
        px[3] = 255;
    }
}

/// Composite RGBA in place over an opaque two-gray transparency checker (square cells of
/// `cell` px, alternating `light`/`dark`, anchored at the buffer's top-left); output alpha
/// becomes 255 everywhere. The timelapse export's transparency treatment: transparent
/// artwork pixels show the checker the artist saw while drawing, not a flat background.
/// `w` is the buffer's pixel width. Same integer over math as [`flatten_over_bg`].
pub fn flatten_over_checker(w: u32, rgba: &mut [u8], cell: u32, light: [u8; 3], dark: [u8; 3]) {
    let w = (w as usize).max(1);
    let cell = (cell as usize).max(1);
    for (i, px) in rgba.chunks_exact_mut(4).enumerate() {
        let a = px[3] as u32;
        if a == 255 {
            continue;
        }
        let (x, y) = (i % w, i / w);
        let bg = if (x / cell + y / cell) % 2 == 0 { light } else { dark };
        let inv = 255 - a;
        for c in 0..3 {
            px[c] = ((px[c] as u32 * a + bg[c] as u32 * inv + 127) / 255) as u8;
        }
        px[3] = 255;
    }
}

/// RGBA → I420 (yuv420p), BT.601 limited range ("studio swing") — the universal safe default
/// for MediaCodec / VideoToolbox H.264 at these resolutions. REQUIRES even `w` and `h` (the
/// FFI validates before calling; asserted here). Layout: Y plane (`w*h` bytes) ++ U plane ++
/// V plane (each `(w/2)*(h/2)`), stride == width, planes tightly packed. Deterministic
/// integer fixed point:
///   Y = (( 66R + 129G +  25B + 128) >> 8) + 16
///   U = ((−38R − 74G + 112B + 128) >> 8) + 128
///   V = ((112R − 94G − 18B + 128) >> 8) + 128
/// Chroma per 2×2 block = (sum of the four per-pixel values + 2) >> 2. Alpha is ignored —
/// callers flatten first ([`flatten_over_bg`]).
pub fn rgba_to_i420(w: u32, h: u32, rgba: &[u8]) -> Vec<u8> {
    assert!(w % 2 == 0 && h % 2 == 0, "I420 requires even dimensions");
    assert_eq!(rgba.len(), (w as usize) * (h as usize) * 4);
    let (w, h) = (w as usize, h as usize);
    let (cw, ch) = (w / 2, h / 2);
    let mut out = vec![0u8; w * h + 2 * cw * ch];
    let (y_plane, uv) = out.split_at_mut(w * h);
    let (u_plane, v_plane) = uv.split_at_mut(cw * ch);
    for by in 0..ch {
        for bx in 0..cw {
            let mut u_sum = 0i32;
            let mut v_sum = 0i32;
            for dy in 0..2 {
                for dx in 0..2 {
                    let px = (by * 2 + dy) * w + bx * 2 + dx;
                    let i = px * 4;
                    let (r, g, b) = (rgba[i] as i32, rgba[i + 1] as i32, rgba[i + 2] as i32);
                    y_plane[px] = (((66 * r + 129 * g + 25 * b + 128) >> 8) + 16) as u8;
                    u_sum += ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
                    v_sum += ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
                }
            }
            u_plane[by * cw + bx] = ((u_sum + 2) >> 2) as u8;
            v_plane[by * cw + bx] = ((v_sum + 2) >> 2) as u8;
        }
    }
    out
}

/// Encode a single frame's RGBA to PNG.
pub fn encode_png(w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, CodecError> {
    let img = RgbaImage::from_raw(w, h, rgba.to_vec()).ok_or(CodecError::Unsupported)?;
    let mut out = Cursor::new(Vec::new());
    img.write_to(&mut out, ImageFormat::Png).map_err(|e| CodecError::Encode(e.to_string()))?;
    Ok(out.into_inner())
}

/// Effort ("method", `0..=6`) of the oxideav-webp lossless encoder, for every WebP the app writes.
/// Fixed at 0, the fastest (ADR 0097): on the 383 artworks of the Club's Recommended feed it made
/// files 0.46× the size of image-webp's, the slowest taking 4.2 s on one mid core of a Pixel 10 Pro
/// XL (`requests/22-lossless-webp-encoder/REPORT.md`). Higher methods are smaller but far slower.
const WEBP_METHOD: u8 = 0;

/// Encode a single frame's RGBA to a **lossless** WebP (a simple `RIFF`/`WEBP`/`VP8L` file). The
/// recommended format for Makapix Club submissions.
pub fn encode_webp(w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, CodecError> {
    if rgba.len() != (w as usize) * (h as usize) * 4 {
        return Err(CodecError::Unsupported);
    }
    Ok(riff_vp8l(&encode_vp8l(w, h, rgba)?))
}

/// The lossless `VP8L` bitstream of one RGBA image: oxideav-webp's, once image-webp's decoder has
/// read it back to exactly `rgba`. When oxideav fails, or its stream does not decode to the same
/// bytes, the image is encoded with image-webp instead (ADR 0097): a bug in the young encoder costs
/// a larger frame, never a wrong one.
fn encode_vp8l(w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, CodecError> {
    encode_vp8l_with(w, h, rgba, webp_primary_vp8l)
}

/// [`encode_vp8l`] with the primary encoder passed in, so tests can make it fail.
fn encode_vp8l_with(
    w: u32,
    h: u32,
    rgba: &[u8],
    primary: impl FnOnce(u32, u32, &[u8]) -> Option<Vec<u8>>,
) -> Result<Vec<u8>, CodecError> {
    if let Some(vp8l) = primary(w, h, rgba) {
        if vp8l_decodes_to(&vp8l, w, h, rgba) {
            return Ok(vp8l);
        }
    }
    fallback_vp8l(w, h, rgba)
}

/// oxideav-webp's `VP8L` bitstream for one RGBA image at [`WEBP_METHOD`], single-threaded, with no
/// check: `None` on any error. Public only for the fuzz target, which must see the encoder without
/// the safety net in front of it; everything else goes through [`encode_webp`].
#[doc(hidden)]
pub fn webp_primary_vp8l(w: u32, h: u32, rgba: &[u8]) -> Option<Vec<u8>> {
    let opts = oxideav_webp::EncodeOptions::default()
        .with_lossless()
        .with_method(WEBP_METHOD)
        .with_threads(1);
    let file = oxideav_webp::encode_rgba8(w, h, rgba, &opts).ok()?;
    extract_vp8l(&file)
}

/// image-webp's `VP8L` bitstream for one RGBA image: the safety net (and the encoder before ADR 0097).
fn fallback_vp8l(w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, CodecError> {
    let mut out = Vec::new();
    image_webp::WebPEncoder::new(&mut out)
        .encode(rgba, w, h, image_webp::ColorType::Rgba8)
        .map_err(|e| CodecError::Encode(e.to_string()))?;
    extract_vp8l(&out).ok_or_else(|| CodecError::Encode("missing VP8L chunk".into()))
}

/// True when `vp8l` decodes (with image-webp's decoder) to a `w`×`h` image equal to `rgba` byte for
/// byte, the RGB of fully transparent pixels included: the editor keeps those, so they must survive.
/// A stream that declares no alpha decodes to RGB, which then must match with every alpha 255.
fn vp8l_decodes_to(vp8l: &[u8], w: u32, h: u32, rgba: &[u8]) -> bool {
    let file = riff_vp8l(vp8l);
    let Ok(mut dec) = image_webp::WebPDecoder::new(Cursor::new(&file[..])) else {
        return false;
    };
    if dec.dimensions() != (w, h) {
        return false;
    }
    let Some(size) = dec.output_buffer_size() else {
        return false;
    };
    let mut buf = vec![0u8; size];
    if dec.read_image(&mut buf).is_err() {
        return false;
    }
    if dec.has_alpha() {
        buf == rgba
    } else {
        buf.len() * 4 == rgba.len() * 3
            && buf.chunks_exact(3).zip(rgba.chunks_exact(4)).all(|(d, s)| d == &s[..3] && s[3] == 255)
    }
}

/// Wrap a `VP8L` bitstream in a simple (non-extended) WebP file.
fn riff_vp8l(vp8l: &[u8]) -> Vec<u8> {
    let mut body = Vec::with_capacity(vp8l.len() + 9);
    push_chunk(&mut body, b"VP8L", vp8l);
    let mut out = Vec::with_capacity(body.len() + 12);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes()); // "WEBP" + body
    out.extend_from_slice(b"WEBP");
    out.extend_from_slice(&body);
    out
}

/// Encode frames to an **animated lossless** WebP (durations in microseconds). Each frame is encoded
/// to a lossless VP8L bitstream ([`encode_vp8l`]) and the bitstreams are muxed into a VP8X/ANIM/ANMF
/// container by hand — pure Rust, no libwebp. The first frame covers the full canvas; every later
/// frame is a delta sub-frame holding only the changed pixels' bounding rect (a 1×1 rewrite when
/// identical), always exactly one ANMF per input frame. A single-frame input is just a static WebP.
pub fn encode_animated_webp(w: u32, h: u32, frames: &[(Vec<u8>, u32)]) -> Result<Vec<u8>, CodecError> {
    encode_animated_webp_with(w, h, frames, 1, &mut |_, _| true)
}

/// [`encode_animated_webp`] with an integer nearest-neighbor upscale (`scale`, clamped to 1..=32
/// and applied one frame at a time, so a big upscale never holds more than one enlarged frame)
/// and a per-frame [`EncodeProgress`] hook (VP8L encoding dominates the runtime, so per-frame
/// granularity tracks the real work).
pub fn encode_animated_webp_with(
    w: u32,
    h: u32,
    frames: &[(Vec<u8>, u32)],
    scale: u32,
    progress: EncodeProgress,
) -> Result<Vec<u8>, CodecError> {
    // Thin adapter over the streaming core (clones each slice frame, as before).
    let mut it = frames.iter();
    encode_animated_webp_streaming(w, h, frames.len(), || it.next().map(|(r, d)| (r.clone(), *d)), scale, progress)
}

/// Streaming lossless-WebP encoder (the [`encode_gif_streaming`] twin): pulls one frame at a time
/// via `next` so the caller composites on demand and never holds all frames' RGBA at once (audit
/// #10). Only the small **compressed** VP8L chunks accumulate — never the raw frames — so the peak
/// is the current + previous raw **source** frames (kept for the delta diff) plus the upscaled
/// changed sub-rect; two full upscaled frames are never resident. Byte-identical to the slice path.
pub fn encode_animated_webp_streaming(
    w: u32,
    h: u32,
    count: usize,
    mut next: impl FnMut() -> Option<(Vec<u8>, u32)>,
    scale: u32,
    progress: EncodeProgress,
) -> Result<Vec<u8>, CodecError> {
    if count == 0 {
        return Err(CodecError::Unsupported);
    }
    let scale = scale.clamp(1, 32);
    let (sw, sh) = (w, h); // source dims — what the per-frame upscaler reads
    let up = move |rgba: &[u8]| upscale_nearest(sw, sh, rgba, scale);
    let (w, h) = (w * scale, h * scale); // output dims — the bitstreams + container below
    if count == 1 {
        let (rgba, _dur) = next().ok_or(CodecError::Unsupported)?;
        let out = encode_webp(w, h, &up(&rgba))?;
        if !progress(1, 1) {
            return Err(CodecError::Canceled);
        }
        return Ok(out);
    }
    // Lossless-encode each frame's changed sub-rect and collect its ANMF entry; the per-frame
    // body is shared with the push-mode [`WebpAnimEncoder`] via [`encode_anmf`].
    let src_len = (sw as usize) * (sh as usize) * 4;
    let mut frames_out: Vec<AnmfFrame> = Vec::with_capacity(count);
    let mut prev: Option<Vec<u8>> = None;
    let mut i = 0usize;
    while let Some((rgba, dur_us)) = next() {
        if rgba.len() != src_len {
            return Err(CodecError::Unsupported);
        }
        frames_out.push(encode_anmf(sw, sh, scale, prev.as_deref(), &rgba, dur_us)?);
        prev = Some(rgba);
        i += 1;
        if !progress(i, count) {
            return Err(CodecError::Canceled);
        }
    }
    Ok(assemble_webp_container(w, h, &frames_out))
}

/// One encoded ANMF entry: the VP8L bitstream of the changed sub-rect plus its output-space
/// placement (x/y kept even because ANMF stores them halved).
struct AnmfFrame {
    vp8l: Vec<u8>,
    dur_ms: u32,
    x: u32,
    y: u32,
    w: u32,
    h: u32,
}

/// Encode one animation frame as an ANMF entry. `prev` = the previous frame's SOURCE-space
/// RGBA (`None` for frame 0 → full canvas). The diff runs at SOURCE resolution so only the
/// changed area is ever upscaled; an identical frame becomes a 1×1 rewrite of pixel (0,0) —
/// the smallest legal ANMF payload (the format cannot express an empty frame), never upscaled.
fn encode_anmf(sw: u32, sh: u32, scale: u32, prev: Option<&[u8]>, rgba: &[u8], dur_us: u32) -> Result<AnmfFrame, CodecError> {
    let (mut sx, mut sy, mut rw, mut rh) = match prev {
        None => (0, 0, sw, sh),
        Some(p) => match diff_rect(sw, sh, p, rgba) {
            Some(r) => r,
            None => {
                return Ok(AnmfFrame {
                    vp8l: encode_vp8l(1, 1, &rgba[0..4])?,
                    dur_ms: (dur_us / 1000).max(1),
                    x: 0,
                    y: 0,
                    w: 1,
                    h: 1,
                });
            }
        },
    };
    // ANMF stores x/2 and y/2, so the output-space origin must be even. `sx*scale` is odd
    // only when both factors are odd, so `sx-1 >= 0` and the snapped origin lands even; the
    // right/bottom edge is unchanged, keeping the rect inside the canvas.
    if (sx * scale) % 2 == 1 {
        sx -= 1;
        rw += 1;
    }
    if (sy * scale) % 2 == 1 {
        sy -= 1;
        rh += 1;
    }
    let sub = if (rw, rh) == (sw, sh) {
        upscale_nearest(sw, sh, rgba, scale)
    } else {
        upscale_nearest(rw, rh, &crop_rgba(sw, rgba, sx, sy, rw, rh), scale)
    };
    Ok(AnmfFrame {
        vp8l: encode_vp8l(rw * scale, rh * scale, &sub)?,
        dur_ms: (dur_us / 1000).max(1),
        x: sx * scale,
        y: sy * scale,
        w: rw * scale,
        h: rh * scale,
    })
}

/// Assemble the animated-WebP container (VP8X + ANIM + one ANMF per frame, RIFF-wrapped).
/// Frame placement semantics: overwrite (no blend), no dispose — the untouched canvas
/// carries over between frames.
fn assemble_webp_container(w: u32, h: u32, frames: &[AnmfFrame]) -> Vec<u8> {
    let mut body = Vec::new();
    // VP8X: feature flags (Animation + Alpha) + reserved + canvas (w-1, h-1) as 24-bit LE.
    let mut vp8x = Vec::with_capacity(10);
    vp8x.push(0x12); // bit 1 = Animation, bit 4 = Alpha
    vp8x.extend_from_slice(&[0, 0, 0]);
    vp8x.extend_from_slice(&(w - 1).to_le_bytes()[0..3]);
    vp8x.extend_from_slice(&(h - 1).to_le_bytes()[0..3]);
    push_chunk(&mut body, b"VP8X", &vp8x);
    // ANIM: transparent background (BGRA) + infinite loop.
    let mut anim = Vec::with_capacity(6);
    anim.extend_from_slice(&[0, 0, 0, 0]);
    anim.extend_from_slice(&0u16.to_le_bytes()); // 0 = loop forever
    push_chunk(&mut body, b"ANIM", &anim);
    for f in frames {
        debug_assert!(f.x % 2 == 0 && f.y % 2 == 0);
        let mut anmf = Vec::new();
        anmf.extend_from_slice(&(f.x / 2).to_le_bytes()[0..3]);
        anmf.extend_from_slice(&(f.y / 2).to_le_bytes()[0..3]);
        anmf.extend_from_slice(&(f.w - 1).to_le_bytes()[0..3]);
        anmf.extend_from_slice(&(f.h - 1).to_le_bytes()[0..3]);
        anmf.extend_from_slice(&f.dur_ms.to_le_bytes()[0..3]);
        anmf.push(0x02); // B = 1 (do not blend / overwrite), D = 0 (no dispose)
        push_chunk(&mut anmf, b"VP8L", &f.vp8l);
        push_chunk(&mut body, b"ANMF", &anmf);
    }
    let mut out = Vec::with_capacity(body.len() + 12);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes()); // "WEBP" + body
    out.extend_from_slice(b"WEBP");
    out.extend_from_slice(&body);
    out
}

/// Push-mode animated-WebP encoder for the timelapse export: frames arrive one at a time
/// (already at OUTPUT resolution — the timelapse frame pipeline upscales/pads/brands before
/// encoding, so there is no scale here) and only the compressed chunks accumulate. A single
/// pushed frame finishes as a plain static WebP; zero frames is an error — mirroring
/// [`encode_animated_webp_streaming`]'s `count` special cases, which cannot be known up
/// front in push mode. The first frame's raw RGBA is therefore held back until a second
/// push proves the file animated.
pub struct WebpAnimEncoder {
    w: u32,
    h: u32,
    first: Option<(Vec<u8>, u32)>, // deferred frame 0 (static-file special case)
    frames: Vec<AnmfFrame>,
    prev: Option<Vec<u8>>,
}

impl WebpAnimEncoder {
    pub fn new(w: u32, h: u32) -> WebpAnimEncoder {
        WebpAnimEncoder { w, h, first: None, frames: Vec::new(), prev: None }
    }

    pub fn push(&mut self, rgba: Vec<u8>, dur_us: u32) -> Result<(), CodecError> {
        if rgba.len() != (self.w as usize) * (self.h as usize) * 4 {
            return Err(CodecError::Unsupported);
        }
        if self.prev.is_none() && self.frames.is_empty() && self.first.is_none() {
            self.first = Some((rgba, dur_us));
            return Ok(());
        }
        if let Some((f, d)) = self.first.take() {
            self.frames.push(encode_anmf(self.w, self.h, 1, None, &f, d)?);
            self.prev = Some(f);
        }
        self.frames.push(encode_anmf(self.w, self.h, 1, self.prev.as_deref(), &rgba, dur_us)?);
        self.prev = Some(rgba);
        Ok(())
    }

    pub fn finish(self) -> Result<Vec<u8>, CodecError> {
        if let Some((f, _)) = self.first {
            return encode_webp(self.w, self.h, &f); // one frame → a static WebP
        }
        if self.frames.is_empty() {
            return Err(CodecError::Unsupported);
        }
        Ok(assemble_webp_container(self.w, self.h, &self.frames))
    }
}

/// Pull the raw VP8L (lossless) chunk payload out of a WebP file (simple, or extended with VP8X).
fn extract_vp8l(webp: &[u8]) -> Option<Vec<u8>> {
    if webp.len() < 12 || &webp[0..4] != b"RIFF" || &webp[8..12] != b"WEBP" {
        return None;
    }
    let mut pos = 12;
    while pos + 8 <= webp.len() {
        let size = u32::from_le_bytes([webp[pos + 4], webp[pos + 5], webp[pos + 6], webp[pos + 7]]) as usize;
        let start = pos + 8;
        let end = start.checked_add(size)?;
        if end > webp.len() {
            return None;
        }
        if &webp[pos..pos + 4] == b"VP8L" {
            return Some(webp[start..end].to_vec());
        }
        pos = end + (size & 1); // chunks are padded to an even size
    }
    None
}

/// Append a RIFF chunk (fourcc + LE size + data, padded to an even length).
fn push_chunk(buf: &mut Vec<u8>, fourcc: &[u8; 4], data: &[u8]) {
    buf.extend_from_slice(fourcc);
    buf.extend_from_slice(&(data.len() as u32).to_le_bytes());
    buf.extend_from_slice(data);
    if data.len() & 1 == 1 {
        buf.push(0);
    }
}

/// Flatten straight-RGBA alpha to GIF's 1-bit transparency in place: alpha below 128 becomes
/// fully transparent black (RGB zeroed so the 256-color quantizer sees no ghost colors), 128 and
/// above becomes fully opaque. Returns true when any semi-transparent pixel (alpha 1..=254) was
/// changed — the "tell the artist" flag. Without this pass the `gif` crate silently promotes
/// every alpha 1..=254 to opaque, turning soft rims into hard halos.
fn gif_flatten_alpha(rgba: &mut [u8]) -> bool {
    let mut flattened = false;
    for px in rgba.chunks_exact_mut(4) {
        match px[3] {
            0 | 255 => {}
            a if a < 128 => {
                flattened = true;
                px.copy_from_slice(&[0, 0, 0, 0]);
            }
            _ => {
                flattened = true;
                px[3] = 255;
            }
        }
    }
    flattened
}

/// Encode frames to an animated GIF (durations in microseconds).
pub fn encode_gif(w: u32, h: u32, frames: &[(Vec<u8>, u32)]) -> Result<Vec<u8>, CodecError> {
    encode_gif_with(w, h, frames, 1, &mut |_, _| true)
}

/// [`encode_gif`] with an integer nearest-neighbor upscale (`scale`, clamped to 1..=32 and
/// applied one frame at a time, so a big upscale never holds more than one enlarged frame) and a
/// per-frame [`EncodeProgress`] hook (each frame's color quantization dominates the runtime, so
/// per-frame granularity tracks the real work).
pub fn encode_gif_with(
    w: u32,
    h: u32,
    frames: &[(Vec<u8>, u32)],
    scale: u32,
    progress: EncodeProgress,
) -> Result<Vec<u8>, CodecError> {
    // Thin adapter over the streaming core: pull frames from the slice (cloning each, as the old
    // slice path always did at scale 1). Keeps every existing caller/test working unchanged.
    let mut it = frames.iter();
    let mut flattened = false;
    encode_gif_streaming(w, h, frames.len(), || it.next().map(|(r, d)| (r.clone(), *d)), scale, progress, &mut flattened)
}

/// Streaming GIF encoder: pulls one `(rgba, duration_us)` frame at a time via `next` (so the caller
/// can composite on demand and never hold all frames at once — the export peak fix, audit #10),
/// `count` = total frames (for progress). Byte-identical to the slice path: same frames, order,
/// scale, encoder calls. Each frame is quantized and LZW-written straight into `out`; nothing
/// accumulates but the output. Alpha is flattened to GIF's 1-bit transparency (< 128 →
/// transparent, else opaque); `*flattened` is set to true when any frame actually held
/// semi-transparent pixels, so the caller can tell the artist the look changed.
pub fn encode_gif_streaming(
    w: u32,
    h: u32,
    count: usize,
    mut next: impl FnMut() -> Option<(Vec<u8>, u32)>,
    scale: u32,
    progress: EncodeProgress,
    flattened: &mut bool,
) -> Result<Vec<u8>, CodecError> {
    let scale = scale.clamp(1, 32);
    let mut out = Vec::new();
    {
        let mut enc = GifEncoder::new(&mut out);
        enc.set_repeat(image::codecs::gif::Repeat::Infinite)
            .map_err(|e| CodecError::Encode(e.to_string()))?;
        let mut i = 0usize;
        while let Some((mut rgba, dur_us)) = next() {
            // Flatten pre-upscale (cheaper, and nearest-neighbor makes it pixel-identical).
            if gif_flatten_alpha(&mut rgba) {
                *flattened = true;
            }
            let data = if scale == 1 { rgba } else { upscale_nearest(w, h, &rgba, scale) };
            let img = RgbaImage::from_raw(w * scale, h * scale, data).ok_or(CodecError::Unsupported)?;
            let delay = Delay::from_numer_denom_ms((dur_us / 1000).max(1), 1);
            enc.encode_frame(ImgFrame::from_parts(img, 0, 0, delay))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            i += 1;
            if !progress(i, count) {
                return Err(CodecError::Canceled);
            }
        }
    }
    Ok(out)
}

/// A `Write` sink shared between a [`GifStreamEncoder`] and its owner, so the encoder can
/// own its writer (the `image` GIF encoder has no `into_inner`) while the finished bytes
/// remain reachable after the encoder is dropped. `Arc<Mutex<…>>` (not `Rc<RefCell<…>>`)
/// so the whole encoder is `Send` — the FFI parks one in a process-wide slot.
struct SharedBuf(std::sync::Arc<std::sync::Mutex<Vec<u8>>>);

impl std::io::Write for SharedBuf {
    fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
        self.0.lock().expect("gif buffer poisoned").extend_from_slice(b);
        Ok(b.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// Push-mode GIF encoder for the timelapse export — the [`WebpAnimEncoder`] twin. Frames
/// arrive at OUTPUT resolution, one at a time; each is quantized and LZW-written straight
/// into the shared buffer, so nothing accumulates but the compressed output.
pub struct GifStreamEncoder {
    buf: std::sync::Arc<std::sync::Mutex<Vec<u8>>>,
    enc: Option<GifEncoder<SharedBuf>>,
    w: u32,
    h: u32,
    flattened: bool,
}

impl GifStreamEncoder {
    pub fn new(w: u32, h: u32) -> Result<GifStreamEncoder, CodecError> {
        let buf = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let mut enc = GifEncoder::new(SharedBuf(buf.clone()));
        enc.set_repeat(image::codecs::gif::Repeat::Infinite)
            .map_err(|e| CodecError::Encode(e.to_string()))?;
        Ok(GifStreamEncoder { buf, enc: Some(enc), w, h, flattened: false })
    }

    /// Whether any pushed frame held semi-transparent pixels that the GIF flatten changed.
    /// (Timelapse frames arrive pre-flattened over an opaque background, so there this stays
    /// false by construction.)
    pub fn flattened(&self) -> bool {
        self.flattened
    }

    pub fn push(&mut self, rgba: Vec<u8>, dur_us: u32) -> Result<(), CodecError> {
        let mut rgba = rgba;
        if gif_flatten_alpha(&mut rgba) {
            self.flattened = true;
        }
        let img = RgbaImage::from_raw(self.w, self.h, rgba).ok_or(CodecError::Unsupported)?;
        let delay = Delay::from_numer_denom_ms((dur_us / 1000).max(1), 1);
        self.enc
            .as_mut()
            .ok_or(CodecError::Unsupported)?
            .encode_frame(ImgFrame::from_parts(img, 0, 0, delay))
            .map_err(|e| CodecError::Encode(e.to_string()))
    }

    pub fn finish(mut self) -> Result<Vec<u8>, CodecError> {
        drop(self.enc.take()); // finalize the stream (the encoder writes its trailer on drop)
        std::sync::Arc::try_unwrap(self.buf)
            .map(|m| m.into_inner().expect("gif buffer poisoned"))
            .map_err(|_| CodecError::Encode("gif buffer still shared".into()))
    }
}

/// Encode frames to a horizontal PNG sprite sheet (`cols` per row).
pub fn encode_sprite_sheet(w: u32, h: u32, frames: &[Vec<u8>], cols: u32) -> Result<Vec<u8>, CodecError> {
    if frames.is_empty() {
        return Err(CodecError::Unsupported);
    }
    let cols = cols.max(1);
    let rows = (frames.len() as u32).div_ceil(cols);
    let mut sheet = RgbaImage::new(w * cols, h * rows);
    for (i, f) in frames.iter().enumerate() {
        let cx = (i as u32 % cols) * w;
        let cy = (i as u32 / cols) * h;
        if let Some(src) = RgbaImage::from_raw(w, h, f.clone()) {
            for y in 0..h {
                for x in 0..w {
                    sheet.put_pixel(cx + x, cy + y, *src.get_pixel(x, y));
                }
            }
        }
    }
    let mut out = Cursor::new(Vec::new());
    sheet.write_to(&mut out, ImageFormat::Png).map_err(|e| CodecError::Encode(e.to_string()))?;
    Ok(out.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn animated_frame_delay_near_u32_max_does_not_overflow() {
        // [fuzz FZ-8] An animated WebP whose ANMF frame duration is 0xFD0050 ms (~4.6 hours):
        // `dur_ms * 1000` overflowed u32 — a panic under overflow checks, a wrapped (wrong)
        // duration in release. The fuzzer's reproducer, minus the import target's header.
        let hex = "52494646e20200ff57454250565038580a000000120000000b0000080000414e494d06000000000000000000414e4d46e40000010000000000000b00000800005000fd025650384ccb0000002f0b00021028cd552022021e08410d00000080030000c00700000000025650384cc90000002a08000210cd552022021e7a048f92ea53de6c522966934a0100";
        let bytes: Vec<u8> =
            (0..hex.len() / 2).map(|i| u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).unwrap()).collect();
        // The file is truncated after the first frame, so an error is fine; a panic is not.
        if let Ok(frames) = decode(&bytes) {
            assert!(frames.iter().all(|f| f.duration_us >= 1000));
        }
    }

    #[test]
    fn png_roundtrip_through_codec() {
        let (w, h) = (8u32, 8u32);
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for i in (0..rgba.len()).step_by(4) {
            rgba[i] = 200;
            rgba[i + 3] = 255;
        }
        let png = encode_png(w, h, &rgba).unwrap();
        let frames = decode(&png).unwrap();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0].w, 8);
        assert_eq!(frames[0].rgba[0], 200);
    }

    #[test]
    fn gif_animation_roundtrip() {
        let (w, h) = (4u32, 4u32);
        let red = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let blue = vec![0u8, 0, 255, 255].repeat((w * h) as usize);
        let gif = encode_gif(w, h, &[(red, 80_000), (blue, 120_000)]).unwrap();
        let frames = decode(&gif).unwrap();
        assert_eq!(frames.len(), 2);
        assert!(frames[0].duration_us >= 1000);
    }

    #[test]
    fn gif_flattens_semi_alpha_and_reports_it() {
        let (w, h) = (4u32, 4u32);
        // One frame with all four alpha classes: opaque, transparent, below and above threshold.
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        rgba[0..4].copy_from_slice(&[255, 0, 0, 255]); // (0,0) opaque — untouched
        rgba[4..8].copy_from_slice(&[0, 255, 0, 64]); // (1,0) faint — flattens to transparent
        rgba[8..12].copy_from_slice(&[0, 0, 255, 128]); // (2,0) half — flattens to opaque
        let opaque = vec![9u8, 9, 9, 255].repeat((w * h) as usize);

        let mut it = vec![(rgba, 50_000u32)].into_iter();
        let mut flattened = false;
        let gif = encode_gif_streaming(w, h, 1, || it.next(), 1, &mut |_, _| true, &mut flattened).unwrap();
        assert!(flattened, "semi-transparent pixels set the flag");
        let back = decode(&gif).unwrap();
        assert!(back[0].rgba.chunks_exact(4).all(|px| px[3] == 0 || px[3] == 255));
        assert_eq!(back[0].rgba[3], 255, "opaque pixel survives");
        assert_eq!(back[0].rgba[7], 0, "alpha 64 becomes transparent");
        assert_eq!(back[0].rgba[11], 255, "alpha 128 becomes opaque");

        // Fully 0/255 content leaves the flag unset (the timelapse path relies on this).
        let mut it2 = vec![(opaque, 50_000u32)].into_iter();
        let mut flattened2 = false;
        encode_gif_streaming(w, h, 1, || it2.next(), 1, &mut |_, _| true, &mut flattened2).unwrap();
        assert!(!flattened2, "0/255-only content flattens nothing");
    }

    #[test]
    fn webp_static_lossless_roundtrip() {
        let (w, h) = (4u32, 4u32);
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        rgba[0..4].copy_from_slice(&[255, 0, 0, 255]); // (0,0) red, opaque
        rgba[20..24].copy_from_slice(&[0, 200, 0, 128]); // (1,1) green, half-alpha
        let webp = encode_webp(w, h, &rgba).unwrap();
        assert_eq!(&webp[0..4], b"RIFF");
        assert_eq!(&webp[8..12], b"WEBP");
        let frames = decode(&webp).unwrap();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0].rgba, rgba, "lossless round-trip preserves every pixel incl. alpha");
    }

    /// A 48×40 pixel-art test card: a 6-color palette in bands and a checker, a diagonal, and
    /// (when `alpha`) a transparent corner whose hidden RGB is NOT zero plus a half-alpha strip.
    fn pixel_art(alpha: bool) -> (u32, u32, Vec<u8>) {
        let (w, h) = (48u32, 40u32);
        let pal: [[u8; 4]; 6] =
            [[20, 12, 28, 255], [68, 36, 52, 255], [48, 52, 109, 255], [78, 74, 78, 255], [133, 76, 48, 255], [222, 238, 214, 255]];
        let mut rgba = Vec::with_capacity((w * h * 4) as usize);
        for y in 0..h {
            for x in 0..w {
                let mut c = if x == y { pal[5] } else if (x / 4 + y / 4) % 2 == 0 { pal[(y / 8) as usize % 5] } else { pal[3] };
                if alpha && x < 10 && y < 10 {
                    c = [200, 100, (x * 20) as u8, 0]; // invisible, but the editor keeps it
                } else if alpha && y == h - 1 {
                    c[3] = 128;
                }
                rgba.extend_from_slice(&c);
            }
        }
        (w, h, rgba)
    }

    #[test]
    fn webp_frames_come_from_oxideav_and_are_exact() {
        for alpha in [false, true] {
            let (w, h, rgba) = pixel_art(alpha);
            let primary = webp_primary_vp8l(w, h, &rgba).expect("oxideav encodes");
            // The safety net accepted oxideav's stream: the checked encoder returns it unchanged.
            assert_eq!(encode_vp8l(w, h, &rgba).unwrap(), primary, "alpha={alpha}: no fallback");
            let back = decode(&encode_webp(w, h, &rgba).unwrap()).unwrap();
            assert_eq!(back[0].rgba, rgba, "alpha={alpha}: exact, hidden RGB under alpha 0 included");
            // The point of ADR 0097: far smaller than image-webp on pixel art.
            let old = fallback_vp8l(w, h, &rgba).unwrap();
            assert!(primary.len() * 2 < old.len(), "alpha={alpha}: {} vs image-webp {}", primary.len(), old.len());
        }
    }

    #[test]
    fn webp_falls_back_to_image_webp() {
        let (w, h, rgba) = pixel_art(true);
        let fallback = fallback_vp8l(w, h, &rgba).unwrap();
        // The primary encoder fails outright…
        assert_eq!(encode_vp8l_with(w, h, &rgba, |_, _, _| None).unwrap(), fallback);
        // …or returns a valid stream of a different image (one pixel changed): caught by the decode.
        let mut other = rgba.clone();
        other[4 * 100] ^= 1;
        let wrong = fallback_vp8l(w, h, &other).unwrap();
        assert_eq!(encode_vp8l_with(w, h, &rgba, |_, _, _| Some(wrong)).unwrap(), fallback);
        // …or returns garbage.
        assert_eq!(encode_vp8l_with(w, h, &rgba, |_, _, _| Some(vec![0x2f, 1, 2, 3])).unwrap(), fallback);
    }

    #[test]
    fn webp_bytes_are_pinned() {
        // Pins oxideav-webp's exact output (version and WEBP_METHOD). If this fails after a
        // dependency bump, the bytes changed: re-measure with requests/22-lossless-webp-encoder
        // before accepting the new pin (ADR 0097).
        let (w, h, rgba) = pixel_art(true);
        let webp = encode_webp(w, h, &rgba).unwrap();
        let fnv = webp.iter().fold(0xcbf2_9ce4_8422_2325u64, |a, &b| (a ^ b as u64).wrapping_mul(0x100_0000_01b3));
        assert_eq!((webp.len(), fnv), (228, 89_047_959_426_586_085), "pin");
    }

    #[test]
    fn encode_progress_reports_and_cancels() {
        let (w, h) = (4u32, 4u32);
        let red = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let frames = vec![(red.clone(), 50_000), (red.clone(), 50_000), (red, 50_000)];
        // Progress fires once per frame with the right totals.
        let mut seen = Vec::new();
        let gif = encode_gif_with(w, h, &frames, 1, &mut |done, total| {
            seen.push((done, total));
            true
        });
        assert!(gif.is_ok());
        assert_eq!(seen, vec![(1, 3), (2, 3), (3, 3)]);
        // Returning false aborts with Canceled (both encoders).
        assert!(matches!(
            encode_gif_with(w, h, &frames, 1, &mut |done, _| done < 2),
            Err(CodecError::Canceled)
        ));
        assert!(matches!(
            encode_animated_webp_with(w, h, &frames, 1, &mut |done, _| done < 2),
            Err(CodecError::Canceled)
        ));
    }

    #[test]
    fn animated_decode_aggregate_cap() {
        // Three 64×64 frames → each decodes to 64·64·4 = 16 KiB. A 24 KiB aggregate cap admits the
        // first frame and trips on the second; the real (large) cap decodes all three. This guards
        // the bomb path (audit P-3) without allocating the production 384 MiB. The full 4096²-screen
        // bomb is exercised on-device via tools/memlab/make_gif.py (REPORT.md addendum).
        let (w, h) = (64u32, 64u32);
        let frame = vec![10u8, 20, 30, 255].repeat((w * h) as usize);
        let gif =
            encode_gif(w, h, &[(frame.clone(), 50_000), (frame.clone(), 50_000), (frame, 50_000)]).unwrap();

        let dec = GifDecoder::new(Cursor::new(&gif)).unwrap();
        let tripped = collect_capped(24 * 1024, |sink| decode_animated(dec, sink));
        assert!(
            matches!(tripped, Err(CodecError::TooLarge("animation too large"))),
            "aggregate cap must trip on the second frame (got {})",
            match &tripped {
                Ok(f) => format!("Ok with {} frames", f.len()),
                Err(e) => format!("Err({})", e),
            }
        );

        let dec2 = GifDecoder::new(Cursor::new(&gif)).unwrap();
        assert_eq!(
            collect_capped(MAX_DECODE_TOTAL_BYTES, |sink| decode_animated(dec2, sink)).unwrap().len(),
            3,
            "the same animation decodes fully under the production cap"
        );
    }

    #[test]
    fn upscale_nearest_expands_pixel_blocks() {
        // 2×1 red|blue at 3× → 6×3 of 3×3 blocks.
        let rgba = [255u8, 0, 0, 255, 0, 0, 255, 255];
        let up = upscale_nearest(2, 1, &rgba, 3);
        assert_eq!(up.len(), 6 * 3 * 4);
        for y in 0..3usize {
            for x in 0..6usize {
                let o = (y * 6 + x) * 4;
                let expect: [u8; 4] = if x < 3 { [255, 0, 0, 255] } else { [0, 0, 255, 255] };
                assert_eq!(&up[o..o + 4], &expect, "({x},{y})");
            }
        }
        assert_eq!(upscale_nearest(2, 1, &rgba, 1), rgba.to_vec(), "scale 1 is a plain copy");
    }

    #[test]
    fn animated_webp_upscales_losslessly() {
        let (w, h) = (2u32, 2u32);
        let red = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let blue = vec![0u8, 0, 255, 128].repeat((w * h) as usize);
        let frames = vec![(red.clone(), 80_000), (blue, 120_000)];
        let webp = encode_animated_webp_with(w, h, &frames, 4, &mut |_, _| true).unwrap();
        let back = decode(&webp).unwrap();
        assert_eq!(back.len(), 2);
        assert_eq!((back[0].w, back[0].h), (8, 8), "4× output dimensions");
        assert_eq!(back[0].rgba, upscale_nearest(w, h, &red, 4), "upscaled frame is lossless");
    }

    #[test]
    fn webp_animation_lossless_roundtrip() {
        let (w, h) = (4u32, 4u32);
        let red = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let blue = vec![0u8, 0, 255, 128].repeat((w * h) as usize); // semi-transparent blue
        let webp = encode_animated_webp(w, h, &[(red.clone(), 80_000), (blue.clone(), 120_000)]).unwrap();
        assert_eq!(&webp[0..4], b"RIFF");
        assert_eq!(&webp[8..12], b"WEBP");
        // The hand-built container must decode back to the exact frames (validates the mux).
        let frames = decode(&webp).unwrap();
        assert_eq!(frames.len(), 2, "two animated frames");
        assert_eq!(frames[0].rgba, red, "frame 0 lossless");
        assert_eq!(frames[1].rgba, blue, "frame 1 lossless incl. alpha");
    }

    /// Test-only ANMF walker: one `(x, y, w, h, anmf_chunk_len)` per animation frame, with the
    /// rect decoded back to output-space pixels (x/y are stored halved, w/h minus one).
    fn anmf_rects(webp: &[u8]) -> Vec<(u32, u32, u32, u32, usize)> {
        let le3 = |b: &[u8]| u32::from_le_bytes([b[0], b[1], b[2], 0]);
        let mut out = Vec::new();
        let mut pos = 12;
        while pos + 8 <= webp.len() {
            let size =
                u32::from_le_bytes([webp[pos + 4], webp[pos + 5], webp[pos + 6], webp[pos + 7]]) as usize;
            if &webp[pos..pos + 4] == b"ANMF" {
                let p = &webp[pos + 8..pos + 8 + size];
                out.push((le3(&p[0..3]) * 2, le3(&p[3..6]) * 2, le3(&p[6..9]) + 1, le3(&p[9..12]) + 1, size));
            }
            pos += 8 + size + (size & 1);
        }
        out
    }

    #[test]
    fn webp_animation_identical_frames_are_degenerate_1x1() {
        let (w, h) = (8u32, 8u32);
        let mut frame = vec![40u8, 80, 120, 255].repeat((w * h) as usize);
        frame[100..104].copy_from_slice(&[10, 20, 30, 128]); // one semi-alpha pixel must survive
        let frames = vec![(frame.clone(), 50_000); 3];
        for scale in [1u32, 2] {
            let webp = encode_animated_webp_with(w, h, &frames, scale, &mut |_, _| true).unwrap();
            let back = decode(&webp).unwrap();
            assert_eq!(back.len(), 3, "one decoded frame per source frame (scale {scale})");
            let expect = upscale_nearest(w, h, &frame, scale);
            for (i, fr) in back.iter().enumerate() {
                assert_eq!(fr.rgba, expect, "frame {i} lossless (scale {scale})");
            }
            let rects = anmf_rects(&webp);
            assert_eq!(rects.len(), 3);
            assert_eq!((rects[0].0, rects[0].1, rects[0].2, rects[0].3), (0, 0, w * scale, h * scale));
            for r in &rects[1..] {
                assert_eq!(
                    (r.0, r.1, r.2, r.3),
                    (0, 0, 1, 1),
                    "identical frame collapses to a 1×1 output rect (scale {scale})"
                );
                assert!(r.4 >= 32, "ANMF chunk must meet the decoder's 32-byte minimum (got {})", r.4);
                assert!(r.4 <= 64, "degenerate frame must stay tiny (got {})", r.4);
            }
        }
    }

    #[test]
    fn webp_animation_subrect_partial_change_roundtrip() {
        // 16×16 deterministic gradient; frame 1 changes a 3×3 region at (5,7) — including one
        // pixel dropping to half alpha and one to full transparency (the no-blend overwrite must
        // carry alpha DECREASES) — and frame 2 a 2×2 region touching the right/bottom edge.
        let (w, h) = (16u32, 16u32);
        let mut f0 = Vec::with_capacity((w * h * 4) as usize);
        for y in 0..h {
            for x in 0..w {
                f0.extend_from_slice(&[(x * 16) as u8, (y * 16) as u8, (x + y) as u8, 255]);
            }
        }
        let set = |f: &mut [u8], x: u32, y: u32, p: [u8; 4]| {
            let o = ((y * w + x) * 4) as usize;
            f[o..o + 4].copy_from_slice(&p);
        };
        let mut f1 = f0.clone();
        for (i, &(x, y)) in
            [(5, 7), (6, 7), (7, 7), (5, 8), (6, 8), (7, 8), (5, 9), (6, 9), (7, 9)].iter().enumerate()
        {
            let a = match i {
                0 => 128, // opaque → half alpha
                1 => 0,   // opaque → fully transparent
                _ => 255,
            };
            set(&mut f1, x, y, [200, 40, 40, a]);
        }
        let mut f2 = f1.clone();
        for &(x, y) in &[(14, 14), (15, 14), (14, 15), (15, 15)] {
            set(&mut f2, x, y, [0, 255, 0, 200]);
        }
        let sources = [&f0, &f1, &f2];
        let frames: Vec<(Vec<u8>, u32)> = sources.iter().map(|f| ((*f).clone(), 50_000)).collect();
        for s in [1u32, 2, 3] {
            let webp = encode_animated_webp_with(w, h, &frames, s, &mut |_, _| true).unwrap();
            assert_eq!(
                webp,
                encode_animated_webp_with(w, h, &frames, s, &mut |_, _| true).unwrap(),
                "deterministic output (scale {s})"
            );
            let back = decode(&webp).unwrap();
            assert_eq!(back.len(), 3);
            for (i, src) in sources.iter().enumerate() {
                assert_eq!(back[i].rgba, upscale_nearest(w, h, src, s), "frame {i} lossless (scale {s})");
            }
            let rects: Vec<_> = anmf_rects(&webp).iter().map(|r| (r.0, r.1, r.2, r.3)).collect();
            // Frame 1's source rect (5,7,3,3) even-snaps to (4,6,4,4) whenever sx·scale is odd.
            let f1_rect = match s {
                1 => (4, 6, 4, 4),
                2 => (10, 14, 6, 6),
                3 => (12, 18, 12, 12),
                _ => unreachable!(),
            };
            assert_eq!(rects[0], (0, 0, 16 * s, 16 * s), "frame 0 full canvas (scale {s})");
            assert_eq!(rects[1], f1_rect, "frame 1 changed rect (scale {s})");
            assert_eq!(rects[2], (14 * s, 14 * s, 2 * s, 2 * s), "frame 2 edge rect (scale {s})");
        }
    }

    #[test]
    fn webp_animation_full_change_still_full_rect() {
        let (w, h) = (4u32, 4u32);
        let red = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let blue = vec![0u8, 0, 255, 128].repeat((w * h) as usize);
        let webp = encode_animated_webp(w, h, &[(red.clone(), 80_000), (blue.clone(), 120_000)]).unwrap();
        let rects: Vec<_> = anmf_rects(&webp).iter().map(|r| (r.0, r.1, r.2, r.3)).collect();
        assert_eq!(rects, vec![(0, 0, 4, 4), (0, 0, 4, 4)], "fully-changed frame keeps the full rect");
        let frames = decode(&webp).unwrap();
        assert_eq!(frames[0].rgba, red);
        assert_eq!(frames[1].rgba, blue);
    }

    // ---- timelapse frame helpers ----

    #[test]
    fn center_pad_places_and_fills() {
        // 3×2 source of distinct bytes into 8×8: offsets floor((8-3)/2)=2, floor((8-2)/2)=3.
        let src: Vec<u8> = (0..3 * 2 * 4).map(|i| i as u8).collect();
        let bg = [9, 8, 7, 255];
        let out = center_pad_rgba(3, 2, &src, 8, 8, bg, false);
        assert_eq!(out.len(), 8 * 8 * 4);
        for y in 0..8usize {
            for x in 0..8usize {
                let px = &out[(y * 8 + x) * 4..(y * 8 + x) * 4 + 4];
                if (2..5).contains(&x) && (3..5).contains(&y) {
                    let s = ((y - 3) * 3 + (x - 2)) * 4;
                    assert_eq!(px, &src[s..s + 4], "content at ({x},{y})");
                } else {
                    assert_eq!(px, &bg, "padding at ({x},{y})");
                }
            }
        }
        // even_align floors odd offsets: 3×3 into 8×8 → raw offsets (2,2) stay; 3×2 into
        // 8×9 → oy = floor(7/2) = 3 → floored to 2.
        let out = center_pad_rgba(3, 2, &src, 8, 10, bg, true);
        let px = &out[(4 * 8 + 2) * 4..(4 * 8 + 2) * 4 + 4]; // oy = floor(8/2)=4, already even
        assert_eq!(px, &src[0..4]);
        let out = center_pad_rgba(3, 3, &vec![1u8; 3 * 3 * 4], 8, 8, bg, true);
        // oy = floor(5/2) = 2 (even already); ox likewise — content top-left at (2,2).
        assert_eq!(&out[(2 * 8 + 2) * 4..(2 * 8 + 2) * 4 + 4], &[1, 1, 1, 1]);
    }

    #[test]
    fn flatten_over_checker_cells_and_blend() {
        let light = [200, 200, 200];
        let dark = [160, 160, 160];
        // 6×3, cell 2: opaque pixel kept; transparent pixels take the cell's gray.
        let mut buf = vec![0u8; 6 * 3 * 4];
        buf[0..4].copy_from_slice(&[255, 0, 0, 255]); // opaque red at (0,0)
        buf[(1 * 6 + 2) * 4..(1 * 6 + 2) * 4 + 4].copy_from_slice(&[0, 0, 255, 127]); // half blue at (2,1)
        flatten_over_checker(6, &mut buf, 2, light, dark);
        let at = |x: usize, y: usize| &buf[(y * 6 + x) * 4..(y * 6 + x) * 4 + 4];
        assert_eq!(at(0, 0), &[255, 0, 0, 255], "opaque pixels are untouched");
        assert_eq!(at(1, 1), &[200, 200, 200, 255], "cell (0,0) is light");
        assert_eq!(at(2, 0), &[160, 160, 160, 255], "cell (1,0) is dark");
        assert_eq!(at(0, 2), &[160, 160, 160, 255], "cell (0,1) is dark");
        assert_eq!(at(2, 2), &[200, 200, 200, 255], "cell (1,1) is light");
        // Translucent blend over its (dark) cell: c·a + g·(1−a), +127 rounding.
        let g = |s: u32| ((s * 127 + 160 * 128 + 127) / 255) as u8;
        assert_eq!(at(2, 1), &[g(0), g(0), g(255), 255]);
        // Output is opaque everywhere.
        assert!(buf.chunks_exact(4).all(|p| p[3] == 255));
    }

    #[test]
    fn i420_known_colors_and_chroma_average() {
        // Solid black / white / red on a 2×2 (one chroma block).
        let solid = |r: u8, g: u8, b: u8| -> Vec<u8> { vec![r, g, b, 255].repeat(4) };
        let black = rgba_to_i420(2, 2, &solid(0, 0, 0));
        assert_eq!(&black[0..4], &[16, 16, 16, 16]);
        assert_eq!(black[4], 128);
        assert_eq!(black[5], 128);
        let white = rgba_to_i420(2, 2, &solid(255, 255, 255));
        assert_eq!(white[0], ((66 * 255 + 129 * 255 + 25 * 255 + 128) >> 8) as u8 + 16); // 235
        let red = rgba_to_i420(2, 2, &solid(255, 0, 0));
        assert_eq!(red[0], (((66 * 255 + 128) >> 8) + 16) as u8);
        assert_eq!(red[4], ((((-38 * 255 + 128) >> 8) + 128) as i32) as u8);
        assert_eq!(red[5], ((((112 * 255 + 128) >> 8) + 128) as i32) as u8);
        // Chroma of a mixed 2×2 block is the rounded average of the per-pixel values.
        let mut mixed = solid(255, 0, 0);
        mixed[4..8].copy_from_slice(&[0, 0, 255, 255]); // one blue pixel
        let out = rgba_to_i420(2, 2, &mixed);
        let u_r = ((-38 * 255 + 128) >> 8) + 128;
        let u_b = ((112 * 255 + 128) >> 8) + 128;
        let expect_u = ((3 * u_r + u_b + 2) >> 2) as u8;
        assert_eq!(out[4], expect_u);
        // Plane sizes: Y=w*h, U=V=(w/2)*(h/2).
        assert_eq!(out.len(), 4 + 1 + 1);
    }

    #[test]
    fn blit_over_semantics_and_clipping() {
        let mut dst = vec![0u8, 0, 0, 255].repeat(16); // 4×4 opaque black
        let src = vec![255u8, 255, 255, 255, 255, 255, 255, 0]; // 2×1: opaque white + fully transparent
        blit_rgba_over(4, 4, &mut dst, 2, 1, &src, 1, 1);
        assert_eq!(&dst[(1 * 4 + 1) * 4..(1 * 4 + 1) * 4 + 4], &[255, 255, 255, 255]);
        assert_eq!(&dst[(1 * 4 + 2) * 4..(1 * 4 + 2) * 4 + 4], &[0, 0, 0, 255], "alpha-0 source leaves dst");
        // Mid alpha: 128 over black = 128 + 0*(127)/255 = 128.
        let mut dst2 = vec![0u8, 0, 0, 255].repeat(1);
        blit_rgba_over(1, 1, &mut dst2, 1, 1, &[200, 100, 50, 128], 0, 0);
        assert_eq!(&dst2[0..3], &[200, 100, 50]);
        // Clipping: all four edges + fully off-canvas are safe no-ops for the outside part.
        let mut dst3 = vec![7u8; 4 * 4 * 4];
        let big = vec![255u8; 3 * 3 * 4]; // opaque white
        blit_rgba_over(4, 4, &mut dst3, 3, 3, &big, -2, -2); // top-left overhang
        blit_rgba_over(4, 4, &mut dst3, 3, 3, &big, 3, 3); // bottom-right overhang
        blit_rgba_over(4, 4, &mut dst3, 3, 3, &big, 10, 10); // fully off
        assert_eq!(dst3[0], 255, "clipped top-left overhang still wrote (0,0)");
        assert_eq!(dst3[(3 * 4 + 3) * 4], 255, "clipped bottom-right overhang wrote (3,3)");
        assert_eq!(dst3[(0 * 4 + 3) * 4], 7, "(3,0) untouched by either overhang");
    }

    #[test]
    fn flatten_over_bg_composites_and_opacifies() {
        let mut px = vec![255u8, 0, 0, 128, 10, 20, 30, 255, 0, 0, 0, 0];
        flatten_over_bg(&mut px, [100, 100, 100]);
        // 128-alpha red over gray-100: (255*128 + 100*127 + 127)/255 = 178 (integer).
        let r = (255u32 * 128 + 100 * 127 + 127) / 255;
        assert_eq!(px[0], r as u8);
        assert_eq!(px[3], 255);
        assert_eq!(&px[4..8], &[10, 20, 30, 255], "opaque pixels untouched");
        assert_eq!(&px[8..12], &[100, 100, 100, 255], "transparent becomes bg");
    }

    #[test]
    fn gif_stream_encoder_matches_batch() {
        // Push-mode output must decode to the same frames the batch encoder produces.
        let (w, h) = (8u32, 8u32);
        let f0 = vec![255u8, 0, 0, 255].repeat((w * h) as usize);
        let mut f1 = f0.clone();
        f1[0..4].copy_from_slice(&[0, 255, 0, 255]);
        let mut enc = GifStreamEncoder::new(w, h).unwrap();
        enc.push(f0.clone(), 100_000).unwrap();
        enc.push(f1.clone(), 50_000).unwrap();
        let pushed = enc.finish().unwrap();
        let batch = encode_gif(w, h, &[(f0, 100_000), (f1, 50_000)]).unwrap();
        assert_eq!(pushed, batch, "push-mode GIF must be byte-identical to the batch path");
    }

    #[test]
    fn webp_anim_encoder_single_and_multi() {
        let (w, h) = (6u32, 6u32);
        let f0 = vec![10u8, 20, 30, 255].repeat((w * h) as usize);
        // Single frame → a static WebP, same as the streaming count==1 special case.
        let mut enc = WebpAnimEncoder::new(w, h);
        enc.push(f0.clone(), 100_000).unwrap();
        let single = enc.finish().unwrap();
        assert_eq!(single, encode_webp(w, h, &f0).unwrap());
        // Multi-frame → byte-identical to the pull-streaming path at scale 1.
        let mut f1 = f0.clone();
        f1[40..44].copy_from_slice(&[200, 0, 0, 255]);
        let f2 = f1.clone(); // identical → 1×1 ANMF
        let mut enc = WebpAnimEncoder::new(w, h);
        for (f, d) in [(&f0, 90_000u32), (&f1, 90_000), (&f2, 90_000)] {
            enc.push(f.clone(), d).unwrap();
        }
        let pushed = enc.finish().unwrap();
        let batch =
            encode_animated_webp(w, h, &[(f0, 90_000), (f1, 90_000), (f2, 90_000)]).unwrap();
        assert_eq!(pushed, batch, "push-mode WebP must be byte-identical to the batch path");
        // Zero frames is an error.
        assert!(WebpAnimEncoder::new(w, h).finish().is_err());
    }

    #[test]
    fn shrink_average_weighs_by_area_and_alpha() {
        let px = |v: [u8; 4], n: usize| v.repeat(n);
        // A flat color stays itself at any ratio.
        for (dw, dh) in [(1, 1), (3, 2), (5, 7), (6, 7)] {
            assert_eq!(shrink_average(7, 7, &px([9, 80, 200, 130], 49), dw, dh), px([9, 80, 200, 130], (dw * dh) as usize));
        }
        // Halving: plain means.
        let two = [[0, 0, 0, 255], [100, 200, 50, 255]].concat();
        assert_eq!(shrink_average(2, 1, &two, 1, 1), [50, 100, 25, 255]);
        // Three into two: each takes one whole pixel and half of the middle one.
        let three = [[0, 0, 0, 255], [90, 90, 90, 255], [0, 0, 0, 255]].concat();
        assert_eq!(shrink_average(3, 1, &three, 2, 1), [30, 30, 30, 255, 30, 30, 30, 255]);
        // A clear neighbor thins the pixel and lends it no color.
        let edge = [[255, 0, 0, 255], [0, 255, 0, 0]].concat();
        assert_eq!(shrink_average(2, 1, &edge, 1, 1), [255, 0, 0, 128]);
        // Never grows.
        assert_eq!(shrink_average(2, 1, &two, 9, 9), two);
    }

    #[test]
    fn shrink_nearest_undoes_an_enlargement() {
        let art: Vec<u8> = (0..5 * 3 * 4).map(|v| v as u8 * 3).collect();
        for k in [1, 2, 3, 8] {
            assert_eq!(shrink_nearest(5 * k, 3 * k, &upscale_nearest(5, 3, &art, k), 5, 3), art, "{k}x");
        }
    }

    #[test]
    fn a_picture_without_pixels_does_not_decode() {
        // A GIF whose logical screen is 0x0. It used to decode to an empty frame, and shrinking that
        // for a smaller copy panicked. [fuzz FZ-9]
        let gif = b"GIF89a\0\0\0\0\0\0\0\x2c\0\0\0\0\x01\0\x01\0\x80\0\0\0\xff\xff\xff\x02\x02\x44\x01\0\x3b";
        let r = decode_each(gif, &mut |f| panic!("got a {}x{} frame", f.w, f.h));
        assert!(matches!(r, Err(CodecError::Decode(_))));
    }

    #[test]
    fn a_photo_is_turned_upright() {
        // A 16x8 JPEG, left half red, right half blue, whose EXIF says "turn it 90 degrees clockwise".
        let img = RgbaImage::from_fn(16, 8, |x, _| image::Rgba(if x < 8 { [255, 0, 0, 255] } else { [0, 0, 255, 255] }));
        let mut jpeg = Vec::new();
        image::DynamicImage::ImageRgba8(img).to_rgb8().write_to(&mut Cursor::new(&mut jpeg), ImageFormat::Jpeg).unwrap();
        let tiff = b"Exif\0\0MM\0\x2a\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0\x06\0\0\0\0\0\0";
        let mut app1 = vec![0xFF, 0xE1];
        app1.extend(((tiff.len() + 2) as u16).to_be_bytes());
        app1.extend(tiff);
        jpeg.splice(2..2, app1);
        let f = &decode(&jpeg).unwrap()[0];
        assert_eq!((f.w, f.h), (8, 16));
        let at = |x: usize, y: usize| (f.rgba[(y * 8 + x) * 4], f.rgba[(y * 8 + x) * 4 + 2]);
        assert!(at(4, 2).0 > 200 && at(4, 2).1 < 60, "red on top: {:?}", at(4, 2));
        assert!(at(4, 13).1 > 200 && at(4, 13).0 < 60, "blue below: {:?}", at(4, 13));
    }
}
