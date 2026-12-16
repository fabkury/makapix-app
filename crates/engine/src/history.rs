//! Undo/redo as a single global timeline with per-frame compaction (SPEC §10).
//!
//! Each [`Record`] stores **absolute** before/after content — both the document mutation (`Edit`)
//! and the selection-mask transition that accompanied it — so any old record can be dropped during
//! compaction without invalidating the others. The per-frame 128-state requirement is enforced by
//! counting content edits per frame and dropping the oldest for that frame.

use crate::buffer::TilePatch;
use crate::document::{Document, Frame};
use crate::geom::Size;
use crate::selection::Mask;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;

/// Bytes `other` holds beyond `base`: tile tables of `other` not pointer-shared with `base`,
/// plus tiles absent from `base`'s tile set (deduped within `other` as well). One
/// O(base tiles + other tiles) pointer walk — the census the replay checkpoint store uses for
/// its per-checkpoint delta, and the history budget for a `DocStructure` record's retained
/// payload (ADR 0031; `FrameContent` too since ADR 0091): `frames_delta_bytes(&live, &before)` is
/// what the record pins alive.
pub(crate) fn frames_delta_bytes(base: &[Frame], other: &[Frame]) -> usize {
    const TILE_BYTES: usize = 4096;
    // Most frame edits (a rename, an opacity, a reorder) replace no pixels: every table is
    // shared, and the answer is 0 without walking a tile.
    if table_ptrs(other).is_subset(&table_ptrs(base)) {
        return 0;
    }
    let mut base_tables: HashSet<usize> = HashSet::new();
    let mut base_tiles: HashSet<usize> = HashSet::new();
    // A layer's cached look (ADR 0064) is a buffer like its pixels and is billed the same way.
    for f in base {
        for b in f.layers.iter().flat_map(|l| l.buffers()) {
            if base_tables.insert(b.table_ptr() as usize) {
                b.visit_tile_arcs(&mut |t| {
                    base_tiles.insert(Arc::as_ptr(t) as usize);
                });
            }
        }
    }
    let mut other_tables: HashSet<usize> = HashSet::new();
    let mut other_tiles: HashSet<usize> = HashSet::new();
    let mut bytes = 0usize;
    for f in other {
        for b in f.layers.iter().flat_map(|l| l.buffers()) {
            let tp = b.table_ptr() as usize;
            if base_tables.contains(&tp) || !other_tables.insert(tp) {
                continue; // whole table shared with base (or already counted within other)
            }
            bytes += b.tile_table_bytes();
            b.visit_tile_arcs(&mut |t| {
                let p = Arc::as_ptr(t) as usize;
                if !base_tiles.contains(&p) && other_tiles.insert(p) {
                    bytes += TILE_BYTES;
                }
            });
        }
    }
    bytes
}

fn table_ptrs(frames: &[Frame]) -> HashSet<usize> {
    frames.iter().flat_map(|f| &f.layers).flat_map(|l| l.buffers()).map(|b| b.table_ptr() as usize).collect()
}

pub const PER_FRAME_CAP: usize = 128;
pub const TOTAL_CAP: usize = 8192;
/// Byte budget for retained history (undo + redo), enforced by evicting the oldest undo records.
/// Count caps alone let adversarial content retain gigabytes (memlab, `docs/memlab/REPORT.md`):
/// 128 full-canvas repaints of one 256×256 layer ≈ 33.5 MB **per frame** (at 512×512 about 47
/// repaints fill the budget — the bytes, not the count cap, bound big canvases), and structural
/// records scale with the whole document. 96 MiB keeps the engine's share well under the ~1 GiB Android
/// allocator wall with the document budget (SPEC §8.2b).
pub const HISTORY_BYTE_BUDGET: usize = 96 * 1024 * 1024;
/// Over the byte budget, still keep this many records, as long as the document and the history
/// together fit [`SHARED_LIMIT`]. Past that only the newest record is kept whatever its size:
/// undo must never vanish entirely because one step is huge (ADR 0091).
pub const MIN_RECORDS: usize = 8;
/// What the document (its budgeted bytes) and the history may hold together while the
/// [`MIN_RECORDS`] floor overrides the byte budget (ADR 0091). Without it eight whole-animation
/// steps could retain eight documents: 1.8 GiB for a 200 MiB animation.
/// A step is checked once it exists, so an edit peaks higher for a moment: its new pixels are
/// made while the steps it will push out are still held.
pub const SHARED_LIMIT: usize = 512 * 1024 * 1024;

/// The most that the document, the history and the new pixels of a whole-animation edit may hold at
/// once (ADR 0092). Such an edit drops undo steps before it starts if it must.
pub const REWRITE_PEAK: usize = 768 * 1024 * 1024;

/// What made a history record, for the History list (ADR 0063). A coarse, stable vocabulary:
/// one value per tool, one per adjustment, and a handful for layer and frame operations. The
/// shell turns the [`code`](Op::code) into a translated name; the engine never shows it.
/// Carried on every [`Record`]; never serialized (history is not part of `.mkpx`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Op {
    /// The fallback for a record made outside any named operation.
    #[default]
    Edit,
    Pencil,
    Brush,
    Airbrush,
    Eraser,
    Bucket,
    Gradient,
    Dodge,
    Burn,
    Blur,
    Move,
    Line,
    Curve,
    Rectangle,
    Ellipse,
    Triangle,
    Text,
    Emoji,
    Select,
    Paste,
    Cut,
    Clear,
    Outline,
    ReplaceColor,
    Palettize,
    Hsv,
    BrightnessContrast,
    Levels,
    Invert,
    Flip,
    Rotate,
    Scale,
    CanvasSize,
    ScaleImage,
    Crop,
    Import,
    AddLayer,
    DeleteLayer,
    DuplicateLayer,
    MergeLayers,
    ReorderLayers,
    LayerSettings,
    CopyToFrames,
    AddFrame,
    DeleteFrame,
    DuplicateFrame,
    ReorderFrames,
    FrameDuration,
    /// A frame hidden or shown (ADR 0082).
    FrameVisibility,
    /// A change to a layer's list of Effects (ADR 0064).
    Effects,
    ApplyEffects,
    /// A Live layer turned into a Pixel layer (ADR 0064).
    Rasterize,
}

impl Op {
    /// Every value, for tests that check the shell names each one.
    pub const ALL: [Op; 52] = [
        Op::Edit,
        Op::Pencil,
        Op::Brush,
        Op::Airbrush,
        Op::Eraser,
        Op::Bucket,
        Op::Gradient,
        Op::Dodge,
        Op::Burn,
        Op::Blur,
        Op::Move,
        Op::Line,
        Op::Curve,
        Op::Rectangle,
        Op::Ellipse,
        Op::Triangle,
        Op::Text,
        Op::Emoji,
        Op::Select,
        Op::Paste,
        Op::Cut,
        Op::Clear,
        Op::Outline,
        Op::ReplaceColor,
        Op::Palettize,
        Op::Hsv,
        Op::BrightnessContrast,
        Op::Levels,
        Op::Invert,
        Op::Flip,
        Op::Rotate,
        Op::Scale,
        Op::CanvasSize,
        Op::ScaleImage,
        Op::Crop,
        Op::Import,
        Op::AddLayer,
        Op::DeleteLayer,
        Op::DuplicateLayer,
        Op::MergeLayers,
        Op::ReorderLayers,
        Op::LayerSettings,
        Op::CopyToFrames,
        Op::AddFrame,
        Op::DeleteFrame,
        Op::DuplicateFrame,
        Op::ReorderFrames,
        Op::FrameDuration,
        Op::FrameVisibility,
        Op::Effects,
        Op::ApplyEffects,
        Op::Rasterize,
    ];

    /// The operation a stroke or figure of `tool` records.
    pub fn of_tool(tool: crate::tool::ToolKind) -> Op {
        use crate::tool::ToolKind as T;
        match tool {
            T::Pencil => Op::Pencil,
            T::Brush => Op::Brush,
            T::Airbrush | T::AirbrushSoft | T::AirbrushMist => Op::Airbrush,
            T::Eraser => Op::Eraser,
            T::Bucket => Op::Bucket,
            T::Gradient => Op::Gradient,
            T::Dodge => Op::Dodge,
            T::Burn => Op::Burn,
            T::Blur => Op::Blur,
            T::Move => Op::Move,
            T::Line => Op::Line,
            T::Rectangle => Op::Rectangle,
            T::Ellipse => Op::Ellipse,
            T::Triangle => Op::Triangle,
            T::SelectRect
            | T::SelectEllipse
            | T::SelectCircle
            | T::SelectPoly
            | T::SelectFree
            | T::SelectByColor
            | T::SelectLayer => Op::Select,
            T::HsvShift => Op::Hsv,
            T::BrightnessContrast => Op::BrightnessContrast,
            T::Levels => Op::Levels,
            T::CopyPaste => Op::Paste,
            T::Eyedropper => Op::Edit,
        }
    }

    /// The stable identifier the shell maps to a translated name. Never rename one: add.
    pub fn code(self) -> &'static str {
        match self {
            Op::Edit => "edit",
            Op::Pencil => "pencil",
            Op::Brush => "brush",
            Op::Airbrush => "airbrush",
            Op::Eraser => "eraser",
            Op::Bucket => "bucket",
            Op::Gradient => "gradient",
            Op::Dodge => "dodge",
            Op::Burn => "burn",
            Op::Blur => "blur",
            Op::Move => "move",
            Op::Line => "line",
            Op::Curve => "curve",
            Op::Rectangle => "rectangle",
            Op::Ellipse => "ellipse",
            Op::Triangle => "triangle",
            Op::Text => "text",
            Op::Emoji => "emoji",
            Op::Select => "select",
            Op::Paste => "paste",
            Op::Cut => "cut",
            Op::Clear => "clear",
            Op::Outline => "outline",
            Op::ReplaceColor => "replace_color",
            Op::Palettize => "palettize",
            Op::Hsv => "hsv",
            Op::BrightnessContrast => "brightness_contrast",
            Op::Levels => "levels",
            Op::Invert => "invert",
            Op::Flip => "flip",
            Op::Rotate => "rotate",
            Op::Scale => "scale",
            Op::CanvasSize => "canvas_size",
            Op::ScaleImage => "scale_image",
            Op::Crop => "crop",
            Op::Import => "import",
            Op::AddLayer => "add_layer",
            Op::DeleteLayer => "delete_layer",
            Op::DuplicateLayer => "duplicate_layer",
            Op::MergeLayers => "merge_layers",
            Op::ReorderLayers => "reorder_layers",
            Op::LayerSettings => "layer_settings",
            Op::CopyToFrames => "copy_to_frames",
            Op::AddFrame => "add_frame",
            Op::DeleteFrame => "delete_frame",
            Op::DuplicateFrame => "duplicate_frame",
            Op::ReorderFrames => "reorder_frames",
            Op::FrameDuration => "frame_duration",
            Op::FrameVisibility => "frame_visibility",
            Op::Effects => "effects",
            Op::ApplyEffects => "apply_effects",
            Op::Rasterize => "rasterize",
        }
    }
}

/// A record's name and its detail, as the code that makes the record hands them over. A bare
/// [`Op`] converts into a tag with no detail.
#[derive(Clone, Debug, Default)]
pub struct Tag {
    pub op: Op,
    pub detail: Box<str>,
}

impl Tag {
    pub fn new(op: Op, detail: impl Into<Box<str>>) -> Tag {
        Tag { op, detail: detail.into() }
    }
}

impl From<Op> for Tag {
    fn from(op: Op) -> Tag {
        Tag { op, detail: "".into() }
    }
}

/// Separates the parts of a record's detail (see [`Record::detail`]).
pub const DETAIL_SEP: char = '\u{1f}';

/// Join detail parts into the stored form.
pub fn detail_of(parts: &[String]) -> String {
    parts.join("\u{1f}")
}

/// Write `s` as a JSON string.
fn push_json_str(out: &mut String, s: &str) {
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

#[derive(Clone)]
pub enum Edit {
    /// A pixel edit on one layer of one frame (the common case).
    Pixels { frame_id: u32, layer_id: u32, patch: TilePatch },
    /// A within-frame structural/attribute/duration change (layer add/remove/reorder/…).
    FrameContent {
        frame_id: u32,
        before: Box<Frame>,
        after: Box<Frame>,
        /// As `DocStructure::retained_bytes`: what `before` keeps alive beyond the live frame.
        /// A whole-frame Move or Rotate replaces every tile of the frame (ADR 0091).
        retained_bytes: usize,
    },
    /// A cross-frame or frame-collection change (add/remove/reorder/duplicate frame, bulk
    /// durations, cross-frame layer ops, import).
    DocStructure {
        label: String,
        before: Vec<Frame>,
        after: Vec<Frame>,
        before_active: usize,
        after_active: usize,
        before_size: Size,
        after_size: Size,
        /// Bytes the `before` side keeps alive beyond the live document at record time — the tile
        /// tables and tiles of every layer the edit replaced or removed (ADR 0031). Stored so push
        /// and eviction bill the same number; a frame-set flip over hundreds of frames retains
        /// hundreds of frames of old tiles, and the byte budget must see them.
        retained_bytes: usize,
    },
    /// A pure selection change (marquee/invert/select-all/none/…) with no pixel or structural
    /// payload. The mask transition lives on the enclosing [`Record`]; this variant only marks the
    /// record so it occupies exactly one undo step.
    Selection,
}

impl Edit {
    fn frame_id(&self) -> Option<u32> {
        match self {
            Edit::Pixels { frame_id, .. } => Some(*frame_id),
            Edit::FrameContent { frame_id, .. } => Some(*frame_id),
            Edit::DocStructure { .. } | Edit::Selection => None,
        }
    }
    pub fn label(&self) -> &str {
        match self {
            Edit::Pixels { .. } => "pixels",
            Edit::FrameContent { .. } => "frame",
            Edit::DocStructure { label, .. } => label,
            Edit::Selection => "selection",
        }
    }
}

/// One undo step: a document mutation (`edit`) plus the selection-mask transition that accompanied
/// it. The masks are absolute COW snapshots (`Arc` clones): a pixel-only edit shares one `Arc` for
/// `before` and `after` (so it's a free pointer copy), and only a genuine selection change allocates
/// a new mask. Storing absolute (not relative) masks keeps the "any record is droppable during
/// compaction" invariant intact.
#[derive(Clone)]
pub struct Record {
    pub edit: Edit,
    pub sel_before: Option<Arc<Mask>>,
    pub sel_after: Option<Arc<Mask>>,
    /// What made this step, for the History list (ADR 0063).
    pub op: Op,
    /// How the operation was used, for the History list (ADR 0069): zero or more parts joined
    /// by [`DETAIL_SEP`], each `kind:value`. The shell turns the parts it knows into words and
    /// skips the rest; the engine never shows them. Kinds: `k` a keyword (`k:h`), `n`, `deg`,
    /// `pct`, `ms`, `px` a number, `xy:dx,dy`, `scale:sx,sy` (thousandths), `hsv:h,s,v`, `bc:b,c`,
    /// `levels:lo,gamma,hi`, `c:#rrggbbaa` a color, `c2:#from,#to`, `cs:#a,#b,...` several,
    /// `kv:key,n` a named number (`kv:intensity,120`), `blend:token`, `fx:kind`,
    /// `frames:n`, `layers:n`, `text:words`, and `size2:WxH,WxH`, which `history_json` adds
    /// itself. Empty for most steps. Never serialized.
    pub detail: Box<str>,
}

impl Record {
    /// Detail parts read off the record itself, so no verb has to hand them over: the canvas
    /// size before and after a step that changed it, and how many frames or layers a step
    /// added or removed when that is more than one.
    fn derived_detail(&self) -> Vec<String> {
        let mut parts = Vec::new();
        let many = |kind: &str, a: usize, b: usize| {
            let n = a.abs_diff(b);
            (n > 1).then(|| format!("{}:{}", kind, n))
        };
        match &self.edit {
            Edit::DocStructure { before, after, before_size, after_size, .. } => {
                if before_size != after_size {
                    parts.push(format!(
                        "size2:{}x{},{}x{}",
                        before_size.w, before_size.h, after_size.w, after_size.h
                    ));
                }
                if matches!(self.op, Op::AddFrame | Op::DeleteFrame | Op::DuplicateFrame) {
                    parts.extend(many("frames", before.len(), after.len()));
                }
            }
            Edit::FrameContent { before, after, .. } => {
                if matches!(self.op, Op::AddLayer | Op::DeleteLayer | Op::DuplicateLayer) {
                    parts.extend(many("layers", before.layers.len(), after.layers.len()));
                }
            }
            Edit::Pixels { .. } | Edit::Selection => {}
        }
        parts
    }
}

// Clone: required by replay checkpoints (session/checkpoint.rs) — a replayed `Undo()` after
// a checkpoint restore needs history exactly as-of the checkpoint (an empty history would
// silently no-op the Undo and diverge). The clone is shallow-cheap: records share tile Arcs.
#[derive(Clone, Default)]
pub struct History {
    pub undo: Vec<Record>,
    pub redo: Vec<Record>,
    /// Per-frame content-edit count within the `undo` stack, kept in sync incrementally so the
    /// per-frame cap check is O(1) instead of rescanning the whole stack on every push. [audit F-16]
    counts: HashMap<u32, usize>,
    /// Rolling sum of [`weight_of`] over undo + redo. An intentional over-estimate (shared tiles
    /// counted per record); the `mem` probe stays the precise audit. Guards the byte budget.
    bytes: usize,
    /// Test/stress-lab override of [`HISTORY_BYTE_BUDGET`]; `None` = the default.
    byte_budget: Option<usize>,
    /// Test/stress-lab override of [`SHARED_LIMIT`]; `None` = the default.
    shared_limit: Option<usize>,
    /// Test override of [`REWRITE_PEAK`]; `None` = the default.
    rewrite_peak: Option<usize>,
}

/// Deterministic approximate retained bytes of one record, computed identically at push and
/// evict time so the rolling total stays consistent. Over-counts sharing on purpose (upper
/// bound): a patch's before+after tiles are weighed in full even when the after side is the
/// live document.
fn weight_of(rec: &Record) -> usize {
    const TILE_W: usize = 4096 + 32; // tile payload + Arc/heap overhead
    // Frame/Layer snapshot cost per layer AFTER the COW-table fix (M1): Layer struct + name
    // String + RgbaBuffer header; the table itself is Arc-shared until divergence.
    const LAYER_W: usize = 256;
    let mask = |m: &Option<Arc<Mask>>| m.as_ref().map(|m| m.memory_bytes()).unwrap_or(0);
    let edit = match &rec.edit {
        Edit::Pixels { patch, .. } => patch.len() * 2 * TILE_W,
        Edit::FrameContent { before, after, retained_bytes, .. } => {
            (before.layers.len() + after.layers.len()) * LAYER_W + retained_bytes
        }
        Edit::DocStructure { before, after, retained_bytes, .. } => {
            let layers: usize =
                before.iter().chain(after.iter()).map(|f| f.layers.len()).sum();
            // Metadata floor + the payload the record actually pins (ADR 0031): the tiles of
            // the layers it replaced or removed, which the live document no longer references.
            layers * LAYER_W + (before.len() + after.len()) * 64 + retained_bytes
        }
        Edit::Selection => 0,
    };
    edit + mask(&rec.sel_before) + mask(&rec.sel_after) + 128
}

impl History {
    pub fn new() -> Self {
        History::default()
    }

    pub fn can_undo(&self) -> bool {
        !self.undo.is_empty()
    }
    pub fn can_redo(&self) -> bool {
        !self.redo.is_empty()
    }

    /// Count of content edits (pixels/frame) belonging to `frame_id` in the undo stack. O(1):
    /// read from the maintained count map rather than rescanning the whole stack. [audit F-16]
    pub fn frame_depth(&self, frame_id: u32) -> usize {
        self.counts.get(&frame_id).copied().unwrap_or(0)
    }

    fn inc(&mut self, rec: &Record) {
        if let Some(fid) = rec.edit.frame_id() {
            *self.counts.entry(fid).or_insert(0) += 1;
        }
    }

    fn dec(&mut self, rec: &Record) {
        if let Some(fid) = rec.edit.frame_id() {
            if let Some(c) = self.counts.get_mut(&fid) {
                *c -= 1;
                if *c == 0 {
                    self.counts.remove(&fid);
                }
            }
        }
    }

    /// The effective byte budget (test override or the default).
    pub fn byte_budget(&self) -> usize {
        self.byte_budget.unwrap_or(HISTORY_BYTE_BUDGET)
    }

    /// Override the byte budget (tests / stress lab). `None` restores the default.
    pub fn set_byte_budget(&mut self, budget: Option<usize>) {
        self.byte_budget = budget;
        self.enforce_byte_budget();
    }

    /// Let go of steps until they fit beside `other` bytes under [`REWRITE_PEAK`]: the undone ones
    /// first (the coming edit clears them anyway), then the oldest. May let go of every step.
    pub fn make_room(&mut self, other: usize) {
        let room = self.rewrite_peak.unwrap_or(REWRITE_PEAK).saturating_sub(other);
        if self.bytes > room {
            for r in self.redo.drain(..) {
                self.bytes = self.bytes.saturating_sub(weight_of(&r));
            }
        }
        while self.bytes > room && !self.undo.is_empty() {
            self.evict_oldest();
        }
    }

    /// Override [`REWRITE_PEAK`] (tests). `None` restores the default.
    pub fn set_rewrite_peak(&mut self, peak: Option<usize>) {
        self.rewrite_peak = peak;
    }

    /// Override the shared limit (tests / stress lab). `None` restores the default. Takes
    /// effect at the next recorded step.
    pub fn set_shared_limit(&mut self, limit: Option<usize>) {
        self.shared_limit = limit;
    }

    /// Approximate retained bytes across undo + redo (see [`weight_of`]).
    pub fn retained_bytes(&self) -> usize {
        self.bytes
    }

    fn enforce_byte_budget(&mut self) {
        let budget = self.byte_budget();
        while self.bytes > budget && self.undo.len() > MIN_RECORDS {
            self.evict_oldest();
        }
    }

    fn evict_oldest(&mut self) {
        let removed = self.undo.remove(0);
        self.dec(&removed);
        self.bytes = self.bytes.saturating_sub(weight_of(&removed));
    }

    /// Whether the [`MIN_RECORDS`] floor is holding the history over its byte budget.
    fn floor_over_budget(&self) -> bool {
        self.bytes > self.byte_budget() && self.undo.len() > 1
    }

    /// The second half of the byte budget (ADR 0091): the floor records that are over it stay
    /// only while they and the document (`doc_bytes`) fit the shared limit.
    fn enforce_shared_limit(&mut self, doc_bytes: usize) {
        let room = self.shared_limit.unwrap_or(SHARED_LIMIT).saturating_sub(doc_bytes);
        while self.floor_over_budget() && self.bytes > room {
            self.evict_oldest();
        }
    }

    fn push(&mut self, rec: Record) {
        // Redo records are not in `counts` but ARE in `bytes` — settle before clearing.
        for r in &self.redo {
            self.bytes = self.bytes.saturating_sub(weight_of(r));
        }
        self.redo.clear();
        let fid = rec.edit.frame_id();
        self.inc(&rec);
        self.bytes += weight_of(&rec);
        self.undo.push(rec);
        // Per-frame compaction: drop the oldest content edit for this frame past the cap.
        if let Some(fid) = fid {
            while self.counts.get(&fid).copied().unwrap_or(0) > PER_FRAME_CAP {
                if let Some(pos) = self.undo.iter().position(|r| r.edit.frame_id() == Some(fid)) {
                    let removed = self.undo.remove(pos);
                    self.dec(&removed);
                    self.bytes = self.bytes.saturating_sub(weight_of(&removed));
                } else {
                    break;
                }
            }
        }
        // Global safety cap.
        while self.undo.len() > TOTAL_CAP {
            self.evict_oldest();
        }
        // Byte budget (memlab M2): count caps bound records, this bounds what they retain.
        self.enforce_byte_budget();
    }
}

impl Document {
    /// The current selection as a cheap COW snapshot for a record's "after" side.
    fn sel_now(&self) -> Option<Arc<Mask>> {
        self.selection.clone()
    }

    /// Every new undo step goes through here: the history's own caps first, then the limit it
    /// shares with the document (ADR 0091). Checking when a step is made is enough: Undo and
    /// Redo only move pixels between the document and the history, never add to the two.
    fn push_record(&mut self, rec: Record) {
        self.history.push(rec);
        if self.history.floor_over_budget() {
            let doc_bytes = self.budgeted_bytes(); // a tile walk, so only when it decides something
            self.history.enforce_shared_limit(doc_bytes);
        }
    }

    /// Record a pixel edit produced by diffing a layer buffer against an earlier snapshot, together
    /// with the selection transition (`sel_before` → the current selection) so a move that carried
    /// the mask is undone/redone as one step.
    pub fn record_pixels(
        &mut self,
        frame_id: u32,
        layer_id: u32,
        patch: TilePatch,
        sel_before: Option<Arc<Mask>>,
        tag: impl Into<Tag>,
    ) {
        let Tag { op, detail } = tag.into();
        if patch.is_empty() {
            return;
        }
        let sel_after = self.sel_now();
        self.push_record(Record { edit: Edit::Pixels { frame_id, layer_id, patch }, sel_before, sel_after, op, detail });
    }

    /// Record a within-frame content change given before/after frame snapshots.
    pub fn record_frame_content(
        &mut self,
        frame_id: u32,
        before: Frame,
        after: Frame,
        sel_before: Option<Arc<Mask>>,
        tag: impl Into<Tag>,
    ) {
        let Tag { op, detail } = tag.into();
        // Snapshots never carry a cached look (ADR 0064): it is derived, so keeping it would
        // only pin tiles the byte budget does not see. A restored frame recomputes its own.
        let (mut before, mut after) = (before, after);
        before.drop_looks();
        after.drop_looks();
        let sel_after = self.sel_now();
        let retained_bytes = frames_delta_bytes(std::slice::from_ref(&after), std::slice::from_ref(&before));
        self.push_record(Record {
            edit: Edit::FrameContent {
                frame_id,
                before: Box::new(before),
                after: Box::new(after),
                retained_bytes,
            },
            sel_before,
            sel_after,
            op,
            detail,
        });
    }

    /// Record a document-structure change given before/after frame-vector snapshots.
    pub fn record_doc_structure(
        &mut self,
        label: impl Into<String>,
        before: Vec<Frame>,
        before_active: usize,
        before_size: Size,
        sel_before: Option<Arc<Mask>>,
        tag: impl Into<Tag>,
    ) {
        let Tag { op, detail } = tag.into();
        let mut before = before;
        let mut after = self.frames.clone();
        for f in before.iter_mut().chain(after.iter_mut()) {
            f.drop_looks(); // as `record_frame_content`
        }
        let after_active = self.active_frame;
        let after_size = self.size;
        let sel_after = self.sel_now();
        // What `before` retains beyond the live frames: replaced/removed layers' tables + tiles.
        let retained_bytes = frames_delta_bytes(&after, &before);
        self.push_record(Record {
            edit: Edit::DocStructure {
                label: label.into(),
                before,
                after,
                before_active,
                after_active,
                before_size,
                after_size,
                retained_bytes,
            },
            sel_before,
            sel_after,
            op,
            detail,
        });
    }

    /// Record a pure selection transition (`sel_before` → the current selection) as one undo step.
    pub fn record_selection(&mut self, sel_before: Option<Arc<Mask>>, tag: impl Into<Tag>) {
        let Tag { op, detail } = tag.into();
        let sel_after = self.sel_now();
        self.push_record(Record { edit: Edit::Selection, sel_before, sel_after, op, detail });
    }

    /// The History list (ADR 0063) as JSON: `{"pos":N,"steps":[["brush",2],["add_frame",0],...]}`.
    /// `steps` runs oldest to newest over the whole timeline, the undone (redoable) steps last;
    /// `pos` is how many of them are applied, so `steps[pos..]` is the redo side. Each step is
    /// its [`Op::code`] and the 1-based position of the frame it touched in the document as it
    /// stands now, or 0 when the step is not about one frame or that frame is not there now.
    /// A step with a detail (ADR 0069) has a third element, the list of its parts:
    /// `["flip",2,["k:h"]]`.
    pub fn history_json(&self) -> String {
        let h = &self.history;
        let mut s = String::with_capacity(32 + (h.undo.len() + h.redo.len()) * 16);
        s.push_str(&format!("{{\"pos\":{},\"steps\":[", h.undo.len()));
        let mut first = true;
        for rec in h.undo.iter().chain(h.redo.iter().rev()) {
            if !first {
                s.push(',');
            }
            first = false;
            let frame = rec.edit.frame_id().and_then(|id| self.frame_index_by_id(id)).map(|i| i + 1).unwrap_or(0);
            s.push_str(&format!("[\"{}\",{}", rec.op.code(), frame));
            // The detail (ADR 0069), when there is one, is a third element: the list of parts.
            let derived = rec.derived_detail();
            let parts =
                rec.detail.split(DETAIL_SEP).chain(derived.iter().map(|p| p.as_str())).filter(|p| !p.is_empty());
            let mut any = false;
            for part in parts {
                s.push_str(if any { "," } else { ",[" });
                any = true;
                push_json_str(&mut s, part);
            }
            s.push_str(if any { "]]" } else { "]" });
        }
        s.push_str("]}");
        s
    }

    pub fn can_undo(&self) -> bool {
        self.history.can_undo()
    }
    pub fn can_redo(&self) -> bool {
        self.history.can_redo()
    }

    pub fn undo(&mut self) -> bool {
        let rec = match self.history.undo.pop() {
            Some(r) => r,
            None => return false,
        };
        self.history.dec(&rec); // record leaves the undo stack → moves to redo [audit F-16]
        self.apply(&rec.edit, false);
        self.selection = rec.sel_before.clone(); // restore the mask that accompanied this step
        self.history.redo.push(rec);
        true
    }

    pub fn redo(&mut self) -> bool {
        let rec = match self.history.redo.pop() {
            Some(r) => r,
            None => return false,
        };
        self.apply(&rec.edit, true);
        self.selection = rec.sel_after.clone();
        self.history.inc(&rec); // record returns to the undo stack [audit F-16]
        self.history.undo.push(rec);
        true
    }

    /// Apply an edit forward (`forward=true` → after) or backward (`forward=false` → before). The
    /// selection transition is applied by [`undo`]/[`redo`] around this call, so a pure
    /// `Edit::Selection` is a no-op here.
    fn apply(&mut self, edit: &Edit, forward: bool) {
        match edit {
            Edit::Pixels { frame_id, layer_id, patch } => {
                if let Some(fi) = self.frame_index_by_id(*frame_id) {
                    if let Some(li) = self.frames[fi].layer_index_by_id(*layer_id) {
                        let buf = &mut self.frames[fi].layers[li].pixels;
                        if forward {
                            buf.apply_after(patch);
                        } else {
                            buf.apply_before(patch);
                        }
                    }
                }
            }
            Edit::FrameContent { frame_id, before, after, .. } => {
                if let Some(fi) = self.frame_index_by_id(*frame_id) {
                    let target = if forward { after.as_ref() } else { before.as_ref() };
                    self.frames[fi] = target.clone();
                    self.active_frame = self.active_frame.min(self.frames.len() - 1);
                }
            }
            Edit::DocStructure { before, after, before_active, after_active, before_size, after_size, .. } => {
                if forward {
                    self.frames = after.clone();
                    self.active_frame = *after_active;
                    self.size = *after_size;
                } else {
                    self.frames = before.clone();
                    self.active_frame = *before_active;
                    self.size = *before_size;
                }
                self.active_frame = self.active_frame.min(self.frames.len().saturating_sub(1));
            }
            // Selection-only step: the mask is restored by undo()/redo(); nothing else to do.
            Edit::Selection => {}
        }
    }
}
