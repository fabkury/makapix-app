//! Action-script DSL: parsing (`name(args)` lines) and execution against a `Session`
//! (SPEC §9). The same DSL drives the CLI harness, unit tests, and recorded sessions.

use super::mask::BitMask;
use super::curve::Curve;
use super::sprite::{parse_scale, Sprite};
use super::{EchoSpan, FrameSet, LayerSet, ReplaceScope, Session};
use crate::color::Rgba8;
use crate::document::{BlendMode, LoopMode};
use crate::fx::EffectKind;
use crate::selection::{CombineMode, GrowShape};
use crate::tool::{BrushShape, DitherKind, GradientKind, Pattern, Stop, SymMode, Symmetry, ToolKind};

#[derive(Clone, Debug)]
pub enum Action {
    NewDocument(u16, u16),
    AddFrame,
    AddFrameAt(usize),
    DuplicateFrame(usize),
    RemoveFrame(usize),
    ReorderFrame(usize, usize),
    SetActiveFrame(usize),
    SetFrameDuration(usize, f32),
    SetAllDurations(f32),
    SetLoopMode(LoopMode),
    AddLayer,
    AddLayerAt(usize),
    RemoveLayer(usize),
    DuplicateLayer(usize),
    MergeDown(usize),
    ReorderLayer(usize, usize),
    SetActiveLayer(usize),
    SetActiveLayers(Vec<usize>),
    SetMoveGroup(Vec<usize>),
    NudgeLayers(i32, i32),
    NudgeMove(i32, i32),
    SetLayerOpacity(usize, u8),
    SetLayerOpacityPreview(usize, u8),
    SetLayerVisible(usize, bool),
    SetLayerLocked(usize, bool),
    SetLayerBlend(usize, BlendMode),
    PreviewLayerBlend(usize, BlendMode),
    RenameLayer(usize, String),
    DuplicateLayerToFrames(Vec<usize>),
    /// Frame-set batch verbs (ADR 0031): one `FrameSet` argument (`12-32 40`, 0-based), one
    /// undo record each, all-or-nothing (`session/frames.rs`).
    RemoveFrames(FrameSet),
    DuplicateFrames(FrameSet),
    RepeatFramesAfter(FrameSet),
    /// `true` = a blank after each member, `false` = before.
    InsertBlankFrames(FrameSet, bool),
    ShiftFrames(FrameSet, i32),
    ReverseFrames(FrameSet),
    SetFrameDurations(FrameSet, f32),
    SetFrameDurationsUs(FrameSet, Vec<u32>),
    ScaleFrameDurations(FrameSet, u32),
    /// Hide (`true`) or show the members (ADR 0082): a hidden frame is left out of the animation.
    SetFramesHidden(FrameSet, bool),
    FlipFramesH(FrameSet),
    FlipFramesV(FrameSet),
    RotateFrames(FrameSet, u8),
    InvertFrames(FrameSet),
    /// `true` = the copy goes under each target's stack, `false` = on top (the default).
    CopyLayerToFrames(FrameSet, bool),
    RemoveLayersNamed(FrameSet, String),
    SetLayersVisibleNamed(FrameSet, bool, String),
    SetLayersLockedNamed(FrameSet, bool, String),
    /// Collapse each member's stack (ADR 0038): every layer into one, or only the visible ones.
    FlattenFrames(FrameSet),
    MergeVisible(FrameSet),
    /// The Effect verbs (ADR 0064, `session/effects.rs`): a layer of the active frame by index,
    /// an Effect by its index in that layer's list, and an Effect spec (`outline,#000,outside,
    /// round,1`). `PreviewEffect` and `CancelEffectPreview` are display-only and never journaled.
    AddEffect(usize, EffectKind),
    SetEffect(usize, usize, EffectKind),
    PreviewEffect(usize, usize, EffectKind),
    CancelEffectPreview,
    RemoveEffect(usize, usize),
    MoveEffect(usize, usize, usize),
    SetEffectOn(usize, usize, bool),
    ApplyEffects(usize),
    CopyEffects(usize),
    PasteEffects(LayerSet),
    ClearEffects(LayerSet),
    /// Live layers (ADR 0064, `session/live.rs`): the figure Draft kept as a new Live layer,
    /// and a Live layer turned into pixels.
    ShapeKeepLive,
    /// The active Live layer is under edit, and the edit is over (ADR 0073).
    LiveEdit,
    LiveEditEnd,
    /// `EffectEdit(layer, index)`: the gradient Draft edits that Gradient overlay (ADR 0075).
    EffectEdit(usize, usize),
    RasterizeLayer(usize),
    /// Keep live on a Draft that makes an Effect (`session/effects.rs`).
    RotateDraftKeepLive,
    ScaleDraftKeepLive,
    HsvKeepLive,
    BcKeepLive,
    LevelsKeepLive,
    GradientKeepLive,
    /// Text and Emoji layers: the Draft kept live (position, the drawn block, the shell's
    /// settings as bytes), and the shell's redraw of a layer's working copy after a load.
    MaskKeepLive(i32, i32, BitMask, Rgba8, Vec<u8>),
    SpriteKeepLive(i32, i32, u32, Sprite, Vec<u8>),
    LiveRedrawMask(usize, usize, BitMask, Rgba8),
    LiveRedrawSprite(usize, usize, u32, Sprite),
    /// Layer-set batch verbs (ADR 0033): one `LayerSet` over the active frame's stack (`0-3 7`,
    /// 0-based bottom-first), one undo record each, all-or-nothing (`session/layers.rs`).
    RemoveLayers(LayerSet),
    DuplicateLayers(LayerSet),
    MergeLayers(LayerSet),
    ShiftLayers(LayerSet, i32),
    ReverseLayers(LayerSet),
    /// `true` = a blank above each member, `false` = below.
    InsertBlankLayers(LayerSet, bool),
    SetLayersVisible(LayerSet, bool),
    SetLayersLocked(LayerSet, bool),
    SetLayersOpacity(LayerSet, u8),
    SetLayersBlend(LayerSet, BlendMode),
    ResetLayers(LayerSet),
    RenameLayers(LayerSet, String),
    FlipLayersH(LayerSet),
    FlipLayersV(LayerSet),
    RotateLayers(LayerSet, u8),
    InvertLayers(LayerSet),
    ClearLayers(LayerSet),
    /// `true` = the copies go under each target's stack, `false` = on top (the default).
    CopyLayersToFrames(LayerSet, FrameSet, bool),
    SelectTool(ToolKind),
    SetPrimaryColor(Rgba8),
    SetSecondaryColor(Rgba8),
    SetBrushSize(u16),
    SetBrushShape(BrushShape),
    SetIntensity(u8),
    SetSpacing(u16),
    SetThreshold(u8),
    SetAlphaCutoff(u8),
    SelectByAlpha(CombineMode),
    SetContiguous(bool),
    SetDiagonal(bool), // 8-connected contiguous regions (Bucket + Select by color), 2026-09-16
    SetFillAllLayers(bool),
    SetGradientType(GradientKind),
    SetGradientStops(Vec<Stop>),
    SetGradientSmoothstep(bool),
    /// The Gradient's ordered dither (ADR 0025 / 0028): `0` = off, the Bayer sizes `2 | 4 | 8`
    /// as bare numbers, the other families as words (`DitherKind::parse`).
    SetGradientDither(DitherKind),
    SetHsvShift(f32, f32, f32),
    SetHsvScope(bool), // true = the whole active frame, false = the active layer / selection
    SetBrightnessContrast(i32, f32), // brightness delta [-255,255], contrast factor around 128
    SetBcScope(bool),                // scope flag, same semantics as SetHsvScope
    SetLevels(u8, i32, u8), // low input, gamma in thousandths (the SetCleanEdgeWidth convention;
    // 1000 = 1.0, clamped 100..=10000 at use), high input — (0, 1000, 255) = identity
    SetLevelsScope(bool), // scope flag, same semantics as SetHsvScope
    SetSelectionMode(CombineMode),
    SetShapeFill(bool),
    SetLineWidth(u16),
    SetProtectPixels(bool),
    SetWrap(bool),
    /// Wrap (ADR 0057): `SetWrapMode(off|h|v|both)`, the Wrap tool's mode. Also clears the
    /// retired `SetWrap` flag, so the tool's switch is the whole truth from then on.
    SetWrapMode(crate::geom::EdgeWrap),
    SetPixelPerfect(bool),
    /// Anti-alias (ADR 0008): one shared flag for round Brush, Line/Rect/Ellipse/Triangle, and
    /// round Eraser — fractional-coverage edges instead of hard pixel steps.
    SetAA(bool),
    /// The pattern gate (ADR 0025): `SetPattern(w,h,hex)` carries the tile's bits themselves
    /// (catalog names are a shell convenience, never a replay contract); `SetPattern(off)` clears.
    SetPattern(Option<Pattern>),
    /// Mirror drawing (ADR 0026): `SetSymmetry(off|h|v|both, ax, ay)` with each axis an integer
    /// in half-pixel canvas units or `c` (centered); `SetSymmetry(off)` alone is accepted.
    SetSymmetry(Symmetry),
    /// `ReplaceColor(#from, #to, layer|frame|all, tolerance)` (2026-09-04 rider): recolor every
    /// pixel within the Bucket-metric tolerance of `from` to `to`; one undo step; arms Repeat.
    ReplaceColor(Rgba8, Rgba8, ReplaceScope, u8),
    /// `Palettize(palette_index, layer|frame|all, true|false)` (ADR 0061): snap the artwork's
    /// colors to a palette of the document, the last argument switching the ordered dither;
    /// one undo step; arms Repeat.
    Palettize(usize, ReplaceScope, bool),
    /// `Outline(#color, outside|inside, round|square, width[, layer|all_layers])` (2026-09-04
    /// rider): a ring around the active layer's opaque pixels, or (the optional fifth argument,
    /// 2026-11-28) around those of every visible layer of the frame; written to the active layer
    /// either way; one undo step; arms Repeat.
    Outline(Rgba8, bool, bool, u8, bool),
    SetOverscanView(bool),
    SetCleanEdge(bool),
    SetCleanEdgeWidth(i32), // thousandths, 0..=2000 = 0.0..=2.0 (the SetShapeRotation convention)
    SetScaleCleanEdge(bool), // the Resize tool's cleanEdge toggle — independent from SetCleanEdge
    SetScaleCleanEdgeWidth(i32), // thousandths, 0..=2000
    SetEyedropSource(bool), // true = Layer (active layer's raw pixel), false = Frame (composited)
    SetSelectColorSource(bool), // true = Layer (active layer's raw pixels), false = Frame (composited)
    SetCopySource(bool), // true = Layer (active layer's raw pixels, the default), false = Frame (composited)
    SetEraseIntensity(u8), // 1..=255, how much alpha one Eraser coat removes; 255 = hard (the default) — ADR 0051
    SetEraseScope(bool), // true = Frame (every visible, unlocked layer), false = Layer (the active layer, the default) — ADR 0043
    /// Stroke Draft (ADR 0046): `SetStrokeDraft(true)` makes single-coat strokes join a Draft
    /// instead of committing at lift; `SetStrokeDraft(false)` commits the open one.
    SetStrokeDraft(bool),
    StrokeDraftCommit, // the whole Draft lands as ONE coat and one undo step
    StrokeDraftCancel, // drop the Draft; the document was never touched
    StrokeDraftUndo,   // take back the Draft's latest stroke (the first one closes the Draft)
    PointerDown(i32, i32),
    PointerMove(i32, i32),
    PointerUp,
    CancelStroke,
    ShapeSet(i32, i32, i32, i32),
    SetShapeRotation(i32),
    SetTriangleTip(i32),
    ShapeCommit,
    ShapeCancel,
    Tap(i32, i32),
    Stroke(Vec<(i32, i32)>),
    SetCursor(i32, i32),
    MoveCursor(i32, i32),
    CursorPenDown,
    CursorPenUp,
    CursorStrokeBegin,
    CursorStrokeEnd,
    PlotCursor,
    AirbrushCursor,
    EyedropCursor,
    SelectColorCursor,
    FillCursor,
    SelectAll,
    SelectNone,
    InvertSelection,
    ExpandSelection(u16, GrowShape),
    ContractSelection(u16, GrowShape),
    MoveSelection(i32, i32),
    MoveSelectionBegin,
    MoveSelectionCommit,
    Copy,
    Cut,
    Paste,
    PasteToFrame(usize),
    PasteDraft,
    PasteMove(i32, i32),
    PasteCommit,
    PasteCancel,
    /// The mask draft (ADR 0039): open/replace at canvas (x, y), nudge, discard. A display-only
    /// preview the shell never journals.
    MaskDraft(i32, i32, BitMask),
    MaskDraftMove(i32, i32),
    MaskDraftCancel,
    /// Stamp a 1-bit mask at canvas (x, y) in the primary color: self-contained, one undo step.
    MaskStamp(i32, i32, BitMask),
    /// The sprite draft (ADR 0059): open/replace at canvas (x, y) at a whole-number scale,
    /// nudge, discard. A display-only preview the shell never journals.
    SpriteDraft(i32, i32, u32, Sprite),
    SpriteDraftMove(i32, i32),
    SpriteDraftCancel,
    /// Stamp a color sprite at canvas (x, y), enlarged by the scale: self-contained, one
    /// undo step.
    SpriteStamp(i32, i32, u32, Sprite),
    /// The curve draft (ADR 0094): open/replace, discard. A display-only preview the shell
    /// never journals.
    CurveDraft(Curve),
    CurveDraftCancel,
    /// Draw a chain of cubic segments in the primary color, the line width and AA:
    /// self-contained, one undo step.
    CurveStamp(Curve),
    /// The same curve kept live on a Curve layer (ADR 0095): one digit per point says how the
    /// curve passes through it, then the chain.
    CurveKeepLive(Vec<u8>, Curve),
    MoveDraftBegin,
    MoveDraftBeginFrame,
    MoveDraftMove(i32, i32),
    MoveDraftCommit,
    MoveDraftCancel,
    FillSelection,
    /// One coat of Blur over the whole active layer (ADR 0047; `Session::blur_layer`).
    BlurLayer,
    /// Stress primitive: fill the active layer's canvas with seeded random noise (see
    /// `Session::fill_noise`).
    FillNoise(u64),
    ClearSelection,
    /// Re-execute the last repeatable committed op on the live target (ADR 0017).
    Repeat,
    /// `Echo(slot, frame|layer[, span])` (ADR 0049): re-execute swatch `slot` (0 = the first) of
    /// the Echo strip on the whole frame or the active layer, whatever scope it was recorded
    /// with. `span` names the frames: `this` (the default), `before`, `after`, or any of them
    /// joined by `+` (`before+this`); `others` (= `before+after`) and `all` are the older
    /// spellings and parse forever. One undo step.
    Echo(usize, bool, EchoSpan),
    /// `EchoPin(slot, bool)` (ADR 0049): pin or unpin a swatch of the Echo strip.
    EchoPin(usize, bool),
    ApplyHsvShift,
    ApplyBrightnessContrast,
    ApplyLevels,
    FlipH,
    FlipV,
    FlipFrameH,
    FlipFrameV,
    FlipCanvasH,
    FlipCanvasV,
    Invert,
    Rotate(u8),
    RotateLayer(u8),
    RotateFrame(u8),
    InvertFrame,
    RotateDraftBegin,
    RotateDraftBeginFrame,
    RotateDraftSetAngle(i32),
    RotateDraftMove(i32, i32), // whole-pixel nudge of the open draft, relative (PasteMove style)
    RotateDraftCommit,
    RotateDraftCancel,
    ScaleLayer(i32, i32), // X/Y factors in thousandths (1000 = 1×), clamped 100..=8000
    ScaleFrame(i32, i32),
    ScaleDraftBegin,
    ScaleDraftBeginFrame,
    ScaleDraftSet(i32, i32), // thousandths
    ScaleDraftMove(i32, i32), // whole-pixel nudge of the open draft, relative (PasteMove style)
    ScaleDraftCommit,
    ScaleDraftCancel,
    ResizeCanvas(u16, u16, u8, u8), // (w, h, anchor-x, anchor-y): 0 = left/top, 1 = center, 2 = right/bottom
    CropToSelection,
    CropCanvas(u16, u16, u16, u16), // (x, y, w, h) in canvas px — ADR 0027; clipped, whole-canvas = no-op
    ScaleImage(u16, u16, bool), // (w, h, cleanEdge) — ADR 0052; resamples every frame and layer
    AddPaletteColor(Rgba8),
    RemovePaletteColor(usize),
    EditPaletteColor(usize, Rgba8),
    DuplicatePaletteColor(usize),
    /// Set/clear the optional display name of active-palette entry `i` (empty name = clear).
    NamePaletteColor(usize, String),
    SwapPaletteColors(usize, usize),
    NewPalette(String),
    RenamePalette(String),
    SetActivePalette(usize),
    ClearPalette,
    DeletePalette(usize),
    DuplicatePalette(usize),
    MovePalette(usize, usize),
    RenamePaletteAt(usize, String),
    ClearPaletteAt(usize),
    SortPalette,
    SortPaletteAt(usize),
    Undo,
    Redo,
    /// `UndoSteps(n)` / `RedoSteps(n)` (ADR 0063): exactly `n` consecutive `Undo()` or `Redo()`
    /// as one verb, which is what a jump in the History list sends. Stops early at the end of
    /// the history; `n = 0` is a no-op.
    UndoSteps(usize),
    RedoSteps(usize),
    /// `StepNote(words)` (ADR 0069): what the next step says in the History list, for the two
    /// steps whose content only the shell knows (the words of a Text, the emoji of an Emoji).
    /// The next stamp or Keep live of a Text or an Emoji takes the note; the shell sends one
    /// before each. Records nothing, changes nothing in the document, and the shell never
    /// journals it.
    StepNote(String),
    /// Drop the whole undo/redo history (frees everything it retains). Used by the memory stress
    /// lab to separate document growth from history retention; also the right tool after a bulk
    /// import when the pre-import states are meaningless.
    ClearHistory,
    /// Override the document memory budgets (soft, hard) in bytes — tests / stress lab only
    /// (SPEC §8.2b; the shipped defaults live in `document::MEM_*_BUDGET`).
    SetMemBudget(u64, u64),
    Play,
    Pause,
    AdvanceClock(u64),
    SetSeed(u64),
}

impl Session {
    pub fn run_script(&mut self, src: &str) -> Result<(), String> {
        for (n, raw) in src.lines().enumerate() {
            for stmt in raw.split(';') {
                let line = stmt.trim();
                if line.is_empty() || line.starts_with('#') || line.starts_with("//") {
                    continue;
                }
                let act = parse_line(line).map_err(|e| format!("line {}: {} [{}]", n + 1, e, line))?;
                self.exec(act);
            }
        }
        Ok(())
    }

    /// The History name (ADR 0063) of the records `a` makes. Exhaustive on purpose: a new verb
    /// does not compile until it is named here, so no step ever shows up unnamed by accident.
    /// Verbs that record nothing map to `Op::Edit`, as do the two (`Repeat`, `Echo`) whose
    /// operation `run_op` names. An edit keeps the name it BEGAN with (`EditScope::op`), so a
    /// stroke or Draft that another verb commits is still named after itself.
    fn history_op(&self, a: &Action) -> crate::history::Op {
        use crate::history::Op;
        use Action::*;
        match a {
            // A gradient Draft opened from a Gradient overlay changes that Effect (ADR 0075).
            ShapeCommit | ShapeKeepLive if self.fx_edit_target().is_some() => Op::Effects,
            // Pointer, cursor, and figure verbs act as the tool in hand.
            PointerDown(..) | PointerMove(..) | PointerUp | CancelStroke | Tap(..) | Stroke(_)
            | ShapeSet(..) | SetShapeRotation(_) | SetTriangleTip(_) | ShapeCommit | ShapeCancel
            | ShapeKeepLive
            | SetCursor(..) | MoveCursor(..) | CursorPenDown | CursorPenUp | CursorStrokeBegin
            | CursorStrokeEnd | PlotCursor | StrokeDraftCommit | StrokeDraftCancel
            | StrokeDraftUndo | SetStrokeDraft(_) => Op::of_tool(self.tool),
            AirbrushCursor => Op::Airbrush,
            FillCursor | FillSelection => Op::Bucket, // a fill is a fill, tapped or not
            BlurLayer => Op::Blur,
            MaskStamp(..) | MaskKeepLive(..) => Op::Text,
            SpriteStamp(..) | SpriteKeepLive(..) => Op::Emoji,
            CurveStamp(_) | CurveKeepLive(..) => Op::Curve,
            SelectAll | SelectNone | InvertSelection | ExpandSelection(..) | ContractSelection(..)
            | SelectByAlpha(_) | SelectColorCursor | MoveSelection(..) | MoveSelectionBegin
            | MoveSelectionCommit => Op::Select,
            NudgeLayers(..) | NudgeMove(..) | MoveDraftBegin | MoveDraftBeginFrame
            | MoveDraftMove(..) | MoveDraftCommit | MoveDraftCancel => Op::Move,
            Paste | PasteToFrame(_) | PasteDraft | PasteMove(..) | PasteCommit | PasteCancel => Op::Paste,
            Cut => Op::Cut,
            ClearSelection | ClearLayers(_) => Op::Clear,
            Outline(..) => Op::Outline,
            ReplaceColor(..) => Op::ReplaceColor,
            Palettize(..) => Op::Palettize,
            ApplyHsvShift => Op::Hsv,
            ApplyBrightnessContrast => Op::BrightnessContrast,
            ApplyLevels => Op::Levels,
            // A Draft kept live records a change to the layer's Effects.
            RotateDraftKeepLive | ScaleDraftKeepLive | HsvKeepLive | BcKeepLive | LevelsKeepLive
            | GradientKeepLive => Op::Effects,
            Invert | InvertFrame | InvertFrames(_) | InvertLayers(_) => Op::Invert,
            FlipH | FlipV | FlipFrameH | FlipFrameV | FlipCanvasH | FlipCanvasV | FlipFramesH(_)
            | FlipFramesV(_) | FlipLayersH(_) | FlipLayersV(_) => Op::Flip,
            Rotate(_) | RotateLayer(_) | RotateFrame(_) | RotateFrames(..) | RotateLayers(..)
            | RotateDraftBegin | RotateDraftBeginFrame | RotateDraftSetAngle(_)
            | RotateDraftMove(..) | RotateDraftCommit | RotateDraftCancel => Op::Rotate,
            ScaleLayer(..) | ScaleFrame(..) | ScaleDraftBegin | ScaleDraftBeginFrame
            | ScaleDraftSet(..) | ScaleDraftMove(..) | ScaleDraftCommit | ScaleDraftCancel => Op::Scale,
            ResizeCanvas(..) => Op::CanvasSize,
            ScaleImage(..) => Op::ScaleImage,
            CropToSelection | CropCanvas(..) => Op::Crop,
            AddLayer | AddLayerAt(_) | InsertBlankLayers(..) => Op::AddLayer,
            RemoveLayer(_) | RemoveLayers(_) | RemoveLayersNamed(..) => Op::DeleteLayer,
            DuplicateLayer(_) | DuplicateLayers(_) => Op::DuplicateLayer,
            MergeDown(_) | MergeLayers(_) | FlattenFrames(_) | MergeVisible(_) => Op::MergeLayers,
            AddEffect(..) | SetEffect(..) | RemoveEffect(..) | MoveEffect(..) | SetEffectOn(..)
            | PasteEffects(_) | ClearEffects(_) => Op::Effects,
            ApplyEffects(_) => Op::ApplyEffects,
            RasterizeLayer(_) => Op::Rasterize,
            ReorderLayer(..) | ShiftLayers(..) | ReverseLayers(_) => Op::ReorderLayers,
            SetLayerOpacity(..) | SetLayerOpacityPreview(..) | SetLayerVisible(..)
            | SetLayerLocked(..) | SetLayerBlend(..) | PreviewLayerBlend(..) | RenameLayer(..)
            | SetLayersVisible(..) | SetLayersLocked(..) | SetLayersOpacity(..)
            | SetLayersBlend(..) | ResetLayers(_) | RenameLayers(..) | SetLayersVisibleNamed(..)
            | SetLayersLockedNamed(..) => Op::LayerSettings,
            DuplicateLayerToFrames(_) | CopyLayerToFrames(..) | CopyLayersToFrames(..) => Op::CopyToFrames,
            AddFrame | AddFrameAt(_) | InsertBlankFrames(..) => Op::AddFrame,
            RemoveFrame(_) | RemoveFrames(_) => Op::DeleteFrame,
            DuplicateFrame(_) | DuplicateFrames(_) | RepeatFramesAfter(_) => Op::DuplicateFrame,
            ReorderFrame(..) | ShiftFrames(..) | ReverseFrames(_) => Op::ReorderFrames,
            SetFrameDuration(..) | SetAllDurations(_) | SetFrameDurations(..)
            | SetFrameDurationsUs(..) | ScaleFrameDurations(..) => Op::FrameDuration,
            SetFramesHidden(..) => Op::FrameVisibility,
            // Everything below records nothing of its own (settings, previews, the palette,
            // navigation, playback), or is named by `run_op` (Repeat, Echo).
            NewDocument(..) | SetActiveFrame(_) | SetLoopMode(_) | SetActiveLayer(_)
            | SetActiveLayers(_) | SetMoveGroup(_) | SelectTool(_) | LiveEdit | LiveEditEnd | EffectEdit(..) | SetPrimaryColor(_)
            | SetSecondaryColor(_) | SetBrushSize(_) | SetBrushShape(_) | SetIntensity(_)
            | SetSpacing(_) | SetThreshold(_) | SetAlphaCutoff(_) | SetContiguous(_)
            | SetDiagonal(_) | SetFillAllLayers(_) | SetGradientType(_) | SetGradientStops(_)
            | SetGradientSmoothstep(_) | SetGradientDither(_) | SetHsvShift(..) | SetHsvScope(_)
            | SetBrightnessContrast(..) | SetBcScope(_) | SetLevels(..) | SetLevelsScope(_)
            | SetSelectionMode(_) | SetShapeFill(_) | SetLineWidth(_) | SetProtectPixels(_)
            | SetWrap(_) | SetWrapMode(_) | SetPixelPerfect(_) | SetAA(_) | SetPattern(_)
            | SetSymmetry(_) | SetOverscanView(_) | SetCleanEdge(_) | SetCleanEdgeWidth(_)
            | SetScaleCleanEdge(_) | SetScaleCleanEdgeWidth(_) | SetEyedropSource(_)
            | SetSelectColorSource(_) | SetCopySource(_) | SetEraseIntensity(_)
            | SetEraseScope(_) | EyedropCursor | Copy | MaskDraft(..) | MaskDraftMove(..)
            | CurveDraft(_) | CurveDraftCancel
            | MaskDraftCancel | SpriteDraft(..) | SpriteDraftMove(..) | SpriteDraftCancel
            | PreviewEffect(..) | CancelEffectPreview | CopyEffects(_)
            | LiveRedrawMask(..) | LiveRedrawSprite(..)
            | FillNoise(_) | Repeat | Echo(..) | EchoPin(..) | AddPaletteColor(_)
            | RemovePaletteColor(_) | EditPaletteColor(..) | DuplicatePaletteColor(_)
            | NamePaletteColor(..) | SwapPaletteColors(..) | NewPalette(_) | RenamePalette(_)
            | SetActivePalette(_) | ClearPalette | DeletePalette(_) | DuplicatePalette(_)
            | MovePalette(..) | RenamePaletteAt(..) | ClearPaletteAt(_) | SortPalette
            | SortPaletteAt(_) | Undo | Redo | UndoSteps(_) | RedoSteps(_) | ClearHistory
            | SetMemBudget(..) | Play | Pause | AdvanceClock(_) | SetSeed(_) | StepNote(_) => Op::Edit,
        }
    }

    /// The History detail (ADR 0069) of the records `a` makes: how the operation is used, as
    /// the parts `history::Record::detail` lists. Most verbs have none. `note` is the shell's
    /// `StepNote`, when `a` is a verb that takes it. Four kinds of step get theirs elsewhere: a
    /// stroke, figure or tap of the tool in hand (`detail_tool`, `Session::tool_detail`), a
    /// Move, Rotate or Scale draft at its commit (the value is the draft's), a step that
    /// changes the canvas size or the number of frames or layers (`Record::derived_detail`),
    /// and a Repeat or an Echo (`RepeatOp::history_detail`).
    fn history_detail(&self, a: &Action, note: Option<String>) -> String {
        use crate::history::detail_of;
        use Action::*;
        let k = |s: &str| format!("k:{}", s);
        let frames = |s: &FrameSet| (s.count() > 1).then(|| format!("frames:{}", s.count()));
        let layers = |s: &LayerSet| (s.count() > 1).then(|| format!("layers:{}", s.count()));
        let axis = |horizontal: bool| k(if horizontal { "h" } else { "v" });
        let opacity = |o: u8| format!("n:{}", o); // the shell shows opacity as 0 to 255
        let shown = |b: bool| k(if b { "show" } else { "hide" });
        let locked = |b: bool| k(if b { "lock" } else { "unlock" });
        let words = |s: &str| format!("text:{}", s);
        let parts: Vec<Option<String>> = match a {
            SelectAll => vec![Some(k("all"))],
            SelectNone => vec![Some(k("none"))],
            InvertSelection => vec![Some(k("invert"))],
            ExpandSelection(n, _) => vec![Some(k("expand")), Some(format!("px:{}", n))],
            ContractSelection(n, _) => vec![Some(k("contract")), Some(format!("px:{}", n))],
            SelectByAlpha(_) => vec![Some(k("layer_px"))],
            SelectColorCursor => vec![Some(k("by_color"))],
            MoveSelection(..) | MoveSelectionBegin | MoveSelectionCommit => vec![Some(k("move"))],
            NudgeLayers(dx, dy) | NudgeMove(dx, dy) => vec![Some(format!("xy:{},{}", dx, dy))],
            MaskStamp(..) => vec![
                Some(format!("c:{}", self.settings.primary.to_hex())),
                note.as_deref().filter(|n| !n.is_empty()).map(words),
            ],
            MaskKeepLive(_, _, _, color, _) => {
                vec![Some(format!("c:{}", color.to_hex())), note.as_deref().filter(|n| !n.is_empty()).map(words)]
            }
            SpriteStamp(..) | SpriteKeepLive(..) => {
                vec![note.as_deref().filter(|n| !n.is_empty()).map(words)]
            }
            CurveStamp(_) | CurveKeepLive(..) => vec![
                Some(format!("c:{}", self.settings.primary.to_hex())),
                Some(format!("px:{}", self.settings.line_width)),
            ],
            ClearLayers(s) => vec![layers(s)],
            Outline(color, _, _, width, _) => {
                vec![Some(format!("c:{}", color.to_hex())), Some(format!("px:{}", width))]
            }
            ReplaceColor(from, to, ..) => vec![Some(format!("c2:{},{}", from.to_hex(), to.to_hex()))],
            ApplyHsvShift => {
                let (h, s, v) = self.settings.hsv;
                vec![Some(format!("hsv:{},{},{}", h, s, v))]
            }
            ApplyBrightnessContrast => {
                let (b, c) = self.settings.bc;
                vec![Some(format!("bc:{},{}", b, c))]
            }
            ApplyLevels => {
                let (lo, g, hi) = self.settings.levels;
                vec![Some(format!("levels:{},{},{}", lo, g, hi))]
            }
            RotateDraftKeepLive | ScaleDraftKeepLive => vec![Some("fx:transform".into())],
            HsvKeepLive => vec![Some("fx:hsv".into())],
            BcKeepLive => vec![Some("fx:bc".into())],
            LevelsKeepLive => vec![Some("fx:levels".into())],
            GradientKeepLive => vec![Some("fx:gradient".into())],
            ShapeCommit | ShapeKeepLive if self.fx_edit_target().is_some() => vec![Some("fx:gradient".into())],
            InvertFrame => vec![Some(k("frame"))],
            InvertFrames(s) => vec![Some(k("frame")), frames(s)],
            InvertLayers(s) => vec![layers(s)],
            FlipH => vec![Some(axis(true))],
            FlipV => vec![Some(axis(false))],
            FlipFrameH => vec![Some(axis(true)), Some(k("frame"))],
            FlipFrameV => vec![Some(axis(false)), Some(k("frame"))],
            FlipCanvasH => vec![Some(axis(true)), Some(k("all_frames"))],
            FlipCanvasV => vec![Some(axis(false)), Some(k("all_frames"))],
            FlipFramesH(s) => vec![Some(axis(true)), Some(k("frame")), frames(s)],
            FlipFramesV(s) => vec![Some(axis(false)), Some(k("frame")), frames(s)],
            FlipLayersH(s) => vec![Some(axis(true)), layers(s)],
            FlipLayersV(s) => vec![Some(axis(false)), layers(s)],
            Rotate(q) => vec![Some(format!("deg:{}", (*q as u32 % 4) * 90)), Some(k("all_frames"))],
            RotateLayer(q) | RotateFrame(q) => vec![Some(format!("deg:{}", (*q as u32 % 4) * 90))],
            RotateFrames(s, q) => vec![Some(format!("deg:{}", (*q as u32 % 4) * 90)), frames(s)],
            RotateLayers(s, q) => vec![Some(format!("deg:{}", (*q as u32 % 4) * 90)), layers(s)],
            ScaleLayer(x, y) | ScaleFrame(x, y) => vec![Some(format!("scale:{},{}", x, y))],
            RemoveLayers(s) | DuplicateLayers(s) => vec![layers(s)],
            MergeDown(_) => vec![Some(k("down"))],
            MergeLayers(s) => vec![layers(s)],
            FlattenFrames(s) => vec![Some(k("flatten")), frames(s)],
            MergeVisible(s) => vec![Some(k("visible")), frames(s)],
            AddEffect(_, kind) => vec![Some(k("add")), Some(format!("fx:{}", kind.name()))],
            SetEffect(_, _, kind) => vec![Some(format!("fx:{}", kind.name()))],
            RemoveEffect(..) => vec![Some(k("remove"))],
            SetEffectOn(_, _, on) => vec![Some(shown(*on))],
            PasteEffects(s) => vec![Some(k("paste")), layers(s)],
            ClearEffects(s) => vec![Some(k("clear")), layers(s)],
            ReverseLayers(s) => vec![Some(k("reverse")), layers(s)],
            ShiftLayers(s, _) => vec![layers(s)],
            SetLayerOpacity(_, o) => vec![Some(k("opacity")), Some(opacity(*o))],
            SetLayersOpacity(s, o) => vec![Some(k("opacity")), Some(opacity(*o)), layers(s)],
            SetLayerVisible(_, b) => vec![Some(shown(*b))],
            SetLayersVisible(s, b) => vec![Some(shown(*b)), layers(s)],
            SetLayersVisibleNamed(s, b, _) => vec![Some(shown(*b)), frames(s)],
            SetLayerLocked(_, b) => vec![Some(locked(*b))],
            SetLayersLocked(s, b) => vec![Some(locked(*b)), layers(s)],
            SetLayersLockedNamed(s, b, _) => vec![Some(locked(*b)), frames(s)],
            SetLayerBlend(_, m) => vec![Some(format!("blend:{}", m.name()))],
            SetLayersBlend(s, m) => vec![Some(format!("blend:{}", m.name())), layers(s)],
            RenameLayer(_, name) => vec![Some(k("rename")), Some(words(name))],
            RenameLayers(s, name) => vec![Some(k("rename")), Some(words(name)), layers(s)],
            ResetLayers(s) => vec![Some(k("reset")), layers(s)],
            CopyLayerToFrames(s, _) => vec![frames(s)],
            CopyLayersToFrames(l, s, _) => vec![layers(l), frames(s)],
            ReverseFrames(s) => vec![Some(k("reverse")), frames(s)],
            ShiftFrames(s, _) => vec![frames(s)],
            SetFrameDuration(_, ms) => vec![Some(format!("ms:{}", ms))],
            SetAllDurations(ms) => vec![Some(format!("ms:{}", ms)), Some(k("all_frames"))],
            SetFrameDurations(s, ms) => vec![Some(format!("ms:{}", ms)), frames(s)],
            SetFrameDurationsUs(s, _) => vec![frames(s)],
            SetFramesHidden(s, hide) => vec![Some(shown(!*hide)), frames(s)],
            ScaleFrameDurations(s, permille) => vec![Some(format!("pct:{}", permille.saturating_add(5) / 10)), frames(s)],
            _ => vec![],
        };
        detail_of(&parts.into_iter().flatten().collect::<Vec<_>>())
    }

    pub fn exec(&mut self, a: Action) {
        use Action::*;
        // Any action may change frame count/durations (undo/redo included) — dirty the
        // playback timeline cache, except for the per-vsync AdvanceClock chatter it serves.
        // Over-invalidation is safe: the rebuild is one O(frames) pass. [battery F15]
        if !matches!(a, AdvanceClock(_)) {
            self.play_cache_dirty = true;
        }
        // A pending Effect preview is display-only and belongs to the sheet that made it: any
        // other verb drops it (ADR 0064). Playback chatter is not "another verb".
        if !matches!(a, PreviewEffect(..) | AdvanceClock(_) | Play | Pause) {
            self.effect_preview = None;
        }
        let storage_before = self.doc.storage();
        self.op = self.history_op(&a); // names the history records this verb makes (ADR 0063)
        // The shell's note is for the next Text or Emoji step and for no other.
        let note = match a {
            MaskStamp(..) | MaskKeepLive(..) | SpriteStamp(..) | SpriteKeepLive(..) => self.note.take(),
            _ => None,
        };
        self.detail = self.history_detail(&a, note); // and says how it is used (ADR 0069)
        // A verb that acts as a tool takes its detail from the tool's settings, read when a
        // record is made or an edit begins: nothing is formatted per pointer move.
        self.detail_tool = match a {
            PointerDown(..) | PointerMove(..) | PointerUp | Tap(..) | Stroke(_) | ShapeSet(..)
            | SetShapeRotation(_) | SetTriangleTip(_) | ShapeCommit | ShapeKeepLive | SetCursor(..)
            | MoveCursor(..) | CursorPenDown | CursorPenUp | CursorStrokeBegin | CursorStrokeEnd
            | PlotCursor => Some(self.tool),
            AirbrushCursor => Some(match self.tool {
                t @ (ToolKind::AirbrushSoft | ToolKind::AirbrushMist) => t,
                _ => ToolKind::Airbrush,
            }),
            FillCursor | FillSelection => Some(ToolKind::Bucket),
            BlurLayer => Some(ToolKind::Blur),
            _ => None,
        };
        match a {
            NewDocument(w, h) => {
                let Some(size) = self.canvas_size_ok("NewDocument", w, h) else { return };
                // A replayed Journal can contain NewDocument mid-stream; checkpoints taken
                // before it must survive so backward scrubs restore across the reset. Carry
                // the store across the whole-session replacement. [replay]
                let cps = std::mem::take(&mut self.checkpoints);
                *self = Session::new(size.w, size.h);
                self.checkpoints = cps;
            }
            AddFrame => self.add_frame(),
            AddFrameAt(i) => self.add_frame_at(i),
            DuplicateFrame(i) => self.duplicate_frame(i),
            RemoveFrame(i) => self.remove_frame(i),
            ReorderFrame(f, t) => self.reorder_frame(f, t),
            SetActiveFrame(i) => self.set_active_frame(i),
            SetFrameDuration(i, ms) => self.set_frame_duration(i, ms_to_us(ms)),
            SetAllDurations(ms) => self.set_all_durations(ms_to_us(ms)),
            SetLoopMode(m) => self.set_loop_mode(m),
            AddLayer => self.add_layer(),
            AddLayerAt(i) => self.add_layer_at(i),
            RemoveLayer(i) => self.remove_layer(i),
            DuplicateLayer(i) => self.duplicate_layer(i),
            MergeDown(i) => self.merge_down(i),
            ReorderLayer(f, t) => self.reorder_layer(f, t),
            SetActiveLayer(i) => self.set_active_layer(i),
            SetActiveLayers(v) => self.set_active_layers(&v),
            SetMoveGroup(v) => self.set_move_group(&v),
            NudgeLayers(dx, dy) => self.nudge_layers(dx, dy),
            NudgeMove(dx, dy) => self.nudge_move(dx, dy),
            SetLayerOpacity(i, o) => self.set_layer_opacity(i, o),
            SetLayerOpacityPreview(i, o) => self.set_layer_opacity_preview(i, o),
            SetLayerVisible(i, v) => self.set_layer_visible(i, v),
            SetLayerLocked(i, v) => self.set_layer_locked(i, v),
            SetLayerBlend(i, b) => self.set_layer_blend(i, b),
            PreviewLayerBlend(i, b) => self.preview_layer_blend(i, b),
            RenameLayer(i, name) => self.rename_layer(i, name),
            DuplicateLayerToFrames(t) => self.duplicate_layer_to_frames(&t),
            RemoveFrames(s) => self.remove_frames(&s),
            DuplicateFrames(s) => self.duplicate_frames(&s),
            RepeatFramesAfter(s) => self.repeat_frames_after(&s),
            InsertBlankFrames(s, after) => self.insert_blank_frames(&s, after),
            ShiftFrames(s, d) => self.shift_frames(&s, d),
            ReverseFrames(s) => self.reverse_frames(&s),
            SetFrameDurations(s, ms) => self.set_frame_durations(&s, ms_to_us(ms)),
            SetFrameDurationsUs(s, us) => self.set_frame_durations_us(&s, &us),
            SetFramesHidden(s, hide) => self.set_frames_hidden(&s, hide),
            ScaleFrameDurations(s, p) => self.scale_frame_durations(&s, p),
            FlipFramesH(s) => self.flip_frames(&s, true),
            FlipFramesV(s) => self.flip_frames(&s, false),
            RotateFrames(s, q) => self.rotate_frames(&s, q),
            InvertFrames(s) => self.map_frames(&s, crate::color::invert),
            CopyLayerToFrames(s, bottom) => self.copy_layer_to_frames(&s, bottom),
            RemoveLayersNamed(s, name) => self.remove_layers_named(&s, &name),
            FlattenFrames(s) => self.flatten_frames(&s),
            MergeVisible(s) => self.merge_visible(&s),
            RemoveLayers(s) => self.remove_layers(&s),
            DuplicateLayers(s) => self.duplicate_layers(&s),
            MergeLayers(s) => self.merge_layers(&s),
            ShiftLayers(s, d) => self.shift_layers(&s, d),
            ReverseLayers(s) => self.reverse_layers(&s),
            InsertBlankLayers(s, above) => self.insert_blank_layers(&s, above),
            SetLayersVisible(s, v) => self.set_layers_visible(&s, v),
            SetLayersLocked(s, v) => self.set_layers_locked(&s, v),
            SetLayersOpacity(s, o) => self.set_layers_opacity(&s, o),
            SetLayersBlend(s, b) => self.set_layers_blend(&s, b),
            ResetLayers(s) => self.reset_layers(&s),
            RenameLayers(s, name) => self.rename_layers(&s, &name),
            FlipLayersH(s) => self.flip_layers(&s, true),
            FlipLayersV(s) => self.flip_layers(&s, false),
            RotateLayers(s, q) => self.rotate_layers(&s, q),
            InvertLayers(s) => self.map_layers(&s, crate::color::invert),
            ClearLayers(s) => self.clear_layers(&s),
            CopyLayersToFrames(s, f, bottom) => self.copy_layers_to_frames(&s, &f, bottom),
            SetLayersVisibleNamed(s, v, name) => self.set_layers_visible_named(&s, v, &name),
            SetLayersLockedNamed(s, v, name) => self.set_layers_locked_named(&s, v, &name),
            SelectTool(t) => self.tool = t,
            SetPrimaryColor(c) => self.settings.primary = c,
            SetSecondaryColor(c) => self.settings.secondary = c,
            SetBrushSize(s) => self.settings.brush_size = s.max(1),
            SetBrushShape(s) => self.settings.brush_shape = s,
            SetIntensity(i) => self.settings.intensity = i,
            // Fossilized by replay (the ADR 0006 doctrine): Spacing was removed with the
            // single-coat stroke model (ADR 0007), but journals recorded before it contain
            // `SetSpacing(...)` lines — the verb must parse forever and do nothing.
            SetSpacing(_) => {}
            SetThreshold(t) => self.settings.threshold = t,
            SetAlphaCutoff(t) => self.settings.alpha_cutoff = t,
            SelectByAlpha(m) => self.select_by_alpha(m),
            SetContiguous(b) => self.settings.contiguous = b,
            SetDiagonal(b) => self.settings.diagonal = b,
            SetFillAllLayers(b) => self.settings.fill_all_layers = b,
            SetGradientType(k) => self.settings.gradient.kind = k,
            SetGradientStops(s) => self.settings.gradient.stops = s,
            SetGradientSmoothstep(b) => self.settings.gradient.smoothstep = b,
            SetGradientDither(n) => self.settings.gradient.dither = n,
            SetHsvShift(dh, ds, dv) => self.settings.hsv = (dh, ds, dv),
            SetHsvScope(frame) => self.settings.hsv_frame = frame,
            SetBrightnessContrast(db, cf) => self.settings.bc = (db, cf),
            SetBcScope(frame) => self.settings.bc_frame = frame,
            SetLevels(lo, g, hi) => self.settings.levels = (lo, g, hi),
            SetLevelsScope(frame) => self.settings.levels_frame = frame,
            SetSelectionMode(m) => self.selection_mode = m,
            SetShapeFill(b) => self.settings.shape_fill = b,
            SetLineWidth(w) => self.settings.line_width = w.max(1),
            // Retired from the editor UI (ADR 0023) but still honored: journals replay it.
            SetProtectPixels(b) => self.settings.protect_pixels = b,
            SetWrap(b) => self.settings.wrap = b,
            SetWrapMode(w) => {
                self.settings.edge_wrap = w;
                self.settings.wrap = false;
            }
            SetPixelPerfect(b) => self.settings.pixel_perfect = b,
            SetAA(b) => self.settings.aa = b,
            SetPattern(p) => self.settings.pattern = p,
            SetSymmetry(s) => self.settings.symmetry = s,
            ReplaceColor(from, to, scope, tol) => self.replace_color(from, to, scope, tol),
            Palettize(index, scope, dither) => self.palettize(index, scope, dither),
            Outline(color, inside, square, width, all_layers) => self.outline(color, inside, square, width, all_layers),
            SetOverscanView(b) => self.settings.overscan_view = b,
            SetEyedropSource(b) => self.settings.eyedrop_layer = b,
            SetSelectColorSource(b) => self.settings.select_color_layer = b,
            SetCopySource(b) => self.settings.copy_layer = b,
            SetEraseIntensity(i) => self.settings.erase_intensity = i.max(1),
            SetEraseScope(b) => self.settings.erase_frame = b,
            SetStrokeDraft(b) => self.set_stroke_draft(b),
            StrokeDraftCommit => self.stroke_draft_commit(),
            StrokeDraftCancel => self.stroke_draft_cancel(),
            StrokeDraftUndo => self.stroke_draft_undo(),
            SetCleanEdge(b) => self.set_clean_edge(b),
            SetCleanEdgeWidth(w) => self.set_clean_edge_width(w),
            SetScaleCleanEdge(b) => self.set_scale_clean_edge(b),
            SetScaleCleanEdgeWidth(w) => self.set_scale_clean_edge_width(w),
            PointerDown(x, y) => self.pointer_down(x, y),
            PointerMove(x, y) => self.pointer_move(x, y),
            PointerUp => self.pointer_up(),
            CancelStroke => self.cancel_stroke(),
            ShapeSet(ax, ay, bx, by) => self.shape_set(ax, ay, bx, by),
            SetShapeRotation(m) => self.set_shape_rotation(m),
            SetTriangleTip(t) => self.set_triangle_tip(t),
            ShapeCommit => self.shape_commit(),
            ShapeCancel => self.shape_cancel(),
            Tap(x, y) => self.tap(x, y),
            Stroke(pts) => self.stroke_path(&pts),
            SetCursor(x, y) => self.set_cursor(x, y),
            MoveCursor(dx, dy) => self.move_cursor(dx, dy),
            CursorPenDown => self.cursor_pen_down(),
            CursorPenUp => self.cursor_pen_up(),
            CursorStrokeBegin => self.cursor_stroke_begin(),
            CursorStrokeEnd => self.cursor_stroke_end(),
            PlotCursor => self.plot_cursor(),
            AirbrushCursor => self.airbrush_cursor(),
            EyedropCursor => self.eyedrop_cursor(),
            SelectColorCursor => self.select_color_cursor(),
            FillCursor => self.fill_cursor(),
            SelectAll => self.select_all(),
            SelectNone => self.select_none(),
            InvertSelection => self.invert_selection(),
            ExpandSelection(n, shape) => self.expand_selection(n, shape),
            ContractSelection(n, shape) => self.contract_selection(n, shape),
            MoveSelection(dx, dy) => self.move_selection(dx, dy),
            MoveSelectionBegin => self.move_selection_begin(),
            MoveSelectionCommit => self.move_selection_commit(),
            Copy => self.copy(),
            Cut => self.cut(),
            Paste => self.paste(),
            PasteToFrame(i) => self.paste_to_frame(i),
            PasteDraft => self.paste_begin(),
            PasteMove(dx, dy) => self.paste_move(dx, dy),
            PasteCommit => self.paste_commit(),
            PasteCancel => self.paste_cancel(),
            MaskDraft(x, y, mask) => self.mask_draft_set(x, y, mask),
            MaskDraftMove(dx, dy) => self.mask_draft_move(dx, dy),
            MaskDraftCancel => self.mask_draft_cancel(),
            MaskStamp(x, y, mask) => self.mask_stamp(x, y, mask),
            SpriteDraft(x, y, scale, sprite) => self.sprite_draft_set(x, y, scale, sprite),
            SpriteDraftMove(dx, dy) => self.sprite_draft_move(dx, dy),
            SpriteDraftCancel => self.sprite_draft_cancel(),
            SpriteStamp(x, y, scale, sprite) => self.sprite_stamp(x, y, scale, sprite),
            CurveDraft(c) => self.curve_draft_set(c),
            CurveDraftCancel => self.curve_draft_cancel(),
            CurveStamp(c) => self.curve_stamp(c),
            CurveKeepLive(nodes, c) => self.curve_keep_live(nodes, c),
            MoveDraftBegin => self.move_draft_begin(),
            MoveDraftBeginFrame => self.move_draft_begin_frame(),
            MoveDraftMove(dx, dy) => self.move_draft_move(dx, dy),
            MoveDraftCommit => self.move_draft_commit(),
            MoveDraftCancel => self.move_draft_cancel(),
            FillSelection => self.fill_selection(),
            BlurLayer => self.blur_layer(),
            FillNoise(seed) => self.fill_noise(seed),
            ClearSelection => self.clear_selection_pixels(),
            ApplyHsvShift => self.apply_hsv_shift(),
            ApplyBrightnessContrast => self.apply_brightness_contrast(),
            ApplyLevels => self.apply_levels(),
            FlipH => self.flip_horizontal(),
            FlipV => self.flip_vertical(),
            FlipFrameH => self.flip_frame(true),
            FlipFrameV => self.flip_frame(false),
            FlipCanvasH => self.flip_document(true),
            FlipCanvasV => self.flip_document(false),
            Invert => {
                self.map_active(crate::color::invert);
                self.arm_repeat(super::RepeatOp::Invert { frame: false });
            }
            InvertFrame => {
                self.map_frame(crate::color::invert);
                self.arm_repeat(super::RepeatOp::Invert { frame: true });
            }
            Rotate(q) => self.rotate(q),
            RotateLayer(q) => self.rotate_layer(q),
            RotateFrame(q) => self.rotate_frame(q),
            RotateDraftBegin => self.rotate_draft_begin(),
            RotateDraftBeginFrame => self.rotate_draft_begin_frame(),
            RotateDraftSetAngle(m) => self.rotate_draft_set_angle(m),
            RotateDraftMove(dx, dy) => self.rotate_draft_move(dx, dy),
            RotateDraftCommit => self.rotate_draft_commit(),
            RotateDraftCancel => self.rotate_draft_cancel(),
            ScaleLayer(sx, sy) => self.scale_layer(sx, sy),
            ScaleFrame(sx, sy) => self.scale_frame(sx, sy),
            ScaleDraftBegin => self.scale_draft_begin(),
            ScaleDraftBeginFrame => self.scale_draft_begin_frame(),
            ScaleDraftSet(sx, sy) => self.scale_draft_set(sx, sy),
            ScaleDraftMove(dx, dy) => self.scale_draft_move(dx, dy),
            ScaleDraftCommit => self.scale_draft_commit(),
            ScaleDraftCancel => self.scale_draft_cancel(),
            ResizeCanvas(w, h, ax, ay) => self.resize_canvas(w, h, ax, ay),
            CropToSelection => self.crop_to_selection(),
            CropCanvas(x, y, w, h) => self.crop_canvas(x, y, w, h),
            ScaleImage(w, h, clean) => self.scale_image(w, h, clean),
            AddPaletteColor(c) => self.add_palette_color(c),
            RemovePaletteColor(i) => self.remove_palette_color(i),
            EditPaletteColor(i, c) => self.set_palette_color(i, c),
            DuplicatePaletteColor(i) => self.duplicate_palette_color(i),
            NamePaletteColor(i, name) => self.name_palette_color(i, &name),
            SwapPaletteColors(i, j) => self.swap_palette_colors(i, j),
            NewPalette(name) => self.new_palette(name),
            RenamePalette(name) => self.rename_palette(name),
            SetActivePalette(i) => self.set_active_palette(i),
            ClearPalette => self.clear_palette(),
            DeletePalette(i) => self.delete_palette(i),
            DuplicatePalette(i) => self.duplicate_palette(i),
            MovePalette(from, to) => self.move_palette(from, to),
            RenamePaletteAt(i, name) => self.rename_palette_at(i, name),
            ClearPaletteAt(i) => self.clear_palette_at(i),
            SortPalette => self.sort_palette(),
            SortPaletteAt(i) => self.sort_palette_at(i),
            Undo => {
                // An open stroke settles (commits) first, so Undo pops the just-drawn pixels
                // instead of churning absolute snapshots under untracked ones. [fuzz FZ-1]
                self.settle_open_edits();
                self.doc.undo();
                self.mem_recalibrate();
                // No Move-group repair needed: it is held by layer id (ADR 0013), so a layer
                // stack that undo shrank simply stops resolving the ids it no longer has.
            }
            Redo => {
                // Settling mid-stroke pushes a record, which clears the redo stack — standard
                // editor semantics: new drawing kills the redoable branch. [fuzz FZ-1]
                self.settle_open_edits();
                self.doc.redo();
                self.mem_recalibrate();
            }
            StepNote(words) => self.note = Some(words),
            UndoSteps(n) => {
                self.settle_open_edits(); // as Undo
                for _ in 0..n {
                    if !self.doc.undo() {
                        break;
                    }
                }
                self.mem_recalibrate(); // once for the whole jump, not per step
            }
            RedoSteps(n) => {
                self.settle_open_edits(); // as Redo
                for _ in 0..n {
                    if !self.doc.redo() {
                        break;
                    }
                }
                self.mem_recalibrate();
            }
            Repeat => self.repeat(),
            Echo(slot, frame, span) => self.echo(slot, frame, span),
            EchoPin(slot, pinned) => self.echo_pin(slot, pinned),
            AddEffect(l, k) => self.add_effect(l, k),
            SetEffect(l, i, k) => self.set_effect(l, i, k),
            PreviewEffect(l, i, k) => self.preview_effect(l, i, k),
            CancelEffectPreview => self.cancel_effect_preview(),
            RemoveEffect(l, i) => self.remove_effect(l, i),
            MoveEffect(l, from, to) => self.move_effect(l, from, to),
            SetEffectOn(l, i, on) => self.set_effect_on(l, i, on),
            ApplyEffects(l) => self.apply_effects(l),
            CopyEffects(l) => self.copy_effects(l),
            PasteEffects(s) => self.paste_effects(&s),
            ClearEffects(s) => self.clear_effects(&s),
            ShapeKeepLive => self.shape_keep_live(),
            LiveEdit => self.live_edit_begin(),
            LiveEditEnd => self.live_edit_end(),
            EffectEdit(l, i) => self.effect_edit_begin(l, i),
            RasterizeLayer(l) => self.rasterize_layer(l),
            RotateDraftKeepLive => self.rotate_draft_keep_live(),
            ScaleDraftKeepLive => self.scale_draft_keep_live(),
            HsvKeepLive => self.hsv_keep_live(),
            BcKeepLive => self.bc_keep_live(),
            LevelsKeepLive => self.levels_keep_live(),
            GradientKeepLive => self.gradient_keep_live(),
            MaskKeepLive(x, y, mask, color, data) => self.mask_keep_live(x, y, mask, color, data),
            SpriteKeepLive(x, y, scale, sprite, data) => self.sprite_keep_live(x, y, scale, sprite, data),
            LiveRedrawMask(f, l, mask, color) => self.live_redraw_mask(f, l, mask, color),
            LiveRedrawSprite(f, l, scale, sprite) => self.live_redraw_sprite(f, l, scale, sprite),
            ClearHistory => self.doc.history = crate::history::History::new(),
            SetMemBudget(soft, hard) => self.set_mem_budgets(soft as usize, hard as usize),
            Play => self.play(),
            Pause => self.pause(),
            AdvanceClock(ms) => self.advance_clock_ms(ms),
            SetSeed(n) => self.set_seed(n),
        }
        // Any verb that changed the storage geometry (crop, resize, an Undo/Redo across one)
        // cancels the open transform drafts: their snapshots — the selection mask, anchors and
        // positions in storage coordinates — belong to the old geometry. [fuzz FZ-7]
        if self.doc.storage() != storage_before {
            self.cancel_transform_drafts();
        }
        // An idle Stroke Draft follows the live color and dies with its context (ADR 0046).
        self.stroke_draft_sync();
        self.blur_sync(); // a live Blur coat follows its layer and the Intensity (ADR 0047)
        // Whatever the verb did (paint, undo, a structural change), every layer's cached look
        // is brought up to date before anyone composites (ADR 0064). The cache validates itself,
        // so this is for speed; correctness never depends on it.
        self.sync_palettize(); // Palettize effects follow their palette (ADR 0064)
        // The looks changed what the document holds: the budget counter is read again, unless
        // a stroke is under way (its commit reads it). Here nothing can be rolled back, so a
        // refresh that stopped at the budget just leaves those looks to be computed when read.
        if self.refresh_looks() && self.stroke.is_none() {
            self.mem_recalibrate();
        }
        self.look_overflow = false;
    }
}

/// Extract every signed integer embedded in `s` (handles `[(x,y),(x,y)]` and `x,y,...`).
fn extract_ints(s: &str) -> Vec<i32> {
    let mut out = Vec::new();
    let mut cur = String::new();
    for ch in s.chars() {
        if ch.is_ascii_digit() || (ch == '-' && cur.is_empty()) {
            cur.push(ch);
        } else if !cur.is_empty() {
            if let Ok(v) = cur.parse() {
                out.push(v);
            }
            cur.clear();
        }
    }
    if let Ok(v) = cur.parse() {
        out.push(v);
    }
    out
}

fn ms_to_us(ms: f32) -> u32 {
    (ms * 1000.0).round().clamp(0.0, u32::MAX as f32) as u32
}

fn parse_tool(s: &str) -> Result<ToolKind, String> {
    use ToolKind::*;
    Ok(match s {
        "Pencil" => Pencil,
        // Legacy alias: "Precision" used to be a standalone tool; it is now a per-tool mode
        // (driven entirely from the shell). Old recorded scripts still parse → plain Pencil.
        "PrecisionPencil" => Pencil,
        "Brush" => Brush,
        "Airbrush" => Airbrush,
        "AirbrushSoft" => AirbrushSoft,
        "AirbrushMist" => AirbrushMist,
        "Eraser" => Eraser,
        "Bucket" => Bucket,
        "Gradient" => Gradient,
        "Dodge" => Dodge,
        "Burn" => Burn,
        "Blur" => Blur,
        "Move" => Move,
        // Legacy alias: MoveLayer merged into Move (Move now moves the layer when nothing is selected).
        "MoveLayer" => Move,
        "Eyedropper" => Eyedropper,
        "Line" => Line,
        "Rectangle" => Rectangle,
        "Ellipse" => Ellipse,
        "Triangle" => Triangle,
        "SelectRect" => SelectRect,
        "SelectEllipse" => SelectEllipse,
        "SelectCircle" => SelectCircle,
        "SelectPoly" => SelectPoly,
        "SelectFree" => SelectFree,
        "SelectByColor" => SelectByColor,
        "SelectLayer" => SelectLayer,
        "HsvShift" => HsvShift,
        "BrightnessContrast" => BrightnessContrast,
        "Levels" => Levels,
        "CopyPaste" => CopyPaste,
        other => return Err(format!("unknown tool '{}'", other)),
    })
}

fn parse_stops(inner: &str) -> Result<Vec<Stop>, String> {
    let inner = inner.trim().trim_start_matches('[').trim_end_matches(']');
    let mut stops = Vec::new();
    for tok in inner.split(',') {
        let tok = tok.trim();
        if tok.is_empty() {
            continue;
        }
        let (c, t) = tok.split_once('@').ok_or(format!("stop '{}' missing @t", tok))?;
        let color = Rgba8::from_hex(c.trim()).ok_or(format!("bad stop color '{}'", c))?;
        let t = t.trim().parse::<f32>().map_err(|_| format!("bad stop t '{}'", t))?;
        if !t.is_finite() {
            return Err(format!("non-finite stop t '{}'", t)); // reject NaN/inf at the boundary [F-1]
        }
        stops.push(Stop::new(color, t));
    }
    if stops.len() < 2 {
        return Err("need >= 2 gradient stops".into());
    }
    Ok(stops)
}

/// Third `ResizeCanvas` argument → anchor cell (x, y), each 0 = left/top, 1 = center,
/// 2 = right/bottom. Accepts the 9 direction names (case-insensitive, dashes ignored) plus the
/// legacy booleans `true`/`1` = Center and `false`/`0` = TopLeft. Unknown strings fall back to
/// Center (the historical default), keeping the parser lenient.
fn resize_anchor(s: &str) -> (u8, u8) {
    match s.to_ascii_lowercase().replace('-', "").as_str() {
        "topleft" | "false" | "0" => (0, 0),
        "top" => (1, 0),
        "topright" => (2, 0),
        "left" => (0, 1),
        "right" => (2, 1),
        "bottomleft" => (0, 2),
        "bottom" => (1, 2),
        "bottomright" => (2, 2),
        _ => (1, 1), // "center" | "center" | "true" | "1" | unknown
    }
}

fn parse_line(line: &str) -> Result<Action, String> {
    use Action::*;
    let open = line.find('(').ok_or("expected '('")?;
    let close = line.rfind(')').ok_or("expected ')'")?;
    if close < open {
        return Err("')' before '('".into()); // e.g. ")(" — avoids a backwards-range slice panic [F-4]
    }
    let name = line[..open].trim();
    let inner = line[open + 1..close].trim();

    if name == "SetGradientStops" {
        return parse_stops(inner).map(SetGradientStops);
    }

    let args: Vec<&str> = if inner.is_empty() {
        Vec::new()
    } else {
        inner.split(',').map(|s| s.trim()).collect()
    };
    let i32a = |k: usize| -> Result<i32, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad int {}", k))
    };
    let usza = |k: usize| -> Result<usize, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad uint {}", k))
    };
    let u16a = |k: usize| -> Result<u16, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad u16 {}", k))
    };
    let u8a = |k: usize| -> Result<u8, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad u8 {}", k))
    };
    let u64a = |k: usize| -> Result<u64, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad u64 {}", k))
    };
    let u32a = |k: usize| -> Result<u32, String> {
        args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad u32 {}", k))
    };
    // A 1-bit mask (ADR 0039): three arguments from `k` — w, h, hexbits.
    let maska = |k: usize| -> Result<BitMask, String> {
        BitMask::parse(u32a(k)?, u32a(k + 1)?, args.get(k + 2).copied().ok_or("mask needs w, h, hexbits")?)
    };
    // The same mask with an optional whole-number scale at `ks` (ADR 0080), enlarged here so
    // everything past the parser sees a plain mask. A line without the argument (every journal
    // written before it existed) means scale 1.
    let maskas = |k: usize, ks: usize| -> Result<BitMask, String> {
        let m = maska(k)?;
        if args.get(ks).is_some() { m.scaled(u32a(ks)?) } else { Ok(m) }
    };
    // A color sprite (ADR 0059): three arguments from `k` (w, h, RRGGBBAA hex per pixel).
    let spritea = |k: usize| -> Result<Sprite, String> {
        Sprite::parse(u32a(k)?, u32a(k + 1)?, args.get(k + 2).copied().ok_or("sprite needs w, h, hex pixels")?)
    };
    // A frame set is one whitespace-separated argument (ADR 0031); an empty one is an error.
    let seta = |k: usize| -> Result<FrameSet, String> { FrameSet::parse(args.get(k).copied().unwrap_or("")) };
    // A layer set (ADR 0033): the same grammar over the active frame's stack, capped at 128.
    let setl = |k: usize| -> Result<LayerSet, String> { LayerSet::parse(args.get(k).copied().unwrap_or("")) };
    // Where copies land in a target frame's stack: an optional trailing `top` (the default, and
    // what every journal written before the argument existed means) or `bottom`.
    let placea = |k: usize| -> Result<bool, String> {
        match args.get(k).map(|s| s.to_ascii_lowercase()).as_deref() {
            None | Some("top") => Ok(false),
            Some("bottom") => Ok(true),
            Some(o) => Err(format!("bad placement '{}' (top, bottom)", o)),
        }
    };
    let f32a = |k: usize| -> Result<f32, String> {
        let v: f32 = args.get(k).ok_or(format!("missing arg {}", k))?.parse().map_err(|_| format!("bad f32 {}", k))?;
        if !v.is_finite() {
            return Err(format!("non-finite f32 {}", k)); // reject NaN/inf (HSV, etc.) [F-1]
        }
        Ok(v)
    };
    let boola = |k: usize| -> Result<bool, String> {
        match args.get(k).copied().unwrap_or("") {
            "true" | "1" => Ok(true),
            "false" | "0" => Ok(false),
            o => Err(format!("bad bool '{}'", o)),
        }
    };
    let color = |k: usize| -> Result<Rgba8, String> {
        Rgba8::from_hex(args.get(k).copied().unwrap_or("")).ok_or("bad color".into())
    };
    // The shell's settings for a Text or Emoji layer: lowercase hex, absent = none.
    let held_data = |k: usize| -> Result<Vec<u8>, String> { crate::live::parse_hex_bytes(args.get(k).copied().unwrap_or("")) };
    let blend = |k: usize| -> Result<BlendMode, String> {
        let s = args.get(k).copied().unwrap_or("");
        BlendMode::from_name(s).ok_or_else(|| format!("bad blend mode '{}'", s))
    };

    Ok(match name {
        "NewDocument" => NewDocument(u16a(0)?, u16a(1)?),
        "AddFrame" => AddFrame,
        "AddFrameAt" => AddFrameAt(usza(0)?),
        "DuplicateFrame" => DuplicateFrame(usza(0)?),
        "RemoveFrame" => RemoveFrame(usza(0)?),
        "ReorderFrame" => ReorderFrame(usza(0)?, usza(1)?),
        "SetActiveFrame" => SetActiveFrame(usza(0)?),
        "SetFrameDuration" => SetFrameDuration(usza(0)?, f32a(1)?),
        "SetAllDurations" => SetAllDurations(f32a(0)?),
        "SetLoopMode" => SetLoopMode(match args.first().copied().unwrap_or("") {
            "Loop" => LoopMode::Loop,
            "Once" => LoopMode::Once,
            "PingPong" => LoopMode::PingPong,
            o => return Err(format!("bad loop mode '{}'", o)),
        }),
        "AddLayer" => AddLayer,
        "AddLayerAt" => AddLayerAt(usza(0)?),
        "RemoveLayer" => RemoveLayer(usza(0)?),
        "DuplicateLayer" => DuplicateLayer(usza(0)?),
        "MergeDown" => MergeDown(usza(0)?),
        "ReorderLayer" => ReorderLayer(usza(0)?, usza(1)?),
        "SetActiveLayer" => SetActiveLayer(usza(0)?),
        "SetActiveLayers" => SetActiveLayers(extract_ints(inner).into_iter().map(|i| i.max(0) as usize).collect()),
        "SetMoveGroup" => SetMoveGroup(extract_ints(inner).into_iter().map(|i| i.max(0) as usize).collect()),
        "NudgeLayers" => NudgeLayers(i32a(0)?, i32a(1)?),
        "NudgeMove" => NudgeMove(i32a(0)?, i32a(1)?),
        "SetLayerOpacity" => SetLayerOpacity(usza(0)?, u8a(1)?),
        "SetLayerOpacityPreview" => SetLayerOpacityPreview(usza(0)?, u8a(1)?),
        "SetLayerVisible" => SetLayerVisible(usza(0)?, boola(1)?),
        "SetLayerLocked" => SetLayerLocked(usza(0)?, boola(1)?),
        "SetLayerBlend" => SetLayerBlend(usza(0)?, blend(1)?),
        "PreviewLayerBlend" => PreviewLayerBlend(usza(0)?, blend(1)?),
        "RenameLayer" => {
            // index, then the rest is the (free-text) name — split on the first comma only so
            // names may themselves contain commas.
            let (idx, rest) = inner.split_once(',').ok_or("RenameLayer needs index, name")?;
            let i = idx.trim().parse::<usize>().map_err(|_| "bad layer index".to_string())?;
            RenameLayer(i, rest.trim().to_string())
        }
        "DuplicateLayerToFrames" => {
            let mut v = Vec::new();
            for k in 0..args.len() {
                v.push(usza(k)?);
            }
            DuplicateLayerToFrames(v)
        }
        // ---- frame-set batch verbs (ADR 0031): the set is one whitespace-separated argument ----
        "RemoveFrames" => RemoveFrames(seta(0)?),
        "DuplicateFrames" => DuplicateFrames(seta(0)?),
        "RepeatFramesAfter" => RepeatFramesAfter(seta(0)?),
        "InsertBlankFrames" => InsertBlankFrames(
            seta(0)?,
            match args.get(1).map(|s| s.to_ascii_lowercase()).as_deref() {
                None | Some("after") => true,
                Some("before") => false,
                Some(o) => return Err(format!("bad side '{}' (before, after)", o)),
            },
        ),
        "ShiftFrames" => ShiftFrames(seta(0)?, i32a(1)?),
        "ReverseFrames" => ReverseFrames(seta(0)?),
        "SetFrameDurations" => SetFrameDurations(seta(0)?, f32a(1)?),
        "SetFrameDurationsUs" => {
            // set, then one whole-microsecond duration per member, in ascending frame order.
            let set = seta(0)?;
            let mut us = Vec::with_capacity(set.indices().len());
            for tok in args.get(1).copied().unwrap_or("").split_whitespace() {
                us.push(tok.parse::<u32>().map_err(|_| format!("bad duration '{}'", tok))?);
                if us.len() > set.indices().len() {
                    break;
                }
            }
            if us.len() != set.indices().len() {
                return Err(format!("SetFrameDurationsUs needs {} durations", set.indices().len()));
            }
            SetFrameDurationsUs(set, us)
        }
        "ScaleFrameDurations" => ScaleFrameDurations(seta(0)?, u32a(1)?),
        "SetFramesHidden" => SetFramesHidden(seta(0)?, boola(1)?),
        "FlipFramesH" => FlipFramesH(seta(0)?),
        "FlipFramesV" => FlipFramesV(seta(0)?),
        "RotateFrames" => RotateFrames(seta(0)?, u8a(1)?),
        "InvertFrames" => InvertFrames(seta(0)?),
        "CopyLayerToFrames" => CopyLayerToFrames(seta(0)?, placea(1)?),
        "FlattenFrames" => FlattenFrames(seta(0)?),
        "AddEffect" => AddEffect(usza(0)?, EffectKind::parse(args.get(1..).unwrap_or(&[]))?),
        "SetEffect" => SetEffect(usza(0)?, usza(1)?, EffectKind::parse(args.get(2..).unwrap_or(&[]))?),
        "PreviewEffect" => PreviewEffect(usza(0)?, usza(1)?, EffectKind::parse(args.get(2..).unwrap_or(&[]))?),
        "CancelEffectPreview" => CancelEffectPreview,
        "RemoveEffect" => RemoveEffect(usza(0)?, usza(1)?),
        "MoveEffect" => MoveEffect(usza(0)?, usza(1)?, usza(2)?),
        "SetEffectOn" => SetEffectOn(usza(0)?, usza(1)?, boola(2)?),
        "ApplyEffects" => ApplyEffects(usza(0)?),
        "CopyEffects" => CopyEffects(usza(0)?),
        "PasteEffects" => PasteEffects(setl(0)?),
        "ClearEffects" => ClearEffects(setl(0)?),
        "ShapeKeepLive" => ShapeKeepLive,
        "LiveEdit" => LiveEdit,
        "LiveEditEnd" => LiveEditEnd,
        "EffectEdit" => EffectEdit(usza(0)?, usza(1)?),
        "RasterizeLayer" => RasterizeLayer(usza(0)?),
        "RotateDraftKeepLive" => RotateDraftKeepLive,
        "ScaleDraftKeepLive" => ScaleDraftKeepLive,
        "HsvKeepLive" => HsvKeepLive,
        "BcKeepLive" => BcKeepLive,
        "LevelsKeepLive" => LevelsKeepLive,
        "GradientKeepLive" => GradientKeepLive,
        "MaskKeepLive" => MaskKeepLive(i32a(0)?, i32a(1)?, maskas(2, 7)?, color(5)?, held_data(6)?),
        "SpriteKeepLive" => SpriteKeepLive(i32a(0)?, i32a(1)?, parse_scale(u32a(2)?)?, spritea(3)?, held_data(6)?),
        "LiveRedrawMask" => LiveRedrawMask(usza(0)?, usza(1)?, maskas(2, 6)?, color(5)?),
        "LiveRedrawSprite" => LiveRedrawSprite(usza(0)?, usza(1)?, parse_scale(u32a(2)?)?, spritea(3)?),
        "MergeVisible" => MergeVisible(seta(0)?),
        "RemoveLayersNamed" => {
            // set, then the rest is the (free-text) name — the RenameLayer rule, commas allowed.
            let (set, rest) = inner.split_once(',').ok_or("RemoveLayersNamed needs set, name")?;
            RemoveLayersNamed(FrameSet::parse(set)?, rest.trim().to_string())
        }
        "SetLayersVisibleNamed" | "SetLayersLockedNamed" => {
            let (set, rest) = inner.split_once(',').ok_or("needs set, flag, name")?;
            let (flag, rest) = rest.split_once(',').ok_or("needs set, flag, name")?;
            let v = match flag.trim() {
                "true" | "1" => true,
                "false" | "0" => false,
                o => return Err(format!("bad bool '{}'", o)),
            };
            let set = FrameSet::parse(set)?;
            let layer_name = rest.trim().to_string();
            if name == "SetLayersVisibleNamed" {
                SetLayersVisibleNamed(set, v, layer_name)
            } else {
                SetLayersLockedNamed(set, v, layer_name)
            }
        }
        "RemoveLayers" => RemoveLayers(setl(0)?),
        "DuplicateLayers" => DuplicateLayers(setl(0)?),
        "MergeLayers" => MergeLayers(setl(0)?),
        "ShiftLayers" => ShiftLayers(setl(0)?, i32a(1)?),
        "ReverseLayers" => ReverseLayers(setl(0)?),
        "InsertBlankLayers" => InsertBlankLayers(
            setl(0)?,
            match args.get(1).map(|s| s.to_ascii_lowercase()).as_deref() {
                None | Some("above") => true,
                Some("below") => false,
                Some(o) => return Err(format!("bad side '{}' (above, below)", o)),
            },
        ),
        "SetLayersVisible" => SetLayersVisible(setl(0)?, boola(1)?),
        "SetLayersLocked" => SetLayersLocked(setl(0)?, boola(1)?),
        "SetLayersOpacity" => SetLayersOpacity(setl(0)?, u8a(1)?),
        "SetLayersBlend" => SetLayersBlend(setl(0)?, blend(1)?),
        "ResetLayers" => ResetLayers(setl(0)?),
        "RenameLayers" => {
            // set, then the rest is the (free-text) name — the RenameLayer rule, commas allowed.
            let (set, rest) = inner.split_once(',').ok_or("RenameLayers needs set, name")?;
            RenameLayers(LayerSet::parse(set)?, rest.trim().to_string())
        }
        "FlipLayersH" => FlipLayersH(setl(0)?),
        "FlipLayersV" => FlipLayersV(setl(0)?),
        "RotateLayers" => RotateLayers(setl(0)?, u8a(1)?),
        "InvertLayers" => InvertLayers(setl(0)?),
        "ClearLayers" => ClearLayers(setl(0)?),
        "CopyLayersToFrames" => CopyLayersToFrames(setl(0)?, seta(1)?, placea(2)?),
        "SelectTool" => SelectTool(parse_tool(args.first().copied().unwrap_or(""))?),
        "SetPrimaryColor" => SetPrimaryColor(color(0)?),
        "SetSecondaryColor" => SetSecondaryColor(color(0)?),
        "SetBrushSize" => SetBrushSize(u16a(0)?),
        "SetBrushShape" => SetBrushShape(match args.first().copied().unwrap_or("") {
            "Round" => BrushShape::Round,
            "Square" => BrushShape::Square,
            o => return Err(format!("bad shape '{}'", o)),
        }),
        "SetIntensity" => SetIntensity(u8a(0)?),
        "SetSpacing" => SetSpacing(u16a(0)?),
        "SetThreshold" => SetThreshold(u8a(0)?),
        "SetAlphaCutoff" => SetAlphaCutoff(u8a(0)?),
        "SelectByAlpha" => SelectByAlpha(match args.first().copied().unwrap_or("") {
            "Replace" => CombineMode::Replace,
            "Add" => CombineMode::Add,
            "Subtract" => CombineMode::Subtract,
            "Intersect" => CombineMode::Intersect,
            o => return Err(format!("bad selection mode '{}'", o)),
        }),
        "SetContiguous" => SetContiguous(boola(0)?),
        "SetDiagonal" => SetDiagonal(boola(0)?),
        "SetFillAllLayers" => SetFillAllLayers(boola(0)?),
        "SetGradientType" => {
            let a = args.first().copied().unwrap_or("");
            SetGradientType(GradientKind::parse(a).ok_or_else(|| format!("bad gradient '{}'", a))?)
        }
        "SetGradientSmoothstep" => SetGradientSmoothstep(boola(0)?),
        "SetGradientDither" => SetGradientDither(match args.first().and_then(|a| DitherKind::parse(a)) {
            Some(k) => k,
            None => {
                return Err(format!(
                    "bad gradient dither '{}' (0, 2, 4, 8, blue, halftone4|8, hlines2|4|8, vlines2|4|8, diag4|8, noise, ign)",
                    args.first().copied().unwrap_or("")
                ))
            }
        }),
        "SetHsvShift" => SetHsvShift(f32a(0)?, f32a(1)?, f32a(2)?),
        "SetHsvScope" => SetHsvScope(args.first().map(|s| s.eq_ignore_ascii_case("frame")).unwrap_or(false)),
        "SetBrightnessContrast" => SetBrightnessContrast(i32a(0)?, f32a(1)?),
        "SetBcScope" => SetBcScope(args.first().map(|s| s.eq_ignore_ascii_case("frame")).unwrap_or(false)),
        "SetLevels" => SetLevels(u8a(0)?, i32a(1)?, u8a(2)?),
        "SetLevelsScope" => SetLevelsScope(args.first().map(|s| s.eq_ignore_ascii_case("frame")).unwrap_or(false)),
        "SetSelectionMode" => SetSelectionMode(match args.first().copied().unwrap_or("") {
            "Replace" => CombineMode::Replace,
            "Add" => CombineMode::Add,
            "Subtract" => CombineMode::Subtract,
            "Intersect" => CombineMode::Intersect,
            o => return Err(format!("bad selection mode '{}'", o)),
        }),
        "SetShapeFill" => SetShapeFill(boola(0)?),
        "SetLineWidth" => SetLineWidth(u16a(0)?),
        "SetProtectPixels" => SetProtectPixels(boola(0)?),
        "SetWrap" => SetWrap(boola(0)?),
        "SetPixelPerfect" => SetPixelPerfect(boola(0)?),
        "SetAA" => SetAA(boola(0)?),
        "SetPattern" => SetPattern(match args.first().copied().map(str::trim).unwrap_or("") {
            a if a.eq_ignore_ascii_case("off") => None,
            _ => {
                let hex = args.get(2).copied().ok_or("SetPattern needs w, h, hexbits or off")?;
                Some(Pattern::parse(u8a(0)?, u8a(1)?, hex)?)
            }
        }),
        "SetWrapMode" => {
            let tok = args.first().copied().map(str::trim).unwrap_or("");
            SetWrapMode(crate::geom::EdgeWrap::from_token(tok).ok_or_else(|| format!("bad wrap mode '{}' (off, h, v, both)", tok))?)
        }
        "SetSymmetry" => {
            let mode_tok = args.first().copied().map(str::trim).unwrap_or("");
            let mode = SymMode::parse(mode_tok).ok_or_else(|| format!("bad symmetry mode '{}' (off, h, v, both)", mode_tok))?;
            // An axis is an integer (half-pixel canvas units) or `c` = centered; missing = centered.
            let axis = |k: usize| -> Result<Option<i32>, String> {
                match args.get(k).copied().map(str::trim) {
                    None | Some("") => Ok(None),
                    Some(a) if a.eq_ignore_ascii_case("c") => Ok(None),
                    Some(a) => a.parse::<i32>().map(Some).map_err(|_| format!("bad symmetry axis '{}'", a)),
                }
            };
            SetSymmetry(Symmetry { mode, ax: axis(1)?, ay: axis(2)? })
        }
        "ReplaceColor" => {
            let scope_tok = args.get(2).copied().map(str::trim).unwrap_or("layer");
            let scope = ReplaceScope::parse(scope_tok)
                .ok_or_else(|| format!("bad replace scope '{}' (layer, frame, all)", scope_tok))?;
            let tol = if args.len() > 3 { u8a(3)? } else { 0 };
            ReplaceColor(color(0)?, color(1)?, scope, tol)
        }
        "Palettize" => {
            let scope_tok = args.get(1).copied().map(str::trim).unwrap_or("layer");
            let scope = ReplaceScope::parse(scope_tok)
                .ok_or_else(|| format!("bad palettize scope '{}' (layer, frame, all)", scope_tok))?;
            let dither = if args.len() > 2 { boola(2)? } else { false };
            Palettize(usza(0)?, scope, dither)
        }
        "Outline" => {
            let side = args.get(1).copied().map(str::trim).unwrap_or("outside");
            let inside = if side.eq_ignore_ascii_case("outside") {
                false
            } else if side.eq_ignore_ascii_case("inside") {
                true
            } else {
                return Err(format!("bad outline side '{}' (outside, inside)", side));
            };
            let corners = args.get(2).copied().map(str::trim).unwrap_or("round");
            let square = if corners.eq_ignore_ascii_case("round") {
                false
            } else if corners.eq_ignore_ascii_case("square") {
                true
            } else {
                return Err(format!("bad outline corners '{}' (round, square)", corners));
            };
            let width = if args.len() > 3 { u8a(3)?.max(1) } else { 1 };
            // The source is optional and defaults to the active layer: every journal recorded
            // before 2026-11-28 carries four arguments and must replay unchanged.
            let source = args.get(4).copied().map(str::trim).unwrap_or("layer");
            let all_layers = if source.eq_ignore_ascii_case("layer") {
                false
            } else if source.eq_ignore_ascii_case("all_layers") {
                true
            } else {
                return Err(format!("bad outline source '{}' (layer, all_layers)", source));
            };
            Outline(color(0)?, inside, square, width, all_layers)
        }
        "SetOverscanView" => SetOverscanView(boola(0)?),
        "SetCleanEdge" => SetCleanEdge(boola(0)?),
        "SetCleanEdgeWidth" => SetCleanEdgeWidth(i32a(0)?),
        "SetScaleCleanEdge" => SetScaleCleanEdge(boola(0)?),
        "SetScaleCleanEdgeWidth" => SetScaleCleanEdgeWidth(i32a(0)?),
        "SetEyedropSource" => SetEyedropSource(match args.first().copied().unwrap_or("") {
            "Frame" => false,
            "Layer" => true,
            o => return Err(format!("bad eyedrop source '{}'", o)),
        }),
        "SetSelectColorSource" => SetSelectColorSource(match args.first().copied().unwrap_or("") {
            "Frame" => false,
            "Layer" => true,
            o => return Err(format!("bad select color source '{}'", o)),
        }),
        "SetCopySource" => SetCopySource(match args.first().copied().unwrap_or("") {
            "Frame" => false,
            "Layer" => true,
            o => return Err(format!("bad copy source '{}'", o)),
        }),
        "SetEraseIntensity" => SetEraseIntensity(u8a(0)?),
        "SetEraseScope" => SetEraseScope(match args.first().copied().unwrap_or("") {
            "Frame" => true,
            "Layer" => false,
            o => return Err(format!("bad erase scope '{}'", o)),
        }),
        "SetStrokeDraft" => SetStrokeDraft(boola(0)?),
        "StrokeDraftCommit" => StrokeDraftCommit,
        "StrokeDraftCancel" => StrokeDraftCancel,
        "StrokeDraftUndo" => StrokeDraftUndo,
        "PointerDown" => PointerDown(i32a(0)?, i32a(1)?),
        "PointerMove" => PointerMove(i32a(0)?, i32a(1)?),
        "PointerUp" => PointerUp,
        "CancelStroke" => CancelStroke,
        "ShapeSet" => ShapeSet(i32a(0)?, i32a(1)?, i32a(2)?, i32a(3)?),
        "SetShapeRotation" => SetShapeRotation(i32a(0)?),
        "SetTriangleTip" => SetTriangleTip(i32a(0)?),
        "ShapeCommit" => ShapeCommit,
        "ShapeCancel" => ShapeCancel,
        "Tap" => Tap(i32a(0)?, i32a(1)?),
        "SetCursor" => SetCursor(i32a(0)?, i32a(1)?),
        "MoveCursor" => MoveCursor(i32a(0)?, i32a(1)?),
        "CursorPenDown" => CursorPenDown,
        "CursorPenUp" => CursorPenUp,
        "CursorStrokeBegin" => CursorStrokeBegin,
        "CursorStrokeEnd" => CursorStrokeEnd,
        "PlotCursor" => PlotCursor,
        "AirbrushCursor" => AirbrushCursor,
        "EyedropCursor" => EyedropCursor,
        "SelectColorCursor" => SelectColorCursor,
        "FillCursor" => FillCursor,
        "Stroke" => {
            // Accept "[(x,y),(x,y),...]" or "x,y,x,y" — extract all integers robustly.
            let nums = extract_ints(inner);
            if nums.len() < 2 || nums.len() % 2 != 0 {
                return Err("Stroke needs an even count of ints".into());
            }
            let pts = nums.chunks(2).map(|c| (c[0], c[1])).collect();
            Stroke(pts)
        }
        "SelectAll" => SelectAll,
        "SelectNone" => SelectNone,
        "InvertSelection" => InvertSelection,
        // (thickness[, Round | Square | Diamond]); the shape defaults to Round.
        "ExpandSelection" | "ContractSelection" => {
            let shape = match args.get(1).copied().map(str::trim) {
                None | Some("") => GrowShape::Round,
                Some(a) => GrowShape::parse(a).ok_or_else(|| format!("bad grow shape '{}'", a))?,
            };
            if name == "ExpandSelection" {
                ExpandSelection(u16a(0)?, shape)
            } else {
                ContractSelection(u16a(0)?, shape)
            }
        }
        "MoveSelection" => MoveSelection(i32a(0)?, i32a(1)?),
        "MoveSelectionBegin" => MoveSelectionBegin,
        "MoveSelectionCommit" => MoveSelectionCommit,
        "Copy" => Copy,
        "Cut" => Cut,
        "Paste" => Paste,
        "PasteToFrame" => PasteToFrame(usza(0)?),
        "PasteDraft" => PasteDraft,
        "PasteMove" => PasteMove(i32a(0)?, i32a(1)?),
        "PasteCommit" => PasteCommit,
        "PasteCancel" => PasteCancel,
        "MaskDraft" => MaskDraft(i32a(0)?, i32a(1)?, maskas(2, 5)?),
        "MaskDraftMove" => MaskDraftMove(i32a(0)?, i32a(1)?),
        "MaskDraftCancel" => MaskDraftCancel,
        "MaskStamp" => MaskStamp(i32a(0)?, i32a(1)?, maskas(2, 5)?),
        "SpriteDraft" => SpriteDraft(i32a(0)?, i32a(1)?, parse_scale(u32a(2)?)?, spritea(3)?),
        "SpriteDraftMove" => SpriteDraftMove(i32a(0)?, i32a(1)?),
        "SpriteDraftCancel" => SpriteDraftCancel,
        "SpriteStamp" => SpriteStamp(i32a(0)?, i32a(1)?, parse_scale(u32a(2)?)?, spritea(3)?),
        "CurveDraft" => CurveDraft(Curve::parse(&args)?),
        "CurveDraftCancel" => CurveDraftCancel,
        "CurveStamp" => CurveStamp(Curve::parse(&args)?),
        "CurveKeepLive" => {
            let c = Curve::parse(args.get(1..).unwrap_or(&[]))?;
            CurveKeepLive(c.nodes(args[0])?, c)
        }
        "MoveDraftBegin" => MoveDraftBegin,
        "MoveDraftBeginFrame" => MoveDraftBeginFrame,
        "MoveDraftMove" => MoveDraftMove(i32a(0)?, i32a(1)?),
        "MoveDraftCommit" => MoveDraftCommit,
        "MoveDraftCancel" => MoveDraftCancel,
        "FillSelection" => FillSelection,
        "BlurLayer" => BlurLayer,
        "FillNoise" => FillNoise(u64a(0)?),
        "ClearSelection" => ClearSelection,
        "ApplyHsvShift" => ApplyHsvShift,
        "ApplyBrightnessContrast" => ApplyBrightnessContrast,
        "ApplyLevels" => ApplyLevels,
        "FlipH" => FlipH,
        "FlipV" => FlipV,
        "FlipFrameH" => FlipFrameH,
        "FlipFrameV" => FlipFrameV,
        "FlipCanvasH" => FlipCanvasH,
        "FlipCanvasV" => FlipCanvasV,
        "Invert" => Invert,
        "InvertFrame" => InvertFrame,
        "Rotate" => Rotate(u8a(0)?),
        "RotateLayer" => RotateLayer(u8a(0)?),
        "RotateFrame" => RotateFrame(u8a(0)?),
        "RotateDraftBegin" => RotateDraftBegin,
        "RotateDraftBeginFrame" => RotateDraftBeginFrame,
        "RotateDraftSetAngle" => RotateDraftSetAngle(i32a(0)?),
        "RotateDraftMove" => RotateDraftMove(i32a(0)?, i32a(1)?),
        "RotateDraftCommit" => RotateDraftCommit,
        "RotateDraftCancel" => RotateDraftCancel,
        "ScaleLayer" => ScaleLayer(i32a(0)?, i32a(1)?),
        "ScaleFrame" => ScaleFrame(i32a(0)?, i32a(1)?),
        "ScaleDraftBegin" => ScaleDraftBegin,
        "ScaleDraftBeginFrame" => ScaleDraftBeginFrame,
        "ScaleDraftSet" => ScaleDraftSet(i32a(0)?, i32a(1)?),
        "ScaleDraftMove" => ScaleDraftMove(i32a(0)?, i32a(1)?),
        "ScaleDraftCommit" => ScaleDraftCommit,
        "ScaleDraftCancel" => ScaleDraftCancel,
        "ResizeCanvas" => {
            let (ax, ay) = resize_anchor(args.get(2).copied().unwrap_or("Center"));
            ResizeCanvas(u16a(0)?, u16a(1)?, ax, ay)
        }
        "CropToSelection" => CropToSelection,
        "CropCanvas" => CropCanvas(u16a(0)?, u16a(1)?, u16a(2)?, u16a(3)?),
        // The third argument is optional: absent = nearest-neighbor.
        "ScaleImage" => ScaleImage(u16a(0)?, u16a(1)?, args.len() > 2 && boola(2)?),
        "AddPaletteColor" => AddPaletteColor(color(0)?),
        "RemovePaletteColor" => RemovePaletteColor(usza(0)?),
        "EditPaletteColor" => EditPaletteColor(usza(0)?, color(1)?),
        "DuplicatePaletteColor" => DuplicatePaletteColor(usza(0)?),
        "NamePaletteColor" => {
            // index, then the rest is the (free-text) name — split on the first comma only so
            // names may themselves contain commas (same contract as RenamePaletteAt). An empty
            // name is the documented way to clear: NamePaletteColor(3,) or NamePaletteColor(3, ).
            let (idx, rest) = inner.split_once(',').ok_or("NamePaletteColor needs index, name")?;
            let i = idx.trim().parse::<usize>().map_err(|_| "bad palette index".to_string())?;
            NamePaletteColor(i, rest.trim().to_string())
        }
        "SwapPaletteColors" => SwapPaletteColors(usza(0)?, usza(1)?),
        "NewPalette" => NewPalette(inner.trim().to_string()),
        "RenamePalette" => RenamePalette(inner.trim().to_string()),
        "SetActivePalette" => SetActivePalette(usza(0)?),
        "ClearPalette" => ClearPalette,
        "DeletePalette" => DeletePalette(usza(0)?),
        "DuplicatePalette" => DuplicatePalette(usza(0)?),
        "MovePalette" => MovePalette(usza(0)?, usza(1)?),
        "RenamePaletteAt" => {
            // index, then the rest is the (free-text) name — split on the first comma only so
            // names may themselves contain commas (same contract as RenameLayer).
            let (idx, rest) = inner.split_once(',').ok_or("RenamePaletteAt needs index, name")?;
            let i = idx.trim().parse::<usize>().map_err(|_| "bad palette index".to_string())?;
            RenamePaletteAt(i, rest.trim().to_string())
        }
        "ClearPaletteAt" => ClearPaletteAt(usza(0)?),
        "SortPalette" => SortPalette,
        "SortPaletteAt" => SortPaletteAt(usza(0)?),
        "Undo" => Undo,
        "Redo" => Redo,
        "UndoSteps" => UndoSteps(usza(0)?),
        "RedoSteps" => RedoSteps(usza(0)?),
        // The whole argument is the (free-text) note, commas included.
        "StepNote" => StepNote(inner.to_string()),
        "Repeat" => Repeat,
        "Echo" => Echo(
            usza(0)?,
            match args.get(1).copied().unwrap_or("") {
                "frame" => true,
                "layer" => false,
                other => return Err(format!("bad echo scope '{}'", other)),
            },
            // An unknown span has always meant the active frame; shipped journals rely on it.
            args.get(2).and_then(|t| EchoSpan::parse(t)).unwrap_or(EchoSpan::CURRENT),
        ),
        "EchoPin" => EchoPin(usza(0)?, boola(1)?),
        "ClearHistory" => ClearHistory,
        "SetMemBudget" => SetMemBudget(u64a(0)?, u64a(1)?),
        "Play" => Play,
        "Pause" => Pause,
        "AdvanceClock" => AdvanceClock(u64a(0)?),
        "SetSeed" => SetSeed(u64a(0)?),
        other => return Err(format!("unknown action '{}'", other)),
    })
}
