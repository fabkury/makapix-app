//! The document model: `Document` → `Frame` → `Layer`, plus palettes and animation
//! settings (SPEC §7, §14, §15). Frames are **pure content** (history lives at the
//! document level, §10) so structural snapshots are copy-on-write cheap.

use crate::buffer::{RgbaBuffer, Tile};
use crate::color::Rgba8;
use crate::fx::{self, Effect};
use crate::geom::{IRect, Point, Size, GUTTER_MAX};
use crate::history::History;
use crate::live::Live;
use crate::selection::Mask;
use crate::util::{Hash, Hasher, IdGen};
use std::borrow::Cow;
use std::sync::Arc;

pub const MAX_FRAMES: usize = 1024;
/// Per-frame layer cap (64 until 2026-09-14 — ADR 0032). The `.mkpx` wire field is `u16`, so the
/// raise is not a format change; older readers refuse a file over 64 as `Corrupt("layer count")`.
pub const MAX_LAYERS: usize = 128;

/// Document memory budget on **unique tile payload** (Arc-deduped materialized tiles × 4096 B) —
/// the joint limit the per-axis frame/layer/canvas caps never provided. Sized from the memlab
/// study (SPEC §8.2b, `docs/memlab/REPORT.md`): Android's ~4 KiB allocator size class aborts the
/// process near 1 GiB, so hard 320 MiB + the 96 MiB history budget + the post-M4 save transient
/// stay under it with ~2× margin. Unique (not multiplicity) payload so COW-shared duplicate
/// frames — the normal animation workflow — stay effectively free.
pub const MEM_SOFT_BUDGET: usize = 256 * 1024 * 1024;
/// Above this, mutations are rolled back / refused (`Session` chokepoints) and `.mkpx` files are
/// refused at load. Uniform across platforms so any document a device can create, every other
/// device can open.
pub const MEM_HARD_BUDGET: usize = 320 * 1024 * 1024;
pub const MIN_DURATION_US: u32 = 16_667; // ≈ 1/60 s
pub const MAX_DURATION_US: u32 = 4_000_000; // 4000 ms (1000 ms until 2026-12-09, ADR 0085)
pub const DEFAULT_DURATION_US: u32 = 100_000; // 100 ms

/// Per-layer blend mode. The explicit discriminants ARE the `.mkpx` wire bytes (format spec
/// §12.2 table) and the conditional content-hash byte — never renumber, only append.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum BlendMode {
    #[default]
    Normal = 0,
    Multiply = 1,
    Screen = 2,
    Overlay = 3,
    Darken = 4,
    Lighten = 5,
    Addition = 6,
    Subtract = 7,
    Difference = 8,
    Exclusion = 9,
    HardLight = 10,
}

impl BlendMode {
    /// Wire byte → mode; unknown (future/corrupt) degrades to `Normal` (spec §8, §19).
    pub fn from_u8(b: u8) -> BlendMode {
        match b {
            1 => BlendMode::Multiply,
            2 => BlendMode::Screen,
            3 => BlendMode::Overlay,
            4 => BlendMode::Darken,
            5 => BlendMode::Lighten,
            6 => BlendMode::Addition,
            7 => BlendMode::Subtract,
            8 => BlendMode::Difference,
            9 => BlendMode::Exclusion,
            10 => BlendMode::HardLight,
            _ => BlendMode::Normal,
        }
    }

    /// Canonical token — the DSL argument and probe JSON value ("HardLight"; UIs may render
    /// a spaced display name).
    pub fn name(self) -> &'static str {
        match self {
            BlendMode::Normal => "Normal",
            BlendMode::Multiply => "Multiply",
            BlendMode::Screen => "Screen",
            BlendMode::Overlay => "Overlay",
            BlendMode::Darken => "Darken",
            BlendMode::Lighten => "Lighten",
            BlendMode::Addition => "Addition",
            BlendMode::Subtract => "Subtract",
            BlendMode::Difference => "Difference",
            BlendMode::Exclusion => "Exclusion",
            BlendMode::HardLight => "HardLight",
        }
    }

    /// Strict token parse for the DSL (`None` on unknown — the DSL errors; the wire is
    /// tolerant via [`Self::from_u8`]). Keep the asymmetry: scripts should fail loudly,
    /// files should degrade gracefully.
    pub fn from_name(s: &str) -> Option<BlendMode> {
        Some(match s {
            "Normal" => BlendMode::Normal,
            "Multiply" => BlendMode::Multiply,
            "Screen" => BlendMode::Screen,
            "Overlay" => BlendMode::Overlay,
            "Darken" => BlendMode::Darken,
            "Lighten" => BlendMode::Lighten,
            "Addition" => BlendMode::Addition,
            "Subtract" => BlendMode::Subtract,
            "Difference" => BlendMode::Difference,
            "Exclusion" => BlendMode::Exclusion,
            "HardLight" => BlendMode::HardLight,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum LoopMode {
    #[default]
    Loop,
    Once,
    PingPong,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct AnimSettings {
    pub loop_mode: LoopMode,
}

/// A layer's **look**: its pixels with its Effects applied (ADR 0064), cached. `key` names the
/// exact inputs it was computed from, so a stale cache is never shown: [`Layer::shown`] checks it
/// and recomputes on a mismatch. The cache is therefore an optimization only; nothing depends on
/// it being refreshed at the right moment.
#[derive(Clone)]
pub struct Look {
    key: Hash,
    pub buf: RgbaBuffer,
}

/// The canvas window of a layer buffer, in its own (storage) coordinates.
fn canvas_of(buf: &RgbaBuffer) -> IRect {
    let g = Document::gutter_of_storage(buf.width(), buf.height());
    IRect::new(g.x, g.y, buf.width() - 2 * g.x as u32, buf.height() - 2 * g.y as u32)
}

#[derive(Clone)]
pub struct Layer {
    pub id: u32,
    pub name: String,
    pub visible: bool,
    pub locked: bool,
    pub opacity: u8,
    pub blend: BlendMode,
    pub pixels: RgbaBuffer,
    /// The layer's Effects, applied in order to `pixels` to make what the frame shows (ADR 0064).
    /// At most [`fx::MAX_EFFECTS`]. Empty for almost every layer, which then costs nothing.
    pub effects: Vec<Effect>,
    /// What a Live layer holds (ADR 0064): the settings its `pixels` are drawn from. `None` for
    /// a Pixel layer, which is every layer that is not a Live layer.
    pub live: Option<Live>,
    /// Cached look; `None` when no Effect is switched on or the cache was never filled. Written
    /// only by [`Layer::refresh_look`]. Not content: never hashed, never saved.
    pub look: Option<Look>,
}

impl Layer {
    pub fn new(id: u32, size: Size, name: impl Into<String>) -> Self {
        Layer {
            id,
            name: name.into(),
            visible: true,
            locked: false,
            opacity: 255,
            blend: BlendMode::Normal,
            pixels: RgbaBuffer::from_size(size),
            effects: Vec::new(),
            live: None,
            look: None,
        }
    }

    /// Redraw a Live layer's pixels from its settings, when the engine can draw them itself
    /// (a shape or a line). `canvas` is the canvas window in storage coordinates.
    pub fn render_live(&mut self, canvas: IRect) {
        if let Some(px) = self.live.as_ref().and_then(|l| l.render(self.pixels.size(), canvas)) {
            self.pixels = px;
        }
    }

    /// Move a Live layer by shifting its settings. Returns true when the pixels were redrawn
    /// from them (a kind the engine draws), so the caller must not also shift the pixels;
    /// false for a Pixel layer, or a Live kind whose pixels the caller shifts itself.
    pub fn move_live(&mut self, dx: i32, dy: i32, canvas: IRect) -> bool {
        let Some(live) = &mut self.live else { return false };
        live.translate(dx, dy);
        if !live.engine_drawn() {
            return false;
        }
        self.render_live(canvas);
        true
    }

    /// Make this a Pixel layer that looks the same (ADR 0064): the settings go, the pixels stay.
    /// A Transform that was going into a Shape's settings (ADR 0072) is spent here: the pixels
    /// become the figure as it was shown, and the Transform leaves the list, since resampling
    /// those pixels by it would show something else.
    pub fn rasterize(&mut self) {
        if let Some((i, px)) = self.folded_pixels() {
            self.pixels = px;
            self.effects.remove(i);
        }
        self.live = None;
    }

    /// A Shape layer whose Transform goes into the shape's settings instead of resampling its
    /// pixels (ADR 0072): the figure to draw, and where that Transform sits in the list. `None`
    /// for every other layer, and when the Transform is off, changes nothing, or is one a
    /// figure cannot take (see [`ShapeSpec::transformed`](crate::live::ShapeSpec::transformed)).
    fn folded(&self) -> Option<(usize, Live)> {
        let live = self.live.as_ref().filter(|l| l.engine_drawn())?;
        let (i, t) = self.effects.iter().enumerate().find_map(|(i, e)| match &e.kind {
            fx::EffectKind::Transform(t) if e.on => Some((i, t)),
            _ => None,
        })?;
        if t.is_identity() {
            return None;
        }
        Some((i, live.transformed(t)?))
    }

    /// The pixels [`folded`](Self::folded) draws, with the place of the Transform that went into them.
    fn folded_pixels(&self) -> Option<(usize, RgbaBuffer)> {
        let (i, live) = self.folded()?;
        Some((i, live.render(self.pixels.size(), canvas_of(&self.pixels))?))
    }

    /// The look, computed: the pixels with every Effect that is on. For a Shape layer with a
    /// Transform the figure is drawn afresh where the Transform puts it, and the other Effects
    /// are laid on that, each in its place in the list.
    fn build_look(&self) -> RgbaBuffer {
        match self.folded_pixels() {
            Some((i, px)) => fx::apply_but(&px, &self.effects, i),
            None => fx::apply(&self.pixels, &self.effects),
        }
    }

    /// Whether the frame shows something other than this layer's own pixels: any Effect on.
    pub fn has_look(&self) -> bool {
        fx::any_on(&self.effects)
    }

    /// Names the inputs of the look: the pixels and the Effect list.
    fn look_key(&self) -> Hash {
        let mut h = Hasher::new();
        h.write(&self.pixels.content_hash().to_le_bytes());
        fx::hash_into(&self.effects, &mut h);
        // A Shape's Transform works on its settings, and two shapes can share pixels while
        // differing in what lies past the canvas edge.
        if let Some(live) = self.live.as_ref().filter(|l| l.engine_drawn()) {
            let spec = live.spec();
            h.write(&[0xFD]);
            h.write(spec.as_bytes());
        }
        h.finish()
    }

    /// What the frame shows for this layer: the pixels, or the look when an Effect is on. Borrowed
    /// whenever possible (no Effect, or a fresh cache); computed on the spot otherwise, e.g. for a
    /// preview clone whose pixels were just repainted.
    pub fn shown(&self) -> Cow<'_, RgbaBuffer> {
        if !self.has_look() {
            return Cow::Borrowed(&self.pixels);
        }
        match &self.look {
            Some(l) if l.key == self.look_key() => Cow::Borrowed(&l.buf),
            _ => Cow::Owned(self.build_look()),
        }
    }

    /// The look of `pixels` standing in for this layer's own: what the frame would show if the
    /// layer held them. For previews that paint over the layer without touching it (a live coat).
    pub fn shown_with(&self, pixels: &RgbaBuffer) -> RgbaBuffer {
        fx::apply(pixels, &self.effects)
    }

    /// Bring the cached look up to date. Returns whether anything was recomputed or dropped.
    pub fn refresh_look(&mut self) -> bool {
        if !self.has_look() {
            return self.look.take().is_some();
        }
        let key = self.look_key();
        if self.look.as_ref().is_some_and(|l| l.key == key) {
            return false;
        }
        self.look = Some(Look { key, buf: self.build_look() });
        true
    }

    /// Names what a thumbnail of this layer alone shows: the pixels, and the Effects when any
    /// is on. Name, visibility, lock, and opacity play no part, so changing them never
    /// invalidates a cached thumbnail.
    pub fn thumb_hash(&self) -> Hash {
        if self.has_look() {
            self.look_key()
        } else {
            self.pixels.content_hash()
        }
    }

    /// Paint the look into the pixels and empty the Effect list (ADR 0064): the frame shows the
    /// same thing before and after. What `ApplyEffects` and every merge do to a layer.
    pub fn bake_effects(&mut self) {
        if self.has_look() {
            self.pixels = self.shown().into_owned();
        }
        self.effects.clear();
        self.look = None;
        self.live = None; // painted-in Effects are pixels the settings could not redraw
    }

    /// Every buffer this layer keeps alive, for memory accounting: the pixels and the cached look.
    pub fn buffers(&self) -> impl Iterator<Item = &RgbaBuffer> {
        std::iter::once(&self.pixels).chain(self.look.as_ref().map(|l| &l.buf))
    }
    pub fn content_hash(&self) -> Hash {
        let mut h = Hasher::new();
        h.write(self.name.as_bytes());
        h.write(&[self.visible as u8, self.locked as u8, self.opacity]);
        // Conditional inclusion (format spec §12.2): semantic fields added after v10 shipped
        // join the hash only when non-default, so every document that doesn't use them keeps
        // its historical hash. `blend` is the first such field — its wire byte (the enum's
        // explicit discriminant, table in §12.2) is appended iff != Normal.
        if self.blend != BlendMode::Normal {
            h.write(&[self.blend as u8]);
        }
        // Effects (ADR 0064) join the same way: only a layer that has any is hashed with them.
        // The 0xFE lead byte keeps the stream unambiguous (a blend byte is never above 10).
        if !self.effects.is_empty() {
            h.write(&[0xFE]);
            fx::hash_into(&self.effects, &mut h);
        }
        // And what a Live layer holds: its spec, behind a 0xFD lead byte.
        if let Some(live) = &self.live {
            let spec = live.spec();
            h.write(&[0xFD]);
            h.write_u32(spec.len() as u32);
            h.write(spec.as_bytes());
        }
        let ph = self.pixels.content_hash();
        h.write(&ph.to_le_bytes());
        h.finish()
    }
}

#[derive(Clone)]
pub struct Frame {
    pub id: u32,
    pub duration_us: u32,
    pub layers: Vec<Layer>,
    pub active_layer: usize,
    /// A hidden frame stays in the roll and is left out of the animation: playback, onion skin
    /// and every animated output skip it (ADR 0082). It is edited like any other frame. A roll
    /// always keeps at least one frame that is not hidden.
    pub hidden: bool,
}

impl Frame {
    pub fn content_hash(&self) -> Hash {
        let mut h = Hasher::new();
        h.write_u32(self.duration_us);
        for l in &self.layers {
            h.write(&l.content_hash().to_le_bytes());
        }
        // Joins the hash only when set, so a roll without hidden frames hashes as it always did.
        if self.hidden {
            h.write(&[0xFC]);
        }
        h.finish()
    }
    /// The time this frame takes in the animation: its duration, or nothing when it is hidden.
    pub fn play_us(&self) -> u64 {
        if self.hidden {
            0
        } else {
            self.duration_us as u64
        }
    }
    pub fn active_layer(&self) -> &Layer {
        &self.layers[self.active_layer]
    }
    pub fn active_layer_mut(&mut self) -> &mut Layer {
        &mut self.layers[self.active_layer]
    }
    pub fn layer(&self, i: usize) -> &Layer {
        &self.layers[i]
    }
    pub fn layer_mut(&mut self, i: usize) -> &mut Layer {
        &mut self.layers[i]
    }
    pub fn layer_index_by_id(&self, id: u32) -> Option<usize> {
        self.layers.iter().position(|l| l.id == id)
    }

    /// Bring every layer's cached look up to date (ADR 0064). Cheap when nothing changed: a layer
    /// without Effects is one emptiness test, one with them a memoized hash compare.
    pub fn refresh_looks(&mut self) {
        for l in self.layers.iter_mut() {
            if !l.effects.is_empty() || l.look.is_some() {
                l.refresh_look();
            }
        }
    }

    /// Whether any layer's look is missing or out of date.
    pub fn looks_stale(&self) -> bool {
        self.layers.iter().any(|l| match (&l.look, l.has_look()) {
            (None, false) => false,
            (Some(k), true) => k.key != l.look_key(),
            _ => true,
        })
    }

    /// Drop every cached look, for a snapshot that should not keep derived tiles alive.
    pub fn drop_looks(&mut self) {
        for l in self.layers.iter_mut() {
            l.look = None;
        }
    }
}

/// Bring the looks of `frames` up to date (only frame `only`, when given) while keeping what
/// the document holds within `hard` bytes. Returns `(within, changed)`.
///
/// Looks are derived tiles, and a few bytes of settings can ask for a great many of them (a
/// 16x Transform on every layer of every frame). Building them all and reading the budget
/// afterwards would let a small file, or one Paste effects, hold a gigabyte for a moment: past
/// Android's allocator wall that is a crash, not a refusal. So the bytes are counted as the
/// looks are made, and the building stops the moment the document would cross `hard`; the
/// looks not built stay absent (a layer without a cached look still shows right, it is
/// computed when read). `within` is false then, and the caller refuses or rolls back.
///
/// Layers that show the same thing (same pixels, same Effects) share one look.
pub fn refresh_looks_within(frames: &mut [Frame], only: Option<usize>, hard: usize) -> (bool, bool) {
    let wanted = |i: usize| only.is_none_or(|o| o == i);
    if !frames.iter().enumerate().any(|(i, f)| wanted(i) && f.looks_stale()) {
        return (true, false); // the common case: nothing to do, nothing walked
    }
    // What the document already holds: every tile once, and the looks that are current (kept
    // by key, to be shared).
    let mut seen: std::collections::HashSet<*const Tile> = std::collections::HashSet::new();
    let mut held = 0usize;
    let mut by_key: std::collections::BTreeMap<Hash, RgbaBuffer> = std::collections::BTreeMap::new();
    let count = |buf: &RgbaBuffer, seen: &mut std::collections::HashSet<*const Tile>, held: &mut usize| {
        *held += buf.tile_table_bytes();
        buf.visit_tile_arcs(&mut |t| {
            if seen.insert(Arc::as_ptr(t)) {
                *held += std::mem::size_of::<Tile>();
            }
        });
    };
    for l in frames.iter().flat_map(|f| f.layers.iter()) {
        count(&l.pixels, &mut seen, &mut held);
        if let Some(k) = &l.look {
            if l.has_look() && k.key == l.look_key() {
                count(&k.buf, &mut seen, &mut held);
                by_key.entry(k.key).or_insert_with(|| k.buf.clone());
            }
        }
    }
    let (mut within, mut changed) = (true, false);
    for (i, f) in frames.iter_mut().enumerate() {
        if !wanted(i) {
            continue;
        }
        for l in f.layers.iter_mut() {
            if !l.has_look() {
                changed |= l.look.take().is_some();
                continue;
            }
            let key = l.look_key();
            if l.look.as_ref().is_some_and(|k| k.key == key) {
                continue;
            }
            changed = true;
            l.look = None;
            if !within {
                continue;
            }
            let buf = match by_key.get(&key) {
                Some(b) => b.clone(),
                None => {
                    let b = l.build_look();
                    by_key.insert(key, b.clone());
                    b
                }
            };
            count(&buf, &mut seen, &mut held);
            if held > hard {
                within = false; // this one is dropped too: it is what crossed the line
                continue;
            }
            l.look = Some(Look { key, buf });
        }
    }
    (within, changed)
}

/// Hard cap on palettes per document — kept in lockstep with the `.mkpx` loader's UPAL bound
/// (io.rs), so an in-memory document can never grow past what the loader will accept back.
pub const MAX_PALETTES: usize = 256;

/// Cap on colors a palette is meant to hold; the `used_colors` query aborts past this many
/// uniques rather than enumerate a photographic image.
pub const MAX_PALETTE_COLORS: usize = 256;

#[derive(Clone)]
pub struct Palette {
    pub name: String,
    pub colors: Vec<Rgba8>,
    /// Optional per-entry display names, kept in lockstep with `colors` (always the same
    /// length; `None` = unnamed). Names belong to the *slot*: they follow their entry through
    /// swap/sort/duplicate/remove and survive an in-place color edit.
    pub color_names: Vec<Option<String>>,
    /// Which palette this is, for as long as the process lives: a Palettize effect follows a
    /// palette by this, so it keeps following through a reorder and through an undo that
    /// restores an older copy of the effect (palettes themselves are outside undo). Never
    /// saved and never hashed; a copy of a palette that is to be a palette of its own takes a
    /// fresh one ([`Palette::fresh_uid`]).
    pub uid: u64,
}

static NEXT_PALETTE_UID: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);

impl Palette {
    /// A palette with all entries unnamed — the invariant-preserving constructor every
    /// creation site should use.
    pub fn new(name: impl Into<String>, colors: Vec<Rgba8>) -> Palette {
        let color_names = vec![None; colors.len()];
        Palette { name: name.into(), colors, color_names, uid: Palette::fresh_uid() }
    }

    /// A uid no other palette of this process has.
    pub fn fresh_uid() -> u64 {
        NEXT_PALETTE_UID.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    }

    pub fn default_palette() -> Palette {
        // Pure black + white up front (instantly reachable in the palette strip; 2026-08-30),
        // then a compact, useful default ramp (DawnBringer-ish 16). Only NEW documents see this —
        // saved `.mkpx` files carry their own palettes.
        let hex = [
            "#000000", "#ffffff", // pure black + pure white
            "#140c1c", "#442434", "#30346d", "#4e4a4e", "#854c30", "#346524", "#d04648", "#757161",
            "#597dce", "#d27d2c", "#8595a1", "#6daa2c", "#d2aa99", "#6dc2ca", "#dad45e", "#deeed6",
        ];
        Palette::new("Default", hex.iter().filter_map(|h| Rgba8::from_hex(h)).collect())
    }
}

pub struct Document {
    /// The **canvas**: the editable, exported, user-facing dimensions (1..=512). This is what
    /// almost every site means by "size". Distinct from [`storage`](Self::storage), which also
    /// includes the off-canvas **gutter** where moved pixels are preserved (SPEC §8, §15).
    pub size: Size,
    pub frames: Vec<Frame>,
    pub active_frame: usize,
    pub palettes: Vec<Palette>,
    pub active_palette: usize,
    pub anim: AnimSettings,
    pub history: History,
    pub frame_ids: IdGen,
    pub layer_ids: IdGen,
    /// The current selection mask, document-sized (its `w/h` always match `size`). `None` means
    /// "no selection" (ops act on the whole layer). Invariant: `Some` always holds a **non-empty**
    /// mask — writers normalize an all-clear result to `None` via [`Mask::nonempty`], so "zero
    /// pixels selected" and "no selection" are one state. Promoted from editor state into the document so
    /// it participates in undo/redo (each [`History`] record carries the mask transition) and in
    /// `.mkpx` serialization (crash safety). COW-shared via `Arc`: a pixel-only edit reuses the same
    /// `Arc` for its before/after snapshot, so recording it costs only a pointer clone. The combine
    /// *mode* (Replace/Add/…) stays on `Session` as a transient tool setting — not persisted/undone.
    pub selection: Option<Arc<Mask>>,
}

impl Document {
    pub fn new(w: u16, h: u16) -> Document {
        let size = Size::new(w, h);
        let margin = Document::gutter_for(size);
        let storage = Size::new(size.w + 2 * margin.w, size.h + 2 * margin.h);
        let mut frame_ids = IdGen::default();
        let mut layer_ids = IdGen::default();
        let l0 = Layer::new(layer_ids.alloc(), storage, "Layer 1");
        let f0 = Frame {
            id: frame_ids.alloc(),
            duration_us: DEFAULT_DURATION_US,
            layers: vec![l0],
            active_layer: 0,
            hidden: false,
        };
        Document {
            size,
            frames: vec![f0],
            active_frame: 0,
            palettes: vec![Palette::default_palette()],
            active_palette: 0,
            anim: AnimSettings::default(),
            history: History::new(),
            frame_ids,
            layer_ids,
            selection: None,
        }
    }

    /// Deep-enough clone for replay checkpoints (`session/checkpoint.rs`). `Document`
    /// deliberately does not derive `Clone` — this named method keeps accidental deep
    /// copies out of ordinary code paths. Frames and the selection are COW `Arc` bumps;
    /// palettes are deep (bounded 256×256); history clones shallowly (records share tile
    /// `Arc`s). `frame_ids`/`layer_ids` are LOAD-BEARING: history records resolve targets
    /// by id, so the generators must travel with the snapshot or ids allocated after a
    /// restore could collide with ids surviving inside cloned history records.
    pub(crate) fn checkpoint_clone(&self) -> Document {
        Document {
            size: self.size,
            frames: self.frames.clone(),
            active_frame: self.active_frame,
            palettes: self.palettes.clone(),
            active_palette: self.active_palette,
            anim: self.anim,
            history: self.history.clone(),
            frame_ids: self.frame_ids.clone(),
            layer_ids: self.layer_ids.clone(),
            selection: self.selection.clone(),
        }
    }

    /// What a save needs of the document and nothing more: everything but the history. Cheap (the
    /// pixels are shared), and independent of the document from then on, so it can be encoded on
    /// another thread while the artist keeps drawing (ADR 0092).
    pub fn save_snapshot(&self) -> Document {
        Document {
            size: self.size,
            frames: self.frames.clone(),
            active_frame: self.active_frame,
            palettes: self.palettes.clone(),
            active_palette: self.active_palette,
            anim: self.anim,
            history: History::default(),
            frame_ids: self.frame_ids.clone(),
            layer_ids: self.layer_ids.clone(),
            selection: self.selection.clone(),
        }
    }

    // ---- canvas ↔ storage geometry (SPEC §8) ----

    /// The gutter kept on each side of a canvas of the given size: a **full canvas**, but at most
    /// [`GUTTER_MAX`](crate::geom::GUTTER_MAX) pixels (ADR 0092). Pixels moved off the canvas are
    /// preserved anywhere in it (SPEC §8, §15). Centralised here so the whole engine derives the
    /// gutter one way. Files record it and the loader insists on this very rule, so it must not
    /// change for a canvas size that has shipped.
    pub fn gutter_for(size: Size) -> Size {
        Size::new(size.w.min(GUTTER_MAX), size.h.min(GUTTER_MAX))
    }

    /// [`gutter_for`](Self::gutter_for) read back from the size of a storage buffer: the canvas
    /// origin in it. A side of up to three times the cap is three equal parts.
    pub fn gutter_of_storage(w: u32, h: u32) -> Point {
        let g = |side: u32| (side / 3).min(GUTTER_MAX as u32) as i32;
        Point::new(g(w), g(h))
    }

    /// The gutter kept on each side of the current canvas. **Derived** from the canvas size (never
    /// stored), so it can never desync — undo/redo restore only `size` and the gutter follows. [F: undo]
    pub fn margin(&self) -> Size {
        Document::gutter_for(self.size)
    }

    /// Canvas top-left within the storage buffers (= the per-side gutter). Add this to a canvas
    /// coordinate to reach the storage/tile coordinate a layer buffer is indexed by.
    pub fn origin(&self) -> Point {
        let m = self.margin();
        Point::new(m.w as i32, m.h as i32)
    }

    /// Full storage dimensions of every layer buffer: `canvas + 2·gutter`.
    pub fn storage(&self) -> Size {
        let m = self.margin();
        Size::new(self.size.w + 2 * m.w, self.size.h + 2 * m.h)
    }

    /// The canvas window expressed in storage/tile coordinates — the region tools may edit and the
    /// default source rect for compositing, display, thumbnails and export.
    pub fn canvas_rect(&self) -> IRect {
        IRect::new(self.origin().x, self.origin().y, self.size.w as u32, self.size.h as u32)
    }

    /// The whole storage area (canvas + gutter) in storage coordinates — the source rect for the
    /// overscan display.
    pub fn storage_rect(&self) -> IRect {
        IRect::from_size(self.storage())
    }

    /// Change the canvas size and re-derive the gutter/storage from it (the canvas transforms call
    /// this, then rebuild every layer buffer at the new [`storage`](Self::storage) size).
    pub fn set_canvas_size(&mut self, new_size: Size) {
        self.size = new_size; // the gutter/storage is derived from `size`, so nothing else to update
    }

    // ---- accessors ----

    pub fn frame(&self, i: usize) -> &Frame {
        &self.frames[i]
    }
    pub fn frame_mut(&mut self, i: usize) -> &mut Frame {
        &mut self.frames[i]
    }
    pub fn active_frame(&self) -> &Frame {
        &self.frames[self.active_frame]
    }
    pub fn active_frame_mut(&mut self) -> &mut Frame {
        let i = self.active_frame;
        &mut self.frames[i]
    }
    pub fn frame_index_by_id(&self, id: u32) -> Option<usize> {
        self.frames.iter().position(|f| f.id == id)
    }
    /// How many frames are not hidden, which is how many the animation has (ADR 0082). Never
    /// zero in a document the session made; a hand-built one may hold only hidden frames.
    pub fn shown_frames(&self) -> usize {
        self.frames.iter().filter(|f| !f.hidden).count()
    }
    /// The first frame that is not hidden (frame 0 when every frame is).
    pub fn first_shown_frame(&self) -> usize {
        self.frames.iter().position(|f| !f.hidden).unwrap_or(0)
    }
    /// The last frame that is not hidden (the last frame when every frame is).
    pub fn last_shown_frame(&self) -> usize {
        self.frames.iter().rposition(|f| !f.hidden).unwrap_or(self.frames.len().saturating_sub(1))
    }
    pub fn palette(&self) -> &Palette {
        &self.palettes[self.active_palette]
    }
    pub fn palette_mut(&mut self) -> &mut Palette {
        let i = self.active_palette;
        &mut self.palettes[i]
    }

    pub fn content_hash(&self) -> Hash {
        let mut h = Hasher::new();
        h.write_u32(self.size.w as u32);
        h.write_u32(self.size.h as u32);
        for f in &self.frames {
            h.write(&f.content_hash().to_le_bytes());
        }
        h.finish()
    }

    /// Total resident bytes of all layer buffers (SPEC §8.2 accounting).
    pub fn memory_bytes(&self) -> usize {
        self.frames
            .iter()
            .flat_map(|f| f.layers.iter())
            .flat_map(|l| l.buffers())
            .map(|b| b.memory_bytes())
            .sum()
    }

    /// Unique tile payload of the live document: materialized tiles deduped by `Arc` pointer ×
    /// 4096 B — what the tiles actually occupy in RAM (COW-shared duplicates count once). The
    /// quantity the [`MEM_SOFT_BUDGET`]/[`MEM_HARD_BUDGET`] budgets are enforced on. O(present
    /// tiles); at budget scale (~80k tiles) ~1 ms — fine per undoable action, not per pointer
    /// event.
    pub fn unique_payload_bytes(&self) -> usize {
        let mut seen: std::collections::HashSet<*const crate::buffer::Tile> =
            std::collections::HashSet::new();
        for f in &self.frames {
            for b in f.layers.iter().flat_map(|l| l.buffers()) {
                b.visit_tile_arcs(&mut |t| {
                    seen.insert(Arc::as_ptr(t));
                });
            }
        }
        seen.len() * 4096
    }

    /// Tile-slot-table bytes of the live layers, deduped by table pointer (COW-shared duplicate
    /// frames count once) — the same census the `mem` probe reports. Each layer owns one table
    /// (~4608 B at 256²) in the fatal ~4 KiB allocator class, invisible to
    /// [`unique_payload_bytes`](Self::unique_payload_bytes). Counted alongside the payload against
    /// the memory budgets so a document with very many layers can't sit far over the wall on tables
    /// the payload cap never saw. [audit P-2/#7]
    pub fn live_table_bytes(&self) -> usize {
        let mut seen: std::collections::HashSet<*const ()> = std::collections::HashSet::new();
        let mut total = 0usize;
        for f in &self.frames {
            for b in f.layers.iter().flat_map(|l| l.buffers()) {
                if seen.insert(b.table_ptr()) {
                    total += b.tile_table_bytes();
                }
            }
        }
        total
    }

    /// The quantity the memory budgets enforce: unique tile payload + live tile-slot tables — the
    /// document's real footprint in the fatal ~4 KiB allocator class. [audit #7]
    pub fn budgeted_bytes(&self) -> usize {
        self.unique_payload_bytes() + self.live_table_bytes()
    }

    pub fn new_layer(&mut self, name: impl Into<String>) -> Layer {
        Layer::new(self.layer_ids.alloc(), self.storage(), name)
    }

    pub fn new_frame_id(&mut self) -> u32 {
        self.frame_ids.alloc()
    }

    pub fn clamp_duration(us: u32) -> u32 {
        us.clamp(MIN_DURATION_US, MAX_DURATION_US)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_document_has_one_frame_one_layer() {
        let d = Document::new(32, 32);
        assert_eq!(d.frames.len(), 1);
        assert_eq!(d.active_frame().layers.len(), 1);
        assert_eq!(d.active_frame().duration_us, DEFAULT_DURATION_US);
        assert!(!d.palette().colors.is_empty());
    }

    #[test]
    fn ids_are_unique() {
        let mut d = Document::new(16, 16);
        let a = d.new_layer("a").id;
        let b = d.new_layer("b").id;
        assert_ne!(a, b);
    }
}
