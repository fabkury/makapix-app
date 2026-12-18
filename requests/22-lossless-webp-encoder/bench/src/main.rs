//! Request 22: measure lossless WebP encoders on the Makapix Club corpus, through a replica of the
//! editor's animated-WebP muxer (`makapix_codec::encode_animated_webp_streaming`: frame 0 whole,
//! every later frame only its changed rectangle, an unchanged frame a 1×1 rewrite).
//!
//! Usage: webp-encoder-bench <corpus_dir> <out.csv> [--scale S] [--configs a,b,..]
//!        [--only sqid,..] [--threads N] [--dump DIR] [--no-verify]
//! Config names: iw, iw-nopred, wr0..wr9, ox0..ox6, oxp0..oxp6 (public API, 1 thread), oxt0..oxt6 (public API, all cores), gamut, lw0..lw9 (libwebp, reference only).

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::collections::HashSet;
use std::io::{Cursor, Write};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use std::time::Instant;

use sha2::{Digest, Sha256};

// ───────────── per-thread heap accounting (peak bytes live during one encode) ─────────────

struct Track;
thread_local! {
    static CUR: Cell<isize> = const { Cell::new(0) };
    static PEAK: Cell<isize> = const { Cell::new(0) };
}
fn bump(d: isize) {
    let _ = CUR.try_with(|c| {
        let v = c.get() + d;
        c.set(v);
        let _ = PEAK.try_with(|p| if v > p.get() { p.set(v) });
    });
}
unsafe impl GlobalAlloc for Track {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        let p = System.alloc(l);
        if !p.is_null() { bump(l.size() as isize) }
        p
    }
    unsafe fn alloc_zeroed(&self, l: Layout) -> *mut u8 {
        let p = System.alloc_zeroed(l);
        if !p.is_null() { bump(l.size() as isize) }
        p
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        System.dealloc(p, l);
        bump(-(l.size() as isize))
    }
    unsafe fn realloc(&self, p: *mut u8, l: Layout, n: usize) -> *mut u8 {
        let q = System.realloc(p, l, n);
        if !q.is_null() { bump(n as isize - l.size() as isize) }
        q
    }
}
#[global_allocator]
static GLOBAL: Track = Track;

/// Run `f` and return (result, peak bytes allocated above the level at entry).
fn measure_heap<T>(f: impl FnOnce() -> T) -> (T, usize) {
    let base = CUR.with(|c| c.get());
    PEAK.with(|p| p.set(base));
    let r = f();
    let peak = PEAK.with(|p| p.get());
    (r, (peak - base).max(0) as usize)
}

// ───────────────────────────── encoders ─────────────────────────────

#[derive(Clone, Copy, Debug)]
enum Enc {
    Iw { pred: bool },
    Wr(u8),
    Ox(u8),
    /// oxideav-webp through its public API (`encode_rgba8` + `EncodeOptions`), on `threads` workers
    /// (0 = all cores).
    OxApi(u8, usize),
    Gamut,
    #[allow(dead_code)]
    Lw(i32),
    /// Whatever `makapix_codec::encode_animated_webp_with` ships (the whole file, timed as one).
    Ship,
}

fn parse_enc(s: &str) -> Enc {
    match s {
        "iw" => Enc::Iw { pred: true },
        "iw-nopred" => Enc::Iw { pred: false },
        "gamut" => Enc::Gamut,
        "ship" => Enc::Ship,
        _ if s.starts_with("wr") => Enc::Wr(s[2..].parse().unwrap()),
        _ if s.starts_with("oxp") => Enc::OxApi(s[3..].parse().unwrap(), 1),
        _ if s.starts_with("oxt") => Enc::OxApi(s[3..].parse().unwrap(), 0),
        _ if s.starts_with("ox") => Enc::Ox(s[2..].parse().unwrap()),
        _ if s.starts_with("lw") => Enc::Lw(s[2..].parse().unwrap()),
        _ => panic!("unknown config {s}"),
    }
}

/// Pull the VP8L chunk payload out of a RIFF/WEBP file (first VP8L chunk at the top level).
fn extract_vp8l(webp: &[u8]) -> Option<Vec<u8>> {
    if webp.len() < 12 || &webp[0..4] != b"RIFF" || &webp[8..12] != b"WEBP" {
        return None;
    }
    let mut pos = 12;
    while pos + 8 <= webp.len() {
        let size = u32::from_le_bytes(webp[pos + 4..pos + 8].try_into().unwrap()) as usize;
        let start = pos + 8;
        let end = start.checked_add(size)?;
        if end > webp.len() {
            return None;
        }
        if &webp[pos..pos + 4] == b"VP8L" {
            return Some(webp[start..end].to_vec());
        }
        pos = end + (size & 1);
    }
    None
}

/// Lossless-encode one RGBA rect to a bare VP8L chunk payload.
fn encode_chunk(enc: Enc, w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, String> {
    match enc {
        Enc::Iw { pred } => {
            let mut out = Vec::new();
            let mut e = image_webp::WebPEncoder::new(&mut out);
            let mut p = image_webp::EncoderParams::default();
            p.use_predictor_transform = pred;
            e.set_params(p);
            e.encode(rgba, w, h, image_webp::ColorType::Rgba8).map_err(|e| e.to_string())?;
            extract_vp8l(&out).ok_or("no VP8L".into())
        }
        Enc::Wr(z) => {
            let cfg = webp_rust::encoder::LosslessEncodingConfig { z_level: z };
            webp_rust::encoder::encode_lossless_rgba_to_vp8l_with_config(w as usize, h as usize, rgba, &cfg)
                .map_err(|e| format!("{e:?}"))
        }
        Enc::Ox(m) => {
            let argb: Vec<u32> = rgba
                .chunks_exact(4)
                .map(|p| (p[3] as u32) << 24 | (p[0] as u32) << 16 | (p[1] as u32) << 8 | p[2] as u32)
                .collect();
            let has_alpha = rgba.chunks_exact(4).any(|p| p[3] != 255);
            oxideav_webp::vp8l_encode::encode_vp8l_argb_with_method(&argb, w, h, has_alpha, m)
                .map_err(|e| format!("{e:?}"))
        }
        Enc::OxApi(m, threads) => {
            let o = oxideav_webp::EncodeOptions::default().with_lossless().with_method(m).with_threads(threads);
            let file = oxideav_webp::encode_rgba8(w, h, rgba, &o).map_err(|e| format!("{e:?}"))?;
            extract_vp8l(&file).ok_or("no VP8L".into())
        }
        Enc::Gamut => {
            use gamut_core::EncodeImage;
            let dims = gamut_core::Dimensions::new(w, h).map_err(|e| format!("{e:?}"))?;
            let img = gamut_core::ImageRef::<gamut_core::Rgba8>::new(rgba, dims).map_err(|e| format!("{e:?}"))?;
            let mut out = Vec::new();
            gamut_webp::WebpEncoder::lossless().encode_image(img, &mut out).map_err(|e| format!("{e:?}"))?;
            extract_vp8l(&out).ok_or("no VP8L".into())
        }
        Enc::Lw(z) => libwebp_chunk(z, w, h, rgba),
        Enc::Ship => makapix_codec::encode_webp(w, h, rgba).map_err(|e| e.to_string()).and_then(|f| extract_vp8l(&f).ok_or("no VP8L".into())),
    }
}

#[cfg(feature = "reference")]
fn libwebp_chunk(z: i32, w: u32, h: u32, rgba: &[u8]) -> Result<Vec<u8>, String> {
    use libwebp_sys::*;
    unsafe {
        let Ok(mut cfg) = WebPConfig::new() else { return Err("config".into()) };
        if WebPConfigLosslessPreset(&mut cfg, z) == 0 {
            return Err("preset".into());
        }
        cfg.exact = 1; // keep RGB under alpha 0, as the other encoders do
        cfg.thread_level = 0;
        let mut pic: WebPPicture = std::mem::zeroed();
        if !WebPPictureInit(&mut pic) {
            return Err("picture".into());
        }
        pic.use_argb = 1;
        pic.width = w as i32;
        pic.height = h as i32;
        if WebPPictureImportRGBA(&mut pic, rgba.as_ptr(), (w * 4) as i32) == 0 {
            return Err("import".into());
        }
        let mut wr: WebPMemoryWriter = std::mem::zeroed();
        WebPMemoryWriterInit(&mut wr);
        pic.writer = Some(WebPMemoryWrite);
        pic.custom_ptr = &mut wr as *mut _ as *mut core::ffi::c_void;
        let ok = WebPEncode(&cfg, &mut pic);
        WebPPictureFree(&mut pic);
        let out = std::slice::from_raw_parts(wr.mem, wr.size).to_vec();
        WebPMemoryWriterClear(&mut wr);
        if ok == 0 {
            return Err("encode".into());
        }
        extract_vp8l(&out).ok_or("no VP8L".into())
    }
}
#[cfg(not(feature = "reference"))]
fn libwebp_chunk(_: i32, _: u32, _: u32, _: &[u8]) -> Result<Vec<u8>, String> {
    Err("libwebp not built".into())
}

// ─────────────── replica of makapix_codec's animated-WebP muxer ───────────────

fn riff_still(vp8l: &[u8]) -> Vec<u8> {
    let mut body = Vec::new();
    push_chunk(&mut body, b"VP8L", vp8l);
    let mut out = b"RIFF".to_vec();
    out.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes());
    out.extend_from_slice(b"WEBP");
    out.extend_from_slice(&body);
    out
}

fn push_chunk(buf: &mut Vec<u8>, fourcc: &[u8; 4], data: &[u8]) {
    buf.extend_from_slice(fourcc);
    buf.extend_from_slice(&(data.len() as u32).to_le_bytes());
    buf.extend_from_slice(data);
    if data.len() & 1 == 1 {
        buf.push(0);
    }
}

fn diff_rect(w: u32, h: u32, prev: &[u8], cur: &[u8]) -> Option<(u32, u32, u32, u32)> {
    let w = w as usize;
    let rb = w * 4;
    let (mut x0, mut x1, mut y0, mut y1) = (usize::MAX, 0usize, usize::MAX, 0usize);
    for y in 0..h as usize {
        let a = &prev[y * rb..(y + 1) * rb];
        let b = &cur[y * rb..(y + 1) * rb];
        if a == b {
            continue;
        }
        let f = (0..w).find(|&x| a[x * 4..x * 4 + 4] != b[x * 4..x * 4 + 4]).unwrap();
        let l = (0..w).rfind(|&x| a[x * 4..x * 4 + 4] != b[x * 4..x * 4 + 4]).unwrap();
        x0 = x0.min(f);
        x1 = x1.max(l);
        if y0 == usize::MAX {
            y0 = y;
        }
        y1 = y;
    }
    if y0 == usize::MAX {
        return None;
    }
    Some((x0 as u32, y0 as u32, (x1 - x0 + 1) as u32, (y1 - y0 + 1) as u32))
}

fn crop(w: u32, rgba: &[u8], x: u32, y: u32, rw: u32, rh: u32) -> Vec<u8> {
    let (w, x, y, rw, rh) = (w as usize, x as usize, y as usize, rw as usize, rh as usize);
    let mut o = Vec::with_capacity(rw * rh * 4);
    for r in y..y + rh {
        o.extend_from_slice(&rgba[(r * w + x) * 4..(r * w + x + rw) * 4]);
    }
    o
}

#[derive(Default)]
struct EncStats {
    secs: f64,
    max_chunk_secs: f64,
    peak_heap: usize,
    px: u64,
}

/// One chunk, timed and heap-measured, panics caught.
fn timed_chunk(enc: Enc, w: u32, h: u32, rgba: &[u8], st: &mut EncStats) -> Result<Vec<u8>, String> {
    let t = Instant::now();
    let (r, heap) = measure_heap(|| {
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| encode_chunk(enc, w, h, rgba)))
    });
    let s = t.elapsed().as_secs_f64();
    st.secs += s;
    st.max_chunk_secs = st.max_chunk_secs.max(s);
    st.peak_heap = st.peak_heap.max(heap);
    st.px += (w as u64) * (h as u64);
    match r {
        Ok(x) => x,
        Err(p) => Err(format!(
            "PANIC {}",
            p.downcast_ref::<String>().cloned().or(p.downcast_ref::<&str>().map(|s| s.to_string())).unwrap_or_default()
        )),
    }
}

/// The whole file, exactly as `encode_animated_webp_streaming` lays it out, with `enc` per chunk.
fn encode_file(enc: Enc, sw: u32, sh: u32, frames: &[(Vec<u8>, u32)], scale: u32, st: &mut EncStats) -> Result<Vec<u8>, String> {
    if matches!(enc, Enc::Ship) {
        let t = Instant::now();
        let r = makapix_codec::encode_animated_webp_with(sw, sh, frames, scale, &mut |_, _| true).map_err(|e| e.to_string());
        st.secs = t.elapsed().as_secs_f64();
        return r;
    }
    let up = |w: u32, h: u32, rgba: &[u8]| makapix_codec::upscale_nearest(w, h, rgba, scale);
    let (w, h) = (sw * scale, sh * scale);
    if frames.len() == 1 {
        let c = timed_chunk(enc, w, h, &up(sw, sh, &frames[0].0), st)?;
        return Ok(riff_still(&c));
    }
    struct F { c: Vec<u8>, d: u32, x: u32, y: u32, w: u32, h: u32 }
    let mut out: Vec<F> = Vec::new();
    let mut prev: Option<&[u8]> = None;
    for (rgba, dur_us) in frames {
        let d = (dur_us / 1000).max(1);
        let (mut sx, mut sy, mut rw, mut rh) = match prev {
            None => (0, 0, sw, sh),
            Some(p) => match diff_rect(sw, sh, p, rgba) {
                Some(r) => r,
                None => {
                    let c = timed_chunk(enc, 1, 1, &rgba[0..4], st)?;
                    out.push(F { c, d, x: 0, y: 0, w: 1, h: 1 });
                    prev = Some(rgba);
                    continue;
                }
            },
        };
        if (sx * scale) % 2 == 1 { sx -= 1; rw += 1; }
        if (sy * scale) % 2 == 1 { sy -= 1; rh += 1; }
        let sub = if (rw, rh) == (sw, sh) { up(sw, sh, rgba) } else { up(rw, rh, &crop(sw, rgba, sx, sy, rw, rh)) };
        let c = timed_chunk(enc, rw * scale, rh * scale, &sub, st)?;
        out.push(F { c, d, x: sx * scale, y: sy * scale, w: rw * scale, h: rh * scale });
        prev = Some(rgba);
    }
    let mut body = Vec::new();
    let mut vp8x = vec![0x12, 0, 0, 0];
    vp8x.extend_from_slice(&(w - 1).to_le_bytes()[0..3]);
    vp8x.extend_from_slice(&(h - 1).to_le_bytes()[0..3]);
    push_chunk(&mut body, b"VP8X", &vp8x);
    push_chunk(&mut body, b"ANIM", &[0, 0, 0, 0, 0, 0]);
    for f in &out {
        let mut a = Vec::new();
        a.extend_from_slice(&(f.x / 2).to_le_bytes()[0..3]);
        a.extend_from_slice(&(f.y / 2).to_le_bytes()[0..3]);
        a.extend_from_slice(&(f.w - 1).to_le_bytes()[0..3]);
        a.extend_from_slice(&(f.h - 1).to_le_bytes()[0..3]);
        a.extend_from_slice(&f.d.to_le_bytes()[0..3]);
        a.push(0x02);
        push_chunk(&mut a, b"VP8L", &f.c);
        push_chunk(&mut body, b"ANMF", &a);
    }
    let mut file = b"RIFF".to_vec();
    file.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes());
    file.extend_from_slice(b"WEBP");
    file.extend_from_slice(&body);
    Ok(file)
}

// ───────────────────────────── verification ─────────────────────────────

/// Equal as displayed: pixels with alpha 0 on both sides match whatever their RGB.
fn visible_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.chunks_exact(4).zip(b.chunks_exact(4)).all(|(p, q)| p == q || (p[3] == 0 && q[3] == 0))
}

/// Decode with the app's own importer (image / image-webp decoder). Returns (visible, strict).
fn verify_codec(file: &[u8], expect: &[Vec<u8>]) -> (bool, bool) {
    match makapix_codec::decode(file) {
        Ok(fr) if fr.len() == expect.len() => (
            fr.iter().zip(expect).all(|(f, e)| visible_eq(&f.rgba, e)),
            fr.iter().zip(expect).all(|(f, e)| &f.rgba == e),
        ),
        _ => (false, false),
    }
}

/// Decode with libwebp (what Skia, and so the app's feed and browsers, use). Visible equality.
#[cfg(feature = "reference")]
fn verify_libwebp(file: &[u8], expect: &[Vec<u8>], w: u32, h: u32) -> bool {
    use libwebp_sys::*;
    unsafe {
        if expect.len() == 1 {
            let (mut ow, mut oh) = (0i32, 0i32);
            let p = WebPDecodeRGBA(file.as_ptr(), file.len(), &mut ow, &mut oh);
            if p.is_null() {
                return false;
            }
            let ok = ow as u32 == w && oh as u32 == h && visible_eq(std::slice::from_raw_parts(p, (w * h * 4) as usize), &expect[0]);
            WebPFree(p as *mut _);
            return ok;
        }
        let data = WebPData { bytes: file.as_ptr(), size: file.len() };
        let mut opt: WebPAnimDecoderOptions = std::mem::zeroed();
        if WebPAnimDecoderOptionsInit(&mut opt) == 0 {
            return false;
        }
        opt.color_mode = WEBP_CSP_MODE::MODE_RGBA;
        opt.use_threads = 0;
        let dec = WebPAnimDecoderNew(&data, &opt);
        if dec.is_null() {
            return false;
        }
        let mut ok = true;
        let mut i = 0usize;
        while WebPAnimDecoderHasMoreFrames(dec) != 0 {
            let mut buf: *mut u8 = std::ptr::null_mut();
            let mut ts = 0i32;
            if WebPAnimDecoderGetNext(dec, &mut buf, &mut ts) == 0 || i >= expect.len() {
                ok = false;
                break;
            }
            if !visible_eq(std::slice::from_raw_parts(buf, (w * h * 4) as usize), &expect[i]) {
                ok = false;
            }
            i += 1;
        }
        WebPAnimDecoderDelete(dec);
        ok && i == expect.len()
    }
}
#[cfg(not(feature = "reference"))]
fn verify_libwebp(_: &[u8], _: &[Vec<u8>], _: u32, _: u32) -> bool {
    false
}

// ───────────────────────────── driver ─────────────────────────────

fn arg(args: &[String], k: &str) -> Option<String> {
    args.iter().position(|a| a == k).and_then(|i| args.get(i + 1).cloned())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let corpus = &args[1];
    let out_csv = &args[2];
    let scale: u32 = arg(&args, "--scale").map(|s| s.parse().unwrap()).unwrap_or(1);
    let configs: Vec<String> = arg(&args, "--configs")
        .unwrap_or_else(|| "iw,iw-nopred,wr0,wr3,wr6,ox0,ox2,ox4,gamut".into())
        .split(',')
        .map(String::from)
        .collect();
    let only: Option<HashSet<String>> = arg(&args, "--only").map(|s| s.split(',').map(String::from).collect());
    let threads: usize = arg(&args, "--threads").map(|s| s.parse().unwrap()).unwrap_or(8);
    let dump = arg(&args, "--dump");
    let verify = !args.iter().any(|a| a == "--no-verify");

    let mut files: Vec<std::path::PathBuf> = std::fs::read_dir(corpus)
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| {
            let stem = p.file_stem().unwrap().to_string_lossy().to_string();
            only.as_ref().map_or(true, |o| o.contains(&stem))
        })
        .collect();
    files.sort_by_key(|p| std::cmp::Reverse(std::fs::metadata(p).unwrap().len()));

    let header = "sqid,w,h,frames,colors,src_bytes,config,scale,out_bytes,enc_secs,max_chunk_secs,peak_heap,encoded_px,ok_codec,strict_codec,ok_libwebp,det,replica,sha256,error";
    let rows = Mutex::new(Vec::<String>::new());
    let next = AtomicUsize::new(0);
    let done = AtomicUsize::new(0);
    let started = Instant::now();
    let csv = Mutex::new({
        let mut f = std::fs::File::create(out_csv).unwrap();
        writeln!(f, "{header}").unwrap();
        f
    });
    std::thread::scope(|s| {
        for _ in 0..threads {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::SeqCst);
                if i >= files.len() {
                    break;
                }
                let path = &files[i];
                let sqid = path.file_stem().unwrap().to_string_lossy().to_string();
                let src = std::fs::read(path).unwrap();
                let dec = match makapix_codec::decode(&src) {
                    Ok(d) => d,
                    Err(e) => {
                        eprintln!("{sqid}: decode failed {e:?}");
                        continue;
                    }
                };
                let (sw, sh) = (dec[0].w, dec[0].h);
                let frames: Vec<(Vec<u8>, u32)> = dec.into_iter().map(|f| (f.rgba, f.duration_us)).collect();
                let colors = {
                    let mut set = HashSet::new();
                    for (f, _) in &frames {
                        for p in f.chunks_exact(4) {
                            set.insert(u32::from_le_bytes(p.try_into().unwrap()));
                        }
                    }
                    set.len()
                };
                let expect: Vec<Vec<u8>> = if verify {
                    frames.iter().map(|(f, _)| makapix_codec::upscale_nearest(sw, sh, f, scale)).collect()
                } else {
                    Vec::new()
                };
                for cfg in &configs {
                    let enc = parse_enc(cfg);
                    let mut st = EncStats::default();
                    let r = encode_file(enc, sw, sh, &frames, scale, &mut st);
                    let (row_tail, file) = match r {
                        Err(e) => (format!(",,,,,,{}", e.replace(',', ";").replace('\n', " ")), None),
                        Ok(file) => {
                            let (okc, strict) = if verify { verify_codec(&file, &expect) } else { (false, false) };
                            let okl = verify && verify_libwebp(&file, &expect, sw * scale, sh * scale);
                            // Determinism: re-encode frame 0 and compare.
                            let f0 = makapix_codec::upscale_nearest(sw, sh, &frames[0].0, scale);
                            let a = encode_chunk(enc, sw * scale, sh * scale, &f0);
                            let b = encode_chunk(enc, sw * scale, sh * scale, &f0);
                            let det = matches!((&a, &b), (Ok(x), Ok(y)) if x == y);
                            // The replica must equal the shipped muxer for the shipped encoder:
                            // image-webp until ADR 0097, oxideav-webp method 0 since.
                            let replica = if matches!(enc, Enc::Ox(0)) {
                                let mine: Vec<(Vec<u8>, u32)> = frames.clone();
                                let theirs = makapix_codec::encode_animated_webp_with(sw, sh, &mine, scale, &mut |_, _| true).unwrap();
                                if theirs == file { "same" } else { "DIFF" }
                            } else {
                                ""
                            };
                            let sha = format!("{:x}", Sha256::digest(&file));
                            (format!(",{okc},{strict},{okl},{det},{replica},{sha},"), Some(file))
                        }
                    };
                    let out_bytes = file.as_ref().map(|f| f.len().to_string()).unwrap_or_default();
                    if let (Some(d), Some(f)) = (&dump, &file) {
                        std::fs::write(format!("{d}/{sqid}.{cfg}.x{scale}.webp"), f).unwrap();
                    }
                    let row = format!(
                        "{sqid},{sw},{sh},{},{colors},{},{cfg},{scale},{out_bytes},{:.6},{:.6},{},{}{row_tail}",
                        frames.len(),
                        src.len(),
                        st.secs,
                        st.max_chunk_secs,
                        st.peak_heap,
                        st.px
                    );
                    writeln!(csv.lock().unwrap(), "{row}").unwrap();
                    rows.lock().unwrap().push(row);
                }
                let n = done.fetch_add(1, Ordering::SeqCst) + 1;
                eprintln!("[{n}/{}] {sqid} {}x{}x{} {:.0}s", files.len(), sw, sh, frames.len(), started.elapsed().as_secs_f64());
            });
        }
    });
    let _ = std::io::stderr().flush();
    let _ = Cursor::new(());
}
