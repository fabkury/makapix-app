//! `Session` — the single stateful entry point driven by both the CLI harness and the
//! Flutter shell (SPEC §9, §19). Owns the document + editor state, runs the action-script
//! DSL, routes pointer input to tools, wraps each change in one undo record, and exposes
//! probes.

use crate::buffer::RgbaBuffer;
use crate::coat::{CoatShape, PaintCtx, StrokeCoat};
use crate::color::Rgba8;
use crate::document::{BlendMode, Document, Frame, LoopMode};
use crate::geom::{EdgeWrap, IRect, Point, PointF};
use crate::history::{Op, Tag};
use crate::io;
use crate::render;
use crate::selection::{CombineMode, GrowShape, Mask};
use crate::tool::{
    self, BrushShape, GradientKind, Mirror, PaintMode, Pattern, PatternGate, Stop, ToolKind, ToolSettings,
};
use crate::util::{hash_hex, Hash, SeededRng, VirtualClock};
use std::sync::Arc;

mod canvas; // flip/rotate/resize/crop — extracted impl Session block [audit F-17]
mod live; // Live layers: Keep live, in-place edits, Rasterize, the paint guard (ADR 0064)
mod effects; // the Effect verbs and their unjournaled preview (ADR 0064)
mod checkpoint; // replay checkpoints (Journal scrubbing) — same private-state seam as canvas
mod frames; // frame-set batch verbs (ADR 0031) — same seam
mod layers; // layer-set batch verbs (ADR 0033) — same seam
mod curve; // the curve stamp and its unjournaled draft (ADR 0094)
mod sprite; // the sprite stamp and its unjournaled draft (ADR 0059)
mod onion; // onion skin ghosts and the flip (ADR 0087): view state, no verbs
mod mask; // the mask stamp and its unjournaled draft (ADR 0039) — same seam
mod parse;
pub use checkpoint::{CHECKPOINT_BYTE_BUDGET, MAX_CHECKPOINTS};
pub use frames::FrameSet;
pub use layers::LayerSet;
pub use parse::Action;

/// A captured pre-edit pixel snapshot of one layer's tiles.
type TileSnapshot = std::sync::Arc<crate::buffer::TileTable>;

/// The last applied gradient, kept for the `assert.gradient` test oracle:
/// (kind, stops, p0, p1, smoothstep, dither, frame id, layer id). Shared with the replay
/// checkpoint capture (`session/checkpoint.rs`).
pub(crate) type LastGradient = Option<(GradientKind, Vec<Stop>, Point, Point, bool, tool::DitherKind, u32, u32)>;

/// A pre-edit snapshot pinned to the exact (frame id, layer id) it was taken from. The matching
/// commit/cancel resolves that target *by id* rather than acting on "whatever is active now", so a
/// DSL that changes the active frame/layer mid-stroke can no longer record (or restore) a patch
/// against the wrong layer. [audit F-29]
struct EditScope {
    fid: u32,
    lid: u32,
    before: TileSnapshot,
    /// Selection at the moment the edit began. Recorded as the "before" side so an op that moves
    /// pixels *and* the mask together (Move drag) undoes/redoes both as one step. [F-29]
    sel_before: Option<Arc<Mask>>,
    /// The whole frame as the edit began, for a frame-scope Eraser stroke (ADR 0043): it
    /// writes several layers, so it commits as ONE frame-content record instead of the
    /// single-layer pixel patch. `None` for every other edit.
    frame_before: Option<crate::document::Frame>,
    /// What the edit is, for its history record (ADR 0063): the operation under way when the
    /// edit BEGAN. The commit may come from another verb entirely (a settle, a tool switch).
    op: Op,
    /// The detail that goes with `op` (ADR 0069), frozen with it.
    detail: Box<str>,
}

/// In-progress gesture state.
struct Stroke {
    before: EditScope,
    /// The tool that STARTED the stroke. Every stroke decision — mid-stroke painting, the
    /// tool-specific pointer_up ending, the commit gate — keys off this, never off the live
    /// `self.tool`, which a journaled mid-stroke `SelectTool` may have changed: keying the
    /// commit off the live tool left painted pixels untracked when the switch landed on a
    /// non-committing tool. [fuzz FZ-1, ADR 0007's coat rule generalized]
    tool: ToolKind,
    start: Point,
    last: Point,
    path: Vec<Point>,
    floating: Option<RgbaBuffer>, // for Move
    /// Pencil pixel-perfect: the tail of recently painted pixels (with their captured pre-stroke
    /// colors), used to detect and undo the L-shaped "corner double" as the stroke is drawn. Only
    /// populated for a 1px Pencil with `pixel_perfect` on; empty otherwise. See [`pp_corner`].
    pp: Vec<PpPixel>,
    /// Single-coat coverage for the Brush/Airbrush/Dodge/Burn families (ADR 0007): the layer
    /// stays pristine while the stroke is live; the compositor previews this coat and
    /// `pointer_up` resolves it into the layer once. Dies with the `Stroke` on cancel/restore.
    coat: Option<StrokeCoat>,
    /// The coat belongs to a Stroke Draft (ADR 0046): at lift it goes back to
    /// `Session::coat_draft` instead of landing in the layer. Frozen at stroke start.
    drafted: bool,
    /// A Repeat record armed by the press (a Bucket tap fills at press) but promoted to
    /// `Session::repeat_record` only when the stroke COMMITS (ADR 0017: snapshot at commit): a
    /// canceled tap — a two-finger gesture that began as a fill — reverts its pixels and must
    /// not clobber the record it never earned. Dies with the `Stroke` on cancel.
    repeat: Option<RepeatOp>,
}

/// One open drag segment of the held precision pen (see `Session::pen_segment`).
struct PenSegment {
    before: EditScope,
    /// Single-coat coverage when the frozen tool is a coat family (ADR 0007; Eraser included
    /// since ADR 0008); `None` for the Pencil, whose pen segments keep painting directly.
    coat: Option<StrokeCoat>,
    /// The coat belongs to a Stroke Draft (see `Stroke::drafted`).
    drafted: bool,
}

/// One layer's lifted content within a [`MoveDraft`], re-blitted at `anchor + offset`.
struct MoveFloat {
    lid: u32,
    pixels: RgbaBuffer, // the lifted content (a bbox for a selection move, the whole layer otherwise)
    anchor: Point,      // top-left at offset (0,0): the selection bbox origin, or (0,0) for a layer
}

/// An in-progress, relocatable "move draft" (the Move tool's draw→adjust→commit flow, like the shape
/// and paste drafts). **Non-destructive**: the document is never touched while the draft is open —
/// the moved content is lifted into `floats` and shown only as a *display-time* preview (origin
/// lifted, floating blitted at `offset`, washed soft cyan). **Only `move_draft_commit` materializes
/// the move** (one undo step); canceling, leaving the editor, or a crash all leave the document
/// exactly as it was. Covers the selected-pixels move (`is_selection` — the marquee follows) and the
/// no-selection layer / move-group move.
struct MoveDraft {
    fid: u32,
    sel_before: Option<Arc<Mask>>,
    floats: Vec<MoveFloat>,
    is_selection: bool,
    bbox: Option<crate::geom::IRect>, // union opaque bbox at offset 0 (Protect-clamp + draft rect)
    offset: Point,
    /// Opened by `MoveDraftBeginFrame` (ADR 0041). Only the Repeat record reads it (ADR 0042):
    /// a repeated move reopens the same kind of draft.
    frame_scope: bool,
}

/// An in-progress free-angle rotation — the Rotate tool's "Angle" mode, in either scope: the
/// active layer (or the selected pixels within it), or every layer of the active frame
/// (`frame_scope`). Like [`MoveDraft`] it is **non-destructive**: the document is never touched
/// while the draft is open (the rotation shows only as a *display-time* preview, nearest-
/// neighbor resampled about `pivot`); only `rotate_draft_commit` materializes it as one undo step.
/// The lifted sources (`layers`) are captured at begin so the preview, the commit, and the instant
/// quarter-turn buttons all rotate the exact same pixels. See `session/canvas.rs`.
struct RotateDraft {
    fid: u32,
    is_selection: bool,
    /// Frame scope: every layer of the frame was lifted. Mirrors `rotate_frame`'s quarter-turn
    /// policy — acts on everything, and commit clears the selection.
    frame_scope: bool,
    /// Selection at begin: drives clearing the origin pixels on commit and the undo `sel_before`.
    sel_before: Option<Arc<Mask>>,
    /// The lifted sources, one per involved layer (exactly one except in frame scope): a
    /// bbox-sized lift (selection) or the whole layer.
    layers: Vec<RotateDraftLayer>,
    sw: i32,
    sh: i32,
    src_origin: Point, // where src(0,0) sits in canvas coords: bbox top-left, or (0,0) for a layer
    src_mask: Option<Mask>, // bbox-sized mask of the lifted pixels (selection only; None = whole layer)
    /// Continuous storage coords to rotate about (ADR 0070): the center of the selection's
    /// bounding box, or of the bounding box of the lifted non-transparent pixels; the storage
    /// center (= the canvas center) when nothing is drawn, and always for the batch verbs.
    pivot: PointF,
    /// The box `pivot` is the center of (storage coords), for the shell's handle: the
    /// selection's bounds, the content's bounds, or the whole storage.
    handle: IRect,
    angle: f32,    // radians, clockwise (matches the Shape rotate handle's convention)
    /// Whole-pixel translation applied AFTER the rotation (drag-to-move on the draft body).
    /// Integer, so identity/quarter-turn exactness is preserved under a moved draft.
    off: Point,
    /// cleanEdge resampling for this draft — captured from `settings` at begin, live-updated by
    /// `SetCleanEdge`/`SetCleanEdgeWidth` while the draft is open so the preview responds.
    clean_edge: bool,
    clean_edge_width: f32,
    /// The draft is turning a Shape or Line layer by its settings (ADR 0072): nothing is
    /// lifted (`layers` is empty), and `angle` is the figure's own angle, which opened at
    /// `LiveDraft::base`.
    live: Option<LiveDraft>,
}

/// The Shape, Line, or Gradient layer a rotate or scale draft works on through its settings
/// (ADR 0072, 0074).
#[derive(Clone)]
struct LiveDraft {
    lid: u32,
    spec: crate::live::Live,
    /// The angle the figure had when the draft opened (radians): a rotate draft shows the
    /// figure's own angle, so the turn it makes is `angle - base`.
    base: f32,
}

/// One lifted layer of a [`RotateDraft`].
struct RotateDraftLayer {
    lid: u32,
    src: RgbaBuffer,
}

/// The pending free-scale draft (the Resize tool; engine verb "Scale" to avoid colliding with
/// `ResizeCanvas`) — [`RotateDraft`]'s twin with X/Y scale factors instead of an angle.
struct ScaleDraft {
    fid: u32,
    is_selection: bool,
    /// Frame scope: every layer of the frame was lifted (mirrors the rotate draft's policy —
    /// acts on everything, and commit clears the selection).
    frame_scope: bool,
    /// Selection at begin: drives clearing the origin pixels on commit and the undo `sel_before`.
    sel_before: Option<Arc<Mask>>,
    /// The lifted sources, one per involved layer (exactly one except in frame scope).
    layers: Vec<ScaleDraftLayer>,
    sw: i32,
    sh: i32,
    src_origin: Point, // where src(0,0) sits in canvas coords: bbox top-left, or (0,0) for a layer
    src_mask: Option<Mask>, // bbox-sized mask of the lifted pixels (selection only; None = whole layer)
    /// Continuous storage coords to scale about (ADR 0070), chosen as the rotate draft's is:
    /// the center of the selection's bounding box, or of the bounding box of the lifted
    /// non-transparent pixels; the storage center (= the canvas center) when nothing is drawn.
    pivot: PointF,
    /// The box `pivot` is the center of (storage coords), for the shell's outline and knob.
    handle: IRect,
    scale_x: f32,  // 1.0 = identity; the setter clamps to 0.1..=8.0 (thousandths over the DSL)
    scale_y: f32,
    /// Whole-pixel translation applied AFTER the scale (drag-to-move on the draft body).
    off: Point,
    /// cleanEdge for this draft — captured from `settings.scale_clean_edge*` at begin,
    /// live-updated by `SetScaleCleanEdge*` while open; the resampler applies it only when
    /// upscaling (any shrinking axis → nearest-neighbor regardless).
    clean_edge: bool,
    clean_edge_width: f32,
    /// The draft is resizing a Shape or Line layer by its settings (ADR 0072); see
    /// [`RotateDraft::live`].
    live: Option<LiveDraft>,
}

/// One lifted layer of a [`ScaleDraft`].
struct ScaleDraftLayer {
    lid: u32,
    src: RgbaBuffer,
}

/// The last repeatable committed operation (ADR 0017; Bucket added by ADR 0024): its parameters,
/// snapshotted at commit so later settings drift can never change what Repeat does. The TARGET is
/// live — `Session::repeat` re-executes against the active frame/layer/selection at Repeat time.
/// Paste snapshots the stamped pixels themselves, so re-copying between commit and Repeat can't
/// change the stamp.
#[derive(Clone)]
enum RepeatOp {
    Hsv { dh: f32, ds: f32, dv: f32, frame: bool },
    Bc { db: i32, cf: f32, frame: bool },
    Levels { lo: u8, g: i32, hi: u8, frame: bool },
    Flip { horizontal: bool },
    Rotate { angle: f32, off: Point, frame_scope: bool, clean_edge: bool, clean_edge_width: f32 },
    Scale { sx: f32, sy: f32, off: Point, frame_scope: bool, clean_edge: bool, clean_edge_width: f32 },
    Paste { pixels: RgbaBuffer, pos: Point },
    /// A Bucket fill (ADR 0024): the seed in CANVAS coordinates (storage shifts with the gutter
    /// on a canvas resize; the canvas pixel is what the artist tapped), plus the fill's own
    /// settings frozen at the tap — the live Threshold/Contiguous/All-layers chips and primary
    /// color never change what Repeat fills. The region is decided live, like every target.
    /// `pattern` is the gate in force at the tap (ADR 0025): "same region, same dither".
    /// `diagonal` (2026-09-16) is frozen like `contiguous`: the connectivity of the tap.
    Bucket { seed: Point, color: Rgba8, threshold: u8, contiguous: bool, diagonal: bool, all_layers: bool, pattern: Option<Pattern> },
    /// A Replace color (2026-09-04 rider of ADR 0026): from, to, scope, and tolerance frozen; the
    /// target (layer/frame/frames, the selection) is live like every Repeat.
    ReplaceColor { from: Rgba8, to: Rgba8, scope: ReplaceScope, tolerance: u8 },
    /// A Palettize (ADR 0061): the palette's colors AS THEY WERE at the commit (a later palette
    /// edit never changes what Repeat does), the scope, and the dither switch. The target and
    /// the selection are live.
    Palettize { colors: Arc<[Rgba8]>, scope: ReplaceScope, dither: bool },
    /// An Outline (2026-09-04 rider): color, side, corners, width, and the All-layers source
    /// (2026-11-28) frozen; the layer is live.
    Outline { color: Rgba8, inside: bool, square: bool, width: u8, all_layers: bool },
    /// A mask stamp (ADR 0040): the mask, its CANVAS position, and the primary color at the
    /// commit. Symmetry, the pattern, and the selection are deliberately NOT frozen — a repeated
    /// stamp takes the ones in force at Repeat time (user decision).
    Mask { mask: mask::BitMask, pos: Point, color: Rgba8 },
    /// A sprite stamp (ADR 0060): the sprite, its scale, and its CANVAS position. Symmetry and
    /// the selection are live at Repeat time, as for the mask stamp.
    Sprite { sprite: sprite::Sprite, scale: u32, pos: Point },
    /// A curve (ADR 0094): its CANVAS points, color, Width and AA frozen at the commit. The
    /// selection, Mirror and Wrap are live.
    Curve { curve: curve::Curve, color: Rgba8, lw: u16, aa: bool },
    /// A Move tool commit (ADR 0042): the draft's total offset, its scope (Frame or Layer mode),
    /// and Wrap, all frozen at the commit. What moves is live: the active frame and layer, the
    /// Move group, the locks, and the selection WHERE IT IS at Repeat time (after a selection
    /// move that is the moved marquee, so a repeat on the same frame carries the same pixels on).
    Move { off: Point, frame_scope: bool, wrap: EdgeWrap },
    /// An Eraser step (ADR 0044): the coverage the stroke ended with, packed and
    /// canvas-relative. That is the whole record: Size, Shape, AA, the pattern, and symmetry
    /// are already in the coverage, as is the selection the stroke was drawn under. Live at
    /// Repeat time: the frame and layer, the Frame · Layer scope toggle (user decision, unlike
    /// the Move scope), and the selection, which clips the shape once more. Shared, never
    /// copied, by the replay checkpoints that carry it.
    /// The Eraser Intensity the step was made with rides along, frozen (ADR 0051).
    Erase { shape: Arc<CoatShape>, intensity: u8 },
    /// An Invert (ADR 0049): the scope it was made with.
    Invert { frame: bool },
    /// A Gradient commit (ADR 0049): the whole spec and both endpoints, in CANVAS
    /// coordinates. The selection is live.
    Gradient { spec: tool::GradientSpec, a: Point, b: Point },
    /// A figure commit (ADR 0049): Line, Rectangle, Ellipse or Triangle with its
    /// endpoints in CANVAS coordinates and every setting that shaped it. Symmetry and the
    /// selection are live, as for the mask stamp.
    Shape { kind: ToolKind, a: Point, b: Point, rot: f32, tip: f32, color: Rgba8, fill: bool, lw: u16, aa: bool },
    /// A Draft kept live as a new Live layer (ADR 0066): everything the layer was made from.
    /// Repeat makes another such layer above the active one, on the frame in view.
    KeepLive(live::LiveSeed),
    /// A Draft kept live as an Effect (ADR 0066): the Effect. Repeat gives it to the active
    /// layer (a Transform replaces the one a layer already has).
    Effect(crate::fx::EffectKind),
}

/// The settings a paint detail reads beyond color, size, shape and intensity.
struct PaintExtras<'a> {
    fill: bool,
    erase_frame: bool,
    threshold: u8,
    contiguous: bool,
    all_layers: bool,
    gradient: Option<&'a tool::GradientSpec>,
}

impl PaintExtras<'_> {
    const NONE: PaintExtras<'static> = PaintExtras {
        fill: false,
        erase_frame: false,
        threshold: 0,
        contiguous: true,
        all_layers: false,
        gradient: None,
    };
}

/// The History detail (ADR 0069) of a stroke, figure, fill or selection made with `tool`. A
/// part is given only where the tool reads the setting. Always: the color and the size. The
/// Intensity for the tools it is the point of (Airbrush, Dodge, Burn, Blur). Only when off
/// its default: a square brush, the Eraser's Intensity and Frame scope, the Bucket's
/// Threshold, All layers and Contiguous.
fn paint_detail(tool: ToolKind, color: Rgba8, size: u16, shape: tool::BrushShape, intensity: u8, x: PaintExtras) -> String {
    use ToolKind as T;
    let c = || Some(format!("c:{}", color.to_hex()));
    let px = || Some(format!("px:{}", size.max(1)));
    let square = || (shape == tool::BrushShape::Square).then(|| "k:square".to_string());
    let strength = || Some(format!("kv:intensity,{}", intensity));
    let k = |s: &str| Some(format!("k:{}", s));
    let parts: Vec<Option<String>> = match tool {
        T::Pencil => vec![c(), px()],
        T::Brush => vec![c(), px(), square()],
        T::Airbrush | T::AirbrushSoft | T::AirbrushMist => vec![c(), px(), strength()],
        T::Dodge | T::Burn | T::Blur => vec![px(), strength()],
        T::Eraser => vec![
            px(),
            square(),
            if intensity != 255 { strength() } else { None },
            if x.erase_frame { k("frame") } else { None },
        ],
        T::Bucket => vec![
            c(),
            (x.threshold > 0).then(|| format!("kv:threshold,{}", x.threshold)),
            if x.all_layers { k("all_layers") } else { None },
            if !x.contiguous { k("not_contiguous") } else { None },
        ],
        T::Gradient => match x.gradient {
            Some(g) => vec![
                k(&g.kind.token().to_ascii_lowercase()),
                Some(format!("cs:{}", g.stops.iter().take(8).map(|s| s.color.to_hex()).collect::<Vec<_>>().join(","))),
            ],
            None => vec![],
        },
        T::Line => vec![c(), px()],
        T::Rectangle | T::Ellipse | T::Triangle => vec![c(), if x.fill { k("fill") } else { px() }],
        // A selection made with a pointer is named after the selection tool in hand.
        T::SelectRect => vec![k("rect")],
        T::SelectEllipse | T::SelectCircle => vec![k("oval")],
        T::SelectFree => vec![k("lasso")],
        T::SelectPoly => vec![k("poly")],
        T::SelectByColor => vec![k("by_color")],
        T::SelectLayer => vec![k("layer_px")],
        T::Move | T::HsvShift | T::BrightnessContrast | T::Levels | T::CopyPaste | T::Eyedropper => vec![],
    };
    crate::history::detail_of(&parts.into_iter().flatten().collect::<Vec<_>>())
}

/// An angle in radians as whole degrees in 0..360, for a History detail (ADR 0069).
pub(crate) fn det_degrees(radians: f32) -> i32 {
    ((radians.to_degrees().round() as i32) % 360 + 360) % 360
}

/// How many operations the Echo strip holds (ADR 0049).
pub const ECHO_SLOTS: usize = 8;

/// The largest thickness `ExpandSelection` / `ContractSelection` honor; a larger argument clamps
/// (the same ceiling as the Outline tool's width). Bounds the O(w·h·n) grow on any input.
pub const MAX_SELECTION_GROW: u32 = 64;

/// Which frames an `Echo` runs on (ADR 0049): any combination of the active frame, the frames
/// before it in the strip, and the frames after it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EchoSpan {
    pub before: bool,
    pub this: bool,
    pub after: bool,
}

impl EchoSpan {
    /// The active frame alone.
    pub const CURRENT: EchoSpan = EchoSpan { before: false, this: true, after: false };
    /// Every frame but the active one.
    pub const OTHERS: EchoSpan = EchoSpan { before: true, this: false, after: true };
    /// Every frame of the animation.
    pub const ALL: EchoSpan = EchoSpan { before: true, this: true, after: true };

    /// Parse the DSL token: `all`, `others`, or `this`, `before` and `after` joined by `+`
    /// (`before+this`). `None` for anything else, the empty set included.
    pub fn parse(tok: &str) -> Option<EchoSpan> {
        match tok {
            "all" => return Some(EchoSpan::ALL),
            "others" => return Some(EchoSpan::OTHERS),
            _ => {}
        }
        let mut span = EchoSpan { before: false, this: false, after: false };
        for part in tok.split('+') {
            match part.trim() {
                "this" => span.this = true,
                "before" => span.before = true,
                "after" => span.after = true,
                _ => return None,
            }
        }
        Some(span)
    }

    /// Whether frame `i` is in the span around the active frame `active`.
    fn holds(self, i: usize, active: usize) -> bool {
        match i.cmp(&active) {
            std::cmp::Ordering::Less => self.before,
            std::cmp::Ordering::Equal => self.this,
            std::cmp::Ordering::Greater => self.after,
        }
    }
}

/// One swatch of the Echo strip (ADR 0049): a recorded operation and whether it is pinned.
#[derive(Clone)]
struct EchoSlot {
    op: RepeatOp,
    pinned: bool,
}

/// The scope of a `ReplaceColor`: the active layer, every editable layer of the active frame, or
/// every editable layer of every frame. Hidden and locked layers are never written (the engine's
/// standing editability rule); the selection clips every scope.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReplaceScope {
    Layer,
    Frame,
    All,
}

impl ReplaceScope {
    pub fn parse(s: &str) -> Option<ReplaceScope> {
        let s = s.trim();
        if s.eq_ignore_ascii_case("layer") {
            Some(ReplaceScope::Layer)
        } else if s.eq_ignore_ascii_case("frame") {
            Some(ReplaceScope::Frame)
        } else if s.eq_ignore_ascii_case("all") {
            Some(ReplaceScope::All)
        } else {
            None
        }
    }
    pub fn token(self) -> &'static str {
        match self {
            ReplaceScope::Layer => "layer",
            ReplaceScope::Frame => "frame",
            ReplaceScope::All => "all",
        }
    }
}

impl RepeatOp {
    /// Short human label for the shell's Repeat tile ("Repeat: Levels").
    fn label(&self) -> &'static str {
        match self {
            RepeatOp::Hsv { .. } => "HSV",
            RepeatOp::Bc { .. } => "Brightness/Contrast",
            RepeatOp::Levels { .. } => "Levels",
            RepeatOp::Flip { .. } => "Flip",
            RepeatOp::Rotate { .. } => "Rotate",
            RepeatOp::Scale { .. } => "Scale",
            RepeatOp::Paste { .. } => "Paste",
            RepeatOp::Bucket { .. } => "Fill",
            RepeatOp::ReplaceColor { .. } => "Replace color",
            RepeatOp::Palettize { .. } => "Palettize",
            RepeatOp::Outline { .. } => "Outline",
            RepeatOp::Mask { .. } => "Stamp",
            RepeatOp::Sprite { .. } => "Sprite",
            RepeatOp::Curve { .. } => "Curve",
            RepeatOp::Move { .. } => "Move",
            RepeatOp::Erase { .. } => "Erase",
            RepeatOp::Invert { .. } => "Invert",
            RepeatOp::Gradient { .. } => "Gradient",
            RepeatOp::Shape { kind: ToolKind::Line, .. } => "Line",
            RepeatOp::Shape { .. } => "Shape",
            RepeatOp::KeepLive(seed) => seed.label(),
            RepeatOp::Effect(kind) => match kind.name() {
                "hsv" => "fx-hsv",
                "bc" => "fx-bc",
                "levels" => "fx-levels",
                "gradient" => "fx-gradient",
                "transform" => "fx-transform",
                _ => "fx",
            },
        }
    }

    /// The History detail of the operation (ADR 0069), as the verb that first made it gave.
    fn history_detail(&self) -> String {
        use crate::history::detail_of;
        match self {
            RepeatOp::Hsv { dh, ds, dv, .. } => format!("hsv:{},{},{}", dh, ds, dv),
            RepeatOp::Bc { db, cf, .. } => format!("bc:{},{}", db, cf),
            RepeatOp::Levels { lo, g, hi, .. } => format!("levels:{},{},{}", lo, g, hi),
            RepeatOp::Flip { horizontal } => (if *horizontal { "k:h" } else { "k:v" }).to_string(),
            RepeatOp::Rotate { angle, .. } => format!("deg:{}", det_degrees(*angle)),
            RepeatOp::Scale { sx, sy, .. } => {
                format!("scale:{},{}", (sx * 1000.0).round() as i32, (sy * 1000.0).round() as i32)
            }
            RepeatOp::ReplaceColor { from, to, .. } => format!("c2:{},{}", from.to_hex(), to.to_hex()),
            RepeatOp::Outline { color, width, .. } => {
                detail_of(&[format!("c:{}", color.to_hex()), format!("px:{}", width)])
            }
            RepeatOp::Move { off, .. } => format!("xy:{},{}", off.x, off.y),
            RepeatOp::Invert { frame: true } => "k:frame".to_string(),
            RepeatOp::Bucket { color, threshold, contiguous, all_layers, .. } => paint_detail(
                ToolKind::Bucket,
                *color,
                0,
                tool::BrushShape::Round,
                255,
                PaintExtras { threshold: *threshold, contiguous: *contiguous, all_layers: *all_layers, ..PaintExtras::NONE },
            ),
            RepeatOp::Shape { kind, color, fill, lw, .. } => {
                paint_detail(*kind, *color, *lw, tool::BrushShape::Round, 255, PaintExtras { fill: *fill, ..PaintExtras::NONE })
            }
            RepeatOp::Gradient { spec, .. } => paint_detail(
                ToolKind::Gradient,
                Rgba8::BLACK,
                0,
                tool::BrushShape::Round,
                255,
                PaintExtras { gradient: Some(spec), ..PaintExtras::NONE },
            ),
            RepeatOp::Erase { intensity, .. } if *intensity != 255 => format!("kv:intensity,{}", intensity),
            RepeatOp::Mask { color, .. } => format!("c:{}", color.to_hex()),
            RepeatOp::Curve { color, lw, .. } => detail_of(&[format!("c:{}", color.to_hex()), format!("px:{}", lw)]),
            RepeatOp::Effect(kind) => format!("fx:{}", kind.name()),
            _ => String::new(),
        }
    }

    /// The History name of the operation (ADR 0063): a repeated or echoed step reads as what
    /// it did, never as "Repeat".
    fn history_op(&self) -> Op {
        match self {
            RepeatOp::Hsv { .. } => Op::Hsv,
            RepeatOp::Bc { .. } => Op::BrightnessContrast,
            RepeatOp::Levels { .. } => Op::Levels,
            RepeatOp::Flip { .. } => Op::Flip,
            RepeatOp::Rotate { .. } => Op::Rotate,
            RepeatOp::Scale { .. } => Op::Scale,
            RepeatOp::Paste { .. } => Op::Paste,
            RepeatOp::Bucket { .. } => Op::Bucket,
            RepeatOp::ReplaceColor { .. } => Op::ReplaceColor,
            RepeatOp::Palettize { .. } => Op::Palettize,
            RepeatOp::Outline { .. } => Op::Outline,
            RepeatOp::Mask { .. } => Op::Text,
            RepeatOp::Sprite { .. } => Op::Emoji,
            RepeatOp::Curve { .. } => Op::Curve,
            RepeatOp::Move { .. } => Op::Move,
            RepeatOp::Erase { .. } => Op::Eraser,
            RepeatOp::Invert { .. } => Op::Invert,
            RepeatOp::Gradient { .. } => Op::Gradient,
            RepeatOp::Shape { kind, .. } => Op::of_tool(*kind),
            RepeatOp::KeepLive(seed) => seed.history_op(),
            RepeatOp::Effect(_) => Op::Effects,
        }
    }

    /// Whether the op has a Frame mode of its own. The others (Fill, Paste, Stamp, Outline,
    /// Gradient, figures) write one layer, and an Echo in Frame scope runs them once per
    /// visible, unlocked layer (ADR 0049).
    fn native_frame_scope(&self) -> bool {
        matches!(
            self,
            RepeatOp::Hsv { .. }
                | RepeatOp::Bc { .. }
                | RepeatOp::Levels { .. }
                | RepeatOp::Flip { .. }
                | RepeatOp::Rotate { .. }
                | RepeatOp::Scale { .. }
                | RepeatOp::Move { .. }
                | RepeatOp::Erase { .. }
                | RepeatOp::ReplaceColor { .. }
                | RepeatOp::Palettize { .. }
                | RepeatOp::Invert { .. }
                // A Live layer is made once per frame, whatever the scope.
                | RepeatOp::KeepLive(_)
        )
    }

    /// Whether two records are the same operation with the same parameters, for the Echo
    /// strip's "never push the newest swatch twice" rule. Only the small parametric records
    /// compare; a paste, a stamp or a fill is always a new swatch.
    fn same(&self, o: &RepeatOp) -> bool {
        use RepeatOp::*;
        match (self, o) {
            (Hsv { dh, ds, dv, frame }, Hsv { dh: a, ds: b, dv: c, frame: f }) => dh == a && ds == b && dv == c && frame == f,
            (Bc { db, cf, frame }, Bc { db: a, cf: b, frame: f }) => db == a && cf == b && frame == f,
            (Levels { lo, g, hi, frame }, Levels { lo: a, g: b, hi: c, frame: f }) => lo == a && g == b && hi == c && frame == f,
            (Flip { horizontal }, Flip { horizontal: h }) => horizontal == h,
            (
                Rotate { angle, off, frame_scope, clean_edge, clean_edge_width },
                Rotate { angle: a, off: b, frame_scope: c, clean_edge: d, clean_edge_width: e },
            ) => angle == a && off == b && frame_scope == c && clean_edge == d && clean_edge_width == e,
            (
                Scale { sx, sy, off, frame_scope, clean_edge, clean_edge_width },
                Scale { sx: a, sy: a2, off: b, frame_scope: c, clean_edge: d, clean_edge_width: e },
            ) => sx == a && sy == a2 && off == b && frame_scope == c && clean_edge == d && clean_edge_width == e,
            (Move { off, frame_scope, wrap }, Move { off: a, frame_scope: b, wrap: c }) => off == a && frame_scope == b && wrap == c,
            (ReplaceColor { from, to, scope, tolerance }, ReplaceColor { from: a, to: b, scope: c, tolerance: d }) => {
                from == a && to == b && scope == c && tolerance == d
            }
            (
                Outline { color, inside, square, width, all_layers },
                Outline { color: a, inside: b, square: c, width: d, all_layers: e },
            ) => color == a && inside == b && square == c && width == d && all_layers == e,
            (Erase { shape, intensity }, Erase { shape: a, intensity: i }) => Arc::ptr_eq(shape, a) && intensity == i,
            (Invert { frame }, Invert { frame: f }) => frame == f,
            (Palettize { colors, scope, dither }, Palettize { colors: a, scope: b, dither: c }) => {
                colors[..] == a[..] && scope == b && dither == c
            }
            (Sprite { sprite, scale, pos }, Sprite { sprite: a, scale: b, pos: c }) => sprite == a && scale == b && pos == c,
            (Curve { curve, color, lw, aa }, Curve { curve: a, color: b, lw: c, aa: d }) => {
                curve == a && color == b && lw == c && aa == d
            }
            (Effect(k), Effect(a)) => k == a,
            (KeepLive(s), KeepLive(a)) => s.same(a),
            _ => false,
        }
    }

    /// The swatch as JSON for the state probe (ADR 0049): the op token, the pin, and the few
    /// numbers and colors the shell draws on the swatch.
    fn echo_json(&self, pinned: bool) -> String {
        let (nums, colors): (Vec<f32>, Vec<Rgba8>) = match self {
            RepeatOp::Move { off, .. } => (vec![off.x as f32, off.y as f32], vec![]),
            RepeatOp::Rotate { angle, .. } => (vec![*angle], vec![]),
            RepeatOp::Scale { sx, sy, .. } => (vec![*sx, *sy], vec![]),
            RepeatOp::Flip { horizontal } => (vec![*horizontal as u8 as f32], vec![]),
            RepeatOp::Sprite { scale, .. } => (vec![*scale as f32], vec![]),
            RepeatOp::Bucket { color, .. } | RepeatOp::Outline { color, .. } | RepeatOp::Mask { color, .. }
            | RepeatOp::Curve { color, .. } => {
                (vec![], vec![*color])
            }
            RepeatOp::Shape { color, kind, .. } => (
                vec![match kind {
                    ToolKind::Rectangle => 1.0,
                    ToolKind::Ellipse => 2.0,
                    ToolKind::Triangle => 3.0,
                    _ => 0.0,
                }],
                vec![*color],
            ),
            RepeatOp::ReplaceColor { from, to, .. } => (vec![], vec![*from, *to]),
            // The palette's size, and its first two colors as the swatch's dots.
            RepeatOp::Palettize { colors, .. } => (vec![colors.len() as f32], colors.iter().take(2).copied().collect()),
            RepeatOp::Gradient { spec, .. } => {
                (vec![], spec.stops.first().into_iter().chain(spec.stops.last()).map(|s| s.color).collect())
            }
            RepeatOp::KeepLive(seed) => seed.swatch(),
            _ => (vec![], vec![]),
        };
        let nums: Vec<String> = nums.iter().map(|n| format!("{}", n)).collect();
        let colors: Vec<String> = colors.iter().map(|c| format!("\"{}\"", c.to_hex())).collect();
        // A sprite stamp also hands over its pixels, so the swatch can show the sprite itself.
        let sprite = match self {
            RepeatOp::Sprite { sprite, .. } => format!(",\"s\":[{},{},\"{}\"]", sprite.width(), sprite.height(), sprite.to_hex()),
            RepeatOp::KeepLive(live::LiveSeed::Emoji { sprite, .. }) => {
                format!(",\"s\":[{},{},\"{}\"]", sprite.width(), sprite.height(), sprite.to_hex())
            }
            _ => String::new(),
        };
        format!(
            "{{\"op\":\"{}\",\"pin\":{},\"n\":[{}],\"c\":[{}]{}}}",
            self.label(),
            pinned,
            nums.join(","),
            colors.join(","),
            sprite
        )
    }

    /// Bytes this record retains beyond its inline size, for the checkpoint byte budget. Only
    /// the Eraser's shape is billed (ADR 0044); the older records predate the billing.
    fn retained_bytes(&self) -> usize {
        match self {
            RepeatOp::Erase { shape, .. } => shape.retained_bytes(),
            RepeatOp::Palettize { colors, .. } => colors.len() * 4,
            RepeatOp::KeepLive(seed) => seed.retained_bytes(),
            _ => 0,
        }
    }
}

/// Apply a move draft's lift+move to `frame` in place: clear the origin (the selected pixels, or the
/// whole layer for a layer move) and blit the lifted content at the current offset, honoring Wrap.
/// Shared by the display preview (on a throwaway clone) and `move_draft_commit` (on the real frame),
/// so both render identically. Returns the translated selection mask for a selection move (for the
/// marquee + commit), else `None`.
fn move_draft_paint(d: &MoveDraft, frame: &mut crate::document::Frame, wrap: EdgeWrap, canvas: IRect) -> Option<Mask> {
    if d.is_selection {
        let sel = d.sel_before.as_deref()?;
        let bb = sel.bounds()?;
        // One float for a layer move, one per unlocked layer for a frame move (ADR 0041).
        for f in &d.floats {
            if let Some(li) = frame.layer_index_by_id(f.lid) {
                let buf = &mut frame.layers[li].pixels;
                for j in 0..bb.h as i32 {
                    for i in 0..bb.w as i32 {
                        if sel.get(bb.x + i, bb.y + j) {
                            buf.set(bb.x + i, bb.y + j, Rgba8::TRANSPARENT);
                        }
                    }
                }
                let dest = Point::new(f.anchor.x + d.offset.x, f.anchor.y + d.offset.y);
                if wrap.any() {
                    buf.blit_wrapped(&f.pixels, dest.x, dest.y, canvas, wrap);
                } else {
                    buf.blit_over(&f.pixels, dest);
                }
            }
        }
        Some(if wrap.any() {
            sel.translated_wrapped(d.offset.x, d.offset.y, canvas, wrap)
        } else {
            sel.translated(d.offset.x, d.offset.y)
        })
    } else {
        for f in &d.floats {
            if let Some(li) = frame.layer_index_by_id(f.lid) {
                // A whole-layer move carries the layer's Effects along (ADR 0064).
                crate::fx::translate(&mut frame.layers[li].effects, d.offset.x, d.offset.y);
                // A Live layer is moved by shifting its settings; one the engine can draw is
                // then redrawn (whole again where it had been cut at the canvas edge).
                if frame.layers[li].move_live(d.offset.x, d.offset.y, canvas) {
                    continue;
                }
                // A Text or Emoji layer moves as a pure shift, never wrapped: its pixels must
                // stay what a redraw from its settings would draw.
                // It is shifted from what the layer holds NOW, not from the lift: an undo while
                // the Draft was open may have changed the settings, and the two must agree.
                let held = frame.layers[li].live.is_some();
                let wrap = if held { EdgeWrap::OFF } else { wrap };
                let now = held.then(|| frame.layers[li].pixels.clone());
                let src = now.as_ref().unwrap_or(&f.pixels);
                let buf = &mut frame.layers[li].pixels;
                buf.clear();
                if wrap.any() {
                    buf.blit_wrapped(src, d.offset.x, d.offset.y, canvas, wrap);
                } else {
                    buf.blit_over(src, Point::new(d.offset.x, d.offset.y));
                }
            }
        }
        None
    }
}

/// Whether two COW selection snapshots represent the same selection. Fast path: identical `Arc`
/// (the common case for a pixel-only edit, which reuses one snapshot for before+after) short-
/// circuits before any bit comparison.
fn sel_eq(a: &Option<Arc<Mask>>, b: &Option<Arc<Mask>>) -> bool {
    match (a, b) {
        (None, None) => true,
        (Some(x), Some(y)) => Arc::ptr_eq(x, y) || x == y,
        _ => false,
    }
}

/// Smallest rectangle covering both `a` and `b`.
/// One pixel of the pixel-perfect Pencil tail: the pixel the stroke path plotted, plus every
/// image of it under the mirror (ADR 0026) with the color each image had **at its own plot
/// time** — today's Pencil rule applied per image. A pixel the stroke had already painted (as a
/// deliberate pixel or as another pixel's image) therefore stays painted when a corner-double is
/// restored, which keeps a stroke that crosses its own axis symmetric and gap-free (a
/// first-touch map would un-paint it). `n ≤ 4`; the primary is `at[0]`.
#[derive(Clone, Copy, Debug)]
struct PpPixel {
    p: Point,
    at: [(Point, Rgba8); 4],
    n: u8,
}

impl PpPixel {
    /// A tail seed for an already-painted pixel (restoring it is a visual no-op).
    fn seed(p: Point, current: Rgba8) -> PpPixel {
        PpPixel { p, at: [(p, current); 4], n: 1 }
    }
    /// Restore every image to the color it had when this pixel was plotted.
    fn restore(&self, buf: &mut RgbaBuffer) {
        for &(q, orig) in &self.at[..self.n as usize] {
            buf.set(q.x, q.y, orig);
        }
    }
}

/// Plot `c` and all its images under `mirror` for the pixel-perfect Pencil, capturing each
/// image's pre-plot color (see [`PpPixel`]).
#[allow(clippy::too_many_arguments)]
fn pp_plot(
    buf: &mut RgbaBuffer,
    sel: Option<&Mask>,
    gate: Option<PatternGate>,
    clip: tool::Clip,
    mirror: Mirror,
    c: Point,
    color: Rgba8,
) -> PpPixel {
    let mut e = PpPixel { p: c, at: [(c, Rgba8::TRANSPARENT); 4], n: 0 };
    for q in mirror.images(c) {
        // Under Wrap (ADR 0057) the image lands folded, so that is the pixel to capture and,
        // on a corner, to restore. An image outside the window writes nothing either way.
        let q = clip.admit(q.x, q.y).map_or(q, |(x, y)| Point::new(x, y));
        let orig = buf.get(q.x, q.y);
        tool::plot(buf, sel, gate, clip, q.x, q.y, color, PaintMode::Replace);
        e.at[e.n as usize] = (q, orig);
        e.n += 1;
    }
    e
}

/// Pixel-perfect corner test: is `b` the redundant middle of an L-shaped elbow `a → b → c`?
/// True when `a` and `c` are diagonal neighbors (one step apart on both axes) and `b` is the
/// orthogonal pixel wedged between them — the "corner double" a hand would never place.
fn pp_corner(a: Point, b: Point, c: Point) -> bool {
    (a.x == b.x || a.y == b.y)
        && (c.x == b.x || c.y == b.y)
        && (a.x - c.x).abs() == 1
        && (a.y - c.y).abs() == 1
}

/// `d.clamp(lo, hi)`, except that an inverted range (`lo > hi`: the thing being clamped is larger
/// than the window it must stay inside) yields 0 — "hold still" — instead of panicking.
fn clamp_or_hold(d: i32, lo: i32, hi: i32) -> i32 {
    if lo > hi {
        0
    } else {
        d.clamp(lo, hi)
    }
}

fn union_irect(a: crate::geom::IRect, b: crate::geom::IRect) -> crate::geom::IRect {
    let x = a.x.min(b.x);
    let y = a.y.min(b.y);
    let right = a.right().max(b.right());
    let bottom = a.bottom().max(b.bottom());
    crate::geom::IRect::new(x, y, (right - x) as u32, (bottom - y) as u32)
}

pub struct Session {
    pub doc: Document,
    pub tool: ToolKind,
    pub settings: ToolSettings,
    /// How the next selection-tool gesture composes with the current selection (Replace/Add/…).
    /// Transient tool setting — like brush size, it is neither undone nor persisted. The mask
    /// itself now lives on [`Document`] (`doc.selection`) so it is undoable and serialized.
    pub selection_mode: CombineMode,
    /// Layers (within the active frame) selected to move/transform together (SPEC §15).
    /// The Move group: layer **ids** (not indices) in the active frame that translate
    /// together. Empty means "no group" — Move and nudge fall back to the active layer, which
    /// is what makes a one-member group a real, distinguishable state (ADR 0013). Held by id
    /// so reorder/remove cannot make it stale; transient — cleared on frame change, on layer
    /// activation, and on document change. Session-only: never persisted, never named in the DSL.
    pub move_group: Vec<u32>,
    /// Precision-pencil reticle position + active pen stroke (draw-by-button, off-finger).
    cursor: Point,
    /// The open precision drag segment — the pen path's stroke unit (ADR 0007: in precision
    /// mode, a Stroke = one drag segment). Carries the segment's undo scope and, for the
    /// single-coat tools, its coat — so every clear site drops both together.
    pen_segment: Option<PenSegment>,
    /// Precision "Hold": the pen is logically down (drag segments paint). Each segment opens and
    /// commits its own `pen_segment` edit (`cursor_stroke_begin`/`cursor_stroke_end`), so
    /// Undo mid-Hold reverts the LAST drag, not everything since Hold began.
    pen_held: bool,
    /// Pixel-perfect corner-filter tail for the precision pen line: the reticle path has no
    /// [`Stroke`], so its tail lives here (see `Stroke::pp` for the pointer-stroke twin).
    pen_pp: Vec<PpPixel>,
    clipboard: Option<(RgbaBuffer, Point)>,
    /// Bumped on every clipboard write (copy/cut) and on the load-time clear — the shell's
    /// clipboard-swatch cache key (cheaper than hashing the pixels; the probe exposes it).
    clipboard_gen: u32,
    // A pending paste: the clipboard pixels floating at a top-left position, previewed semi-
    // transparently and movable until committed (Copy & Paste tool). Editor state, not undoable
    // until commit.
    paste_draft: Option<(RgbaBuffer, Point)>,
    /// The open mask draft (ADR 0039): a display-only preview of a mask the shell may stamp.
    /// Never journaled, so it is outside checkpoints and `is_quiescent`. See `session/mask.rs`.
    mask_draft: Option<mask::MaskDraft>,
    /// The open sprite draft (ADR 0059): the same kind of display-only preview, for a color
    /// sprite. See `session/sprite.rs`.
    sprite_draft: Option<sprite::SpriteDraft>,
    /// The open curve draft (ADR 0094): likewise, for the Curve tool. See `session/curve.rs`.
    curve_draft: Option<curve::Curve>,
    rng: SeededRng,
    clock: VirtualClock,
    playing: bool,
    /// Playback timeline cache: `play_prefix[i]` = Σ durations[0..=i] (µs), plus the total.
    /// Rebuilt lazily when dirty; every exec'd action except `AdvanceClock` dirties it
    /// (over-invalidation is safe — the rebuild is one O(frames) pass), as do the non-DSL
    /// document swaps (load, checkpoint restore). Powers the O(log n) [`Session::play_status`]
    /// polled every vsync during playback. [battery F15/R3]
    play_prefix: Vec<u64>,
    play_total: u64,
    /// How many frames play, and the first and last of them (ADR 0082); cached with the prefix.
    play_shown: usize,
    play_first: usize,
    play_last: usize,
    play_cache_dirty: bool,
    stroke: Option<Stroke>,
    /// The open Stroke Draft's coat while no stroke is in flight (ADR 0046): several strokes
    /// max-combine into this ONE coat, previewed like a live stroke and resolved into the
    /// layer only by `stroke_draft_commit`. While a stroke of the Draft is in flight the coat
    /// rides `stroke`/`pen_segment` (so every mid-stroke path is the ADR 0007 one) and this
    /// is `None`; `coat_draft_steps` is what says a Draft exists either way.
    coat_draft: Option<StrokeCoat>,
    /// One entry per stroke of the open Draft: the coat's coverage as it stood BEFORE that
    /// stroke (`None` = nothing covered yet), so `stroke_draft_undo` and a canceled stroke
    /// can take exactly one stroke back. Empty when no Draft is open.
    coat_draft_steps: Vec<Option<CoatShape>>,
    /// Uncommitted figure (Line/Rectangle/Ellipse) being previewed and fine-tuned: its two
    /// defining endpoints in canvas pixels. The active tool decides how it renders. `None` when
    /// no draft is pending. Committed (rasterized) only on an explicit `shape_commit()`.
    shape_draft: Option<(Point, Point)>,
    /// The (frame id, layer id) of the Live layer under edit, set by `LiveEdit()` (ADR 0073):
    /// the Draft of its tool writes back to it. `None`, or another layer active: a Draft is
    /// something new.
    live_edit: Option<(u32, u32)>,
    /// The place in that layer's Effect list of the Gradient overlay under edit, set by
    /// `EffectEdit(layer, index)` (ADR 0075): the gradient Draft writes back to that Effect.
    /// Means something only while `live_edit` names the active layer; `LiveEdit()` clears it.
    fx_edit: Option<usize>,
    /// Rotation of the pending shape draft (radians, around the box center). Only the figure shapes
    /// (Rectangle/Ellipse/Triangle) honor it; Line/Gradient ignore it. Reset on commit/cancel.
    shape_rotation: f32,
    /// Horizontal skew of the pending Triangle draft's apex along its top edge, in [-1, 1] (0 = a
    /// centered isosceles triangle; ±1 = apex over a base corner = a right triangle). Triangle-only;
    /// reset on commit/cancel.
    triangle_tip: f32,
    last_gradient: LastGradient,
    /// Move-layer drag state: pre-drag pixel snapshots of each moved layer, plus the pre-drag
    /// frame (and its id) for a single grouped undo. Set on pointer_down, cleared on pointer_up.
    move_layers: Vec<(usize, RgbaBuffer)>,
    move_before: Option<(u32, crate::document::Frame)>,
    /// Union opaque bounding box of the moved layers at drag start (for "protect pixels" clamping).
    move_bbox: Option<crate::geom::IRect>,
    /// The pending move draft (relocatable, semi-transparently washed, committed on demand). The
    /// shell drives it via `MoveDraftBegin`/`MoveDraftMove`/`MoveDraftCommit`/`MoveDraftCancel`.
    move_draft: Option<MoveDraft>,
    /// The pending free-angle rotation draft (Rotate tool's "Angle" mode). Non-destructive, washed
    /// like a move draft, committed on demand. Driven via `RotateDraftBegin`/`RotateDraftSetAngle`/
    /// `RotateDraftCommit`/`RotateDraftCancel`; see `session/canvas.rs`.
    rotate_draft: Option<RotateDraft>,
    /// The pending free-scale draft (Resize tool). Non-destructive, washed like a rotate draft,
    /// committed on demand. Driven via `ScaleDraftBegin`/`ScaleDraftSet`/`ScaleDraftCommit`/
    /// `ScaleDraftCancel`; see `session/canvas.rs`.
    scale_draft: Option<ScaleDraft>,
    /// While a selection-mask drag is in progress (`MoveSelectionBegin`→`MoveSelectionCommit`), the
    /// selection at drag start. Set ⇒ the per-step `MoveSelection`s update the mask in place without
    /// recording, and the commit records a single undo step for the whole drag. `None` ⇒ a one-shot
    /// `MoveSelection` (DSL/nudge) records its own step immediately.
    move_sel_before: Option<Option<Arc<Mask>>>,
    /// Test/stress-lab override of the document memory budgets (soft, hard); `None` = the
    /// `document::MEM_*_BUDGET` defaults. See SPEC §8.2b.
    mem_budget_override: Option<(usize, usize)>,
    /// Unique tile payload at the last exact census (`Document::unique_payload_bytes`).
    mem_exact: usize,
    /// Upper bound on unique-payload growth since `mem_exact` (Σ patch tiles × 4096). While
    /// `mem_exact + mem_slack ≤ soft budget` no exact walk is needed on the hot edit path.
    mem_slack: usize,
    /// Count of mutations rolled back / refused by the memory budget (monotonic; the shell
    /// watches it to surface a snackbar).
    mem_refusals: u32,
    /// Human-readable label of the last budget refusal.
    mem_last_refusal: Option<String>,
    /// Count of verbs refused for ANY reason (monotonic; memory refusals bump it too). The
    /// frame-set batch verbs (ADR 0031) decline as a whole — an out-of-range set, the frame or
    /// layer cap, a delete that would empty the roll — and the shell tells a new refusal from
    /// the last one by this sequence. Like `mem_refusals`, it is telemetry: not restored by
    /// checkpoints, reset only by the `NewDocument` whole-session replacement.
    refusal_seq: u64,
    /// Human-readable reason of the last refusal of any kind (user-facing, 1-based frames).
    last_refusal: Option<String>,
    /// How many edits have cut art off at the edge of the off-canvas area (ADR 0092): monotonic,
    /// for the shell to say so. Not a refusal, the edit was made.
    art_cuts: u32,
    /// Replay checkpoints (Journal scrubbing). Lives on Session so the FFI stays a plain
    /// method call, but is explicitly carried across the `NewDocument` whole-session reset
    /// (the `NewDocument` arm in parse.rs) — any future whole-`*self` replacement must
    /// repeat that carry. See `session/checkpoint.rs`.
    checkpoints: checkpoint::CheckpointStore,
    /// The last repeatable committed op (ADR 0017), re-executed by `Repeat()` on the live target.
    /// Survives Undo/Redo (the record is independent of history); dies with the document — the
    /// `NewDocument` whole-session reset drops it implicitly, `adopt_loaded_doc` explicitly.
    /// Carried by replay checkpoints so a scrubbed `Repeat()` replays identically.
    repeat_record: Option<RepeatOp>,
    /// The operation under way, for the history records it makes (ADR 0063). Set by `exec`
    /// from the verb, and by `run_op` from the operation a Repeat or an Echo re-executes.
    pub(crate) op: Op,
    /// How the operation under way is being used (ADR 0069; `history::Record::detail`). Set
    /// wherever `op` is.
    pub(crate) detail: String,
    /// Set when the verb under way acts as a tool (a stroke, a figure, a tap): the detail is
    /// then that tool's settings (`tool_detail`), whatever `detail` holds.
    pub(crate) detail_tool: Option<ToolKind>,
    /// The shell's words for the next step (`StepNote`): what a Text or an Emoji step says.
    /// Taken by the next stamp or Keep live of a Text or an Emoji.
    pub(crate) note: Option<String>,
    /// The Echo strip (ADR 0049): the last [`ECHO_SLOTS`] recorded operations, newest first
    /// among the unpinned slots; a pinned swatch keeps its index. `Echo(i, …)` re-executes one
    /// against the live target and never reorders the strip.
    echo_strip: Vec<EchoSlot>,
    /// True while `Repeat()` or `Echo()` re-executes a record: the arming the re-executed verbs
    /// do must not push the strip.
    echo_replaying: bool,
    /// How onion skin draws (ADR 0087). View state set by the shell; never journaled or saved.
    onion: render::OnionSkin,
    /// The ghosts last drawn (see session/onion.rs).
    onion_cache: std::cell::RefCell<Option<onion::OnionCache>>,
    /// The blended tiles of the last display (ADR 0092). Derived, so never saved or compared.
    composite_cache: std::cell::RefCell<render::CompositeCache>,
    /// The pending Effect preview (ADR 0064): display-only, dropped by the next verb.
    effect_preview: Option<effects::EffectPreview>,
    /// The Effect list `CopyEffects` remembered for `PasteEffects` (ADR 0064). Dies with the
    /// document and rides replay checkpoints, like the Repeat record.
    effects_clipboard: Option<Vec<crate::fx::Effect>>,
    /// True while a Live verb rewrites its own layer's pixels, so the paint guard
    /// (`keep_live_pixels`) does not take the write for a stray paint.
    live_write: bool,
    /// Set when a look refresh stopped at the memory budget (`refresh_looks_within`); the
    /// structural budget gate reads and clears it, and the change is rolled back.
    look_overflow: bool,
    /// The offset of the Move tool's pointer drag in flight, for the Effects it carries.
    move_drag_offset: Point,
}

impl Session {
    pub fn new(w: u16, h: u16) -> Self {
        Session {
            doc: Document::new(w, h),
            tool: ToolKind::Pencil,
            settings: ToolSettings::default(),
            selection_mode: CombineMode::Replace,
            move_group: Vec::new(),
            cursor: Point::new(w as i32 / 2, h as i32 / 2),
            pen_segment: None,
            pen_held: false,
            pen_pp: Vec::new(),
            clipboard: None,
            clipboard_gen: 0,
            paste_draft: None,
            mask_draft: None,
            sprite_draft: None,
            curve_draft: None,
            rng: SeededRng::default(),
            clock: VirtualClock::default(),
            playing: false,
            play_prefix: Vec::new(),
            play_total: 0,
            play_shown: 0,
            play_first: 0,
            play_last: 0,
            play_cache_dirty: true,
            stroke: None,
            coat_draft: None,
            coat_draft_steps: Vec::new(),
            shape_draft: None,
            live_edit: None,
            fx_edit: None,
            shape_rotation: 0.0,
            triangle_tip: 0.0,
            last_gradient: None,
            move_layers: Vec::new(),
            move_before: None,
            move_bbox: None,
            move_draft: None,
            rotate_draft: None,
            scale_draft: None,
            move_sel_before: None,
            mem_budget_override: None,
            mem_exact: 0,
            mem_slack: 0,
            mem_refusals: 0,
            mem_last_refusal: None,
            refusal_seq: 0,
            last_refusal: None,
            checkpoints: checkpoint::CheckpointStore::default(),
            repeat_record: None,
            op: Op::Edit,
            detail: String::new(),
            detail_tool: None,
            note: None,
            echo_strip: Vec::new(),
            echo_replaying: false,
            onion: render::OnionSkin::default(),
            composite_cache: Default::default(),
            art_cuts: 0,
            onion_cache: std::cell::RefCell::new(None),
            effect_preview: None,
            effects_clipboard: None,
            live_write: false,
            look_overflow: false,
            move_drag_offset: Point::new(0, 0),
        }
    }

    pub fn empty() -> Self {
        Session::new(64, 64)
    }

    /// Replace the selection and record the change as one undo step. Used by the *standalone*
    /// selection ops (marquee, invert, select-all/none, move-mask, select-by-alpha). Records nothing
    /// when the mask is unchanged. Changes that ride along with a pixel/structural edit (Move drag,
    /// nudge, crop/resize/rotate clear) instead assign `self.doc.selection` directly and let that
    /// edit's record capture the transition.
    fn set_selection(&mut self, new: Option<Mask>) {
        let before = self.doc.selection.clone();
        // Empty ⇒ None (Document::selection invariant): a combine that leaves zero pixels selected
        // (e.g. Subtract covering the whole selection) clears it, so drawing is free again.
        self.doc.selection = new.and_then(Mask::nonempty).map(Arc::new);
        if !sel_eq(&before, &self.doc.selection) {
            // A tap of a selection tool is named after the tool; any other verb that ends up
            // here (a settle) keeps the plain name.
            let detail = if self.op == Op::Select { self.cur_detail() } else { String::new() };
            self.doc.record_selection(before, Tag::new(Op::Select, detail));
        }
    }

    /// The name and detail of the operation under way, for a history record.
    fn tag(&self) -> Tag {
        Tag::new(self.op, self.cur_detail())
    }

    /// The detail of the operation under way (ADR 0069).
    fn cur_detail(&self) -> String {
        match self.detail_tool {
            Some(tool) => self.tool_detail(tool),
            None => self.detail.clone(),
        }
    }

    /// How `tool` is set up right now, as History detail parts: what a stroke, figure or tap
    /// made with it would say. The color and the size always; the rest only where it is the
    /// tool's own parameter or is off its default.
    fn tool_detail(&self, tool: ToolKind) -> String {
        use ToolKind as T;
        let s = &self.settings;
        paint_detail(
            tool,
            s.primary,
            if matches!(tool, T::Line | T::Rectangle | T::Ellipse | T::Triangle) { s.line_width } else { s.brush_size },
            s.brush_shape,
            if tool == T::Eraser { s.erase_intensity } else { s.intensity },
            PaintExtras {
                fill: s.shape_fill,
                erase_frame: s.erase_frame,
                threshold: s.threshold,
                contiguous: s.contiguous,
                all_layers: s.fill_all_layers,
                gradient: Some(&s.gradient),
            },
        )
    }

    /// Current selection as an owned mask for read-only use (clip regions, bounds), cloning out of
    /// the COW `Arc`. `None` when there is no selection. Prefer [`selection_arc`](Self::selection_arc)
    /// on the per-pointer-event paint path — this makes a full 72 KiB (storage-sized) deep copy.
    fn selection_clone(&self) -> Option<Mask> {
        self.doc.selection.as_deref().cloned()
    }

    /// A cheap COW handle on the current selection for read-only tool use: an `Arc` refcount bump,
    /// not the 72 KiB deep copy [`selection_clone`](Self::selection_clone) makes. The paint tools
    /// take `Option<&Mask>`, so the hot per-stamp sites pass `selection_arc().as_deref()`. Sound
    /// because the returned owned `Arc` ends the `&self.doc` borrow before the layer buffer is
    /// borrowed `&mut` — the two are disjoint fields. [audit C-2]
    fn selection_arc(&self) -> Option<Arc<Mask>> {
        self.doc.selection.clone()
    }

    /// Compose `shape` into the current selection per `mode` and record it as one undo step (the
    /// shared body of the marquee tools and select-by-alpha).
    fn combine_selection(&mut self, shape: &Mask, mode: CombineMode) {
        let s = self.doc.storage();
        let (w, h) = (s.w as u32, s.h as u32);
        // Hold the incoming shape inside the selectable window (canvas, or storage under overscan) so
        // a gesture that strays into the gutter can't select off-canvas pixels unless allowed.
        let mut shape = shape.clone();
        shape.intersect_rect(self.selection_clip());
        let mut m = self.selection_clone().unwrap_or_else(|| Mask::new(w, h));
        m.combine(&shape, mode);
        self.set_selection(Some(m));
    }

    // ---- read API used by FFI / tests / probes ----

    pub fn size(&self) -> (u16, u16) {
        (self.doc.size.w, self.doc.size.h)
    }

    /// The dimensions of the buffer `display_bytes` returns and the coverage `outline_mask_bytes`
    /// writes: the whole storage (canvas + gutter) when the overscan view is on, else the canvas.
    pub fn display_size(&self) -> (u32, u32) {
        if self.settings.overscan_view {
            let s = self.doc.storage();
            (s.w as u32, s.h as u32)
        } else {
            (self.doc.size.w as u32, self.doc.size.h as u32)
        }
    }

    /// The storage (canvas + gutter) dimensions of every layer buffer, regardless of the
    /// overscan view — what `composite_frame_storage_bytes` fills.
    pub fn storage_size(&self) -> (u32, u32) {
        let s = self.doc.storage();
        (s.w as u32, s.h as u32)
    }

    pub fn composite_active_bytes(&self) -> Vec<u8> {
        // The live coat rides along (matched by frame id inside) so mid-stroke composites —
        // Watch replay scrubbing and Timelapse sampling halt between PointerDown and PointerUp —
        // show the stroke forming instead of a pristine layer (ADR 0007).
        render::composite_frame_ov(self.doc.active_frame(), self.doc.canvas_rect(), self.live_coat())
            .to_rgba_bytes()
    }

    pub fn composite_frame_bytes(&self, frame: usize) -> Vec<u8> {
        let f = &self.doc.frames[frame.min(self.doc.frames.len() - 1)];
        // Export/publish path: always the canvas window, never the gutter. The live coat rides
        // along (frame-id matched inside) for the mid-stroke replay/timelapse samplers.
        render::composite_frame_ov(f, self.doc.canvas_rect(), self.live_coat()).to_rgba_bytes()
    }

    /// One frame composited over the **whole storage area** (canvas + gutter), undimmed — the
    /// backdrop the import Place page draws so parked pixels show around the canvas (ADR 0030).
    /// Never an export path: exports stay canvas-cropped.
    pub fn composite_frame_storage_bytes(&self, frame: usize) -> Vec<u8> {
        let f = &self.doc.frames[frame.min(self.doc.frames.len() - 1)];
        render::composite_frame_ov(f, self.doc.storage_rect(), self.live_coat()).to_rgba_bytes()
    }

    /// Content hash of a frame (low 64 bits) — used by the shell to cache thumbnails.
    pub fn frame_hash(&self, frame: usize) -> u64 {
        let i = frame.min(self.doc.frames.len() - 1);
        self.doc.frames[i].content_hash() as u64
    }

    /// A small nearest-downscaled composite of `frame` (`tw`×`th` straight RGBA) for the
    /// film-roll and Frames-page thumbnails — keeps shell memory bounded for big animations.
    /// Point-sampled (ADR 0031): only the `tw×th` source pixels are composited, through
    /// `render::FrameSampler`, so a 96 px thumb of a 512² frame costs ~9k composites instead of
    /// 262k; byte-identical to sampling the full composite (pinned by
    /// `frame_thumb_bytes_matches_full_composite_reference`).
    pub fn frame_thumb_bytes(&self, frame: usize, tw: u32, th: u32) -> Vec<u8> {
        let i = frame.min(self.doc.frames.len() - 1);
        let (w, h) = (self.doc.size.w as u32, self.doc.size.h as u32);
        let org = self.doc.origin();
        let smp = render::FrameSampler::new(&self.doc.frames[i], self.live_coat());
        let (tw, th) = (tw.max(1), th.max(1));
        let mut out = vec![0u8; (tw * th * 4) as usize];
        for ty in 0..th {
            for tx in 0..tw {
                let sx = org.x + (tx * w / tw) as i32;
                let sy = org.y + (ty * h / th) as i32;
                let c = smp.sample(sx, sy);
                let o = ((ty * tw + tx) * 4) as usize;
                out[o] = c.r;
                out[o + 1] = c.g;
                out[o + 2] = c.b;
                out[o + 3] = c.a;
            }
        }
        out
    }

    /// A `tw`×`th` nearest-downscaled thumbnail of a single layer as the frame shows it — its
    /// pixels, or its look when it has Effects (ADR 0064) — straight RGBA, transparent where
    /// empty; for the layers film-strip, which shows each layer alone.
    pub fn layer_thumb_bytes(&self, frame: usize, layer: usize, tw: u32, th: u32) -> Vec<u8> {
        let fi = frame.min(self.doc.frames.len().saturating_sub(1));
        let f = &self.doc.frames[fi];
        if f.layers.is_empty() {
            return Vec::new();
        }
        let li = layer.min(f.layers.len() - 1);
        let src = f.layers[li].shown();
        let (w, h) = (self.doc.size.w as u32, self.doc.size.h as u32);
        let org = self.doc.origin(); // sample the canvas window of the storage-sized layer buffer
        let (tw, th) = (tw.max(1), th.max(1));
        let mut out = vec![0u8; (tw * th * 4) as usize];
        for ty in 0..th {
            for tx in 0..tw {
                let sx = org.x + (tx * w / tw) as i32;
                let sy = org.y + (ty * h / th) as i32;
                let c = src.get(sx, sy);
                let o = ((ty * tw + tx) * 4) as usize;
                out[o] = c.r;
                out[o + 1] = c.g;
                out[o + 2] = c.b;
                out[o + 3] = c.a;
            }
        }
        out
    }

    /// The full-resolution pixels of a single layer's canvas window as the frame shows it, its
    /// Effects included (w×h straight RGBA, the layer alone — not the composite) — for the layer
    /// PNG export. Bounds-safe: stale indices
    /// clamp, so a bad index can never panic across the FFI boundary; empty when the frame has
    /// no layers.
    pub fn layer_rgba_bytes(&self, frame: usize, layer: usize) -> Vec<u8> {
        let fi = frame.min(self.doc.frames.len().saturating_sub(1));
        let f = &self.doc.frames[fi];
        if f.layers.is_empty() {
            return Vec::new();
        }
        let li = layer.min(f.layers.len() - 1);
        let src = f.layers[li].shown();
        let (w, h) = (self.doc.size.w as u32, self.doc.size.h as u32);
        let org = self.doc.origin(); // the canvas window of the storage-sized layer buffer
        let mut out = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let c = src.get(org.x + x as i32, org.y + y as i32);
                let o = ((y * w + x) * 4) as usize;
                out[o] = c.r;
                out[o + 1] = c.g;
                out[o + 2] = c.b;
                out[o + 3] = c.a;
            }
        }
        out
    }

    /// Pixel-content hash (low 64 bits) of a single layer — for caching layer film-strip
    /// thumbnails. Hashes only the pixel buffer, not layer metadata: `layer_thumb_bytes` renders
    /// raw pixels, so name/visible/locked/opacity changes must not invalidate cached thumbnails
    /// (a full `content_hash` here made the layer-sheet thumb flicker during opacity drags).
    /// Bounds-safe (clamps indices) so it is safe to call across the FFI with possibly stale
    /// indices, unlike the unchecked `layer_hash` used by the CLI probe.
    pub fn layer_thumb_hash(&self, frame: usize, layer: usize) -> u64 {
        let fi = frame.min(self.doc.frames.len().saturating_sub(1));
        let f = &self.doc.frames[fi];
        if f.layers.is_empty() {
            return 0;
        }
        let li = layer.min(f.layers.len() - 1);
        f.layers[li].thumb_hash() as u64
    }

    pub fn display_bytes(&self, onion: bool, grid: bool, checker: bool) -> Vec<u8> {
        let (buf, window) = self.display_buffer(onion, grid, checker);
        buf.to_rgba_bytes_rect(window)
    }

    /// [`display_bytes`](Self::display_bytes) straight into the shell's buffer, with the colors
    /// premultiplied if asked (Flutter's raw decode wants that). Returns the bytes written, or
    /// `None` when `out` is too small. The display is fetched on every pointer move, and at
    /// 2048×2048 each copy of it is 16 MiB (ADR 0092).
    pub fn display_into(&self, onion: bool, grid: bool, checker: bool, premultiply: bool, out: &mut [u8]) -> Option<usize> {
        let (buf, window) = self.display_buffer(onion, grid, checker);
        buf.write_rgba_rect(window, out, premultiply)
    }

    /// The storage-sized display and the window of it the shell sees.
    fn display_buffer(&self, onion: bool, grid: bool, checker: bool) -> (RgbaBuffer, IRect) {
        let ov = render::Overlays {
            onion: None, // set below, once the frame on display is known
            grid,
            checker_bg: checker,
            // The reticle is now drawn by the UI as a thin, screen-space, marching-ants overlay
            // (not baked into canvas pixels), so the engine no longer renders it.
            cursor: None,
            // The live single-coat stroke previews inside the frame composite (ADR 0007).
            coat: self.live_coat(),
        };
        // A move/rotate draft, a pending HSV / brightness-contrast / levels adjustment, or a
        // gradient draft/drag renders as a display-only preview: composite a clone of the active
        // frame with it applied (the document is untouched until Commit).
        let mut preview = self
            .fx_edit_preview_frame() // a Gradient overlay under edit is drawn from its Draft
            .or_else(|| self.live_edit_preview_frame()) // likewise a Shape or Gradient layer
            .or_else(|| self.held_edit_preview_frame()) // likewise a Text or Emoji layer
            .or_else(|| self.curve_edit_preview_frame()) // likewise a Curve layer
            .or_else(|| self.mask_draft_preview_frame())
            .or_else(|| self.sprite_draft_preview_frame())
            .or_else(|| self.curve_draft_preview_frame())
            .or_else(|| self.move_draft_preview_frame())
            .or_else(|| self.rotate_draft_preview_frame())
            .or_else(|| self.scale_draft_preview_frame())
            .or_else(|| self.hsv_preview_frame())
            .or_else(|| self.bc_preview_frame())
            .or_else(|| self.levels_preview_frame())
            .or_else(|| self.gradient_preview_frame())
            .or_else(|| self.effect_preview_frame());
        // A move, rotate, or scale draft washes what its layers show (`wash_shown`), so the
        // looks of the repainted layers are built once here, for the composite and the wash both.
        if self.move_draft.is_some() || self.rotate_draft.is_some() || self.scale_draft.is_some() {
            if let Some(p) = preview.as_mut() {
                p.refresh_looks();
            }
        }
        let frame = preview.as_ref().unwrap_or_else(|| self.doc.active_frame());
        // Onion skin (ADR 0087): the neighbor frames' ghosts, laid into this frame's stack.
        let ghosts = if onion { self.onion_underlay(frame) } else { None };
        let ov = render::Overlays { onion: ghosts.as_ref().map(|(at, px)| render::Underlay { at: *at, pixels: px }), ..ov };
        // Render the whole storage area so the tool previews (which draw in storage coordinates) need
        // no offset; then crop to the canvas for the normal view, or emit the whole thing (gutter
        // dimmed) for the overscan view. [perf: storage-sized checker fill — optimize if it bites]
        let cache = &mut *self.composite_cache.borrow_mut();
        let mut buf = render::render_display_cached(frame, self.doc.storage_rect(), &ov, Some(cache));
        self.draw_tool_preview(&mut buf, frame);
        self.mask_draft_paint_raw(&mut buf); // only on an uneditable layer (see session/mask.rs)
        self.sprite_draft_paint_raw(&mut buf); // likewise (see session/sprite.rs)
        self.curve_draft_paint_raw(&mut buf); // likewise (see session/curve.rs)
        self.finish_display(buf)
    }

    /// The last step of every editing display: the canvas window of a storage-sized picture, or
    /// all of it with the gutter dimmed under the overscan view.
    fn finish_display(&self, mut buf: RgbaBuffer) -> (RgbaBuffer, IRect) {
        if self.settings.overscan_view {
            self.dim_gutter(&mut buf); // darken the off-canvas gutter so the canvas stands out
            (buf, self.doc.storage_rect())
        } else {
            (buf, self.doc.canvas_rect())
        }
    }

    /// Darken every pixel of the storage-sized display buffer that lies outside the canvas rect — the
    /// off-canvas gutter — so the overscan view reads clearly as "beyond the canvas". Buffer coords
    /// are storage coords (the display was rendered over `storage_rect`).
    fn dim_gutter(&self, buf: &mut RgbaBuffer) {
        buf.wash_outside(self.doc.canvas_rect(), Rgba8::new(0, 0, 0, 130));
    }

    /// Live preview of a drag-in-progress for shape/selection/move tools, drawn on
    /// top of the display so the user can fine-tune before releasing.
    /// Blend a figure (Line/Rectangle/Ellipse) between `a` and `b` into `buf`, honoring the
    /// fill/outline + line-width settings. Used both for the live preview and the draft preview.
    fn render_shape_preview(&self, buf: &mut RgbaBuffer, a: Point, b: Point) {
        let color = self.settings.primary;
        let lw = self.settings.line_width.max(1) as i32;
        let fill = self.settings.shape_fill;
        let rot = self.shape_rotation;
        // Symmetry (ADR 0026): preview through the SAME mirrored coverage map the commit uses
        // (tool::shape_cover_mirrored + tool::cover_color), so preview == commit per pixel and
        // the axis overlap is composited once. The un-mirrored paths below are untouched.
        // Wrap (ADR 0057) takes the same route: the folded figure is one coverage map.
        let mirror = self.mirror();
        let clip = self.write_clip();
        if !mirror.is_none() || clip.wrap.any() {
            let map = tool::shape_cover_mirrored(
                clip,
                mirror,
                self.tool,
                a,
                b,
                rot,
                self.triangle_tip,
                fill,
                self.settings.line_width,
                self.settings.aa,
            );
            map.for_each(|x, y, c| {
                if let Some(src) = tool::cover_color(color, c) {
                    buf.blend_over(x, y, src);
                }
            });
            return;
        }
        // AA (ADR 0008): preview through the SAME coverage dispatch the commit uses
        // (tool::shape_cover_aa + tool::cover_color), so preview == commit per pixel.
        if self.settings.aa {
            tool::shape_cover_aa(crate::raster::Window::ALL, self.tool, a, b, rot, self.triangle_tip, fill, self.settings.line_width, &mut |x, y, c| {
                if let Some(src) = tool::cover_color(color, c) {
                    buf.blend_over(x, y, src);
                }
            });
            return;
        }
        // The Triangle carries its own rotation + apex skew through one path.
        if self.tool == ToolKind::Triangle {
            if fill {
                crate::raster::triangle_filled(crate::raster::Window::ALL, a, b, rot, self.triangle_tip, |x, y| buf.blend_over(x, y, color));
            } else {
                crate::raster::triangle_outline(crate::raster::Window::ALL, a, b, rot, self.triangle_tip, lw, |x, y| buf.blend_over(x, y, color));
            }
            return;
        }
        // A rotated Rectangle/Ellipse previews through the exact inverse-rotation rasteriser.
        if rot.abs() > 1e-4 {
            let k = match self.tool {
                ToolKind::Rectangle => Some(0u8),
                ToolKind::Ellipse => Some(1),
                _ => None,
            };
            if let Some(k) = k {
                crate::raster::rotated_shape(crate::raster::Window::ALL, a, b, rot, k, fill, lw, |x, y| buf.blend_over(x, y, color));
                return;
            }
        }
        match self.tool {
            ToolKind::Line => crate::raster::round_line(crate::raster::Window::ALL, a, b, lw, |x, y| buf.blend_over(x, y, color)),
            ToolKind::Rectangle => {
                if fill {
                    crate::raster::rect_filled(crate::raster::Window::ALL, a, b, |x, y| buf.blend_over(x, y, color));
                } else {
                    crate::raster::rect_outline(crate::raster::Window::ALL, a, b, lw, |x, y| buf.blend_over(x, y, color));
                }
            }
            ToolKind::Ellipse => {
                if fill {
                    crate::raster::ellipse_filled(crate::raster::Window::ALL, a, b, |x, y| buf.blend_over(x, y, color));
                } else {
                    crate::raster::ellipse_outline(crate::raster::Window::ALL, a, b, lw, |x, y| buf.blend_over(x, y, color));
                }
            }
            _ => {}
        }
    }

    /// Live gradient preview: composite a clone of the active frame with the gradient blended onto
    /// the active layer — pixel-exact against what Commit will produce, even under layer opacity,
    /// blend modes, or layers above (unlike the shape previews' blend-over-the-display shortcut).
    /// Covers both the pending draft (`shape_draft`) and a live pointer drag (`stroke`).
    fn gradient_preview_frame(&self) -> Option<Frame> {
        if self.tool != ToolKind::Gradient {
            return None;
        }
        let (a, b) = self
            .shape_draft
            .or_else(|| self.stroke.as_ref().map(|st| (st.start, st.last)))?;
        if self.live_edit_open() || self.fx_edit_target().is_some() {
            return None; // the Gradient layer or overlay under edit is drawn from this Draft instead
        }
        let mut frame = self.doc.active_frame().clone();
        let mut li = frame.active_layer;
        if frame.layers[li].live.is_some() && frame.layers[li].visible {
            // Drawn fresh over a Live layer, the commit goes on a new layer above (ADR 0074):
            // show it there. The stand-in layer never reaches the document.
            li += 1;
            frame.layers.insert(li, crate::document::Layer::new(u32::MAX, self.doc.storage(), ""));
        } else if !self.active_editable() {
            return None;
        }
        let sel = self.selection_clone();
        tool::apply_gradient(
            &mut frame.layers[li].pixels,
            sel.as_ref(),
            self.paint_clip(),
            &self.settings.gradient,
            a,
            b,
            self.doc.origin(),
        );
        Some(frame)
    }

    /// Preview a paste draft: the clip's pixels dimmed (alpha ~60%) and washed with a cyan tint so
    /// it reads as a temporary, not-yet-committed overlay. Cropped to the canvas via `blend_over`.
    fn render_paste_preview(&self, buf: &mut RgbaBuffer, clip: &RgbaBuffer, pos: Point) {
        let tint = Rgba8::new(0, 200, 255, 70); // "this is a draft" wash
        for j in 0..clip.height() as i32 {
            for i in 0..clip.width() as i32 {
                let c = clip.get(i, j);
                if c.a == 0 {
                    continue;
                }
                // Under Wrap (ADR 0057) the preview folds like the commit will.
                let (x, y) = self.settings.edge_wrap.fold(self.doc.canvas_rect(), pos.x + i, pos.y + j);
                buf.blend_over(x, y, Rgba8::new(c.r, c.g, c.b, (c.a as u16 * 3 / 5) as u8));
                buf.blend_over(x, y, tint);
            }
        }
    }

    /// Wash what the lifted layers of a move, rotate, or scale draft show, with the soft
    /// semi-transparent "draft" tint that marks "pending until Commit". `shown` is the frame on
    /// display (the draft's preview clone), and each entry names a lifted layer: with `None` the
    /// whole layer was lifted and everything it shows is washed; with a storage-sized buffer
    /// (a selection's lifted piece, where the draft has put it) the wash is that piece as the
    /// layer's Effects show it. The wash is the look, never the stored pixels: a Transform turns
    /// it, an Outline or a Shadow widens it. Hidden layers show nothing and get no wash (a frame
    /// draft lifts them too, ADR 0041), and a pixel several layers cover is washed once.
    pub(super) fn wash_shown(
        &self,
        buf: &mut RgbaBuffer,
        shown: &Frame,
        lifted: impl Iterator<Item = (u32, Option<RgbaBuffer>)>,
    ) {
        let st = self.doc.storage();
        let mut footprint = Mask::new(st.w as u32, st.h as u32);
        for (lid, piece) in lifted {
            let Some(l) = shown.layer_index_by_id(lid).map(|li| &shown.layers[li]).filter(|l| l.visible) else {
                continue;
            };
            let look = match &piece {
                Some(p) if l.has_look() => std::borrow::Cow::Owned(l.shown_with(p)),
                Some(p) => std::borrow::Cow::Borrowed(p),
                None => l.shown(),
            };
            look.for_each_opaque(|x, y, _| footprint.set(x, y, true));
        }
        let wash = Rgba8::new(0, 200, 255, 60); // soft cyan (matches the paste hue)
        // Everything in the footprint shows something, unless the layers over it hide it.
        let washed = buf.clone();
        let mut left = Vec::new();
        if let Some(bb) = footprint.bounds() {
            for y in bb.y..bb.bottom() {
                for x in bb.x..bb.right() {
                    if footprint.get(x, y) && washed.get(x, y).a == 0 {
                        left.push((x, y));
                    }
                }
            }
        }
        buf.map_opaque(|x, y, c| if footprint.get(x, y) { crate::color::over(wash, c) } else { c });
        for (x, y) in left {
            buf.blend_over(x, y, wash);
        }
    }

    /// `shown` is the frame the display was composited from: a draft's preview clone, or the
    /// active frame.
    fn draw_tool_preview(&self, buf: &mut RgbaBuffer, shown: &Frame) {
        // A pending rotate draft: the preview frame already shows the rotated pixels, so just wash
        // their footprint with the soft "draft" tint so they read as not-yet-committed.
        if self.rotate_draft.as_ref().filter(|d| d.fid == self.doc.active_frame().id).is_some() {
            self.rotate_draft_wash_into(buf, shown);
            return;
        }
        // A pending scale draft: same treatment — the preview frame shows the scaled pixels,
        // the wash marks them as not-yet-committed.
        if self.scale_draft.as_ref().filter(|d| d.fid == self.doc.active_frame().id).is_some() {
            self.scale_draft_wash_into(buf, shown);
            return;
        }
        // A pending move draft: the preview frame already shows the moved pixels, so just wash
        // what they show. Only when the draft's own frame is the one being displayed (the user
        // may have switched frames).
        if let Some(d) = self.move_draft.as_ref().filter(|d| d.fid == self.doc.active_frame().id) {
            let (st, canvas, wrap) = (self.doc.storage(), self.doc.canvas_rect(), self.move_wrap());
            self.wash_shown(
                buf,
                shown,
                d.floats.iter().map(|f| {
                    // A whole-layer move washes the layer as shown; a selection move washes the
                    // lifted piece alone, placed as `move_draft_paint` places it.
                    let piece = d.is_selection.then(|| {
                        let mut p = RgbaBuffer::new(st.w as u32, st.h as u32);
                        let dest = Point::new(f.anchor.x + d.offset.x, f.anchor.y + d.offset.y);
                        if wrap.any() {
                            p.blit_wrapped(&f.pixels, dest.x, dest.y, canvas, wrap);
                        } else {
                            p.blit_over(&f.pixels, dest);
                        }
                        p
                    });
                    (f.lid, piece)
                }),
            );
            return;
        }
        // A pending paste floats above everything as a dimmed, cyan-washed draft until committed.
        if let Some((clip, pos)) = &self.paste_draft {
            self.render_paste_preview(buf, clip, *pos);
            return;
        }
        // Select-Layer: tint exactly the pixels the alpha cutoff would select (active layer's
        // alpha > cutoff — the opaque/drawn pixels), so the user sees pixel-perfectly what an
        // action will use. Shown whenever the tool is active — no stroke needed.
        if self.tool == ToolKind::SelectLayer {
            let cutoff = self.settings.alpha_cutoff;
            let overlay = Rgba8::new(0, 229, 255, 120); // semi-transparent cyan
            let layer = self.doc.active_frame().active_layer();
            // Only pixels with alpha > cutoff (≥0) are tinted, and those are all opaque, so the
            // opaque bounding box is an exact, much smaller scan window than the full canvas. [F-15]
            if let Some(bb) = layer.pixels.opaque_bounds() {
                for y in bb.y..bb.y + bb.h as i32 {
                    for x in bb.x..bb.x + bb.w as i32 {
                        if layer.pixels.get(x, y).a > cutoff {
                            buf.blend_over(x, y, overlay);
                        }
                    }
                }
            }
            return;
        }
        // A pending draft (the forgiving draw → adjust → commit flow) renders on its own,
        // independent of any pointer stroke. (The Gradient's draft previews as a composited
        // preview frame instead — see `gradient_preview_frame`.)
        if let Some((a, b)) = self.shape_draft {
            if self.live_edit_open() {
                return; // the preview frame already shows the Shape layer drawn from this Draft
            }
            match self.tool {
                ToolKind::Line | ToolKind::Rectangle | ToolKind::Ellipse | ToolKind::Triangle => {
                    self.render_shape_preview(buf, a, b);
                    return;
                }
                _ => {}
            }
        }
        let stroke = match &self.stroke {
            Some(s) => s,
            None => return,
        };
        let (a, b) = (stroke.start, stroke.last);
        match self.tool {
            // Legacy immediate-draw previews (CLI / DSL pointer drags); the shell uses the draft
            // path above. Selection-tool outlines are not baked in (the shell draws marching ants).
            ToolKind::Line | ToolKind::Rectangle | ToolKind::Ellipse | ToolKind::Triangle => self.render_shape_preview(buf, a, b),
            ToolKind::Move => {
                if let (Some(float), Some(sel)) = (&stroke.floating, &self.doc.selection) {
                    if let Some(bb) = sel.bounds() {
                        let (dx, dy) = (b.x - a.x, b.y - a.y);
                        let wrap = self.move_wrap();
                        if wrap.any() {
                            buf.blit_wrapped(float, bb.x + dx, bb.y + dy, self.doc.canvas_rect(), wrap);
                        } else {
                            buf.blit_over(float, Point::new(bb.x + dx, bb.y + dy));
                        }
                    }
                }
            }
            _ => {}
        }
    }

    /// The selection mask the shell should outline: the committed selection, or — while a
    /// selection tool is being dragged — a live preview of (current selection ∘ drag shape).
    pub fn outline_mask(&self) -> Option<Mask> {
        let s = self.doc.storage();
        let (w, h) = (s.w as u32, s.h as u32);
        // While a selection rotate draft is open the marquee follows the (preview) rotated mask,
        // even though the document's selection isn't touched until Commit.
        if let Some(m) = self.rotate_draft_outline() {
            return Some(m);
        }
        // Same for a selection scale draft: the marquee follows the scaled (preview) mask.
        if let Some(m) = self.scale_draft_outline() {
            return Some(m);
        }
        // While a selection move draft is open the marquee follows the (preview) move, even though
        // the document's selection isn't touched until Commit.
        if let Some(d) = self.move_draft.as_ref().filter(|d| d.is_selection) {
            if let Some(sel) = d.sel_before.as_deref() {
                let wrap = self.move_wrap();
                return Some(if wrap.any() {
                    sel.translated_wrapped(d.offset.x, d.offset.y, self.doc.canvas_rect(), wrap)
                } else {
                    sel.translated(d.offset.x, d.offset.y)
                });
            }
        }
        if let Some(stroke) = &self.stroke {
            let (a, b) = (stroke.start, stroke.last);
            let shape = match self.tool {
                ToolKind::SelectRect => Some(Mask::from_plot(w, h, |p| crate::raster::rect_filled(crate::raster::Window::ALL, a, b, p))),
                ToolKind::SelectEllipse => Some(Mask::from_plot(w, h, |p| crate::raster::ellipse_filled(crate::raster::Window::ALL, a, b, p))),
                ToolKind::SelectCircle => Some(Mask::from_plot(w, h, |p| crate::raster::circle_filled(a, b, p))),
                ToolKind::SelectPoly | ToolKind::SelectFree => {
                    let path = stroke.path.clone();
                    Some(Mask::from_plot(w, h, |p| crate::raster::polygon_filled(crate::raster::Window::ALL, &path, p)))
                }
                _ => None,
            };
            if let Some(mut shape) = shape {
                shape.intersect_rect(self.selection_clip());
                let mut m = self.selection_clone().unwrap_or_else(|| Mask::new(w, h));
                m.combine(&shape, self.selection_mode);
                return Some(m);
            }
        }
        self.selection_clone()
    }

    /// Cheap presence check for [`outline_mask_bytes`]: false only when NOTHING could
    /// produce an outline — no selection rotate/scale/move draft, no selection-tool stroke,
    /// and an empty/absent committed selection. Deliberately conservative (a draft whose
    /// mask resolves empty still reports true; the shell then just performs the fetch it
    /// would have performed anyway): it must never report false when [`outline_mask`]
    /// would be non-empty. Lets the shell's plain-drawing hot path skip the storage-sized
    /// mask fill + copy + scan entirely. [battery F13]
    pub fn outline_present(&self) -> bool {
        if self.rotate_draft.as_ref().is_some_and(|d| d.is_selection) {
            return true;
        }
        if self.scale_draft.as_ref().is_some_and(|d| d.is_selection) {
            return true;
        }
        if self
            .move_draft
            .as_ref()
            .is_some_and(|d| d.is_selection && d.sel_before.is_some())
        {
            return true;
        }
        if self.stroke.is_some()
            && matches!(
                self.tool,
                ToolKind::SelectRect
                    | ToolKind::SelectEllipse
                    | ToolKind::SelectCircle
                    | ToolKind::SelectPoly
                    | ToolKind::SelectFree
            )
        {
            return true;
        }
        self.doc.selection.as_deref().is_some_and(|m| !m.is_empty())
    }

    /// Fill `out` with 1-byte-per-pixel selection coverage (1=selected). Returns the number
    /// of bytes written, or 0 when there is nothing to outline.
    pub fn outline_mask_bytes(&self, out: &mut [u8]) -> usize {
        let m = match self.outline_mask() {
            Some(m) if !m.is_empty() => m,
            _ => return 0,
        };
        // Overscan on → emit the whole storage-sized mask (the shell traces gutter edges too);
        // otherwise emit just the canvas window, offset by the gutter origin so a canvas coordinate
        // maps to the right storage cell.
        let (w, h, org) = if self.settings.overscan_view {
            let st = self.doc.storage();
            (st.w as usize, st.h as usize, Point::new(0, 0))
        } else {
            (self.doc.size.w as usize, self.doc.size.h as usize, self.doc.origin())
        };
        let n = (w * h).min(out.len());
        for (i, slot) in out.iter_mut().enumerate().take(n) {
            let x = org.x + (i % w) as i32;
            let y = org.y + (i / w) as i32;
            *slot = m.get(x, y) as u8;
        }
        n
    }

    /// Bounds-safe pixel read for FFI/CLI probes: clamps a stale frame/layer index (and
    /// `RgbaBuffer::get` already returns transparent out of bounds), so a bad index can never panic
    /// across the boundary. [audit F-28]
    pub fn pixel(&self, f: usize, l: usize, x: i32, y: i32) -> Rgba8 {
        // `x,y` are canvas-relative (gutter reachable via negative / ≥ canvas coords); map to storage.
        let o = self.doc.origin();
        let (x, y) = (x + o.x, y + o.y);
        let frame = match self.doc.frames.get(f.min(self.doc.frames.len().saturating_sub(1))) {
            Some(fr) => fr,
            None => return Rgba8::TRANSPARENT,
        };
        match frame.layers.get(l.min(frame.layers.len().saturating_sub(1))) {
            Some(layer) => layer.pixels.get(x, y),
            None => Rgba8::TRANSPARENT,
        }
    }

    /// Bounds-safe layer content hash (clamps stale indices) — safe to call across the FFI. [F-28]
    pub fn layer_hash(&self, f: usize, l: usize) -> Hash {
        let fi = f.min(self.doc.frames.len().saturating_sub(1));
        let frame = match self.doc.frames.get(fi) {
            Some(fr) => fr,
            None => return 0,
        };
        match frame.layers.get(l.min(frame.layers.len().saturating_sub(1))) {
            Some(layer) => layer.pixels.content_hash(),
            None => 0,
        }
    }

    /// The History list as JSON (ADR 0063; see `Document::history_json`).
    pub fn history_json(&self) -> String {
        self.doc.history_json()
    }

    pub fn state_json(&self) -> String {
        // Session-level fields (the clipboard + a pending paste draft live on Session, not Document)
        // are appended to the document state JSON before its closing brace.
        let mut s = crate::probe::state_json(&self.doc);
        let rect = |r: Option<IRect>| match r {
            Some(r) => format!("[{},{},{},{}]", r.x, r.y, r.w, r.h),
            None => "null".to_string(),
        };
        // The rotate draft carries the box it turns about (the selection's or the content's
        // bounds, ADR 0070), its pivot in canvas half pixels, and the live angle, so the shell
        // can place the rotate handle (center = the pivot, arm = half the box) and show the angle.
        let rotate_draft = match self.rotate_draft_rect() {
            Some(r) => {
                let (ox, oy) = self.rotate_draft_offset().unwrap_or((0, 0));
                let (px2, py2) = self.rotate_draft_pivot2().unwrap_or((0, 0));
                format!(
                    "{{\"x\":{},\"y\":{},\"w\":{},\"h\":{},\"px2\":{},\"py2\":{},\"angle_mrad\":{},\"ox\":{},\"oy\":{}}}",
                    r.x,
                    r.y,
                    r.w,
                    r.h,
                    px2,
                    py2,
                    self.rotate_draft_angle_mrad().unwrap_or(0),
                    ox,
                    oy
                )
            }
            None => "null".to_string(),
        };
        // The scale draft mirrors it: the box it scales about, its pivot in canvas half pixels,
        // and the live X/Y factors (thousandths), so the shell can place the outline and the
        // corner handle and sync its sliders.
        let scale_draft = match self.scale_draft_rect() {
            Some(r) => {
                let (sx, sy) = self.scale_draft_factors_milli().unwrap_or((1000, 1000));
                let (ox, oy) = self.scale_draft_offset().unwrap_or((0, 0));
                let (px2, py2) = self.scale_draft_pivot2().unwrap_or((0, 0));
                format!(
                    "{{\"x\":{},\"y\":{},\"w\":{},\"h\":{},\"px2\":{},\"py2\":{},\"sx_milli\":{},\"sy_milli\":{},\"ox\":{},\"oy\":{}}}",
                    r.x, r.y, r.w, r.h, px2, py2, sx, sy, ox, oy
                )
            }
            None => "null".to_string(),
        };
        // Gutter geometry for the shell: `storage` is the full off-canvas area, `origin` the canvas
        // top-left within it, `overscan` whether the display is currently the whole storage.
        let st = self.doc.storage();
        let og = self.doc.origin();
        let extra = format!(
            ",\"has_clipboard\":{},\"clipboard_gen\":{},\"clipboard_size\":{},\"paste\":{},\"move_draft\":{},\"rotate_draft\":{},\"scale_draft\":{},\"mask_draft\":{},\"sprite_draft\":{},\"curve_draft\":{},\"stroke_draft\":{},\"storage\":[{},{}],\"origin\":[{},{}],\"overscan\":{},\"can_repeat\":{},\"repeat_label\":{},\"echo\":{},\"symmetry\":\"{}\",\"wrap\":\"{}\",\"can_paste_effects\":{}",
            self.clipboard.is_some(),
            self.clipboard_gen,
            match self.clipboard_size() {
                Some((w, h)) => format!("[{},{}]", w, h),
                None => "null".to_string(),
            },
            rect(self.paste_draft_rect()),
            rect(self.move_draft_rect()),
            rotate_draft,
            scale_draft,
            rect(self.mask_draft_rect()),
            rect(self.sprite_draft_rect()),
            self.curve_draft_segments().map_or("null".to_string(), |n| n.to_string()),
            self.coat_draft_steps.len(), // strokes in the open Stroke Draft; 0 = none (ADR 0046)
            st.w,
            st.h,
            og.x,
            og.y,
            self.settings.overscan_view,
            self.can_repeat(),
            match self.repeat_label() {
                Some(l) => format!("\"{}\"", l),
                None => "null".to_string(),
            },
            self.echo_strip_json(), // the Echo strip's swatches (ADR 0049)
            // The symmetry setting as its own DSL line (ADR 0026), e.g. "SetSymmetry(h,c,c)".
            self.settings.symmetry.to_dsl(),
            // The Wrap tool's mode (ADR 0057): off | h | v | both.
            self.settings.edge_wrap.token(),
            self.can_paste_effects(), // CopyEffects has run (ADR 0064)
        );
        s.insert_str(s.len() - 1, &extra); // before the final '}'
        // Memory budget (SPEC §8.2b): fresh census + budgets + refusal telemetry, so the shell can
        // show the soft-budget banner and refusal snackbars without extra FFI. `mem_unique_bytes` is
        // the tile payload (unchanged meaning); the budgets are enforced on payload + tables
        // (`budgeted`), which `mem_soft_exceeded` reflects, with `mem_table_bytes` exposed for
        // transparency. [audit #7]
        let unique = self.doc.unique_payload_bytes();
        let tables = self.doc.live_table_bytes();
        let budgeted = unique + tables;
        let (soft, hard) = self.mem_budgets();
        let quoted = |m: &Option<String>| match m {
            Some(m) => format!("\"{}\"", m.replace('"', "'")),
            None => "null".to_string(),
        };
        let mem = format!(
            ",\"mem_unique_bytes\":{},\"mem_table_bytes\":{},\"mem_budgeted_bytes\":{},\"mem_soft_budget\":{},\"mem_hard_budget\":{},\"mem_soft_exceeded\":{},\"mem_refusals\":{},\"mem_last_refusal\":{},\"refusal_seq\":{},\"last_refusal\":{},\"art_cuts\":{}",
            unique,
            tables,
            budgeted,
            soft,
            hard,
            budgeted > soft,
            self.mem_refusals,
            quoted(&self.mem_last_refusal),
            self.refusal_seq,
            quoted(&self.last_refusal),
            self.art_cuts,
        );
        s.insert_str(s.len() - 1, &mem);
        s
    }

    pub fn current_play_frame(&self) -> usize {
        // Hidden frames take no time, so the walk below never lands on one (ADR 0082).
        if self.doc.shown_frames() <= 1 {
            return self.doc.first_shown_frame();
        }
        let total: u64 = self.doc.frames.iter().map(|f| f.play_us()).sum();
        if total == 0 {
            return self.doc.active_frame;
        }
        let mut t = self.clock.now_us % total.max(1);
        // ping-pong handled at a higher level; here use linear loop ordering.
        if self.doc.anim.loop_mode == LoopMode::PingPong {
            let cycle = total * 2;
            t = self.clock.now_us % cycle;
            if t >= total {
                t = cycle - t;
            }
        }
        let mut acc = 0u64;
        for (i, f) in self.doc.frames.iter().enumerate() {
            acc += f.play_us();
            if t < acc {
                return i;
            }
        }
        self.doc.last_shown_frame()
    }

    fn rebuild_play_cache(&mut self) {
        self.play_prefix.clear();
        let mut acc = 0u64;
        // A hidden frame adds nothing, so its prefix equals its predecessor's and the
        // `p <= t` search in `play_status` steps over it (ADR 0082).
        for f in &self.doc.frames {
            acc += f.play_us();
            self.play_prefix.push(acc);
        }
        self.play_total = acc;
        self.play_shown = self.doc.shown_frames();
        self.play_first = self.doc.first_shown_frame();
        self.play_last = self.doc.last_shown_frame();
        self.play_cache_dirty = false;
    }

    /// `(current play frame, µs until the visible frame can next change)` in one call —
    /// the per-vsync playback poll, O(log frames) against the cached timeline (the old
    /// per-call double scan was O(frames), measured at ~180k iterations/s at 120 Hz on a
    /// 1024-frame doc). The wait is a LOWER bound — PingPong apex reflections may not
    /// change the visible frame, and then the caller merely wakes once more — never an
    /// overestimate, so a timer armed with it cannot show a frame late. Static content
    /// (≤1 frame or zero total) reports a huge capped wait; any edit dirties the cache
    /// and the next poll recomputes. Frame indices match [`Session::current_play_frame`]
    /// exactly (tested). [battery F15/R3]
    pub fn play_status(&mut self) -> (usize, u64) {
        const IDLE_WAIT_US: u64 = 3_600_000_000; // 1 h: "nothing will change on its own"
        const MIN_WAIT_US: u64 = 1_000; // floor — never report 0 (avoids a hot re-poll)
        if self.play_cache_dirty {
            self.rebuild_play_cache();
        }
        let n = self.doc.frames.len();
        if self.play_shown <= 1 || self.play_total == 0 {
            let f = if self.play_total == 0 { self.doc.active_frame } else { self.play_first };
            return (f.min(n.saturating_sub(1)), IDLE_WAIT_US);
        }
        let total = self.play_total;
        // Past the end of the timeline the answer is the last frame that plays, which is not
        // the last of the roll when hidden frames trail it (ADR 0082).
        let last = self.play_last;
        if self.doc.anim.loop_mode != LoopMode::PingPong {
            let t = self.clock.now_us % total;
            let i = self.play_prefix.partition_point(|&p| p <= t).min(last);
            return (i, (self.play_prefix[i] - t).max(MIN_WAIT_US));
        }
        let cycle = total * 2;
        let t2 = self.clock.now_us % cycle;
        if t2 < total {
            // Forward half; the wait is additionally capped by the apex (where the visible
            // frame merely reflects — conservative, at worst one extra wake).
            let i = self.play_prefix.partition_point(|&p| p <= t2).min(last);
            (i, (self.play_prefix[i] - t2).min(total - t2).max(MIN_WAIT_US))
        } else {
            // Reverse half: position walks DOWN from total as the clock grows.
            let t_rev = cycle - t2; // in (0, total]
            let i = self.play_prefix.partition_point(|&p| p <= t_rev).min(last);
            let prev = if i == 0 { 0 } else { self.play_prefix[i - 1] };
            (i, (t_rev - prev).max(MIN_WAIT_US))
        }
    }

    // ---- memory budget (SPEC §8.2b) ----

    /// Effective (soft, hard) unique-payload budgets (override or the document.rs defaults).
    pub fn mem_budgets(&self) -> (usize, usize) {
        self.mem_budget_override
            .unwrap_or((crate::document::MEM_SOFT_BUDGET, crate::document::MEM_HARD_BUDGET))
    }

    /// Override the budgets (tests / stress lab; the `SetMemBudget` DSL action).
    pub fn set_mem_budgets(&mut self, soft: usize, hard: usize) {
        self.mem_budget_override = Some((soft, hard.max(soft)));
        self.mem_recalibrate();
    }

    /// Refusal telemetry for the shell: (monotonic count, last refusal label).
    pub fn mem_refusal_state(&self) -> (u32, Option<&str>) {
        (self.mem_refusals, self.mem_last_refusal.as_deref())
    }

    /// Generic refusal telemetry (any verb, memory included): (monotonic sequence, last reason).
    pub fn refusal_state(&self) -> (u64, Option<&str>) {
        (self.refusal_seq, self.last_refusal.as_deref())
    }

    /// Register a refused verb: nothing changed, and `what` says why (ADR 0031). Every refusal
    /// is a pure function of the document, so a journaled refusal replays as a refusal.
    pub(crate) fn refuse(&mut self, what: &str) {
        self.refusal_seq += 1;
        self.last_refusal = Some(what.to_string());
    }

    /// The canvas size a verb asks for, each side clamped to its range. Too many pixels is refused
    /// and `None`: there is no one right way to shrink two sides to an area (ADR 0092).
    pub(crate) fn canvas_size_ok(&mut self, verb: &str, w: u16, h: u16) -> Option<crate::geom::Size> {
        use crate::geom::{Size, MAX_AREA, MAX_DIM, MIN_DIM};
        let size = Size::new(w.clamp(MIN_DIM, MAX_DIM), h.clamp(MIN_DIM, MAX_DIM));
        if size.area() > MAX_AREA {
            self.refuse(&format!("{}: {}x{} is over the limit of {} pixels", verb, size.w, size.h, MAX_AREA));
            return None;
        }
        Some(size)
    }

    /// The per-frame layer cap, refused (ADR 0032) instead of silently ignored, so the shell can
    /// say why the layer did not appear. `verb` names the caller for the status line.
    pub(crate) fn refuse_layer_cap(&mut self, verb: &str) {
        self.refuse(&format!("{}: this frame already has {} layers", verb, crate::document::MAX_LAYERS));
    }

    /// Exact budgeted-bytes census (unique tile payload + live tile tables); resets the slack
    /// accumulator. Tables are counted so a many-layer document can't sit over the wall on table
    /// memory the payload cap never saw (audit P-2/#7). The hot pixel path tracks only tile growth
    /// via `mem_slack`; a rare table de-share (first write to a COW-shared duplicated frame) adds
    /// ~one table it doesn't track, but the next `mem_recalibrate` (run before any hard-cap decision)
    /// re-reads the exact total, so the hard invariant still holds exactly.
    fn mem_recalibrate(&mut self) -> usize {
        self.mem_exact = self.doc.budgeted_bytes();
        self.mem_slack = 0;
        self.mem_exact
    }

    /// Bring every layer's cached look up to date (ADR 0064); see `Frame::refresh_looks`.
    /// Bring every look up to date, within the memory budget. Returns whether any changed.
    pub(crate) fn refresh_looks(&mut self) -> bool {
        self.refresh_looks_of(None)
    }

    /// [`refresh_looks`](Self::refresh_looks) for one frame (by index), or all of them.
    fn refresh_looks_of(&mut self, only: Option<usize>) -> bool {
        let (_, hard) = self.mem_budgets();
        let (within, changed) = crate::document::refresh_looks_within(&mut self.doc.frames, only, hard);
        if !within {
            self.look_overflow = true;
        }
        changed
    }

    fn mem_refuse(&mut self, what: &str) {
        self.mem_refusals += 1;
        self.mem_last_refusal = Some(what.to_string());
        self.refuse(what); // the generic channel sees every refusal
    }

    /// Post-mutation budget gate for the two structural chokepoints (`edit_frame`/`edit_doc`).
    /// Returns true when the mutation must be rolled back. Structural ops are rare, so the exact
    /// walk is always affordable here (the hot pixel path in `commit_edit` short-circuits via
    /// `mem_slack`).
    fn mem_over_hard_after_structural(&mut self) -> bool {
        let (_, hard) = self.mem_budgets();
        // A look refresh that had to stop is over the budget by definition.
        let stopped = std::mem::take(&mut self.look_overflow);
        self.mem_recalibrate() > hard || stopped
    }

    /// Count an edit that cut art off, unless it was rolled back: `refusals` is the memory refusal
    /// count from before it.
    pub(crate) fn note_art_cut(&mut self, cut: bool, refusals: u32) {
        if cut && self.mem_refusals == refusals {
            self.art_cuts += 1;
        }
    }

    /// Before an edit that rewrites the pixels of `set` (every frame when `None`): such an edit
    /// holds the document, its history and the new pixels at once, so if that would pass
    /// [`REWRITE_PEAK`](crate::history::REWRITE_PEAK), undo steps are let go first, the newest
    /// included (ADR 0092). Only documents above 256 MiB get there.
    pub(crate) fn make_room_for_rewrite(&mut self, set: Option<&frames::FrameSet>) {
        if self.doc.history.retained_bytes() == 0 {
            return;
        }
        let doc = self.doc.budgeted_bytes();
        let rewritten = match set {
            None => doc,
            Some(set) => {
                let tiles: usize = set
                    .indices()
                    .iter()
                    .filter_map(|&j| self.doc.frames.get(j))
                    .flat_map(|f| &f.layers)
                    .map(|l| l.pixels.memory_bytes())
                    .sum();
                tiles.min(doc)
            }
        };
        self.doc.history.make_room(doc + rewritten);
    }

    // ---- undo-recording helpers ----

    fn begin_edit(&mut self) -> EditScope {
        // A recorded edit beginning while a stroke/segment is still open first commits that
        // stroke: its painted pixels are untracked until commit, so letting another record
        // snapshot them (or letting a later cancel restore over them) breaks the undo
        // invariant. No-op when nothing is open — including for the stroke's own scope,
        // which is created before `self.stroke` is set. [fuzz FZ-1]
        self.settle_open_edits();
        let f = self.doc.active_frame();
        let l = f.active_layer();
        EditScope {
            fid: f.id,
            lid: l.id,
            before: l.pixels.snapshot(),
            sel_before: self.doc.selection.clone(),
            frame_before: None,
            op: self.op,
            detail: self.cur_detail().into(),
        }
    }

    /// Whether a paint gesture starting now is a frame-scope erase (ADR 0043).
    fn erase_frame_active(&self) -> bool {
        self.tool == ToolKind::Eraser && self.settings.erase_frame
    }

    /// The layers a frame-scope erase starting now takes: the active frame's visible, unlocked
    /// ones, by id. Hidden layers are left alone (nothing of theirs is on screen to aim at) and
    /// a lock guards pixels (ADR 0043).
    fn erase_frame_lids(&self) -> Vec<u32> {
        // Live layers are skipped too: their pixels are not paint (ADR 0064). So are the layers
        // shown through a Transform (2026-12-08, user decision): the erase would cut their own
        // pixels, not the ones on screen (`shown_turned`).
        self.doc
            .active_frame()
            .layers
            .iter()
            .filter(|l| l.visible && !l.locked && l.live.is_none() && !Session::shown_turned(l))
            .map(|l| l.id)
            .collect()
    }

    /// How many layers a frame-scope erase starting now leaves alone: because they are Live,
    /// and because they are Pixel layers shown through a Transform.
    fn erase_frame_skipped(&self) -> (usize, usize) {
        let open = || self.doc.active_frame().layers.iter().filter(|l| l.visible && !l.locked);
        (open().filter(|l| l.live.is_some()).count(), open().filter(|l| l.live.is_none() && Session::shown_turned(l)).count())
    }

    /// Whether the layer is drawn through a Transform that is switched on and changes
    /// something: what a tool writes on its pixels is then not what shows where it wrote.
    fn shown_turned(l: &crate::document::Layer) -> bool {
        l.effects.iter().any(|e| e.on && matches!(&e.kind, crate::fx::EffectKind::Transform(t) if !t.is_identity()))
    }

    /// Say which layers a frame-scope erase left alone. With a transformed layer among them the
    /// one message counts both kinds and names both ways out (user decision); with Live layers
    /// only it is the Live message every batch verb gives.
    fn note_erase_skipped(&mut self, (live, turned): (usize, usize)) {
        if turned == 0 {
            self.note_live_skipped(live);
        } else {
            let n = live + turned;
            self.refuse(&format!(
                "{} layer{} left unchanged, rasterize or apply effects to change",
                n,
                if n == 1 { "" } else { "s" }
            ));
        }
    }

    /// Whether a paint gesture starting now has anything to write on: the active layer, or —
    /// for a frame-scope erase, which never asks about the active layer — any erasable layer.
    fn paint_start_editable(&self) -> bool {
        if self.erase_frame_active() {
            !self.erase_frame_lids().is_empty()
        } else {
            self.active_editable()
        }
    }

    /// `begin_edit` for a paint gesture: a frame-scope erase also snapshots the whole frame, so
    /// its commit records every layer it wrote as one step (ADR 0043).
    fn begin_paint_edit(&mut self) -> EditScope {
        let mut scope = self.begin_edit();
        if self.erase_frame_active() {
            scope.frame_before = Some(self.doc.active_frame().clone()); // Arc-cheap
        }
        scope
    }

    /// Commit a frame-scope edit: one frame-content record over every layer it wrote. Gated on
    /// CONTENT like every commit; resolved by frame id like `commit_edit`.
    fn commit_frame_edit(&mut self, fid: u32, before: crate::document::Frame, sel_before: Option<Arc<Mask>>, op: Tag) {
        let Some(fi) = self.doc.frame_index_by_id(fid) else { return };
        if self.doc.frames[fi].content_hash() == before.content_hash() {
            if !sel_eq(&sel_before, &self.doc.selection) {
                self.doc.record_selection(sel_before, op);
            }
            return;
        }
        // Memory budget, as `edit_frame`: a fractional erase can de-share tiles on many layers.
        self.refresh_looks_of(Some(fi)); // the looks are billed too (ADR 0064)
        if self.mem_over_hard_after_structural() {
            self.doc.frames[fi] = before;
            self.doc.selection = sel_before;
            self.mem_recalibrate();
            self.mem_refuse("edit exceeds the document memory budget");
            return;
        }
        let after = self.doc.frames[fi].clone();
        self.doc.record_frame_content(fid, before, after, sel_before, op);
    }

    fn commit_edit(&mut self, scope: EditScope) {
        // Resolve the snapshot's OWN frame/layer by id — not the current active one, which the DSL
        // may have changed mid-stroke — so the recorded patch always matches `before`. [audit F-29]
        let EditScope { fid, lid, before, sel_before, frame_before, op, detail } = scope;
        let op = Tag { op, detail };
        if let Some(frame) = frame_before {
            self.commit_frame_edit(fid, frame, sel_before, op);
            return;
        }
        let (fi, li) = match self
            .doc
            .frame_index_by_id(fid)
            .and_then(|fi| self.doc.frames[fi].layer_index_by_id(lid).map(|li| (fi, li)))
        {
            Some(pair) => pair,
            None => return, // the target frame/layer was deleted mid-edit; nothing to record
        };
        let patch = self.doc.frames[fi].layers[li].pixels.diff_from(&before);
        if patch.is_empty() {
            // No pixels changed, but the mask may have (e.g. a Move/nudge of a selection that covers
            // only transparent pixels). Record the selection move alone so it's still undoable.
            if !sel_eq(&sel_before, &self.doc.selection) {
                self.doc.record_selection(sel_before, op);
            }
            return;
        }
        // Memory budget (SPEC §8.2b): an edit that would take the unique payload past the hard
        // budget is rolled back instead of recorded — the invariant "a session is never over
        // budget" holds for pixel edits too, so nothing can creep toward the Android allocator
        // wall. `mem_slack` (an upper bound on growth since the last exact census) keeps the
        // exact walk off the hot path while the document is comfortably under the soft budget.
        self.mem_slack += patch.len() * 4096;
        // A layer with Effects also holds its look, which the budget bills (ADR 0064): refresh
        // it now and count its changed tiles, bounded above by the look's whole payload.
        {
            let l = &mut self.doc.frames[fi].layers[li];
            if !l.effects.is_empty() && l.refresh_look() {
                self.mem_slack += l.look.as_ref().map_or(0, |k| k.buf.present_tiles() * 4096);
            }
        }
        let (soft, hard) = self.mem_budgets();
        if self.mem_exact + self.mem_slack > soft && self.mem_recalibrate() > hard {
            self.doc.frames[fi].layers[li].pixels.restore_snapshot(&before);
            self.doc.selection = sel_before;
            self.mem_recalibrate();
            self.mem_refuse("edit exceeds the document memory budget");
            return;
        }
        self.doc.record_pixels(fid, lid, patch, sel_before, op);
    }

    /// Restore a captured snapshot to the exact frame/layer it came from (mirrors `commit_edit`'s
    /// id resolution), used when a stroke is canceled. [audit F-29]
    fn restore_edit(&mut self, scope: &EditScope) {
        // A frame-scope edit restores the pixels of every layer it snapshotted, by id. (Its
        // strokes ride a coat and never write before commit, so this is a safety net.)
        if let (Some(before), Some(fi)) = (&scope.frame_before, self.doc.frame_index_by_id(scope.fid)) {
            for l in &before.layers {
                if let Some(li) = self.doc.frames[fi].layer_index_by_id(l.id) {
                    self.doc.frames[fi].layers[li].pixels = l.pixels.clone();
                }
            }
            return;
        }
        if let Some(fi) = self.doc.frame_index_by_id(scope.fid) {
            if let Some(li) = self.doc.frames[fi].layer_index_by_id(scope.lid) {
                self.doc.frames[fi].layers[li].pixels.restore_snapshot(&scope.before);
            }
        }
    }

    /// Resolve a frozen (frame id, layer id) pair to its pixel buffer; None if either was
    /// deleted. Stroke painting and stroke-end commits go through this — never through the
    /// CURRENT active frame/layer, which the DSL may retarget mid-stroke. Painting the live
    /// active layer would leave pixels no undo record tracks, breaking the undo invariant
    /// (history records store absolute snapshots). [audit F-29, fuzz FZ-1]
    fn buf_by_ids_mut(&mut self, fid: u32, lid: u32) -> Option<&mut crate::buffer::RgbaBuffer> {
        let fi = self.doc.frame_index_by_id(fid)?;
        let li = self.doc.frames[fi].layer_index_by_id(lid)?;
        Some(&mut self.doc.frames[fi].layers[li].pixels)
    }

    /// Editability (visible && !locked) of a frozen target layer; false if it was deleted.
    fn layer_editable_by_ids(&self, fid: u32, lid: u32) -> bool {
        self.doc
            .frame_index_by_id(fid)
            .and_then(|fi| self.doc.frames[fi].layer_index_by_id(lid).map(|li| (fi, li)))
            .map(|(fi, li)| {
                let l = &self.doc.frames[fi].layers[li];
                l.visible && !l.locked && l.live.is_none()
            })
            .unwrap_or(false)
    }

    /// The frozen (frame id, layer id) of the open pointer stroke or pen segment, if any.
    fn frozen_paint_ids(&self) -> Option<(u32, u32)> {
        self.stroke
            .as_ref()
            .map(|s| (s.before.fid, s.before.lid))
            .or_else(|| self.pen_segment.as_ref().map(|s| (s.before.fid, s.before.lid)))
    }

    /// The buffer live painting writes into: the frozen stroke/segment target when one is
    /// open (None if it no longer exists), the active layer otherwise. [fuzz FZ-1]
    fn paint_buf_mut(&mut self) -> Option<&mut crate::buffer::RgbaBuffer> {
        match self.frozen_paint_ids() {
            Some((fid, lid)) => self.buf_by_ids_mut(fid, lid),
            None => Some(&mut self.doc.active_frame_mut().active_layer_mut().pixels),
        }
    }

    /// Editability of the layer live painting targets: the frozen stroke/segment layer when
    /// one is open, the active layer otherwise. [fuzz FZ-1]
    fn paint_target_editable(&self) -> bool {
        // A frame-scope erase froze its own layer list and never asks about one layer (ADR 0043).
        if self.live_coat().is_some_and(|c| c.ctx.frame_lids.is_some()) {
            return true;
        }
        match self.frozen_paint_ids() {
            Some((fid, lid)) => self.layer_editable_by_ids(fid, lid),
            None => self.active_editable(),
        }
    }

    fn edit_frame<R>(&mut self, f: impl FnOnce(&mut Session) -> R) -> R {
        self.settle_open_edits(); // absolute snapshots must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let before = self.doc.frames[fi].clone();
        let fid = self.doc.frames[fi].id;
        let sel_before = self.doc.selection.clone();
        let storage_before = self.doc.storage();
        let r = f(self);
        // A verb that painted every layer of the frame, or a set of them, leaves the Live ones
        // as they were and says so (ADR 0064, `session/live.rs`). If that was all it did,
        // nothing happened and nothing is recorded.
        let kept = self.keep_live_pixels(std::slice::from_ref(&before), storage_before);
        if kept > 0 {
            self.note_live_skipped(kept);
            if self.doc.frames.get(fi).is_some_and(|fr| fr.content_hash() == before.content_hash())
                && sel_eq(&sel_before, &self.doc.selection)
            {
                return r;
            }
        }
        // The looks are part of what the frame holds, so they are current before the budget
        // is read (ADR 0064). `fi` may be stale if `f` removed frames; then nothing to refresh.
        if fi < self.doc.frames.len() {
            self.refresh_looks_of(Some(fi));
        }
        // Memory budget: roll the whole frame mutation back if it crossed the hard cap (e.g. a
        // merge/duplicate that materialized tiles). Clones are Arc-cheap since M1.
        if self.mem_over_hard_after_structural() {
            self.doc.frames[fi] = before;
            self.doc.selection = sel_before;
            self.mem_recalibrate();
            self.mem_refuse("frame change exceeds the document memory budget");
            return r;
        }
        let after = self.doc.frames[fi].clone();
        self.doc.record_frame_content(fid, before, after, sel_before, self.tag());
        r
    }

    /// Run a document-structure mutation inside the shared budget protocol: snapshot the frames,
    /// run `f`, and either record one undo step or — if the result crossed the hard memory budget —
    /// roll the whole thing back and register a refusal. `pub(crate)` so sibling modules
    /// (`import`) go through the same chokepoint instead of hand-rolling the record. [audit P-0]
    pub(crate) fn edit_doc<R>(&mut self, label: &str, f: impl FnOnce(&mut Session) -> R) -> R {
        self.settle_open_edits(); // absolute snapshots must not absorb untracked stroke pixels [fuzz FZ-1]
        let before = self.doc.frames.clone();
        let before_active = self.doc.active_frame;
        let before_size = self.doc.size;
        let before_storage = self.doc.storage();
        let sel_before = self.doc.selection.clone();
        let r = f(self);
        // As `edit_frame`: Live layers a document-wide paint touched get their pixels back.
        let kept = self.keep_live_pixels(&before, before_storage);
        if kept > 0 {
            self.note_live_skipped(kept);
            let same = self.doc.size == before_size
                && self.doc.frames.len() == before.len()
                && self.doc.frames.iter().zip(&before).all(|(a, b)| a.id == b.id && a.content_hash() == b.content_hash())
                && sel_eq(&sel_before, &self.doc.selection);
            if same {
                return r;
            }
        }
        self.refresh_looks(); // billed with the rest (ADR 0064)
        // Memory budget: any document-structure mutation (import, paste-to-frame, canvas
        // transforms, …) that lands over the hard cap is rolled back wholesale.
        if self.mem_over_hard_after_structural() {
            self.doc.frames = before;
            self.doc.active_frame = before_active.min(self.doc.frames.len().saturating_sub(1));
            self.doc.size = before_size;
            self.doc.selection = sel_before;
            self.mem_recalibrate();
            self.mem_refuse(&format!("'{}' exceeds the document memory budget", label));
            return r;
        }
        self.doc.record_doc_structure(label, before, before_active, before_size, sel_before, self.tag());
        r
    }

    fn active_editable(&self) -> bool {
        let l = self.doc.active_frame().active_layer();
        // A Live layer's pixels are drawn from its settings: nothing paints on them (ADR 0064).
        l.visible && !l.locked && l.live.is_none()
    }

    /// Why a layer cannot be written on, as the refusal the shell shows; `None` when it can.
    /// The lock is named first: unlocking is the step the artist has to take either way.
    fn layer_block(l: &crate::document::Layer) -> Option<&'static str> {
        if l.locked {
            Some("the layer is locked, unlock it to change it")
        } else if !l.visible {
            Some("the layer is hidden, show it to change it")
        } else {
            // A Live layer names its kind, so the artist knows what they are looking at.
            match l.live.as_ref().map(|v| v.name()) {
                Some("line") => Some("this is a line layer, rasterize it to paint on it"),
                Some("text") => Some("this is a text layer, rasterize it to paint on it"),
                Some("emoji") => Some("this is an emoji layer, rasterize it to paint on it"),
                Some("gradient") => Some("this is a gradient layer, rasterize it to paint on it"),
                Some("curve") => Some("this is a curve layer, rasterize it to paint on it"),
                Some(_) => Some("this is a shape layer, rasterize it to paint on it"),
                None => None,
            }
        }
    }

    /// Whether the Move tool may lift from the active layer, refusing aloud when it may not.
    /// Moving a whole Live layer shifts its settings and loses nothing, so only the lock and
    /// visibility stand in its way; moving a SELECTION is cutting pixels out of the layer,
    /// which is painting.
    fn active_movable(&mut self) -> bool {
        let l = self.doc.active_frame().active_layer();
        let has_sel = self.doc.selection.as_ref().and_then(|s| s.bounds()).is_some();
        if l.live.is_some() && !has_sel && l.visible && !l.locked {
            return true;
        }
        self.active_writable()
    }

    /// [`active_editable`](Self::active_editable) for a verb about to write: when the active
    /// layer cannot be written on, the verb is REFUSED with the reason instead of doing nothing
    /// in silence (user decision, ADR 0064). Previews and per-move steps keep asking the silent
    /// question; only the step that would have made the change speaks, once.
    fn active_writable(&mut self) -> bool {
        match Session::layer_block(self.doc.active_frame().active_layer()) {
            None => true,
            Some(why) => {
                self.refuse(why);
                false
            }
        }
    }

    /// [`paint_start_editable`](Self::paint_start_editable), refusing aloud like
    /// [`active_writable`](Self::active_writable). A frame-scope erase asks about no single
    /// layer: it is refused only when the frame has nothing it could erase.
    fn paint_start_writable(&mut self) -> bool {
        if self.erase_frame_active() {
            let skipped = self.erase_frame_skipped();
            if self.erase_frame_lids().is_empty() {
                if skipped != (0, 0) {
                    self.note_erase_skipped(skipped);
                } else {
                    self.refuse("every layer of this frame is hidden or locked");
                }
                return false;
            }
            self.note_erase_skipped(skipped); // the erase goes ahead on the others, and says so
            true
        } else {
            self.active_writable() && self.active_paints_where_shown()
        }
    }

    /// Whether a paint gesture on the active layer lands where the artist sees it. Under a
    /// Transform that changes anything it does not: the tools write the layer's own pixels, and
    /// the Effect then shows them turned, scaled or flipped, somewhere else (reported by the
    /// user Monster, 2026-12-08: "most of the pixels become immune to the tools"). Such a
    /// gesture is refused with the way out, Apply effects (user decision). A Transform that is
    /// switched off, or changes nothing, is no obstacle. The Drafts that write through the
    /// Transform on purpose (ADR 0076) do not come this way.
    fn active_paints_where_shown(&mut self) -> bool {
        let turned = Session::shown_turned(self.doc.active_frame().active_layer());
        if turned {
            self.refuse("this layer has a transform, apply effects to paint on it");
        }
        !turned
    }

    /// The edge wrap a Move honors (ADR 0057): the Wrap tool's mode, or, when that is off, the
    /// retired Move-tool chip (`SetWrap(true)`, both axes), which old journals still carry.
    fn move_wrap(&self) -> EdgeWrap {
        if self.settings.edge_wrap.any() {
            self.settings.edge_wrap
        } else if self.settings.wrap {
            EdgeWrap::BOTH
        } else {
            EdgeWrap::OFF
        }
    }

    /// The window (storage coords) that **paint** tools may write into: always the canvas — tools
    /// never draw into the off-canvas gutter (SPEC §8, §15). The gutter is reached only by Move,
    /// paste and the canvas transforms.
    fn paint_clip(&self) -> IRect {
        self.doc.canvas_rect()
    }

    /// The paint clip with Wrap (ADR 0057): the canvas window, plus the wrap that folds a write
    /// past a wrapping edge back in at the opposite one. What strokes, figures, the Bucket and
    /// the Pencil write through; the whole-canvas tools keep the plain [`Self::paint_clip`].
    fn write_clip(&self) -> tool::Clip {
        let c = self.doc.canvas_rect();
        tool::Clip::new(c, c, self.settings.edge_wrap)
    }

    /// The window (storage coords) a **selection** gesture may cover. Canvas-only today; the overscan
    /// view (Phase 3) widens this to the whole storage so parked pixels can be selected.
    fn selection_clip(&self) -> IRect {
        if self.settings.overscan_view {
            self.doc.storage_rect()
        } else {
            self.doc.canvas_rect()
        }
    }

    // ---- pointer routing ----

    pub fn pointer_down(&mut self, x: i32, y: i32) {
        // Defense-in-depth: never start a stroke on top of an unfinished one. A malformed event
        // sequence (e.g. a dropped pointer_up) must not orphan the undo baseline, so finalize the
        // previous stroke first — this keeps every begin_edit paired with a commit.
        if self.stroke.is_some() {
            self.pointer_up();
        }
        // Likewise never leave a precision-pen line open beneath a new pointer stroke — two open
        // edits would both diff the same layer and double-record the overlapping pixels. [F-29]
        if self.pen_segment.is_some() {
            self.cursor_pen_up();
        }
        let p = self.clamp_pointer(Point::new(x, y)); // bound off-canvas input [F-6]
        // Tools that act once on press.
        match self.tool {
            ToolKind::Eyedropper => {
                let c = self.eyedrop_sample(x, y);
                if c.a != 0 {
                    self.settings.primary = c;
                }
                return;
            }
            _ => {}
        }
        let before = self.begin_paint_edit();
        let mut floating = None;
        // Single-coat coverage for the Brush/Airbrush/Dodge/Burn families (ADR 0007).
        let mut coat = None;
        let mut drafted = false; // the coat joined a Stroke Draft (ADR 0046)
        // Pixel-perfect Pencil: seeds the corner-double filter with the first painted pixel (captured
        // with its pre-stroke color so a later removal restores it). Empty for every other case.
        let mut pp = Vec::new();
        // A Bucket tap arms its Repeat record here; `pointer_up` promotes it on commit (ADR 0024).
        let mut repeat = None;
        // The single Move tool moves the selected pixels when there's a selection, else the layer.
        let has_sel = self.doc.selection.as_ref().and_then(|s| s.bounds()).is_some();
        // Paint-immediately tools. One that finds nothing to write on says why (ADR 0064);
        // the Move tool speaks when its draft would have begun, the others never write.
        let paints = matches!(self.tool, ToolKind::Pencil | ToolKind::Bucket) || StrokeCoat::tool_uses_coat(self.tool);
        if if paints { self.paint_start_writable() } else { self.paint_start_editable() } {
            match self.tool {
                ToolKind::Pencil if self.pixel_perfect_active() => {
                    // Plot the first pixel ourselves so we can record its pre-stroke color as the
                    // seed of the pixel-perfect sequence (see `pencil_perfect_step`).
                    let color = self.settings.primary;
                    let clip = self.write_clip();
                    let sel = self.selection_arc(); // [C-2]
                    let gate = self.pattern_gate(ToolKind::Pencil);
                    let mirror = self.mirror();
                    let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                    pp.push(pp_plot(buf, sel.as_deref(), gate, clip, mirror, p, color));
                }
                ToolKind::Pencil => self.stamp_active(p, PaintMode::Replace, self.settings.primary),
                t if StrokeCoat::tool_uses_coat(t) => {
                    let (mut c, d) = self.begin_coat(t);
                    let sel = self.selection_arc(); // [C-2]
                    c.dab(sel.as_deref(), p);
                    coat = Some(c);
                    drafted = d;
                }
                ToolKind::Bucket => {
                    self.flood_fill_at(p);
                    repeat = Some(self.bucket_record(p));
                }
                ToolKind::Move => {
                    // lift selected pixels into a floating buffer
                    if let Some(sel) = self.selection_clone() {
                        if let Some(bb) = sel.bounds() {
                            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                            let mut float = RgbaBuffer::new(bb.w, bb.h);
                            for j in 0..bb.h as i32 {
                                for i in 0..bb.w as i32 {
                                    if sel.get(bb.x + i, bb.y + j) {
                                        float.set(i, j, buf.get(bb.x + i, bb.y + j));
                                    }
                                }
                            }
                            floating = Some(float);
                        }
                    }
                }
                _ => {}
            }
        }
        // Move tool with NO selection → move the layer(s): snapshot every selected, editable layer
        // (the move-group, or just the active layer when none is grouped) plus the pre-drag frame,
        // so pointer_move can re-blit them at the live offset and pointer_up records one grouped undo.
        if self.tool == ToolKind::Move && !has_sel {
            let fi = self.doc.active_frame;
            // A Live layer is moved by its settings, which this pixel drag does not know: the
            // Move Draft and the nudge do that (ADR 0064).
            let editable = |li: usize, f: &crate::document::Frame| {
                li < f.layers.len() && f.layers[li].visible && !f.layers[li].locked && f.layers[li].live.is_none()
            };
            self.move_drag_offset = Point::new(0, 0);
            let mut sel: Vec<usize> = self
                .move_group_indices()
                .into_iter()
                .filter(|&li| editable(li, &self.doc.frames[fi]))
                .collect();
            sel.sort_unstable();
            sel.dedup();
            if sel.is_empty() {
                let al = self.doc.frames[fi].active_layer;
                if editable(al, &self.doc.frames[fi]) {
                    sel.push(al);
                }
            }
            self.move_layers = sel
                .iter()
                .map(|&li| (li, self.doc.frames[fi].layers[li].pixels.clone()))
                .collect();
            self.move_before = Some((self.doc.frames[fi].id, self.doc.frames[fi].clone()));
            // Union opaque bbox at drag start, for "protect pixels" offset clamping.
            self.move_bbox = self.move_layers.iter().fold(None, |acc, (_li, snap)| {
                match (acc, snap.opaque_bounds()) {
                    (Some(a), Some(b)) => Some(union_irect(a, b)),
                    (a, b) => a.or(b),
                }
            });
        }
        self.stroke =
            Some(Stroke { before, tool: self.tool, start: p, last: p, path: vec![p], floating, pp, coat, drafted, repeat });
    }

    /// Freeze the paint settings into a fresh coat for a single-coat stroke of `tool` (ADR 0007:
    /// mid-stroke `Set*` verbs apply from the NEXT stroke). Draws the speckle seed — exactly one
    /// RNG draw, live and replay alike — iff the coat is for a scatter mode (Dots/Mist).
    fn open_coat(&mut self, tool: ToolKind) -> StrokeCoat {
        let seed = if matches!(tool, ToolKind::Airbrush | ToolKind::AirbrushMist) {
            self.rng.next_u64()
        } else {
            0
        };
        StrokeCoat::new(self.doc.canvas_rect(), self.paint_ctx(tool, seed))
    }

    /// Give a Blur coat the blurred copy of its layer (ADR 0047); a no-op for any other coat.
    fn prime_blur(doc: &Document, coat: &mut StrokeCoat) {
        if coat.ctx.tool != ToolKind::Blur {
            return;
        }
        let layer = doc
            .frame_index_by_id(coat.ctx.fid)
            .and_then(|fi| doc.frames[fi].layer_index_by_id(coat.ctx.lid).map(|li| &doc.frames[fi].layers[li].pixels));
        if let Some(px) = layer {
            coat.prime_blur(px, doc.canvas_rect());
        }
    }

    /// `BlurLayer`: one coat of Blur over every pixel of the active layer, exactly as if a Blur
    /// stroke had passed over the whole canvas (ADR 0047). The selection clips it; Intensity is
    /// the live setting. With the Blur tool active and Draft on it joins the Stroke Draft as
    /// one stroke; otherwise it commits at once as one undo step.
    pub fn blur_layer(&mut self) {
        self.settle_open_edits(); // a stroke in flight finishes first
        if !self.paint_start_writable() {
            return;
        }
        let before = self.begin_paint_edit();
        let (mut coat, drafted) = if self.tool == ToolKind::Blur {
            self.begin_coat(ToolKind::Blur)
        } else {
            // Another tool is active: a Draft would not survive the sync, so commit directly.
            let mut c = self.open_coat(ToolKind::Blur);
            Self::prime_blur(&self.doc, &mut c);
            (c, false)
        };
        let sel = self.selection_arc(); // [C-2]
        coat.cover_all(sel.as_deref());
        self.end_coat(coat, drafted);
        self.commit_edit(before);
    }

    /// Keep the live Blur coat's source current after any verb: a Stroke Draft reads Intensity
    /// live, and a journaled verb can edit the layer under an open coat.
    pub(super) fn blur_sync(&mut self) {
        let coat = match (self.stroke.as_mut(), self.pen_segment.as_mut()) {
            (Some(s), _) if s.coat.is_some() => s.coat.as_mut(),
            (_, Some(s)) if s.coat.is_some() => s.coat.as_mut(),
            _ => self.coat_draft.as_mut(),
        };
        if let Some(c) = coat {
            Self::prime_blur(&self.doc, c);
        }
    }

    /// The paint settings in force right now, as a coat's ctx for `tool` on the active
    /// frame/layer. Draws nothing from the RNG: the caller owns `seed`.
    fn paint_ctx(&self, tool: ToolKind, seed: u64) -> PaintCtx {
        let dv = match tool {
            ToolKind::Dodge => self.dodge_dv(true),
            ToolKind::Burn => self.dodge_dv(false),
            _ => 0.0,
        };
        // AA (ADR 0008) applies to the round Brush, Eraser, Blur and, since ADR 0096, Dodge and
        // Burn — never the airbrushes — and a size-1 or Square brush stays hard.
        // AA is inert while a pattern is on (ADR 0025): fractional coverage through a dither
        // is meaningless, and a hard edge is what the artist asked for.
        let pattern = self.pattern_gate(tool);
        let aa = self.settings.aa
            && pattern.is_none()
            && matches!(tool, ToolKind::Brush | ToolKind::Eraser | ToolKind::Blur | ToolKind::Dodge | ToolKind::Burn)
            && matches!(self.settings.brush_shape, BrushShape::Round)
            && self.settings.brush_size > 1;
        let f = self.doc.active_frame();
        PaintCtx {
            tool,
            color: self.settings.primary,
            size: self.settings.brush_size,
            shape: self.settings.brush_shape,
            // The Eraser reads its own Intensity (ADR 0051); `intensity` was never its setting.
            intensity: if tool == ToolKind::Eraser { self.settings.erase_intensity } else { self.settings.intensity },
            aa,
            pattern,
            mirror: self.mirror(),
            wrap: self.settings.edge_wrap,
            dv,
            seed,
            fid: f.id,
            lid: f.active_layer().id,
            frame_lids: (tool == ToolKind::Eraser && self.settings.erase_frame).then(|| self.erase_frame_lids()),
        }
    }

    // ---- Stroke Draft (ADR 0046): several strokes, one coat ----

    /// Most strokes one Draft remembers for `stroke_draft_undo`. Past it the oldest snapshot
    /// is dropped: the Draft keeps every stroke, Undo just cannot reach behind the window.
    const STROKE_DRAFT_STEPS: usize = 128;

    /// The coat a single-coat stroke of `tool` starting now paints into, and whether it
    /// belongs to a Stroke Draft. Draft off: a fresh coat (ADR 0007, unchanged). Draft on: the
    /// open Draft's coat when it was laid by this tool on this target — with the per-stroke
    /// settings (size, shape, AA, pattern, symmetry, intensity) refreshed, the speckle seed
    /// kept so the Draft is one field — else a fresh coat that opens a new Draft.
    fn begin_coat(&mut self, tool: ToolKind) -> (StrokeCoat, bool) {
        if !self.settings.stroke_draft {
            let mut coat = self.open_coat(tool);
            Self::prime_blur(&self.doc, &mut coat);
            return (coat, false);
        }
        let mut coat = match self.coat_draft.take() {
            Some(mut c) if self.coat_draft_fits(&c, tool) => {
                c.ctx = self.paint_ctx(tool, c.ctx.seed);
                c
            }
            _ => {
                self.coat_draft_steps.clear();
                self.open_coat(tool)
            }
        };
        if self.coat_draft_steps.len() == Self::STROKE_DRAFT_STEPS {
            self.coat_draft_steps.remove(0);
        }
        self.coat_draft_steps.push(coat.shape());
        Self::prime_blur(&self.doc, &mut coat);
        (coat, true)
    }

    /// A stroke's coat is done painting: a drafted one goes back to the Draft, any other
    /// resolves into its layer (the caller's `commit_edit` records it).
    fn end_coat(&mut self, coat: StrokeCoat, drafted: bool) {
        if drafted {
            self.coat_draft = Some(coat);
        } else {
            self.flatten_coat(&coat);
            self.arm_erase_repeat(&coat);
        }
    }

    /// A drafted stroke is canceled mid-flight (a second finger landed): the Draft's coat
    /// returns to what it was before that stroke, and a Draft that held nothing else closes.
    fn abort_drafted_coat(&mut self, mut coat: StrokeCoat) {
        let Some(snap) = self.coat_draft_steps.pop() else { return };
        if self.coat_draft_steps.is_empty() {
            return; // the canceled stroke was the Draft's first
        }
        coat.restore(snap.as_ref());
        self.coat_draft = Some(coat);
    }

    /// Whether the open Draft's coat can take a stroke of `tool` now: same tool, same frame,
    /// and the same layer (a frame-scope erase follows the frame, not one layer). ADR 0011:
    /// a Draft dies when its context changes.
    fn coat_draft_fits(&self, c: &StrokeCoat, tool: ToolKind) -> bool {
        let f = self.doc.active_frame();
        c.ctx.tool == tool
            && c.ctx.fid == f.id
            && ((tool == ToolKind::Eraser && self.settings.erase_frame) || c.ctx.lid == f.active_layer().id)
    }

    /// Keep the idle Draft honest after any verb: it is dropped once the tool, frame, or
    /// layer it was drawn with is no longer the active one (ADR 0011, enforced here so no
    /// caller can forget), and otherwise it takes the live whole-Draft settings — the color,
    /// the Dodge/Burn strength, and the Eraser scope — which is why changing the color
    /// recolors an open Draft. The per-stroke settings were frozen stroke by stroke.
    pub(super) fn stroke_draft_sync(&mut self) {
        let Some(tool) = self.coat_draft.as_ref().map(|c| c.ctx.tool) else { return };
        if !self.coat_draft.as_ref().is_some_and(|c| self.coat_draft_fits(c, self.tool)) {
            self.stroke_draft_cancel();
            return;
        }
        let live = self.paint_ctx(tool, 0);
        if let Some(c) = self.coat_draft.as_mut() {
            c.ctx.color = live.color;
            c.ctx.dv = live.dv;
            if matches!(tool, ToolKind::Blur | ToolKind::Eraser) {
                // The blur radius (ADR 0047) and the Eraser Intensity (ADR 0051) belong to the
                // Draft: one coat has one strength.
                c.ctx.intensity = live.intensity;
            }
            c.ctx.lid = live.lid;
            c.ctx.frame_lids = live.frame_lids;
        }
    }

    /// `SetStrokeDraft`: turning Draft off commits the open one (nothing is lost by a toggle).
    pub fn set_stroke_draft(&mut self, on: bool) {
        if !on {
            self.stroke_draft_commit();
        }
        self.settings.stroke_draft = on;
    }

    /// Commit the Stroke Draft: the coat resolves into its layer ONCE — one coat, one undo
    /// step — exactly as a single stroke's does at lift. A stroke still in flight joins first.
    pub fn stroke_draft_commit(&mut self) {
        self.settle_open_edits(); // an in-flight stroke hands its coat back to the Draft
        self.stroke_draft_sync(); // a Draft whose context is gone is dropped, never landed elsewhere
        self.coat_draft_steps.clear();
        let Some(coat) = self.coat_draft.take() else { return };
        if !self.paint_start_editable() {
            return; // the layer was locked or hidden under the Draft: nothing to write on
        }
        // The Draft lands as its tool's step, whichever verb committed it (ADR 0063).
        self.op = Op::of_tool(coat.ctx.tool);
        self.detail_tool = None;
        self.detail = {
            let c = &coat.ctx;
            let extras = PaintExtras { erase_frame: self.settings.erase_frame, ..PaintExtras::NONE };
            paint_detail(c.tool, c.color, c.size, c.shape, c.intensity, extras)
        };
        let before = self.begin_paint_edit();
        self.flatten_coat(&coat);
        self.arm_erase_repeat(&coat);
        self.commit_edit(before);
    }

    /// Cancel the Stroke Draft, strokes in flight included. The document was never touched.
    pub fn stroke_draft_cancel(&mut self) {
        if self.stroke.as_ref().is_some_and(|s| s.drafted) {
            self.stroke = None;
        }
        if self.pen_segment.as_ref().is_some_and(|s| s.drafted) {
            self.pen_segment = None;
        }
        self.coat_draft = None;
        self.coat_draft_steps.clear();
    }

    /// Take back the Draft's latest stroke; taking back its first closes the Draft.
    pub fn stroke_draft_undo(&mut self) {
        self.settle_open_edits(); // an in-flight stroke is the latest one
        let Some(snap) = self.coat_draft_steps.pop() else { return };
        if self.coat_draft_steps.is_empty() {
            self.coat_draft = None;
        } else if let Some(c) = self.coat_draft.as_mut() {
            c.restore(snap.as_ref());
        }
    }

    /// Strokes in the open Stroke Draft (0 = no Draft).
    pub fn stroke_draft_len(&self) -> usize {
        self.coat_draft_steps.len()
    }

    /// The pattern gate (ADR 0025) that applies to a write by `tool` right now: the global pattern
    /// anchored at the current canvas origin, for the four gated tools only — every other tool
    /// paints ungated whatever the settings hold, so a stray pattern can never leak into a shape,
    /// an airbrush, or a Dodge/Burn stroke.
    fn pattern_gate(&self, tool: ToolKind) -> Option<PatternGate> {
        if !matches!(tool, ToolKind::Pencil | ToolKind::Brush | ToolKind::Eraser | ToolKind::Bucket) {
            return None;
        }
        self.settings.pattern.map(|pattern| PatternGate { pattern, origin: self.doc.origin() })
    }

    /// The mirror (ADR 0026) in force for a write right now: the symmetry setting resolved
    /// against the current canvas window, in storage coordinates. Frozen into a coat at stroke
    /// start; read live by the Pencil, the Bucket, and the figure paths. `Mirror::NONE` while
    /// symmetry is Off, and every write path then behaves exactly as before the feature.
    fn mirror(&self) -> Mirror {
        self.settings.symmetry.resolve(self.doc.canvas_rect())
    }

    /// The live single-coat stroke's coat, if any — what the compositor previews (ADR 0007).
    /// Pointer strokes and precision drag segments are mutually exclusive (`pointer_down` closes
    /// any open pen segment), so at most one coat is ever live.
    fn live_coat(&self) -> Option<&StrokeCoat> {
        self.stroke
            .as_ref()
            .and_then(|s| s.coat.as_ref())
            .or_else(|| self.pen_segment.as_ref().and_then(|s| s.coat.as_ref()))
            .or(self.coat_draft.as_ref()) // an idle Stroke Draft previews the same way (ADR 0046)
    }

    /// Resolve `coat` into its own frame/layer (by id [F-29]), clipped to the CURRENT canvas
    /// rect so a journaled mid-stroke canvas resize can't write out of bounds.
    fn flatten_coat(&mut self, coat: &StrokeCoat) {
        let clip = self.doc.canvas_rect();
        if let Some(fi) = self.doc.frame_index_by_id(coat.ctx.fid) {
            // A frame-scope erase (ADR 0043) lands on every layer of its frozen list that
            // still exists; every other coat on its one layer.
            let lids = coat.ctx.frame_lids.as_deref().unwrap_or(std::slice::from_ref(&coat.ctx.lid));
            for &lid in lids {
                if let Some(li) = self.doc.frames[fi].layer_index_by_id(lid) {
                    coat.commit_into(&mut self.doc.frames[fi].layers[li].pixels, clip);
                }
            }
        }
    }

    pub fn pointer_move(&mut self, x: i32, y: i32) {
        // Eyedropper: continuous pick — the drag keeps sampling so an imprecise first touch can
        // be corrected by sliding to the wanted pixel. Raw (unclamped) coords like pointer_down:
        // off-canvas and transparent pixels no-op, keeping the last opaque color crossed.
        if matches!(self.tool, ToolKind::Eyedropper) {
            let c = self.eyedrop_sample(x, y);
            if c.a != 0 {
                self.settings.primary = c;
            }
            return;
        }
        let p = self.clamp_pointer(Point::new(x, y)); // bound off-canvas input [F-6]
        let (last, stool) = match &self.stroke {
            Some(s) => (s.last, s.tool),
            None => return,
        };
        // Move tool in layer-move mode (no selection at drag start → move_before is set): re-blit
        // each snapshotted layer of the move-group at the live offset from the drag start (single
        // grouped undo, committed on pointer_up). move_layers and doc are disjoint fields, so the
        // index-based borrow is sound.
        if self.move_before.is_some() {
            let start = match self.stroke.as_ref() {
                Some(s) => s.start,
                None => return,
            };
            let (mut dx, mut dy) = (p.x - start.x, p.y - start.y);
            let wrap = self.move_wrap();
            // Protect pixels: clamp the offset so opaque content never leaves the canvas — the
            // layer simply stops at the edge instead of being shown in an illegal position.
            if self.settings.protect_pixels {
                if let Some(bb) = self.move_bbox {
                    let (cx, cy) = self.clamp_move_to_canvas(bb, dx, dy);
                    dx = cx;
                    dy = cy;
                }
            }
            // Re-blit into the drag's OWN frame (by id): the DSL may have changed the active
            // frame mid-drag, and the commit/cancel paths restore this frame. [fuzz FZ-1]
            let Some(fi) = self
                .move_before
                .as_ref()
                .and_then(|(fid, _)| self.doc.frame_index_by_id(*fid))
            else {
                if let Some(s) = self.stroke.as_mut() {
                    s.last = p;
                    s.path.push(p);
                }
                return;
            };
            let cr = self.doc.canvas_rect();
            self.move_drag_offset = Point::new(dx, dy);
            for idx in 0..self.move_layers.len() {
                let li = self.move_layers[idx].0;
                if li < self.doc.frames[fi].layers.len() {
                    let snap = &self.move_layers[idx].1;
                    let buf = &mut self.doc.frames[fi].layers[li].pixels;
                    buf.clear_in_place(); // per pointer move of a layer drag — reuse the table [C-3]
                    // Wrap: pixels leaving one edge re-enter the opposite one. Regular: clip them.
                    if wrap.any() {
                        buf.blit_wrapped(snap, dx, dy, cr, wrap);
                    } else {
                        buf.blit_over(snap, Point::new(dx, dy));
                    }
                }
            }
            if let Some(s) = self.stroke.as_mut() {
                s.last = p;
                s.path.push(p);
            }
            return;
        }
        if self.paint_target_editable() {
            // A single-coat stroke paints into its coat under the ctx FROZEN at stroke start —
            // dispatch keys off the coat's presence, never off `self.tool`, so a journaled
            // mid-stroke `SelectTool` can neither reroute nor strand the stroke (ADR 0007).
            if self.stroke.as_ref().is_some_and(|s| s.coat.is_some()) {
                let sel = self.selection_arc(); // [C-2]
                if let Some(c) = self.stroke.as_mut().and_then(|s| s.coat.as_mut()) {
                    c.segment(sel.as_deref(), last, p);
                }
            } else {
                // Key off the stroke's OWN tool: a mid-stroke SelectTool must neither stop a
                // Pencil stroke's dabs nor start painting inside a selection stroke. [fuzz FZ-1]
                match stool {
                    ToolKind::Pencil if self.pixel_perfect_active() => self.pencil_perfect_step(last, p),
                    ToolKind::Pencil => self.stroke_active(last, p, PaintMode::Replace, self.settings.primary),
                    _ => {}
                }
            }
        }
        if let Some(s) = &mut self.stroke {
            s.last = p;
            s.path.push(p);
        }
    }

    pub fn pointer_up(&mut self) {
        let mut stroke = match self.stroke.take() {
            Some(s) => s,
            None => return,
        };
        // Move tool in layer-move mode: commit the grouped translation as one frame-content undo
        // (or discard it if nothing actually moved, e.g. a tap).
        if self.move_before.is_some() {
            if let Some((fid, before)) = self.move_before.take() {
                // Gate the record on CONTENT, never on pointer coordinates. `pointer_move`
                // re-blits into the document LIVE, so by the time we get here the mutation has
                // already happened — and a drag whose start and end coincide can still have
                // changed pixels: `blit_wrapped` at zero offset folds out-of-canvas pixels back
                // into view once the canvas has shrunk under them. The old `start != last` proxy
                // dropped such a change without recording OR reverting it (unlike `cancel_stroke`,
                // this path does not restore `before`), leaving the document holding a mutation no
                // history record covers — so the next Undo/Redo replayed a snapshot predating it
                // and the pixels were lost. [fuzz FZ-4]
                //
                // Pair `after` with the drag's OWN frame (by id) — the DSL may have
                // changed the active frame mid-drag. [fuzz FZ-1]
                if let Some(fi) = self.doc.frame_index_by_id(fid) {
                    if self.doc.frames[fi].content_hash() != before.content_hash() {
                        // The layers' Effects travel with them (ADR 0064).
                        let off = self.move_drag_offset;
                        for &(li, _) in &self.move_layers {
                            if let Some(l) = self.doc.frames[fi].layers.get_mut(li) {
                                crate::fx::translate(&mut l.effects, off.x, off.y);
                            }
                        }
                        let after = self.doc.frames[fi].clone();
                        // A layer move leaves the selection untouched, so before == after (free record).
                        let sel_before = self.doc.selection.clone();
                        let tag = Tag::new(Op::Move, format!("xy:{},{}", off.x, off.y));
                        self.doc.record_frame_content(fid, before, after, sel_before, tag);
                    }
                }
            }
            self.move_layers.clear();
            self.move_bbox = None;
            return;
        }
        let (start, last) = (stroke.start, stroke.last);
        // The stroke's frozen target (the stroke was just taken off `self.stroke`, so the
        // paint_* helpers can't see it): stroke-end painting and the editability gate resolve
        // these ids, never the current active frame/layer. [fuzz FZ-1]
        let (sfid, slid) = (stroke.before.fid, stroke.before.lid);

        if self.layer_editable_by_ids(sfid, slid) {
            // The stroke ends as the tool that started it — a mid-stroke SelectTool must not
            // swap in another tool's ending (or skip this one's). [fuzz FZ-1]
            match stroke.tool {
                ToolKind::Gradient => {
                    let spec = self.settings.gradient.clone();
                    let clip = self.paint_clip();
                    let sel = self.selection_clone();
                    let origin = self.doc.origin();
                    if let Some(buf) = self.buf_by_ids_mut(sfid, slid) {
                        tool::apply_gradient(buf, sel.as_ref(), clip, &spec, start, last, origin);
                        self.last_gradient =
                            Some((spec.kind, spec.stops.clone(), start, last, spec.smoothstep, spec.dither, sfid, slid));
                        self.arm_repeat(RepeatOp::Gradient {
                            spec,
                            a: Point::new(start.x - origin.x, start.y - origin.y),
                            b: Point::new(last.x - origin.x, last.y - origin.y),
                        });
                    }
                }
                ToolKind::Line | ToolKind::Rectangle | ToolKind::Ellipse | ToolKind::Triangle => {
                    let color = self.settings.primary;
                    let (fill, lw, kind) = (self.settings.shape_fill, self.settings.line_width, self.tool);
                    let aa = self.settings.aa;
                    let clip = self.write_clip();
                    let sel = self.selection_clone();
                    let mirror = self.mirror();
                    if let Some(buf) = self.buf_by_ids_mut(sfid, slid) {
                        tool::draw_shape(
                            buf, sel.as_ref(), clip, mirror, kind, start, last, 0.0, 0.0, color, fill, lw, PaintMode::Over, aa,
                        );
                        let o = self.doc.origin();
                        self.arm_repeat(RepeatOp::Shape {
                            kind,
                            a: Point::new(start.x - o.x, start.y - o.y),
                            b: Point::new(last.x - o.x, last.y - o.y),
                            rot: 0.0,
                            tip: 0.0,
                            color,
                            fill,
                            lw,
                            aa,
                        });
                    }
                }
                ToolKind::Move => {
                    if let (Some(float), Some(sel)) = (stroke.floating, self.selection_clone()) {
                        let (dx, dy) = (last.x - start.x, last.y - start.y);
                        let wrap = self.move_wrap();
                        let cr = self.doc.canvas_rect();
                        if let (Some(bb), Some(buf)) = (sel.bounds(), self.buf_by_ids_mut(sfid, slid)) {
                            // erase originals
                            for j in 0..bb.h as i32 {
                                for i in 0..bb.w as i32 {
                                    if sel.get(bb.x + i, bb.y + j) {
                                        buf.set(bb.x + i, bb.y + j, Rgba8::TRANSPARENT);
                                    }
                                }
                            }
                            // Wrap: pixels leaving an edge re-enter the opposite one. Regular: clip.
                            if wrap.any() {
                                buf.blit_wrapped(&float, bb.x + dx, bb.y + dy, cr, wrap);
                            } else {
                                buf.blit_over(&float, Point::new(bb.x + dx, bb.y + dy));
                            }
                        }
                        // Assign directly (no separate record): the mask transition is captured by
                        // the commit_edit() below, so the pixel move and its mask move undo as one.
                        // (Fully off-canvas without wrap ⇒ the clipped mask is empty ⇒ None.)
                        self.doc.selection =
                            (if wrap.any() { sel.translated_wrapped(dx, dy, cr, wrap) } else { sel.translated(dx, dy) })
                                .nonempty()
                                .map(Arc::new);
                    }
                }
                _ => {}
            }
        }

        // Selection tools: build the shape mask and combine it into the selection as one undo step
        // (selection changes are now undoable + serialized; see Document::selection).
        let (sw, sh) = { let s = self.doc.storage(); (s.w as u32, s.h as u32) };
        match stroke.tool {
            ToolKind::SelectRect | ToolKind::SelectEllipse | ToolKind::SelectCircle => {
                let kind = stroke.tool;
                let shape = Mask::from_plot(sw, sh, |plot| match kind {
                    ToolKind::SelectRect => crate::raster::rect_filled(crate::raster::Window::ALL, start, last, plot),
                    ToolKind::SelectEllipse => crate::raster::ellipse_filled(crate::raster::Window::ALL, start, last, plot),
                    _ => crate::raster::circle_filled(start, last, plot),
                });
                self.combine_selection(&shape, self.selection_mode);
            }
            ToolKind::SelectPoly | ToolKind::SelectFree => {
                let path = stroke.path.clone();
                let shape = Mask::from_plot(sw, sh, |plot| crate::raster::polygon_filled(crate::raster::Window::ALL, &path, plot));
                self.combine_selection(&shape, self.selection_mode);
            }
            ToolKind::SelectByColor => {
                let buf = self.select_color_buffer();
                let shape = Mask::from_color(
                    sw,
                    sh,
                    &buf,
                    self.selection_clip(),
                    start,
                    self.settings.threshold,
                    self.settings.contiguous,
                    self.settings.diagonal,
                );
                self.combine_selection(&shape, self.selection_mode);
            }
            _ => {}
        }

        // Single-coat stroke: resolve the coat into its layer now — the layer was pristine all
        // stroke long — so the diff below records exactly what the preview showed (ADR 0007).
        // The coat's presence also gates the commit: `self.tool` may have been switched by a
        // journaled mid-stroke `SelectTool`, but the stroke still owes its one undo record.
        if let Some(coat) = stroke.coat.take() {
            // A drafted stroke hands its coat back to the Draft; the layer is still pristine,
            // so the commit below records nothing (ADR 0046).
            self.end_coat(coat, stroke.drafted);
            self.commit_edit(stroke.before);
            return;
        }

        // Commit pixel changes as one undo record (single source of truth). [audit F-20]
        // Gate on the stroke's OWN tool: keying off the live tool let a mid-stroke switch to
        // a non-committing tool strand the painted pixels untracked. [fuzz FZ-1]
        if stroke.tool.commits_stroke() {
            self.promote_stroke_repeat(stroke.repeat.take());
            self.commit_edit(stroke.before);
        }
    }

    /// The stroke commits: its armed Repeat record (a Bucket tap's, ADR 0024) becomes THE
    /// record. Unconditional on the fill's effect — a same-color tap still "did a fill", and the
    /// record is the tap's parameters, not its diff (Flip arms the same way).
    fn promote_stroke_repeat(&mut self, armed: Option<RepeatOp>) {
        if let Some(r) = armed {
            self.arm_repeat(r);
        }
    }

    /// An Eraser coat commits: its coverage becomes THE Repeat record (ADR 0044). Called from
    /// every funnel that resolves a coat into the document (a pointer stroke, a forced settle,
    /// the precision pen's Hold dab and drag segments), never from a cancel. The record is the
    /// shape, not its diff, so an erase over empty pixels arms too (the Bucket rule, ADR 0024);
    /// a coat that covered nothing has no shape and leaves the record alone.
    fn arm_erase_repeat(&mut self, coat: &StrokeCoat) {
        if coat.ctx.tool != ToolKind::Eraser {
            return;
        }
        if let Some(shape) = coat.shape() {
            self.arm_repeat(RepeatOp::Erase { shape: Arc::new(shape), intensity: coat.ctx.intensity });
        }
    }

    /// Force-commit any open pointer stroke, move-layer drag, or pen segment WITHOUT the
    /// tool-end side effects of a real pointer_up (no gradient/shape rasterization, no
    /// selection combine). Called before operations that rebuild the storage geometry
    /// (canvas resize/crop/rotate): an open stroke's before-snapshot describes the OLD
    /// geometry, so a later commit would diff across the rebuild and drop painted pixels
    /// from the undo record. [fuzz FZ-1]
    pub(super) fn settle_open_edits(&mut self) {
        if let Some(mut stroke) = self.stroke.take() {
            if self.move_before.is_some() {
                // Move-layer drag: commit the translation exactly like pointer_up's move branch —
                // gated on CONTENT, never on pointer coordinates. `pointer_move` has already
                // re-blitted the layer, and a drag whose start and end coincide can still have
                // changed pixels (a wrapped zero-offset blit folds off-canvas pixels in; on a tiny
                // canvas `clamp_pointer` maps distinct inputs onto one point). This copy of the
                // FZ-4 proxy outlived the pointer_up fix and stranded the mutation whenever the
                // settling verb recorded nothing itself. [fuzz FZ-5]
                if let Some((fid, before)) = self.move_before.take() {
                    if let Some(fi) = self.doc.frame_index_by_id(fid) {
                        if self.doc.frames[fi].content_hash() != before.content_hash() {
                            let after = self.doc.frames[fi].clone();
                            let sel_before = self.doc.selection.clone();
                            self.doc.record_frame_content(fid, before, after, sel_before, Op::Move);
                        }
                    }
                }
                self.move_layers.clear();
                self.move_bbox = None;
            } else {
                // A dropped `floating` is a clean cancel: a selection move touches no pixels
                // until pointer_up, so there is nothing to commit or restore.
                if let Some(coat) = stroke.coat.take() {
                    self.end_coat(coat, stroke.drafted);
                }
                self.promote_stroke_repeat(stroke.repeat.take()); // a force-committed Bucket tap still counts
                self.commit_edit(stroke.before);
            }
        }
        self.cursor_stroke_end(); // commits an open pen segment the same way
        // An open selection-mask drag holds a snapshot of the pre-drag mask that becomes its
        // record's `before`; past a geometry change that snapshot is a mask from the old canvas,
        // and Undo would restore it onto the new one. Close the drag here like a stroke. [fuzz FZ-6]
        self.move_selection_commit();
    }

    /// Abort the in-progress stroke/drag, discarding its changes WITHOUT recording an undo step.
    /// Used when a multi-finger gesture interrupts a nascent single-finger stroke, so the gesture
    /// leaves no stray marks behind.
    pub fn cancel_stroke(&mut self) {
        // Move-layer drag: restore the whole pre-drag frame snapshot — into the drag's OWN
        // frame (by id), never the current active one. [fuzz FZ-1]
        if let Some((fid, before)) = self.move_before.take() {
            if let Some(fi) = self.doc.frame_index_by_id(fid) {
                self.doc.frames[fi] = before;
            }
            self.move_layers.clear();
            self.move_bbox = None;
            self.stroke = None;
            return;
        }
        // Normal stroke: restore the pre-stroke pixels of the stroke's OWN layer (by id). [F-29]
        if let Some(mut stroke) = self.stroke.take() {
            self.restore_edit(&stroke.before);
            if let (true, Some(coat)) = (stroke.drafted, stroke.coat.take()) {
                self.abort_drafted_coat(coat); // only this stroke leaves the Draft (ADR 0046)
            }
        }
        // Precision pen line in progress (the segment's coat, if any, dies with it).
        if let Some(mut seg) = self.pen_segment.take() {
            if let (true, Some(coat)) = (seg.drafted, seg.coat.take()) {
                self.abort_drafted_coat(coat);
            }
            self.restore_edit(&seg.before);
            self.pen_pp.clear(); // the painted pixels were reverted; the tail is stale
        }
    }

    // ---- figure drafts (Line/Rectangle/Ellipse: draw → adjust → commit) ----
    //
    // A draft is an uncommitted figure the shell previews and lets the user fine-tune by dragging
    // either endpoint, committing only on demand. The shell owns the interaction (hit-testing
    // handles, deciding which endpoint moves); the engine just stores the two endpoints, renders
    // the preview, and rasterizes on commit.

    /// Set/replace the pending figure draft's endpoints (canvas pixels, clamped to the canvas).
    /// Creates a draft if none is pending.
    pub fn shape_set(&mut self, ax: i32, ay: i32, bx: i32, by: i32) {
        // Endpoints may sit OFF the canvas (so a shape/gradient can extend past an edge and be
        // cropped, not capped). `clamp_pointer` allows one canvas-span of margin — enough to drag an
        // end outside — while bounding rasterization work. The raster itself clips to the canvas.
        let a = self.clamp_pointer(Point::new(ax, ay));
        let b = self.clamp_pointer(Point::new(bx, by));
        if self.shape_draft.is_none() {
            self.live_edit = None; // a Draft drawn fresh edits no layer until `LiveEdit()` says so
        }
        self.shape_draft = Some((a, b));
    }

    /// The pending figure draft's endpoints (canvas-relative), if any (for the shell to draw handles).
    pub fn shape_draft(&self) -> Option<(Point, Point)> {
        let o = self.doc.origin();
        self.shape_draft
            .map(|(a, b)| (Point::new(a.x - o.x, a.y - o.y), Point::new(b.x - o.x, b.y - o.y)))
    }

    /// Rasterize the pending draft into the active layer as one undo edit, then clear the draft.
    /// No-op (draft preserved) if the active layer isn't editable or the active tool isn't a draft
    /// tool (Line/Rectangle/Ellipse or Gradient).
    pub fn shape_commit(&mut self) {
        if !matches!(
            self.tool,
            ToolKind::Line | ToolKind::Rectangle | ToolKind::Ellipse | ToolKind::Triangle | ToolKind::Gradient
        ) {
            return;
        }
        // A figure Draft opened from the active Shape layer is that layer being edited: the
        // commit writes its settings back and stamps nothing (ADR 0064, `session/live.rs`).
        // A gradient Draft opened from a Gradient overlay is that Effect being edited (ADR 0075).
        if self.fx_commit_in_place() {
            return;
        }
        // Likewise a gradient Draft opened from the active Gradient layer (ADR 0074).
        if self.shape_commit_in_place() {
            return;
        }
        // A figure or a gradient drawn fresh over a Live layer goes on a new Pixel layer above
        // it (ADR 0073, 0074).
        if self.over_live() {
            self.shape_commit_above();
            return;
        }
        if !self.active_writable() {
            return;
        }
        let (a, b) = match self.shape_draft {
            Some(ab) => ab,
            None => return,
        };
        let before = self.begin_edit();
        let clip = self.paint_clip();
        let sel = self.selection_clone();
        if self.tool == ToolKind::Gradient {
            let spec = self.settings.gradient.clone();
            let (fi, li) = (self.doc.active_frame, self.doc.active_frame().active_layer);
            let origin = self.doc.origin();
            {
                let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                tool::apply_gradient(buf, sel.as_ref(), clip, &spec, a, b, origin);
            }
            let (fid, lid) = (self.doc.frames[fi].id, self.doc.frames[fi].layers[li].id);
            self.last_gradient = Some((spec.kind, spec.stops.clone(), a, b, spec.smoothstep, spec.dither, fid, lid));
            self.arm_repeat(RepeatOp::Gradient {
                spec,
                a: Point::new(a.x - origin.x, a.y - origin.y),
                b: Point::new(b.x - origin.x, b.y - origin.y),
            });
        } else {
            let color = self.settings.primary;
            let (fill, lw, kind) = (self.settings.shape_fill, self.settings.line_width, self.tool);
            let (rot, tip) = (self.shape_rotation, self.triangle_tip);
            let aa = self.settings.aa;
            let mirror = self.mirror();
            let wclip = self.write_clip();
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            tool::draw_shape(buf, sel.as_ref(), wclip, mirror, kind, a, b, rot, tip, color, fill, lw, PaintMode::Over, aa);
            let o = self.doc.origin();
            self.arm_repeat(RepeatOp::Shape {
                kind,
                a: Point::new(a.x - o.x, a.y - o.y),
                b: Point::new(b.x - o.x, b.y - o.y),
                rot,
                tip,
                color,
                fill,
                lw,
                aa,
            });
        }
        self.commit_edit(before);
        self.shape_draft = None;
        self.live_edit = None;
        self.shape_rotation = 0.0;
        self.triangle_tip = 0.0;
    }

    /// The commit of a figure Draft drawn fresh over an active Live layer (ADR 0073): the
    /// figure is stamped on a new Pixel layer above it. Arms Repeat as any figure commit.
    /// Refused (the Draft kept) when the layer cannot be made.
    fn shape_commit_above(&mut self) {
        let Some((a, b)) = self.shape_draft else { return };
        if self.tool == ToolKind::Gradient {
            let spec = self.settings.gradient.clone();
            let (clip, origin, sel) = (self.paint_clip(), self.doc.origin(), self.selection_clone());
            let made = self.paint_above_live("ShapeCommit", |s| {
                let buf = &mut s.doc.active_frame_mut().active_layer_mut().pixels;
                tool::apply_gradient(buf, sel.as_ref(), clip, &spec, a, b, origin);
            });
            if !made {
                return;
            }
            let f = self.doc.active_frame();
            self.last_gradient = Some((spec.kind, spec.stops.clone(), a, b, spec.smoothstep, spec.dither, f.id, f.active_layer().id));
            self.arm_repeat(RepeatOp::Gradient {
                spec,
                a: Point::new(a.x - origin.x, a.y - origin.y),
                b: Point::new(b.x - origin.x, b.y - origin.y),
            });
            self.shape_draft = None;
            self.live_edit = None;
            return;
        }
        let color = self.settings.primary;
        let (fill, lw, kind) = (self.settings.shape_fill, self.settings.line_width, self.tool);
        let (rot, tip) = (self.shape_rotation, self.triangle_tip);
        let aa = self.settings.aa;
        let mirror = self.mirror();
        let wclip = self.write_clip();
        let sel = self.selection_clone();
        let made = self.paint_above_live("ShapeCommit", |s| {
            let buf = &mut s.doc.active_frame_mut().active_layer_mut().pixels;
            tool::draw_shape(buf, sel.as_ref(), wclip, mirror, kind, a, b, rot, tip, color, fill, lw, PaintMode::Over, aa);
        });
        if !made {
            return;
        }
        let o = self.doc.origin();
        self.arm_repeat(RepeatOp::Shape {
            kind,
            a: Point::new(a.x - o.x, a.y - o.y),
            b: Point::new(b.x - o.x, b.y - o.y),
            rot,
            tip,
            color,
            fill,
            lw,
            aa,
        });
        self.shape_draft = None;
        self.live_edit = None;
        self.shape_rotation = 0.0;
        self.triangle_tip = 0.0;
    }

    /// Nothing paints on a Live layer, so a commit drawn fresh over one (a figure, typed
    /// words, an emoji) goes on a new Pixel layer just above it, which becomes the active
    /// layer (ADR 0073). `paint` draws on the active layer, which is the new one when it runs.
    /// One undo step. A lock protects only the layer below, so it does not stand in the way;
    /// a hidden active layer refuses as it does everywhere; so does the layer cap. Returns
    /// whether the layer was made.
    pub(crate) fn paint_above_live(&mut self, verb: &str, paint: impl FnOnce(&mut Session)) -> bool {
        if !self.doc.active_frame().active_layer().visible {
            self.refuse("the layer is hidden, show it to change it");
            return false;
        }
        let len = self.doc.active_frame().layers.len();
        if len >= crate::document::MAX_LAYERS {
            self.refuse_layer_cap(verb);
            return false;
        }
        let layer = self.doc.new_layer(format!("Layer {}", len + 1));
        self.edit_frame(|s| {
            let f = s.doc.active_frame_mut();
            let at = f.active_layer + 1;
            f.layers.insert(at, layer);
            f.active_layer = at;
            paint(s);
        });
        if self.doc.active_frame().layers.len() == len {
            return false; // over the memory budget: rolled back and refused
        }
        self.clear_move_group(); // focus moved to a new layer, as `add_layer`
        true
    }

    /// Whether the active layer is a Live layer that is not under edit: where a commit makes
    /// a new layer instead of painting (ADR 0073).
    pub(crate) fn over_live(&self) -> bool {
        self.doc.active_frame().active_layer().live.is_some()
    }

    /// `LiveEdit()`: the active Live layer is under edit (ADR 0073). The shell sends it when
    /// it opens a Draft from that layer's settings; until the edit ends, the Draft of the
    /// layer's own tool writes back to the layer. Without it a Draft over a Live layer is
    /// something new. A no-op on a Pixel layer.
    pub fn live_edit_begin(&mut self) {
        let f = self.doc.active_frame();
        let l = f.active_layer();
        self.live_edit = l.live.is_some().then_some((f.id, l.id));
        self.fx_edit = None;
    }

    /// `EffectEdit(layer, index)`: the Gradient overlay at `index` of `layer`'s Effects is
    /// under edit (ADR 0075). The shell sends it when it opens a gradient Draft from that
    /// overlay; until the edit ends, the Draft previews as the overlay and its commit writes
    /// back to it. `layer` must be the active layer and the Effect a Gradient overlay, or
    /// nothing is under edit. Ends as `LiveEdit()` does: on any commit, a cancel, a fresh Draft,
    /// or `LiveEditEnd()`.
    pub fn effect_edit_begin(&mut self, layer: usize, index: usize) {
        let f = self.doc.active_frame();
        let l = f.active_layer();
        let fits = layer == f.active_layer
            && matches!(l.effects.get(index).map(|e| &e.kind), Some(crate::fx::EffectKind::GradientOverlay { .. }));
        self.live_edit = fits.then_some((f.id, l.id));
        self.fx_edit = fits.then_some(index);
    }

    /// `LiveEditEnd()`: the edit `LiveEdit()` opened is over. Every commit ends it by itself;
    /// the shell sends this for a cancel.
    pub fn live_edit_end(&mut self) {
        self.live_edit = None;
    }

    /// Whether the active layer is the one under edit.
    pub(crate) fn live_edit_here(&self) -> bool {
        let f = self.doc.active_frame();
        self.live_edit == Some((f.id, f.active_layer().id))
    }

    /// Discard the pending figure draft without drawing anything.
    pub fn shape_cancel(&mut self) {
        self.shape_draft = None;
        self.live_edit = None;
        self.shape_rotation = 0.0;
        self.triangle_tip = 0.0;
    }

    /// Set the pending shape draft's rotation (milliradians, around the box center).
    pub fn set_shape_rotation(&mut self, milliradians: i32) {
        self.shape_rotation = milliradians as f32 / 1000.0;
    }

    /// Set the pending Triangle draft's apex skew (thousandths; -1000..=1000 maps to -1.0..=1.0).
    pub fn set_triangle_tip(&mut self, thousandths: i32) {
        self.triangle_tip = (thousandths as f32 / 1000.0).clamp(-1.0, 1.0);
    }

    pub fn tap(&mut self, x: i32, y: i32) {
        self.pointer_down(x, y);
        self.pointer_up();
    }

    pub fn stroke_path(&mut self, pts: &[(i32, i32)]) {
        if let Some(&(x, y)) = pts.first() {
            self.pointer_down(x, y);
            for &(x, y) in &pts[1..] {
                self.pointer_move(x, y);
            }
            self.pointer_up();
        }
    }

    // ---- tool helpers operating on the active layer ----

    fn stamp_active(&mut self, p: Point, mode: PaintMode, color: Rgba8) {
        let (size, shape) = (self.settings.brush_size, self.settings.brush_shape);
        let clip = self.write_clip();
        let sel = self.selection_arc(); // Arc bump, not a 72 KiB deep copy — per stamp [C-2]
        let gate = self.pattern_gate(self.tool);
        let mirror = self.mirror(); // one stamp per image (ADR 0026), each leaning with its reflection (ADR 0036)
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        for (q, fp) in mirror.stamps(p, size) {
            tool::stamp(buf, sel.as_deref(), gate, clip, q, fp, shape, color, mode);
        }
    }
    fn stroke_active(&mut self, a: Point, b: Point, mode: PaintMode, color: Rgba8) {
        let (size, shape) = (self.settings.brush_size, self.settings.brush_shape);
        let clip = self.write_clip();
        let sel = self.selection_arc(); // [C-2]
        let gate = self.pattern_gate(self.tool);
        let mirror = self.mirror(); // one segment per reflection, endpoints paired (ADR 0026)
        let Some(buf) = self.paint_buf_mut() else { return }; // frozen target [fuzz FZ-1]
        let fp = tool::Footprint::of(size);
        for r in mirror.reflections() {
            let (qa, qb) = (mirror.apply(r, a), mirror.apply(r, b));
            tool::stroke_segment(buf, sel.as_deref(), gate, clip, qa, qb, fp.reflected(r), shape, color, mode);
        }
    }

    /// True when the Pencil should draw in pixel-perfect mode: the toggle is on and the brush is a
    /// single pixel (the only width where "corner doubles" are well-defined).
    fn pixel_perfect_active(&self) -> bool {
        self.settings.pixel_perfect && self.settings.brush_size == 1
    }

    /// Paint a 1px Pencil segment in pixel-perfect mode along the pointer stroke. The running tail
    /// lives in `stroke.pp` so detection continues across successive `pointer_move` segments.
    fn pencil_perfect_step(&mut self, a: Point, b: Point) {
        // Move the running tail out of the stroke so `self.doc` and `self.stroke` aren't both
        // borrowed at once; put it back at the end.
        let mut pp = match self.stroke.as_mut() {
            Some(s) => std::mem::take(&mut s.pp),
            None => return,
        };
        self.pencil_perfect_segment(a, b, &mut pp);
        if let Some(s) = self.stroke.as_mut() {
            s.pp = pp;
        }
    }

    /// The pixel-perfect Pencil core, shared by the pointer stroke and the precision pen line:
    /// stamp each interpolated pixel from `a` to `b`, then drop the redundant "corner double"
    /// (the L-elbow) as soon as a turn completes, restoring the removed pixel to its captured
    /// pre-stroke color. `pp` is the running tail of recently painted pixels (with their
    /// pre-stroke colors); the caller carries it across segments. See [`pp_corner`].
    fn pencil_perfect_segment(&mut self, a: Point, b: Point, pp: &mut Vec<PpPixel>) {
        let color = self.settings.primary;
        let clip = self.write_clip();
        let sel = self.selection_arc(); // [C-2]
        // Pixel-perfect runs first, the pattern gates the write (ADR 0025): the corner filter
        // stays purely geometric, and a gated-off pixel that gets "restored" was never written.
        let gate = self.pattern_gate(ToolKind::Pencil);
        // The filter runs on the primary path; each decision (plot or restore) then applies to
        // every image of the pixel (ADR 0026) — a mirrored pixel-perfect path by construction.
        let mirror = self.mirror();
        let mut pts = Vec::new();
        crate::raster::line(a, b, |x, y| pts.push(Point::new(x, y)));
        {
            let Some(buf) = self.paint_buf_mut() else { return }; // frozen target [fuzz FZ-1]
            for c in pts {
                // Successive segments share an endpoint (`line(a,b)` then `line(b,c)` both yield `b`);
                // skip a repeat so it isn't mistaken for a step.
                if pp.last().map(|e| e.p == c).unwrap_or(false) {
                    continue;
                }
                // Each image captures its own pre-plot color (see `PpPixel`).
                pp.push(pp_plot(buf, sel.as_deref(), gate, clip, mirror, c, color));
                let n = pp.len();
                if n >= 3 && pp_corner(pp[n - 3].p, pp[n - 2].p, pp[n - 1].p) {
                    // The middle pixel is the corner double: restore it and drop it from the tail so
                    // its neighbors become adjacent and the filter continues cleanly.
                    pp[n - 2].restore(buf);
                    pp.remove(n - 2);
                }
            }
        }
        // Only the last two pixels are needed as anchors for the next segment; keep the tail bounded.
        let keep = pp.len().saturating_sub(2);
        if keep > 0 {
            pp.drain(0..keep);
        }
    }
    /// Dodge/Burn's signed value shift, from the Intensity setting (frozen into a coat's ctx
    /// at stroke start).
    fn dodge_dv(&self, lighten: bool) -> f32 {
        let mag = self.settings.intensity as f32 / 255.0 * 0.25;
        if lighten {
            mag
        } else {
            -mag
        }
    }

    // ---- precision mode (draw-by-button, reticle off the finger) ----
    //
    // Precision is a per-tool *mode* (toggled in the shell), not a tool of its own. The reticle
    // path below honors whichever paint tool is active: Pencil replaces, Brush blends, Eraser
    // clears, Airbrush sprays, Dodge/Burn lighten/darken. `cursor_paint()` returns the stamp params
    // for the stamp-style tools, or `None` for the others (Airbrush dabs; Dodge/Burn adjust value).

    fn clamp_cursor(&self, p: Point) -> Point {
        Point::new(
            p.x.clamp(0, self.doc.size.w as i32 - 1),
            p.y.clamp(0, self.doc.size.h as i32 - 1),
        )
    }

    /// The reticle position in storage coordinates (canvas coords + gutter origin) — the precision
    /// cursor is stored canvas-relative, but the paint helpers write in storage coordinates.
    fn cursor_storage(&self) -> Point {
        let o = self.doc.origin();
        Point::new(self.cursor.x + o.x, self.cursor.y + o.y)
    }

    /// Clamp an incoming pointer coordinate to a generous margin around the canvas. Off-canvas
    /// input is legitimate (a freehand stroke can run past the edge and be clipped), so this is NOT
    /// `clamp_cursor`'s canvas-tight clamp — but an unbounded coordinate from a malformed event would
    /// make `raster::line` (the coat's dab trail) iterate billions of times (a hang / OOM).
    /// One canvas span of margin preserves every real stroke while bounding the work. [audit F-6]
    fn clamp_pointer(&self, p: Point) -> Point {
        // Pointer/DSL input is canvas-relative (gutter = negative / ≥ canvas). Clamp to the reachable
        // range — one canvas of margin on each side, matching the gutter — then map to the storage
        // coordinates the layer buffers are indexed by, by adding the gutter origin. [SPEC §8]
        let (w, h) = (self.doc.size.w as i32, self.doc.size.h as i32);
        let o = self.doc.origin();
        Point::new(p.x.clamp(-w, 2 * w) + o.x, p.y.clamp(-h, 2 * h) + o.y)
    }

    /// Stamp (mode, color) for the active stamp-style paint tool, or `None` if the active tool
    /// sprays (Airbrush) or doesn't paint through the reticle path at all.
    fn cursor_paint(&self) -> Option<(PaintMode, Rgba8)> {
        // Mode comes from the single ToolKind table; only the color is settings-dependent. [F-20]
        self.tool.paint_mode().map(|mode| {
            let color = if matches!(mode, PaintMode::Erase) { Rgba8::TRANSPARENT } else { self.settings.primary };
            (mode, color)
        })
    }

    pub fn cursor(&self) -> Point {
        self.cursor
    }

    /// Place the reticle at an absolute canvas pixel (clamped).
    pub fn set_cursor(&mut self, x: i32, y: i32) {
        self.cursor = self.clamp_cursor(Point::new(x, y));
    }

    /// Move the reticle by (dx, dy). While the pen is down, paints from the old position to
    /// the new one (so dragging draws a visible line offset from the finger), using the active
    /// tool's paint mode — or sprays a dab at the new spot for the Airbrush.
    pub fn move_cursor(&mut self, dx: i32, dy: i32) {
        let old = self.cursor;
        self.cursor = self.clamp_cursor(Point::new(old.x + dx, old.y + dy));
        let frame_erase = self.live_coat().is_some_and(|c| c.ctx.frame_lids.is_some()); // ADR 0043
        if self.pen_segment.is_some() && (frame_erase || self.active_editable()) && self.cursor != old {
            // Translate the reticle path to storage coordinates for the paint helpers.
            let o = self.doc.origin();
            let os = Point::new(old.x + o.x, old.y + o.y);
            let cs = self.cursor_storage();
            // A single-coat segment paints its coat under the ctx FROZEN at segment start —
            // dispatch keys off the coat, never off `self.tool` (ADR 0007).
            if self.pen_segment.as_ref().is_some_and(|s| s.coat.is_some()) {
                let sel = self.selection_arc(); // [C-2]
                if let Some(c) = self.pen_segment.as_mut().and_then(|s| s.coat.as_mut()) {
                    c.segment(sel.as_deref(), os, cs);
                }
                return;
            }
            match self.tool {
                // Pixel-perfect 1px Pencil: run the corner-double filter along the reticle path,
                // carrying its tail in `pen_pp` (the pen line has no `Stroke` to hold it).
                ToolKind::Pencil if self.pixel_perfect_active() => {
                    let mut pp = std::mem::take(&mut self.pen_pp);
                    self.pencil_perfect_segment(os, cs, &mut pp);
                    self.pen_pp = pp;
                }
                _ => {
                    if let Some((mode, color)) = self.cursor_paint() {
                        self.stroke_active(os, cs, mode, color);
                    }
                }
            }
        }
    }

    /// Press the pen down at the reticle: enter Hold. Stamps/sprays the first point and commits
    /// that dab as its own undo step IMMEDIATELY — subsequent drag segments each record their own
    /// step (`cursor_stroke_begin`/`cursor_stroke_end`), so Undo mid-Hold reverts the last drag.
    pub fn cursor_pen_down(&mut self) {
        if self.pen_held || self.pen_segment.is_some() || !self.paint_start_writable() {
            return;
        }
        self.pen_held = true;
        let before = self.begin_paint_edit();
        self.pen_pp.clear(); // fresh pen line → reset the pixel-perfect corner-filter tail
        let p = self.cursor_storage();
        if self.tool == ToolKind::Pencil && self.pixel_perfect_active() {
            let color = self.settings.primary;
            let clip = self.write_clip();
            let sel = self.selection_arc(); // [C-2]
            let gate = self.pattern_gate(ToolKind::Pencil);
            let mirror = self.mirror();
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            for q in mirror.images(p) {
                tool::plot(buf, sel.as_deref(), gate, clip, q.x, q.y, color, PaintMode::Replace);
            }
        } else if StrokeCoat::tool_uses_coat(self.tool) {
            // The Hold dab is its own one-dab single-coat stroke (ADR 0007): coat, dab,
            // flatten, and let the commit below record it as one step — same as always.
            let (mut c, drafted) = self.begin_coat(self.tool);
            let sel = self.selection_arc(); // [C-2]
            c.dab(sel.as_deref(), p);
            self.end_coat(c, drafted);
        } else if let Some((mode, color)) = self.cursor_paint() {
            self.stamp_active(p, mode, color);
        }
        self.commit_edit(before);
    }

    /// One drag segment of a held pen begins (finger down while Hold is on): open the undo edit
    /// the segment's `move_cursor` calls paint into; `cursor_stroke_end` commits it as ONE step.
    /// No-op unless the pen is held (a plain reticle drag paints nothing).
    pub fn cursor_stroke_begin(&mut self) {
        if !self.pen_held || self.pen_segment.is_some() || !self.paint_start_editable() {
            return;
        }
        let before = self.begin_paint_edit();
        // A fresh segment is a fresh single-coat stroke for the coat families (fresh frozen
        // ctx + fresh scatter seed) — the pen path's "lift and stroke again".
        let (coat, drafted) = if StrokeCoat::tool_uses_coat(self.tool) {
            let (c, d) = self.begin_coat(self.tool);
            (Some(c), d)
        } else {
            (None, false)
        };
        self.pen_segment = Some(PenSegment { before, coat, drafted });
        self.pen_pp.clear();
        if self.tool == ToolKind::Pencil && self.pixel_perfect_active() {
            // Seed the corner filter with the reticle pixel — already painted by the Hold dab or
            // the previous segment, so seeding with its current color is visually a no-op.
            let p = self.cursor_storage();
            let c = self.doc.active_frame().active_layer().pixels.get(p.x, p.y);
            self.pen_pp.push(PpPixel::seed(p, c));
        }
    }

    /// The drag segment ends (finger up, Hold still on): resolve its coat (if any) and commit
    /// its pixels as ONE undo step.
    pub fn cursor_stroke_end(&mut self) {
        if let Some(seg) = self.pen_segment.take() {
            if let Some(c) = seg.coat {
                self.end_coat(c, seg.drafted);
            }
            self.commit_edit(seg.before);
        }
        self.pen_pp.clear();
    }

    /// Lift the pen: exit Hold. Adds NO undo step of its own — the entering dab and every drag
    /// segment already committed theirs; a segment still open (finger down as Hold flips off)
    /// commits here as its final step.
    pub fn cursor_pen_up(&mut self) {
        if let Some(seg) = self.pen_segment.take() {
            if let Some(c) = seg.coat {
                self.end_coat(c, seg.drafted);
            }
            self.commit_edit(seg.before);
        }
        self.pen_held = false;
        self.pen_pp.clear();
    }

    /// Plot a single dot at the reticle (pen down + up).
    pub fn plot_cursor(&mut self) {
        self.cursor_pen_down();
        self.cursor_pen_up();
    }

    /// Apply a single airbrush dab at the reticle, committed as one undo edit. This is the
    /// "one go at a time" airbrush, driven off-finger by the Airbrush's precision mode — a
    /// degenerate one-dab single-coat stroke (ADR 0007), with its own scatter seed draw.
    pub fn airbrush_cursor(&mut self) {
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let p = self.cursor_storage();
        // A non-airbrush active tool sprays Dots — the pre-coat default (`airbrush_active`'s
        // fallback arm), preserved for journal compatibility.
        let tool = if self.tool.is_airbrush() { self.tool } else { ToolKind::Airbrush };
        let (mut c, drafted) = self.begin_coat(tool);
        let sel = self.selection_arc(); // [C-2]
        c.dab(sel.as_deref(), p);
        if drafted {
            self.coat_draft = Some(c);
        } else {
            self.flatten_coat(&c); // (never arms Repeat: this dab is not an Eraser stroke)
        }
        self.commit_edit(before);
    }

    /// Sample the pixel under a canvas-relative coordinate for the eyedropper, honoring the
    /// source setting: Frame (default) = the composited frame; Layer = the active layer's raw
    /// stored pixel (layer opacity/visibility ignored). The Layer path translates to storage
    /// coords and bounds to the canvas window explicitly, so off-canvas coords stay transparent
    /// (a no-op pick) instead of reaching parked gutter pixels.
    fn eyedrop_sample(&self, x: i32, y: i32) -> Rgba8 {
        if self.settings.eyedrop_layer {
            let cr = self.doc.canvas_rect();
            if x < 0 || y < 0 || x >= cr.w as i32 || y >= cr.h as i32 {
                return Rgba8::TRANSPARENT;
            }
            self.doc.active_frame().active_layer().pixels.get(x + cr.x, y + cr.y)
        } else {
            render::composite_active(&self.doc).get(x, y)
        }
    }

    /// Pick the color under the reticle (off-finger eyedropper, Pick button) and set it as the
    /// primary color. No-op on a transparent pixel (mirrors the pointer eyedropper). Not an edit.
    pub fn eyedrop_cursor(&mut self) {
        let c = self.eyedrop_sample(self.cursor.x, self.cursor.y);
        if c.a != 0 {
            self.settings.primary = c;
        }
    }

    /// The storage-indexed pixel buffer Select-by-Color builds its mask from, honoring the source
    /// setting: Frame (default) = the visible layers composited over the whole storage area (the
    /// Bucket "All layers" reference pattern, so coordinates line up with the mask); Layer = the
    /// active layer's raw stored pixels (its opacity/visibility ignored).
    fn select_color_buffer(&self) -> RgbaBuffer {
        if self.settings.select_color_layer {
            self.doc.active_frame().active_layer().pixels.clone()
        } else {
            render::composite_frame(self.doc.active_frame(), self.doc.storage_rect())
        }
    }

    /// Apply the color selection at the reticle (off-finger Select-by-Color, Select button):
    /// the same mask a tap would build — threshold + contiguous + the source setting honored —
    /// combined into the current selection per the selection mode. One undo step (via
    /// `set_selection`).
    pub fn select_color_cursor(&mut self) {
        let s = self.doc.storage();
        let (sw, sh) = (s.w as u32, s.h as u32);
        let buf = self.select_color_buffer();
        let p = self.cursor_storage();
        let shape = Mask::from_color(
            sw,
            sh,
            &buf,
            self.selection_clip(),
            p,
            self.settings.threshold,
            self.settings.contiguous,
            self.settings.diagonal,
        );
        self.combine_selection(&shape, self.selection_mode);
    }

    /// Flood-fill seeded at `p` (storage coords) into the active layer, honoring the threshold,
    /// contiguous and "All layers" settings plus the selection. Shared by the Bucket pointer tap
    /// and `fill_cursor`; the caller owns the undo edit.
    fn flood_fill_at(&mut self, p: Point) {
        let (color, th, cont, diagonal, all, pattern) = (
            self.settings.primary,
            self.settings.threshold,
            self.settings.contiguous,
            self.settings.diagonal,
            self.settings.fill_all_layers,
            self.settings.pattern,
        );
        self.flood_fill_with(p, color, th, cont, diagonal, all, pattern);
    }

    /// The parameterized fill behind `flood_fill_at` and `Repeat` (ADR 0024): the given color and
    /// fill settings, the LIVE selection and (for `all_layers`) the live composite of the active
    /// frame — the target is always live, only the parameters are the caller's.
    #[allow(clippy::too_many_arguments)]
    fn flood_fill_with(
        &mut self,
        p: Point,
        color: Rgba8,
        th: u8,
        cont: bool,
        diagonal: bool,
        all_layers: bool,
        pattern: Option<Pattern>,
    ) {
        let sel = self.selection_clone();
        let gate = pattern.map(|pattern| PatternGate { pattern, origin: self.doc.origin() });
        // "All layers": decide the region from the composited frame (computed before the
        // mutable layer borrow), while the fill still lands in the active layer only. The
        // reference is composited over the whole **storage** area so its coordinates line
        // up with the storage-indexed layer buffer the flood reads. [risk: bucket ref]
        let reference =
            all_layers.then(|| render::composite_frame(self.doc.active_frame(), self.doc.storage_rect()));
        let clip = self.write_clip();
        // Symmetry (ADR 0026): one flood per image of the seed, regions decided against the
        // pre-fill buffer and written once (`flood_fill` unions them). Read live — Repeat
        // fills under the symmetry in force at Repeat time (user decision, unlike the pattern).
        let seeds: Vec<Point> = self.mirror().images(p).collect();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::flood_fill(
            buf,
            reference.as_ref(),
            sel.as_ref(),
            gate,
            clip,
            &seeds,
            color,
            th,
            cont,
            diagonal,
            PaintMode::Replace,
        );
    }

    /// The Repeat record of a fill seeded at `p` (storage coords) under the live settings (ADR
    /// 0024). The seed is stored canvas-relative so a later canvas resize (which moves the gutter
    /// origin the storage coordinates hang off) keeps pointing at the tapped canvas pixel.
    fn bucket_record(&self, p: Point) -> RepeatOp {
        let o = self.doc.origin();
        RepeatOp::Bucket {
            seed: Point::new(p.x - o.x, p.y - o.y),
            color: self.settings.primary,
            threshold: self.settings.threshold,
            contiguous: self.settings.contiguous,
            diagonal: self.settings.diagonal,
            all_layers: self.settings.fill_all_layers,
            pattern: self.settings.pattern,
        }
    }

    /// Flood-fill at the reticle (off-finger Bucket, Fill button): the same fill a tap would do —
    /// threshold, contiguous, "All layers" and the selection honored. One undo step per press.
    pub fn fill_cursor(&mut self) {
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let p = self.cursor_storage();
        self.flood_fill_at(p);
        self.commit_edit(before);
        self.arm_repeat(self.bucket_record(p)); // the same fill a tap arms (ADR 0024)
    }

    // ---- selection / clipboard ops ----

    /// Build a selection from the active layer's alpha (pixels with alpha > the alpha cutoff — the
    /// opaque/drawn pixels) and combine it with the current selection using `mode`. Undoable +
    /// serialized (one undo step).
    pub fn select_by_alpha(&mut self, mode: CombineMode) {
        let s = self.doc.storage();
        let (w, h) = (s.w as u32, s.h as u32);
        let cutoff = self.settings.alpha_cutoff;
        let buf = self.doc.active_frame().active_layer().pixels.clone();
        let shape = Mask::from_plot(w, h, |plot| {
            for y in 0..h as i32 {
                for x in 0..w as i32 {
                    if buf.get(x, y).a > cutoff {
                        plot(x, y);
                    }
                }
            }
        });
        self.combine_selection(&shape, mode);
    }

    pub fn select_all(&mut self) {
        let s = self.doc.storage();
        let mut m = Mask::new(s.w as u32, s.h as u32);
        m.select_all();
        m.intersect_rect(self.selection_clip()); // Select-All covers the canvas (or storage on overscan)
        self.set_selection(Some(m));
    }
    pub fn select_none(&mut self) {
        self.set_selection(None);
    }
    pub fn invert_selection(&mut self) {
        let s = self.doc.storage();
        let mut m = self.selection_clone().unwrap_or_else(|| Mask::new(s.w as u32, s.h as u32));
        m.invert();
        m.intersect_rect(self.selection_clip()); // invert within the selectable window, not the gutter
        self.set_selection(Some(m));
    }
    /// Grow the selection outward by `n` cells, measured by `shape`. The growth stops at the
    /// selectable window (canvas, or storage under the overscan view). No selection, or `n == 0`,
    /// is a no-op. One undo step.
    pub fn expand_selection(&mut self, n: u16, shape: GrowShape) {
        let Some(mut m) = self.selection_clone() else { return };
        let n = (n as u32).min(MAX_SELECTION_GROW);
        if n == 0 {
            return;
        }
        let mut grown = m.grown(n, shape);
        grown.intersect_rect(self.selection_clip());
        m.combine(&grown, CombineMode::Add);
        self.set_selection(Some(m));
    }
    /// Shrink the selection inward by `n` cells, measured by `shape`: drop every selected cell
    /// within `n` of an unselected cell of the selectable window. The window's own edge is NOT a
    /// border (user decision 2026-12-03): a selection touching the canvas edge stays glued to it,
    /// so Select All then Contract changes nothing. Shrinking to nothing clears the selection.
    /// No selection, or `n == 0`, is a no-op. One undo step.
    pub fn contract_selection(&mut self, n: u16, shape: GrowShape) {
        let Some(mut m) = self.selection_clone() else { return };
        let n = (n as u32).min(MAX_SELECTION_GROW);
        if n == 0 {
            return;
        }
        let mut outside = m.clone();
        outside.invert();
        outside.intersect_rect(self.selection_clip());
        m.combine(&outside.grown(n, shape), CombineMode::Subtract);
        self.set_selection(Some(m));
    }
    /// Translate the selection MASK (not the pixels) by (dx, dy), honoring the same off-canvas edge
    /// modes as a pixel move: Wrap (cells re-enter the opposite edge), Protect (clamp so the whole
    /// selection stays on-canvas), or Regular (clip cells that leave the canvas). One undo step.
    /// Begin a coalesced selection-mask drag: snapshot the selection so the whole drag becomes one
    /// undo step. No-op if already in a drag or there is no selection. [audit: one drag = one undo]
    pub fn move_selection_begin(&mut self) {
        if self.move_sel_before.is_none() && self.doc.selection.is_some() {
            self.move_sel_before = Some(self.doc.selection.clone());
        }
    }

    /// Finalize a coalesced selection-mask drag: record a single undo step (drag-start → final) iff
    /// the mask actually moved. No-op when no drag is open. [audit: one drag = one undo]
    pub fn move_selection_commit(&mut self) {
        if let Some(before) = self.move_sel_before.take() {
            if !sel_eq(&before, &self.doc.selection) {
                self.doc.record_selection(before, Op::Select);
            }
        }
    }

    pub fn move_selection(&mut self, dx: i32, dy: i32) {
        let m = match self.selection_clone() {
            Some(m) => m,
            None => return,
        };
        let wrap = self.move_wrap();
        let moved = if wrap.any() {
            m.translated_wrapped(dx, dy, self.doc.canvas_rect(), wrap)
        } else if self.settings.protect_pixels {
            match m.bounds() {
                Some(bb) => {
                    // Clamp so the selection stays within the canvas window (storage coords); a
                    // selection larger than the canvas (overscan view) holds still on that axis.
                    let (cdx, cdy) = self.clamp_move_to_canvas(bb, dx, dy);
                    m.translated(cdx, cdy)
                }
                None => m,
            }
        } else {
            m.translated(dx, dy)
        };
        if self.move_sel_before.is_some() {
            // Inside a coalesced drag: update the mask in place; the single undo step is recorded by
            // `move_selection_commit` on finger-up. (Without this, every drag step pushed a record.)
            self.doc.selection = moved.nonempty().map(Arc::new); // dragged fully off-canvas ⇒ None
        } else {
            self.set_selection(Some(moved)); // one-shot (DSL/nudge): records its own step
        }
    }

    /// Copy the selection to the clipboard from the source the `copy_layer` setting names: the
    /// active layer's raw stored pixels (Layer, the default) or the composited frame (Frame — the
    /// visible layers flattened over the whole storage area, so overscan-parked pixels copy like
    /// on-canvas ones and coordinates line up with the mask; the Bucket "All layers" / Select-by-
    /// color reference pattern). No-op without a selection.
    pub fn copy(&mut self) {
        if let Some(sel) = &self.doc.selection {
            if let Some(bb) = sel.bounds() {
                let frame = self.doc.active_frame();
                let composite;
                let buf = if self.settings.copy_layer {
                    &frame.active_layer().pixels
                } else {
                    composite = render::composite_frame(frame, self.doc.storage_rect());
                    &composite
                };
                let mut clip = RgbaBuffer::new(bb.w, bb.h);
                for j in 0..bb.h as i32 {
                    for i in 0..bb.w as i32 {
                        if sel.get(bb.x + i, bb.y + j) {
                            clip.set(i, j, buf.get(bb.x + i, bb.y + j));
                        }
                    }
                }
                self.clipboard = Some((clip, Point::new(bb.x, bb.y)));
                self.clipboard_gen = self.clipboard_gen.wrapping_add(1);
            }
        }
    }

    pub fn cut(&mut self) {
        self.copy();
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        if let Some(sel) = self.selection_clone() {
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            for y in 0..buf.height() as i32 {
                for x in 0..buf.width() as i32 {
                    if sel.get(x, y) {
                        buf.set(x, y, Rgba8::TRANSPARENT);
                    }
                }
            }
        }
        self.commit_edit(before);
    }

    pub fn paste(&mut self) {
        self.paste_to_frame(self.doc.active_frame);
    }

    pub fn paste_to_frame(&mut self, frame: usize) {
        let frame = frame.min(self.doc.frames.len() - 1);
        let (clip, origin) = match &self.clipboard {
            Some((c, o)) => (c.clone(), *o),
            None => return,
        };
        let prev_active = self.doc.active_frame;
        self.doc.active_frame = frame;
        if !self.active_editable() {
            self.doc.active_frame = prev_active;
            return;
        }
        let before = self.begin_edit();
        {
            let (canvas, wrap) = (self.doc.canvas_rect(), self.settings.edge_wrap);
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            buf.blit_over_folded(&clip, origin, canvas, wrap);
        }
        self.commit_edit(before);
        self.doc.active_frame = prev_active;
    }

    // ---- paste draft (movable, semi-transparent preview committed on demand) ----

    /// Begin a paste draft from the clipboard, floating at the position it was copied from. No-op if
    /// the clipboard is empty. Replaces any existing draft.
    pub fn paste_begin(&mut self) {
        if let Some((clip, origin)) = &self.clipboard {
            self.paste_draft = Some((clip.clone(), *origin));
        }
    }

    /// Translate the pending paste draft by (dx, dy) canvas pixels. No-op if none is pending.
    pub fn paste_move(&mut self, dx: i32, dy: i32) {
        if let Some((_, pos)) = &mut self.paste_draft {
            pos.x += dx;
            pos.y += dy;
        }
    }

    /// The pending paste draft's rect (top-left + clip size), if any — for the shell.
    pub fn paste_draft_rect(&self) -> Option<IRect> {
        let o = self.doc.origin();
        self.paste_draft
            .as_ref()
            .map(|(clip, pos)| IRect::new(pos.x - o.x, pos.y - o.y, clip.width(), clip.height()))
    }

    /// Stamp the pending paste draft into the active layer (alpha-over; what leaves the canvas is
    /// parked in the gutter, or under Wrap, ADR 0057, re-enters at the opposite edge) as one
    /// undo edit, then clear it. No-op if no draft or the layer isn't editable.
    pub fn paste_commit(&mut self) {
        let (clip, pos) = match self.paste_draft.take() {
            Some(d) => d,
            None => return,
        };
        if !self.active_writable() {
            return;
        }
        // ADR 0017: snapshot the stamped pixels themselves (not a clipboard reference), so
        // re-copying between this commit and a later Repeat can't change what Repeat stamps.
        self.arm_repeat(RepeatOp::Paste { pixels: clip.clone(), pos });
        let before = self.begin_edit();
        let refusals = self.mem_refusals;
        let cut = canvas::leaves(&clip, self.doc.storage(), self.settings.edge_wrap, |x, y| {
            (x + pos.x as f32, y + pos.y as f32)
        });
        {
            let (canvas, wrap) = (self.doc.canvas_rect(), self.settings.edge_wrap);
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            buf.blit_over_folded(&clip, pos, canvas, wrap);
        }
        self.commit_edit(before);
        self.note_art_cut(cut, refusals);
    }

    /// Discard the pending paste draft without drawing anything.
    pub fn paste_cancel(&mut self) {
        self.paste_draft = None;
    }

    /// The clipboard's pixel dimensions, if any — the selection bbox `copy()` captured.
    pub fn clipboard_size(&self) -> Option<(u32, u32)> {
        self.clipboard.as_ref().map(|(b, _)| (b.width(), b.height()))
    }

    /// The clipboard's pixels as straight RGBA at native size (row-major, w·h·4 bytes) — the
    /// shell's clipboard swatch + tap-to-view dialog. Empty when the clipboard is empty.
    /// Mirrors `layer_rgba_bytes`' export convention; the buffer starts at (0,0), no gutter.
    pub fn clipboard_rgba_bytes(&self) -> Vec<u8> {
        let clip = match &self.clipboard {
            Some((b, _)) => b,
            None => return Vec::new(),
        };
        let (w, h) = (clip.width(), clip.height());
        let mut out = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let c = clip.get(x as i32, y as i32);
                let o = ((y * w + x) * 4) as usize;
                out[o] = c.r;
                out[o + 1] = c.g;
                out[o + 2] = c.b;
                out[o + 3] = c.a;
            }
        }
        out
    }

    // ---- Repeat (ADR 0017): re-execute the last repeatable committed op on the live target ----

    /// Re-execute the last repeatable operation (an adjustment bake, layer-scoped flip/rotate/
    /// scale, or a paste-stamp) against the CURRENT active frame/layer/selection. Parameters were
    /// snapshotted at the original commit, so settings drift can't change what Repeat does. The
    /// record survives Undo/Redo and dies with the document (load / NewDocument). No-op without a
    /// record or on an uneditable target — the same silences the underlying verbs already keep.
    pub fn repeat(&mut self) {
        let op = match self.repeat_record.clone() {
            Some(op) => op,
            None => return,
        };
        self.settle_open_edits(); // an open stroke commits first, as Undo/Redo do [fuzz FZ-1]
        // The re-executed verbs re-arm the identical record; that is not a new operation, so
        // the Echo strip stays as it is (ADR 0049).
        self.echo_replaying = true;
        self.run_op(op, None);
        self.echo_replaying = false;
    }

    /// Execute one recorded operation against the live target. `scope` overrides the Frame or
    /// Layer scope the op was recorded with (`Some(true)` = Frame); `None` keeps it, which is
    /// what `Repeat()` does. Only ops with a Frame mode of their own read it
    /// (`RepeatOp::native_frame_scope`); the others always write the active layer, and `echo`
    /// loops them over the layers.
    fn run_op(&mut self, op: RepeatOp, scope: Option<bool>) {
        self.detail = op.history_detail();
        self.detail_tool = None;
        self.op = op.history_op(); // the step reads as what it does (ADR 0063)
        match op {
            RepeatOp::Hsv { dh, ds, dv, frame } => self.apply_hsv_with(dh, ds, dv, scope.unwrap_or(frame)),
            RepeatOp::Bc { db, cf, frame } => self.apply_bc_with(db, cf, scope.unwrap_or(frame)),
            RepeatOp::Levels { lo, g, hi, frame } => self.apply_levels_with(lo, g, hi, scope.unwrap_or(frame)),
            RepeatOp::Flip { horizontal } => {
                if scope == Some(true) {
                    self.flip_frame(horizontal)
                } else {
                    self.flip_layer(horizontal)
                }
            }
            RepeatOp::Invert { frame } => {
                if scope.unwrap_or(frame) {
                    self.map_frame(crate::color::invert)
                } else {
                    self.map_active(crate::color::invert)
                }
            }
            RepeatOp::Gradient { spec, a, b } => {
                if !self.active_writable() {
                    return;
                }
                let o = self.doc.origin();
                let (a, b) = (Point::new(a.x + o.x, a.y + o.y), Point::new(b.x + o.x, b.y + o.y));
                let before = self.begin_edit();
                let clip = self.paint_clip();
                let sel = self.selection_clone();
                let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                tool::apply_gradient(buf, sel.as_ref(), clip, &spec, a, b, o);
                self.commit_edit(before);
            }
            RepeatOp::Shape { kind, a, b, rot, tip, color, fill, lw, aa } => {
                if !self.active_writable() {
                    return;
                }
                let o = self.doc.origin();
                let (a, b) = (Point::new(a.x + o.x, a.y + o.y), Point::new(b.x + o.x, b.y + o.y));
                let before = self.begin_edit();
                let clip = self.write_clip();
                let sel = self.selection_clone();
                let mirror = self.mirror();
                let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                tool::draw_shape(buf, sel.as_ref(), clip, mirror, kind, a, b, rot, tip, color, fill, lw, PaintMode::Over, aa);
                self.commit_edit(before);
            }
            RepeatOp::Rotate { angle, off, frame_scope, clean_edge, clean_edge_width } => {
                let frame_scope = scope.unwrap_or(frame_scope);
                self.rotate_draft = None; // never stack on a half-open Angle draft (rotate_layer's rule)
                if frame_scope {
                    self.rotate_draft_begin_frame();
                } else {
                    self.rotate_draft_begin();
                }
                if let Some(d) = &mut self.rotate_draft {
                    // On a Shape layer the draft holds the figure's own angle (ADR 0072).
                    d.angle = angle + d.live.as_ref().map_or(0.0, |l| l.base);
                    d.off = off;
                    d.clean_edge = clean_edge;
                    d.clean_edge_width = clean_edge_width;
                }
                self.rotate_draft_commit(); // re-records the identical op — the record is stable
            }
            RepeatOp::Scale { sx, sy, off, frame_scope, clean_edge, clean_edge_width } => {
                let frame_scope = scope.unwrap_or(frame_scope);
                self.scale_draft = None;
                if frame_scope {
                    self.scale_draft_begin_frame();
                } else {
                    self.scale_draft_begin();
                }
                if let Some(d) = &mut self.scale_draft {
                    d.scale_x = sx;
                    d.scale_y = sy;
                    d.off = off;
                    d.clean_edge = clean_edge;
                    d.clean_edge_width = clean_edge_width;
                }
                self.scale_draft_commit();
            }
            RepeatOp::Paste { pixels, pos } => {
                if !self.active_writable() {
                    return;
                }
                let before = self.begin_edit();
                let (canvas, wrap) = (self.doc.canvas_rect(), self.settings.edge_wrap);
                self.doc.active_frame_mut().active_layer_mut().pixels.blit_over_folded(&pixels, pos, canvas, wrap);
                self.commit_edit(before);
            }
            RepeatOp::Bucket { seed, color, threshold, contiguous, diagonal, all_layers, pattern } => {
                if !self.active_writable() {
                    return;
                }
                // Canvas → storage at Repeat time (the gutter may have moved since the tap). A seed
                // now off-canvas is refused by `flood_fill` itself: an empty edit, nothing recorded.
                let o = self.doc.origin();
                let p = Point::new(seed.x + o.x, seed.y + o.y);
                let before = self.begin_edit();
                self.flood_fill_with(p, color, threshold, contiguous, diagonal, all_layers, pattern);
                self.commit_edit(before);
            }
            RepeatOp::ReplaceColor { from, to, scope: recorded, tolerance } => {
                let scope = match scope {
                    Some(true) => ReplaceScope::Frame,
                    Some(false) => ReplaceScope::Layer,
                    None => recorded,
                };
                self.replace_color(from, to, scope, tolerance)
            }
            RepeatOp::Palettize { colors, scope: recorded, dither } => {
                let scope = match scope {
                    Some(true) => ReplaceScope::Frame,
                    Some(false) => ReplaceScope::Layer,
                    None => recorded,
                };
                self.palettize_with(colors, scope, dither)
            }
            RepeatOp::Outline { color, inside, square, width, all_layers } => self.outline(color, inside, square, width, all_layers),
            RepeatOp::Mask { mask, pos, color } => {
                if !self.active_writable() {
                    return;
                }
                self.stamp_mask_recorded(&mask, pos, color);
            }
            RepeatOp::Sprite { sprite, scale, pos } => {
                if !self.active_writable() {
                    return;
                }
                self.stamp_sprite_recorded(&sprite, scale, pos);
            }
            RepeatOp::Curve { curve, color, lw, aa } => {
                if !self.active_writable() {
                    return;
                }
                self.stamp_curve_recorded(&curve, color, lw, aa);
            }
            RepeatOp::KeepLive(seed) => self.plant_live(&seed, "Repeat"),
            RepeatOp::Effect(kind) => self.give_effect(kind),
            RepeatOp::Move { off, frame_scope, wrap } => {
                let frame_scope = scope.unwrap_or(frame_scope);
                self.move_draft = None; // never stack on a half-open draft (the Rotate arm's rule)
                if frame_scope {
                    self.move_draft_begin_frame();
                } else {
                    self.move_draft_begin();
                }
                // The recorded offset is final: it was clamped (Protect) when it was dragged.
                if let Some(d) = &mut self.move_draft {
                    d.offset = off;
                }
                self.move_draft_commit_with(wrap); // re-records the identical op
            }
            RepeatOp::Erase { shape, intensity } => self.repeat_erase(&shape, intensity, scope.unwrap_or(self.settings.erase_frame)),
        }
    }

    // ---- Echo (ADR 0049): the last eight recorded operations, re-executed with a chosen scope ----

    /// Arm Repeat with `op` and push it onto the Echo strip: the one funnel every repeatable
    /// commit goes through.
    fn arm_repeat(&mut self, op: RepeatOp) {
        self.echo_push(&op);
        self.repeat_record = Some(op);
    }

    /// Push a newly committed operation onto the strip. Pinned swatches keep their index; the
    /// new one takes the first unpinned slot and the other unpinned ones shift toward the end,
    /// the last of them falling off a full strip. An operation equal to the newest unpinned
    /// swatch is not pushed twice, and a strip of eight pins takes nothing.
    fn echo_push(&mut self, op: &RepeatOp) {
        if self.echo_replaying {
            return;
        }
        if self.echo_strip.iter().find(|s| !s.pinned).is_some_and(|s| s.op.same(op)) {
            return;
        }
        let old = std::mem::take(&mut self.echo_strip);
        let total = (old.len() + 1).min(ECHO_SLOTS);
        let pinned: Vec<Option<EchoSlot>> = old.iter().map(|s| s.pinned.then(|| s.clone())).collect();
        let mut flow = std::iter::once(EchoSlot { op: op.clone(), pinned: false }).chain(old.into_iter().filter(|s| !s.pinned));
        let mut out = Vec::with_capacity(total);
        for i in 0..total {
            match pinned.get(i).cloned().flatten() {
                Some(p) => out.push(p),
                None => match flow.next() {
                    Some(s) => out.push(s),
                    None => break,
                },
            }
        }
        self.echo_strip = out;
    }

    /// Pin or unpin swatch `slot` (ADR 0049). A pinned swatch keeps its place until unpinned.
    pub fn echo_pin(&mut self, slot: usize, pinned: bool) {
        if let Some(s) = self.echo_strip.get_mut(slot) {
            s.pinned = pinned;
        }
    }

    /// How many swatches the strip holds (tests and the CLI).
    pub fn echo_len(&self) -> usize {
        self.echo_strip.len()
    }

    /// The label of swatch `slot` (tests).
    pub fn echo_label(&self, slot: usize) -> Option<&'static str> {
        self.echo_strip.get(slot).map(|s| s.op.label())
    }

    /// The strip as a JSON array for the state probe.
    fn echo_strip_json(&self) -> String {
        let items: Vec<String> = self.echo_strip.iter().map(|s| s.op.echo_json(s.pinned)).collect();
        format!("[{}]", items.join(","))
    }

    /// Re-execute swatch `slot` of the Echo strip (ADR 0049) with the scope the caller chose,
    /// whatever scope the operation was recorded with: `frame_scope` = the whole frame, else the
    /// active layer. `span` names the frames it runs on: any combination of the active one, the
    /// ones before it and the ones after it; across frames, Layer scope is the layer at the
    /// active layer's index in each frame that has one. A span that holds no frame (the frames
    /// before the first one, `OTHERS` on a one-frame animation) is a no-op. An operation with no
    /// Frame mode of its own runs once per visible, unlocked layer in Frame scope. Whatever it
    /// spans, an Echo is ONE undo step, starts every run from the selection as it stood, and
    /// changes neither the strip nor the Repeat record. Out-of-range slots are a no-op.
    pub fn echo(&mut self, slot: usize, frame_scope: bool, span: EchoSpan) {
        let op = match self.echo_strip.get(slot) {
            Some(s) => s.op.clone(),
            None => return,
        };
        self.settle_open_edits();
        let saved_record = self.repeat_record.clone();
        self.echo_replaying = true;
        let per_layer = frame_scope && !op.native_frame_scope();
        if span == EchoSpan::CURRENT && !per_layer {
            self.run_op(op, Some(frame_scope)); // one run records its own single undo step
        } else {
            self.echo_spanning(&op, frame_scope, span, per_layer);
        }
        self.echo_replaying = false;
        self.repeat_record = saved_record;
    }

    /// The multi-run Echo: each run records its own history step, then the history is put back
    /// as it stood and the whole span is recorded once, as a frame-content record for one frame
    /// or a document record for a span of them.
    fn echo_spanning(&mut self, op: &RepeatOp, frame_scope: bool, span: EchoSpan, per_layer: bool) {
        let history = self.doc.history.clone(); // shallow: records share their tiles
        let frames_before = self.doc.frames.clone();
        let (active_before, size_before) = (self.doc.active_frame, self.doc.size);
        let sel_before = self.doc.selection.clone();
        let layer_index = self.doc.active_frame().active_layer;
        let targets: Vec<usize> = (0..self.doc.frames.len()).filter(|&i| span.holds(i, active_before)).collect();
        let mut sel_after = sel_before.clone();
        for &fi in &targets {
            self.doc.active_frame = fi;
            let own_active = self.doc.frames[fi].active_layer;
            let layers: Vec<usize> = if per_layer {
                let f = &self.doc.frames[fi];
                // An Effect goes on any layer; everything else paints, and Live layers are not painted.
                let fx = matches!(op, RepeatOp::Effect(_));
                (0..f.layers.len()).filter(|&i| f.layers[i].visible && !f.layers[i].locked && (fx || f.layers[i].live.is_none())).collect()
            } else if frame_scope {
                vec![own_active]
            } else if layer_index < self.doc.frames[fi].layers.len() {
                vec![layer_index]
            } else if matches!(op, RepeatOp::KeepLive(_)) {
                // A kept Live layer is the active one (ADR 0073), so its index can be past a
                // shorter frame's top: the new layer goes on top there.
                vec![self.doc.frames[fi].layers.len() - 1]
            } else {
                Vec::new() // this frame has no layer at that index
            };
            for li in layers {
                self.doc.frames[fi].active_layer = li;
                self.doc.selection = sel_before.clone(); // every run reads the selection as it stood
                self.run_op(op.clone(), Some(frame_scope));
                if fi == active_before {
                    sel_after = self.doc.selection.clone(); // the marquee ends where the active frame's run left it
                }
            }
            if let Some(f) = self.doc.frames.get_mut(fi) {
                f.active_layer = own_active.min(f.layers.len().saturating_sub(1));
            }
        }
        self.doc.active_frame = active_before.min(self.doc.frames.len().saturating_sub(1));
        self.doc.selection = sel_after;
        self.doc.history = history;
        let changed = self.doc.frames.len() != frames_before.len()
            || self.doc.frames.iter().zip(&frames_before).any(|(a, b)| a.content_hash() != b.content_hash());
        if !changed {
            if !sel_eq(&sel_before, &self.doc.selection) {
                self.doc.record_selection(sel_before, self.tag());
            }
            return;
        }
        if self.mem_over_hard_after_structural() {
            self.doc.frames = frames_before;
            self.doc.selection = sel_before;
            self.mem_recalibrate();
            self.mem_refuse("'echo' exceeds the document memory budget");
            return;
        }
        if span != EchoSpan::CURRENT {
            self.doc.record_doc_structure("echo", frames_before, active_before, size_before, sel_before, self.tag());
        } else {
            let fid = self.doc.frames[active_before].id;
            let before = frames_before.into_iter().nth(active_before).expect("the active frame existed");
            let after = self.doc.frames[active_before].clone();
            self.doc.record_frame_content(fid, before, after, sel_before, self.tag());
        }
        self.play_cache_dirty = true;
    }

    /// Erase the recorded shape again, on the live target (ADR 0044): the active layer, or
    /// every visible, unlocked layer of the active frame when the Eraser's scope toggle says
    /// Frame at this moment, whatever tool is selected. The live selection clips the shape. One
    /// undo step through the same coat path a stroke commits by; the record is left as it is.
    fn repeat_erase(&mut self, shape: &CoatShape, intensity: u8, frame: bool) {
        let frame_lids = frame.then(|| self.erase_frame_lids());
        let editable = match &frame_lids {
            Some(lids) => !lids.is_empty(),
            None => self.active_editable(),
        };
        if !editable {
            return;
        }
        let mut before = self.begin_edit();
        if frame_lids.is_some() {
            before.frame_before = Some(self.doc.active_frame().clone()); // Arc-cheap
        }
        let f = self.doc.active_frame();
        // Only the tool, the target ids, and the layer list matter: the coverage is final, so
        // nothing below dabs and the stamp settings are never read.
        let ctx = PaintCtx {
            tool: ToolKind::Eraser,
            color: Rgba8::TRANSPARENT,
            size: 1,
            shape: BrushShape::Round,
            intensity,
            aa: false,
            pattern: None,
            mirror: Mirror::NONE,
            wrap: EdgeWrap::OFF, // the recorded coverage is already folded
            dv: 0.0,
            seed: 0,
            fid: f.id,
            lid: f.active_layer().id,
            frame_lids,
        };
        let sel = self.selection_arc();
        let coat = StrokeCoat::from_shape(self.doc.canvas_rect(), ctx, shape, sel.as_deref());
        self.flatten_coat(&coat);
        self.commit_edit(before);
    }

    /// Whether a repeatable op is recorded (the shell's Repeat tile + `Repeat()` gate).
    pub fn can_repeat(&self) -> bool {
        self.repeat_record.is_some()
    }

    /// Short human label of the recorded op ("Levels", "Paste", …) for the state probe.
    pub fn repeat_label(&self) -> Option<&'static str> {
        self.repeat_record.as_ref().map(RepeatOp::label)
    }

    pub fn fill_selection(&mut self) {
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let color = self.settings.primary;
        let clip = self.selection_clip();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::fill_region(buf, sel.as_ref(), clip, color);
        self.commit_edit(before);
    }

    /// Fill the active layer's entire canvas rect with seeded random RGBA noise — every pixel
    /// non-transparent, every tile incompressible and distinct. The adversarial worst case for the
    /// tiled/COW/RLE architecture, used by memory stress testing (the `FillNoise` DSL action).
    /// Deterministic for a given seed (own `SeededRng`, independent of the session RNG and of
    /// script order); ignores the selection on purpose; one undo step like any fill.
    pub fn fill_noise(&mut self, seed: u64) {
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let canvas = self.doc.canvas_rect();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::noise_fill(buf, canvas, seed);
        self.commit_edit(before);
    }

    /// Engine-accounted memory census as JSON (the `mem` probe): the live document, the whole
    /// undo/redo history, and session-held buffers (clipboard, paste draft), tile-deduped by
    /// `Arc` pointer. See [`probe::mem_report`](crate::probe::mem_report).
    pub fn mem_json(&self) -> String {
        let mut extras: Vec<&RgbaBuffer> = Vec::new();
        if let Some((b, _)) = &self.clipboard {
            extras.push(b);
        }
        if let Some((b, _)) = &self.paste_draft {
            extras.push(b);
        }
        let mut s = crate::probe::mem_report(&self.doc, &extras).to_json();
        // Append the replay-checkpoint store's footprint (approximate rolling weights; the
        // pointer-deduped census above stays the precise audit of live document memory).
        debug_assert!(s.ends_with('}'));
        s.pop();
        s.push_str(&format!(
            ",\"checkpoints\":{{\"count\":{},\"approx_bytes\":{}}}}}",
            self.checkpoint_count(),
            self.checkpoint_retained_bytes()
        ));
        s
    }

    /// Unique colors used by the artwork — see [`probe::used_colors`](crate::probe::used_colors).
    pub fn used_colors(&self, max: usize) -> Option<Vec<Rgba8>> {
        crate::probe::used_colors(&self.doc, max)
    }

    /// The `used_colors` query as JSON for the shell: `{"colors":["#RRGGBBAA",...]}`, or
    /// `{"over_limit":true}` when the artwork uses more than
    /// [`MAX_PALETTE_COLORS`](crate::document::MAX_PALETTE_COLORS) unique colors (early abort —
    /// presence only, no ranking or occurrence counts).
    pub fn used_colors_json(&self) -> String {
        Self::colors_json(self.used_colors(crate::document::MAX_PALETTE_COLORS))
    }

    /// [`used_colors_json`](Self::used_colors_json) with the colors in palette order — the same
    /// stable [`palette_sort_key`](crate::color::palette_sort_key) ordering `SortPalette` applies
    /// (grays first, then hue ramps dark→light), discovery order breaking ties. The shell's
    /// "From artwork colors" preview shows exactly the palette that importing these colors
    /// creates, so no `SortPalette` follow-up is needed.
    pub fn used_colors_sorted_json(&self) -> String {
        Self::colors_json(self.used_colors(crate::document::MAX_PALETTE_COLORS).map(|mut cs| {
            cs.sort_by_key(|&c| crate::color::palette_sort_key(c));
            cs
        }))
    }

    fn colors_json(colors: Option<Vec<Rgba8>>) -> String {
        match colors {
            None => "{\"over_limit\":true}".to_string(),
            Some(cs) => {
                let mut s = String::from("{\"colors\":[");
                for (i, c) in cs.iter().enumerate() {
                    if i > 0 {
                        s.push(',');
                    }
                    s.push_str(&format!("\"{}\"", c.to_hex()));
                }
                s.push_str("]}");
                s
            }
        }
    }

    pub fn clear_selection_pixels(&mut self) {
        // No selection → no-op (clearing "the selection" must not wipe the whole layer).
        if self.doc.selection.is_none() || !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let clip = self.selection_clip();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::clear_region(buf, sel.as_ref(), clip);
        self.commit_edit(before);
    }

    pub fn apply_hsv_shift(&mut self) {
        let (dh, ds, dv) = self.settings.hsv;
        // Apply CONSUMES the pending adjustment: reset to identity before baking, on every path
        // (including the locked-layer no-op — the shell drops its draft unconditionally on commit).
        // The preview must die the instant the bake lands: with the setting left non-identity, a
        // display read between Apply and the shell's own identity reset composited the preview
        // over the already-baked pixels — the adjustment shown twice. The Levels/BC twins match.
        self.settings.hsv = (0.0, 0.0, 0.0);
        let frame = self.settings.hsv_frame;
        if dh != 0.0 || ds != 0.0 || dv != 0.0 {
            self.arm_repeat(RepeatOp::Hsv { dh, ds, dv, frame }); // ADR 0017
        }
        self.apply_hsv_with(dh, ds, dv, frame);
    }

    /// The parameterized bake behind `apply_hsv_shift` and `Repeat` (ADR 0017): applies the given
    /// shift to the live target — every layer of the active frame in `frame` scope (ignoring the
    /// selection, like flip_frame/rotate_frame/map_frame), else the active layer selection-clipped.
    /// One undo step.
    fn apply_hsv_with(&mut self, dh: f32, ds: f32, dv: f32, frame: bool) {
        if frame {
            self.edit_doc("hsv_frame", |s| {
                for l in &mut s.doc.active_frame_mut().layers {
                    tool::hsv_shift_region(&mut l.pixels, None, dh, ds, dv);
                }
            });
            return;
        }
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::hsv_shift_region(buf, sel.as_ref(), dh, ds, dv);
        self.commit_edit(before);
    }

    /// Live HSV preview: while the HSV tool is active with a non-zero shift pending, the display
    /// composites a clone of the active frame with the shift applied per the scope — the active
    /// layer (selection-clipped, or whole with no selection), or every layer in "Frame" scope.
    /// The document itself is untouched until `ApplyHsvShift` commits.
    fn hsv_preview_frame(&self) -> Option<Frame> {
        if self.tool != ToolKind::HsvShift {
            return None;
        }
        let (dh, ds, dv) = self.settings.hsv;
        if dh == 0.0 && ds == 0.0 && dv == 0.0 {
            return None;
        }
        let mut frame = self.doc.active_frame().clone();
        if self.settings.hsv_frame {
            for l in &mut frame.layers {
                tool::hsv_shift_region(&mut l.pixels, None, dh, ds, dv);
            }
        } else {
            if !self.active_editable() {
                return None;
            }
            let li = frame.active_layer;
            let sel = self.selection_clone();
            tool::hsv_shift_region(&mut frame.layers[li].pixels, sel.as_ref(), dh, ds, dv);
        }
        Some(frame)
    }

    /// Bake the pending Brightness/Contrast adjustment (`settings.bc`) into the document — the
    /// active layer (selection-clipped), or every layer of the active frame in "Frame" scope
    /// (ignoring the selection, like `apply_hsv_shift`). One undo step.
    pub fn apply_brightness_contrast(&mut self) {
        let (db, cf) = self.settings.bc;
        // Apply consumes the pending adjustment (see apply_hsv_shift for the doubled-display why).
        self.settings.bc = (0, 1.0);
        let frame = self.settings.bc_frame;
        if db != 0 || cf != 1.0 {
            self.arm_repeat(RepeatOp::Bc { db, cf, frame }); // ADR 0017
        }
        self.apply_bc_with(db, cf, frame);
    }

    /// The parameterized bake behind `apply_brightness_contrast` and `Repeat` (ADR 0017).
    fn apply_bc_with(&mut self, db: i32, cf: f32, frame: bool) {
        if frame {
            self.edit_doc("bc_frame", |s| {
                for l in &mut s.doc.active_frame_mut().layers {
                    tool::map_region(&mut l.pixels, None, |c| crate::color::brightness_contrast(c, db, cf));
                }
            });
            return;
        }
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::map_region(buf, sel.as_ref(), |c| crate::color::brightness_contrast(c, db, cf));
        self.commit_edit(before);
    }

    /// Live Brightness/Contrast preview (the HSV preview's twin): while the tool is active with a
    /// non-identity adjustment pending, the display composites a clone of the active frame with it
    /// applied per the scope. The document is untouched until `ApplyBrightnessContrast` commits.
    fn bc_preview_frame(&self) -> Option<Frame> {
        if self.tool != ToolKind::BrightnessContrast {
            return None;
        }
        let (db, cf) = self.settings.bc;
        if db == 0 && cf == 1.0 {
            return None;
        }
        let mut frame = self.doc.active_frame().clone();
        if self.settings.bc_frame {
            for l in &mut frame.layers {
                tool::map_region(&mut l.pixels, None, |c| crate::color::brightness_contrast(c, db, cf));
            }
        } else {
            if !self.active_editable() {
                return None;
            }
            let li = frame.active_layer;
            let sel = self.selection_clone();
            tool::map_region(&mut frame.layers[li].pixels, sel.as_ref(), |c| {
                crate::color::brightness_contrast(c, db, cf)
            });
        }
        Some(frame)
    }

    /// Bake the pending Levels adjustment (`settings.levels`) into the document — the active
    /// layer (selection-clipped), or every layer of the active frame in "Frame" scope (ignoring
    /// the selection, like `apply_hsv_shift`). One undo step. The (lo, γ‰, hi) triple is
    /// sanitized by `color::levels_lut`; the table is built once and shared across layers.
    pub fn apply_levels(&mut self) {
        let (lo, g, hi) = self.settings.levels;
        // Apply consumes the pending adjustment (see apply_hsv_shift for the doubled-display why).
        self.settings.levels = (0, 1000, 255);
        let frame = self.settings.levels_frame;
        if lo != 0 || g != 1000 || hi != 255 {
            self.arm_repeat(RepeatOp::Levels { lo, g, hi, frame }); // ADR 0017
        }
        self.apply_levels_with(lo, g, hi, frame);
    }

    /// The parameterized bake behind `apply_levels` and `Repeat` (ADR 0017). The (lo, γ‰, hi)
    /// triple is sanitized by `color::levels_lut`; the table is built once and shared across layers.
    fn apply_levels_with(&mut self, lo: u8, g: i32, hi: u8, frame: bool) {
        let lut = crate::color::levels_lut(lo, g, hi);
        if frame {
            self.edit_doc("levels_frame", |s| {
                for l in &mut s.doc.active_frame_mut().layers {
                    tool::map_region(&mut l.pixels, None, |c| crate::color::apply_levels_lut(c, &lut));
                }
            });
            return;
        }
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::map_region(buf, sel.as_ref(), |c| crate::color::apply_levels_lut(c, &lut));
        self.commit_edit(before);
    }

    /// Live Levels preview (the HSV/BC previews' triplet sibling): while the tool is active with
    /// a non-identity adjustment pending, the display composites a clone of the active frame with
    /// it applied per the scope. The document is untouched until `ApplyLevels` commits.
    fn levels_preview_frame(&self) -> Option<Frame> {
        if self.tool != ToolKind::Levels {
            return None;
        }
        let (lo, g, hi) = self.settings.levels;
        if lo == 0 && g == 1000 && hi == 255 {
            return None;
        }
        let lut = crate::color::levels_lut(lo, g, hi);
        let mut frame = self.doc.active_frame().clone();
        if self.settings.levels_frame {
            for l in &mut frame.layers {
                tool::map_region(&mut l.pixels, None, |c| crate::color::apply_levels_lut(c, &lut));
            }
        } else {
            if !self.active_editable() {
                return None;
            }
            let li = frame.active_layer;
            let sel = self.selection_clone();
            tool::map_region(&mut frame.layers[li].pixels, sel.as_ref(), |c| {
                crate::color::apply_levels_lut(c, &lut)
            });
        }
        Some(frame)
    }

    pub fn map_active(&mut self, f: impl Fn(Rgba8) -> Rgba8) {
        if !self.active_writable() {
            return;
        }
        let before = self.begin_edit();
        let sel = self.selection_clone();
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        tool::map_region(buf, sel.as_ref(), f);
        self.commit_edit(before);
    }

    /// Apply a per-pixel color transform to every layer of the ACTIVE frame (the Invert tool's
    /// "Frame" scope), ignoring the selection — frame mode acts on everything, like
    /// `flip_frame`/`rotate_frame`. One undo step.
    pub fn map_frame(&mut self, f: impl Fn(Rgba8) -> Rgba8) {
        self.edit_doc("map_frame", |s| {
            for l in &mut s.doc.active_frame_mut().layers {
                tool::map_region(&mut l.pixels, None, &f);
            }
        });
    }

    // ---- Replace color + Outline (the 2026-09-04 riders of ADR 0026; docs/symmetry/DESIGN.md) ----

    /// Recolor every pixel within `tolerance` of `from` (the Bucket metric: max channel delta over
    /// straight RGBA) to `to`, over the active layer, every editable layer of the active frame,
    /// or every editable layer of every frame. The selection clips every scope; hidden and
    /// locked layers are never written. One undo step whatever the scope; nothing is recorded
    /// when no pixel matches (the empty-edit rule). Transparent is allowed on both sides: a
    /// transparent `from` fills the empty pixels, a transparent `to` erases a color. Arms Repeat.
    pub fn replace_color(&mut self, from: Rgba8, to: Rgba8, scope: ReplaceScope, tolerance: u8) {
        self.arm_repeat(RepeatOp::ReplaceColor { from, to, scope, tolerance });
        if from == to {
            return;
        }
        // A paint-class write: the canvas window only, never the parked gutter (SPEC §8, §15).
        let clip = self.paint_clip();
        let editable = |l: &crate::document::Layer| l.visible && !l.locked && l.live.is_none();
        let sel = self.selection_clone();
        let matches = |l: &crate::document::Layer| {
            editable(l) && tool::replace_region_matches(&l.pixels, sel.as_ref(), clip, from, to, tolerance)
        };
        match scope {
            ReplaceScope::Layer => {
                if !self.active_writable() {
                    return;
                }
                let before = self.begin_edit();
                let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                tool::replace_region(buf, sel.as_ref(), clip, from, to, tolerance);
                self.commit_edit(before);
            }
            ReplaceScope::Frame => {
                if !self.doc.active_frame().layers.iter().any(matches) {
                    return; // the empty-edit rule: nothing to change, nothing recorded
                }
                self.edit_frame(|s| {
                    for l in &mut s.doc.active_frame_mut().layers {
                        if editable(l) {
                            tool::replace_region(&mut l.pixels, sel.as_ref(), clip, from, to, tolerance);
                        }
                    }
                });
            }
            ReplaceScope::All => {
                if !self.doc.frames.iter().flat_map(|fr| fr.layers.iter()).any(matches) {
                    return;
                }
                self.edit_doc("replace_color", |s| {
                    for fr in &mut s.doc.frames {
                        for l in &mut fr.layers {
                            if editable(l) {
                                tool::replace_region(&mut l.pixels, sel.as_ref(), clip, from, to, tolerance);
                            }
                        }
                    }
                });
            }
        }
    }

    /// Palettize (ADR 0061): snap the artwork's colors to palette `index` of the document, over
    /// the active layer, every editable layer of the active frame, or every editable layer of
    /// every frame. Each pixel keeps its own alpha and takes the RGB of its nearest palette
    /// color (OKLab distance); with `dither`, a color between two entries becomes a 4×4 Bayer
    /// mix of them. The selection clips every scope; hidden and locked layers are never written;
    /// fully transparent pixels are left alone. One undo step whatever the scope, nothing
    /// recorded when no pixel changes. A missing palette, or one with no usable color, is a
    /// no-op. Arms Repeat with the palette's colors frozen.
    pub fn palettize(&mut self, index: usize, scope: ReplaceScope, dither: bool) {
        let colors: Arc<[Rgba8]> = match self.doc.palettes.get(index) {
            Some(p) => p.colors.as_slice().into(),
            None => return,
        };
        self.palettize_with(colors, scope, dither);
    }

    /// The parameterized run behind `palettize` and `Repeat`.
    fn palettize_with(&mut self, colors: Arc<[Rgba8]>, scope: ReplaceScope, dither: bool) {
        let mut pz = match tool::Palettizer::new(&colors, dither, self.doc.origin()) {
            Some(pz) => pz,
            None => return,
        };
        self.arm_repeat(RepeatOp::Palettize { colors, scope, dither });
        // A paint-class write: the canvas window only, never the parked gutter.
        let clip = self.paint_clip();
        let editable = |l: &crate::document::Layer| l.visible && !l.locked && l.live.is_none();
        let sel = self.selection_clone();
        match scope {
            ReplaceScope::Layer => {
                if !self.active_writable() {
                    return;
                }
                let before = self.begin_edit();
                let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
                tool::palettize_region(buf, sel.as_ref(), clip, &mut pz);
                self.commit_edit(before);
            }
            ReplaceScope::Frame => {
                let any = self
                    .doc
                    .active_frame()
                    .layers
                    .iter()
                    .any(|l| editable(l) && tool::palettize_region_matches(&l.pixels, sel.as_ref(), clip, &mut pz));
                if !any {
                    return; // the empty-edit rule: nothing to change, nothing recorded
                }
                self.edit_frame(|s| {
                    for l in &mut s.doc.active_frame_mut().layers {
                        if editable(l) {
                            tool::palettize_region(&mut l.pixels, sel.as_ref(), clip, &mut pz);
                        }
                    }
                });
            }
            ReplaceScope::All => {
                let any = self
                    .doc
                    .frames
                    .iter()
                    .flat_map(|fr| fr.layers.iter())
                    .any(|l| editable(l) && tool::palettize_region_matches(&l.pixels, sel.as_ref(), clip, &mut pz));
                if !any {
                    return;
                }
                self.edit_doc("palettize", |s| {
                    for fr in &mut s.doc.frames {
                        for l in &mut fr.layers {
                            if editable(l) {
                                tool::palettize_region(&mut l.pixels, sel.as_ref(), clip, &mut pz);
                            }
                        }
                    }
                });
            }
        }
    }

    /// Draw a `width`-pixel ring around the opaque pixels of the active layer (∩ the selection,
    /// when one exists) in `color`: **outside** = the dilation minus the content, **inside** = the
    /// content minus its erosion; `square` = the 8-neighborhood (square corners), else the
    /// 4-neighborhood (round corners). Pixels beyond the canvas count as empty, so an outside
    /// ring is clipped at the canvas edge and an inside ring follows it. The ring is a plain
    /// Replace write clipped by the selection and the canvas — never pattern-gated, never
    /// mirrored. One undo step; a locked or hidden layer is a no-op. Arms Repeat.
    ///
    /// `all_layers` (2026-11-28) changes what is READ, never what is written: the content is
    /// then the union of the opaque pixels of every visible layer of the active frame (a pixel
    /// counts when its stored alpha is above zero; layer opacity and blend mode play no part,
    /// hidden layers are skipped, locked ones are read), and the ring still lands on the active
    /// layer alone. This is the Bucket's "All layers" meaning, not the write-every-layer Frame
    /// scope of the Eraser or the adjustments. An outside ring is then empty on every visible
    /// layer, so nothing covers it and it overwrites nothing; an inside ring lies under whatever
    /// the layers above the active one draw there.
    pub fn outline(&mut self, color: Rgba8, inside: bool, square: bool, width: u8, all_layers: bool) {
        self.arm_repeat(RepeatOp::Outline { color, inside, square, width, all_layers });
        if !self.active_writable() {
            return;
        }
        let width = width.clamp(1, 64) as i32;
        let clip = self.paint_clip();
        let wrap = self.settings.edge_wrap;
        let sel = self.selection_clone();
        let before = self.begin_edit();
        let (w, h) = (clip.w as i32, clip.h as i32);
        let idx = |x: i32, y: i32| ((y - clip.y) * w + (x - clip.x)) as usize;
        let inside_clip = |x: i32, y: i32| x >= clip.x && y >= clip.y && x < clip.right() && y < clip.bottom();
        let mut mask = vec![false; (w * h) as usize];
        {
            let frame = self.doc.active_frame();
            let active = frame.active_layer;
            for (i, layer) in frame.layers.iter().enumerate() {
                let read = if all_layers { layer.visible } else { i == active };
                if !read {
                    continue;
                }
                for y in clip.y..clip.bottom() {
                    for x in clip.x..clip.right() {
                        if sel.as_ref().is_none_or(|m| m.get(x, y)) && layer.pixels.get(x, y).a > 0 {
                            mask[idx(x, y)] = true;
                        }
                    }
                }
            }
        }
        // One morphological step: dilate (any neighbor ON) or erode (every neighbor ON, with
        // off-canvas neighbors counting as OFF).
        let step = |src: &[bool], dilate: bool| -> Vec<bool> {
            let mut out = vec![false; src.len()];
            // Under Wrap (ADR 0057) the neighbor past a wrapping edge is the pixel at the
            // opposite edge, so the ring continues across the seam.
            let at = |x: i32, y: i32| {
                let (x, y) = wrap.fold(clip, x, y);
                inside_clip(x, y) && src[idx(x, y)]
            };
            for y in clip.y..clip.bottom() {
                for x in clip.x..clip.right() {
                    let mut n = [
                        at(x - 1, y),
                        at(x + 1, y),
                        at(x, y - 1),
                        at(x, y + 1),
                        at(x - 1, y - 1),
                        at(x + 1, y - 1),
                        at(x - 1, y + 1),
                        at(x + 1, y + 1),
                    ];
                    if !square {
                        n[4] = !dilate; // the diagonals are neutral for the 4-neighborhood
                        n[5] = !dilate;
                        n[6] = !dilate;
                        n[7] = !dilate;
                    }
                    let me = src[idx(x, y)];
                    out[idx(x, y)] = if dilate { me || n.iter().any(|&b| b) } else { me && n.iter().all(|&b| b) };
                }
            }
            out
        };
        let mut grown = mask.clone();
        for _ in 0..width {
            grown = step(&grown, !inside);
        }
        let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
        for y in clip.y..clip.bottom() {
            for x in clip.x..clip.right() {
                let i = idx(x, y);
                let ring = if inside { mask[i] && !grown[i] } else { grown[i] && !mask[i] };
                if ring {
                    tool::plot(buf, sel.as_ref(), None, clip, x, y, color, PaintMode::Replace);
                }
            }
        }
        self.commit_edit(before);
    }

    // ---- frame & layer ops ----

    pub fn add_frame(&mut self) {
        if self.doc.frames.len() >= crate::document::MAX_FRAMES {
            return;
        }
        self.edit_doc("add_frame", |s| {
            let id = s.doc.new_frame_id();
            let layers = vec![s.doc.new_layer("Layer 1")];
            let dur = crate::document::DEFAULT_DURATION_US;
            s.doc.frames.push(Frame { id, duration_us: dur, layers, active_layer: 0, hidden: false });
            s.doc.active_frame = s.doc.frames.len() - 1;
        });
        self.clear_move_group(); // a new frame is active; the group does not follow
    }

    pub fn duplicate_frame(&mut self, i: usize) {
        if self.doc.frames.len() >= crate::document::MAX_FRAMES || i >= self.doc.frames.len() {
            return;
        }
        self.edit_doc("duplicate_frame", |s| {
            let mut copy = s.doc.frames[i].clone();
            copy.id = s.doc.new_frame_id();
            for l in &mut copy.layers {
                l.id = s.doc.layer_ids.alloc();
            }
            s.doc.frames.insert(i + 1, copy);
            s.doc.active_frame = i + 1;
        });
        self.clear_move_group();
    }

    /// Insert a fresh blank frame at index `at` (clamped to the end), making it active. Used by the
    /// frame menu's "Add new frame here" (caller passes `i + 1` to insert just right of frame `i`).
    pub fn add_frame_at(&mut self, at: usize) {
        if self.doc.frames.len() >= crate::document::MAX_FRAMES {
            return;
        }
        let at = at.min(self.doc.frames.len());
        self.edit_doc("add_frame", |s| {
            let id = s.doc.new_frame_id();
            let layers = vec![s.doc.new_layer("Layer 1")];
            let dur = crate::document::DEFAULT_DURATION_US;
            s.doc.frames.insert(at, Frame { id, duration_us: dur, layers, active_layer: 0, hidden: false });
            s.doc.active_frame = at;
        });
        self.clear_move_group();
    }

    pub fn remove_frame(&mut self, i: usize) {
        if self.doc.frames.len() <= 1 || i >= self.doc.frames.len() {
            return;
        }
        // A roll always keeps one frame that is not hidden (ADR 0082).
        if !self.doc.frames[i].hidden && self.doc.shown_frames() == 1 {
            self.refuse("RemoveFrame: cannot delete the only frame that is not hidden");
            return;
        }
        let before = self.doc.active_frame().id;
        self.edit_doc("remove_frame", |s| {
            s.doc.frames.remove(i);
            // Keep the SAME frame active by identity, not by index (ADR 0013): removing a frame
            // below the active one used to slide the active target onto its neighbor [G-35].
            s.doc.active_frame = match s.doc.frames.iter().position(|f| f.id == before) {
                Some(k) => k,
                None => s.doc.active_frame.min(s.doc.frames.len() - 1),
            };
        });
        if self.doc.active_frame().id != before {
            self.clear_move_group(); // the active frame itself was the one removed
        }
    }

    pub fn reorder_frame(&mut self, from: usize, to: usize) {
        let n = self.doc.frames.len();
        if from >= n || to >= n || from == to {
            return;
        }
        let before = self.doc.active_frame().id;
        self.edit_doc("reorder_frame", |s| {
            let f = s.doc.frames.remove(from);
            s.doc.frames.insert(to, f);
            // Reordering is not activation (ADR 0013): the same frame stays active wherever it
            // landed, so moving the active frame follows it and moving another leaves it be [G-31].
            s.doc.active_frame = s.doc.frames.iter().position(|f| f.id == before).unwrap_or(to);
        });
    }

    pub fn set_active_frame(&mut self, i: usize) {
        if i < self.doc.frames.len() && i != self.doc.active_frame {
            self.doc.active_frame = i;
            self.clear_move_group(); // the Move group is transient: it does not cross frames
        }
    }

    pub fn set_frame_duration(&mut self, i: usize, us: u32) {
        if i < self.doc.frames.len() {
            self.edit_doc("set_duration", |s| {
                s.doc.frames[i].duration_us = Document::clamp_duration(us);
            });
        }
    }

    pub fn set_all_durations(&mut self, us: u32) {
        self.edit_doc("set_all_durations", |s| {
            let d = Document::clamp_duration(us);
            for f in &mut s.doc.frames {
                f.duration_us = d;
            }
        });
    }

    pub fn set_loop_mode(&mut self, m: LoopMode) {
        self.doc.anim.loop_mode = m;
    }

    pub fn add_layer(&mut self) {
        if self.doc.active_frame().layers.len() >= crate::document::MAX_LAYERS {
            self.refuse_layer_cap("AddLayer");
            return;
        }
        let name = format!("Layer {}", self.doc.active_frame().layers.len() + 1);
        let layer = self.doc.new_layer(name);
        self.edit_frame(|s| {
            s.doc.active_frame_mut().layers.push(layer);
            let n = s.doc.active_frame().layers.len();
            s.doc.active_frame_mut().active_layer = n - 1;
        });
        self.clear_move_group(); // focus moved to a new layer; creation dissolves the group
    }

    /// Insert a fresh blank layer at index `at` (clamped) in the active frame, making it active. Used
    /// by the layer menu's "Add new layer here" (caller passes `i + 1` to insert just above layer `i`).
    pub fn add_layer_at(&mut self, at: usize) {
        let len = self.doc.active_frame().layers.len();
        if len >= crate::document::MAX_LAYERS {
            self.refuse_layer_cap("AddLayerAt");
            return;
        }
        let name = format!("Layer {}", len + 1);
        let layer = self.doc.new_layer(name);
        let at = at.min(len);
        self.edit_frame(|s| {
            s.doc.active_frame_mut().layers.insert(at, layer);
            s.doc.active_frame_mut().active_layer = at;
        });
        self.clear_move_group();
    }

    pub fn remove_layer(&mut self, i: usize) {
        if self.doc.active_frame().layers.len() <= 1 || i >= self.doc.active_frame().layers.len() {
            return;
        }
        let before = self.doc.active_frame().layers[self.doc.active_frame().active_layer].id;
        self.edit_frame(|s| {
            s.doc.active_frame_mut().layers.remove(i);
            // The same layer stays active by identity (ADR 0013): removing a layer below the
            // active one no longer slides the active target [G-35]. The Move group is held by id,
            // so it needs no repair here.
            let n = s.doc.active_frame().layers.len();
            let a = match s.doc.active_frame().layers.iter().position(|l| l.id == before) {
                Some(k) => k,
                None => s.doc.active_frame().active_layer.min(n - 1),
            };
            s.doc.active_frame_mut().active_layer = a;
        });
    }

    pub fn duplicate_layer(&mut self, i: usize) {
        if i >= self.doc.active_frame().layers.len() {
            return;
        }
        if self.doc.active_frame().layers.len() >= crate::document::MAX_LAYERS {
            self.refuse_layer_cap("DuplicateLayer");
            return;
        }
        let new_id = self.doc.layer_ids.alloc();
        self.edit_frame(|s| {
            let mut copy = s.doc.active_frame().layers[i].clone();
            copy.id = new_id;
            copy.name = format!("{} copy", copy.name);
            s.doc.active_frame_mut().layers.insert(i + 1, copy);
            s.doc.active_frame_mut().active_layer = i + 1;
        });
        self.clear_move_group();
    }

    /// Merge layer `i` down onto the layer below it: composite `i`'s pixels — with its opacity
    /// AND blend mode, via the compositor's own `color::composite` — over layer `i-1`'s pixels,
    /// then remove layer `i`. The source's blend is baked into the result (Photoshop-style); the
    /// merged layer keeps the below layer's identity and settings (name, opacity, visibility,
    /// lock, blend). An invisible or zero-opacity source contributes nothing (the compositor
    /// would have shown none of it), so the merge degenerates to a plain remove. One undo step.
    /// No-op on the bottom layer, an out-of-range index, or a locked layer below (its pixels are
    /// protected, like painting).
    pub fn merge_down(&mut self, i: usize) {
        let layers = &self.doc.active_frame().layers;
        if i == 0 || i >= layers.len() || layers[i - 1].locked {
            return;
        }
        self.edit_frame(|s| {
            let f = s.doc.active_frame_mut();
            let src = f.layers.remove(i);
            // A merge makes pixels (ADR 0064): both layers' Effects are painted in first, so
            // the result looks as the pair did and carries no Effect.
            f.layers[i - 1].bake_effects();
            if src.visible && src.opacity > 0 {
                let src_px = src.shown();
                let dst = &mut f.layers[i - 1].pixels;
                src_px.for_each_opaque(|x, y, p| {
                    let d = dst.get(x, y);
                    dst.set(x, y, crate::color::composite(src.blend, p, d, src.opacity));
                });
            }
            f.active_layer = i - 1;
        });
        self.clear_move_group();
    }

    pub fn reorder_layer(&mut self, from: usize, to: usize) {
        let n = self.doc.active_frame().layers.len();
        if from >= n || to >= n || from == to {
            return;
        }
        let before = self.doc.active_frame().layers[self.doc.active_frame().active_layer].id;
        self.edit_frame(|s| {
            let l = s.doc.active_frame_mut().layers.remove(from);
            s.doc.active_frame_mut().layers.insert(to, l);
            // Reordering is not activation (ADR 0013): arranging from a retargeted sheet cannot
            // steal the drawing target [G-34].
            let a = s.doc.active_frame().layers.iter().position(|l| l.id == before).unwrap_or(to);
            s.doc.active_frame_mut().active_layer = a;
        });
    }

    pub fn set_active_layer(&mut self, i: usize) {
        if i < self.doc.active_frame().layers.len() {
            self.doc.active_frame_mut().active_layer = i;
            self.clear_move_group(); // explicit activation dissolves any group
        }
    }

    /// Select a set of layers to move together as one (SPEC §15). The first becomes active.
    pub fn set_active_layers(&mut self, idxs: &[usize]) {
        let n = self.doc.active_frame().layers.len();
        let mut v: Vec<usize> = idxs.iter().copied().filter(|&i| i < n).collect();
        v.dedup();
        if v.is_empty() {
            v.push(self.doc.active_frame().active_layer.min(n - 1));
        }
        self.doc.active_frame_mut().active_layer = v[0];
        let ids: Vec<u32> = v.iter().map(|&i| self.doc.active_frame().layers[i].id).collect();
        self.move_group = ids;
    }

    /// Set the Move group (layers that translate together) WITHOUT changing which layer is
    /// active, so the active layer stays put while grouped. An EMPTY set now means "no group"
    /// rather than "the active layer" (ADR 0013) — that is what makes a one-member group a
    /// real, distinguishable state [G-33]. Indices in, ids stored: the DSL surface is unchanged.
    pub fn set_move_group(&mut self, idxs: &[usize]) {
        let n = self.doc.active_frame().layers.len();
        let mut v: Vec<usize> = idxs.iter().copied().filter(|&i| i < n).collect();
        v.sort_unstable();
        v.dedup();
        let ids: Vec<u32> = v.iter().map(|&i| self.doc.active_frame().layers[i].id).collect();
        self.move_group = ids;
    }

    // ---- Move group (ADR 0013) ----
    // `move_group` holds layer IDS in the active frame, so reorder and remove cannot make it
    // stale the way index membership did. Empty means "no group": Move and nudge fall back to
    // the active layer, which is what makes a one-member group a real, distinguishable state
    // [G-33]. It is transient - cleared whenever the active frame, the active layer, or the
    // document changes - so the index-remapping helpers this replaced are no longer needed, and
    // undo/redo need no separate repair pass (ids that vanish simply stop resolving).

    /// Drop the Move group entirely. Used by every operation that hands focus to a different
    /// layer (add/duplicate/merge), changes the active frame, or swaps the document.
    fn clear_move_group(&mut self) {
        self.move_group.clear();
    }

    /// Resolve the Move group to layer indices in the active frame, in stack order. Ids the
    /// frame no longer has are dropped on the way through.
    pub(crate) fn move_group_indices(&self) -> Vec<usize> {
        let f = self.doc.active_frame();
        f.layers
            .iter()
            .enumerate()
            .filter(|(_, l)| self.move_group.contains(&l.id))
            .map(|(i, _)| i)
            .collect()
    }

    /// Union of the opaque bounding boxes of the given layers (in the active frame), or `None` if
    /// they are all empty.
    fn union_opaque_bounds(&self, layers: &[usize]) -> Option<crate::geom::IRect> {
        let f = self.doc.active_frame();
        let mut acc: Option<crate::geom::IRect> = None;
        for &li in layers {
            if li < f.layers.len() {
                if let Some(b) = f.layers[li].pixels.opaque_bounds() {
                    acc = Some(match acc {
                        Some(a) => union_irect(a, b),
                        None => b,
                    });
                }
            }
        }
        acc
    }

    /// Clamp a translation so a bounding box `bbox` (storage coords) stays fully inside the canvas
    /// window — Protect-pixels never pushes opaque content off the canvas into the gutter. Per
    /// axis: content that fits the canvas is clamped to it (content already overhanging one edge is
    /// pulled back on); content WIDER/TALLER than the canvas on an axis (it overhangs both edges,
    /// e.g. after pasting into the overscan gutter) can't be protected by any move, so that axis
    /// holds still. The plain `i32::clamp` panicked there (`min > max`) and, with the release
    /// `panic = "abort"`, crashed the app.
    fn clamp_move_to_canvas(&self, bbox: crate::geom::IRect, dx: i32, dy: i32) -> (i32, i32) {
        let cr = self.doc.canvas_rect();
        (
            clamp_or_hold(dx, cr.x - bbox.x, cr.right() - bbox.right()),
            clamp_or_hold(dy, cr.y - bbox.y, cr.bottom() - bbox.bottom()),
        )
    }

    /// Translate the content of all selected layers by (dx,dy), together, as one undoable
    /// frame edit (SPEC §15 "move multiple layers as one").
    pub fn nudge_layers(&mut self, dx: i32, dy: i32) {
        let mut idxs = self.move_group_indices();
        if idxs.is_empty() {
            idxs.push(self.doc.active_frame().active_layer); // no group: nudge the active layer
        }
        let layers: Vec<usize> = idxs
            .into_iter()
            .filter(|&i| i < self.doc.active_frame().layers.len() && !self.doc.active_frame().layers[i].locked)
            .collect();
        if layers.is_empty() {
            return;
        }
        // Protect pixels: never push opaque content off-canvas (clamp the requested delta).
        let (dx, dy) = if self.settings.protect_pixels {
            match self.union_opaque_bounds(&layers) {
                Some(bb) => self.clamp_move_to_canvas(bb, dx, dy),
                None => (dx, dy),
            }
        } else {
            (dx, dy)
        };
        if dx == 0 && dy == 0 {
            return;
        }
        let wrap = self.move_wrap();
        let (st, refusals) = (self.doc.storage(), self.mem_refusals);
        let cut = layers.iter().any(|&li| {
            let l = &self.doc.active_frame().layers[li];
            l.live.is_none() && canvas::leaves(&l.pixels, st, wrap, |x, y| (x + dx as f32, y + dy as f32))
        });
        self.edit_frame(|s| {
            let cr = s.doc.canvas_rect();
            for &li in &layers {
                crate::fx::translate(&mut s.doc.active_frame_mut().layers[li].effects, dx, dy); // ADR 0064
                // A Live layer moves by its settings (see `move_draft_paint`).
                if s.doc.active_frame_mut().layers[li].move_live(dx, dy, cr) {
                    continue;
                }
                let src = s.doc.active_frame().layers[li].pixels.clone();
                let wrap = if s.doc.active_frame().layers[li].live.is_some() { EdgeWrap::OFF } else { wrap };
                let buf = &mut s.doc.active_frame_mut().layers[li].pixels;
                buf.clear();
                if wrap.any() {
                    buf.blit_wrapped(&src, dx, dy, cr, wrap);
                } else {
                    *buf = src.shifted(buf.width(), buf.height(), dx, dy);
                }
            }
        });
        self.note_art_cut(cut, refusals);
    }
    /// Move the selected pixels by (dx,dy) as one undoable edit (the arrow-key equivalent of a Move
    /// drag); the selection mask moves with them. No-op without an editable selection.
    pub fn nudge_selection(&mut self, dx: i32, dy: i32) {
        if (dx == 0 && dy == 0) || !self.active_writable() {
            return;
        }
        let sel = match self.selection_clone() {
            Some(s) => s,
            None => return,
        };
        let bb = match sel.bounds() {
            Some(b) => b,
            None => return,
        };
        let wrap = self.move_wrap();
        let cr = self.doc.canvas_rect();
        let (st, refusals) = (self.doc.storage(), self.mem_refusals);
        let cut;
        let before = self.begin_edit();
        {
            let buf = &mut self.doc.active_frame_mut().active_layer_mut().pixels;
            let mut float = RgbaBuffer::new(bb.w, bb.h);
            for j in 0..bb.h as i32 {
                for i in 0..bb.w as i32 {
                    if sel.get(bb.x + i, bb.y + j) {
                        float.set(i, j, buf.get(bb.x + i, bb.y + j));
                        buf.set(bb.x + i, bb.y + j, Rgba8::TRANSPARENT);
                    }
                }
            }
            cut = canvas::leaves(&float, st, wrap, |x, y| (x + (bb.x + dx) as f32, y + (bb.y + dy) as f32));
            if wrap.any() {
                buf.blit_wrapped(&float, bb.x + dx, bb.y + dy, cr, wrap);
            } else {
                buf.blit_over(&float, Point::new(bb.x + dx, bb.y + dy));
            }
        }
        // Move the mask BEFORE committing so the pixel record captures the translated mask as its
        // "after": undo restores both the pixels and the mask to their pre-nudge positions, redo
        // re-applies both. (Assign directly — not via set_selection — so it isn't a separate step.
        // Fully off-canvas without wrap ⇒ the clipped mask is empty ⇒ None.)
        self.doc.selection =
            (if wrap.any() { sel.translated_wrapped(dx, dy, cr, wrap) } else { sel.translated(dx, dy) })
                .nonempty()
                .map(Arc::new);
        self.commit_edit(before);
        self.note_art_cut(cut, refusals);
    }

    /// Nudge whatever the Move tool would drag: the selected pixels if a selection exists, else the
    /// active layer / move-group.
    pub fn nudge_move(&mut self, dx: i32, dy: i32) {
        if self.doc.selection.as_ref().and_then(|s| s.bounds()).is_some() {
            self.nudge_selection(dx, dy);
        } else {
            self.nudge_layers(dx, dy);
        }
    }

    // ---- move draft (drag → relocate → commit, like the shape/paste drafts) ----
    //
    // The Move tool's draw→adjust→commit flow. Begin lifts the moved content (selected pixels, or
    // the move-group layers when there's no selection) into floating buffer(s); each MoveDraftMove
    // re-applies it from the pre-lift frame at the accumulated offset; the content lives in the
    // layer(s) the whole time (so a crash autosave recovers the in-progress move), washed soft cyan
    // to read as "pending". Commit records one undo step; cancel restores the pre-lift frame.

    /// Begin a move draft from the current selection (the selected pixels) or, with no selection,
    /// the move-group layers. No-op if a draft is already open, the active layer isn't editable,
    /// (selection case) the selection is empty, or (layer case) the group has no opaque pixels —
    /// moving nothing is a clean no-op. The shell calls this on the first drag movement.
    pub fn move_draft_begin(&mut self) {
        if self.move_draft.is_some() || !self.active_movable() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let fid = self.doc.frames[fi].id;
        let sel_before = self.doc.selection.clone();

        // Selection case: lift a COPY of the selected pixels (the document is NOT touched).
        if let Some(sel) = self.selection_clone() {
            if let Some(bb) = sel.bounds() {
                let lid = self.doc.frames[fi].active_layer().id;
                let src = &self.doc.frames[fi].active_layer().pixels;
                let mut floating = RgbaBuffer::new(bb.w, bb.h);
                for j in 0..bb.h as i32 {
                    for i in 0..bb.w as i32 {
                        if sel.get(bb.x + i, bb.y + j) {
                            floating.set(i, j, src.get(bb.x + i, bb.y + j));
                        }
                    }
                }
                self.move_draft = Some(MoveDraft {
                    fid,
                    sel_before,
                    floats: vec![MoveFloat { lid, pixels: floating, anchor: Point::new(bb.x, bb.y) }],
                    is_selection: true,
                    bbox: Some(bb),
                    offset: Point::new(0, 0),
                    frame_scope: false,
                });
                return;
            }
        }

        // Layer case (no selection): copy the editable move-group (or the active layer).
        let editable = |li: usize, f: &crate::document::Frame| {
            li < f.layers.len() && f.layers[li].visible && !f.layers[li].locked
        };
        let mut idxs: Vec<usize> =
            self.move_group_indices().into_iter().filter(|&li| editable(li, &self.doc.frames[fi])).collect();
        idxs.sort_unstable();
        idxs.dedup();
        if idxs.is_empty() {
            let al = self.doc.frames[fi].active_layer;
            if editable(al, &self.doc.frames[fi]) {
                idxs.push(al);
            }
        }
        if idxs.is_empty() {
            return;
        }
        let floats: Vec<MoveFloat> = idxs
            .iter()
            .map(|&li| MoveFloat {
                lid: self.doc.frames[fi].layers[li].id,
                pixels: self.doc.frames[fi].layers[li].pixels.clone(),
                anchor: Point::new(0, 0),
            })
            .collect();
        let bbox = floats.iter().fold(None, |acc, f| match (acc, f.pixels.opaque_bounds()) {
            (Some(a), Some(b)) => Some(union_irect(a, b)),
            (a, b) => a.or(b),
        });
        if bbox.is_none() {
            // Nothing opaque to move → refuse the draft. A bbox-less draft is invisible to the
            // shell (`move_draft_rect` → None → no Commit/Cancel UI) yet blocks every later
            // `move_draft_begin`, wedging the Move tool until the session is replaced.
            return;
        }
        self.move_draft = Some(MoveDraft { fid, sel_before, floats, is_selection: false, bbox, offset: Point::new(0, 0), frame_scope: false });
    }

    /// Begin a frame-scope move draft: the Move tool's "Frame" mode (ADR 0041). Lifts every
    /// UNLOCKED layer of the active frame, hidden ones included (so the frame is still aligned
    /// when they are shown again; the lock guards pixels, so locked layers stay put). With a
    /// selection, each of those layers gives up its selected pixels and the marquee follows, as in
    /// the one-layer selection move; without one, the layers move whole. The Move group is not
    /// consulted, and neither is the active layer's own editability. No-op if a draft is already
    /// open, every layer is locked, or (no selection) the unlocked layers hold no pixels.
    pub fn move_draft_begin_frame(&mut self) {
        if self.move_draft.is_some() {
            return;
        }
        self.settle_open_edits(); // the lift must not absorb untracked stroke pixels [fuzz FZ-1]
        let fi = self.doc.active_frame;
        let fid = self.doc.frames[fi].id;
        let sel_before = self.doc.selection.clone();
        let idxs: Vec<usize> =
            (0..self.doc.frames[fi].layers.len()).filter(|&li| !self.doc.frames[fi].layers[li].locked).collect();
        if idxs.is_empty() {
            return;
        }

        if let Some(sel) = self.selection_clone() {
            if let Some(bb) = sel.bounds() {
                // Cutting selected pixels out of a layer is painting: Live layers stay as they
                // are, and the artist is told (ADR 0064).
                let live = idxs.iter().filter(|&&li| self.doc.frames[fi].layers[li].live.is_some()).count();
                let idxs: Vec<usize> =
                    idxs.iter().copied().filter(|&li| self.doc.frames[fi].layers[li].live.is_none()).collect();
                self.note_live_skipped(live);
                if idxs.is_empty() {
                    return;
                }
                let floats: Vec<MoveFloat> = idxs
                    .iter()
                    .map(|&li| {
                        let l = &self.doc.frames[fi].layers[li];
                        let mut floating = RgbaBuffer::new(bb.w, bb.h);
                        for j in 0..bb.h as i32 {
                            for i in 0..bb.w as i32 {
                                if sel.get(bb.x + i, bb.y + j) {
                                    floating.set(i, j, l.pixels.get(bb.x + i, bb.y + j));
                                }
                            }
                        }
                        MoveFloat { lid: l.id, pixels: floating, anchor: Point::new(bb.x, bb.y) }
                    })
                    .collect();
                self.move_draft = Some(MoveDraft {
                    fid,
                    sel_before,
                    floats,
                    is_selection: true,
                    bbox: Some(bb),
                    offset: Point::new(0, 0),
                    frame_scope: true,
                });
                return;
            }
        }

        let floats: Vec<MoveFloat> = idxs
            .iter()
            .map(|&li| MoveFloat {
                lid: self.doc.frames[fi].layers[li].id,
                pixels: self.doc.frames[fi].layers[li].pixels.clone(),
                anchor: Point::new(0, 0),
            })
            .collect();
        let bbox = floats.iter().fold(None, |acc, f| match (acc, f.pixels.opaque_bounds()) {
            (Some(a), Some(b)) => Some(union_irect(a, b)),
            (a, b) => a.or(b),
        });
        if bbox.is_none() {
            return; // nothing to move: a bbox-less draft would wedge the tool (see move_draft_begin)
        }
        self.move_draft = Some(MoveDraft { fid, sel_before, floats, is_selection: false, bbox, offset: Point::new(0, 0), frame_scope: true });
    }

    /// Relocate the move draft by (dx, dy) — updates the offset only; the document is untouched
    /// (the move shows as a display-time preview). Honors Wrap (both kinds) and Protect (layer move
    /// only — pixel moves don't clamp, matching the immediate Move). No-op if no draft is open.
    pub fn move_draft_move(&mut self, dx: i32, dy: i32) {
        let (is_selection, mut off, bbox) = match &self.move_draft {
            Some(d) => (d.is_selection, Point::new(d.offset.x + dx, d.offset.y + dy), d.bbox),
            None => return,
        };
        if !is_selection && self.settings.protect_pixels {
            if let Some(bb) = bbox {
                let (cx, cy) = self.clamp_move_to_canvas(bb, off.x, off.y);
                off = Point::new(cx, cy);
            }
        }
        if let Some(d) = self.move_draft.as_mut() {
            d.offset = off;
        }
    }

    /// A clone of the active frame with the draft's lift+move applied, for the display preview — or
    /// `None` when no draft is open on the active frame. The document itself is never modified.
    fn move_draft_preview_frame(&self) -> Option<Frame> {
        let d = self.move_draft.as_ref()?;
        let fi = self.doc.active_frame;
        if self.doc.frames[fi].id != d.fid {
            return None;
        }
        let mut frame = self.doc.frames[fi].clone();
        move_draft_paint(d, &mut frame, self.move_wrap(), self.doc.canvas_rect());
        Some(frame)
    }

    /// Commit the move draft: materialize the relocation into the document as one undo step (carrying
    /// the selection transition). This is the ONLY path that makes the move permanent. A draft that
    /// changes neither the pixels nor the marquee commits nothing.
    pub fn move_draft_commit(&mut self) {
        self.move_draft_commit_with(self.move_wrap());
    }

    /// The commit behind `move_draft_commit` and `Repeat` (ADR 0042), under the given Wrap: the
    /// live setting for a commit, the recorded one for a repeat.
    fn move_draft_commit_with(&mut self, wrap: EdgeWrap) {
        let d = match self.move_draft.take() {
            Some(d) => d,
            None => return,
        };
        let fi = match self.doc.frame_index_by_id(d.fid) {
            Some(fi) => fi,
            None => return,
        };
        // Arm Repeat (ADR 0042). The record is the commit's parameters, not its diff, as for every
        // other op, with one exception: a draft that was never moved arms nothing, so a stray
        // tap-and-commit cannot replace a useful record with a move by (0,0).
        if d.offset != Point::new(0, 0) {
            self.arm_repeat(RepeatOp::Move { off: d.offset, frame_scope: d.frame_scope, wrap });
        }
        let cr = self.doc.canvas_rect();
        let before = self.doc.frames[fi].clone();
        let sel_at_entry = self.doc.selection.clone();
        let st = self.doc.storage();
        let cut = d.floats.iter().any(|f| {
            let live = self.doc.frames[fi].layers.iter().any(|l| l.id == f.lid && l.live.is_some());
            let at = if d.is_selection { f.anchor } else { Point::new(0, 0) };
            let (dx, dy) = ((at.x + d.offset.x) as f32, (at.y + d.offset.y) as f32);
            !live && canvas::leaves(&f.pixels, st, wrap, |x, y| (x + dx, y + dy))
        });
        let translated = move_draft_paint(&d, &mut self.doc.frames[fi], wrap, cr);
        if let Some(m) = translated {
            // The marquee moves with the committed pixels; fully off-canvas ⇒ empty ⇒ None.
            self.doc.selection = m.nonempty().map(Arc::new);
        }
        // Decide from CONTENT, not from `d.offset`. This used to early-return on a zero offset
        // ("nothing moved → no document change"), which is the same coordinate-proxy assumption
        // that produced FZ-4 in the layer-move commit: `move_draft_paint` wraps, so at offset zero
        // it still folds out-of-canvas pixels back into view once the canvas has shrunk. Painting
        // first and comparing afterwards makes the no-op case provable rather than assumed — and
        // the marquee is compared too, so a mask transition on its own is never left untracked.
        // [fuzz FZ-4]
        if self.doc.frames[fi].content_hash() == before.content_hash()
            && self.doc.selection == sel_at_entry
        {
            return; // provably nothing changed → no undo step
        }
        let after = self.doc.frames[fi].clone();
        let tag = Tag::new(Op::Move, format!("xy:{},{}", d.offset.x, d.offset.y));
        self.doc.record_frame_content(d.fid, before, after, d.sel_before, tag);
        self.note_art_cut(cut, self.mem_refusals);
    }

    /// Discard the move draft. The document was never touched while it was open, so this just drops
    /// the draft — no restore, no undo step. (Leaving the editor / a crash do the same implicitly.)
    pub fn move_draft_cancel(&mut self) {
        self.move_draft = None;
    }

    /// Discard every open transform draft — move, rotate, scale, and paste — as their Cancel verbs
    /// do. Used where the drafts' snapshots stop describing the document: a storage-geometry change
    /// (`exec`, fuzz FZ-7) and a newly loaded document.
    pub(super) fn cancel_transform_drafts(&mut self) {
        self.move_draft = None;
        self.rotate_draft = None;
        self.scale_draft = None;
        self.paste_draft = None;
        self.mask_draft = None;
        self.sprite_draft = None;
        self.curve_draft = None;
        // A Stroke Draft's coat is laid out over the old canvas rect (ADR 0046).
        self.coat_draft = None;
        self.coat_draft_steps.clear();
    }

    /// The move draft's bounding rect at its current offset (top-left + size), if one is open — for
    /// the shell to show Commit/Cancel and know a draft is active.
    pub fn move_draft_rect(&self) -> Option<IRect> {
        let d = self.move_draft.as_ref()?;
        let bb = d.bbox?;
        let o = self.doc.origin();
        Some(IRect::new(bb.x + d.offset.x - o.x, bb.y + d.offset.y - o.y, bb.w, bb.h))
    }

    pub fn set_layer_opacity(&mut self, i: usize, o: u8) {
        if i < self.doc.active_frame().layers.len() {
            self.edit_frame(|s| s.doc.active_frame_mut().layers[i].opacity = o);
        }
    }

    /// Set a layer's opacity WITHOUT recording an undo step — the live preview behind an
    /// opacity slider drag [G-30]. A drag used to push one absolute frame snapshot per tick,
    /// evicting the frame's whole 128-record history in a single gesture; the shell now previews
    /// through here and commits ONE `SetLayerOpacity` when the drag ends. Not journaled either
    /// (see JournalRecorder), matching the existing rule that draft fiddling is invisible and the
    /// commit is the visible tick.
    pub fn set_layer_opacity_preview(&mut self, i: usize, o: u8) {
        if i < self.doc.active_frame().layers.len() {
            self.doc.active_frame_mut().layers[i].opacity = o;
        }
    }
    pub fn set_layer_visible(&mut self, i: usize, v: bool) {
        if i < self.doc.active_frame().layers.len() {
            self.edit_frame(|s| s.doc.active_frame_mut().layers[i].visible = v);
        }
    }
    /// Set a layer's locked flag — one undo step, no-op change records nothing. The lock is
    /// persisted document state, and history records store absolute frame snapshots, so an
    /// UNtracked lock would be silently reverted by undoing any earlier record and never
    /// restored by redo. [fuzz FZ-3, docs/fuzzing/FINDINGS.md]
    pub fn set_layer_locked(&mut self, i: usize, v: bool) {
        let layers = &self.doc.active_frame().layers;
        if i >= layers.len() || layers[i].locked == v {
            return;
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[i].locked = v);
    }
    /// Set a layer's blend mode — one undo step. Re-selecting the current mode records nothing
    /// (the blend picker's apply-on-close commit would otherwise push a no-op step).
    pub fn set_layer_blend(&mut self, i: usize, b: BlendMode) {
        let layers = &self.doc.active_frame().layers;
        if i >= layers.len() || layers[i].blend == b {
            return;
        }
        self.edit_frame(|s| s.doc.active_frame_mut().layers[i].blend = b);
    }
    /// UI-preview-only direct mutation, no undo record: the blend picker previews live and
    /// always restores the original before committing via [`Self::set_layer_blend`].
    pub fn preview_layer_blend(&mut self, i: usize, b: BlendMode) {
        if i < self.doc.active_frame().layers.len() {
            self.doc.active_frame_mut().layers[i].blend = b;
        }
    }
    pub fn rename_layer(&mut self, i: usize, name: impl Into<String>) {
        if i < self.doc.active_frame().layers.len() {
            let name = name.into();
            self.edit_frame(move |s| s.doc.active_frame_mut().layers[i].name = name);
        }
    }

    /// Copy/duplicate the active layer into N target frames (SPEC §15 cross-frame).
    pub fn duplicate_layer_to_frames(&mut self, targets: &[usize]) {
        let src = self.doc.active_frame().active_layer().clone();
        self.edit_doc("layer_to_frames", |s| {
            for &t in targets {
                if t < s.doc.frames.len() && s.doc.frames[t].layers.len() < crate::document::MAX_LAYERS {
                    let mut copy = src.clone();
                    copy.id = s.doc.layer_ids.alloc();
                    s.doc.frames[t].layers.push(copy);
                }
            }
        });
    }

    // ---- canvas ops (flip/rotate/resize/crop) live in session/canvas.rs (SPEC §28.1) [F-17] ----

    // ---- palettes ----

    pub fn add_palette_color(&mut self, c: Rgba8) {
        let p = self.doc.palette_mut();
        p.colors.push(c);
        p.color_names.push(None);
    }
    pub fn remove_palette_color(&mut self, i: usize) {
        let p = self.doc.palette_mut();
        if i < p.colors.len() {
            p.colors.remove(i);
            p.color_names.remove(i);
        }
    }
    pub fn set_palette_color(&mut self, i: usize, c: Rgba8) {
        // The entry's name (if any) survives: names belong to the slot, not the RGBA value.
        let p = self.doc.palette_mut();
        if i < p.colors.len() {
            p.colors[i] = c;
        }
    }
    /// Set or clear the optional display name of entry `i` (empty/whitespace clears it).
    pub fn name_palette_color(&mut self, i: usize, name: &str) {
        let p = self.doc.palette_mut();
        if i < p.colors.len() {
            let t = name.trim();
            p.color_names[i] = if t.is_empty() { None } else { Some(t.to_string()) };
        }
    }
    pub fn duplicate_palette_color(&mut self, i: usize) {
        let p = self.doc.palette_mut();
        if i < p.colors.len() {
            let c = p.colors[i];
            p.colors.insert(i + 1, c);
            let n = p.color_names[i].clone();
            p.color_names.insert(i + 1, n);
        }
    }
    /// Swap two palette entries (used by the shell to move a swatch left/right/up/down in the grid).
    pub fn swap_palette_colors(&mut self, i: usize, j: usize) {
        let p = self.doc.palette_mut();
        if i != j && i < p.colors.len() && j < p.colors.len() {
            p.colors.swap(i, j);
            p.color_names.swap(i, j);
        }
    }
    pub fn new_palette(&mut self, name: impl Into<String>) {
        if self.doc.palettes.len() >= crate::document::MAX_PALETTES {
            return; // past this the .mkpx loader would refuse the document
        }
        self.doc.palettes.push(crate::document::Palette::new(name, Vec::new()));
        self.doc.active_palette = self.doc.palettes.len() - 1;
    }
    pub fn set_active_palette(&mut self, i: usize) {
        if i < self.doc.palettes.len() {
            self.doc.active_palette = i;
        }
    }
    pub fn rename_palette(&mut self, name: impl Into<String>) {
        self.doc.palette_mut().name = name.into();
    }
    pub fn clear_palette(&mut self) {
        let p = self.doc.palette_mut();
        p.colors.clear();
        p.color_names.clear();
    }
    /// Delete palette `i`. The last remaining palette can never be deleted (a document always
    /// keeps at least one, matching the `.mkpx` loader). The active palette object stays active
    /// when possible; deleting the active one falls to the palette that slides into its slot.
    pub fn delete_palette(&mut self, i: usize) {
        if self.doc.palettes.len() <= 1 || i >= self.doc.palettes.len() {
            return;
        }
        self.doc.palettes.remove(i);
        // Palettize effects follow a palette by its uid (ADR 0064): `sync_palettize`, after
        // this verb, re-reads every index, and an effect on the deleted palette keeps its
        // colors and follows nothing.
        let a = self.doc.active_palette;
        self.doc.active_palette = if i < a { a - 1 } else { a.min(self.doc.palettes.len() - 1) };
    }
    /// Insert a copy of palette `i` (named "<name> copy") right after it and make the copy
    /// active (consistent with `new_palette`). No-op at the palette cap.
    pub fn duplicate_palette(&mut self, i: usize) {
        if i >= self.doc.palettes.len() || self.doc.palettes.len() >= crate::document::MAX_PALETTES {
            return;
        }
        let mut p = self.doc.palettes[i].clone();
        p.name.push_str(" copy");
        p.uid = crate::document::Palette::fresh_uid(); // a palette of its own (ADR 0064)
        self.doc.palettes.insert(i + 1, p);
        self.doc.active_palette = i + 1;
    }
    /// Move palette `from` so it ends up at index `to`; the active palette follows the object,
    /// not the slot.
    pub fn move_palette(&mut self, from: usize, to: usize) {
        let n = self.doc.palettes.len();
        if from == to || from >= n || to >= n {
            return;
        }
        let p = self.doc.palettes.remove(from);
        self.doc.palettes.insert(to, p);
        let a = self.doc.active_palette;
        self.doc.active_palette = if a == from {
            to
        } else if from < a && to >= a {
            a - 1
        } else if from > a && to <= a {
            a + 1
        } else {
            a
        };
    }
    pub fn rename_palette_at(&mut self, i: usize, name: impl Into<String>) {
        if i < self.doc.palettes.len() {
            self.doc.palettes[i].name = name.into();
        }
    }
    pub fn clear_palette_at(&mut self, i: usize) {
        if i < self.doc.palettes.len() {
            self.doc.palettes[i].colors.clear();
            self.doc.palettes[i].color_names.clear();
        }
    }
    /// Sort palette `i` into grays-first hue ramps — see
    /// [`color::palette_sort_key`](crate::color::palette_sort_key). The sort is stable, so
    /// entries with identical keys keep their existing relative order.
    pub fn sort_palette_at(&mut self, i: usize) {
        if i < self.doc.palettes.len() {
            // Co-sort colors and their names: permute both through one stable index sort so
            // each name stays glued to its entry.
            let p = &mut self.doc.palettes[i];
            let mut order: Vec<usize> = (0..p.colors.len()).collect();
            order.sort_by_key(|&k| crate::color::palette_sort_key(p.colors[k]));
            let colors: Vec<_> = order.iter().map(|&k| p.colors[k]).collect();
            let names: Vec<_> = order.iter().map(|&k| p.color_names[k].take()).collect();
            p.colors = colors;
            p.color_names = names;
        }
    }
    /// [`sort_palette_at`](Self::sort_palette_at) on the active palette.
    pub fn sort_palette(&mut self) {
        self.sort_palette_at(self.doc.active_palette);
    }

    // ---- animation / rng ----

    pub fn play(&mut self) {
        // Begin playback from the CURRENT active frame (the one being edited), not always frame 0:
        // align the virtual clock to that frame's start offset in the timeline. Because playback
        // loops, every frame is still shown once the animation wraps around.
        // Pressed on a hidden frame, it begins at the next frame that plays, wrapping to the
        // first (ADR 0082).
        let n = self.doc.frames.len();
        let af = self.doc.active_frame;
        let start = (0..n).map(|d| (af + d) % n).find(|&i| !self.doc.frames[i].hidden).unwrap_or(af);
        self.clock.now_us = self.frame_start_us(start);
        self.playing = true;
    }
    /// Start time (µs) of frame `index` in the linear timeline — the sum of all earlier frames'
    /// durations (an out-of-range index simply sums them all). Used to seed the play clock.
    /// A hidden frame takes no time (ADR 0082).
    fn frame_start_us(&self, index: usize) -> u64 {
        self.doc.frames.iter().take(index).map(|f| f.play_us()).sum()
    }

    pub fn pause(&mut self) {
        self.playing = false;
    }
    pub fn is_playing(&self) -> bool {
        self.playing
    }
    pub fn advance_clock_ms(&mut self, ms: u64) {
        self.clock.advance_ms(ms);
    }
    pub fn set_seed(&mut self, seed: u64) {
        self.rng = SeededRng::new(seed);
    }

    // ---- io ----

    pub fn save_bytes(&self) -> Vec<u8> {
        io::save_to_bytes(&self.doc)
    }
    /// Upper-bound estimate of the `.mkpx` payload this document saves to (unique tile payload;
    /// noise measures ~+0.1% headers on top). Lets shells warn/refuse before serializing.
    pub fn save_estimate_bytes(&self) -> usize {
        self.doc.unique_payload_bytes()
    }
    pub fn load_bytes(&mut self, data: &[u8]) -> Result<(), io::IoError> {
        let (_, hard) = self.mem_budgets();
        let doc = io::load_from_bytes_budgeted(data, hard)?;
        self.adopt_loaded_doc(doc);
        Ok(())
    }

    /// [`Self::load_bytes`] for the production shell: a content-hash mismatch comes back as a
    /// warning and the document still loads. Tests and the `mkpx` CLI stay on the strict
    /// [`Self::load_bytes`].
    pub fn load_bytes_tolerant(&mut self, data: &[u8]) -> Result<Vec<io::LoadWarning>, io::IoError> {
        let (_, hard) = self.mem_budgets();
        let loaded = io::load_from_bytes_tolerant_budgeted(data, hard)?;
        self.adopt_loaded_doc(loaded.doc);
        Ok(loaded.warnings)
    }

    fn adopt_loaded_doc(&mut self, doc: Document) {
        // The selection now travels inside the document (deserialized by `io`), so it is NOT cleared
        // here — a crash-recovery load restores the user's selection. The clipboard / paste draft are
        // genuine session state and are reset.
        self.doc = doc;
        self.sync_palettize(); // bind every Palettize effect to its palette before any history
        self.mem_recalibrate();
        self.play_cache_dirty = true; // new frames/durations [battery F15]
        self.clipboard = None;
        self.clipboard_gen = self.clipboard_gen.wrapping_add(1); // the swatch cache must drop too
        self.repeat_record = None; // Repeat does not cross documents (ADR 0017)
        self.echo_strip.clear(); // nor does the Echo strip (ADR 0049)
        self.effects_clipboard = None; // nor the copied Effect list (ADR 0064)
        self.effect_preview = None;
        self.cancel_transform_drafts(); // a stale draft would reference the previous document's frame [F-29]
        self.move_sel_before = None; // drop any half-open selection-move drag
        self.clear_move_group(); // the Move group does not cross documents
    }

    // ---- gradient oracle access ----

    pub fn assert_last_gradient(&self, tol: u8) -> Option<crate::probe::GradientOracle> {
        let (kind, stops, p0, p1, smooth, dither, fid, lid) = self.last_gradient.as_ref()?;
        let fi = self.doc.frame_index_by_id(*fid)?;
        let li = self.doc.frames[fi].layer_index_by_id(*lid)?;
        // The dither is anchored where the canvas sits NOW — the fill's own anchor at the time.
        let dither = dither.at(self.doc.origin());
        Some(crate::probe::gradient_oracle(
            &self.doc.frames[fi].layers[li].pixels,
            self.doc.canvas_rect(),
            *kind,
            stops,
            *p0,
            *p1,
            *smooth,
            dither,
            tol,
        ))
    }

    /// The undo invariant (SPEC §10): the last edit, do→undo→redo, returns the document to
    /// an identical content hash; undo must actually change something.
    pub fn assert_undo_restores(&mut self) -> bool {
        let after = self.doc.content_hash();
        if !self.doc.undo() {
            return false;
        }
        let undone = self.doc.content_hash();
        if !self.doc.redo() {
            return false;
        }
        let redone = self.doc.content_hash();
        redone == after && undone != after
    }

    pub fn hash_hex_active_layer(&self) -> String {
        hash_hex(self.doc.active_frame().active_layer().pixels.content_hash())
    }

    pub fn bounds_of_selection(&self) -> Option<IRect> {
        // Report bounds in canvas-relative coordinates (gutter → negative), subtracting the origin.
        let o = self.doc.origin();
        self.doc.selection.as_ref().and_then(|m| m.bounds()).map(|b| IRect::new(b.x - o.x, b.y - o.y, b.w, b.h))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Canvas-relative view of the current selection mask: `.get(x, y)` offsets by the gutter origin
    /// so tests can assert selection membership in canvas coordinates. False when there's no selection.
    struct SelCanvas<'a>(&'a Session);
    impl SelCanvas<'_> {
        fn get(&self, x: i32, y: i32) -> bool {
            let o = self.0.doc.origin();
            self.0.doc.selection.as_ref().map(|m| m.get(x + o.x, y + o.y)).unwrap_or(false)
        }
    }

    /// The point-sampled thumbnail (ADR 0031) equals the pre-2026-09 reference — sampling the
    /// full canvas composite — over blend modes, opacities, a hidden layer, gutter content, odd
    /// thumb sizes, and MID-STROKE with a live coat on the sampled frame.
    #[test]
    fn frame_thumb_bytes_matches_full_composite_reference() {
        let reference = |s: &Session, frame: usize, tw: u32, th: u32| -> Vec<u8> {
            let (w, h) = (s.doc.size.w as u32, s.doc.size.h as u32);
            let flat = render::composite_frame_ov(&s.doc.frames[frame], s.doc.canvas_rect(), s.live_coat());
            let (tw, th) = (tw.max(1), th.max(1));
            let mut out = vec![0u8; (tw * th * 4) as usize];
            for ty in 0..th {
                for tx in 0..tw {
                    let c = flat.get((tx * w / tw) as i32, (ty * h / th) as i32);
                    let o = ((ty * tw + tx) * 4) as usize;
                    out[o..o + 4].copy_from_slice(&[c.r, c.g, c.b, c.a]);
                }
            }
            out
        };
        let mut s = Session::new(37, 23);
        s.run_script(
            "SetSeed(3)\nFillNoise(11)\nAddLayer()\nSetLayerBlend(1, Multiply)\nSetLayerOpacity(1, 150)\nFillNoise(12)\n\
             AddLayer()\nFillNoise(13)\nSetLayerVisible(2, false)\nAddLayer()\nSetLayerBlend(3, Screen)\n\
             SelectTool(Pencil)\nSetPrimaryColor(#40C0FF80)\nSetBrushSize(4)\nStroke([(2,2),(30,20)])\n\
             SelectTool(Move)\nNudgeLayers(-9, 4)\nDuplicateFrame(0)\nSetActiveFrame(0)\n\
             SelectTool(Brush)\nSetBrushSize(6)\nSetPrimaryColor(#FF3040C0)\nPointerDown(5,5)\nPointerMove(28,17)",
        )
        .unwrap();
        assert!(s.live_coat().is_some(), "mid-stroke: the coat must be live");
        for frame in 0..2 {
            for &(tw, th) in &[(1u32, 1u32), (3, 5), (16, 16), (37, 23), (48, 96), (200, 7), (0, 0)] {
                assert_eq!(s.frame_thumb_bytes(frame, tw, th), reference(&s, frame, tw, th), "frame {} {}x{}", frame, tw, th);
            }
        }
        s.run_script("PointerUp()").unwrap();
        assert!(s.live_coat().is_none());
        assert_eq!(s.frame_thumb_bytes(0, 64, 40), reference(&s, 0, 64, 40));
    }

    #[test]
    fn pencil_then_undo_redo() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(5, 5);
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::WHITE);
        let after = s.doc.content_hash();
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::TRANSPARENT);
        assert!(s.doc.redo());
        assert_eq!(s.doc.content_hash(), after);
    }

    #[test]
    fn multi_layer_composite_and_opacity() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(0, 255, 0);
        s.tool = ToolKind::Bucket;
        s.tap(0, 0); // fill layer 0 green
        s.add_layer();
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tap(0, 0); // fill layer 1 red
        let flat = render::composite_active(&s.doc);
        assert_eq!(flat.get(4, 4), Rgba8::rgb(255, 0, 0));
    }

    #[test]
    fn layer_rgba_bytes_exports_the_layer_alone() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 1); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tap(2, 2); // layer 1 (active after add)
        let px = |b: &[u8], x: usize, y: usize| {
            let o = (y * 8 + x) * 4;
            [b[o], b[o + 1], b[o + 2], b[o + 3]]
        };
        let l0 = s.layer_rgba_bytes(0, 0);
        let l1 = s.layer_rgba_bytes(0, 1);
        assert_eq!(px(&l0, 1, 1), [255, 255, 255, 255]);
        assert_eq!(px(&l0, 2, 2), [0, 0, 0, 0], "layer 0 lacks layer 1's pixel");
        assert_eq!(px(&l1, 2, 2), [255, 0, 0, 255]);
        assert_eq!(px(&l1, 1, 1), [0, 0, 0, 0], "the layer alone, not the composite");
        assert_eq!(s.layer_rgba_bytes(99, 99).len(), 8 * 8 * 4, "stale indices clamp");
    }

    #[test]
    fn frames_and_durations() {
        let mut s = Session::new(8, 8);
        s.add_frame();
        s.add_frame();
        assert_eq!(s.doc.frames.len(), 3);
        s.set_all_durations(50_000);
        assert!(s.doc.frames.iter().all(|f| f.duration_us == 50_000));
        s.remove_frame(1);
        assert_eq!(s.doc.frames.len(), 2);
        // structural ops are undoable
        assert!(s.doc.undo());
        assert_eq!(s.doc.frames.len(), 3);
    }

    #[test]
    fn clipboard_rgba_bytes_exports_the_copied_bbox() {
        let mut s = Session::new(8, 8);
        assert_eq!(s.clipboard_size(), None);
        assert!(s.clipboard_rgba_bytes().is_empty());
        let gen0 = s.clipboard_gen;
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tap(2, 2); // red at (2,2)
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 2), (3, 3)]); // select the 2×2 bbox at (2,2)
        s.run_script("Copy()").unwrap();
        assert_eq!(s.clipboard_size(), Some((2, 2)));
        assert!(s.clipboard_gen != gen0, "copy bumps the swatch generation");
        let b = s.clipboard_rgba_bytes();
        assert_eq!(b.len(), 2 * 2 * 4);
        assert_eq!(&b[0..4], &[255, 0, 0, 255], "the copied pixel, at the bbox origin");
        assert_eq!(b[7], 0, "unselected bbox cells stay transparent");
        s.run_script("NewDocument(8,8)").unwrap();
        assert_eq!(s.clipboard_size(), None, "the clipboard does not cross documents");
    }

    // ---- Repeat (ADR 0017) ----

    #[test]
    fn repeat_levels_uses_snapshot_params_on_the_live_frame() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(100, 100, 100);
        s.tool = ToolKind::Bucket;
        s.tap(0, 0); // frame 0: solid gray
        s.duplicate_frame(0); // frame 1 = same content
        assert_eq!(s.doc.active_frame, 1);
        s.run_script("SetLevels(0,1000,128)\nApplyLevels()").unwrap();
        assert!(s.can_repeat());
        assert_eq!(s.repeat_label(), Some("Levels"));
        // Drift the sliders after the commit — Repeat must use the snapshot, not live settings.
        s.run_script("SetLevels(50,2000,200)\nSetActiveFrame(0)\nRepeat()").unwrap();
        assert_eq!(
            s.layer_rgba_bytes(0, 0),
            s.layer_rgba_bytes(1, 0),
            "the same Levels bake must land on both frames"
        );
    }

    #[test]
    fn repeat_record_survives_undo_and_redo() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(64, 64, 64);
        s.tool = ToolKind::Bucket;
        s.tap(0, 0);
        s.run_script("SetHsvShift(30,0,0)\nApplyHsvShift()").unwrap();
        assert_eq!(s.repeat_label(), Some("HSV"));
        s.run_script("Undo()").unwrap();
        assert!(s.can_repeat(), "the record is independent of history (ADR 0017)");
        s.run_script("Redo()").unwrap();
        assert!(s.can_repeat());
    }

    #[test]
    fn repeat_flip_acts_on_the_new_active_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tap(1, 0); // layer 0: red at (1,0)
        s.run_script("FlipH()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"));
        s.add_layer(); // new blank ACTIVE layer
        s.tap(1, 0); // layer 1: red at (1,0)
        s.run_script("Repeat()").unwrap();
        assert_eq!(
            s.layer_rgba_bytes(0, 0),
            s.layer_rgba_bytes(0, 1),
            "identical content + the identical flip must produce identical layers"
        );
    }

    #[test]
    fn repeat_rotate_quarter_turn_matches_on_a_second_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.tap(1, 0);
        s.tap(2, 3); // an asymmetric shape so the rotation is visible
        s.rotate_layer(1);
        assert_eq!(s.repeat_label(), Some("Rotate"));
        s.add_layer();
        s.tap(1, 0);
        s.tap(2, 3);
        s.run_script("Repeat()").unwrap();
        assert_eq!(
            s.layer_rgba_bytes(0, 0),
            s.layer_rgba_bytes(0, 1),
            "the repeated quarter-turn must reproduce the original exactly"
        );
    }

    #[test]
    fn repeat_paste_stamps_the_snapshot_not_the_live_clipboard() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tap(1, 1); // red at (1,1)
        // The interactive Copy&Paste flow: a draft, then the commit (the instant `Paste()` verb
        // stamps directly through `paste_to_frame` and is NOT repeatable — ADR 0017 covers the
        // draft commit, the only path the shell's tool drives).
        s.run_script("SelectAll()\nCopy()\nSelectNone()\nPasteDraft()\nPasteCommit()").unwrap();
        assert_eq!(s.repeat_label(), Some("Paste"));
        // Re-copy DIFFERENT content — Repeat must stamp the original snapshot regardless.
        s.settings.primary = Rgba8::rgb(0, 0, 255);
        s.tap(3, 3); // blue at (3,3)
        s.run_script("SelectAll()\nCopy()\nSelectNone()").unwrap();
        s.run_script("AddFrameAt(1)").unwrap(); // blank new frame, activated
        assert_eq!(s.doc.active_frame, 1);
        s.run_script("Repeat()").unwrap();
        let px = |b: &[u8], x: usize, y: usize| {
            let o = (y * 8 + x) * 4;
            [b[o], b[o + 1], b[o + 2], b[o + 3]]
        };
        let f1 = s.layer_rgba_bytes(1, 0);
        assert_eq!(px(&f1, 1, 1), [255, 0, 0, 255], "the snapshotted red stamp");
        assert_eq!(px(&f1, 3, 3), [0, 0, 0, 0], "the later blue copy must NOT be stamped");
    }

    #[test]
    fn repeat_record_dies_with_the_document() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.run_script("FlipH()").unwrap();
        assert!(s.can_repeat());
        s.run_script("NewDocument(8,8)").unwrap();
        assert!(!s.can_repeat(), "NewDocument's whole-session reset drops the record");
        s.tap(0, 0);
        s.run_script("FlipV()").unwrap();
        assert!(s.can_repeat());
        let bytes = s.save_bytes();
        s.load_bytes(&bytes).unwrap();
        assert!(!s.can_repeat(), "Repeat does not cross documents (ADR 0017)");
    }

    // ---- Repeat: Bucket fill (ADR 0024) ----

    /// A 6×6 scene with a hollow red box; its interior (2..=3, 2..=3) is the fill target at (2,2).
    fn bucket_scene() -> Session {
        let mut s = Session::new(6, 6);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tool = ToolKind::Rectangle;
        s.settings.shape_fill = false;
        s.stroke_path(&[(1, 1), (4, 4)]);
        s.tool = ToolKind::Bucket;
        s
    }

    #[test]
    fn repeat_bucket_uses_the_snapshot_color_and_settings_on_the_other_frame() {
        let mut s = bucket_scene();
        s.run_script("SetLevels(0,1000,128)\nApplyLevels()").unwrap();
        assert_eq!(s.repeat_label(), Some("Levels"));
        s.settings.primary = Rgba8::rgb(0, 0, 255);
        s.tap(2, 2); // blue fills the box interior
        assert_eq!(s.repeat_label(), Some("Fill"), "a Bucket tap is the last repeatable op, period");
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::rgb(0, 0, 255));
        s.duplicate_frame(0); // frame 1 = a copy (blue interior), activated
        assert_eq!(s.doc.active_frame, 1);
        s.settings.primary = Rgba8::WHITE;
        s.run_script("SetThreshold(0)\nSetContiguous(true)").unwrap();
        s.tap(2, 2); // white fills frame 1's interior; THIS tap is the record now
        // Drift everything after the commit: color, threshold, contiguity — Repeat ignores it all.
        s.settings.primary = Rgba8::rgb(0, 255, 0);
        s.run_script("SetThreshold(255)\nSetContiguous(false)\nSetActiveFrame(0)\nRepeat()").unwrap();
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE, "the snapshot color lands on the other frame");
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::rgb(255, 0, 0), "threshold 0 + contiguous: the box survives");
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT, "the outside is not reached");
    }

    #[test]
    fn repeat_bucket_from_the_fill_button_lands_on_a_new_layer() {
        let mut s = bucket_scene();
        s.run_script("SetCursor(2,2)\nFillCursor()").unwrap(); // the off-finger Fill button
        assert_eq!(s.repeat_label(), Some("Fill"));
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(255, 0, 0));
        s.add_layer(); // blank ACTIVE layer: no box there, so the fill floods the whole canvas
        s.settings.primary = Rgba8::rgb(0, 0, 255);
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.pixel(0, 1, 0, 0), Rgba8::rgb(255, 0, 0), "snapshot red, live target (layer 1)");
        assert_eq!(s.pixel(0, 1, 5, 5), Rgba8::rgb(255, 0, 0));
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT, "layer 0 untouched");
    }

    #[test]
    fn canceled_bucket_tap_keeps_the_previous_record() {
        let mut s = bucket_scene();
        s.run_script("FlipH()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"));
        s.pointer_down(2, 2); // fills at press...
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(255, 0, 0));
        s.cancel_stroke(); // ...but a two-finger gesture takes the tap back
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert_eq!(s.repeat_label(), Some("Flip"), "a fill that never committed never became the record");
    }

    #[test]
    fn same_color_bucket_tap_still_arms() {
        let mut s = bucket_scene();
        s.run_script("FlipH()").unwrap();
        s.settings.primary = Rgba8::TRANSPARENT;
        s.tap(2, 2); // fills the transparent interior with transparent: no pixel changes
        assert_eq!(s.repeat_label(), Some("Fill"), "the record is the tap's parameters, not its diff");
        assert!(s.doc.undo(), "the flip is still the last undo step");
        assert_eq!(s.repeat_label(), Some("Fill"), "and Undo leaves the record alone (ADR 0017)");
    }

    #[test]
    fn repeat_bucket_seed_follows_the_canvas_pixel_across_a_resize() {
        let mut s = bucket_scene();
        s.tap(2, 2);
        // Grow the canvas anchored bottom-right: the content shifts by +2,+2 in canvas terms and
        // the gutter origin moves too. The seed is a CANVAS pixel, so Repeat fills whatever now
        // sits at canvas (2,2) — the new blank outside region, bounded by the shifted box.
        s.run_script("ResizeCanvas(8, 8, BottomRight)").unwrap();
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::rgb(255, 0, 0), "the box corner moved to (3,3)");
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(255, 0, 0), "filled at the tapped canvas pixel");
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::rgb(255, 0, 0), "the outside flood reached the new corner");
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::rgb(255, 0, 0), "the interior was already red");
    }

    #[test]
    fn repeat_bucket_rides_replay_checkpoints() {
        let mut s = bucket_scene();
        s.tap(2, 2);
        let id = s.take_checkpoint().expect("quiescent");
        s.run_script("FlipH()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"));
        assert!(s.restore_checkpoint(id));
        assert_eq!(s.repeat_label(), Some("Fill"), "the record restored with the checkpoint");
    }

    #[test]
    fn selection_and_fill() {
        let mut s = Session::new(16, 16);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 2), (5, 5)]);
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 4, 4)));
        s.settings.primary = Rgba8::WHITE;
        s.fill_selection();
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 10, 10), Rgba8::TRANSPARENT);
    }

    #[test]
    fn copy_paste_roundtrip() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(1, 1);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(0, 0), (3, 3)]);
        s.copy();
        s.select_none();
        s.paste();
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::WHITE);
    }

    #[test]
    fn paste_draft_moves_then_commits() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tool = ToolKind::Pencil;
        for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            s.tap(x, y);
        }
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(0, 0), (1, 1)]); // select the 2x2 red block
        s.copy();
        assert!(s.paste_draft_rect().is_none());
        s.paste_begin(); // floats at the copy origin
        assert_eq!(s.paste_draft_rect(), Some(IRect::new(0, 0, 2, 2)));
        s.paste_move(4, 4);
        assert_eq!(s.paste_draft_rect(), Some(IRect::new(4, 4, 2, 2)));
        s.paste_commit();
        assert!(s.paste_draft_rect().is_none());
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::rgb(255, 0, 0));
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::rgb(255, 0, 0));
        assert!(s.doc.undo()); // the commit is a single undo step
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::TRANSPARENT);
    }

    #[test]
    fn paste_begin_empty_is_noop_and_cancel_discards() {
        let mut s = Session::new(8, 8);
        s.paste_begin();
        assert!(s.paste_draft_rect().is_none(), "no draft from an empty clipboard");
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(2, 2);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 2), (2, 2)]);
        s.copy();
        s.paste_begin();
        assert!(s.paste_draft_rect().is_some());
        s.paste_cancel();
        assert!(s.paste_draft_rect().is_none());
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE); // cancel drew nothing
    }

    #[test]
    fn move_selection_mask_honors_edge_modes() {
        fn sel_2x2(s: &mut Session, x: i32, y: i32) {
            s.tool = ToolKind::SelectRect;
            s.stroke_path(&[(x, y), (x + 1, y + 1)]);
        }
        // Regular: translate the mask, clipping cells that leave the canvas.
        let mut s = Session::new(8, 8);
        sel_2x2(&mut s, 2, 2);
        s.move_selection(2, 2);
        assert!(SelCanvas(&s).get(4, 4));
        assert!(!SelCanvas(&s).get(2, 2)); // pixels never moved, only the mask

        // Wrap: cells leaving an edge re-enter the opposite one.
        let mut s = Session::new(8, 8);
        s.settings.wrap = true;
        sel_2x2(&mut s, 6, 6);
        s.move_selection(2, 2); // (6,6) -> (8,8) wraps to (0,0)
        assert!(SelCanvas(&s).get(0, 0));

        // Protect: clamp so the whole selection stays on-canvas.
        let mut s = Session::new(8, 8);
        s.settings.protect_pixels = true;
        sel_2x2(&mut s, 6, 6);
        s.move_selection(5, 5); // would push off the right/bottom → clamped to no move
        assert!(SelCanvas(&s).get(6, 6));
        s.move_selection(-3, -3); // moves freely the other way
        assert!(SelCanvas(&s).get(3, 3));
    }

    #[test]
    fn outline_mask_committed_and_drag_preview() {
        let mut s = Session::new(16, 16);
        assert!(s.outline_mask().is_none());
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(5,5)])").unwrap();
        assert_eq!(s.outline_mask().unwrap().count(), 16); // committed 4x4
        // mid-drag preview (no PointerUp) reflects the in-progress rectangle
        s.run_script("SelectNone(); SelectTool(SelectRect); PointerDown(0,0); PointerMove(3,3)").unwrap();
        let m = s.outline_mask().unwrap();
        assert_eq!(m.count(), 16);
        let mut bytes = vec![0u8; 16 * 16];
        assert_eq!(s.outline_mask_bytes(&mut bytes), 256);
        assert_eq!(bytes[0], 1); // (0,0) inside the preview
        assert_eq!(bytes[15 * 16 + 15], 0); // far corner outside
    }

    #[test]
    fn drag_shows_live_preview_without_committing() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.settings.shape_fill = false;
        s.settings.line_width = 1;
        s.tool = ToolKind::Rectangle;
        s.pointer_down(2, 2);
        s.pointer_move(10, 8); // mid-drag, not released
        // nothing committed to the layer yet
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert!(!s.doc.can_undo());
        // but the display shows the preview outline at the corner
        let disp = s.display_bytes(false, false, false);
        let i = (2 * 16 + 2) * 4;
        assert_eq!(&disp[i..i + 4], &[255, 0, 0, 255], "preview pixel should be primary red");
        // releasing commits it for real
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(255, 0, 0));
        assert!(s.doc.can_undo());
    }

    #[test]
    fn precision_pencil_plots_at_cursor_not_touch() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil; // precision is now a mode of the Pencil
        s.set_cursor(3, 4);
        s.plot_cursor(); // draws a dot at the reticle, not under any "touch"
        assert_eq!(s.pixel(0, 0, 3, 4), Rgba8::WHITE);
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 3, 4), Rgba8::TRANSPARENT);
    }

    #[test]
    fn precision_pen_hold_dab_and_each_drag_are_separate_undo_steps() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.set_cursor(2, 2);
        s.cursor_pen_down(); // entering Hold stamps (2,2) and commits it immediately
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
        s.cursor_stroke_begin(); // finger down …
        s.move_cursor(5, 0); // … drag the reticle → draws a horizontal line …
        s.cursor_stroke_end(); // … finger up: the drag is ONE undo step
        assert_eq!(s.pixel(0, 0, 7, 2), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::WHITE); // interpolated
        s.cursor_stroke_begin(); // a second drag while still holding
        s.move_cursor(0, 3); // down to (7,5)
        s.cursor_stroke_end();
        assert_eq!(s.pixel(0, 0, 7, 5), Rgba8::WHITE);
        s.cursor_pen_up(); // exiting Hold adds NO step of its own
        // Undo #1: only the second drag.
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 7, 5), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::WHITE);
        // Undo #2: the first drag; the Hold dab survives.
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
        // Undo #3: the Hold dab itself.
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert!(!s.doc.undo()); // nothing else to undo
    }

    #[test]
    fn precision_eraser_clears_through_reticle() {
        let mut s = Session::new(16, 16);
        // paint a solid row first
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.set_cursor(2, 2);
        s.cursor_pen_down();
        s.cursor_stroke_begin();
        s.move_cursor(5, 0);
        s.cursor_stroke_end();
        s.cursor_pen_up();
        // now erase along it in precision mode
        s.tool = ToolKind::Eraser;
        s.set_cursor(2, 2);
        s.cursor_pen_down();
        s.cursor_stroke_begin();
        s.move_cursor(5, 0);
        s.cursor_stroke_end();
        s.cursor_pen_up();
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::TRANSPARENT); // erased back to transparent
        assert!(s.doc.undo()); // the erase DRAG is its own undo step
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::WHITE);
    }

    #[test]
    fn precision_brush_blends_through_reticle() {
        let mut s = Session::new(16, 16);
        // Brush uses alpha-over: a translucent stamp blends, not replaces.
        s.settings.primary = Rgba8::new(255, 0, 0, 128);
        s.tool = ToolKind::Brush;
        s.set_cursor(5, 5);
        s.plot_cursor();
        let px = s.pixel(0, 0, 5, 5);
        assert!(px.a > 0 && px.a < 255, "brush should blend (partial alpha), got {:?}", px);
    }

    #[test]
    fn precision_airbrush_sprays_through_reticle() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.settings.intensity = 255;
        s.settings.brush_size = 4;
        s.tool = ToolKind::Airbrush;
        s.set_cursor(8, 8);
        // a continuous precision spray: Hold (dab step) + one drag segment (drag step)
        s.cursor_pen_down();
        s.cursor_stroke_begin();
        s.move_cursor(2, 0);
        s.move_cursor(2, 0);
        s.cursor_stroke_end();
        s.cursor_pen_up();
        let h = s.doc.active_frame().active_layer().pixels.content_hash();
        assert_ne!(h, RgbaBuffer::new(16, 16).content_hash(), "airbrush should have painted something");
        assert!(s.doc.undo()); // the drag
        assert!(s.doc.undo()); // the Hold dab
        assert!(!s.doc.undo(), "dab + drag are exactly two undo steps");
    }

    #[test]
    fn airbrush_family_paints_through_dsl_strokes() {
        // The two new modes select by DSL name and paint translucent pixels via the shared
        // spray paths (pointer stroke + precision dab). [ADR 0006]
        for kind in ["AirbrushSoft", "AirbrushMist"] {
            let mut s = Session::new(16, 16);
            s.run_script("SetPrimaryColor(#FFFFFFFF); SetIntensity(120); SetBrushSize(4)").unwrap();
            s.run_script(&format!("SelectTool({kind})")).unwrap();
            s.run_script("Stroke(8,8 12,8)").unwrap();
            let mut max_a = 0u8;
            for y in 0..16 {
                for x in 0..16 {
                    max_a = max_a.max(s.pixel(0, 0, x, y).a);
                }
            }
            assert!(max_a > 0, "{kind} stroke painted nothing");
            assert!(max_a < 255, "{kind} must lay translucent paint, got alpha {max_a}");
            assert!(s.doc.undo(), "{kind} stroke commits one undo step");
            // The precision-row dab (AirbrushCursor) sprays this mode too (Mist is stochastic,
            // so scan for paint rather than probing one pixel).
            s.run_script("SetCursor(8,8); AirbrushCursor()").unwrap();
            let mut dab_a = 0u8;
            for y in 0..16 {
                for x in 0..16 {
                    dab_a = dab_a.max(s.pixel(0, 0, x, y).a);
                }
            }
            assert!(dab_a > 0 && dab_a < 255, "{kind} reticle dab should paint translucent pixels, got max alpha {dab_a}");
        }
    }

    #[test]
    fn precision_dodge_lightens_through_reticle() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(100, 100, 100);
        s.tool = ToolKind::Pencil;
        s.tap(3, 3); // a mid-gray pixel to lighten
        let before = s.pixel(0, 0, 3, 3);
        // Dodge in precision mode: aim the reticle and DRAW (plot_cursor) one stamp.
        s.tool = ToolKind::Dodge;
        s.settings.intensity = 255;
        s.set_cursor(3, 3);
        s.plot_cursor();
        let after = s.pixel(0, 0, 3, 3);
        assert!(after.r > before.r, "dodge lightened the pixel ({} -> {})", before.r, after.r);
        assert!(s.doc.undo()); // one undo step
        assert_eq!(s.pixel(0, 0, 3, 3), before);
    }

    #[test]
    fn precision_eyedropper_picks_at_reticle() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.tool = ToolKind::Pencil;
        s.tap(5, 5); // a green pixel to sample
        s.settings.primary = Rgba8::rgb(10, 10, 10);
        s.tool = ToolKind::Eyedropper;
        s.set_cursor(5, 5);
        s.eyedrop_cursor();
        assert_eq!(s.settings.primary, Rgba8::rgb(0, 200, 0));
        // a transparent pixel is a no-op (keeps the current primary)
        s.set_cursor(0, 0);
        s.eyedrop_cursor();
        assert_eq!(s.settings.primary, Rgba8::rgb(0, 200, 0));
    }

    #[test]
    fn eyedropper_drag_picks_continuously() {
        let mut s = Session::new(8, 8);
        s.tool = ToolKind::Pencil;
        s.settings.primary = Rgba8::rgb(200, 0, 0);
        s.tap(1, 1); // a red pixel
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.tap(5, 5); // a green pixel
        s.settings.primary = Rgba8::rgb(10, 10, 10);
        s.tool = ToolKind::Eyedropper;
        s.pointer_down(1, 1); // first touch samples red...
        assert!(s.stroke.is_none(), "eyedropper must not open a stroke");
        assert_eq!(s.settings.primary, Rgba8::rgb(200, 0, 0));
        s.pointer_move(3, 3); // ...sliding over transparent keeps it...
        assert_eq!(s.settings.primary, Rgba8::rgb(200, 0, 0));
        s.pointer_move(5, 5); // ...and reaching the green pixel re-picks
        assert_eq!(s.settings.primary, Rgba8::rgb(0, 200, 0));
        s.pointer_move(-3, 20); // off-canvas is a no-op too
        assert_eq!(s.settings.primary, Rgba8::rgb(0, 200, 0));
        s.pointer_up();
    }

    #[test]
    fn eyedropper_layer_source_samples_raw_active_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(200, 0, 0); // bottom layer: red at (2,2)
        s.tap(2, 2);
        s.run_script("AddLayer()").unwrap(); // empty top layer becomes active
        s.settings.primary = Rgba8::new(0, 200, 0, 128); // top layer: semi-green at (4,4)
        s.tap(4, 4);
        s.settings.primary = Rgba8::rgb(10, 10, 10);
        s.tool = ToolKind::Eyedropper;
        // Frame (the default): the composite shows the bottom layer's red through the empty
        // top layer.
        s.tap(2, 2);
        assert_eq!(s.settings.primary, Rgba8::rgb(200, 0, 0));
        // Layer (via the DSL to cover the parse path): the active top layer is transparent at
        // (2,2) → no-op pick; at (4,4) it returns the raw stored semi-transparent green.
        s.run_script("SetEyedropSource(Layer)").unwrap();
        s.tap(2, 2);
        assert_eq!(s.settings.primary, Rgba8::rgb(200, 0, 0), "transparent layer pixel no-ops");
        s.tap(4, 4);
        assert_eq!(s.settings.primary, Rgba8::new(0, 200, 0, 128));
        // and back to Frame
        s.run_script("SetEyedropSource(Frame)").unwrap();
        s.tap(2, 2);
        assert_eq!(s.settings.primary, Rgba8::rgb(200, 0, 0));
    }

    #[test]
    fn select_by_color_source_frame_vs_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(200, 0, 0); // bottom layer: red at (2,2)
        s.tap(2, 2);
        s.run_script("AddLayer()").unwrap(); // top layer becomes active
        s.settings.primary = Rgba8::rgb(0, 200, 0); // top layer: green at (4,4)
        s.tap(4, 4);
        s.tool = ToolKind::SelectByColor;
        // Frame (the default): the composite shows the bottom layer's red through the empty top
        // layer, so tapping (2,2) selects just that red pixel.
        s.tap(2, 2);
        assert!(SelCanvas(&s).get(2, 2));
        assert!(!SelCanvas(&s).get(3, 3), "frame source: background isn't selected");
        assert!(!SelCanvas(&s).get(4, 4));
        // Layer (via the DSL to cover the parse path): the active top layer is transparent at
        // (2,2) — the same tap now floods the layer's transparent region instead, reaching (3,3)
        // but stopping at the green pixel.
        s.run_script("SetSelectColorSource(Layer)").unwrap();
        s.tap(2, 2);
        assert!(SelCanvas(&s).get(2, 2) && SelCanvas(&s).get(3, 3), "layer source: transparent region selected");
        assert!(!SelCanvas(&s).get(4, 4), "the layer's green pixel bounds the flood");
        // and back to Frame — the red pixel is selectable again
        s.run_script("SetSelectColorSource(Frame)").unwrap();
        s.tap(2, 2);
        assert!(SelCanvas(&s).get(2, 2) && !SelCanvas(&s).get(3, 3));
    }

    #[test]
    fn copy_source_frame_vs_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(200, 0, 0); // bottom layer: red at (2,2)
        s.tap(2, 2);
        s.run_script("AddLayer()").unwrap(); // top layer becomes active
        s.settings.primary = Rgba8::rgb(0, 200, 0); // top layer: green at (4,4)
        s.tap(4, 4);
        // A layer pixel in canvas coordinates (the buffers are storage-indexed).
        let layer_px = |s: &Session, li: usize, x: i32, y: i32| {
            let o = s.doc.origin();
            s.doc.active_frame().layers[li].pixels.get(x + o.x, y + o.y)
        };
        s.run_script("SelectAll()").unwrap();
        // Layer (the default): only the active top layer's pixels reach the clipboard.
        s.run_script("Copy()").unwrap();
        let (clip, _) = s.clipboard.clone().unwrap();
        assert_eq!(clip.get(4, 4), Rgba8::rgb(0, 200, 0));
        assert_eq!(clip.get(2, 2), Rgba8::TRANSPARENT, "layer source: the bottom layer is not copied");
        // Frame (via the DSL to cover the parse path): the composite carries both layers.
        s.run_script("SetCopySource(Frame); Copy()").unwrap();
        let (clip, _) = s.clipboard.clone().unwrap();
        assert_eq!(clip.get(4, 4), Rgba8::rgb(0, 200, 0));
        assert_eq!(clip.get(2, 2), Rgba8::rgb(200, 0, 0), "frame source: the composite is copied");
        // A hidden layer is not part of the composite; the mask still clips the copy.
        s.run_script("SetLayerVisible(0, false); SelectNone(); SelectTool(SelectRect); Stroke([(0,0),(2,2)]); Copy()")
            .unwrap();
        let (clip, _) = s.clipboard.clone().unwrap();
        assert_eq!(clip.get(2, 2), Rgba8::TRANSPARENT, "hidden layer: not in the composite");
        assert_eq!(clip.width(), 3);
        // Cut in Frame mode: the clipboard is the composite, the erase touches only the active layer.
        s.run_script("SetLayerVisible(0, true); SelectAll(); Cut()").unwrap();
        let (clip, _) = s.clipboard.clone().unwrap();
        assert_eq!(clip.get(2, 2), Rgba8::rgb(200, 0, 0));
        assert_eq!(layer_px(&s, 1, 4, 4), Rgba8::TRANSPARENT, "active layer erased");
        assert_eq!(layer_px(&s, 0, 2, 2), Rgba8::rgb(200, 0, 0), "bottom layer untouched");
        // and back to Layer: the (now empty) active layer copies transparent.
        s.run_script("SetCopySource(Layer); Copy()").unwrap();
        let (clip, _) = s.clipboard.clone().unwrap();
        assert_eq!(clip.get(2, 2), Rgba8::TRANSPARENT);
    }

    /// Diagonal neighbors (2026-09-16): a one-pixel diagonal wall seals a 4-connected fill /
    /// color selection and lets the 8-connected one through; Repeat re-fills with the
    /// connectivity frozen at the tap, not the live chip.
    #[test]
    fn diagonal_neighbors_fill_select_and_repeat() {
        let wall = |s: &mut Session| {
            s.settings.primary = Rgba8::BLACK;
            s.tool = ToolKind::Pencil;
            for i in 0..8 {
                s.tap(i, 7 - i);
            }
        };
        // Bucket, via the DSL to cover the parse path.
        let mut s = Session::new(8, 8);
        wall(&mut s);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tool = ToolKind::Bucket;
        s.tap(0, 0);
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::rgb(255, 0, 0));
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::TRANSPARENT, "default: 4-connected, sealed");
        assert!(s.doc.undo());
        s.run_script("SetDiagonal(true)").unwrap();
        s.tap(0, 0);
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::rgb(255, 0, 0), "diagonal: the fill crosses the wall's corners");
        assert_eq!(s.pixel(0, 0, 3, 4), Rgba8::BLACK, "the wall is untouched");
        // Repeat freezes the connectivity of the tap: a 4-connected fill repeated under a live
        // Diagonal chip stays 4-connected.
        let mut s = Session::new(8, 8);
        wall(&mut s);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tool = ToolKind::Bucket;
        s.tap(0, 0); // 4-connected, arms Repeat
        assert!(s.doc.undo());
        s.run_script("SetDiagonal(true); Repeat()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::rgb(255, 0, 0), "Repeat re-filled");
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::TRANSPARENT, "Repeat kept the tap's 4-connectivity");
        // Select by color.
        let mut s = Session::new(8, 8);
        wall(&mut s);
        s.tool = ToolKind::SelectByColor;
        s.tap(0, 0);
        // (Also the gutter-leak regression: the flood used to walk around the wall through the
        // transparent gutter and select the far side.)
        assert!(SelCanvas(&s).get(0, 0) && !SelCanvas(&s).get(7, 7), "default: sealed");
        s.run_script("SetDiagonal(true)").unwrap();
        s.tap(0, 0);
        assert!(SelCanvas(&s).get(7, 7), "diagonal: the selection crosses the corners");
        assert!(!SelCanvas(&s).get(3, 4), "the wall is not selected");
        s.run_script("SetDiagonal(false)").unwrap();
        s.tap(0, 0);
        assert!(!SelCanvas(&s).get(7, 7), "and back");
    }

    #[test]
    fn precision_select_by_color_selects_at_reticle() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.tool = ToolKind::Pencil;
        s.tap(2, 2);
        s.tap(5, 5); // same color, NOT contiguous with (2,2)
        s.tool = ToolKind::SelectByColor;
        s.set_cursor(2, 2);
        s.select_color_cursor(); // contiguous default: only the (2,2) region
        let sel = SelCanvas(&s);
        assert!(sel.get(2, 2));
        assert!(!sel.get(5, 5), "contiguous select stops at the gap");
        assert!(!sel.get(3, 3), "background isn't selected");
        // global (non-contiguous) picks up both green pixels — via the DSL to cover the parse path
        s.settings.contiguous = false;
        s.run_script("SelectColorCursor()").unwrap();
        assert!(SelCanvas(&s).get(2, 2) && SelCanvas(&s).get(5, 5));
        // each press was one undo step over the selection
        assert!(s.doc.undo());
        assert!(!SelCanvas(&s).get(5, 5) && SelCanvas(&s).get(2, 2));
        assert!(s.doc.undo());
        assert!(s.doc.selection.is_none());
    }

    #[test]
    fn precision_bucket_fills_at_reticle() {
        let mut s = Session::new(8, 8);
        // a full-height green wall at x=3 splits the canvas into two disconnected regions
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.tool = ToolKind::Pencil;
        for y in 0..8 {
            s.tap(3, y);
        }
        s.settings.primary = Rgba8::rgb(200, 0, 0);
        s.tool = ToolKind::Bucket;
        s.set_cursor(1, 1);
        s.run_script("FillCursor()").unwrap(); // via the DSL to cover the parse path
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::rgb(200, 0, 0));
        assert_eq!(s.pixel(0, 0, 0, 7), Rgba8::rgb(200, 0, 0), "whole left region filled");
        assert_eq!(s.pixel(0, 0, 3, 4), Rgba8::rgb(0, 200, 0), "wall untouched");
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::TRANSPARENT, "contiguous fill stops at the wall");
        // the press was ONE undo step
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 3, 4), Rgba8::rgb(0, 200, 0), "undo reverts only the fill");
    }

    #[test]
    fn merge_down_composites_and_removes() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(200, 0, 0); // bottom layer: red
        s.tap(1, 1);
        s.tap(2, 2);
        s.run_script("AddLayer()").unwrap();
        s.settings.primary = Rgba8::rgb(0, 200, 0); // top layer: green
        s.tap(2, 2); // covers a red pixel
        s.tap(3, 3); // lands on empty below
        s.run_script("MergeDown(1)").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        assert_eq!(s.doc.active_frame().active_layer, 0);
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::rgb(200, 0, 0), "below-only pixel untouched");
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(0, 200, 0), "opaque top wins");
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::rgb(0, 200, 0), "top-only pixel lands below");
        // ONE undo restores both layers and the below layer's covered pixel
        assert!(s.doc.undo());
        assert_eq!(s.doc.active_frame().layers.len(), 2);
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(200, 0, 0));
        assert_eq!(s.pixel(0, 1, 2, 2), Rgba8::rgb(0, 200, 0));
    }

    #[test]
    fn merge_down_opacity_visibility_and_guards() {
        let mut s = Session::new(4, 4);
        s.settings.primary = Rgba8::rgb(100, 100, 100);
        s.tap(0, 0);
        s.run_script("AddLayer()").unwrap();
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        // the source layer's opacity blends exactly like the compositor
        s.run_script("SetLayerOpacity(1, 128); MergeDown(1)").unwrap();
        let expect = crate::color::over_opacity(Rgba8::WHITE, Rgba8::rgb(100, 100, 100), 128);
        assert_eq!(s.pixel(0, 0, 0, 0), expect);
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        // bottom layer: no-op
        s.merge_down(0);
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        // an invisible source merges as a plain remove (contributes no pixels)
        s.run_script("AddLayer()").unwrap();
        s.settings.primary = Rgba8::rgb(0, 0, 250);
        s.tap(1, 1);
        s.run_script("SetLayerVisible(1, false); MergeDown(1)").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT);
        // a locked layer below refuses the merge (its pixels are protected)
        s.run_script("AddLayer()").unwrap();
        s.tap(1, 1);
        s.run_script("SetLayerLocked(0, true); MergeDown(1)").unwrap();
        assert_eq!(s.doc.active_frame().layers.len(), 2);
    }

    #[test]
    fn set_layer_blend_is_one_undo_step_and_equality_skips() {
        let mut s = Session::new(4, 4);
        s.run_script("SetLayerBlend(0, Multiply)").unwrap();
        assert_eq!(s.doc.active_frame().layers[0].blend, BlendMode::Multiply);
        // Re-selecting the current mode records nothing.
        s.run_script("SetLayerBlend(0, Multiply)").unwrap();
        assert!(s.doc.undo(), "the first set is one undo step");
        assert_eq!(s.doc.active_frame().layers[0].blend, BlendMode::Normal);
        assert!(!s.doc.undo(), "no duplicate step was recorded");
        // An unknown token errors (strict DSL); an out-of-range index is a no-op.
        assert!(s.run_script("SetLayerBlend(0, Divide)").is_err());
        s.run_script("SetLayerBlend(9, Screen)").unwrap();
        assert!(!s.doc.undo());
    }

    #[test]
    fn preview_layer_blend_records_no_undo() {
        let mut s = Session::new(4, 4);
        s.run_script("PreviewLayerBlend(0, Screen)").unwrap();
        assert_eq!(s.doc.active_frame().layers[0].blend, BlendMode::Screen);
        assert!(!s.doc.undo(), "preview is a direct mutation, not an undo step");
    }

    #[test]
    fn merge_down_bakes_blend() {
        let mut s = Session::new(4, 4);
        s.settings.primary = Rgba8::rgb(100, 100, 100);
        s.tap(0, 0);
        s.run_script("AddLayer()").unwrap();
        s.settings.primary = Rgba8::rgb(200, 200, 200);
        s.tap(0, 0);
        // The source's blend AND opacity bake exactly like the compositor.
        s.run_script("SetLayerBlend(1, Multiply); SetLayerOpacity(1, 200); MergeDown(1)").unwrap();
        let expect = crate::color::composite(
            BlendMode::Multiply,
            Rgba8::rgb(200, 200, 200),
            Rgba8::rgb(100, 100, 100),
            200,
        );
        assert_eq!(s.pixel(0, 0, 0, 0), expect);
        assert_eq!(s.doc.active_frame().layers.len(), 1);
        // One undo restores the two-layer stack with the blend intact.
        assert!(s.doc.undo());
        assert_eq!(s.doc.active_frame().layers.len(), 2);
        assert_eq!(s.doc.active_frame().layers[1].blend, BlendMode::Multiply);
    }

    #[test]
    fn bucket_all_layers_bounds_region_by_composite() {
        let mut s = Session::new(8, 8);
        let o = s.doc.origin();
        for y in 0..8 {
            s.doc.active_frame_mut().layers[0].pixels.set(o.x + 4, o.y + y, Rgba8::BLACK); // wall (canvas x=4)
        }
        let top = s.doc.new_layer("top");
        s.doc.active_frame_mut().layers.push(top);
        s.doc.active_frame_mut().active_layer = 1; // empty active layer on top

        s.tool = ToolKind::Bucket;
        s.settings.primary = Rgba8::WHITE;

        // All layers ON: the composited wall bounds the fill (region = left of x=4).
        s.settings.fill_all_layers = true;
        s.tap(0, 0);
        assert_eq!(s.pixel(0, 1, 3, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 4, 0), Rgba8::TRANSPARENT, "stops at the composited wall");
        assert_eq!(s.pixel(0, 1, 5, 0), Rgba8::TRANSPARENT, "right of the wall is a separate region");

        // All layers OFF: only the (empty) active layer decides, so the wall is invisible and the
        // fill crosses x=4.
        s.doc.undo();
        s.settings.fill_all_layers = false;
        s.tap(0, 0);
        assert_eq!(s.pixel(0, 1, 4, 0), Rgba8::WHITE, "active layer has no wall, so the fill crosses x=4");
        assert_eq!(s.pixel(0, 1, 5, 0), Rgba8::WHITE);
    }

    #[test]
    fn rotate_90_swaps_dims_and_is_undoable() {
        let mut s = Session::new(16, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(15, 0); // top-right of a 16x8 canvas
        let before = s.doc.content_hash();
        s.rotate(1); // 90° CW
        assert_eq!(s.size(), (8, 16));
        // top-right (15,0) → after 90°cw at (oh-1-0, 15)=(7,15)
        assert_eq!(s.pixel(0, 0, 7, 15), Rgba8::WHITE);
        assert!(s.doc.undo());
        assert_eq!(s.size(), (16, 8));
        assert_eq!(s.doc.content_hash(), before);
    }

    #[test]
    fn rotate_four_times_is_identity() {
        let mut s = Session::new(12, 12);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 5);
        let h = s.doc.content_hash();
        for _ in 0..4 {
            s.rotate(1);
        }
        assert_eq!(s.size(), (12, 12));
        assert_eq!(s.doc.content_hash(), h);
    }

    #[test]
    fn crop_canvas_crops_every_frame_and_layer_in_one_undo_step() {
        let mut s = Session::new(32, 32);
        s.settings.primary = Rgba8::WHITE;
        s.tap(10, 10); // frame 0, layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(12, 12); // frame 0, layer 1
        s.add_frame();
        s.tap(9, 9); // frame 1
        s.crop_canvas(8, 8, 8, 8);
        assert_eq!(s.size(), (8, 8));
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 4, 4), Rgba8::new(255, 0, 0, 255));
        assert_eq!(s.pixel(1, 0, 1, 1), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.undo()); // ONE step restores everything
        assert_eq!(s.size(), (32, 32));
        assert_eq!(s.pixel(0, 0, 10, 10), Rgba8::WHITE);
        assert_eq!(s.pixel(1, 0, 9, 9), Rgba8::new(255, 0, 0, 255));
    }

    #[test]
    fn crop_canvas_clips_and_ignores_no_ops() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(15, 15);
        // Whole canvas → no-op, no undo step.
        s.crop_canvas(0, 0, 16, 16);
        assert_eq!(s.size(), (16, 16));
        assert!(s.doc.undo()); // the next undo reverts the tap itself: no crop step was added
        assert_eq!(s.pixel(0, 0, 15, 15).a, 0);
        assert!(s.doc.redo());
        assert_eq!(s.pixel(0, 0, 15, 15), Rgba8::WHITE);
        // Overshooting rect is clipped to the canvas.
        s.crop_canvas(8, 8, 100, 100);
        assert_eq!(s.size(), (8, 8));
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::WHITE);
        assert!(s.doc.undo());
        // Fully outside → no-op.
        s.crop_canvas(16, 16, 4, 4);
        assert_eq!(s.size(), (16, 16));
        s.crop_canvas(4, 4, 0, 3);
        assert_eq!(s.size(), (16, 16));
        // The DSL spelling.
        s.run_script("CropCanvas(4, 4, 4, 4)").unwrap();
        assert_eq!(s.size(), (4, 4));
        assert!(s.doc.undo());
        assert_eq!(s.size(), (16, 16));
    }

    #[test]
    fn crop_canvas_consumes_the_selection() {
        let mut s = Session::new(16, 16);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 2), (6, 6)]);
        assert!(s.doc.selection.is_some());
        s.crop_canvas(1, 1, 8, 8);
        assert!(s.doc.selection.is_none());
        assert!(s.doc.undo());
        assert!(s.doc.selection.is_some());
    }

    // ---- ScaleImage (ADR 0052) ----

    #[test]
    fn scale_image_doubles_every_frame_and_layer_in_one_undo_step() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 2);
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(7, 7);
        s.add_frame();
        s.settings.primary = Rgba8::new(0, 0, 255, 255);
        s.tap(0, 0);
        s.scale_image(16, 16, false);
        assert_eq!(s.size(), (16, 16));
        // 2x nearest is exact 2x2 block replication, on every frame and layer.
        for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            assert_eq!(s.pixel(0, 0, 2 + dx, 4 + dy), Rgba8::WHITE);
            assert_eq!(s.pixel(0, 1, 14 + dx, 14 + dy), Rgba8::new(255, 0, 0, 255));
        }
        assert_eq!(s.pixel(0, 0, 4, 4).a, 0);
        assert_eq!(s.pixel(0, 0, 1, 4).a, 0);
        let last = s.doc.frames[1].layers.len() - 1;
        assert_eq!(s.pixel(1, last, 1, 1), Rgba8::new(0, 0, 255, 255));
        assert_eq!(s.pixel(1, last, 2, 2).a, 0);
        // One undo step restores the size and the pixels.
        assert!(s.doc.undo());
        assert_eq!(s.size(), (8, 8));
        assert_eq!(s.pixel(0, 0, 1, 2), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 7, 7), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.redo());
        assert_eq!(s.size(), (16, 16));
        assert_eq!(s.pixel(0, 0, 3, 5), Rgba8::WHITE);
    }

    #[test]
    fn scale_image_up_then_down_is_lossless() {
        let mut s = Session::new(12, 9);
        s.run_script("FillNoise(7)").unwrap();
        let before = s.doc.content_hash();
        s.scale_image(36, 27, false);
        assert_eq!(s.size(), (36, 27));
        assert_ne!(s.doc.content_hash(), before);
        s.scale_image(12, 9, false);
        assert_eq!(s.doc.content_hash(), before, "3x up then 3x down samples block centers");
    }

    #[test]
    fn scale_image_stretches_axes_independently_and_clamps() {
        let mut s = Session::new(4, 4);
        s.settings.primary = Rgba8::WHITE;
        s.tap(3, 0);
        s.scale_image(8, 4, false);
        assert_eq!(s.size(), (8, 4));
        assert_eq!(s.pixel(0, 0, 6, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 5, 0).a, 0);
        assert_eq!(s.pixel(0, 0, 6, 1).a, 0);
        // Same size is a no-op without an undo step; out-of-range sizes clamp.
        s.scale_image(8, 4, true);
        assert!(s.doc.undo());
        assert_eq!(s.size(), (4, 4));
        s.scale_image(0, 9999, false);
        assert_eq!(s.size(), (crate::geom::MIN_DIM, crate::geom::MAX_DIM));
    }

    #[test]
    fn scale_image_scales_the_gutter_and_clears_the_selection() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(7, 3);
        // Park the pixel off-canvas (x = 9), then scale: it must come back from x = 18..19.
        s.run_script("NudgeLayers(2, 0)").unwrap();
        assert_eq!(s.content_bounds(), None);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 2), (6, 6)]);
        assert!(s.doc.selection.is_some());
        s.scale_image(16, 16, false);
        assert!(s.doc.selection.is_none());
        assert_eq!(s.content_bounds(), None);
        s.run_script("NudgeLayers(-4, 0)").unwrap();
        assert_eq!(s.content_bounds(), Some(IRect::new(14, 6, 2, 2)));
        // Undo the nudge and the scale: the selection returns with the old geometry.
        assert!(s.doc.undo());
        assert!(s.doc.undo());
        assert_eq!(s.size(), (8, 8));
        assert!(s.doc.selection.is_some());
    }

    #[test]
    fn scale_image_clean_edge_only_when_upscaling() {
        // A diagonal staircase: cleanEdge reconstructs it differently from block replication.
        let script = "SelectTool(Pencil)
SetPrimaryColor(#FFFFFFFF)
Tap(1,1)
Tap(2,2)
Tap(3,3)
Tap(4,4)
Tap(5,5)";
        let run = |verb: &str| {
            let mut s = Session::new(8, 8);
            s.run_script(script).unwrap();
            s.run_script(verb).unwrap();
            (s.size(), s.doc.content_hash())
        };
        let (size, nn) = run("ScaleImage(32, 32)");
        assert_eq!(size, (32, 32));
        assert_eq!(run("ScaleImage(32, 32, false)").1, nn);
        assert_ne!(run("ScaleImage(32, 32, true)").1, nn, "cleanEdge smooths the staircase");
        // Any shrinking axis forces nearest: cleanEdge is not a minifier.
        assert_eq!(run("ScaleImage(32, 4, true)").1, run("ScaleImage(32, 4)").1);
        assert_eq!(run("ScaleImage(4, 4, true)").1, run("ScaleImage(4, 4, false)").1);
    }

    #[test]
    fn content_bounds_unions_frames_and_layers_within_the_canvas() {
        let mut s = Session::new(32, 32);
        assert_eq!(s.content_bounds(), None);
        s.settings.primary = Rgba8::WHITE;
        s.tap(10, 12);
        assert_eq!(s.content_bounds(), Some(IRect::new(10, 12, 1, 1)));
        s.add_layer();
        s.tap(20, 5);
        s.add_frame();
        s.tap(3, 30);
        assert_eq!(s.content_bounds(), Some(IRect::new(3, 5, 18, 26)));
        // Gutter content (nudged off-canvas) does not count.
        let mut g = Session::new(8, 8);
        g.settings.primary = Rgba8::WHITE;
        g.tap(0, 0);
        g.nudge_layers(-1, 0);
        assert_eq!(g.content_bounds(), None);
    }

    #[test]
    fn layer_bounds_frames_one_layers_own_pixels() {
        let mut s = Session::new(32, 32);
        assert_eq!(s.layer_bounds(0, 0), None, "an empty layer");
        s.settings.primary = Rgba8::WHITE;
        s.tap(10, 12);
        s.tap(13, 20);
        s.add_layer();
        s.tap(2, 3);
        assert_eq!(s.layer_bounds(0, 0), Some(IRect::new(10, 12, 4, 9)));
        assert_eq!(s.layer_bounds(0, 1), Some(IRect::new(2, 3, 1, 1)));
        assert_eq!(s.layer_bounds(0, 2), None, "no such layer");
        assert_eq!(s.layer_bounds(1, 0), None, "no such frame");
        // The gutter counts, and an Effect does not: the box is where the pixels are stored.
        s.nudge_layers(-3, 0);
        assert_eq!(s.layer_bounds(0, 1), Some(IRect::new(-1, 3, 1, 1)));
        s.run_script("AddEffect(0,transform,16,16,5,0,2000,2000,0,0,0,none,plain,1000)").unwrap();
        assert_eq!(s.layer_bounds(0, 0), Some(IRect::new(10, 12, 4, 9)));
    }

    #[test]
    fn crop_to_selection_resizes() {
        let mut s = Session::new(32, 32);
        s.settings.primary = Rgba8::WHITE;
        s.tap(10, 10);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(8, 8), (15, 15)]);
        s.crop_to_selection();
        assert_eq!(s.size(), (8, 8));
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE); // (10,10) - (8,8)
        assert!(s.doc.undo());
        assert_eq!(s.size(), (32, 32));
    }

    #[test]
    fn resize_canvas_centered_and_undo() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.resize_canvas(32, 32, 1, 1);
        assert_eq!(s.size(), (32, 32));
        assert_eq!(s.pixel(0, 0, 8, 8), Rgba8::WHITE); // shifted by +8,+8
        assert!(s.doc.undo());
        assert_eq!(s.size(), (16, 16));
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE);
    }

    #[test]
    fn resize_canvas_nine_anchors() {
        // A bottom-right anchor keeps the bottom-right corner pixel at the corner when growing.
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(15, 15);
        s.resize_canvas(32, 32, 2, 2);
        assert_eq!(s.size(), (32, 32));
        assert_eq!(s.pixel(0, 0, 31, 31), Rgba8::WHITE);
        assert!(s.doc.undo());

        // A mixed anchor (right edge, vertical center): x shifts by the full delta, y by half.
        s.resize_canvas(32, 32, 2, 1);
        assert_eq!(s.pixel(0, 0, 31, 23), Rgba8::WHITE); // (15+16, 15+8)
        assert!(s.doc.undo());

        // The DSL direction names map to the same cells; legacy booleans still parse.
        s.run_script("ResizeCanvas(32, 32, BottomRight)").unwrap();
        assert_eq!(s.pixel(0, 0, 31, 31), Rgba8::WHITE);
        assert!(s.doc.undo());
        s.run_script("ResizeCanvas(32, 32, true)").unwrap(); // legacy: true = Center
        assert_eq!(s.pixel(0, 0, 23, 23), Rgba8::WHITE); // (15+8, 15+8)
    }

    #[test]
    fn flip_frame_flips_all_layers_in_one_undo_step() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(1, 0); // layer 1
        s.flip_frame(true);
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 6, 0), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 1, 0), Rgba8::new(255, 0, 0, 255));
    }

    #[test]
    fn rotate_frame_rotates_all_layers_in_one_undo_step() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(7, 0); // layer 1
        s.rotate_frame(2); // 180° about the center of the frame's content, the 8×1 top row (ADR 0070)
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 0, 0), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 7, 0), Rgba8::new(255, 0, 0, 255));
    }

    #[test]
    fn invert_frame_inverts_all_layers_in_one_undo_step() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(1, 0); // layer 1
        s.run_script("InvertFrame()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(0, 0, 0, 255)); // white → black
        assert_eq!(s.pixel(0, 1, 1, 0), Rgba8::new(0, 255, 255, 255)); // red → cyan
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 1, 0), Rgba8::new(255, 0, 0, 255));
    }

    #[test]
    fn hsv_frame_scope_previews_and_applies_to_all_layers() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(0, 255, 0, 255);
        s.tap(1, 0); // layer 1
        s.run_script("SelectTool(HsvShift)\nSetHsvShift(120, 0, 0)\nSetHsvScope(Frame)").unwrap();
        // The display previews BOTH layers shifted; the document still holds the originals.
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[0, 255, 0, 255]); // layer 0 at (0,0): red → green
        assert_eq!(&px[4..8], &[0, 0, 255, 255]); // layer 1 at (1,0): green → blue
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(255, 0, 0, 255));
        s.run_script("ApplyHsvShift()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(0, 255, 0, 255));
        assert_eq!(s.pixel(0, 1, 1, 0), Rgba8::new(0, 0, 255, 255));
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(255, 0, 0, 255));
        assert_eq!(s.pixel(0, 1, 1, 0), Rgba8::new(0, 255, 0, 255));
    }

    #[test]
    fn hsv_preview_is_display_only_until_apply() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(0, 0);
        s.run_script("SelectTool(HsvShift)\nSetHsvShift(120, 0, 0)").unwrap();
        // The display previews the shift (red → green) while the document still holds red.
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[0, 255, 0, 255]);
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(255, 0, 0, 255));
        // Apply commits it; with the shift zeroed again the display matches the document.
        s.run_script("ApplyHsvShift()\nSetHsvShift(0, 0, 0)").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(0, 255, 0, 255));
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[0, 255, 0, 255]);
    }

    // ---- Brightness/Contrast tool (the HSV tool's twin; closed-form oracle in color.rs) ----

    #[test]
    fn brightness_contrast_preview_is_display_only_until_apply() {
        let mut s = Session::new(8, 8);
        let orig = Rgba8::new(100, 150, 200, 255);
        s.settings.primary = orig;
        s.tap(0, 0);
        s.run_script("SelectTool(BrightnessContrast)\nSetBrightnessContrast(10, 1.5)").unwrap();
        // The display previews the adjustment while the document still holds the original.
        let want = crate::color::brightness_contrast(orig, 10, 1.5);
        assert_ne!(want, orig);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]);
        assert_eq!(s.pixel(0, 0, 0, 0), orig);
        // Apply commits it (one undo step); with the sliders reset the display matches the document.
        s.run_script("ApplyBrightnessContrast()\nSetBrightnessContrast(0, 1)").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), want);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]);
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 0, 0), orig);
    }

    #[test]
    fn brightness_contrast_frame_scope_previews_and_applies_to_all_layers() {
        let mut s = Session::new(8, 8);
        let c0 = Rgba8::new(100, 150, 200, 255);
        let c1 = Rgba8::new(30, 60, 90, 255);
        s.settings.primary = c0;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = c1;
        s.tap(1, 0); // layer 1
        s.run_script("SelectTool(BrightnessContrast)\nSetBrightnessContrast(-20, 0.5)\nSetBcScope(Frame)")
            .unwrap();
        let w0 = crate::color::brightness_contrast(c0, -20, 0.5);
        let w1 = crate::color::brightness_contrast(c1, -20, 0.5);
        // The display previews BOTH layers adjusted; the document still holds the originals.
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[w0.r, w0.g, w0.b, w0.a]);
        assert_eq!(&px[4..8], &[w1.r, w1.g, w1.b, w1.a]);
        assert_eq!(s.pixel(0, 0, 0, 0), c0);
        s.run_script("ApplyBrightnessContrast()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), w0);
        assert_eq!(s.pixel(0, 1, 1, 0), w1);
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), c0);
        assert_eq!(s.pixel(0, 1, 1, 0), c1);
    }

    // ---- Levels tool (the third adjustment sibling; LUT oracle + goldens in color.rs) ----

    #[test]
    fn levels_preview_is_display_only_until_apply() {
        let mut s = Session::new(8, 8);
        let orig = Rgba8::new(100, 150, 200, 255);
        s.settings.primary = orig;
        s.tap(0, 0);
        s.run_script("SelectTool(Levels)\nSetLevels(32, 2200, 224)").unwrap();
        // The display previews the adjustment while the document still holds the original.
        let lut = crate::color::levels_lut(32, 2200, 224);
        let want = crate::color::apply_levels_lut(orig, &lut);
        assert_ne!(want, orig);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]);
        assert_eq!(s.pixel(0, 0, 0, 0), orig);
        // Apply commits it (one undo step); with the pending triple reset to identity the
        // display matches the document.
        s.run_script("ApplyLevels()\nSetLevels(0, 1000, 255)").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), want);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]);
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 0, 0), orig);
    }

    #[test]
    fn levels_identity_preview_is_inert() {
        let mut s = Session::new(8, 8);
        let orig = Rgba8::new(100, 150, 200, 255);
        s.settings.primary = orig;
        s.tap(0, 0);
        // The identity triple is not a draft: the display shows the document as-is.
        s.run_script("SelectTool(Levels)\nSetLevels(0, 1000, 255)").unwrap();
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[orig.r, orig.g, orig.b, orig.a]);
    }

    #[test]
    fn levels_frame_scope_previews_and_applies_to_all_layers() {
        let mut s = Session::new(8, 8);
        let c0 = Rgba8::new(100, 150, 200, 255);
        let c1 = Rgba8::new(30, 60, 90, 255);
        s.settings.primary = c0;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = c1;
        s.tap(1, 0); // layer 1
        s.run_script("SelectTool(Levels)\nSetLevels(16, 2500, 240)\nSetLevelsScope(Frame)").unwrap();
        let lut = crate::color::levels_lut(16, 2500, 240);
        let w0 = crate::color::apply_levels_lut(c0, &lut);
        let w1 = crate::color::apply_levels_lut(c1, &lut);
        assert_ne!(w0, c0);
        // The display previews BOTH layers adjusted; the document still holds the originals.
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[w0.r, w0.g, w0.b, w0.a]);
        assert_eq!(&px[4..8], &[w1.r, w1.g, w1.b, w1.a]);
        assert_eq!(s.pixel(0, 0, 0, 0), c0);
        s.run_script("ApplyLevels()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), w0);
        assert_eq!(s.pixel(0, 1, 1, 0), w1);
        assert!(s.doc.undo()); // ONE step restores both layers
        assert_eq!(s.pixel(0, 0, 0, 0), c0);
        assert_eq!(s.pixel(0, 1, 1, 0), c1);
    }

    #[test]
    fn levels_layer_scope_respects_selection() {
        let mut s = Session::new(8, 8);
        let orig = Rgba8::new(100, 150, 200, 255);
        s.settings.primary = orig;
        s.tap(0, 0);
        s.tap(1, 0);
        // Select just (0,0), then adjust: preview and apply must clip to the selection.
        s.run_script("SelectTool(SelectRect)\nPointerDown(0,0)\nPointerUp()").unwrap();
        s.run_script("SelectTool(Levels)\nSetLevels(32, 2200, 224)").unwrap();
        let lut = crate::color::levels_lut(32, 2200, 224);
        let want = crate::color::apply_levels_lut(orig, &lut);
        assert_ne!(want, orig);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]); // (0,0) previews adjusted
        assert_eq!(&px[4..8], &[orig.r, orig.g, orig.b, orig.a]); // (1,0) untouched
        s.run_script("ApplyLevels()").unwrap();
        assert_eq!(s.pixel(0, 0, 0, 0), want);
        assert_eq!(s.pixel(0, 0, 1, 0), orig);
    }

    #[test]
    fn apply_resets_pending_settings_so_display_never_doubles() {
        // Apply* consumes the pending adjustment: the settings reset to identity inside the bake,
        // so a display read landing between Apply and the shell's own identity reset can never
        // composite the preview over the already-baked pixels. Regression: the app fetched exactly
        // such a doubled frame on every commit, and a decode race occasionally left it on screen.

        // Levels
        let mut s = Session::new(8, 8);
        let orig = Rgba8::new(100, 150, 200, 255);
        s.settings.primary = orig;
        s.tap(0, 0);
        s.run_script("SelectTool(Levels)\nSetLevels(32, 2200, 224)\nApplyLevels()").unwrap();
        assert_eq!(s.settings.levels, (0, 1000, 255));
        let lut = crate::color::levels_lut(32, 2200, 224);
        let want = crate::color::apply_levels_lut(orig, &lut);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]); // baked once, not previewed again

        // HSV — a doubled +120° hue shift would be unmistakable (red → green → blue)
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(0, 0);
        s.run_script("SelectTool(HsvShift)\nSetHsvShift(120, 0, 0)\nApplyHsvShift()").unwrap();
        assert_eq!(s.settings.hsv, (0.0, 0.0, 0.0));
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[0, 255, 0, 255]);

        // Brightness/Contrast
        let mut s = Session::new(8, 8);
        s.settings.primary = orig;
        s.tap(0, 0);
        s.run_script("SelectTool(BrightnessContrast)\nSetBrightnessContrast(10, 1.5)\nApplyBrightnessContrast()")
            .unwrap();
        assert_eq!(s.settings.bc, (0, 1.0));
        let want = crate::color::brightness_contrast(orig, 10, 1.5);
        let px = s.display_bytes(false, false, false);
        assert_eq!(&px[0..4], &[want.r, want.g, want.b, want.a]);
    }

    // ---- Rotate tool: layer/selection-scoped rotation + free-angle draft (session/canvas.rs) ----

    #[test]
    fn rotate_layer_90_square_lossless_and_4x_identity() {
        let mut s = Session::new(12, 12);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 5);
        s.tap(0, 0); // art that spans the canvas turns about the canvas center (ADR 0070)
        s.tap(11, 11);
        let h = s.doc.content_hash();
        s.rotate_layer(1); // 90° CW about the canvas center — NO resize (unlike `rotate`)
        assert_eq!(s.size(), (12, 12));
        assert_eq!(s.pixel(0, 0, 6, 2), Rgba8::WHITE); // (2,5) → (n-1-y, x) = (6,2)
        assert_eq!(s.pixel(0, 0, 2, 5), Rgba8::TRANSPARENT);
        for _ in 0..3 {
            s.rotate_layer(1);
        }
        assert_eq!(s.size(), (12, 12));
        assert_eq!(s.doc.content_hash(), h, "four 90° layer rotations are the identity on a square canvas");
    }

    #[test]
    fn rotate_layer_touches_active_layer_only() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 1); // layer 0 (the default active layer)
        s.add_layer(); // appended and made active (index 1)
        s.tap(3, 3); // layer 1: an L in the box x 3..=5, y 3..=7
        s.tap(3, 7);
        s.tap(5, 7);
        s.rotate_layer(2); // 180° about the center of that box, not of the canvas (ADR 0070)
        assert_eq!(s.size(), (16, 16), "a layer rotation never resizes the canvas");
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::WHITE, "the inactive layer is untouched");
        assert_eq!(s.pixel(0, 1, 5, 3), Rgba8::WHITE, "(3,7) → (5,3): the L turned inside its own box");
        assert_eq!(s.pixel(0, 1, 5, 7), Rgba8::WHITE, "(3,3) → (5,7)");
        assert_eq!(s.pixel(0, 1, 3, 7), Rgba8::TRANSPARENT);
    }

    /// ADR 0070: with no selection the pivot is the center of what is drawn, so art in a corner
    /// turns where it stands instead of swinging around the canvas center.
    #[test]
    fn rotate_pivots_on_the_content_not_the_canvas() {
        // One pixel is its own center: no turn moves it, in either scope, button or Angle draft.
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 3);
        let h = s.doc.content_hash();
        s.rotate_layer(1);
        s.rotate_frame(1);
        s.run_script("RotateDraftBegin(); RotateDraftSetAngle(700); RotateDraftCommit()").unwrap();
        assert_eq!(s.doc.content_hash(), h, "a lone pixel turns in place");

        // A 5×3 block in a corner: a quarter turn makes it 3×5 around the same center (3.5, 2.5).
        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(1,1,5,3); ShapeCommit()").unwrap();
        s.run_script("RotateDraftBegin()").unwrap();
        assert_eq!(s.rotate_draft_rect(), Some(IRect::new(1, 1, 5, 3)), "the handle box is the content's");
        assert_eq!(s.rotate_draft_pivot2(), Some((7, 5)), "its center, in half pixels");
        s.run_script("RotateDraftCancel()").unwrap();
        s.rotate_layer(1);
        let b = s.doc.active_frame().active_layer().pixels.opaque_bounds().unwrap();
        let o = s.doc.origin();
        assert_eq!((b.x - o.x, b.y - o.y, b.w, b.h), (2, 0, 3, 5));
        for _ in 0..3 {
            s.rotate_layer(1);
        }
        let b = s.doc.active_frame().active_layer().pixels.opaque_bounds().unwrap();
        assert_eq!((b.x - o.x, b.y - o.y, b.w, b.h), (1, 1, 5, 3), "four quarter turns bring it home");

        // An alpha-1 pixel counts toward the box; an empty layer opens no draft (ADR 0079).
        let mut s = Session::new(16, 16);
        s.run_script("SetPrimaryColor(#ffffff); Tap(2,2); SetPrimaryColor(#ffffff01); Tap(9,2); RotateDraftBegin()").unwrap();
        assert_eq!(s.rotate_draft_rect(), Some(IRect::new(2, 2, 8, 1)));
        s.run_script("RotateDraftCancel(); AddLayer(); RotateDraftBegin()").unwrap();
        assert_eq!(s.rotate_draft_rect(), None, "an empty layer: nothing to turn");

        // Frame scope: the box around every layer's content.
        s.run_script("RotateDraftCancel(); SetPrimaryColor(#ff0000); Tap(4,7); RotateDraftBeginFrame()").unwrap();
        assert_eq!(s.rotate_draft_rect(), Some(IRect::new(2, 2, 8, 6)));
    }

    #[test]
    fn rotate_layer_selection_rotates_pixels_and_mask_about_bbox_center() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 4); // left end of a wide bar
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 4), (7, 5)]); // a 6×2 selection, bbox center (5,5)
        s.rotate_layer(1); // 90° CW about the bbox center

        // The pixel rotates with the selection (wide bar → tall bar).
        assert_eq!(s.pixel(0, 0, 5, 2), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 2, 4), Rgba8::TRANSPARENT);

        // The mask rotated too: the 6×2 region became a 2×6 region (x∈[4,6), y∈[2,8)).
        let sel = SelCanvas(&s);
        assert!(sel.get(5, 2) && sel.get(4, 7), "rotated tall-bar cells are selected");
        assert!(!sel.get(2, 4) && !sel.get(7, 4), "original wide-bar-only cells are deselected");
    }

    #[test]
    fn rotate_layer_90_nonsquare_turns_small_art_in_place() {
        let mut s = Session::new(32, 16); // non-square
        s.settings.primary = Rgba8::WHITE;
        s.tap(16, 8); // the two ends of a 16×1 bar, box center (24, 8.5)
        s.tap(31, 8);
        s.rotate_layer(1);
        assert_eq!(s.size(), (32, 16));
        // The bar stands up around its own center and stays on the canvas (ADR 0070). Its
        // center is between two rows, so the turned bar sits half a pixel to one side.
        assert_eq!(s.pixel(0, 0, 24, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 24, 15), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 16, 8), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 31, 8), Rgba8::TRANSPARENT);
    }

    #[test]
    fn rotate_layer_90_nonsquare_clips_to_canvas() {
        let mut s = Session::new(32, 16); // non-square
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // art that spans the canvas turns about the canvas center
        s.tap(31, 15);
        s.tap(16, 8); // near the center — stays on-canvas
        s.tap(31, 8); // far edge — rotates off the (now taller-than-wide) footprint
        s.rotate_layer(1);
        assert_eq!(s.size(), (32, 16), "rotate about center + clip never resizes a non-square canvas");
        assert_eq!(s.pixel(0, 0, 15, 8), Rgba8::WHITE, "the central pixel lands back on-canvas");
        assert_eq!(s.pixel(0, 0, 31, 8), Rgba8::TRANSPARENT, "the edge pixel rotated off-canvas (clipped)");
    }

    #[test]
    fn rotate_draft_begin_set_commit_single_undo_rotated_pixels() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 8);
        s.tap(13, 8); // a 12×1 bar: box center (8, 8.5)
        let h0 = s.doc.content_hash();
        s.rotate_draft_begin();
        assert_eq!(s.doc.content_hash(), h0, "the draft is non-destructive while open");
        s.rotate_draft_set_angle((std::f32::consts::FRAC_PI_2 * 1000.0) as i32); // 90° CW
        s.rotate_draft_commit();
        assert_eq!(s.pixel(0, 0, 8, 2), Rgba8::WHITE); // (2,8) about (8, 8.5) → (8,2)
        assert_eq!(s.pixel(0, 0, 8, 13), Rgba8::WHITE); // (13,8) → (8,13)
        assert!(s.doc.undo(), "the commit is one undo step");
        assert_eq!(s.doc.content_hash(), h0, "a single undo restores the pre-rotation document");
    }

    #[test]
    fn rotate_draft_pi_matches_rotate_layer_2() {
        let build = || {
            let mut s = Session::new(20, 12);
            s.settings.primary = Rgba8::WHITE;
            s.tap(3, 4);
            s.tap(15, 9);
            s
        };
        let mut quarter = build();
        quarter.rotate_layer(2);
        let mut draft = build();
        draft.rotate_draft_begin();
        draft.rotate_draft_set_angle((std::f32::consts::PI * 1000.0) as i32);
        draft.rotate_draft_commit();
        assert_eq!(quarter.doc.content_hash(), draft.doc.content_hash(), "180° draft == quarter-turn ×2");
    }

    #[test]
    fn rotate_draft_cancel_is_nondestructive() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(4, 4);
        let h0 = s.doc.content_hash();
        s.rotate_draft_begin();
        s.rotate_draft_set_angle((std::f32::consts::FRAC_PI_4 * 1000.0) as i32); // 45°
        s.rotate_draft_cancel();
        assert_eq!(s.doc.content_hash(), h0, "cancel leaves the document exactly as it was");
        assert!(s.rotate_draft_rect().is_none(), "no draft remains after cancel");
    }

    #[test]
    fn rotate_draft_frame_scope_rotates_all_layers_one_undo() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // layer 0
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(7, 0); // layer 1
        let h0 = s.doc.content_hash();
        s.rotate_draft_begin_frame();
        assert_eq!(s.doc.content_hash(), h0, "the draft is non-destructive while open");
        s.rotate_draft_set_angle((std::f32::consts::PI * 1000.0) as i32); // 180°
        s.rotate_draft_commit();
        // About the center of the frame's content, the 8×1 top row (ADR 0070).
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 0, 0), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.undo(), "the commit is one undo step");
        assert_eq!(s.doc.content_hash(), h0, "a single undo restores both layers");
    }

    #[test]
    fn rotate_draft_frame_scope_dsl_ignores_selection_and_clears_it_on_commit() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(7, 0);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(1, 1), (3, 3)]);
        assert!(s.doc.selection.is_some());
        let h0 = s.doc.content_hash();

        // Cancel is non-destructive and keeps the selection.
        s.run_script("RotateDraftBeginFrame()\nRotateDraftSetAngle(785)\nRotateDraftCancel()").unwrap();
        assert_eq!(s.doc.content_hash(), h0, "cancel leaves the document exactly as it was");
        assert!(s.doc.selection.is_some(), "cancel keeps the selection");

        // Commit rotates ALL layers (not just the selected pixels) and clears the selection,
        // matching the quarter-turn RotateFrame policy. (3141 mrad ≈ 180°.)
        s.run_script("RotateDraftBeginFrame()\nRotateDraftSetAngle(3141)\nRotateDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 0, 0), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.selection.is_none(), "frame-scope commit clears the selection");
        assert!(s.doc.undo(), "one undo step");
        assert!(s.doc.selection.is_some(), "undo restores the pre-commit selection");
    }

    /// A 12×12 45° staircase (white iff y ≥ x) — the sprite shape cleanEdge visibly reworks.
    fn staircase_session() -> Session {
        let mut s = Session::new(12, 12);
        s.settings.primary = Rgba8::WHITE;
        for y in 0..12 {
            for x in 0..=y {
                s.tap(x, y);
            }
        }
        s
    }

    #[test]
    fn clean_edge_quarter_turns_match_nn() {
        // Quarter turns stay lossless under cleanEdge (identity at exact cell centers), so the
        // 90°/180° buttons inheriting the default-on setting is invisible.
        for q in 1..=3u8 {
            let mut on = staircase_session();
            on.set_clean_edge(true);
            on.rotate_layer(q);
            let mut off = staircase_session();
            off.set_clean_edge(false);
            off.rotate_layer(q);
            assert_eq!(on.doc.content_hash(), off.doc.content_hash(), "q={q}");
        }
    }

    #[test]
    fn clean_edge_free_angle_differs_and_adds_no_colors() {
        let commit = |clean: bool| {
            let mut s = staircase_session();
            s.set_clean_edge(clean);
            s.rotate_draft_begin();
            s.rotate_draft_set_angle(785); // ~45°
            s.rotate_draft_commit();
            s
        };
        let ce = commit(true);
        let nn = commit(false);
        assert_ne!(ce.doc.content_hash(), nn.doc.content_hash(), "cleanEdge must rework a free angle");
        // Palette-preserving: cleanEdge never blends — only the sprite color or holes appear.
        for y in 0..12 {
            for x in 0..12 {
                let p = ce.pixel(0, 0, x, y);
                assert!(p == Rgba8::WHITE || p.a == 0, "invented color {p:?} at ({x},{y})");
            }
        }
    }

    #[test]
    fn clean_edge_selection_rotation_mask_matches_nn() {
        // The rotated marquee follows the region, not pixel colors, so it is algorithm-independent.
        let build = |clean: bool| {
            let mut s = staircase_session();
            s.set_clean_edge(clean);
            s.tool = ToolKind::SelectRect;
            s.stroke_path(&[(1, 2), (7, 9)]);
            s.rotate_draft_begin();
            s.rotate_draft_set_angle(600);
            s.rotate_draft_commit();
            s
        };
        let ce = build(true);
        let nn = build(false);
        let a = ce.doc.selection.as_ref().expect("cleanEdge keeps the rotated marquee");
        let b = nn.doc.selection.as_ref().expect("NN keeps the rotated marquee");
        assert_eq!(a.bounds(), b.bounds());
        let bb = a.bounds().unwrap();
        for y in bb.y..bb.y + bb.h as i32 {
            for x in bb.x..bb.x + bb.w as i32 {
                assert_eq!(a.get(x, y), b.get(x, y), "marquee diverged at ({x},{y})");
            }
        }
    }

    #[test]
    fn set_clean_edge_dsl_and_mid_draft_live_update() {
        let mut s = staircase_session();
        s.run_script("SetCleanEdge(true)\nSetCleanEdgeWidth(707)").unwrap();
        assert!(s.settings.clean_edge);
        assert!((s.settings.clean_edge_width - 0.707).abs() < 1e-6);

        // SetCleanEdge* mid-draft updates the OPEN draft (like RotateDraftSetAngle): turning it
        // off after begin must commit a pure nearest-neighbor result.
        let mut a = staircase_session();
        a.run_script(
            "SetCleanEdge(true)\nRotateDraftBegin()\nRotateDraftSetAngle(524)\nSetCleanEdge(false)\nRotateDraftCommit()",
        )
        .unwrap();
        let mut b = staircase_session();
        b.set_clean_edge(false);
        b.rotate_draft_begin();
        b.rotate_draft_set_angle(524);
        b.rotate_draft_commit();
        assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "mid-draft toggle must take effect");
    }

    #[test]
    fn clean_edge_width_clamps() {
        let mut s = Session::new(4, 4);
        s.set_clean_edge_width(-100);
        assert_eq!(s.settings.clean_edge_width, 0.0);
        s.set_clean_edge_width(5000);
        assert_eq!(s.settings.clean_edge_width, 2.0);
        s.set_clean_edge_width(707);
        assert!((s.settings.clean_edge_width - 0.707).abs() < 1e-6);

        // The 0–2 user range saturates to the sampler's internal [0.45, 1.142] band (like the
        // reference site's slider extremes).
        let commit = |thousandths: i32| {
            let mut s = staircase_session();
            s.set_clean_edge(true);
            s.set_clean_edge_width(thousandths);
            s.rotate_draft_begin();
            s.rotate_draft_set_angle(524);
            s.rotate_draft_commit();
            s.doc.content_hash()
        };
        assert_eq!(commit(0), commit(450));
        assert_eq!(commit(2000), commit(1142));
        assert_ne!(commit(450), commit(1142), "the width must actually matter in between");
    }

    #[test]
    fn clean_edge_pinned_grid_45deg() {
        // Byte-pinned golden: the staircase rotated 45° CW (785 mrad) under cleanEdge. The
        // original hypotenuse becomes a vertical edge; hand-verified against the NN result,
        // cleanEdge removes the lone jagged tooth at (6,2) and fills (6,7)/(6,8)/(6,10)/(6,11)
        // into a straight edge. Any intentional algorithm change must re-pin this honestly.
        let mut s = staircase_session();
        s.set_clean_edge(true);
        s.rotate_draft_begin();
        s.rotate_draft_set_angle(785);
        s.rotate_draft_commit();
        #[rustfmt::skip]
        let want = [
            "...###......",
            "..####......",
            ".#####......",
            "######......",
            "######......",
            "######......",
            "#######.....",
            "#######.....",
            "#######.....",
            ".######.....",
            "..#####.....",
            "...####.....",
        ];
        for (y, row) in want.iter().enumerate() {
            for (x, ch) in row.chars().enumerate() {
                let p = s.pixel(0, 0, x as i32, y as i32);
                assert_eq!(p.a != 0, ch == '#', "grid mismatch at ({x},{y}): {p:?}");
                if ch == '#' {
                    assert_eq!(p, Rgba8::WHITE, "palette-preserving output at ({x},{y})");
                }
            }
        }
    }

    #[test]
    fn clean_edge_commit_is_single_undo() {
        let mut s = staircase_session();
        s.set_clean_edge(true);
        let h0 = s.doc.content_hash();
        s.rotate_draft_begin();
        s.rotate_draft_set_angle(524);
        s.rotate_draft_commit();
        assert_ne!(s.doc.content_hash(), h0);
        assert!(s.doc.undo(), "the commit is one undo step");
        assert_eq!(s.doc.content_hash(), h0);
    }

    // ---- the Resize tool (engine verb Scale) ----

    #[test]
    fn scale_identity_commit_is_noop() {
        let mut s = staircase_session();
        let h0 = s.doc.content_hash();
        let depth = s.doc.history.undo.len();
        s.scale_draft_begin();
        assert_eq!(s.doc.content_hash(), h0, "the draft is non-destructive while open");
        s.scale_draft_set(1000, 1000);
        s.scale_draft_commit();
        assert_eq!(s.doc.content_hash(), h0);
        assert_eq!(s.doc.history.undo.len(), depth, "identity commit records no undo step");
        assert!(s.scale_draft_rect().is_none(), "no draft remains");
    }

    #[test]
    fn scale_2x_nn_is_exact_block_replication() {
        // NN 2× about the canvas center: dest (x,y) shows source floor(c + (x+0.5−c)/2). The
        // storage center pivot equals the canvas center in canvas coords (centered gutter).
        let orig = staircase_session();
        let mut s = staircase_session();
        s.set_scale_clean_edge(false);
        s.scale_layer(2000, 2000);
        let c = 6.0f32;
        for y in 0..12 {
            for x in 0..12 {
                let sx = (c + (x as f32 + 0.5 - c) / 2.0).floor() as i32;
                let sy = (c + (y as f32 + 0.5 - c) / 2.0).floor() as i32;
                assert_eq!(s.pixel(0, 0, x, y), orig.pixel(0, 0, sx, sy), "at ({x},{y})");
            }
        }
    }

    #[test]
    fn scale_2x_clean_edge_differs_and_adds_no_colors() {
        let commit = |clean: bool| {
            let mut s = staircase_session();
            s.set_scale_clean_edge(clean);
            s.scale_layer(2000, 2000);
            s
        };
        let ce = commit(true);
        let nn = commit(false);
        assert_ne!(ce.doc.content_hash(), nn.doc.content_hash(), "cleanEdge must rework a 2× upscale");
        // Palette-preserving: cleanEdge never blends.
        for y in 0..12 {
            for x in 0..12 {
                let p = ce.pixel(0, 0, x, y);
                assert!(p == Rgba8::WHITE || p.a == 0, "invented color {p:?} at ({x},{y})");
            }
        }
    }

    #[test]
    fn scale_downscale_and_mixed_force_nn() {
        // cleanEdge applies only when BOTH factors upscale; any shrinking axis → pure NN.
        for (sx, sy) in [(500, 500), (2000, 500), (500, 2000), (999, 2000)] {
            let commit = |clean: bool| {
                let mut s = staircase_session();
                s.set_scale_clean_edge(clean);
                s.scale_layer(sx, sy);
                s.doc.content_hash()
            };
            assert_eq!(commit(true), commit(false), "({sx},{sy}) must be pure NN");
        }
    }

    #[test]
    fn scale_selection_mask_follows_and_matches_nn() {
        let build = |clean: bool, sx: i32, sy: i32| {
            let mut s = staircase_session();
            s.set_scale_clean_edge(clean);
            s.tool = ToolKind::SelectRect;
            s.stroke_path(&[(2, 3), (8, 9)]);
            s.scale_draft_begin();
            s.scale_draft_set(sx, sy);
            s.scale_draft_commit();
            s
        };
        for (sx, sy) in [(2000, 2000), (500, 500)] {
            let ce = build(true, sx, sy);
            let nn = build(false, sx, sy);
            let a = ce.doc.selection.as_ref().expect("marquee survives the scale");
            let b = nn.doc.selection.as_ref().expect("marquee survives the scale");
            assert_eq!(a.bounds(), b.bounds(), "({sx},{sy})");
            let bb = a.bounds().unwrap();
            for y in bb.y..bb.y + bb.h as i32 {
                for x in bb.x..bb.x + bb.w as i32 {
                    // Algorithm-independent AND solid (a scaled rect region has no holes).
                    assert_eq!(a.get(x, y), b.get(x, y), "({sx},{sy}) marquee diverged at ({x},{y})");
                    assert!(a.get(x, y), "({sx},{sy}) hole at ({x},{y})");
                }
            }
        }
    }

    #[test]
    fn scale_draft_set_and_width_clamp() {
        let mut s = staircase_session();
        s.scale_draft_begin();
        s.scale_draft_set(50, 99999);
        assert_eq!(s.scale_draft_factors_milli(), Some((100, 8000)), "factors clamp to 0.1×..8×");
        s.scale_draft_cancel();
        s.set_scale_clean_edge_width(-5);
        assert_eq!(s.settings.scale_clean_edge_width, 0.0);
        s.set_scale_clean_edge_width(9999);
        assert_eq!(s.settings.scale_clean_edge_width, 2.0);
    }

    #[test]
    fn scale_preset_matches_draft_and_identity_noops() {
        let mut a = staircase_session();
        a.scale_layer(2000, 2000);
        let mut b = staircase_session();
        b.scale_draft_begin();
        b.scale_draft_set(2000, 2000);
        b.scale_draft_commit();
        assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "preset == manual draft");

        let mut c = staircase_session();
        let depth = c.doc.history.undo.len();
        c.scale_layer(1000, 1000);
        assert_eq!(c.doc.history.undo.len(), depth, "identity preset records nothing");
    }

    #[test]
    fn scale_commit_is_single_undo_and_restores_selection() {
        let mut s = staircase_session();
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 3), (8, 9)]);
        let h0 = s.doc.content_hash();
        let sel_bounds = s.doc.selection.as_ref().unwrap().bounds();
        let depth = s.doc.history.undo.len();
        s.scale_draft_begin();
        s.scale_draft_set(2000, 2000);
        s.scale_draft_commit();
        assert_ne!(s.doc.content_hash(), h0);
        assert_eq!(s.doc.history.undo.len(), depth + 1, "exactly one undo step");
        assert!(s.doc.undo());
        assert_eq!(s.doc.content_hash(), h0);
        assert_eq!(s.doc.selection.as_ref().unwrap().bounds(), sel_bounds, "undo restores the marquee");
    }

    #[test]
    fn scale_mid_draft_dsl_live_update_and_rotate_independence() {
        // SetScaleCleanEdge mid-draft updates the OPEN draft.
        let mut a = staircase_session();
        a.run_script(
            "SetScaleCleanEdge(true)\nScaleDraftBegin()\nScaleDraftSet(2000,2000)\nSetScaleCleanEdge(false)\nScaleDraftCommit()",
        )
        .unwrap();
        let mut b = staircase_session();
        b.set_scale_clean_edge(false);
        b.scale_layer(2000, 2000);
        assert_eq!(a.doc.content_hash(), b.doc.content_hash(), "mid-draft toggle must take effect");

        // The ROTATE tool's SetCleanEdge must not leak into a scale draft (independent settings).
        let mut c = staircase_session();
        c.run_script(
            "SetScaleCleanEdge(true)\nScaleDraftBegin()\nScaleDraftSet(2000,2000)\nSetCleanEdge(false)\nScaleDraftCommit()",
        )
        .unwrap();
        let mut d = staircase_session();
        d.set_scale_clean_edge(true);
        d.scale_layer(2000, 2000);
        assert_eq!(c.doc.content_hash(), d.doc.content_hash(), "Rotate's toggle leaked into Scale");
    }

    #[test]
    fn scale_frame_scope_scales_all_layers_and_clears_selection() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(3, 3);
        s.add_layer();
        s.settings.primary = Rgba8::new(255, 0, 0, 255);
        s.tap(4, 4);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(1, 1), (3, 3)]);
        assert!(s.doc.selection.is_some());
        s.run_script("ScaleFrame(2000,2000)").unwrap();
        // 2× about the canvas center (c=4): source (3,3) → dest block {2,3}²; (4,4) → {4,5}².
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 1, 4, 4), Rgba8::new(255, 0, 0, 255));
        assert_eq!(s.pixel(0, 1, 5, 5), Rgba8::new(255, 0, 0, 255));
        assert!(s.doc.selection.is_none(), "frame-scope commit clears the selection");
        assert!(s.doc.undo(), "one undo step");
        assert!(s.doc.selection.is_some(), "undo restores the pre-commit selection");
    }

    /// ADR 0070: with no selection the Scale draft, like the Rotate draft, pivots on the center
    /// of what is drawn, so art in a corner grows and shrinks where it stands.
    #[test]
    fn scale_pivots_on_the_content_not_the_canvas() {
        let bounds = |s: &Session| {
            let b = s.doc.active_frame().active_layer().pixels.opaque_bounds().unwrap();
            let o = s.doc.origin();
            (b.x - o.x, b.y - o.y, b.w, b.h)
        };
        // A 4×2 block in a corner of a 32×32 canvas: box center (4, 3).
        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#ffffff); ShapeSet(2,2,5,3); ShapeCommit()").unwrap();
        s.run_script("SetScaleCleanEdge(false); ScaleDraftBegin()").unwrap();
        assert_eq!(s.scale_draft_rect(), Some(IRect::new(2, 2, 4, 2)), "the handle box is the content's");
        assert_eq!(s.scale_draft_pivot2(), Some((8, 6)), "its center, in half pixels");
        s.run_script("ScaleDraftCancel()").unwrap();
        let h = s.doc.content_hash();
        s.scale_layer(2000, 2000);
        assert_eq!(bounds(&s), (0, 1, 8, 4), "doubled around its own center");
        s.scale_layer(500, 500);
        assert_eq!(s.doc.content_hash(), h, "and halved back home");
        s.scale_frame(2000, 2000);
        assert_eq!(bounds(&s), (0, 1, 8, 4), "Frame scope: the same box, the same center");

        // An empty layer opens no draft (ADR 0079); art that spans the canvas has its center.
        let mut s = Session::new(16, 16);
        s.run_script("ScaleDraftBegin()").unwrap();
        assert_eq!(s.scale_draft_rect(), None);
        s.run_script("ScaleDraftCancel(); SetPrimaryColor(#ffffff); Tap(0,0); Tap(15,15); ScaleDraftBegin()").unwrap();
        assert_eq!(s.scale_draft_rect(), Some(IRect::new(0, 0, 16, 16)));
        assert_eq!(s.scale_draft_pivot2(), Some((16, 16)));
    }

    #[test]
    fn scale_draft_cancel_is_nondestructive() {
        let mut s = staircase_session();
        let h0 = s.doc.content_hash();
        let depth = s.doc.history.undo.len();
        s.scale_draft_begin();
        s.scale_draft_set(3000, 500);
        s.scale_draft_cancel();
        assert_eq!(s.doc.content_hash(), h0, "cancel leaves the document exactly as it was");
        assert_eq!(s.doc.history.undo.len(), depth);
        assert!(s.scale_draft_rect().is_none(), "no draft remains after cancel");
    }

    #[test]
    fn draft_move_commits_as_pure_translation() {
        // Identity factors/angle + a whole-pixel move commit as a pure translation, for BOTH
        // transform drafts — and the identity no-op check must NOT swallow a moved draft.
        for rotate in [false, true] {
            let mut s = staircase_session();
            let depth = s.doc.history.undo.len();
            let orig = staircase_session();
            if rotate {
                s.run_script("RotateDraftBegin()\nRotateDraftMove(3,2)\nRotateDraftCommit()").unwrap();
            } else {
                s.scale_draft_begin();
                s.scale_draft_move(3, 2);
                s.scale_draft_commit();
            }
            assert_eq!(s.doc.history.undo.len(), depth + 1, "rotate={rotate}: one undo step");
            for y in 0..12 {
                for x in 0..12 {
                    let want = if x >= 3 && y >= 2 {
                        orig.pixel(0, 0, x - 3, y - 2)
                    } else {
                        Rgba8::TRANSPARENT
                    };
                    assert_eq!(s.pixel(0, 0, x, y), want, "rotate={rotate} at ({x},{y})");
                }
            }
        }
    }

    #[test]
    fn draft_move_accumulates_and_translates_scaled_content() {
        // 2× + accumulated moves: the moved commit equals the unmoved commit translated by the
        // total offset (the offset is applied after the scale, inside the same resample).
        let base = {
            let mut s = staircase_session();
            s.scale_draft_begin();
            s.scale_draft_set(2000, 2000);
            s.scale_draft_commit();
            s
        };
        let mut m = staircase_session();
        m.scale_draft_begin();
        m.scale_draft_set(2000, 2000);
        m.scale_draft_move(1, 0);
        m.scale_draft_move(1, 2); // accumulates → (2, 2)
        m.scale_draft_commit();
        for y in 2..12 {
            for x in 2..12 {
                assert_eq!(m.pixel(0, 0, x, y), base.pixel(0, 0, x - 2, y - 2), "at ({x},{y})");
            }
        }
    }

    #[test]
    fn draft_move_shifts_selection_marquee() {
        let mut s = staircase_session();
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 3), (6, 7)]);
        let bb0 = s.doc.selection.as_ref().unwrap().bounds().unwrap();
        s.run_script("ScaleDraftBegin()\nScaleDraftMove(2,1)\nScaleDraftCommit()").unwrap();
        let bb1 = s.doc.selection.as_ref().unwrap().bounds().unwrap();
        assert_eq!(
            (bb1.x, bb1.y, bb1.w, bb1.h),
            (bb0.x + 2, bb0.y + 1, bb0.w, bb0.h),
            "the marquee follows the moved draft"
        );
    }

    #[test]
    fn transform_drafts_are_mutually_exclusive() {
        let mut s = staircase_session();
        s.scale_draft_begin();
        s.rotate_draft_begin();
        assert!(s.rotate_draft_rect().is_none(), "rotate must not open over a scale draft");
        s.scale_draft_cancel();
        s.rotate_draft_begin();
        s.scale_draft_begin();
        assert!(s.scale_draft_rect().is_none(), "scale must not open over a rotate draft");
    }

    #[test]
    fn rotate_frame_quarter_turn_matches_frame_scope_draft() {
        let build = || {
            let mut s = Session::new(8, 8);
            s.settings.primary = Rgba8::WHITE;
            s.tap(0, 0);
            s.add_layer();
            s.settings.primary = Rgba8::new(255, 0, 0, 255);
            s.tap(7, 0);
            s
        };
        let mut quarter = build();
        quarter.rotate_frame(1);
        let mut draft = build();
        draft.rotate_draft_begin_frame();
        draft.rotate_draft_set_angle((std::f32::consts::FRAC_PI_2 * 1000.0) as i32);
        draft.rotate_draft_commit();
        assert_eq!(quarter.doc.content_hash(), draft.doc.content_hash(), "90° frame draft == RotateFrame(1)");
    }

    #[test]
    fn rotate_draft_selection_outline_follows_then_commit_rotates_mask() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 4);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 4), (7, 5)]); // 6×2 selection, bbox center (5,5)
        s.rotate_draft_begin();
        s.rotate_draft_set_angle((std::f32::consts::FRAC_PI_2 * 1000.0) as i32); // 90° CW

        // While the draft is open the marquee (outline) follows the rotated mask, but the committed
        // document selection is still the original.
        let outline = s.outline_mask().expect("an open selection rotate draft outlines the rotated mask");
        let og = s.doc.origin();
        assert!(outline.get(og.x + 4, og.y + 2), "the outline shows the rotated tall bar");
        assert!(!outline.get(og.x + 2, og.y + 4), "the outline no longer shows the original wide bar");
        assert!(SelCanvas(&s).get(2, 4), "the document selection is untouched until commit");

        s.rotate_draft_commit();
        let sel = SelCanvas(&s);
        assert!(sel.get(4, 2) && !sel.get(2, 4), "commit rotates the selection mask with the pixels");
    }

    #[test]
    fn flip_horizontal_whole_layer() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 2);
        s.flip_horizontal();
        assert_eq!(s.pixel(0, 0, 6, 2), Rgba8::WHITE); // x → w-1-x
        assert_eq!(s.pixel(0, 0, 1, 2), Rgba8::TRANSPARENT);
    }

    #[test]
    fn flip_selection_mirrors_pixels_within_bbox_only() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(4, 4); // inside the selection
        s.tap(1, 1); // outside the selection
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(4, 4), (7, 7)]); // 4×4 selection, bbox x∈[4,7]
        let h_before = s.doc.content_hash();
        s.flip_horizontal(); // mirror within the bbox: local i=0 → x=7
        assert_eq!(s.pixel(0, 0, 7, 4), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::WHITE, "pixels outside the selection are untouched");
        assert!(s.doc.undo(), "the flip is one undo step");
        assert_eq!(s.doc.content_hash(), h_before);
    }

    #[test]
    fn flip_document_flips_all_layers_and_selection() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 2); // layer 0
        s.add_layer();
        s.tap(3, 4); // layer 1 (now active)
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(0, 0), (3, 3)]); // a 4×4 selection at the top-left
        let before = s.doc.content_hash();
        s.flip_document(true); // canvas-wide horizontal flip
        assert_eq!(s.size(), (16, 16), "a canvas flip never resizes");
        assert_eq!(s.pixel(0, 0, 14, 2), Rgba8::WHITE, "layer 0 mirrored: (1,2) → (14,2)");
        assert_eq!(s.pixel(0, 1, 12, 4), Rgba8::WHITE, "layer 1 mirrored too: (3,4) → (12,4)");
        assert_eq!(s.pixel(0, 0, 1, 2), Rgba8::TRANSPARENT);
        let sel = SelCanvas(&s);
        assert!(sel.get(15, 0) && sel.get(12, 3), "the mask flipped to the top-right");
        assert!(!sel.get(0, 0));
        assert!(s.doc.undo(), "the canvas flip is one undo step");
        assert_eq!(s.doc.content_hash(), before);
    }

    #[test]
    fn flip_selection_mirrors_an_asymmetric_mask() {
        let mut s = Session::new(16, 16);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(2, 4), (3, 5)]); // a 2×2 block at the left
        s.selection_mode = CombineMode::Add;
        s.stroke_path(&[(6, 4), (6, 4)]); // add a lone cell at the right → bbox x∈[2,6] (w=5)
        s.flip_horizontal(); // within the bbox each local i maps to (4 - i)
        let sel = SelCanvas(&s);
        assert!(sel.get(6, 4) && sel.get(5, 4) && sel.get(2, 4), "left/right cells mirrored");
        assert!(sel.get(6, 5) && sel.get(5, 5), "the second row mirrored too");
        assert!(!sel.get(3, 4), "the original asymmetric cell is cleared by the mirror");
    }

    #[test]
    fn multi_layer_nudge_moves_together() {
        let mut s = Session::new(16, 16);
        // layer 0: pixel at (3,3); layer 1: pixel at (5,5)
        s.settings.primary = Rgba8::WHITE;
        s.tap(3, 3);
        s.add_layer();
        s.tap(5, 5);
        s.set_active_layers(&[0, 1]);
        s.nudge_layers(2, 0);
        assert_eq!(s.pixel(0, 0, 5, 3), Rgba8::WHITE); // layer 0 moved +2x
        assert_eq!(s.pixel(0, 1, 7, 5), Rgba8::WHITE); // layer 1 moved +2x
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT);
        assert!(s.doc.undo()); // one undoable frame edit
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
    }

    /// [G-30] The preview verb must not touch history. A slider drag used to push one absolute
    /// frame snapshot PER TICK, evicting the frame's whole 128-record undo history in a single
    /// gesture; previewing costs nothing and the shell commits exactly one step at drag end.
    #[test]
    fn opacity_preview_records_no_undo_step() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(3, 3); // one real record, so there is something to undo back to
        for o in [10u8, 40, 90, 160, 200] {
            s.run_script(&format!("SetLayerOpacityPreview(0, {o})")).unwrap();
        }
        assert_eq!(s.doc.active_frame().layers[0].opacity, 200, "the preview is applied");
        // Undo still reaches the stroke — the previews consumed no records at all.
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT, "undo reached past the previews");
        assert!(!s.doc.can_undo(), "the previews pushed nothing of their own");
    }

    #[test]
    fn set_move_group_keeps_active_layer_put() {
        let mut s = Session::new(16, 16);
        s.add_layer();
        s.add_layer(); // layers 0,1,2
        s.set_active_layer(2);
        assert_eq!(s.doc.active_frame().active_layer, 2);
        s.set_move_group(&[0, 1]); // group two other layers
        assert_eq!(s.doc.active_frame().active_layer, 2); // active stays put
        assert_eq!(s.move_group_indices(), vec![0, 1]); // but the Move group is those two
    }

    /// ADR 0013 [G-33]: an empty group means "no group", so a group of exactly one is a real,
    /// distinguishable state rather than a synonym for "just the active layer".
    #[test]
    fn a_one_member_move_group_is_real() {
        let mut s = Session::new(16, 16);
        s.add_layer(); // layers 0,1; active 1
        assert!(s.move_group.is_empty(), "no group by default");
        s.set_move_group(&[0]); // a lone NON-active layer
        assert_eq!(s.move_group_indices(), vec![0], "a one-member group survives as itself");
        assert_eq!(s.doc.active_frame().active_layer, 1, "and does not steal activation");
        s.set_move_group(&[]); // explicitly no group
        assert!(s.move_group.is_empty(), "an empty set clears rather than collapsing to active");
    }

    // The reported bug: draw on layer 0, AddLayer (new empty layer becomes active), drag with the
    // Move tool → the stale move-group ([0]) dragged layer 0's pixels out from under the user.
    #[test]
    fn move_after_add_layer_drags_only_the_new_empty_layer() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(3, 3); // the "circle" on layer 0
        s.add_layer(); // new empty layer becomes active
        assert!(s.move_group.is_empty(), "creation dissolves the group; Move falls back to active");
        s.tool = ToolKind::Move;
        s.pointer_down(8, 8);
        s.pointer_move(11, 8); // drag +3x
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE, "layer 0's pixel must not move");
        assert_eq!(s.pixel(0, 0, 6, 3), Rgba8::TRANSPARENT);
    }

    /// Membership is held by layer id (ADR 0013), so it follows the same layers through removals
    /// with no index remapping pass.
    #[test]
    fn remove_layer_keeps_move_group_membership_by_id() {
        let mut s = Session::new(16, 16);
        s.add_layer();
        s.add_layer(); // layers 0,1,2
        s.set_move_group(&[1, 2]);
        s.remove_layer(0); // below the group → the same two layers are now 0,1
        assert_eq!(s.move_group_indices(), vec![0, 1]);
        s.remove_layer(1); // a group member → its id stops resolving
        assert_eq!(s.move_group_indices(), vec![0]);
    }

    #[test]
    fn reorder_layer_keeps_move_group_membership_by_id() {
        let mut s = Session::new(16, 16);
        s.add_layer();
        s.add_layer(); // layers 0,1,2
        s.set_move_group(&[0, 2]);
        s.reorder_layer(0, 2); // old 0 → 2; old 1 → 0; old 2 → 1
        assert_eq!(s.move_group_indices(), vec![1, 2], "membership follows the same layers");
    }

    /// ADR 0013 [G-34]: reordering is not activation. Arranging a layer from a retargeted sheet
    /// must not steal the drawing target.
    #[test]
    fn reorder_layer_does_not_steal_the_active_layer() {
        let mut s = Session::new(16, 16);
        s.add_layer();
        s.add_layer(); // layers 0,1,2
        s.set_active_layer(0);
        let active_id = s.doc.active_frame().layers[0].id;
        s.reorder_layer(2, 1); // arrange some OTHER layer
        assert_eq!(
            s.doc.active_frame().layers[s.doc.active_frame().active_layer].id,
            active_id,
            "the same layer stays active"
        );
    }

    /// ADR 0013 [G-35]: removing an item BELOW the active one must not slide the active target
    /// onto its neighbor — identity, not index.
    #[test]
    fn remove_layer_below_active_keeps_the_same_layer_active() {
        let mut s = Session::new(16, 16);
        s.add_layer();
        s.add_layer(); // layers 0,1,2
        s.set_active_layer(2);
        let active_id = s.doc.active_frame().layers[2].id;
        s.remove_layer(0);
        assert_eq!(s.doc.active_frame().active_layer, 1, "same layer, new index");
        assert_eq!(s.doc.active_frame().layers[1].id, active_id);
    }

    #[test]
    fn remove_frame_below_active_keeps_the_same_frame_active() {
        let mut s = Session::new(16, 16);
        s.add_frame();
        s.add_frame(); // frames 0,1,2; frame 2 active
        let active_id = s.doc.active_frame().id;
        s.remove_frame(0);
        assert_eq!(s.doc.active_frame, 1, "same frame, new index");
        assert_eq!(s.doc.active_frame().id, active_id);
    }

    /// ADR 0013 [G-31]: reordering a frame is not activation. The previously active frame stays
    /// active wherever it lands, so the Move group can never point into another frame's stack.
    #[test]
    fn reorder_frame_does_not_activate_the_moved_frame() {
        let mut s = Session::new(16, 16);
        s.add_frame();
        s.add_frame(); // frames 0,1,2; frame 2 active
        s.set_active_frame(0);
        let active_id = s.doc.active_frame().id;
        s.reorder_frame(2, 1); // move some OTHER frame
        assert_eq!(s.doc.active_frame().id, active_id, "activation did not move");
        s.reorder_frame(0, 2); // now move the ACTIVE frame
        assert_eq!(s.doc.active_frame().id, active_id, "it follows its own frame");
        assert_eq!(s.doc.active_frame, 2);
    }

    #[test]
    fn duplicate_and_merge_dissolve_the_move_group() {
        let mut s = Session::new(16, 16);
        s.add_layer(); // layers 0,1
        s.set_move_group(&[0, 1]);
        s.duplicate_layer(0); // the copy (index 1) becomes active — creation activates
        assert!(s.move_group.is_empty());
        s.set_move_group(&[0, 2]);
        s.merge_down(2); // the merged layer (index 1) becomes active
        assert!(s.move_group.is_empty());
    }

    #[test]
    fn frame_switch_clears_move_group_redundant_switch_keeps_it() {
        let mut s = Session::new(16, 16);
        s.add_layer(); // frame 0: layers 0,1
        s.set_move_group(&[0, 1]);
        s.add_frame(); // a new (1-layer) frame becomes active
        assert!(s.move_group.is_empty());
        s.set_active_frame(0);
        s.set_move_group(&[0, 1]);
        s.set_active_frame(0); // no actual switch → the group survives
        assert_eq!(s.move_group_indices(), vec![0, 1]);
        s.set_active_frame(1); // a real switch → the group does not cross frames
        assert!(s.move_group.is_empty());
    }

    /// Ids that the frame no longer has simply stop resolving, so undo needs no repair pass.
    #[test]
    fn undo_drops_move_group_ids_the_frame_no_longer_has() {
        let mut s = Session::new(16, 16);
        s.run_script("AddLayer()").unwrap(); // layers 0,1; creation cleared the group
        s.set_move_group(&[0, 1]);
        assert_eq!(s.move_group_indices(), vec![0, 1]);
        s.run_script("Undo()").unwrap(); // layer 1 is gone again
        assert_eq!(s.move_group_indices(), vec![0], "the dangling id stops resolving");
    }

    #[test]
    fn layer_lock_is_undoable_and_survives_neighbor_undo_redo() {
        // [fuzz FZ-3] The lock is persisted state and records store absolute snapshots, so an
        // untracked lock toggle is destroyed by undoing any earlier record and never redone.
        let mut s = Session::new(16, 16);
        s.run_script("SetLayerLocked(0,true)").unwrap();
        assert!(s.doc.active_frame().layers[0].locked);
        assert!(s.assert_undo_restores(), "a lock toggle must be one coherent undo step");
        // Re-setting the current value records nothing (the set_layer_blend idiom).
        s.run_script("SetLayerLocked(0,true)").unwrap();
        let depth = s.doc.history.undo.len();
        s.set_layer_locked(0, true);
        assert_eq!(s.doc.history.undo.len(), depth, "no-op lock must not push a record");
        // The original FZ-3 reproducer stays coherent end to end.
        let mut s = Session::new(32, 32);
        s.run_script(
            "InvertSelection()\nRotateLayer(85)\nSetLayerLocked(0,true)\nApplyBrightnessContrast()",
        )
        .unwrap();
        assert!(s.assert_undo_restores(), "FZ-3 reproducer: undo/redo must restore the doc");
    }

    #[test]
    fn mid_stroke_structural_changes_keep_undo_coherent() {
        // [fuzz FZ-1] Dabs and stroke-end commits must target the layer frozen at stroke
        // start: a structural action mid-stroke (AddFrame/AddLayer/AddFrameAt/ResizeCanvas/
        // SelectTool/RemoveLayer) must neither reroute the paint nor leave untracked pixels.
        // Scripts are the captured fuzzing reproducers (docs/fuzzing/FINDINGS.md).
        let scripts: &[&str] = &[
            "PointerDown(-5,-1)\nAddFrame()\nAddFrame()\nAddFrame()\nAddFrame()\nPointerMove(0,0)\nPointerUp()",
            "AddLayer()\nPointerDown(1532713775,1531693907)\nAddLayer()\nPointerMove(-75,0)\nPointerUp()",
            "PointerDown(-104,77)\nAddFrameAt(111)\nPointerMove(33667,0)\nPointerUp()",
            "PointerDown(39,75)\nPointerMove(-1734701979,2088600450)\nResizeCanvas(64,64)\nPointerMove(7,47)\nPointerUp()",
            "PointerDown(15,91)\nResizeCanvas(12,12)\nSelectTool(Pencil)\nSetLayerLocked(0,true)\nRemoveLayer(110)\nSelectTool(Pencil)\nPointerUp()",
            "InvertSelection()\nInvert()\nPointerDown(7,7)\nSelectTool(SelectFree)\nShapeCancel()\nInvert()\nCancelStroke()\nPointerUp()",
            "SetBrushSize(48)\nSelectNone()\nPointerDown(0,25)\nSetBrightnessContrast(56,-114)\nRemovePaletteColor(255)\nResizeCanvas(64,64)\nPointerMove(0,0)\nPointerUp()",
            "AddLayer()\nSetLineWidth(227)\nPointerDown(0,-1)\nSetBrushSize(7)\nAddLayer()\nSetBrushSize(7)\nPointerMove(-53,83)\nSetLineWidth(1)\nPointerUp()",
            // Mid-stroke switch to a NON-COMMITTING tool: the commit gate must key off the
            // stroke's own tool or the painted pixels are stranded untracked.
            "AddFrameAt(73)\nPointerDown(0,25)\nSelectTool(BrightnessContrast)\nPointerUp()",
            "FillNoise(43007)\nSetBrushSize(49)\nPointerDown(4,0)\nSelectTool(CopyPaste)\nRemovePaletteColor(15)\nPointerUp()",
            "NudgeLayers(50,51)\nTap(27,27)\nPointerDown(0,27)\nSetBrushSize(51)\nSelectTool(Eyedropper)\nTap(27,27)\nSelectTool(Pencil)\nPointerUp()",
            "SetBrushSize(48)\nSelectNone()\nPointerDown(0,25)\nRotateLayer(255)\nRemovePaletteColor(255)\nRemovePaletteColor(204)\nCancelStroke()\nPointerUp()",
            "ResizeCanvas(36,16)\nDuplicateLayer(50)\nPointerDown(15,15)\nSelectTool(SelectLayer)\nCropToSelection()\nPointerUp()",
            // Undo()/repeated PointerDown() while a stroke is open: both settle the stroke
            // first instead of churning absolute snapshots under untracked pixels.
            "PointerDown(5,5)\nUndo()\nPointerUp()",
            "SetShapeFill(false)\nSelectTool(Triangle)\nFillNoise(2304)\nPointerDown(7,7)\nPointerDown(7,7)\nUndo()\nRemovePaletteColor(255)\nPointerDown(7,7)\nPointerDown(7,7)\nPointerUp()",
            "FillNoise(44975)\nRotateLayer(49)\nInvert()\nFillNoise(65535)\nPointerDown(127,127)\nUndo()\nPointerDown(9,9)\nFillNoise(65535)\nUndo()\nUndo()\nSetActiveFrame(82)\nPointerUp()",
        ];
        for s in scripts {
            let mut sess = Session::new(32, 32);
            let _ = sess.run_script(s);
            // The fuzz oracle: if Undo changes the document, Redo must restore the exact hash.
            let after = sess.doc.content_hash();
            let _ = sess.run_script("Undo()");
            if sess.doc.content_hash() != after {
                let _ = sess.run_script("Redo()");
                assert!(
                    sess.doc.content_hash() == after,
                    "undo/redo incoherent for script:\n{s}"
                );
            }
            // And the document must still round-trip.
            let saved = sess.save_bytes();
            let mut s2 = Session::empty();
            assert!(s2.load_bytes(&saved).is_ok(), "reload failed for script:\n{s}");
            assert!(
                s2.doc.content_hash() == sess.doc.content_hash(),
                "round-trip hash mismatch for script:\n{s}"
            );
        }
    }

    #[test]
    fn layer_move_records_from_content_not_pointer_coordinates() {
        // [fuzz FZ-4] The layer-move commit gated its undo record on `stroke.start != stroke.last`
        // — pointer coordinates as a proxy for "the document changed". But `pointer_move` re-blits
        // into the document LIVE, and `blit_wrapped` at zero offset is NOT the identity once the
        // layer holds pixels outside the canvas rect (e.g. after a shrink): it folds them back into
        // view. So a zero-delta drag mutated the document, recorded nothing, and — unlike
        // `cancel_stroke` — did not restore the snapshot either. Undo/Redo then replayed a snapshot
        // predating the mutation and the pixels were lost for good.
        // Scripts are the reduced fuzzing reproducers (docs/fuzzing/FINDINGS.md FZ-4).
        let scripts: &[&str] = &[
            // Zero-delta drag with wrap on, after a shrink leaves out-of-canvas pixels.
            "SelectTool(Move)\nFillNoise(28079)\nSetWrap(true)\nResizeCanvas(18,45)\nPointerDown(7,7)\nPointerMove(7,7)",
            "SelectTool(Move)\nFillNoise(44461)\nResizeCanvas(4,64)\nSetWrap(true)\nPointerDown(10,9)\nPointerMove(9,9)",
            "SetBrushSize(97)\nPointerDown(15,89)\nResizeCanvas(28,57)\nSelectTool(Move)\nSetWrap(true)\nPointerDown(7,7)\nPointerMove(7,7)",
            // A drag superseded by a second PointerDown (which settles the first via pointer_up),
            // reached without wrap once the marquee moves off-canvas and the Move falls back to
            // layer-move mode.
            "Tap(29,29)\nInvertSelection()\nSelectTool(Move)\nPointerDown(27,96)\nPointerMove(44,5)\nPointerDown(27,96)\nPointerMove(-125,5)\nPointerDown(5,5)\nPointerMove(5,5)",
            "ResizeCanvas(1,2)\nFillNoise(57260)\nInvertSelection()\nSelectTool(Move)\nPointerDown(7,46)\nPointerMove(-1526700545,1537189028)\nPointerDown(58,27)\nPointerMove(27,63)",
        ];
        for s in scripts {
            let mut sess = Session::new(32, 32);
            let _ = sess.run_script(s);
            let _ = sess.run_script("PointerUp()"); // settle the open drag, as a finger would
            let after = sess.doc.content_hash();
            let _ = sess.run_script("Undo()");
            if sess.doc.content_hash() != after {
                let _ = sess.run_script("Redo()");
                assert!(
                    sess.doc.content_hash() == after,
                    "undo/redo incoherent for script:\n{s}"
                );
            }
        }

        // The mechanism directly: a zero-delta wrapped drag over a layer with out-of-canvas
        // pixels IS a document change, and must be exactly one undoable, redoable step.
        let mut s = Session::new(32, 32);
        let _ = s.run_script("FillNoise(28079)\nSetWrap(true)\nResizeCanvas(18,45)");
        let before_move = s.doc.content_hash();
        let _ = s.run_script("SelectTool(Move)\nPointerDown(7,7)\nPointerMove(7,7)\nPointerUp()");
        let after_move = s.doc.content_hash();
        assert_ne!(after_move, before_move, "a zero-delta wrapped move does change the document");
        assert!(s.doc.undo(), "that change must be undoable");
        assert_eq!(s.doc.content_hash(), before_move, "undo restores the pre-move content");
        assert!(s.doc.redo(), "and redoable");
        assert_eq!(s.doc.content_hash(), after_move, "redo restores the moved content exactly");

        // The other side of the gate: a drag that genuinely changes nothing must still record
        // NOTHING. The content test must not start pushing empty records for a tap on the Move
        // tool — the first Undo has to pop the TAP, not an empty move step.
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(4, 4);
        let painted = s.doc.content_hash();
        s.tool = ToolKind::Move; // no selection → layer move
        s.pointer_down(8, 8);
        s.pointer_move(8, 8); // zero delta, no wrap, nothing outside the canvas
        s.pointer_up();
        assert_eq!(s.doc.content_hash(), painted, "the no-op drag changed nothing");
        assert!(s.doc.undo(), "undo pops the tap, not an empty move record");
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::TRANSPARENT, "the tap itself was undone");
    }

    #[test]
    fn settled_layer_move_records_from_content() {
        // [fuzz FZ-5] FZ-4 content-gated the layer-move commit in `pointer_up`, but the settle
        // path (`settle_open_edits`, reached whenever another verb needs a clean state) kept the
        // `stroke.start != stroke.last` proxy. `pointer_move` has already re-blitted the layer by
        // then, so a drag the proxy calls "empty" leaves an untracked mutation — visible only when
        // the settling verb records nothing itself (a recording verb absorbs the change into its
        // own before-snapshot and hides it one step deeper in the stack). Two ways the
        // coordinates lie: a zero-delta wrapped re-blit after a shrink folds off-canvas pixels in
        // (the FZ-4 shape, through the other door); and `clamp_pointer` collapses distinct inputs
        // onto one point on a 1x1 canvas, so a genuine drag reads as zero-delta.
        // Scripts are the reduced fuzzing reproducers (docs/fuzzing/FINDINGS.md FZ-5); the last
        // line of each is the settling verb, never a PointerUp.
        let scripts: &[&str] = &[
            // Zero-delta wrapped re-blit after a shrink, settled by a default (no-op) Levels apply.
            "PointerDown(7,7)\nPointerMove(47,39)\nResizeCanvas(4,6)\nSelectTool(Move)\nPointerDown(7,-9)\nSetWrap(true)\nPointerMove(7,-9)\nApplyLevels()",
            // 1x1 canvas: (5,3) and (9,9) clamp to the same point; FlipV on 1x1 is a no-op.
            "PointerDown(7,7)\nSelectByAlpha(Replace)\nCropToSelection()\nSelectByAlpha(Replace)\nCut()\nSelectTool(Move)\nUndo()\nPointerDown(11,-1)\nPointerMove(9,9)\nPointerDown(5,3)\nPointerMove(9,9)\nFlipV()",
            "PointerDown(7,7)\nSelectByAlpha(Replace)\nCropToSelection()\nSelectByAlpha(Replace)\nCut()\nSelectTool(Move)\nUndo()\nPointerDown(11,-1)\nPointerMove(9,9)\nPointerDown(5,3)\nPointerMove(9,9)\nApplyLevels()",
        ];
        for s in scripts {
            let mut sess = Session::new(32, 32);
            let _ = sess.run_script(s);
            let _ = sess.run_script("PointerUp()"); // the fuzz oracle's settle; the verb already closed the drag
            let after = sess.doc.content_hash();
            let _ = sess.run_script("Undo()");
            assert_ne!(sess.doc.content_hash(), after, "Undo must change the document for script:\n{s}");
            let _ = sess.run_script("Redo()");
            assert!(sess.doc.content_hash() == after, "undo/redo incoherent for script:\n{s}");
        }

        // The mechanism directly: a zero-delta wrapped drag settled by a no-op verb IS a
        // document change, and must be exactly one undoable, redoable step.
        let mut s = Session::new(32, 32);
        let _ = s.run_script("FillNoise(28079)\nSetWrap(true)\nResizeCanvas(18,45)");
        let before_move = s.doc.content_hash();
        let _ = s.run_script("SelectTool(Move)\nPointerDown(7,7)\nPointerMove(7,7)\nApplyLevels()");
        let after_move = s.doc.content_hash();
        assert_ne!(after_move, before_move, "a zero-delta wrapped move does change the document");
        assert!(s.doc.undo(), "that change must be undoable");
        assert_eq!(s.doc.content_hash(), before_move, "undo restores the pre-move content");
        assert!(s.doc.redo(), "and redoable");
        assert_eq!(s.doc.content_hash(), after_move, "redo restores the moved content exactly");

        // The other side of the gate: a drag that changes nothing, settled by a verb, must still
        // record NOTHING — the first Undo pops the tap, not an empty move step.
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(4, 4);
        let painted = s.doc.content_hash();
        s.tool = ToolKind::Move; // no selection → layer move
        s.pointer_down(8, 8);
        s.pointer_move(8, 8); // zero delta, no wrap, nothing outside the canvas
        let _ = s.run_script("ApplyLevels()"); // settles the drag; records nothing itself
        assert_eq!(s.doc.content_hash(), painted, "the no-op drag changed nothing");
        assert!(s.doc.undo(), "undo pops the tap, not an empty move record");
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::TRANSPARENT, "the tap itself was undone");
    }

    #[test]
    fn selection_drag_is_settled_before_geometry_changes() {
        // [fuzz FZ-6] `MoveSelectionBegin` snapshots the selection mask so the whole drag is one
        // undo step, and `MoveSelectionCommit` records that snapshot as the step's `before`. The
        // snapshot was not part of `settle_open_edits`, so it survived a geometry change: crop or
        // resize the canvas mid-drag, commit, and the record's `before` is a mask from the old
        // geometry — Undo then puts it on the new canvas (the FZ-2 save guard trips; on release
        // builds the selection is silently dropped on save). Every structural verb must close the
        // drag first, exactly as it closes an open stroke. Reduced from the first widened-alphabet
        // fuzz run (docs/fuzzing/FINDINGS.md FZ-6).
        let sel = "FillNoise(1)
SelectTool(SelectRect)
PointerDown(8,8)
PointerMove(24,20)
PointerUp()
";
        let tails: &[&str] = &[
            "MoveSelectionBegin()
CropToSelection()
MoveSelectionCommit()",
            "MoveSelectionBegin()
MoveSelection(3,2)
CropToSelection()
MoveSelectionCommit()",
            "MoveSelectionBegin()
MoveSelection(3,2)
ResizeCanvas(12,40)
MoveSelectionCommit()",
            "MoveSelectionBegin()
MoveSelection(-2,1)
CropCanvas(2,2,20,20)
MoveSelectionCommit()",
            // Undo mid-drag settles first, as it does for a stroke: commit the drag, then pop it.
            "MoveSelectionBegin()
MoveSelection(3,2)
Undo()
MoveSelectionCommit()",
        ];
        let fits = |sess: &Session| {
            let st = sess.doc.storage();
            sess.doc.selection.as_ref().is_none_or(|m| m.width() == st.w as u32 && m.height() == st.h as u32)
        };
        for tail in tails {
            let script = format!("{sel}{tail}");
            let mut sess = Session::new(32, 32);
            sess.run_script(&script).unwrap();
            for step in ["Undo()", "Undo()", "Redo()", "Redo()"] {
                sess.run_script(step).unwrap();
                assert!(fits(&sess), "selection mask outside storage after {step} for script:
{script}");
                let saved = sess.save_bytes();
                let mut reloaded = Session::empty();
                reloaded.load_bytes(&saved).unwrap();
                assert!(reloaded.save_bytes() == saved, "resave not byte-identical after {step} for script:
{script}");
            }
        }

        // The settled drag is one coherent step: Undo restores the pre-drag mask, Redo the moved one.
        let mut s = Session::new(32, 32);
        s.run_script(&format!("{sel}MoveSelectionBegin()
MoveSelection(3,2)")).unwrap();
        let moved = s.doc.selection.clone();
        s.run_script("CropToSelection()
MoveSelectionCommit()
Undo()").unwrap();
        assert!(sel_eq(&s.doc.selection, &moved), "undoing the crop restores the moved mask");
        s.run_script("Undo()").unwrap();
        assert!(!sel_eq(&s.doc.selection, &moved), "the next undo reverts the drag itself");
        s.run_script("Redo()").unwrap();
        assert!(sel_eq(&s.doc.selection, &moved), "redo restores the moved mask");
    }

    #[test]
    fn geometry_changes_cancel_open_transform_drafts() {
        // [fuzz FZ-7] The Move, Scale, and Rotate drafts snapshot the selection mask (and the Move
        // draft its anchors) in the storage geometry they opened in, and stay open across ordinary
        // edits. A crop or resize changed the geometry under them: committing the Move draft put
        // an old-geometry mask on the new canvas, and undoing a Scale/Rotate commit restored one.
        // Decision (2026-10-03): a verb that changes the storage geometry cancels every open
        // transform draft, like the shell's cancel-on-tool-change. Reduced fuzz reproducers
        // (docs/fuzzing/FINDINGS.md FZ-7), plus an Undo that crosses a crop with a draft open.
        let sel = "FillNoise(1)
SelectTool(SelectRect)
PointerDown(8,8)
PointerMove(24,20)
PointerUp()
";
        let scripts: &[&str] = &[
            "MoveDraftBegin()
MoveDraftMove(2,2)
CropToSelection()
MoveDraftCommit()",
            "ScaleDraftBegin()
ScaleDraftSet(1500,1500)
CropToSelection()
ScaleDraftCommit()",
            "RotateDraftBegin()
RotateDraftSetAngle(500)
CropToSelection()
RotateDraftCommit()",
            "Copy()
PasteDraft()
PasteMove(3,3)
CropToSelection()
PasteCommit()",
            "MoveDraftBegin()
MoveDraftMove(2,2)
ResizeCanvas(12,40)
MoveDraftCommit()",
            "RotateDraftBegin()
RotateDraftSetAngle(500)
CropCanvas(2,2,20,20)
RotateDraftCommit()",
            "CropToSelection()
SelectAll()
ScaleDraftBegin()
ScaleDraftSet(700,700)
Undo()
ScaleDraftCommit()",
        ];
        let fits = |sess: &Session| {
            let st = sess.doc.storage();
            sess.doc.selection.as_ref().is_none_or(|m| m.width() == st.w as u32 && m.height() == st.h as u32)
        };
        for tail in scripts {
            let script = format!("{sel}{tail}");
            let mut sess = Session::new(32, 32);
            sess.run_script(&script).unwrap();
            assert!(fits(&sess), "selection mask outside storage after script:
{script}");
            for step in ["Undo()", "Undo()", "Redo()", "Redo()"] {
                sess.run_script(step).unwrap();
                assert!(fits(&sess), "selection mask outside storage after {step} for script:
{script}");
                let saved = sess.save_bytes();
                let mut reloaded = Session::empty();
                reloaded.load_bytes(&saved).unwrap();
                assert!(reloaded.save_bytes() == saved, "resave not byte-identical after {step} for script:
{script}");
            }
        }

        // The cancel itself: after the crop no draft is open, the commit is a no-op, and the crop
        // is the only new undo step (undoing it restores the untouched pre-crop document).
        let mut s = Session::new(32, 32);
        s.run_script(&format!("{sel}MoveDraftBegin()
MoveDraftMove(2,2)")).unwrap();
        let pre_crop = s.doc.content_hash();
        s.run_script("CropToSelection()").unwrap();
        assert!(s.move_draft_rect().is_none(), "the crop cancelled the move draft");
        let cropped = s.doc.content_hash();
        s.run_script("MoveDraftCommit()").unwrap();
        assert_eq!(s.doc.content_hash(), cropped, "committing a cancelled draft changes nothing");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.content_hash(), pre_crop, "one Undo restores the pre-crop document, unmoved");

        // A draft survives a verb that keeps the geometry (the drafts' normal life is unchanged).
        let mut s = Session::new(32, 32);
        s.run_script(&format!("{sel}MoveDraftBegin()
MoveDraftMove(2,2)
AddLayer()")).unwrap();
        assert!(s.move_draft_rect().is_some(), "a same-geometry verb leaves the draft open");
    }

    #[test]
    fn save_load_resave_is_byte_identical() {
        // [fuzz FZ-2] save→load→save must be byte-for-byte identical. This is STRICTER than
        // `assert.roundtrip` (content hashes), which stayed green while the resave lost 18
        // bytes: a selection mask left over from a different canvas geometry serialized
        // fine, then `decode_selection`'s out-of-range guard dropped it on load.
        // FZ-2 was a symptom of the FZ-1 root cause (absolute snapshots restoring a mask
        // from geometry A onto a document at geometry B), so these scripts pair selection
        // work with canvas geometry — including the two original fuzzer reproducers.
        let scripts: &[&str] = &[
            "InvertSelection()\nRotateLayer(191)\nPointerDown(-111,111)\nRotate(191)\nResizeCanvas(1,1)\nPointerUp()",
            "PointerDown(21,-1)\nInvertSelection()\nSelectTool(Rectangle)\nPointerDown(1114011,267782262)\nResizeCanvas(12,12)\nSelectTool(Pencil)\nPointerUp()",
            "InvertSelection()",
            "InvertSelection()\nRotate(3)",
            "InvertSelection()\nResizeCanvas(12,12)",
            "InvertSelection()\nCropToSelection()",
            "InvertSelection()\nFlipCanvasH()",
            "SelectAll()\nRotate(3)",
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nRotate(3)",
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nResizeCanvas(8,8)",
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nScaleFrame(200,200)",
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nCropToSelection()",
            // Undo/redo across a geometry change is how the stale mask used to be restored.
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nResizeCanvas(8,8)\nUndo()",
            "SelectTool(SelectRect)\nPointerDown(2,2)\nPointerMove(20,20)\nPointerUp()\nRotate(1)\nUndo()\nRedo()",
            "InvertSelection()\nResizeCanvas(64,64)\nUndo()\nRedo()\nUndo()",
        ];
        for s in scripts {
            let mut sess = Session::new(32, 32);
            let _ = sess.run_script(s);
            let first = sess.save_bytes();
            let mut re = Session::empty();
            assert!(re.load_bytes(&first).is_ok(), "load failed for script:\n{s}");
            let second = re.save_bytes();
            assert!(
                first == second,
                "resave not byte-identical ({} vs {} bytes) for script:\n{s}",
                first.len(),
                second.len()
            );
        }
    }

    /// [fuzz FZ-2] Pins the save-time guard itself: a selection mask sized for a different
    /// geometry must trip the `debug_assert!` in `io::save_to_bytes` rather than silently
    /// serialize. Without the guard this state produces FZ-2's exact signature — content
    /// hashes equal (so `assert.roundtrip` stays green) while the resave is 18 bytes
    /// shorter, because `decode_selection`'s out-of-range guard drops the SELC chunk.
    /// The state is manufactured directly: no session op produces it any more.
    #[cfg(debug_assertions)]
    #[test]
    #[should_panic(expected = "selection mask outside storage")]
    fn stale_selection_mask_trips_the_save_guard() {
        use crate::geom::Size;
        use crate::selection::Mask;
        let mut s = Session::new(8, 8);
        let st = s.doc.storage();
        let big = Size::new(st.w * 3, st.h * 3);
        let mut m = Mask::new(big.w as u32, big.h as u32);
        for y in (st.h as i32)..(big.h as i32) {
            for x in (st.w as i32)..(big.w as i32) {
                m.set(x, y, true);
            }
        }
        s.doc.selection = Some(Arc::new(m));
        let _ = s.save_bytes();
    }

    #[test]
    fn rename_layer_via_dsl_and_undo() {
        let mut s = Session::new(16, 16);
        // DSL: index, then free-text name (which may itself contain commas).
        s.run_script("RenameLayer(0, Sky, dawn)").unwrap();
        assert_eq!(s.doc.active_frame().layers[0].name, "Sky, dawn");
        // renaming is undoable (the name is part of frame content)
        assert!(s.doc.undo());
        assert_eq!(s.doc.active_frame().layers[0].name, "Layer 1");
    }

    #[test]
    fn rename_layer_ignores_out_of_range_index() {
        let mut s = Session::new(16, 16);
        s.rename_layer(7, "nope");
        assert_eq!(s.doc.active_frame().layers[0].name, "Layer 1");
        assert!(!s.doc.undo()); // nothing recorded
    }

    #[test]
    fn brush_stroke_is_one_uniform_coat() {
        // Single-coat strokes (ADR 0007): a translucent Brush crossing back over itself lays ONE
        // uniform coat — no overlap darkening, no scrub-back deepening.
        let mut s = Session::new(32, 1);
        s.settings.primary = Rgba8::new(255, 0, 0, 128);
        s.settings.brush_size = 1;
        s.tool = ToolKind::Brush;
        s.pointer_down(0, 0);
        s.pointer_move(31, 0);
        s.pointer_move(0, 0); // scrub back across the whole line
        s.pointer_up();
        for x in 0..32 {
            assert_eq!(s.pixel(0, 0, x, 0).a, 128, "uniform single coat at x={x}");
        }
    }

    // ---- Stroke Draft (ADR 0046) ----

    /// A 16×16 session with a half-transparent red size-1 Brush and Draft on.
    fn draft_session() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Brush); SetBrushSize(1); SetPrimaryColor(#FF000080); SetStrokeDraft(true)").unwrap();
        s
    }

    /// A 16x16 canvas, left half white and right half black, with the Blur tool selected.
    fn blur_session() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Pencil); SetBrushSize(1); SetPrimaryColor(#FFFFFFFF)").unwrap();
        for x in 0..16 {
            let c = if x < 8 { "#FFFFFFFF" } else { "#000000FF" };
            s.run_script(&format!("SetPrimaryColor({c}); Stroke([({x},0),({x},15)])")).unwrap();
        }
        s.run_script("SelectTool(Blur); SetBrushSize(5); SetIntensity(64)").unwrap();
        s
    }

    #[test]
    fn blur_stroke_is_one_coat_and_one_undo_step() {
        let mut s = blur_session();
        let pristine = s.hash_hex_active_layer();
        // A scrub back over the same path must not blur twice (ADR 0007).
        let mut once = blur_session();
        once.run_script("Stroke([(2,8),(13,8)])").unwrap();
        s.run_script("PointerDown(2,8); PointerMove(13,8)").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine, "the layer stays pristine mid-stroke");
        let preview = s.composite_active_bytes();
        s.run_script("PointerMove(2,8); PointerUp()").unwrap();
        assert_eq!(s.composite_active_bytes(), preview, "the commit lands what the preview showed");
        assert_eq!(s.hash_hex_active_layer(), once.hash_hex_active_layer());
        let edge = s.pixel(0, 0, 7, 8).r;
        assert!(edge < 255 && edge > 0, "the white side of the edge turned gray: {edge}");
        assert_eq!(s.pixel(0, 0, 7, 0), Rgba8::WHITE, "pixels the stroke never covered are untouched");
        assert_eq!(s.pixel(0, 0, 0, 8), Rgba8::WHITE, "a covered pixel in a flat area is unchanged");
        // A second stroke is a second coat: it blurs the blurred pixels further.
        s.run_script("Stroke([(2,8),(13,8)])").unwrap();
        assert!(s.pixel(0, 0, 7, 8).r < edge);
        s.run_script("Undo(); Undo()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine);
    }

    #[test]
    fn blur_draft_shares_one_coat_and_reads_intensity_live() {
        let mut one = blur_session();
        one.run_script("Stroke([(2,8),(13,8)])").unwrap();
        let mut s = blur_session();
        let pristine = s.hash_hex_active_layer();
        s.run_script("SetStrokeDraft(true); Stroke([(2,8),(13,8)]); Stroke([(13,8),(2,8)]); Stroke([(7,2),(7,13)])").unwrap();
        assert_eq!(s.stroke_draft_len(), 3);
        assert_eq!(s.hash_hex_active_layer(), pristine);
        assert_eq!(s.pixel(0, 0, 7, 8), Rgba8::WHITE, "the layer itself is still pristine");
        // Intensity belongs to the Draft: turning it up re-blurs every stroke drawn so far.
        let mid = s.composite_active_bytes();
        s.run_script("SetIntensity(255)").unwrap();
        let strong = s.composite_active_bytes();
        assert_ne!(strong, mid);
        s.run_script("SetIntensity(64)").unwrap();
        assert_eq!(s.composite_active_bytes(), mid);
        s.run_script("StrokeDraftUndo()").unwrap(); // the vertical stroke goes
        s.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(
            s.hash_hex_active_layer(),
            one.hash_hex_active_layer(),
            "strokes over the same path in one Draft blur exactly once"
        );
        s.run_script("Undo()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine, "the whole Draft is one undo step");
    }

    #[test]
    fn blur_layer_is_one_coat_over_everything() {
        // The same pixels as a Blur stroke wide enough to cover the canvas.
        let mut stroked = blur_session();
        stroked.run_script("SetBrushShape(Square); SetBrushSize(64); Stroke([(8,8),(8,8)])").unwrap();
        let mut s = blur_session();
        let pristine = s.hash_hex_active_layer();
        s.run_script("BlurLayer()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), stroked.hash_hex_active_layer());
        assert!(s.pixel(0, 0, 7, 0).r < 255 && s.pixel(0, 0, 8, 15).r > 0, "the edge blurred top to bottom");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine, "one undo step");

        // The selection clips it.
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(7,15)]); SelectTool(Blur); BlurLayer()").unwrap();
        assert!(s.pixel(0, 0, 7, 3).r < 255);
        assert_eq!(s.pixel(0, 0, 8, 3), Rgba8::BLACK, "outside the selection: untouched");

        // With Draft on it joins the Draft as one stroke, and Intensity stays live.
        let mut d = blur_session();
        d.run_script("SetStrokeDraft(true); BlurLayer()").unwrap();
        assert_eq!(d.stroke_draft_len(), 1);
        assert_eq!(d.hash_hex_active_layer(), pristine, "the layer is pristine while the Draft is open");
        let preview = d.composite_active_bytes();
        d.run_script("BlurLayer()").unwrap();
        assert_eq!(d.stroke_draft_len(), 2);
        assert_eq!(d.composite_active_bytes(), preview, "pressing twice in one Draft is still one coat");
        d.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(d.composite_active_bytes(), preview);
        assert_eq!(d.hash_hex_active_layer(), stroked.hash_hex_active_layer());

        // From another tool it commits at once, whatever the Draft chip says.
        let mut o = blur_session();
        o.run_script("SetStrokeDraft(true); SelectTool(Brush); BlurLayer()").unwrap();
        assert_eq!(o.stroke_draft_len(), 0);
        assert_eq!(o.hash_hex_active_layer(), stroked.hash_hex_active_layer());

        // A locked layer refuses it.
        let mut l = blur_session();
        l.run_script("SetLayerLocked(0,true); BlurLayer()").unwrap();
        assert_eq!(l.hash_hex_active_layer(), pristine);
    }

    #[test]
    fn blur_respects_the_selection_and_the_precision_dab() {
        let mut s = blur_session();
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(7,15)]); SelectTool(Blur); Stroke([(2,8),(13,8)])").unwrap();
        assert!(s.pixel(0, 0, 7, 8).r < 255, "inside the selection: blurred, reading the black beyond it");
        assert_eq!(s.pixel(0, 0, 8, 8), Rgba8::BLACK, "outside the selection: untouched");
        // The precision Hold dab is a one-dab Blur stroke.
        let mut p = blur_session();
        p.set_cursor(8, 3);
        p.plot_cursor();
        assert!(p.pixel(0, 0, 8, 3).r > 0, "the dab blurred the black side of the edge");
        assert_eq!(p.pixel(0, 0, 8, 12), Rgba8::BLACK);
    }

    #[test]
    fn stroke_draft_lays_one_coat_across_strokes() {
        // Without Draft, two crossing strokes are two coats: the crossing deepens.
        let mut plain = Session::new(16, 16);
        plain.run_script("SelectTool(Brush); SetBrushSize(1); SetPrimaryColor(#FF000080)").unwrap();
        plain.run_script("Stroke([(0,8),(15,8)]); Stroke([(8,0),(8,15)])").unwrap();
        assert!(plain.pixel(0, 0, 8, 8).a > 128);

        let mut s = draft_session();
        let pristine = s.hash_hex_active_layer();
        s.run_script("Stroke([(0,8),(15,8)]); Stroke([(8,0),(8,15)])").unwrap();
        assert_eq!(s.stroke_draft_len(), 2);
        assert!(s.state_json().contains("\"stroke_draft\":2"));
        assert_eq!(s.hash_hex_active_layer(), pristine, "the layer stays pristine while the Draft is open");
        assert!(!s.is_quiescent(), "an open Draft is not a checkpoint moment");
        let preview = s.composite_active_bytes();
        s.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert_eq!(s.pixel(0, 0, 8, 8).a, 128, "the crossing is ONE coat");
        assert_eq!(s.pixel(0, 0, 0, 8).a, 128);
        assert_eq!(s.pixel(0, 0, 8, 15).a, 128);
        assert_eq!(s.composite_active_bytes(), preview, "the commit lands exactly what the Draft showed");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine, "the whole Draft is one undo step");
    }

    #[test]
    fn stroke_draft_undo_takes_back_one_stroke_and_the_first_closes_it() {
        let mut s = draft_session();
        s.run_script("Stroke([(0,8),(15,8)])").unwrap();
        let one = s.composite_active_bytes();
        s.run_script("Stroke([(8,0),(8,15)])").unwrap();
        assert_ne!(s.composite_active_bytes(), one);
        s.run_script("StrokeDraftUndo()").unwrap();
        assert_eq!(s.stroke_draft_len(), 1);
        assert_eq!(s.composite_active_bytes(), one, "back to the Draft after its first stroke");
        s.run_script("StrokeDraftUndo()").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert!(s.live_coat().is_none());
        assert!(s.is_quiescent());
        s.run_script("StrokeDraftUndo(); StrokeDraftCommit(); StrokeDraftCancel()").unwrap(); // all no-ops
        assert!(!s.state_json().contains("\"can_undo\":true"), "nothing was ever recorded");
    }

    #[test]
    fn stroke_draft_cancel_leaves_the_document_untouched() {
        let mut s = draft_session();
        let pristine = s.hash_hex_active_layer();
        let blank = s.composite_active_bytes();
        s.run_script("Stroke([(0,8),(15,8)]); PointerDown(8,0); PointerMove(8,9); StrokeDraftCancel()").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert!(s.is_quiescent(), "the in-flight stroke went with the Draft");
        assert_eq!(s.composite_active_bytes(), blank);
        assert_eq!(s.hash_hex_active_layer(), pristine);
    }

    #[test]
    fn stroke_draft_color_is_live_and_size_applies_onward() {
        let mut s = draft_session();
        s.run_script("Stroke([(0,2),(15,2)]); SetPrimaryColor(#0000FFFF); SetBrushSize(3); SetBrushShape(Square)").unwrap();
        s.run_script("Stroke([(0,10),(15,10)]); StrokeDraftCommit()").unwrap();
        // The first stroke kept its 1-px width but took the new color; the second is 3 px.
        assert_eq!(s.pixel(0, 0, 4, 2), Rgba8::new(0, 0, 255, 255));
        assert_eq!(s.pixel(0, 0, 4, 1).a, 0);
        assert_eq!(s.pixel(0, 0, 4, 3).a, 0);
        for y in 9..=11 {
            assert_eq!(s.pixel(0, 0, 4, y), Rgba8::new(0, 0, 255, 255));
        }
    }

    #[test]
    fn stroke_draft_dies_with_its_context() {
        // ADR 0011, enforced by the engine: tool, layer, and frame changes drop the Draft.
        for leave in ["SelectTool(Pencil)", "AddLayer()", "AddFrame()", "ResizeCanvas(8,8)"] {
            let mut s = draft_session();
            let pristine = s.doc.frames[0].layers[0].pixels.snapshot();
            s.run_script("Stroke([(0,8),(15,8)])").unwrap();
            s.run_script(leave).unwrap();
            assert_eq!(s.stroke_draft_len(), 0, "{leave} cancels the Draft");
            assert!(s.live_coat().is_none());
            if leave != "ResizeCanvas(8,8)" {
                assert!(s.doc.frames[0].layers[0].pixels.diff_from(&pristine).is_empty(), "{leave}: nothing landed");
            }
        }
        // A setting that is not a context change leaves it open.
        let mut s = draft_session();
        s.run_script("Stroke([(0,8),(15,8)]); SetBrushSize(5); SetAA(true); SelectTool(Brush)").unwrap();
        assert_eq!(s.stroke_draft_len(), 1);
    }

    #[test]
    fn stroke_draft_off_commits_the_open_draft() {
        let mut s = draft_session();
        s.run_script("Stroke([(0,8),(15,8)]); Stroke([(8,0),(8,15)]); SetStrokeDraft(false)").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert_eq!(s.pixel(0, 0, 8, 8).a, 128);
        // And strokes commit at lift again.
        s.run_script("Stroke([(0,3),(15,3)])").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert_eq!(s.pixel(0, 0, 5, 3).a, 128);
    }

    #[test]
    fn stroke_draft_canceled_stroke_leaves_the_earlier_ones() {
        let mut s = draft_session();
        s.run_script("Stroke([(0,8),(15,8)])").unwrap();
        let one = s.composite_active_bytes();
        s.run_script("PointerDown(8,0); PointerMove(8,15); CancelStroke()").unwrap();
        assert_eq!(s.stroke_draft_len(), 1);
        assert_eq!(s.composite_active_bytes(), one);
        // A canceled FIRST stroke closes the Draft it opened.
        let mut s = draft_session();
        s.run_script("PointerDown(8,0); PointerMove(8,15); CancelStroke()").unwrap();
        assert_eq!(s.stroke_draft_len(), 0);
        assert!(s.is_quiescent());
    }

    #[test]
    fn stroke_draft_takes_the_precision_pen_and_the_spray_dab() {
        let mut s = draft_session();
        let pristine = s.hash_hex_active_layer();
        s.run_script("SetCursor(2,8); CursorPenDown(); CursorStrokeBegin(); MoveCursor(10,0); CursorStrokeEnd()").unwrap();
        s.run_script("SetCursor(8,2); CursorStrokeBegin(); MoveCursor(0,10); CursorStrokeEnd(); CursorPenUp()").unwrap();
        assert_eq!(s.stroke_draft_len(), 3, "the Hold dab and each segment");
        assert_eq!(s.hash_hex_active_layer(), pristine);
        s.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 8, 8).a, 128, "one coat at the crossing");
        assert_eq!(s.pixel(0, 0, 2, 8).a, 128, "the Hold dab");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.hash_hex_active_layer(), pristine);

        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(AirbrushSoft); SetBrushSize(4); SetIntensity(100); SetStrokeDraft(true)").unwrap();
        s.run_script("SetCursor(10,10); AirbrushCursor(); AirbrushCursor(); SetCursor(12,10); AirbrushCursor()").unwrap();
        assert_eq!(s.stroke_draft_len(), 3);
        s.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 10, 10).a, 100, "three dabs, one coat: the peak is Intensity");
    }

    #[test]
    fn stroke_draft_eraser_commits_one_step_and_arms_repeat() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#00FF00FF); Stroke([(0,0),(15,15)])")
            .unwrap();
        s.run_script("SelectTool(Eraser); SetBrushSize(1); SetStrokeDraft(true)").unwrap();
        s.run_script("Stroke([(0,4),(15,4)]); Stroke([(0,9),(15,9)])").unwrap();
        assert_eq!(s.pixel(0, 0, 3, 4).a, 255, "nothing erased before the commit");
        assert_ne!(s.repeat_label(), Some("Erase"));
        s.run_script("StrokeDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 3, 4).a, 0);
        assert_eq!(s.pixel(0, 0, 3, 9).a, 0);
        assert_eq!(s.repeat_label(), Some("Erase"), "the committed Draft is the Repeat record");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.pixel(0, 0, 3, 4).a, 255);
        assert_eq!(s.pixel(0, 0, 3, 9).a, 255, "both strokes were one step");
    }

    #[test]
    fn stroke_draft_scatter_is_one_field_and_replays_identically() {
        let run = || {
            let mut s = Session::new(48, 48);
            s.run_script("SetSeed(7); SelectTool(AirbrushMist); SetBrushSize(8); SetIntensity(200); SetStrokeDraft(true)")
                .unwrap();
            s.run_script("Stroke([(8,8),(40,8)]); Stroke([(8,8),(40,8)]); Stroke([(8,20),(40,30)])").unwrap();
            let once = {
                let mut t = Session::new(48, 48);
                t.run_script("SetSeed(7); SelectTool(AirbrushMist); SetBrushSize(8); SetIntensity(200); SetStrokeDraft(true)")
                    .unwrap();
                t.run_script("Stroke([(8,8),(40,8)]); Stroke([(8,20),(40,30)]); StrokeDraftCommit()").unwrap();
                t.hash_hex_active_layer()
            };
            s.run_script("StrokeDraftCommit()").unwrap();
            assert_eq!(s.hash_hex_active_layer(), once, "re-stroking the same path inside a Draft adds nothing");
            s.hash_hex_active_layer()
        };
        assert_eq!(run(), run());
    }

    #[test]
    fn brush_stroke_is_event_rate_invariant() {
        // The same straight drag delivered as many tiny moves must paint the identical result as
        // one big move — output depends on the path geometry, never on event chattiness.
        let painted = |chop: bool| {
            let mut s = Session::new(32, 1);
            s.settings.primary = Rgba8::WHITE;
            s.settings.brush_size = 1;
            s.tool = ToolKind::Brush;
            s.pointer_down(0, 0);
            if chop {
                for x in 1..=31 {
                    s.pointer_move(x, 0);
                }
            } else {
                s.pointer_move(31, 0);
            }
            s.pointer_up();
            s.hash_hex_active_layer()
        };
        assert_eq!(painted(true), painted(false));
    }

    #[test]
    fn brush_stroke_paints_a_solid_line() {
        // Dabs land at every path pixel (there is no spacing): a 1px brush drag is a solid line.
        let mut s = Session::new(16, 1);
        s.settings.primary = Rgba8::WHITE;
        s.settings.brush_size = 1;
        s.tool = ToolKind::Brush;
        s.pointer_down(0, 0);
        s.pointer_move(15, 0);
        s.pointer_up();
        for x in 0..16 {
            assert_eq!(s.pixel(0, 0, x, 0), Rgba8::WHITE, "x={}", x);
        }
    }

    #[test]
    fn mid_stroke_layer_is_pristine_and_preview_equals_commit() {
        // While a single-coat stroke is live the document layer is untouched (raw readers see
        // the pre-stroke state) yet the composite shows the stroke; and the mid-stroke composite
        // equals the post-commit composite bit for bit (the shared resolve path).
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.settings.brush_size = 3;
        s.tool = ToolKind::Brush;
        let pristine_layer = s.hash_hex_active_layer();
        let pristine_composite = s.composite_frame_bytes(0);
        s.pointer_down(2, 8);
        s.pointer_move(13, 8);
        assert_eq!(s.hash_hex_active_layer(), pristine_layer, "layer pristine mid-stroke");
        let mid = s.composite_frame_bytes(0);
        assert_ne!(mid, pristine_composite, "the composite shows the live coat");
        s.pointer_up();
        assert_ne!(s.hash_hex_active_layer(), pristine_layer, "commit landed in the layer");
        assert_eq!(s.composite_frame_bytes(0), mid, "preview == commit, bit for bit");
    }

    #[test]
    fn scatter_stroke_is_seed_deterministic_via_dsl() {
        // Dots draws exactly one RNG seed per stroke: same session seed + same path = identical
        // pixels; a different seed re-rolls the field.
        let run = |seed: u64| {
            let mut s = Session::new(32, 32);
            s.run_script(&format!(
                "SetSeed({seed})\nSelectTool(Airbrush)\nSetBrushSize(6)\nSetIntensity(120)\n\
                 SetPrimaryColor(#FFFFFFFF)\nStroke([(4,16),(27,16)])"
            ))
            .unwrap();
            s.hash_hex_active_layer()
        };
        assert_eq!(run(5), run(5));
        assert_ne!(run(5), run(6));
    }

    #[test]
    fn soft_stroke_caps_at_intensity_and_strokes_build() {
        // One Soft stroke caps at the frozen Intensity no matter the scrubbing; lifting and
        // stroking again builds toward opaque (buildup lives BETWEEN strokes now).
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.settings.brush_size = 4;
        s.settings.intensity = 200;
        s.tool = ToolKind::AirbrushSoft;
        s.pointer_down(8, 8);
        s.pointer_move(9, 8);
        s.pointer_move(8, 8); // scrub — must not deepen
        s.pointer_up();
        let one = s.pixel(0, 0, 8, 8).a;
        assert_eq!(one, 200, "a single stroke caps at Intensity");
        s.pointer_down(8, 8);
        s.pointer_up();
        assert!(s.pixel(0, 0, 8, 8).a > one, "a second stroke builds");
    }

    #[test]
    fn dodge_applies_once_per_stroke() {
        // Single-coat Dodge (ADR 0007): a drag across a gray row — with a scrub back over the
        // whole of it — lightens every covered pixel exactly once, uniformly.
        let mut s = Session::new(32, 1);
        s.settings.brush_size = 1;
        // Fill the row with mid-gray so there is something to lighten.
        s.settings.primary = Rgba8::rgb(100, 100, 100);
        s.tool = ToolKind::Pencil;
        s.pointer_down(0, 0);
        s.pointer_move(31, 0);
        s.pointer_up();
        s.tool = ToolKind::Dodge;
        s.settings.intensity = 255;
        s.pointer_down(0, 0);
        s.pointer_move(31, 0);
        s.pointer_move(0, 0); // scrub back — must not lighten twice
        s.pointer_up();
        let once = s.pixel(0, 0, 0, 0).r;
        assert!(once > 100, "dodge lightened");
        for x in 0..32 {
            assert_eq!(s.pixel(0, 0, x, 0).r, once, "uniform once-per-stroke shift at x={x}");
        }
    }

    #[test]
    fn dodge_and_burn_follow_the_shared_aa_flag() {
        // One dab on a gray field; the colors the layer then holds tell a hard edge (two) from
        // a soft one (more). ADR 0096.
        let colors = |tool: &str, aa: bool, shape: &str, size: u32| {
            let mut s = Session::empty();
            s.run_script(&format!(
                "NewDocument(24,24)\nSetPrimaryColor(#808080FF); SelectAll(); FillSelection(); SelectNone()\n\
                 SelectTool({tool}); SetIntensity(255); SetBrushShape({shape}); SetBrushSize({size}); SetAA({aa})\n\
                 PointerDown(12,12); PointerMove(15,13)"
            ))
            .unwrap();
            let shown = s.composite_active_bytes();
            s.pointer_up();
            let mut set = std::collections::BTreeSet::new();
            for y in 0..24 {
                for x in 0..24 {
                    let p = s.pixel(0, 0, x, y);
                    let i = ((y * 24 + x) * 4) as usize;
                    assert_eq!([p.r, p.g, p.b, p.a], shown[i..i + 4], "preview equals commit");
                    assert_eq!(p.a, 255);
                    set.insert(p.r);
                }
            }
            set.len()
        };
        for tool in ["Dodge", "Burn"] {
            assert_eq!(colors(tool, false, "Round", 7), 2);
            assert!(colors(tool, true, "Round", 7) > 3, "{tool}: a soft rim");
            assert_eq!(colors(tool, true, "Square", 7), 2, "a Square brush stays hard");
            assert_eq!(colors(tool, true, "Round", 1), 2, "size 1 stays hard");
        }
    }

    #[test]
    fn shape_rotation_renders_a_rotated_figure() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.settings.shape_fill = true;
        s.tool = ToolKind::Rectangle;
        // An 8-wide × 2-tall rect rotated 90° → a 2-wide × 8-tall bar centered at (8,6). The corners
        // passed are the already-rotated ones (as the shell sends them).
        s.shape_set(9, 2, 7, 10);
        s.set_shape_rotation(1571); // ≈ 90° (π/2) in milliradians
        s.shape_commit();
        assert_eq!(s.pixel(0, 0, 8, 6), Rgba8::WHITE); // center
        assert_eq!(s.pixel(0, 0, 8, 4), Rgba8::WHITE); // up the (now) long axis
        assert_eq!(s.pixel(0, 0, 8, 8), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 12, 6), Rgba8::TRANSPARENT); // off the narrow axis
        assert!(s.doc.undo());
    }

    #[test]
    fn add_frame_at_inserts_right_of_the_given_frame() {
        let mut s = Session::new(8, 8);
        s.add_frame(); // 2 frames (0,1)
        s.add_frame(); // 3 frames (0,1,2)
        let id1 = s.doc.frames[1].id;
        s.add_frame_at(1); // insert a blank frame at index 1 (right of frame 0)
        assert_eq!(s.doc.frames.len(), 4);
        assert_eq!(s.doc.active_frame, 1, "the new frame becomes active");
        assert_eq!(s.doc.frames[2].id, id1, "the old frame 1 shifted right to index 2");
        assert!(s.doc.undo(), "one undo removes the inserted frame");
        assert_eq!(s.doc.frames.len(), 3);
    }

    #[test]
    fn play_starts_from_the_active_frame() {
        let mut s = Session::new(8, 8);
        s.add_frame(); // 2 frames
        s.add_frame(); // 3 frames (0,1,2)
        s.set_active_frame(2);
        s.play();
        assert_eq!(s.current_play_frame(), 2, "playback begins at the active frame, not frame 0");
        // Advancing past the last frame wraps back to the start, so every frame is still reached.
        let total: u64 = s.doc.frames.iter().map(|f| f.duration_us as u64).sum();
        s.advance_clock_ms(total / 1000); // one full loop forward
        assert_eq!(s.current_play_frame(), 2, "a full loop returns to the start frame");
    }

    // [battery F15/R3] The cached play_status must agree with the scan-based
    // current_play_frame at every position, survive duration edits (cache invalidation),
    // and report a usable (≥1 ms, lower-bound) wait — in Loop and PingPong modes.
    #[test]
    fn play_status_matches_scan_and_invalidates() {
        let mut s = Session::new(8, 8);
        s.run_script("AddFrame()\nAddFrame()\nAddFrame()").unwrap();
        s.run_script("SetFrameDuration(0, 100)\nSetFrameDuration(1, 250)").unwrap();
        s.run_script("SetFrameDuration(2, 40)\nSetFrameDuration(3, 500)\nPlay()").unwrap();
        for mode in ["Loop", "PingPong"] {
            s.run_script(&format!("SetLoopMode({mode})")).unwrap();
            for _ in 0..300 {
                s.run_script("AdvanceClock(37)").unwrap();
                let expect = s.current_play_frame();
                let (frame, wait_us) = s.play_status();
                assert_eq!(frame, expect, "cached frame diverged ({mode})");
                assert!(wait_us >= 1_000, "wait floor violated ({mode})");
                // Lower bound: advancing by strictly less than the reported wait must
                // not change the visible frame.
                let safe_ms = wait_us / 1_000;
                if safe_ms > 1 {
                    s.run_script(&format!("AdvanceClock({})", safe_ms - 1)).unwrap();
                    assert_eq!(
                        s.current_play_frame(),
                        expect,
                        "frame changed inside the reported wait ({mode})"
                    );
                }
            }
            // Invalidation: a duration edit mid-playback must be reflected immediately.
            s.run_script("SetFrameDuration(1, 60)").unwrap();
            for _ in 0..100 {
                s.run_script("AdvanceClock(23)").unwrap();
                assert_eq!(s.play_status().0, s.current_play_frame(), "post-edit ({mode})");
            }
            s.run_script("SetFrameDuration(1, 250)").unwrap();
        }
    }

    // ADR 0085: playback holds a 4 s frame for all of its 4 s, and reports the whole wait.
    #[test]
    fn playback_holds_a_four_second_frame() {
        let mut s = Session::new(8, 8);
        s.run_script("AddFrame()\nSetFrameDuration(0, 4000)\nSetFrameDuration(1, 100)").unwrap();
        assert_eq!(s.doc.frames[0].duration_us, 4_000_000);
        s.run_script("SetActiveFrame(0)\nPlay()").unwrap();
        let (frame, wait_us) = s.play_status();
        assert_eq!((frame, wait_us), (0, 4_000_000));
        s.run_script("AdvanceClock(3999)").unwrap();
        assert_eq!(s.current_play_frame(), 0);
        s.run_script("AdvanceClock(1)").unwrap();
        assert_eq!(s.current_play_frame(), 1);
        s.run_script("AdvanceClock(100)").unwrap();
        assert_eq!(s.current_play_frame(), 0, "the loop wraps");
    }

    #[test]
    fn add_layer_at_inserts_at_the_given_index() {
        let mut s = Session::new(8, 8);
        s.add_layer(); // 2 layers (0,1)
        let bottom = s.doc.active_frame().layers[0].id;
        s.add_layer_at(1); // insert above layer 0
        let f = s.doc.active_frame();
        assert_eq!(f.layers.len(), 3);
        assert_eq!(f.active_layer, 1, "the new layer becomes active");
        assert_eq!(f.layers[0].id, bottom, "layer 0 stays at the bottom");
        assert!(s.doc.undo());
    }

    #[test]
    fn triangle_tip_skews_the_apex_to_a_right_triangle() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.settings.shape_fill = false;
        s.settings.line_width = 1;
        s.tool = ToolKind::Triangle;
        // Box corners (2,2)-(12,12): apex at top edge (y=2). tip=+1 → apex over the right base
        // corner (x≈12), forming a right triangle whose right edge is the vertical line x=12.
        s.shape_set(2, 2, 12, 12);
        s.set_triangle_tip(1000);
        s.shape_commit();
        // The vertical right edge is drawn down the right side…
        assert_eq!(s.pixel(0, 0, 12, 2), Rgba8::WHITE, "apex at top-right");
        assert_eq!(s.pixel(0, 0, 12, 7), Rgba8::WHITE, "right edge is vertical");
        assert_eq!(s.pixel(0, 0, 12, 12), Rgba8::WHITE, "bottom-right corner");
        // …and the top edge is NOT centered above the base any more (top-left has no apex).
        assert_eq!(s.pixel(0, 0, 7, 2), Rgba8::TRANSPARENT, "no centered apex");
        assert!(s.doc.undo());
    }

    #[test]
    fn shape_draft_endpoints_may_leave_canvas_and_crop() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::rgb(0, 200, 0);
        s.settings.shape_fill = true;
        s.tool = ToolKind::Rectangle;
        // A filled rect from (2,2) running off the right/bottom edges.
        s.shape_set(2, 2, 20, 20);
        let (_, b) = s.shape_draft().unwrap();
        assert!(b.x > 7 && b.y > 7, "endpoint is kept off-canvas (not capped to the edge): {b:?}");
        s.shape_commit();
        // The on-canvas portion fills; the rest is cropped (no panic, no out-of-bounds writes).
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::rgb(0, 200, 0));
        assert_eq!(s.pixel(0, 0, 7, 7), Rgba8::rgb(0, 200, 0));
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT); // left of the rect's a=2
    }

    #[test]
    fn gradient_draft_previews_and_commits() {
        let mut s = Session::new(16, 1);
        s.tool = ToolKind::Gradient;
        s.settings.gradient = tool::GradientSpec {
            kind: GradientKind::Linear,
            stops: vec![Stop::new(Rgba8::rgb(255, 0, 0), 0.0), Stop::new(Rgba8::rgb(0, 0, 255), 1.0)],
            smoothstep: false,
            dither: tool::DitherKind::Off,
        };
        s.shape_set(0, 0, 15, 0); // horizontal red→blue gradient, drafted but not committed

        // Previews in the display buffer…
        let disp = s.display_bytes(false, false, false);
        assert_eq!(&disp[0..4], &[255, 0, 0, 255], "left end is red in the preview");
        // …but writes no pixels and records no undo yet.
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT);
        assert!(!s.doc.can_undo());

        s.shape_commit();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::rgb(255, 0, 0));
        assert_eq!(s.pixel(0, 0, 15, 0), Rgba8::rgb(0, 0, 255));
        assert!(s.shape_draft().is_none());
        assert!(s.doc.undo()); // a single undo step
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT);
    }

    #[test]
    fn gradient_blends_over_content_and_previews_the_composite() {
        // A yellow→transparent gradient over existing content must composite source-over (not
        // overwrite), and the draft preview must show exactly what Commit produces.
        let mut s = Session::new(16, 1);
        let red = Rgba8::rgb(255, 0, 0);
        let o = s.doc.origin(); // layer buffers are storage-indexed: canvas (x,y) = storage (x+o.x, y+o.y)
        {
            let buf = &mut s.doc.active_frame_mut().active_layer_mut().pixels;
            buf.set(o.x + 8, o.y, red);
            buf.set(o.x + 15, o.y, red);
        }
        s.tool = ToolKind::Gradient;
        s.settings.gradient = tool::GradientSpec {
            kind: GradientKind::Linear,
            stops: vec![Stop::new(Rgba8::new(255, 255, 0, 255), 0.0), Stop::new(Rgba8::new(255, 255, 0, 0), 1.0)],
            smoothstep: false,
            dither: tool::DitherKind::Off,
        };
        s.shape_set(0, 0, 15, 0); // opaque yellow at x=0 fading to fully transparent at x=15

        // Mid-ramp expectation: the gradient color at x=8, source-over the red underneath.
        let g8 = tool::gradient_eval(
            GradientKind::Linear,
            &s.settings.gradient.stops,
            Point::new(0, 0),
            Point::new(15, 0),
            8,
            0,
            false,
            None,
        );
        let blended = crate::color::over(g8, red);

        // The draft preview composites gradient-over-content…
        let disp = s.display_bytes(false, false, false);
        assert_eq!(&disp[0..4], &[255, 255, 0, 255], "opaque end is pure yellow");
        assert_eq!(&disp[8 * 4..9 * 4], &[blended.r, blended.g, blended.b, 255], "mid-ramp blends over the red");
        assert_eq!(&disp[15 * 4..16 * 4], &[255, 0, 0, 255], "content shows through the transparent end");
        // …while the document stays untouched until Commit.
        assert_eq!(s.pixel(0, 0, 8, 0), red);
        assert!(!s.doc.can_undo());

        s.shape_commit();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::new(255, 255, 0, 255));
        assert_eq!(s.pixel(0, 0, 8, 0), blended, "commit matches the preview per pixel");
        assert_eq!(s.pixel(0, 0, 15, 0), red, "the fully transparent end leaves content untouched");
    }

    #[test]
    fn shape_draft_previews_but_commits_only_on_demand() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::rgb(255, 0, 0);
        s.tool = ToolKind::Line;
        s.shape_set(0, 0, 0, 5); // a vertical red line, drafted but not committed

        // It previews in the display buffer…
        let disp = s.display_bytes(false, false, false);
        let idx = (3 * 16) * 4; // pixel (0, 3) lies on the line
        assert_eq!(&disp[idx..idx + 4], &[255, 0, 0, 255], "draft should preview in display");
        // …but writes no pixels and records no undo yet.
        assert_eq!(s.pixel(0, 0, 0, 3), Rgba8::TRANSPARENT);
        assert!(!s.doc.can_undo());
        assert_eq!(s.shape_draft(), Some((Point::new(0, 0), Point::new(0, 5))));

        s.shape_commit(); // now it lands as one undo edit
        assert_eq!(s.pixel(0, 0, 0, 3), Rgba8::rgb(255, 0, 0));
        assert!(s.shape_draft().is_none());
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 0, 3), Rgba8::TRANSPARENT);
        assert!(!s.doc.undo()); // exactly one step
    }

    #[test]
    fn shape_draft_endpoint_adjust_then_commit() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Rectangle;
        s.settings.shape_fill = false;
        s.shape_set(2, 2, 6, 6);
        s.shape_set(4, 4, 6, 6); // re-drag the first endpoint to (4,4)
        s.shape_commit();
        assert_eq!(s.pixel(0, 0, 4, 4), Rgba8::WHITE); // new corner drawn
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT); // old corner abandoned
    }

    #[test]
    fn line_width_thickens_the_line() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Line;
        s.settings.line_width = 3; // a 3 px round stamp → 3px-thick line
        s.shape_set(2, 8, 12, 8); // horizontal line at y=8
        s.shape_commit();
        // a 3px-thick horizontal line covers y = 7, 8, 9 at the interior
        assert_eq!(s.pixel(0, 0, 6, 7), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 6, 8), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 6, 9), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 6, 5), Rgba8::TRANSPARENT); // not 5px thick
    }

    #[test]
    fn swap_palette_colors_reorders() {
        let mut s = Session::new(16, 16);
        s.run_script("AddPaletteColor(#FF0000FF); AddPaletteColor(#00FF00FF)").unwrap();
        let before = s.doc.palette().colors.clone();
        s.swap_palette_colors(0, 1);
        let after = s.doc.palette().colors.clone();
        assert_eq!(after[0], before[1]);
        assert_eq!(after[1], before[0]);
        s.swap_palette_colors(0, 99); // out of range → no-op
        assert_eq!(s.doc.palette().colors, after);
    }

    #[test]
    fn color_names_set_clear_and_follow_their_entry() {
        let mut s = Session::new(16, 16);
        s.run_script("ClearPalette(); AddPaletteColor(#FF0000FF); AddPaletteColor(#00FF00FF); AddPaletteColor(#0000FFFF)").unwrap();
        s.run_script("NamePaletteColor(0, Fire red)").unwrap();
        s.run_script("NamePaletteColor(2, Sea, deep)").unwrap(); // commas allowed in the name
        fn names(s: &Session) -> Vec<Option<String>> {
            s.doc.palette().color_names.clone()
        }
        assert_eq!(names(&s), vec![Some("Fire red".into()), None, Some("Sea, deep".into())]);
        // The name belongs to the slot: it survives an in-place color edit…
        s.run_script("EditPaletteColor(0, #123456FF)").unwrap();
        assert_eq!(names(&s)[0].as_deref(), Some("Fire red"));
        // …follows swaps and duplication…
        s.run_script("SwapPaletteColors(0, 1)").unwrap();
        assert_eq!(names(&s), vec![None, Some("Fire red".into()), Some("Sea, deep".into())]);
        s.run_script("DuplicatePaletteColor(2)").unwrap();
        assert_eq!(names(&s)[3].as_deref(), Some("Sea, deep"));
        // …and dies with its entry.
        s.run_script("RemovePaletteColor(1)").unwrap();
        assert_eq!(names(&s), vec![None, Some("Sea, deep".into()), Some("Sea, deep".into())]);
        // Empty (or whitespace) name clears; lockstep length is preserved throughout.
        s.run_script("NamePaletteColor(1, )").unwrap();
        assert_eq!(names(&s), vec![None, None, Some("Sea, deep".into())]);
        assert_eq!(s.doc.palette().color_names.len(), s.doc.palette().colors.len());
    }

    #[test]
    fn color_names_co_sort_with_their_colors() {
        let mut s = Session::new(16, 16);
        // A gray and a saturated red: sort puts grays first, so the pair reverses.
        s.run_script("ClearPalette(); AddPaletteColor(#FF0000FF); AddPaletteColor(#808080FF)").unwrap();
        s.run_script("NamePaletteColor(0, red); NamePaletteColor(1, gray)").unwrap();
        s.run_script("SortPalette()").unwrap();
        let p = s.doc.palette();
        assert_eq!(p.colors[0], Rgba8::rgb(128, 128, 128));
        assert_eq!(p.color_names, vec![Some("gray".into()), Some("red".into())]);
    }

    #[test]
    fn shape_cancel_discards_without_drawing() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Line;
        s.shape_set(0, 0, 5, 5);
        s.shape_cancel();
        assert!(s.shape_draft().is_none());
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT);
        assert!(!s.doc.can_undo());
        // and the discarded draft no longer previews
        let disp = s.display_bytes(false, false, false);
        let idx = (3 * 16 + 3) * 4;
        assert_eq!(&disp[idx..idx + 4], &[0, 0, 0, 0]);
    }

    #[test]
    fn cancel_stroke_discards_changes_without_undo() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(2, 2); // a committed dot (one undo step)
        s.pointer_down(8, 8); // begin a fresh stroke, stamps (8,8)
        assert_eq!(s.pixel(0, 0, 8, 8), Rgba8::WHITE);
        s.cancel_stroke(); // abort: (8,8) reverted, nothing recorded
        assert_eq!(s.pixel(0, 0, 8, 8), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE); // earlier dot intact
        assert!(s.doc.undo()); // exactly one undo step — the first dot
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert!(!s.doc.undo()); // the aborted stroke left no undo behind
    }

    #[test]
    fn reentrant_pointer_down_does_not_corrupt_undo() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        // a malformed sequence: a second pointer_down before the first's pointer_up
        s.pointer_down(3, 3);
        s.pointer_down(9, 9); // must finalize the first stroke, not orphan its baseline
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 9, 9), Rgba8::WHITE);
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 9, 9), Rgba8::TRANSPARENT);
        assert!(s.doc.undo()); // the first dot is still undoable (not orphaned)
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT);
    }

    #[test]
    fn select_by_alpha_selects_opaque_pixels() {
        let mut s = Session::new(8, 8);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(0, 0); // one opaque pixel (alpha 255); the rest are fully transparent
        // cutoff 0 → select all non-transparent pixels (alpha > 0)
        s.settings.alpha_cutoff = 0;
        s.run_script("SelectByAlpha(Replace)").unwrap();
        let sel = SelCanvas(&s);
        assert!(sel.get(0, 0), "the opaque pixel IS selected at cutoff 0");
        assert!(!sel.get(3, 3), "a transparent pixel is NOT selected");
        // A translucent pixel (alpha 128) is selected only while the cutoff is below 128.
        s.settings.primary = Rgba8::new(255, 0, 0, 128);
        s.tap(1, 1);
        s.settings.alpha_cutoff = 128;
        s.run_script("SelectByAlpha(Replace)").unwrap();
        let sel = SelCanvas(&s);
        assert!(!sel.get(1, 1), "alpha 128 is not > cutoff 128 → not selected");
        assert!(sel.get(0, 0), "alpha 255 > cutoff 128 → still selected");
    }

    #[test]
    fn move_tool_moves_layer_when_no_selection_and_pixels_when_selected() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(2, 2);
        s.tap(8, 8);
        s.tool = ToolKind::Move;
        // No selection → drag moves the whole layer by (+3,+3).
        s.pointer_down(0, 0);
        s.pointer_move(3, 3);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::WHITE); // 2,2 → 5,5
        assert_eq!(s.pixel(0, 0, 11, 11), Rgba8::WHITE); // 8,8 → 11,11
        // Now select just the pixel at (5,5) and drag → only that pixel moves.
        s.tool = ToolKind::SelectRect;
        s.pointer_down(5, 5);
        s.pointer_up(); // 1px selection at (5,5)
        s.tool = ToolKind::Move;
        s.pointer_down(5, 5);
        s.pointer_move(6, 5); // move selected pixel right by 1
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 6, 5), Rgba8::WHITE); // selected pixel moved
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::TRANSPARENT); // its origin cleared
        assert_eq!(s.pixel(0, 0, 11, 11), Rgba8::WHITE); // the other pixel stayed
    }

    #[test]
    fn wrap_mode_wraps_layer_pixels_around_edges() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 1); // opaque pixel near the top-left
        s.tool = ToolKind::Move; // no selection → layer move
        s.set_active_layer(0);
        s.settings.wrap = true;
        // drag left-and-up by 3 → (1,1) would go to (-2,-2); with wrap it lands at (14,14)
        s.pointer_down(8, 8);
        s.pointer_move(5, 5);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 14, 14), Rgba8::WHITE, "pixel wrapped to the far corner");
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT, "origin cleared");
        // nothing was lost: undo restores the original
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 14, 14), Rgba8::TRANSPARENT);
    }

    #[test]
    fn wrap_mode_wraps_selected_pixels_and_mask() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(1, 1);
        // select just that pixel
        s.tool = ToolKind::SelectRect;
        s.pointer_down(1, 1);
        s.pointer_up();
        // move the selection left-and-up by 3 with wrap → (1,1) → (14,14)
        s.tool = ToolKind::Move;
        s.settings.wrap = true;
        s.pointer_down(8, 8);
        s.pointer_move(5, 5);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 14, 14), Rgba8::WHITE, "selected pixel wrapped");
        assert_eq!(s.pixel(0, 0, 1, 1), Rgba8::TRANSPARENT, "origin cleared");
        let sel = SelCanvas(&s);
        assert!(sel.get(14, 14), "the selection followed the pixel");
        assert!(!sel.get(1, 1));
    }

    #[test]
    fn protect_pixels_clamps_layer_move_on_canvas() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // opaque pixel at the top-left corner of layer 0
        s.settings.protect_pixels = true;
        s.tool = ToolKind::Move; // no selection → layer move
        s.set_active_layer(0);
        // try to drag up-and-left by 5 → would push the corner pixel off-canvas; must be clamped
        s.pointer_down(8, 8);
        s.pointer_move(3, 3);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE); // stayed put
        // moving right by 3 is legal and applies
        s.pointer_down(0, 0);
        s.pointer_move(3, 0);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 3, 0), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT);
    }

    /// A 16×16 document whose layer 0 holds an opaque blob overhanging every canvas edge into the
    /// gutter (the only way pixels get there: paste): the union opaque bbox is larger than the
    /// canvas on both axes, so Protect-pixels can't be satisfied by any move.
    fn doc_surrounded_by_gutter_pixels() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script(
            "SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#FF0000FF); \
             Stroke([(4,4),(11,11)]); SelectAll(); Copy(); SelectNone(); \
             PasteDraft(); PasteMove(-8,-8); PasteCommit(); PasteDraft(); PasteMove(8,-8); PasteCommit(); \
             PasteDraft(); PasteMove(-8,8); PasteCommit(); PasteDraft(); PasteMove(8,8); PasteCommit(); \
             SetProtectPixels(true)",
        )
        .unwrap();
        let o = s.doc.origin();
        let bb = s.doc.active_frame().layers[0].pixels.opaque_bounds().unwrap();
        assert!(
            bb.x < o.x && bb.right() > o.x + 16 && bb.y < o.y && bb.bottom() > o.y + 16,
            "bbox exceeds the canvas: {bb:?}"
        );
        s
    }

    /// Regression: Protect-pixels moves of content larger than the canvas used to panic in
    /// `i32::clamp` (`min > max`) — an app crash under `panic = "abort"`. Now the axis holds still.
    #[test]
    fn protect_pixels_holds_content_larger_than_the_canvas_instead_of_panicking() {
        // Move-tool layer drag (the reported crash).
        let mut s = doc_surrounded_by_gutter_pixels();
        let before = s.frame_hash(0);
        s.run_script("SelectTool(Move); PointerDown(8,8); PointerMove(11,10); PointerUp()").unwrap();
        assert_eq!(s.frame_hash(0), before, "both axes overflow → the layer holds still");

        // Arrow-key nudge of the layer.
        s.nudge_layers(3, -2);
        assert_eq!(s.frame_hash(0), before);

        // Move draft (arrow taps on the Move tool).
        s.run_script("MoveDraftBegin(); MoveDraftMove(2,2)").unwrap();
        assert_eq!(s.move_draft.as_ref().unwrap().offset, Point::new(0, 0));
        s.run_script("MoveDraftCommit()").unwrap();
        assert_eq!(s.frame_hash(0), before);

        // Selection mask spanning beyond the canvas (overscan view widens the selectable window).
        s.run_script("SetOverscanView(true); SelectTool(SelectRect); Stroke([(-4,-4),(20,20)]); MoveSelection(3,3)")
            .unwrap();
        let bb = s.doc.selection.as_ref().unwrap().bounds().unwrap();
        let o = s.doc.origin();
        assert_eq!((bb.x, bb.y), (o.x - 4, o.y - 4), "the mask held still");
    }

    /// Only the overflowing axis holds: the other axis still clamps and moves as before.
    #[test]
    fn protect_pixels_holds_only_the_overflowing_axis() {
        let mut s = Session::new(16, 16);
        // A 4-wide column spanning the canvas top to bottom and pasted 8 px up and 8 px down: it
        // fits horizontally but overhangs the canvas top and bottom.
        s.run_script(
            "SelectTool(Rectangle); SetShapeFill(true); SetPrimaryColor(#FF0000FF); \
             Stroke([(6,0),(9,15)]); SelectAll(); Copy(); SelectNone(); \
             PasteDraft(); PasteMove(0,-8); PasteCommit(); PasteDraft(); PasteMove(0,8); PasteCommit(); \
             SetProtectPixels(true); SelectTool(Move)",
        )
        .unwrap();
        let red = Rgba8::rgb(255, 0, 0);
        s.run_script("PointerDown(8,8); PointerMove(11,13); PointerUp()").unwrap();
        assert_eq!(s.pixel(0, 0, 9, 8), red, "x moved by 3");
        assert_eq!(s.pixel(0, 0, 5, 8), Rgba8::TRANSPARENT);
        assert_eq!(s.pixel(0, 0, 9, 0), red, "y held: the column still spans the canvas");
        assert_eq!(s.pixel(0, 0, 9, 15), red);
        // Dragging right by 20 clamps x to the canvas edge — the fitting axis keeps its clamp.
        s.run_script("PointerDown(8,8); PointerMove(28,8); PointerUp()").unwrap();
        assert_eq!(s.pixel(0, 0, 15, 8), red);
        assert_eq!(s.pixel(0, 0, 11, 8), Rgba8::TRANSPARENT);
    }

    #[test]
    fn palette_management() {
        let mut s = Session::new(8, 8);
        let n0 = s.doc.palette().colors.len();
        s.run_script("AddPaletteColor(#112233FF); DuplicatePaletteColor(0); NewPalette(Greens); AddPaletteColor(#00FF00FF)").unwrap();
        assert_eq!(s.doc.palettes.len(), 2);
        assert_eq!(s.doc.active_palette, 1);
        assert_eq!(s.doc.palette().colors.len(), 1);
        s.run_script("SetActivePalette(0)").unwrap();
        assert_eq!(s.doc.palette().colors.len(), n0 + 2);
    }

    #[test]
    fn delete_palette_fixes_up_active_and_keeps_last() {
        let mut s = Session::new(8, 8);
        s.run_script("NewPalette(B); NewPalette(C)").unwrap(); // [Default, B, C], active = C(2)
        s.run_script("DeletePalette(0)").unwrap(); // deleting below the active: object follows
        assert_eq!(s.doc.palettes.len(), 2);
        assert_eq!(s.doc.active_palette, 1);
        assert_eq!(s.doc.palette().name, "C");
        s.run_script("DeletePalette(1)").unwrap(); // deleting the active tail → clamp
        assert_eq!(s.doc.active_palette, 0);
        assert_eq!(s.doc.palette().name, "B");
        s.run_script("DeletePalette(0)").unwrap(); // the last palette can never be deleted
        assert_eq!(s.doc.palettes.len(), 1);
        s.run_script("NewPalette(X)").unwrap();
        s.delete_palette(99); // OOB → no-op
        assert_eq!(s.doc.palettes.len(), 2);
    }

    #[test]
    fn duplicate_palette_copies_colors_and_activates() {
        let mut s = Session::new(8, 8);
        s.run_script("AddPaletteColor(#112233FF)").unwrap();
        let n0 = s.doc.palette().colors.len();
        let name0 = s.doc.palette().name.clone();
        s.run_script("DuplicatePalette(0)").unwrap();
        assert_eq!(s.doc.palettes.len(), 2);
        assert_eq!(s.doc.active_palette, 1);
        assert_eq!(s.doc.palette().name, format!("{name0} copy"));
        assert_eq!(s.doc.palette().colors, s.doc.palettes[0].colors);
        assert_eq!(s.doc.palette().colors.len(), n0);
        s.duplicate_palette(9); // OOB → no-op
        assert_eq!(s.doc.palettes.len(), 2);
    }

    #[test]
    fn move_palette_active_follows_object() {
        let mut s = Session::new(8, 8);
        s.run_script("NewPalette(B); NewPalette(C); SetActivePalette(1)").unwrap(); // [Default,B,C], active=B
        s.run_script("MovePalette(1, 2)").unwrap(); // moving the active palette itself
        assert_eq!((s.doc.palette().name.as_str(), s.doc.active_palette), ("B", 2));
        s.run_script("MovePalette(0, 2)").unwrap(); // non-active crossing down past the active
        assert_eq!((s.doc.palette().name.as_str(), s.doc.active_palette), ("B", 1));
        s.run_script("MovePalette(2, 0)").unwrap(); // non-active crossing up past the active
        assert_eq!((s.doc.palette().name.as_str(), s.doc.active_palette), ("B", 2));
        s.move_palette(1, 1); // from == to → no-op
        s.move_palette(0, 9); // OOB → no-op
        assert_eq!((s.doc.palette().name.as_str(), s.doc.active_palette), ("B", 2));
    }

    #[test]
    fn rename_palette_at_keeps_commas_and_targets_index() {
        let mut s = Session::new(8, 8);
        s.run_script("NewPalette(B)").unwrap(); // active = 1
        s.run_script("RenamePaletteAt(0, Reds, greens & blues)").unwrap();
        assert_eq!(s.doc.palettes[0].name, "Reds, greens & blues");
        assert_eq!(s.doc.palette().name, "B", "active palette untouched");
        assert!(s.run_script("RenamePaletteAt(no-comma)").is_err());
    }

    #[test]
    fn clear_palette_at_targets_index_not_active() {
        let mut s = Session::new(8, 8);
        s.run_script("NewPalette(B); AddPaletteColor(#FF0000FF)").unwrap(); // B active, 1 color
        assert!(!s.doc.palettes[0].colors.is_empty());
        s.run_script("ClearPaletteAt(0)").unwrap();
        assert!(s.doc.palettes[0].colors.is_empty());
        assert_eq!(s.doc.palette().colors.len(), 1, "active (B) untouched");
        s.clear_palette_at(9); // OOB → no-op
    }

    #[test]
    fn sort_palette_grays_first_then_hue_ramps() {
        let mut s = Session::new(8, 8);
        // Scrambled: light red, white, translucent green, dark red, black, green, transparent.
        s.run_script(
            "ClearPalette(); AddPaletteColor(#FF8080FF); AddPaletteColor(#FFFFFFFF); \
             AddPaletteColor(#00FF0080); AddPaletteColor(#800000FF); AddPaletteColor(#000000FF); \
             AddPaletteColor(#00FF00FF); AddPaletteColor(#00000000)",
        )
        .unwrap();
        s.run_script("SortPalette()").unwrap();
        let hex: Vec<String> = s.doc.palette().colors.iter().map(|c| c.to_hex()).collect();
        assert_eq!(
            hex,
            [
                "#000000FF", // gray ramp first, dark→light
                "#FFFFFFFF",
                "#800000FF", // red bucket, dark→light
                "#FF8080FF",
                "#00FF00FF", // green bucket: opaque before translucent
                "#00FF0080",
                "#00000000", // fully transparent last
            ]
        );
    }

    #[test]
    fn sort_palette_at_targets_index_not_active() {
        let mut s = Session::new(8, 8);
        s.run_script("NewPalette(A); AddPaletteColor(#FFFFFFFF); AddPaletteColor(#000000FF)").unwrap();
        s.run_script("NewPalette(B); AddPaletteColor(#FFFFFFFF); AddPaletteColor(#000000FF)").unwrap();
        s.run_script("SortPaletteAt(1)").unwrap();
        let hex = |p: usize| -> Vec<String> { s.doc.palettes[p].colors.iter().map(|c| c.to_hex()).collect() };
        assert_eq!(hex(1), ["#000000FF", "#FFFFFFFF"]);
        assert_eq!(hex(2), ["#FFFFFFFF", "#000000FF"], "active (B) untouched");
        s.sort_palette_at(9); // OOB → no-op
    }

    #[test]
    fn palette_count_caps_at_256() {
        let mut s = Session::new(8, 8);
        for i in 0..300 {
            s.new_palette(format!("P{i}"));
        }
        assert_eq!(s.doc.palettes.len(), crate::document::MAX_PALETTES);
        let active = s.doc.active_palette;
        s.duplicate_palette(0); // at the cap → no-op
        assert_eq!(s.doc.palettes.len(), crate::document::MAX_PALETTES);
        assert_eq!(s.doc.active_palette, active);
    }

    #[test]
    fn used_colors_json_shapes_and_spans_frames() {
        let mut s = Session::new(4, 4);
        assert_eq!(s.used_colors_json(), "{\"colors\":[]}");
        let o = s.doc.origin();
        s.doc.frames[0].layers[0].pixels.set(o.x, o.y, Rgba8::rgb(1, 2, 3));
        assert_eq!(s.used_colors_json(), "{\"colors\":[\"#010203FF\"]}");
        s.run_script("AddFrame()").unwrap();
        s.doc.frames[1].layers[0].pixels.set(o.x + 1, o.y, Rgba8::rgb(9, 8, 7));
        let cs = s.used_colors(256).unwrap();
        assert_eq!(cs, vec![Rgba8::rgb(1, 2, 3), Rgba8::rgb(9, 8, 7)], "frames scanned in order");
    }

    #[test]
    fn used_colors_sorted_json_matches_import_then_sort_palette() {
        // Paint a handful of colors in a deliberately unsorted discovery order: a mid gray, a
        // red, black, a blue, a second red shade, white. The sorted query must equal what
        // importing the discovery-order list and running SortPalette produces.
        let mut s = Session::new(8, 1);
        let o = s.doc.origin();
        let px = [
            Rgba8::rgb(128, 128, 128),
            Rgba8::rgb(200, 30, 30),
            Rgba8::rgb(0, 0, 0),
            Rgba8::rgb(30, 60, 220),
            Rgba8::rgb(120, 10, 10),
            Rgba8::rgb(255, 255, 255),
        ];
        for (i, c) in px.iter().enumerate() {
            s.doc.frames[0].layers[0].pixels.set(o.x + i as i32, o.y, *c);
        }
        let discovery = s.used_colors(256).unwrap();
        assert_eq!(discovery, px.to_vec(), "discovery order is raster order");
        let mut script = String::from("NewPalette(Artwork colors)");
        for c in &discovery {
            script.push_str(&format!("
AddPaletteColor({})", c.to_hex()));
        }
        script.push_str("
SortPalette()");
        s.run_script(&script).unwrap();
        let sorted_palette: Vec<String> = s.doc.palettes[s.doc.active_palette].colors.iter().map(|c| c.to_hex()).collect();
        let expected = format!(
            "{{\"colors\":[{}]}}",
            sorted_palette.iter().map(|h| format!("\"{}\"", h)).collect::<Vec<_>>().join(",")
        );
        assert_eq!(s.used_colors_sorted_json(), expected);
        assert_ne!(s.used_colors_sorted_json(), s.used_colors_json(), "the fixture is not already sorted");
        // Over the limit and empty shapes are shared with the discovery-order query.
        assert_eq!(Session::new(2, 2).used_colors_sorted_json(), "{\"colors\":[]}");
    }

    #[test]
    fn save_load_roundtrip_via_session() {
        let mut s = Session::new(32, 32);
        s.settings.primary = Rgba8::rgb(10, 20, 30);
        s.tap(5, 5);
        s.add_frame();
        let bytes = s.save_bytes();
        let mut s2 = Session::new(8, 8);
        s2.load_bytes(&bytes).unwrap();
        assert_eq!(s2.doc.content_hash(), s.doc.content_hash());
    }

    // ---- selection: undoable + serialized (SPEC §12) ----

    #[test]
    fn expand_selection_grows_by_the_chosen_shape() {
        // A 4x4 marquee grown by 3: the straight sides gain 3 everywhere; only the corners differ.
        for (shape, count) in [("Square", 100), ("Round", 80), ("Diamond", 76)] {
            let mut s = Session::new(16, 16);
            s.run_script(&format!("SelectTool(SelectRect); Stroke([(6,6),(9,9)]); ExpandSelection(3, {shape})")).unwrap();
            assert_eq!(s.bounds_of_selection(), Some(IRect::new(3, 3, 10, 10)), "{shape}");
            assert_eq!(s.doc.selection.as_ref().unwrap().count(), count, "{shape}");
            s.run_script("Undo()").unwrap(); // one step back to the marquee
            assert_eq!(s.bounds_of_selection(), Some(IRect::new(6, 6, 4, 4)), "{shape}");
        }
        // The shape argument is optional and means Round.
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(6,6),(9,9)]); ExpandSelection(3)").unwrap();
        assert_eq!(s.doc.selection.as_ref().unwrap().count(), 80);
        assert!(s.run_script("ExpandSelection(3, Star)").is_err());
    }

    #[test]
    fn expand_selection_stops_at_the_canvas() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(3,3)]); ExpandSelection(2, Square)").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(0, 0, 6, 6)));
        assert_eq!(s.doc.selection.as_ref().unwrap().count(), 36);
        // An over-range thickness clamps: at most the whole canvas, never the gutter.
        s.run_script("ExpandSelection(9999, Square)").unwrap();
        assert_eq!(s.doc.selection.as_ref().unwrap().count(), 256);
    }

    #[test]
    fn contract_selection_shrinks_inward() {
        // A rectangle shrinks to a rectangle whatever the shape.
        for shape in ["Square", "Round", "Diamond"] {
            let mut s = Session::new(16, 16);
            s.run_script(&format!("SelectTool(SelectRect); Stroke([(2,2),(11,11)]); ContractSelection(3, {shape})")).unwrap();
            assert_eq!(s.bounds_of_selection(), Some(IRect::new(5, 5, 4, 4)), "{shape}");
            assert_eq!(s.doc.selection.as_ref().unwrap().count(), 16, "{shape}");
        }
        // Expand then Contract by the same amount returns a rectangle to itself.
        let mut s = Session::new(32, 32);
        s.run_script("SelectTool(SelectRect); Stroke([(10,10),(15,17)]); ExpandSelection(4, Round); ContractSelection(4, Round)").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(10, 10, 6, 8)));
        assert_eq!(s.doc.selection.as_ref().unwrap().count(), 48);
    }

    #[test]
    fn contract_selection_stays_glued_to_the_canvas_edge() {
        // The canvas edge is not a selection border: Select All survives a Contract untouched
        // (and records no undo step), and an edge-hugging marquee shrinks on its free sides only.
        let mut s = Session::new(16, 16);
        s.run_script("SelectAll()").unwrap();
        let depth = s.state_json();
        s.run_script("ContractSelection(3, Round)").unwrap();
        assert_eq!(s.doc.selection.as_ref().unwrap().count(), 256);
        assert_eq!(s.state_json(), depth);
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(0,4),(7,11)]); ContractSelection(2, Square)").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(0, 6, 6, 4)));
    }

    #[test]
    fn contract_selection_to_nothing_clears_it_and_no_selection_is_a_no_op() {
        let mut s = Session::new(16, 16);
        let fresh = s.state_json();
        s.run_script("ExpandSelection(2, Round); ContractSelection(2, Round)").unwrap();
        assert!(s.doc.selection.is_none());
        assert_eq!(s.state_json(), fresh);
        s.run_script("SelectTool(SelectRect); Stroke([(4,4),(5,5)]); ContractSelection(1, Diamond)").unwrap();
        assert!(s.doc.selection.is_none()); // free to draw anywhere again
        s.run_script("Undo()").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 2, 2)));
        // A zero thickness changes nothing.
        s.run_script("ExpandSelection(0, Square); ContractSelection(0, Square)").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 2, 2)));
    }

    #[test]
    fn marquee_selection_is_undoable() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(5,5)])").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 4, 4)));
        assert!(s.doc.can_undo(), "a marquee is now its own undo step");
        assert!(s.doc.undo());
        assert_eq!(s.bounds_of_selection(), None, "undo clears the selection back to none");
        assert!(s.doc.redo());
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 4, 4)));
    }

    #[test]
    fn select_none_is_undoable() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(5,5)]); SelectNone()").unwrap();
        assert_eq!(s.bounds_of_selection(), None);
        assert!(s.doc.undo(), "undo the SelectNone");
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 4, 4)), "the lost selection comes back");
    }

    #[test]
    fn subtract_that_empties_the_selection_clears_it_entirely() {
        let mut s = Session::new(16, 16);
        // Replace-select a 4×4 rect, then subtract a larger rect that covers all of it.
        s.run_script("SelectTool(SelectRect); Stroke([(4,4),(7,7)])").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 4, 4)));
        s.run_script("SetSelectionMode(Subtract); Stroke([(2,2),(10,10)])").unwrap();
        assert!(s.doc.selection.is_none(), "zero pixels selected == no selection, not an empty mask");
        // With no selection the whole canvas is editable again (an empty mask blocked every edit).
        s.tool = ToolKind::Pencil;
        s.settings.primary = Rgba8::WHITE;
        s.tap(12, 12); // outside the original marquee
        assert_eq!(s.pixel(0, 0, 12, 12), Rgba8::WHITE);
        // The clear is still one undoable step: undo the tap, then the subtract → the rect returns.
        assert!(s.doc.undo() && s.doc.undo());
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 4, 4)));
    }

    #[test]
    fn invert_of_select_all_is_no_selection() {
        let mut s = Session::new(8, 8);
        s.select_all();
        s.invert_selection();
        assert!(s.doc.selection.is_none(), "inverting a full selection leaves nothing == no selection");
    }

    #[test]
    fn move_selection_mask_is_undoable() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(3,3)])").unwrap();
        s.move_selection(2, 2);
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 2, 2)));
        assert!(s.doc.undo());
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 2, 2)), "mask move undone");
        assert!(s.doc.redo());
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(4, 4, 2, 2)));
    }

    #[test]
    fn coalesced_selection_move_is_a_single_undo_step() {
        // One drag (begin → many small moves → commit) must collapse to ONE undo step, not many.
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(3,3)])").unwrap();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 2, 2)));
        s.move_selection_begin();
        for _ in 0..5 {
            s.move_selection(1, 0); // five 1px steps, as a finger drag would emit
        }
        s.move_selection_commit();
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(7, 2, 2, 2)), "moved +5 in x");
        // A SINGLE undo returns the mask to where the drag began (not 5 undos).
        assert!(s.doc.undo());
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 2, 2)), "one undo reverts the whole drag");
        // That was the only move step beyond the marquee itself: the next undo removes the marquee.
        assert!(s.doc.undo());
        assert_eq!(s.bounds_of_selection(), None, "no leftover per-step move records");
    }

    #[test]
    fn coalesced_selection_move_with_no_movement_records_nothing() {
        let mut s = Session::new(16, 16);
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(3,3)])").unwrap();
        s.move_selection_begin();
        s.move_selection_commit(); // a tap: began and ended with no net move
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(2, 2, 2, 2)));
        assert!(s.doc.undo(), "only the marquee step exists");
        assert_eq!(s.bounds_of_selection(), None);
        assert!(!s.doc.undo(), "no spurious move step was recorded");
    }

    #[test]
    fn move_tool_undo_restores_pixels_and_mask_together() {
        // The bug this work fixes: undoing a Move must move BOTH the pixels and the selection back.
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(2, 2);
        // select just that pixel
        s.tool = ToolKind::SelectRect;
        s.pointer_down(2, 2);
        s.pointer_up();
        // drag the selected pixel by (+3,+3)
        s.tool = ToolKind::Move;
        s.pointer_down(2, 2);
        s.pointer_move(5, 5);
        s.pointer_up();
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert!(SelCanvas(&s).get(5, 5), "mask followed the pixel");
        // ONE undo restores both the pixel AND the selection mask to the origin.
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE, "pixel moved back");
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::TRANSPARENT);
        let sel = SelCanvas(&s);
        assert!(sel.get(2, 2), "the mask moved back with the pixel");
        assert!(!sel.get(5, 5), "the mask is no longer at the moved position");
        // redo re-applies both
        assert!(s.doc.redo());
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::WHITE);
        assert!(SelCanvas(&s).get(5, 5));
    }

    #[test]
    fn nudge_selection_undo_restores_pixels_and_mask() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(3, 3);
        s.tool = ToolKind::SelectRect;
        s.pointer_down(3, 3);
        s.pointer_up();
        s.nudge_selection(1, 0); // arrow-key move of the selected pixel
        assert_eq!(s.pixel(0, 0, 4, 3), Rgba8::WHITE);
        assert!(SelCanvas(&s).get(4, 3));
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE, "pixel back");
        assert!(SelCanvas(&s).get(3, 3), "mask back");
        assert!(!SelCanvas(&s).get(4, 3));
    }

    #[test]
    fn crop_undo_restores_the_selection() {
        let mut s = Session::new(32, 32);
        s.settings.primary = Rgba8::WHITE;
        s.tap(10, 10);
        s.tool = ToolKind::SelectRect;
        s.stroke_path(&[(8, 8), (15, 15)]);
        s.crop_to_selection();
        assert_eq!(s.size(), (8, 8));
        assert_eq!(s.bounds_of_selection(), None, "crop consumes the selection");
        // undoing the crop restores BOTH the canvas size and the pre-crop selection (correct dims).
        assert!(s.doc.undo());
        assert_eq!(s.size(), (32, 32));
        assert_eq!(s.bounds_of_selection(), Some(IRect::new(8, 8, 8, 8)));
    }

    #[test]
    fn selection_survives_save_load_for_crash_safety() {
        let mut s = Session::new(24, 24);
        s.run_script("SelectTool(SelectRect); Stroke([(3,4),(9,12)])").unwrap();
        let before = s.bounds_of_selection();
        assert!(before.is_some());
        let bytes = s.save_bytes();
        let mut s2 = Session::new(8, 8);
        s2.load_bytes(&bytes).unwrap();
        assert_eq!(s2.bounds_of_selection(), before, "the selection round-trips through .mkpx");
        assert_eq!(s2.doc.selection.as_deref(), s.doc.selection.as_deref());
    }

    #[test]
    fn moving_a_selection_over_empty_pixels_is_still_undoable() {
        // No pixels change (the region is transparent), but the mask moves — it must still be one
        // undoable step, not silently dropped.
        let mut s = Session::new(16, 16);
        s.tool = ToolKind::SelectRect;
        s.pointer_down(2, 2);
        s.pointer_up(); // 1px selection at (2,2) over a transparent pixel
        s.tool = ToolKind::Move;
        s.pointer_down(2, 2);
        s.pointer_move(7, 7);
        s.pointer_up();
        assert!(SelCanvas(&s).get(7, 7), "mask moved");
        assert!(s.doc.undo());
        assert!(SelCanvas(&s).get(2, 2), "mask move undone");
        assert!(!SelCanvas(&s).get(7, 7));
    }

    #[test]
    fn no_selection_survives_save_load_as_none() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(1, 1);
        let bytes = s.save_bytes();
        let mut s2 = Session::new(8, 8);
        s2.load_bytes(&bytes).unwrap();
        assert!(s2.doc.selection.is_none());
    }

    // ---- move draft (drag → relocate → commit) ----

    // A session with one white pixel at (3,3) selected, and NO undo history (set up directly so the
    // draft's recording can be asserted cleanly).
    fn session_with_selected_pixel() -> Session {
        let mut s = Session::new(16, 16);
        let o = s.doc.origin();
        let st = s.doc.storage();
        s.doc.active_frame_mut().active_layer_mut().pixels.set(o.x + 3, o.y + 3, Rgba8::WHITE);
        let mut m = Mask::new(st.w as u32, st.h as u32);
        m.set(o.x + 3, o.y + 3, true); // canvas (3,3) in storage coords
        s.doc.selection = Some(Arc::new(m));
        s.tool = ToolKind::Move;
        assert!(!s.doc.can_undo());
        s
    }

    // The composited move-draft PREVIEW frame's pixel at (x,y) — what the canvas shows mid-draft,
    // without the wash (the wash is added later, in draw_tool_preview). `None` if no draft is open.
    fn preview_pixel(s: &Session, x: i32, y: i32) -> Option<Rgba8> {
        let f = s.move_draft_preview_frame()?;
        Some(render::composite_frame(&f, s.doc.canvas_rect()).get(x, y))
    }

    #[test]
    fn move_draft_is_non_destructive_until_commit() {
        let mut s = session_with_selected_pixel();
        let before = s.doc.content_hash();
        s.move_draft_begin();
        s.move_draft_move(4, 0); // (3,3) → (7,3)
        // The DOCUMENT is untouched: the pixel is still at the origin, nothing at the destination,
        // the content hash is unchanged, and a save would serialize the original (crash/leave safe).
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE, "document pixel stays at the origin");
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::TRANSPARENT, "nothing materialized at the destination");
        assert_eq!(s.doc.content_hash(), before, "the document is unchanged during the draft");
        assert!(!s.doc.can_undo(), "the draft records nothing until commit");
        // The PREVIEW (what the canvas shows) and the marquee follow the move, though.
        assert_eq!(preview_pixel(&s, 7, 3), Some(Rgba8::WHITE), "preview shows the move at the destination");
        assert_eq!(preview_pixel(&s, 3, 3), Some(Rgba8::TRANSPARENT), "preview clears the origin");
        let og = s.doc.origin();
        assert!(s.outline_mask().unwrap().get(og.x + 7, og.y + 3), "marquee follows the draft");
        assert!(s.move_draft_rect().is_some());

        s.move_draft_commit();
        assert!(s.move_draft_rect().is_none(), "draft cleared on commit");
        assert!(s.doc.can_undo(), "commit is one undo step");
        // NOW the document reflects the move (pixel + mask).
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT);
        assert!(SelCanvas(&s).get(7, 3));
        // one undo restores both pixel and mask; redo re-applies both
        assert!(s.doc.undo());
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert!(SelCanvas(&s).get(3, 3));
        assert!(s.doc.redo());
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::WHITE);
        assert!(SelCanvas(&s).get(7, 3));
    }

    #[test]
    fn move_draft_cancel_leaves_the_document_untouched() {
        let mut s = session_with_selected_pixel();
        let before = s.doc.content_hash();
        s.move_draft_begin();
        s.move_draft_move(5, 2);
        s.move_draft_cancel();
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE, "origin intact");
        assert_eq!(s.pixel(0, 0, 8, 5), Rgba8::TRANSPARENT);
        assert!(SelCanvas(&s).get(3, 3), "marquee unchanged");
        assert_eq!(s.doc.content_hash(), before, "nothing was materialized");
        assert!(!s.doc.can_undo(), "cancel records nothing");
        assert!(s.move_draft_rect().is_none());
    }

    #[test]
    fn move_draft_save_during_draft_serializes_the_original() {
        // The crux of "only Commit materializes": a save (autosave / crash snapshot) taken mid-draft
        // round-trips to the ORIGINAL document, not the in-progress move.
        let mut s = session_with_selected_pixel();
        let pristine = s.save_bytes();
        s.move_draft_begin();
        s.move_draft_move(4, 0);
        assert_eq!(s.save_bytes(), pristine, "a mid-draft save equals the pre-draft save");
        // And loading such a save yields the un-moved pixel.
        let mut s2 = Session::new(8, 8);
        s2.load_bytes(&s.save_bytes()).unwrap();
        assert_eq!(s2.pixel(0, 0, 3, 3), Rgba8::WHITE);
        assert_eq!(s2.pixel(0, 0, 7, 3), Rgba8::TRANSPARENT);
        assert!(s2.move_draft_rect().is_none(), "no draft survives a load");
    }

    #[test]
    fn move_draft_preview_relocates_cumulatively_without_drift() {
        let mut s = session_with_selected_pixel();
        s.move_draft_begin();
        s.move_draft_move(2, 0);
        s.move_draft_move(2, 0); // total +4 → (7,3)
        assert_eq!(preview_pixel(&s, 7, 3), Some(Rgba8::WHITE));
        assert_eq!(preview_pixel(&s, 5, 3), Some(Rgba8::TRANSPARENT), "intermediate position left no trail");
        s.move_draft_commit();
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 5, 3), Rgba8::TRANSPARENT);
    }

    #[test]
    fn move_draft_zero_offset_commit_is_a_noop() {
        let mut s = session_with_selected_pixel();
        s.move_draft_begin();
        s.move_draft_commit(); // never moved
        assert!(!s.doc.can_undo(), "a draft that never moved records no undo step");
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::WHITE);
    }

    #[test]
    fn move_draft_layer_move_with_no_selection() {
        let mut s = Session::new(16, 16);
        let o = s.doc.origin();
        s.doc.active_frame_mut().active_layer_mut().pixels.set(o.x + 2, o.y + 2, Rgba8::WHITE);
        assert!(s.doc.selection.is_none());
        s.tool = ToolKind::Move;
        s.move_draft_begin(); // no selection → whole-layer move draft
        s.move_draft_move(3, 3);
        // non-destructive: document unchanged, preview shows the move
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
        assert_eq!(preview_pixel(&s, 5, 5), Some(Rgba8::WHITE));
        s.move_draft_commit();
        assert_eq!(s.pixel(0, 0, 5, 5), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::TRANSPARENT);
        assert!(s.doc.undo(), "one undo step");
        assert_eq!(s.pixel(0, 0, 2, 2), Rgba8::WHITE);
    }

    /// Three layers, bottom to top: a pixel at (3,3), one at (5,5), one at (1,1).
    fn three_layer_session() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("AddLayer(); AddLayer()").unwrap();
        let o = s.doc.origin();
        for (li, (x, y)) in [(3, 3), (5, 5), (1, 1)].into_iter().enumerate() {
            s.doc.active_frame_mut().layers[li].pixels.set(o.x + x, o.y + y, Rgba8::WHITE);
        }
        s
    }

    fn layer_px(s: &Session, li: usize, x: i32, y: i32) -> Rgba8 {
        let o = s.doc.origin();
        s.doc.active_frame().layers[li].pixels.get(x + o.x, y + o.y)
    }

    // ---- frame-scope Eraser (ADR 0043) ----

    /// Three layers, each filled solid over the whole canvas; the top one is active.
    fn three_filled_layers() -> Session {
        let mut s = Session::new(16, 16);
        s.run_script("AddLayer(); AddLayer()").unwrap();
        let cr = s.doc.canvas_rect();
        for (li, c) in [Rgba8::rgb(200, 0, 0), Rgba8::rgb(0, 200, 0), Rgba8::rgb(0, 0, 200)].into_iter().enumerate() {
            for y in cr.y..cr.bottom() {
                for x in cr.x..cr.right() {
                    s.doc.active_frame_mut().layers[li].pixels.set(x, y, c);
                }
            }
        }
        s.run_script("SelectTool(Eraser); SetBrushSize(3); SetBrushShape(Square)").unwrap();
        s
    }

    #[test]
    fn eraser_defaults_to_the_active_layer() {
        let mut s = three_filled_layers();
        s.run_script("PointerDown(4,4); PointerMove(8,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 6, 4).a, 0, "active layer erased");
        assert_eq!(layer_px(&s, 1, 6, 4).a, 255);
        assert_eq!(layer_px(&s, 0, 6, 4).a, 255);
        // Back to Layer after Frame behaves the same.
        s.run_script("SetEraseScope(Frame); SetEraseScope(Layer); PointerDown(4,10); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 10).a, 0);
        assert_eq!(layer_px(&s, 1, 4, 10).a, 255);
        assert!(s.run_script("SetEraseScope(Canvas)").is_err());
    }

    #[test]
    fn frame_eraser_erases_every_layer_in_one_undo_step() {
        let mut s = three_filled_layers();
        let before = s.doc.active_frame().content_hash();
        s.run_script("SetEraseScope(Frame); PointerDown(4,4); PointerMove(8,4)").unwrap();
        // Single-coat: the layers stay pristine mid-stroke, and the preview already shows the hole.
        assert_eq!(s.doc.active_frame().content_hash(), before, "layers untouched until pointer up");
        let preview = render::composite_frame_ov(s.doc.active_frame(), s.doc.canvas_rect(), s.live_coat());
        assert_eq!(preview.get(6, 4), Rgba8::TRANSPARENT, "the preview punches through every layer");
        s.run_script("PointerUp()").unwrap();
        for li in 0..3 {
            assert_eq!(layer_px(&s, li, 6, 4).a, 0, "layer {li} erased");
            assert_eq!(layer_px(&s, li, 6, 9).a, 255, "layer {li} untouched off the stroke");
        }
        let committed = render::composite_frame(s.doc.active_frame(), s.doc.canvas_rect());
        assert_eq!(preview.content_hash(), committed.content_hash(), "preview equals commit");
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before, "one undo restores every layer");
        s.run_script("Redo()").unwrap();
        assert_eq!(layer_px(&s, 0, 6, 4).a, 0);
    }

    #[test]
    fn frame_eraser_skips_hidden_and_locked_layers_and_ignores_the_active_one() {
        let mut s = three_filled_layers();
        s.doc.active_frame_mut().layers[0].locked = true;
        s.doc.active_frame_mut().layers[1].visible = false;
        // The ACTIVE layer being locked does not stop the stroke.
        s.run_script("SetActiveLayer(0); SetEraseScope(Frame); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 0, 4, 4).a, 255, "locked layer keeps its pixels");
        assert_eq!(layer_px(&s, 1, 4, 4).a, 255, "hidden layer keeps its pixels");
        assert_eq!(layer_px(&s, 2, 4, 4).a, 0, "the visible, unlocked layer is erased");
        // Nothing erasable: no stroke and no undo step (a new record would drop the redo).
        s.run_script("Undo()").unwrap();
        assert!(s.doc.can_redo());
        s.doc.active_frame_mut().layers[2].locked = true;
        let hash = s.doc.active_frame().content_hash();
        s.run_script("PointerDown(9,9); PointerMove(12,9); PointerUp()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), hash);
        assert!(s.doc.can_redo(), "a stroke with nothing to erase records nothing");
    }

    #[test]
    fn frame_eraser_honors_the_selection_and_the_precision_pen() {
        let mut s = three_filled_layers();
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(5,15)]); SelectTool(Eraser); SetEraseScope(Frame)").unwrap();
        s.run_script("PointerDown(2,4); PointerMove(12,4); PointerUp()").unwrap();
        for li in 0..3 {
            assert_eq!(layer_px(&s, li, 3, 4).a, 0, "inside the selection, layer {li}");
            assert_eq!(layer_px(&s, li, 9, 4).a, 255, "outside the selection, layer {li}");
        }
        // Precision pen: the Hold dab and a drag segment each erase every layer.
        s.run_script("SelectNone()").unwrap();
        s.set_cursor(8, 10);
        s.cursor_pen_down();
        for li in 0..3 {
            assert_eq!(layer_px(&s, li, 8, 10).a, 0, "hold dab, layer {li}");
        }
        s.cursor_stroke_begin();
        s.move_cursor(5, 0);
        s.cursor_stroke_end();
        s.cursor_pen_up();
        for li in 0..3 {
            assert_eq!(layer_px(&s, li, 13, 10).a, 0, "pen segment, layer {li}");
        }
    }

    #[test]
    fn move_draft_frame_moves_every_layer_in_one_undo_step() {
        let mut s = three_layer_session();
        let before = s.doc.active_frame().content_hash();
        s.run_script("MoveDraftBeginFrame(); MoveDraftMove(2,1)").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before, "non-destructive until commit");
        assert!(s.move_draft_rect().is_some());
        s.run_script("MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 5, 4).a, 255);
        assert_eq!(layer_px(&s, 1, 7, 6).a, 255);
        assert_eq!(layer_px(&s, 2, 3, 2).a, 255);
        assert_eq!(layer_px(&s, 0, 3, 3).a, 0);
        s.run_script("Undo()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before, "one undo step restores all layers");
    }

    #[test]
    fn move_draft_frame_skips_locked_layers_and_moves_hidden_ones() {
        let mut s = three_layer_session();
        s.doc.active_frame_mut().layers[0].locked = true;
        s.doc.active_frame_mut().layers[1].visible = false;
        // The ACTIVE layer being locked does not stop a frame move either.
        s.run_script("SetActiveLayer(0); MoveDraftBeginFrame(); MoveDraftMove(2,0); MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 3, 3).a, 255, "locked layer stays put");
        assert_eq!(layer_px(&s, 1, 7, 5).a, 255, "hidden layer moves with the frame");
        assert_eq!(layer_px(&s, 2, 3, 1).a, 255);
    }

    #[test]
    fn move_draft_frame_ignores_the_move_group() {
        let mut s = three_layer_session();
        s.run_script("SetMoveGroup(0); MoveDraftBeginFrame(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 4, 3).a, 255);
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255);
        assert_eq!(layer_px(&s, 2, 2, 1).a, 255);
    }

    #[test]
    fn move_draft_frame_with_selection_moves_selected_pixels_on_all_layers() {
        let mut s = three_layer_session();
        // Select (2,2)-(6,6): covers layer 0's (3,3) and layer 1's (5,5), not layer 2's (1,1).
        s.run_script("SelectTool(SelectRect); Stroke([(2,2),(6,6)]); MoveDraftBeginFrame(); MoveDraftMove(4,0)").unwrap();
        let m = s.outline_mask().unwrap();
        let o = s.doc.origin();
        assert!(m.get(10 + o.x, 3 + o.y) && !m.get(2 + o.x, 3 + o.y), "marquee follows the draft");
        s.run_script("MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 7, 3).a, 255);
        assert_eq!(layer_px(&s, 0, 3, 3).a, 0);
        assert_eq!(layer_px(&s, 1, 9, 5).a, 255);
        assert_eq!(layer_px(&s, 2, 1, 1).a, 255, "unselected pixel stays");
        let sel = s.doc.selection.clone().unwrap();
        assert!(sel.get(6 + o.x, 2 + o.y) && sel.get(10 + o.x, 6 + o.y) && !sel.get(2 + o.x, 2 + o.y));
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 0, 3, 3).a, 255);
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255);
        assert!(s.doc.selection.clone().unwrap().get(2 + o.x, 2 + o.y), "undo restores the marquee");
    }

    #[test]
    fn move_draft_frame_refuses_nothing_to_move_and_does_not_wedge() {
        let mut s = Session::new(8, 8);
        s.run_script("MoveDraftBeginFrame(); MoveDraftMove(1,1)").unwrap();
        assert!(s.move_draft_rect().is_none(), "empty frame: no draft");
        let o = s.doc.origin();
        s.doc.active_frame_mut().layers[0].pixels.set(o.x + 3, o.y + 3, Rgba8::WHITE);
        s.doc.active_frame_mut().layers[0].locked = true;
        s.run_script("MoveDraftBeginFrame()").unwrap();
        assert!(s.move_draft_rect().is_none(), "every layer locked: no draft");
        s.doc.active_frame_mut().layers[0].locked = false;
        s.run_script("MoveDraftBeginFrame(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 4, 3).a, 255);
    }

    // ---- Repeat: Move (ADR 0042) ----

    #[test]
    fn repeat_move_layer_repeats_the_offset_on_another_frame_and_layer() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); SetActiveFrame(0); SetActiveLayer(0)").unwrap();
        // Two MoveDraftMove calls (a drag, or arrow taps) sum into ONE record.
        s.run_script("MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftMove(1,1); MoveDraftCommit()").unwrap();
        assert_eq!(s.repeat_label(), Some("Move"));
        assert_eq!(layer_px(&s, 0, 5, 4).a, 255);
        // Same layer, next frame: the same (2,1).
        s.run_script("SetActiveFrame(1); SetActiveLayer(0); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 0, 5, 4).a, 255);
        assert_eq!(layer_px(&s, 0, 3, 3).a, 0);
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255, "a Layer-mode record moves only the active layer");
        // Another layer, and again on the same one: the offset compounds.
        s.run_script("SetActiveLayer(1); Repeat(); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 1, 9, 7).a, 255);
        assert_eq!(s.repeat_label(), Some("Move"), "a repeat re-records the identical op");
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 1, 7, 6).a, 255, "each repeat is its own undo step");
    }

    #[test]
    fn repeat_move_frame_keeps_its_scope_and_skips_locked_layers() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); SetActiveFrame(0); MoveDraftBeginFrame(); MoveDraftMove(2,0); MoveDraftCommit()")
            .unwrap();
        s.run_script("SetActiveFrame(1)").unwrap();
        s.doc.active_frame_mut().layers[2].locked = true;
        s.run_script("SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 0, 5, 3).a, 255);
        assert_eq!(layer_px(&s, 1, 7, 5).a, 255);
        assert_eq!(layer_px(&s, 2, 1, 1).a, 255, "the lock is read live: this layer stays put");
    }

    #[test]
    fn repeat_move_layer_follows_the_live_move_group() {
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(0); MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        s.run_script("SetMoveGroup(1,2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 0, 4, 3).a, 255, "outside the group: only the original move");
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255);
        assert_eq!(layer_px(&s, 2, 2, 1).a, 255);
    }

    #[test]
    fn repeat_move_freezes_wrap_at_the_commit() {
        let mut s = three_layer_session();
        // Wrap ON at the commit: (3,3) moved by (-4,0) re-enters at x = 15.
        s.run_script("SetActiveLayer(0); SetWrap(true); MoveDraftBegin(); MoveDraftMove(-4,0); MoveDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 0, 15, 3).a, 255);
        // Wrap OFF now; the repeat on layer 2 ((1,1) by (-4,0)) still wraps, to x = 13.
        s.run_script("SetWrap(false); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 13, 1).a, 255, "Repeat used the commit's Wrap, not the live one");
    }

    #[test]
    fn repeat_move_with_a_selection_carries_the_moved_marquee_on() {
        let mut s = session_with_selected_pixel();
        s.run_script("MoveDraftBegin(); MoveDraftMove(2,0); MoveDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 5, 3), Rgba8::WHITE);
        // The marquee traveled to (5,3), so the repeat lifts THOSE pixels and moves them again.
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 5, 3), Rgba8::TRANSPARENT);
        let o = s.doc.origin();
        let sel = s.doc.selection.clone().unwrap();
        assert!(sel.get(7 + o.x, 3 + o.y) && !sel.get(5 + o.x, 3 + o.y), "the marquee followed again");
    }

    #[test]
    fn repeat_move_is_not_armed_by_an_unmoved_draft_or_a_cancel() {
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(0); FlipH()").unwrap();
        s.run_script("MoveDraftBegin(); MoveDraftCommit()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "a draft committed at (0,0) arms nothing");
        s.run_script("MoveDraftBegin(); MoveDraftMove(3,0); MoveDraftMove(-3,0); MoveDraftCommit()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "nor does one dragged back to where it started");
        s.run_script("MoveDraftBegin(); MoveDraftMove(3,0); MoveDraftCancel()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "a canceled move never committed");
        s.run_script("MoveDraftBegin(); MoveDraftMove(3,0); MoveDraftCommit()").unwrap();
        assert_eq!(s.repeat_label(), Some("Move"));
    }

    // ADR 0079: Rotate, Resize and Flip of nothing are no-ops, as the Move tool's always were.
    #[test]
    fn transforms_of_an_empty_layer_or_frame_do_nothing() {
        for verb in [
            "RotateLayer(1)", "RotateFrame(2)", "ScaleLayer(2000,2000)", "ScaleFrame(500,500)",
            "FlipH()", "FlipV()", "FlipFrameH()", "FlipFrameV()",
            "RotateDraftBegin(); RotateDraftSetAngle(700); RotateDraftMove(2,1); RotateDraftCommit()",
            "RotateDraftBeginFrame(); RotateDraftSetAngle(700); RotateDraftCommit()",
            "ScaleDraftBegin(); ScaleDraftSet(2000,3000); ScaleDraftMove(1,1); ScaleDraftCommit()",
            "ScaleDraftBeginFrame(); ScaleDraftSet(2000,3000); ScaleDraftCommit()",
        ] {
            let mut s = Session::new(16, 16);
            let before = s.state_json();
            s.run_script(verb).unwrap();
            assert_eq!(s.state_json(), before, "{}: no draft left open, nothing recorded", verb);
            assert!(!s.doc.can_undo(), "{}: no undo step", verb);
            assert!(!s.can_repeat(), "{}: Repeat is not armed", verb);
            assert_eq!(s.echo_len(), 0, "{}: no Echo swatch", verb);
        }
    }

    #[test]
    fn transforms_of_an_empty_layer_leave_the_repeat_record_and_the_other_layers_alone() {
        // Layer 0 holds two pixels and a Flip armed Repeat; the new layer on top is empty.
        let mut s = Session::new(16, 16);
        s.run_script("SetPrimaryColor(#ffffff); Tap(2,3); Tap(3,3); FlipH(); AddLayer()").unwrap();
        let (hash, echo) = (s.doc.content_hash(), s.echo_len());
        let state = s.state_json();
        s.run_script("RotateLayer(1); ScaleLayer(2000,2000); FlipV(); Repeat()").unwrap();
        assert_eq!(s.doc.content_hash(), hash);
        assert_eq!(s.state_json(), state, "no step, and Repeat is still the Flip");
        assert_eq!(s.echo_len(), echo);
        // Frame scope still acts: the frame is not empty.
        s.run_script("RotateFrame(1)").unwrap();
        assert_ne!(s.doc.content_hash(), hash);
        // A frame-scope draft on a frame of empty layers leaves the selection as it is.
        let mut s = Session::new(16, 16);
        let (o, st) = (s.doc.origin(), s.doc.storage());
        let mut m = Mask::new(st.w as u32, st.h as u32);
        m.set(o.x + 1, o.y + 1, true);
        s.doc.selection = Some(Arc::new(m));
        let sel = s.doc.selection.clone();
        s.run_script("RotateFrame(1); ScaleFrame(2000,2000)").unwrap();
        assert!(sel_eq(&sel, &s.doc.selection));
        assert!(!s.can_repeat());
    }

    #[test]
    fn a_selection_over_empty_pixels_still_transforms_its_marquee() {
        // The Move tool's rule (ADR 0079): with a selection, the marquee acts even over nothing.
        let empty_selected = || {
            let mut s = Session::new(16, 16);
            let (o, st) = (s.doc.origin(), s.doc.storage());
            let mut m = Mask::new(st.w as u32, st.h as u32);
            for x in 2..6 {
                m.set(o.x + x, o.y + 3, true); // a 4x1 run on an empty layer
            }
            s.doc.selection = Some(Arc::new(m));
            s
        };
        for verb in ["RotateLayer(1)", "ScaleLayer(2000,2000)", "FlipH()"] {
            let mut s = empty_selected();
            let sel = s.doc.selection.clone();
            s.run_script(verb).unwrap();
            if verb != "FlipH()" {
                assert!(!sel_eq(&sel, &s.doc.selection), "{}: the marquee followed", verb);
                assert!(s.doc.can_undo(), "{}: and the step is undoable", verb);
            }
            assert!(s.can_repeat(), "{}: a real operation arms Repeat", verb);
        }
    }

    #[test]
    fn repeat_move_on_an_empty_or_locked_target_is_a_clean_no_op() {
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(0); MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        s.run_script("AddLayer()").unwrap(); // a new, empty, active layer
        let before = s.doc.active_frame().content_hash();
        let depth = s.state_json();
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before);
        assert_eq!(s.state_json(), depth, "nothing recorded, nothing left open");
        assert!(s.move_draft_rect().is_none());
        let al = s.doc.active_frame().active_layer;
        let o = s.doc.origin();
        s.doc.active_frame_mut().layers[al].pixels.set(o.x + 2, o.y + 2, Rgba8::WHITE);
        s.doc.active_frame_mut().layers[al].locked = true;
        let before = s.doc.active_frame().content_hash();
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before, "a locked layer is not moved");
    }

    #[test]
    fn repeat_move_does_not_arm_from_a_selection_mask_move() {
        // Selection mode moves the marquee only, through the mask verbs, never a move draft.
        let mut s = session_with_selected_pixel();
        s.run_script("FlipH()").unwrap();
        s.run_script("MoveSelectionBegin(); MoveSelection(2,0); MoveSelectionCommit()").unwrap();
        let o = s.doc.origin();
        assert!(s.doc.selection.clone().unwrap().get(5 + o.x, 3 + o.y), "the marquee did move");
        assert_eq!(s.repeat_label(), Some("Flip"));
    }

    #[test]
    fn repeat_move_rides_replay_checkpoints() {
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(0); MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        let id = s.take_checkpoint().expect("quiescent");
        s.run_script("FlipH()").unwrap();
        assert!(s.restore_checkpoint(id));
        assert_eq!(s.repeat_label(), Some("Move"));
        s.run_script("Repeat()").unwrap();
        assert_eq!(layer_px(&s, 0, 5, 3).a, 255);
    }

    // ---- Repeat: Eraser (ADR 0044) ----

    /// `three_filled_layers` with a second, identical frame; frame 0 and its top layer active.
    fn two_filled_frames() -> Session {
        let mut s = three_filled_layers();
        s.run_script("DuplicateFrame(0); SetActiveFrame(0); SetActiveLayer(2)").unwrap();
        s
    }

    // ---- Eraser Intensity (ADR 0051) ----

    #[test]
    fn eraser_intensity_fades_per_stroke_and_ignores_set_intensity() {
        let mut s = two_filled_frames();
        // `SetIntensity` was always sent on tool select and never read by the Eraser: an old
        // journal's value must not soften the erase.
        s.run_script("SetIntensity(25); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 0, "the default is the hard eraser");
        // One coat removes its share however much the stroke scrubs; the next stroke deepens.
        let was = layer_px(&s, 2, 6, 10);
        s.run_script("SetEraseIntensity(128); PointerDown(4,10); PointerMove(8,10); PointerMove(4,10); PointerUp()").unwrap();
        let once = layer_px(&s, 2, 6, 10);
        assert_eq!(once.a, 127);
        assert_eq!((once.r, once.g, once.b), (was.r, was.g, was.b), "RGB kept");
        s.run_script("PointerDown(6,10); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 6, 10).a, 63);
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 2, 6, 10).a, 127);
        // 0 is not a setting: it clamps to the weakest eraser.
        s.run_script("SetEraseIntensity(0); PointerDown(12,12); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 12, 12).a, 254);
    }

    #[test]
    fn repeat_erase_keeps_the_intensity_it_was_made_with() {
        let mut s = two_filled_frames();
        s.run_script("SetEraseIntensity(128); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 127);
        s.run_script("SetEraseIntensity(255); SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 127, "the record froze the Intensity");
    }

    #[test]
    fn eraser_draft_reads_intensity_live() {
        let mut s = two_filled_frames();
        s.run_script("SetStrokeDraft(true); SetEraseIntensity(128); PointerDown(4,4); PointerUp()").unwrap();
        s.run_script("SetEraseIntensity(64); PointerDown(8,8); PointerUp(); StrokeDraftCommit()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 191, "one coat, one strength: the live one");
        assert_eq!(layer_px(&s, 2, 8, 8).a, 191);
    }

    #[test]
    fn repeat_erase_lands_the_same_shape_on_another_frame_and_layer() {
        let mut s = two_filled_frames();
        s.run_script("PointerDown(4,4); PointerMove(8,4); PointerUp()").unwrap();
        assert_eq!(s.repeat_label(), Some("Erase"));
        assert_eq!(layer_px(&s, 2, 6, 4).a, 0);
        // Drift every stamp setting: the record is the erased shape, not the settings.
        s.run_script("SetBrushSize(1); SetBrushShape(Round); SelectTool(Pencil)").unwrap();
        s.run_script("SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        for (x, y) in [(3, 3), (6, 4), (9, 5)] {
            assert_eq!(layer_px(&s, 2, x, y).a, 0, "the 3-high square stroke, at ({x},{y})");
        }
        assert_eq!(layer_px(&s, 2, 10, 4).a, 255, "nothing past the stroke's end");
        assert_eq!(layer_px(&s, 2, 6, 6).a, 255);
        assert_eq!(layer_px(&s, 1, 6, 4).a, 255, "Layer scope: only the active layer");
        // Another layer; each repeat is its own undo step and leaves the record standing.
        s.run_script("SetActiveLayer(1); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 4).a, 0);
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 4).a, 255);
        assert_eq!(layer_px(&s, 2, 6, 4).a, 0, "the earlier repeat stands");
        assert_eq!(s.repeat_label(), Some("Erase"));
    }

    #[test]
    fn repeat_erase_reproduces_an_aa_mirrored_stroke_bit_for_bit() {
        let mut s = two_filled_frames();
        s.run_script("SetBrushShape(Round); SetBrushSize(7); SetAA(true); SetSymmetry(h,c,c)").unwrap();
        s.run_script("PointerDown(3,3); PointerMove(6,11); PointerUp()").unwrap();
        let drawn = s.doc.frames[0].layers[2].pixels.content_hash();
        assert_ne!(drawn, s.doc.frames[1].layers[2].pixels.content_hash());
        // Symmetry, AA, and size are in the coverage: turning them off changes nothing.
        s.run_script("SetSymmetry(off); SetAA(false); SetBrushSize(2); SetActiveFrame(1); SetActiveLayer(2); Repeat()")
            .unwrap();
        assert_eq!(s.doc.frames[1].layers[2].pixels.content_hash(), drawn, "the fractional rim and the mirror image too");
    }

    #[test]
    fn repeat_erase_reads_the_scope_toggle_at_repeat_time() {
        // A Layer stroke repeated under Frame scope takes every erasable layer, whatever tool
        // is selected by then.
        let mut s = two_filled_frames();
        s.run_script("PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 1, 4, 4).a, 255);
        s.run_script("SetEraseScope(Frame); SelectTool(Pencil); SetActiveFrame(1)").unwrap();
        s.doc.active_frame_mut().layers[0].locked = true;
        s.run_script("Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 0);
        assert_eq!(layer_px(&s, 1, 4, 4).a, 0);
        assert_eq!(layer_px(&s, 0, 4, 4).a, 255, "the lock is read live");
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 255, "a Frame repeat is one undo step");
        assert_eq!(layer_px(&s, 1, 4, 4).a, 255);
        // And the reverse: a Frame stroke repeated under Layer scope takes the active layer only.
        let mut s = two_filled_frames();
        s.run_script("SetEraseScope(Frame); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(layer_px(&s, 0, 4, 4).a, 0);
        s.run_script("SetEraseScope(Layer); SetActiveFrame(1); SetActiveLayer(1); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 1, 4, 4).a, 0);
        assert_eq!(layer_px(&s, 2, 4, 4).a, 255);
        assert_eq!(layer_px(&s, 0, 4, 4).a, 255);
    }

    #[test]
    fn repeat_erase_is_clipped_by_the_live_selection() {
        let mut s = two_filled_frames();
        s.run_script("PointerDown(4,4); PointerMove(8,4); PointerUp()").unwrap();
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(5,15)]); SetActiveFrame(1); SetActiveLayer(2); Repeat()")
            .unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 0);
        assert_eq!(layer_px(&s, 2, 8, 4).a, 255, "outside the selection in force at Repeat time");
        // The record itself was not narrowed: without the selection the whole shape lands.
        s.run_script("SelectNone(); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 8, 4).a, 0);
    }

    #[test]
    fn repeat_erase_arms_on_commit_only_and_only_for_the_eraser() {
        let mut s = two_filled_frames();
        s.run_script("FlipH()").unwrap();
        s.run_script("PointerDown(4,4); PointerMove(8,4); CancelStroke()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "a canceled stroke never committed");
        s.run_script("SelectTool(Brush); PointerDown(4,4); PointerUp()").unwrap();
        s.run_script("SelectTool(Airbrush); PointerDown(4,4); PointerUp()").unwrap();
        s.run_script("SelectTool(Pencil); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "Brush, Airbrush, and Pencil strokes stay out (ADR 0044)");
        // A stroke wholly outside the selection covered nothing: no shape, no record.
        s.run_script("SelectTool(SelectRect); Stroke([(0,0),(1,1)]); SelectTool(Eraser); PointerDown(10,10); PointerUp()")
            .unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"));
        // An erase over empty pixels changed nothing but still arms: the record is the shape.
        s.run_script("SelectNone(); AddLayer(); PointerDown(4,4); PointerUp()").unwrap();
        assert_eq!(s.repeat_label(), Some("Erase"));
        // A stroke force-committed by another verb arms as well.
        s.run_script("FlipH(); SetActiveLayer(2); PointerDown(4,4); FlipV()").unwrap();
        s.run_script("PointerUp(); FlipH(); PointerDown(12,12); Undo()").unwrap();
        assert_eq!(s.repeat_label(), Some("Erase"), "the settle that Undo forces commits the stroke");
    }

    #[test]
    fn repeat_erase_arms_from_every_precision_pen_step() {
        let mut s = two_filled_frames();
        s.run_script("FlipH(); SetCursor(4,4); CursorPenDown()").unwrap();
        assert_eq!(s.repeat_label(), Some("Erase"), "the Hold dab is an undo step of its own");
        s.run_script("SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 4, 4).a, 0);
        assert_eq!(layer_px(&s, 2, 7, 4).a, 255, "only the dab");
        // A drag segment replaces the record with its own shape.
        s.run_script("CursorPenUp(); SetActiveFrame(0); SetActiveLayer(2); SetCursor(4,10); CursorPenDown()").unwrap();
        s.run_script("CursorStrokeBegin(); MoveCursor(4,0); CursorStrokeEnd(); CursorPenUp()").unwrap();
        s.run_script("SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 8, 10).a, 0, "the segment's far end");
        assert_eq!(layer_px(&s, 2, 8, 4).a, 255);
    }

    #[test]
    fn repeat_erase_on_a_locked_or_hidden_target_is_a_clean_no_op() {
        let mut s = two_filled_frames();
        s.run_script("PointerDown(4,4); PointerUp(); SetActiveFrame(1); SetActiveLayer(2)").unwrap();
        s.doc.active_frame_mut().layers[2].locked = true;
        let (before, state) = (s.doc.active_frame().content_hash(), s.state_json());
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before);
        assert_eq!(s.state_json(), state, "nothing recorded");
        // Frame scope with no erasable layer at all: the same silence.
        for l in s.doc.active_frame_mut().layers.iter_mut() {
            l.visible = false;
        }
        s.run_script("SetEraseScope(Frame)").unwrap();
        let before = s.doc.active_frame().content_hash();
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.doc.active_frame().content_hash(), before);
    }

    #[test]
    fn repeat_erase_follows_the_canvas_pixel_across_a_resize() {
        let mut s = two_filled_frames();
        s.run_script("PointerDown(12,12); PointerUp()").unwrap();
        // Grow the canvas anchored bottom-right: the content shifts by +8,+8 in canvas terms and
        // the gutter origin moves too. The shape is CANVAS pixels (the Bucket seed's rule, ADR
        // 0024), so the repeat erases what now sits at canvas (12,12), not the shifted hole.
        s.run_script("ResizeCanvas(24, 24, BottomRight)").unwrap();
        assert_eq!(layer_px(&s, 2, 20, 20).a, 0, "frame 0's hole moved with its content");
        assert_eq!(layer_px(&s, 2, 12, 12).a, 255);
        s.run_script("SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 12, 12).a, 0, "erased at the canvas pixels of the stroke");
        assert_eq!(layer_px(&s, 2, 20, 20).a, 255);
    }

    #[test]
    fn repeat_erase_rides_replay_checkpoints_and_bills_its_bytes() {
        let mut s = two_filled_frames();
        let plain = s.take_checkpoint().expect("quiescent");
        s.run_script("PointerDown(4,4); PointerMove(8,4); PointerUp()").unwrap();
        let id = s.take_checkpoint().expect("quiescent");
        let weight = |s: &Session, id: u32| s.checkpoint_repeat_bytes(id).unwrap();
        assert_eq!(weight(&s, plain), 0);
        let bytes = weight(&s, id);
        assert!(bytes > 0 && bytes < 128, "a small hard stroke packs to a few dozen bytes, got {bytes}");
        s.run_script("FlipH()").unwrap();
        assert!(s.restore_checkpoint(id));
        assert_eq!(s.repeat_label(), Some("Erase"));
        s.run_script("SetActiveFrame(1); SetActiveLayer(2); Repeat()").unwrap();
        assert_eq!(layer_px(&s, 2, 6, 4).a, 0);
    }

    #[test]
    fn move_draft_runs_via_dsl() {
        let mut s = session_with_selected_pixel();
        s.run_script("MoveDraftBegin(); MoveDraftMove(4,0); MoveDraftCommit()").unwrap();
        assert_eq!(s.pixel(0, 0, 7, 3), Rgba8::WHITE);
        assert!(s.doc.can_undo());
    }

    // The reported bug: on a fresh document, Move over the (empty) layer opened a bbox-less draft
    // the shell couldn't see (`move_draft_rect` → None → no Commit/Cancel UI) while blocking every
    // later `move_draft_begin` — the Move tool went dead until the session was replaced.
    #[test]
    fn move_draft_begin_refuses_an_all_empty_layer_and_does_not_wedge() {
        let mut s = Session::new(16, 16);
        s.tool = ToolKind::Move;
        s.move_draft_begin(); // fresh document → layer 0 is empty → refused
        s.move_draft_move(3, 3); // and the follow-up drag deltas are clean no-ops
        assert!(s.move_draft_rect().is_none(), "no draft over nothing to move");
        s.move_draft_cancel(); // the shell's leave-tool cancel must also stay a no-op
        // The tool is NOT wedged: draw something and the next drag opens a working draft.
        s.settings.primary = Rgba8::WHITE;
        s.tool = ToolKind::Pencil;
        s.tap(3, 3);
        s.tool = ToolKind::Move;
        s.move_draft_begin();
        s.move_draft_move(2, 0);
        assert!(s.move_draft_rect().is_some(), "a real draft opens after the refused one");
        s.move_draft_commit();
        assert_eq!(s.pixel(0, 0, 5, 3), Rgba8::WHITE);
        assert_eq!(s.pixel(0, 0, 3, 3), Rgba8::TRANSPARENT);
    }

    // ---- off-canvas gutter (SPEC §8, §15) ----

    #[test]
    fn move_preserves_pixels_in_the_gutter_and_recovers_them() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0); // one white pixel at canvas (0,0)
        s.select_all();
        s.tool = ToolKind::Move;
        s.nudge_selection(-5, 0); // push it 5px off the left edge into the gutter

        // Preserved off-canvas (a negative canvas coord reaches the gutter), gone from the canvas...
        assert_eq!(s.pixel(0, 0, -5, 0), Rgba8::WHITE, "the moved pixel is preserved in the gutter");
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::TRANSPARENT, "its old canvas position is now empty");
        // ...and never appears in the exported (canvas-cropped) image.
        assert!(
            s.composite_frame_bytes(0).iter().all(|&b| b == 0),
            "the gutter pixel is excluded from the exported canvas"
        );
        // Nudging back out of the gutter recovers it — no data was lost.
        s.nudge_selection(5, 0);
        assert_eq!(s.pixel(0, 0, 0, 0), Rgba8::WHITE, "moved back out of the gutter intact");
    }

    #[test]
    fn paint_tools_never_leak_into_the_gutter() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        // A pencil stroke that runs well past the right edge (clamp_pointer allows the gutter range).
        s.run_script("SelectTool(Pencil); Stroke([(10,8),(25,8)])").unwrap();
        assert_eq!(s.pixel(0, 0, 15, 8), Rgba8::WHITE, "the on-canvas part is drawn");
        assert_eq!(s.pixel(0, 0, 18, 8), Rgba8::TRANSPARENT, "nothing spilled into the gutter");
        // Opaque content is confined to the canvas window.
        let o = s.doc.origin();
        let bb = s.doc.active_frame().active_layer().pixels.opaque_bounds().unwrap();
        assert!(bb.x >= o.x && bb.right() <= o.x + 16, "paint stayed inside the canvas");
    }

    #[test]
    fn mkpx_v4_roundtrips_gutter_pixels() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.select_all();
        s.tool = ToolKind::Move;
        s.nudge_selection(-5, 0); // park a pixel in the gutter
        let back = crate::io::load_from_bytes(&crate::io::save_to_bytes(&s.doc)).unwrap();
        let o = back.origin();
        assert_eq!(
            back.active_frame().active_layer().pixels.get(o.x - 5, o.y),
            Rgba8::WHITE,
            "the gutter pixel survives a .mkpx round-trip"
        );
        assert_eq!(back.content_hash(), s.doc.content_hash());
    }

    #[test]
    fn overscan_view_reveals_the_gutter_and_resizes_the_display() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.select_all();
        s.tool = ToolKind::Move;
        s.nudge_selection(-5, 0); // park a pixel in the gutter
        // Normal view: the display is canvas-sized.
        assert_eq!(s.display_size(), (16, 16));
        assert_eq!(s.display_bytes(false, false, false).len(), 16 * 16 * 4);
        // Overscan on: the display is the whole 3×16 storage, and the gutter pixel is within it.
        s.run_script("SetOverscanView(1)").unwrap();
        assert_eq!(s.display_size(), (48, 48));
        let bytes = s.display_bytes(false, false, false);
        assert_eq!(bytes.len(), 48 * 48 * 4);
        let o = s.doc.origin();
        let idx = (((o.y as usize) * 48 + (o.x as usize - 5)) * 4) + 3; // parked pixel's alpha byte
        assert!(bytes[idx] > 0, "the gutter pixel is visible in the overscan display");
    }

    #[test]
    fn selection_reaches_the_gutter_only_under_overscan() {
        let mut s = Session::new(16, 16);
        let o = s.doc.origin();
        // Overscan OFF: a marquee dragged into the left gutter clips to the canvas.
        s.run_script("SelectTool(SelectRect); Stroke([(-5,2),(5,5)])").unwrap();
        {
            let sel = s.doc.selection.as_ref().unwrap();
            assert!(!sel.get(o.x - 5, o.y + 2), "overscan off: the gutter part is not selected");
            assert!(sel.get(o.x, o.y + 2), "overscan off: the on-canvas part is selected");
        }
        // Overscan ON: the same gesture selects into the gutter.
        s.run_script("SetOverscanView(1); SelectNone(); SelectTool(SelectRect); Stroke([(-5,2),(5,5)])")
            .unwrap();
        {
            let sel = s.doc.selection.as_ref().unwrap();
            assert!(sel.get(o.x - 5, o.y + 2), "overscan on: the gutter part IS selected");
        }
    }

    #[test]
    fn flip_preserves_and_mirrors_gutter_pixels() {
        let mut s = Session::new(16, 16);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.select_all();
        s.tool = ToolKind::Move;
        s.nudge_selection(-5, 0); // pixel at canvas (-5, 0) in the left gutter
        s.select_none();
        s.flip_document(true); // horizontal flip mirrors the whole storage
        // canvas x=-5 mirrors to x = 15 - (-5) = ... reflected across the canvas: (w-1 - x) = 15-(-5)=20.
        assert_eq!(s.pixel(0, 0, 20, 0), Rgba8::WHITE, "the gutter pixel mirrored with the artwork");
    }

    // ---- onion skin (loop-wrapped neighbors) ----

    #[test]
    fn onion_skin_wraps_around_the_loop() {
        // 3 frames, one marker pixel each: frame 0 → (0,0), frame 1 → (1,0), frame 2 → (2,0).
        let mut s = Session::new(4, 4);
        s.settings.primary = Rgba8::WHITE;
        s.tap(0, 0);
        s.run_script("AddFrame()").unwrap();
        s.tap(1, 0);
        s.run_script("AddFrame()").unwrap();
        s.tap(2, 0);
        let at = |px: &[u8], x: usize, y: usize| {
            let i = (y * 4 + x) * 4;
            [px[i], px[i + 1], px[i + 2], px[i + 3]]
        };

        // The middle frame is the undisputed baseline: prev ghost at (0,0), next ghost at (2,0).
        s.run_script("SetActiveFrame(1)").unwrap();
        let px = s.display_bytes(true, false, false);
        let prev_ghost = at(&px, 0, 0);
        let next_ghost = at(&px, 2, 0);
        assert_ne!(prev_ghost, [0, 0, 0, 0]);
        assert_ne!(next_ghost, [0, 0, 0, 0]);
        assert_ne!(prev_ghost, next_ghost, "prev and next carry distinct tints");

        // First frame: "previous" wraps to the LAST frame's marker.
        s.run_script("SetActiveFrame(0)").unwrap();
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 2, 0), prev_ghost, "frame 0's prev ghost is the last frame");
        assert_eq!(at(&px, 1, 0), next_ghost);

        // Last frame: "next" wraps to the FIRST frame's marker.
        s.run_script("SetActiveFrame(2)").unwrap();
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 0, 0), next_ghost, "the last frame's next ghost is frame 0");
        assert_eq!(at(&px, 1, 0), prev_ghost);

        // Two frames: the other frame is prev AND next — it is ghosted ONCE (prev tint),
        // not double-blitted with both tints.
        s.run_script("RemoveFrame(2); SetActiveFrame(0)").unwrap();
        let px = s.display_bytes(true, false, false);
        assert_eq!(at(&px, 1, 0), prev_ghost, "two frames: a single prev-tinted ghost");

        // One frame: no neighbor, so onion must not ghost the frame onto itself.
        s.run_script("RemoveFrame(1)").unwrap();
        assert_eq!(s.display_bytes(true, false, false), s.display_bytes(false, false, false));
    }

    // ---- Echo (ADR 0049) ----

    #[test]
    fn echo_translates_a_layer_move_to_the_frame_in_one_undo_step() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); SetActiveFrame(0); SetActiveLayer(0)").unwrap();
        s.run_script("MoveDraftBegin(); MoveDraftMove(2,1); MoveDraftCommit()").unwrap();
        assert_eq!(s.echo_len(), 1);
        s.run_script("SetActiveFrame(1); Echo(0, frame)").unwrap();
        assert_eq!(layer_px(&s, 0, 5, 4).a, 255);
        assert_eq!(layer_px(&s, 1, 7, 6).a, 255, "Frame scope moves every layer, though the record was a layer move");
        assert_eq!(layer_px(&s, 2, 3, 2).a, 255);
        assert_eq!(s.echo_len(), 1, "an Echo never pushes the strip");
        assert_eq!(s.repeat_label(), Some("Move"));
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255, "one undo step");
        assert_eq!(layer_px(&s, 0, 3, 3).a, 255);
    }

    #[test]
    fn echo_all_frames_runs_the_layer_on_every_frame_as_one_step() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); DuplicateFrame(0); SetActiveFrame(0); SetActiveLayer(1)").unwrap();
        s.run_script("MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        s.run_script("Echo(0, layer, all)").unwrap();
        // Frame 0 moved twice (the commit and the echo), the others once; only layer 1.
        assert_eq!(layer_px(&s, 1, 7, 5).a, 255);
        s.run_script("SetActiveFrame(2)").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255);
        assert_eq!(layer_px(&s, 0, 3, 3).a, 255, "the other layers stay");
        s.run_script("Undo(); SetActiveFrame(2)").unwrap();
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255, "one undo step takes every frame back");
        s.run_script("SetActiveFrame(0)").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255);
    }

    #[test]
    fn echo_others_skips_the_active_frame_and_is_one_step() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); DuplicateFrame(0); SetActiveFrame(0); SetActiveLayer(1)").unwrap();
        s.run_script("MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        s.run_script("Echo(0, layer, others)").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255, "the active frame moved once, by the commit alone");
        s.run_script("SetActiveFrame(2)").unwrap();
        assert_eq!(layer_px(&s, 1, 6, 5).a, 255, "the other frames took the echo");
        s.run_script("Undo(); SetActiveFrame(2)").unwrap();
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255, "one undo step takes every other frame back");
        // One frame: nothing to run on, and no undo step.
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(1); MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        s.run_script("Echo(0, layer, others); Undo()").unwrap();
        assert_eq!(layer_px(&s, 1, 5, 5).a, 255, "the undo took the move back, not an empty echo");
    }

    #[test]
    fn echo_before_and_after_run_the_frames_on_one_side() {
        let mut s = three_layer_session();
        s.run_script("DuplicateFrame(0); DuplicateFrame(0); DuplicateFrame(0); SetActiveFrame(1); SetActiveLayer(1)").unwrap();
        s.run_script("MoveDraftBegin(); MoveDraftMove(1,0); MoveDraftCommit()").unwrap();
        let x_of = |s: &mut Session, f: usize| {
            s.run_script(&format!("SetActiveFrame({})", f)).unwrap();
            (0..16).find(|&x| layer_px(s, 1, x, 5).a == 255).unwrap()
        };
        // Before: frame 0 alone.
        s.run_script("Echo(0, layer, before)").unwrap();
        assert_eq!([x_of(&mut s, 0), x_of(&mut s, 1), x_of(&mut s, 2), x_of(&mut s, 3)], [6, 6, 5, 5]);
        s.run_script("SetActiveFrame(1); Undo()").unwrap();
        assert_eq!(x_of(&mut s, 0), 5, "one undo step");
        // This frame and the ones after it.
        s.run_script("SetActiveFrame(1); Echo(0, layer, this+after)").unwrap();
        assert_eq!([x_of(&mut s, 0), x_of(&mut s, 1), x_of(&mut s, 2), x_of(&mut s, 3)], [5, 7, 6, 6]);
        // Nothing before the first frame, nothing after the last: no run and no undo step.
        s.run_script("SetActiveFrame(0); Echo(0, layer, before); SetActiveFrame(3); Echo(0, layer, after); Undo()").unwrap();
        assert_eq!([x_of(&mut s, 0), x_of(&mut s, 1), x_of(&mut s, 2), x_of(&mut s, 3)], [5, 6, 5, 5], "the undo took the this+after echo back");
    }

    #[test]
    fn echo_span_tokens_parse_and_the_old_spellings_stay() {
        assert_eq!(EchoSpan::parse("others"), Some(EchoSpan::OTHERS));
        assert_eq!(EchoSpan::parse("before+after"), Some(EchoSpan::OTHERS));
        assert_eq!(EchoSpan::parse("all"), Some(EchoSpan::ALL));
        assert_eq!(EchoSpan::parse("after+this+before"), Some(EchoSpan::ALL));
        assert_eq!(EchoSpan::parse("this"), Some(EchoSpan::CURRENT));
        assert_eq!(EchoSpan::parse("before"), Some(EchoSpan { before: true, this: false, after: false }));
        assert_eq!(EchoSpan::parse("sideways"), None);
        assert_eq!(EchoSpan::parse(""), None);
    }

    #[test]
    fn echo_frame_scope_runs_a_layer_only_op_on_each_editable_layer() {
        let mut s = three_layer_session();
        s.run_script("SetActiveLayer(0); FlipH(); SetPrimaryColor(#FF0000FF); SelectTool(Bucket); Tap(0,0)").unwrap();
        assert_eq!(s.echo_label(0), Some("Fill"));
        assert_eq!(s.echo_label(1), Some("Flip"));
        s.doc.active_frame_mut().layers[2].locked = true;
        s.run_script("Echo(0, frame)").unwrap();
        assert_eq!(layer_px(&s, 1, 0, 0).r, 255, "the fill landed on the other unlocked layer");
        assert_eq!(layer_px(&s, 2, 0, 0).a, 0, "a locked layer is skipped");
        s.run_script("Undo()").unwrap();
        assert_eq!(layer_px(&s, 1, 0, 0).a, 0, "one undo step");
        assert_eq!(layer_px(&s, 0, 0, 0).r, 255, "the original fill is its own step");
    }

    #[test]
    fn echo_strip_keeps_pins_in_place_and_drops_the_oldest_unpinned() {
        let mut s = three_layer_session();
        s.run_script("FlipH(); Invert()").unwrap();
        assert_eq!(s.repeat_label(), Some("Invert"), "one list: whatever joins the strip arms Repeat");
        s.run_script("FlipV()").unwrap();
        assert_eq!((s.echo_label(0), s.echo_label(1), s.echo_label(2)), (Some("Flip"), Some("Invert"), Some("Flip")));
        s.run_script("FlipV()").unwrap();
        assert_eq!(s.echo_len(), 3, "the newest swatch is not pushed twice");
        s.run_script("EchoPin(1, true)").unwrap();
        for _ in 0..4 {
            s.run_script("FlipH(); FlipV()").unwrap();
        }
        assert_eq!(s.echo_len(), ECHO_SLOTS);
        assert_eq!(s.echo_label(1), Some("Invert"), "a pinned swatch keeps its slot");
        s.run_script("Echo(1, layer)").unwrap();
        assert_eq!(s.repeat_label(), Some("Flip"), "an Echo leaves the Repeat record alone");
        s.run_script("Repeat()").unwrap();
        assert_eq!(s.echo_len(), ECHO_SLOTS);
        assert_eq!(s.echo_label(1), Some("Invert"));
        assert!(s.state_json().contains("\"echo\":[{\"op\":\"Flip\",\"pin\":false,\"n\":[0],\"c\":[]},{\"op\":\"Invert\",\"pin\":true"));
    }
}
