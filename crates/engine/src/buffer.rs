//! `RgbaBuffer` — tiled, copy-on-write, lazily-allocated pixel container (SPEC §8).
//!
//! Pixels are stored **straight** `Rgba8` (losslessness-first; compositing premultiplies
//! transiently). A buffer is a grid of 32×32 tiles; an untouched tile is `None` (fully
//! transparent) and costs nothing. Writes copy-on-write only the touched tile, so a small
//! edit never rewrites a 256 KiB buffer, duplicating a layer/frame is `Arc`-cheap, and the
//! dirty set is recovered by comparing tile `Arc` pointers (powers undo, SPEC §10.2).

use crate::color::Rgba8;
use crate::geom::{EdgeWrap, IRect, Point, Size};
use crate::util::{Hash, Hasher};
use std::cell::Cell;
use std::sync::Arc;

pub const TILE: u32 = 32;
const TILE_AREA: usize = (TILE * TILE) as usize;

#[derive(Clone, PartialEq, Eq)]
pub struct Tile(pub [Rgba8; TILE_AREA]);

impl Tile {
    fn transparent() -> Tile {
        Tile([Rgba8::TRANSPARENT; TILE_AREA])
    }
    fn is_all_transparent(&self) -> bool {
        self.0.iter().all(|p| p.a == 0)
    }
    /// Raw 4096-byte straight-RGBA of this tile (row-major local order) — the inverse of
    /// [`from_bytes`](Self::from_bytes). Used by `io` to encode one dictionary entry at a time,
    /// so saving never clones the whole tile set.
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut v = Vec::with_capacity(TILE_AREA * 4);
        for p in &self.0 {
            v.extend_from_slice(&[p.r, p.g, p.b, p.a]);
        }
        v
    }

    /// Deterministic content hash of the tile's pixels (dict keying in `io::save_to_bytes`).
    pub fn content_hash(&self) -> crate::util::Hash {
        let mut h = crate::util::Hasher::new();
        for p in &self.0 {
            h.write(&[p.r, p.g, p.b, p.a]);
        }
        h.finish()
    }

    /// Build a tile from `TILE_AREA*4` straight-RGBA bytes (row-major local order). `None` if the
    /// slice is too short. Used by `io` to materialize a dictionary tile once, then share its `Arc`.
    pub fn from_bytes(bytes: &[u8]) -> Option<Tile> {
        if bytes.len() < TILE_AREA * 4 {
            return None;
        }
        let mut arr = [Rgba8::TRANSPARENT; TILE_AREA];
        for (k, slot) in arr.iter_mut().enumerate() {
            let o = k * 4;
            *slot = Rgba8::new(bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]);
        }
        Some(Tile(arr))
    }
}

/// The tile-slot table: one `Option<Arc<Tile>>` per 32×32 grid cell. Shared copy-on-write via
/// `Arc` (see [`RgbaBuffer::tiles`]) so cloning a buffer — undo snapshots, frame/layer
/// duplication, history records — is a pointer bump instead of a table re-allocation. Before this
/// the table was the dominant undo-history cost: `DocStructure` records retained
/// `4608 × layers × frames²` bytes of cloned tables (memlab study, `docs/memlab/REPORT.md`).
pub type TileTable = Vec<Option<Arc<Tile>>>;

#[derive(Clone)]
pub struct RgbaBuffer {
    w: u32,
    h: u32,
    tiles_x: u32,
    tiles_y: u32,
    tiles: Arc<TileTable>,
    /// Memoized [`content_hash`](Self::content_hash) (ADR 0031): the frame hash the shell asks
    /// for per visible thumbnail used to walk every pixel of every layer on every call. Cleared
    /// by every mutation path — the COW funnel [`tiles_mut`](Self::tiles_mut) plus the three
    /// direct table swaps — and inherited by a clone (same table, same hash). Interior
    /// mutability so `&self` readers fill it; nothing in the engine needs `Sync`.
    hash_memo: Cell<Option<Hash>>,
}

/// A reversible change to a buffer expressed as changed tiles (COW snapshots). Cheap to
/// store and apply; the basis of one undo record (SPEC §10.2).
#[derive(Clone)]
pub struct TilePatch {
    changed: Vec<(usize, Option<Arc<Tile>>, Option<Arc<Tile>>)>, // (idx, before, after)
    pub dirty: IRect,
}

impl TilePatch {
    pub fn is_empty(&self) -> bool {
        self.changed.is_empty()
    }

    /// Number of changed tile slots (each holds a before + after `Arc`).
    pub fn len(&self) -> usize {
        self.changed.len()
    }

    /// Visit every tile `Arc` this patch holds alive (both before and after sides). Memory
    /// accounting walks these to find what the undo history retains beyond the live document
    /// (dedup by `Arc` pointer — see `probe::mem_report`).
    pub fn visit_tile_arcs<'a>(&'a self, f: &mut impl FnMut(&'a Arc<Tile>)) {
        for (_, b, a) in &self.changed {
            if let Some(t) = b {
                f(t);
            }
            if let Some(t) = a {
                f(t);
            }
        }
    }
}

impl RgbaBuffer {
    pub fn new(w: u32, h: u32) -> Self {
        let tiles_x = w.div_ceil(TILE);
        let tiles_y = h.div_ceil(TILE);
        RgbaBuffer {
            w,
            h,
            tiles_x,
            tiles_y,
            tiles: Arc::new(vec![None; (tiles_x * tiles_y) as usize]),
            hash_memo: Cell::new(None),
        }
    }

    /// Mutable access to the tile table, cloning it first if it is shared (COW). The clone is a
    /// few-KiB memcpy of pointers, paid at most once per divergence — not per write.
    #[inline]
    fn tiles_mut(&mut self) -> &mut TileTable {
        self.hash_memo.set(None);
        Arc::make_mut(&mut self.tiles)
    }

    /// Store every tile that equals `prev`'s at the same place once, for two frames of an animation
    /// (ADR 0093); nothing about the picture changes. Returns the bytes this buffer still holds of
    /// its own, as the memory budget counts them.
    pub fn share_with(&mut self, prev: &RgbaBuffer) -> usize {
        if (self.w, self.h) != (prev.w, prev.h) {
            return self.present_tiles() * std::mem::size_of::<Tile>() + self.tile_table_bytes();
        }
        let (mut own, mut same) = (0, true);
        for (mine, theirs) in Arc::make_mut(&mut self.tiles).iter_mut().zip(prev.tiles.iter()) {
            match (mine.as_mut(), theirs) {
                (Some(a), Some(b)) if Arc::ptr_eq(a, b) || a.0 == b.0 => *a = b.clone(),
                (None, None) => {}
                (a, _) => {
                    own += a.is_some() as usize;
                    same = false;
                }
            }
        }
        if same {
            self.tiles = prev.tiles.clone(); // a held frame: one table too
            return 0;
        }
        own * std::mem::size_of::<Tile>() + self.tile_table_bytes()
    }

    pub fn from_size(s: Size) -> Self {
        RgbaBuffer::new(s.w as u32, s.h as u32)
    }

    pub fn width(&self) -> u32 {
        self.w
    }
    pub fn height(&self) -> u32 {
        self.h
    }
    pub fn size(&self) -> Size {
        Size::new(self.w as u16, self.h as u16)
    }

    pub fn tiles_x(&self) -> u32 {
        self.tiles_x
    }
    pub fn tiles_y(&self) -> u32 {
        self.tiles_y
    }

    /// Whether tile column `tx`, row `ty` is materialized (some pixel was written there). An absent
    /// tile is fully transparent and contributes nothing, so compositors can skip it wholesale —
    /// the common pixel-art case where most of a layer is empty. [audit F-13]
    pub fn tile_present(&self, tx: u32, ty: u32) -> bool {
        if tx >= self.tiles_x || ty >= self.tiles_y {
            return false;
        }
        self.tiles[(ty * self.tiles_x + tx) as usize].is_some()
    }

    #[inline]
    fn in_bounds(&self, x: i32, y: i32) -> bool {
        x >= 0 && y >= 0 && (x as u32) < self.w && (y as u32) < self.h
    }

    #[inline]
    fn tile_index(&self, x: u32, y: u32) -> (usize, usize) {
        let tx = x / TILE;
        let ty = y / TILE;
        let local = (y % TILE) * TILE + (x % TILE);
        ((ty * self.tiles_x + tx) as usize, local as usize)
    }

    /// Visit every pixel that is not transparent, a tile at a time (no promise about the order).
    #[inline]
    pub fn for_each_opaque(&self, mut f: impl FnMut(i32, i32, Rgba8)) {
        for (i, tile) in self.tiles.iter().enumerate() {
            let Some(tile) = tile else { continue };
            let (ox, oy) = ((i as u32 % self.tiles_x * TILE) as i32, (i as u32 / self.tiles_x * TILE) as i32);
            for (k, c) in tile.0.iter().enumerate() {
                if c.a != 0 {
                    f(ox + (k as u32 % TILE) as i32, oy + (k as u32 / TILE) as i32, *c);
                }
            }
        }
    }

    /// Replace the color of every pixel that is not transparent with `f(x, y, color)`. A tile in
    /// which nothing changes stays shared with whoever else holds it.
    pub fn map_opaque(&mut self, mut f: impl FnMut(i32, i32, Rgba8) -> Rgba8) {
        self.hash_memo.set(None);
        let tiles_x = self.tiles_x;
        for i in 0..self.tiles.len() {
            let Some(tile) = &self.tiles[i] else { continue };
            let (ox, oy) = ((i as u32 % tiles_x * TILE) as i32, (i as u32 / tiles_x * TILE) as i32);
            let mut new = Tile(tile.0);
            for (k, c) in new.0.iter_mut().enumerate() {
                if c.a != 0 {
                    *c = f(ox + (k as u32 % TILE) as i32, oy + (k as u32 / TILE) as i32, *c);
                }
            }
            if new != **tile {
                self.tiles_mut()[i] = Some(Arc::new(new));
            }
        }
    }

    /// The pixels moved by `(dx, dy)` into a fresh `w × h` buffer; what falls outside is dropped.
    pub fn shifted(&self, w: u32, h: u32, dx: i32, dy: i32) -> RgbaBuffer {
        match self.opaque_bounds() {
            Some(b) => {
                RgbaBuffer::from_fn(w, h, IRect::new(b.x + dx, b.y + dy, b.w, b.h), |x, y| self.get(x - dx, y - dy))
            }
            None => RgbaBuffer::new(w, h),
        }
    }

    /// Build a `w × h` buffer from `f(x, y)` over `window` (clipped to the buffer), transparent
    /// elsewhere. Works a tile at a time, and a tile with nothing visible in it stays absent, as
    /// with [`set`](Self::set) on a blank buffer.
    pub fn from_fn(w: u32, h: u32, window: IRect, mut f: impl FnMut(i32, i32) -> Rgba8) -> RgbaBuffer {
        let mut out = RgbaBuffer::new(w, h);
        let r = window.clamp_to(w, h);
        if r.is_empty() {
            return out;
        }
        let t = TILE as i32;
        let tiles_x = out.tiles_x as i32;
        let tiles = out.tiles_mut();
        for ty in r.y / t..=(r.bottom() - 1) / t {
            for tx in r.x / t..=(r.right() - 1) / t {
                let (ox, oy) = (tx * t, ty * t);
                let mut tile = Tile::transparent();
                let mut any = false;
                for y in oy.max(r.y)..(oy + t).min(r.bottom()) {
                    for x in ox.max(r.x)..(ox + t).min(r.right()) {
                        let c = f(x, y);
                        if c.a != 0 {
                            tile.0[((y - oy) * t + (x - ox)) as usize] = c;
                            any = true;
                        }
                    }
                }
                if any {
                    tiles[(ty * tiles_x + tx) as usize] = Some(Arc::new(tile));
                }
            }
        }
        out
    }

    /// The tile at grid position `(tx, ty)`; `None` when absent or outside the grid.
    #[inline]
    pub fn tile_at(&self, tx: u32, ty: u32) -> Option<&Arc<Tile>> {
        if tx >= self.tiles_x || ty >= self.tiles_y {
            return None;
        }
        self.tiles[(ty * self.tiles_x + tx) as usize].as_ref()
    }

    /// Out-of-bounds reads return transparent (the canvas is unbounded transparency).
    #[inline]
    pub fn get(&self, x: i32, y: i32) -> Rgba8 {
        if !self.in_bounds(x, y) {
            return Rgba8::TRANSPARENT;
        }
        let (ti, li) = self.tile_index(x as u32, y as u32);
        match &self.tiles[ti] {
            Some(t) => t.0[li],
            None => Rgba8::TRANSPARENT,
        }
    }

    /// Out-of-bounds writes are ignored. Writing transparent into an absent tile is a no-op
    /// (keeps sparsity).
    #[inline]
    pub fn set(&mut self, x: i32, y: i32, c: Rgba8) {
        if !self.in_bounds(x, y) {
            return;
        }
        let (ti, li) = self.tile_index(x as u32, y as u32);
        if self.tiles[ti].is_none() {
            if c.a == 0 {
                return;
            }
            self.tiles_mut()[ti] = Some(Arc::new(Tile::transparent()));
        }
        let tile = Arc::make_mut(self.tiles_mut()[ti].as_mut().unwrap());
        tile.0[li] = c;
    }

    /// Alpha-over a straight color onto a pixel (respects existing content).
    #[inline]
    pub fn blend_over(&mut self, x: i32, y: i32, c: Rgba8) {
        if c.a == 0 {
            return;
        }
        if c.a == 255 {
            self.set(x, y, c);
            return;
        }
        let dst = self.get(x, y);
        self.set(x, y, crate::color::over(c, dst));
    }

    pub fn fill_rect(&mut self, r: IRect, c: Rgba8) {
        let r = r.clamp_to(self.w, self.h);
        for y in r.y..r.bottom() {
            for x in r.x..r.right() {
                self.set(x, y, c);
            }
        }
    }

    pub fn fill_all(&mut self, c: Rgba8) {
        self.fill_rect(IRect::new(0, 0, self.w, self.h), c);
    }

    pub fn clear(&mut self) {
        self.hash_memo.set(None);
        self.tiles = Arc::new(vec![None; self.tiles.len()]);
    }

    /// Clear to fully transparent, reusing the tile table in place when this buffer *uniquely* owns
    /// it (drops each tile `Arc`, keeps the slot `Vec`) instead of allocating a fresh table. Falls
    /// back to [`clear`](Self::clear) when the table is COW-shared — a history snapshot or a Move
    /// snapshot still points at it — so a sharer is never mutated. Observably identical to `clear`;
    /// the point is to avoid a fresh ~4 KiB-class table allocation on the per-pointer-move paths
    /// (a Move-tool layer drag re-clears its layers every event). [audit C-3]
    pub fn clear_in_place(&mut self) {
        self.hash_memo.set(None);
        match Arc::get_mut(&mut self.tiles) {
            Some(table) => {
                for slot in table.iter_mut() {
                    *slot = None;
                }
            }
            None => self.tiles = Arc::new(vec![None; self.tiles.len()]),
        }
    }

    /// Drop tiles that became fully transparent (sparsity maintenance after erases). Read-only
    /// scan first so an already-compact shared table is never cloned.
    pub fn compact(&mut self) {
        if !self.tiles.iter().flatten().any(|t| t.is_all_transparent()) {
            return;
        }
        for t in self.tiles_mut() {
            if let Some(tile) = t {
                if tile.is_all_transparent() {
                    *t = None;
                }
            }
        }
    }

    /// Deterministic content hash over present tiles (and their grid positions). Memoized: the
    /// first call after a mutation walks the tiles, later calls return the stored value.
    pub fn content_hash(&self) -> Hash {
        if let Some(h) = self.hash_memo.get() {
            return h;
        }
        let h = self.content_hash_uncached();
        self.hash_memo.set(Some(h));
        h
    }

    /// The hash computed from the tiles every time — the memo's oracle (tests) and the value
    /// [`content_hash`](Self::content_hash) must always equal.
    pub fn content_hash_uncached(&self) -> Hash {
        let mut h = Hasher::new();
        h.write_u32(self.w);
        h.write_u32(self.h);
        for (i, t) in self.tiles.iter().enumerate() {
            match t {
                None => h.write(&[0]),
                Some(tile) => {
                    h.write(&[1]);
                    h.write_u32(i as u32);
                    for p in &tile.0 {
                        h.write(&[p.r, p.g, p.b, p.a]);
                    }
                }
            }
        }
        h.finish()
    }

    /// Approximate resident bytes: 4 bytes per pixel of each *present* tile (SPEC §8 stats).
    pub fn memory_bytes(&self) -> usize {
        self.tiles.iter().filter(|t| t.is_some()).count() * TILE_AREA * 4
    }

    pub fn present_tiles(&self) -> usize {
        self.tiles.iter().filter(|t| t.is_some()).count()
    }

    /// Fixed overhead of the tile-slot table itself (present or not): one `Option<Arc<Tile>>`
    /// per grid slot. Not covered by [`memory_bytes`](Self::memory_bytes) — at 3w×3h storage this
    /// is a real per-layer constant (e.g. 576 slots for a 256×256 canvas), so the memory model
    /// reports it separately. Tables are `Arc`-shared since the memlab fix: dedup by
    /// [`table_ptr`](Self::table_ptr) before summing across buffers.
    pub fn tile_table_bytes(&self) -> usize {
        self.tiles.len() * std::mem::size_of::<Option<Arc<Tile>>>()
    }

    /// Tile-slot count of a `w × h` buffer, without building one (the loader sizes its budget
    /// check before allocating a layer's table).
    pub fn cells_for(w: u32, h: u32) -> usize {
        (w.div_ceil(TILE) * h.div_ceil(TILE)) as usize
    }

    /// [`tile_table_bytes`](Self::tile_table_bytes) of a `w × h` buffer, without building one.
    pub fn table_bytes_for(w: u32, h: u32) -> usize {
        Self::cells_for(w, h) * std::mem::size_of::<Option<Arc<Tile>>>()
    }

    /// Identity of the (possibly shared) tile table, for pointer-dedup in memory accounting.
    pub fn table_ptr(&self) -> *const () {
        Arc::as_ptr(&self.tiles) as *const ()
    }

    /// Visit every present tile's `Arc` (for pointer-deduped memory accounting).
    pub fn visit_tile_arcs<'a>(&'a self, f: &mut impl FnMut(&'a Arc<Tile>)) {
        for t in self.tiles.iter().flatten() {
            f(t);
        }
    }

    pub fn is_empty(&self) -> bool {
        self.tiles.iter().all(|t| t.is_none())
    }

    /// Bounding box of all non-transparent pixels, or `None` if fully transparent. Used to keep
    /// opaque content on-canvas when "protect pixels" is on (SPEC §15 / §28.1).
    pub fn opaque_bounds(&self) -> Option<IRect> {
        let (mut minx, mut miny, mut maxx, mut maxy) = (i32::MAX, i32::MAX, i32::MIN, i32::MIN);
        for ty in 0..self.tiles_y {
            for tx in 0..self.tiles_x {
                let ti = (ty * self.tiles_x + tx) as usize;
                if let Some(tile) = &self.tiles[ti] {
                    for ly in 0..TILE {
                        for lx in 0..TILE {
                            if tile.0[(ly * TILE + lx) as usize].a != 0 {
                                let x = (tx * TILE + lx) as i32;
                                let y = (ty * TILE + ly) as i32;
                                minx = minx.min(x);
                                miny = miny.min(y);
                                maxx = maxx.max(x);
                                maxy = maxy.max(y);
                            }
                        }
                    }
                }
            }
        }
        if maxx < minx {
            None
        } else {
            Some(IRect::new(minx, miny, (maxx - minx + 1) as u32, (maxy - miny + 1) as u32))
        }
    }

    // ---- COW undo support ----

    /// Cheap snapshot of the tile table — a single `Arc` bump since the table itself is COW.
    /// Used as the "before" state of an edit.
    pub fn snapshot(&self) -> Arc<TileTable> {
        self.tiles.clone()
    }

    /// Revert the buffer to a previously taken [`snapshot`](Self::snapshot), discarding any changes
    /// made since (used to abort an in-progress stroke without recording undo). No-op on a size
    /// mismatch.
    pub fn restore_snapshot(&mut self, snap: &Arc<TileTable>) {
        if snap.len() == self.tiles.len() {
            self.hash_memo.set(None);
            self.tiles = snap.clone();
        }
    }

    /// Compute the patch that turns `before` into the current state (changed tiles only).
    pub fn diff_from(&self, before: &[Option<Arc<Tile>>]) -> TilePatch {
        let mut changed = Vec::new();
        let (mut minx, mut miny, mut maxx, mut maxy) = (i32::MAX, i32::MAX, i32::MIN, i32::MIN);
        for (i, (b, a)) in before.iter().zip(self.tiles.iter()).enumerate() {
            let same = match (b, a) {
                (None, None) => true,
                (Some(x), Some(y)) => Arc::ptr_eq(x, y) || x == y,
                _ => false,
            };
            if !same {
                changed.push((i, b.clone(), a.clone()));
                let tx = (i as u32 % self.tiles_x) as i32;
                let ty = (i as u32 / self.tiles_x) as i32;
                minx = minx.min(tx * TILE as i32);
                miny = miny.min(ty * TILE as i32);
                maxx = maxx.max((tx + 1) * TILE as i32);
                maxy = maxy.max((ty + 1) * TILE as i32);
            }
        }
        let dirty = if maxx < minx {
            IRect::new(0, 0, 0, 0)
        } else {
            IRect::new(minx, miny, (maxx - minx) as u32, (maxy - miny) as u32).clamp_to(self.w, self.h)
        };
        TilePatch { changed, dirty }
    }

    pub fn apply_before(&mut self, patch: &TilePatch) {
        let tiles = self.tiles_mut();
        for (i, b, _a) in &patch.changed {
            tiles[*i] = b.clone();
        }
    }

    pub fn apply_after(&mut self, patch: &TilePatch) {
        let tiles = self.tiles_mut();
        for (i, _b, a) in &patch.changed {
            tiles[*i] = a.clone();
        }
    }

    /// Copy a sub-rect out as a new compact buffer (for clipboard/move/import).
    pub fn subimage(&self, r: IRect) -> RgbaBuffer {
        let mut out = RgbaBuffer::new(r.w, r.h);
        for j in 0..r.h as i32 {
            for i in 0..r.w as i32 {
                let c = self.get(r.x + i, r.y + j);
                if c.a != 0 {
                    out.set(i, j, c);
                }
            }
        }
        out
    }

    /// Overwrite-blit `src` with its top-left at `at` (used by paste/move/import).
    pub fn blit(&mut self, src: &RgbaBuffer, at: Point) {
        for j in 0..src.h as i32 {
            for i in 0..src.w as i32 {
                self.set(at.x + i, at.y + j, src.get(i, j));
            }
        }
    }

    /// Alpha-over blit `src` with its top-left at `at`.
    pub fn blit_over(&mut self, src: &RgbaBuffer, at: Point) {
        if self.is_empty() {
            *self = src.shifted(self.w, self.h, at.x, at.y); // over nothing, a copy
        } else {
            src.for_each_opaque(|i, j, c| self.blend_over(at.x + i, at.y + j, c));
        }
    }

    /// Alpha-over blit `src` with its top-left at `at`, each pixel folded around `canvas` on the
    /// axes `wrap` names (Wrap, ADR 0057). [`Self::blit_over`] when the wrap is off.
    pub fn blit_over_folded(&mut self, src: &RgbaBuffer, at: Point, canvas: IRect, wrap: EdgeWrap) {
        let Some(b) = src.opaque_bounds() else { return };
        for j in b.y..b.bottom() {
            for i in b.x..b.right() {
                let c = src.get(i, j);
                if c.a != 0 {
                    let (x, y) = wrap.fold(canvas, at.x + i, at.y + j);
                    self.blend_over(x, y, c);
                }
            }
        }
    }

    /// Blit `src` shifted by (dx,dy), wrapping around the `canvas` rect on each axis `wrap` names:
    /// on a wrapping axis a source pixel destined for `i+dx` lands folded inside `canvas`, so
    /// nothing falls off that pair of edges (Wrap, ADR 0057); on the other axis it lands where
    /// the shift puts it (the gutter, or nowhere past the storage plane). The wrap is around the
    /// canvas, not the larger storage buffer. Only non-transparent source pixels are written, so
    /// clear `self` first.
    pub fn blit_wrapped(&mut self, src: &RgbaBuffer, dx: i32, dy: i32, canvas: IRect, wrap: EdgeWrap) {
        if canvas.w == 0 || canvas.h == 0 {
            return;
        }
        let Some(b) = src.opaque_bounds() else { return };
        for j in b.y..b.bottom() {
            for i in b.x..b.right() {
                let c = src.get(i, j);
                if c.a != 0 {
                    let (x, y) = wrap.fold(canvas, i + dx, j + dy);
                    self.set(x, y, c);
                }
            }
        }
    }

    // ---- sparse tile serialization (for .mkpx; SPEC §17) ----

    pub fn num_tiles(&self) -> usize {
        self.tiles.len()
    }

    /// Raw 4096-byte RGBA of tile `i`, or `None` if the tile is absent (transparent).
    pub fn tile_bytes(&self, i: usize) -> Option<Vec<u8>> {
        self.tiles[i].as_ref().map(|t| t.to_bytes())
    }

    /// The `Arc` of tile `i`, or `None` if absent. Lets `io` reference tiles without cloning
    /// their bytes (the save-transient fix, memlab M4a).
    pub fn tile_arc(&self, i: usize) -> Option<&Arc<Tile>> {
        self.tiles[i].as_ref()
    }

    /// Install a (possibly shared) tile `Arc` at storage tile index `i`; out-of-range is ignored.
    /// Placing one shared `Arc` at many indices is how `io` restores in-RAM COW sharing on load.
    pub fn set_tile(&mut self, i: usize, tile: Option<Arc<Tile>>) {
        if i < self.tiles.len() {
            self.tiles_mut()[i] = tile;
        }
    }

    /// Install tile `i` from 4096 raw RGBA bytes.
    pub fn put_tile_bytes(&mut self, i: usize, bytes: &[u8]) {
        if bytes.len() < TILE_AREA * 4 || i >= self.tiles.len() {
            return;
        }
        let mut arr = [Rgba8::TRANSPARENT; TILE_AREA];
        for (k, slot) in arr.iter_mut().enumerate() {
            let o = k * 4;
            *slot = Rgba8::new(bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]);
        }
        self.tiles_mut()[i] = Some(Arc::new(Tile(arr)));
    }

    /// [`blend_over`](Self::blend_over) `c` onto every pixel outside `keep`.
    pub fn wash_outside(&mut self, keep: IRect, c: Rgba8) {
        let (w, h, tiles_x) = (self.w as i32, self.h as i32, self.tiles_x as usize);
        let t = TILE as i32;
        let mut blank: Option<Arc<Tile>> = None; // one washed tile stands for every empty one
        for (i, slot) in self.tiles_mut().iter_mut().enumerate() {
            let (ox, oy) = ((i % tiles_x) as i32 * t, (i / tiles_x) as i32 * t);
            let cell = IRect::new(ox, oy, TILE, TILE);
            let met = keep.intersect(&cell);
            if met == cell {
                continue;
            }
            let whole = met.is_empty() && ox + t <= w && oy + t <= h;
            if whole && slot.is_none() {
                let tile = blank.get_or_insert_with(|| {
                    Arc::new(Tile([crate::color::over(c, Rgba8::TRANSPARENT); TILE_AREA]))
                });
                *slot = Some(Arc::clone(tile));
                continue;
            }
            let tile = Arc::make_mut(slot.get_or_insert_with(|| Arc::new(Tile::transparent())));
            for (k, p) in tile.0.iter_mut().enumerate() {
                let at = Point::new(ox + k as i32 % t, oy + k as i32 / t);
                if at.x < w && at.y < h && !keep.contains(at) {
                    *p = crate::color::over(c, *p);
                }
            }
        }
    }

    /// Flatten to a tightly-packed row-major straight-RGBA byte buffer (for FFI/display/io).
    pub fn to_rgba_bytes(&self) -> Vec<u8> {
        self.to_rgba_bytes_rect(IRect::new(0, 0, self.w, self.h))
    }

    /// Flatten a sub-rect `r` (buffer coordinates) to a tightly-packed row-major straight-RGBA byte
    /// buffer of `r.w × r.h`. Used to crop the storage-sized display buffer down to the canvas window
    /// (or emit the whole storage for the overscan view) without an intermediate buffer.
    pub fn to_rgba_bytes_rect(&self, r: IRect) -> Vec<u8> {
        let mut out = vec![0u8; r.w as usize * r.h as usize * 4];
        self.copy_rgba_rect(r, &mut out, false);
        out
    }

    /// Write the sub-rect `r` into `out` (`r.w × r.h × 4` bytes, zeroed by the caller), a tile at a
    /// time. `premultiply` scales each color by its alpha, rounding down, as Flutter's raw decode
    /// wants it.
    fn copy_rgba_rect(&self, r: IRect, out: &mut [u8], premultiply: bool) {
        let stride = r.w as usize * 4;
        let t = TILE as i32;
        for ty in 0..self.tiles_y {
            for tx in 0..self.tiles_x {
                let Some(tile) = self.tile_at(tx, ty) else { continue };
                let (ox, oy) = ((tx * TILE) as i32, (ty * TILE) as i32);
                let (x0, x1) = (ox.max(r.x), (ox + t).min(r.right()).min(self.w as i32));
                let (y0, y1) = (oy.max(r.y), (oy + t).min(r.bottom()).min(self.h as i32));
                if x0 >= x1 {
                    continue;
                }
                for y in y0..y1 {
                    let from = ((y - oy) * t + (x0 - ox)) as usize;
                    let px = &tile.0[from..from + (x1 - x0) as usize];
                    let at = (y - r.y) as usize * stride + (x0 - r.x) as usize * 4;
                    let row = &mut out[at..at + px.len() * 4];
                    if premultiply {
                        for (o, p) in row.chunks_exact_mut(4).zip(px) {
                            let m = |c: u8| (c as u32 * p.a as u32 / 255) as u8;
                            o.copy_from_slice(&[m(p.r), m(p.g), m(p.b), p.a]);
                        }
                    } else {
                        for (o, p) in row.chunks_exact_mut(4).zip(px) {
                            o.copy_from_slice(&[p.r, p.g, p.b, p.a]);
                        }
                    }
                }
            }
        }
    }

    /// [`to_rgba_bytes_rect`](Self::to_rgba_bytes_rect) into a buffer the caller owns, which may
    /// hold an older picture. Returns the bytes written, or `None` when `out` is too small.
    pub fn write_rgba_rect(&self, r: IRect, out: &mut [u8], premultiply: bool) -> Option<usize> {
        let n = r.w as usize * r.h as usize * 4;
        let out = out.get_mut(..n)?;
        out.fill(0);
        self.copy_rgba_rect(r, out, premultiply);
        Some(n)
    }

    /// Build from packed row-major straight RGBA bytes.
    pub fn from_rgba_bytes(w: u32, h: u32, bytes: &[u8]) -> RgbaBuffer {
        let mut buf = RgbaBuffer::new(w, h);
        for y in 0..h as i32 {
            for x in 0..w as i32 {
                let i = ((y as u32 * w + x as u32) * 4) as usize;
                if i + 3 < bytes.len() {
                    let c = Rgba8::new(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]);
                    if c.a != 0 {
                        buf.set(x, y, c);
                    }
                }
            }
        }
        buf
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The memo (ADR 0031) must never lag the tiles: every mutator, the three direct table
    /// swaps, clones, and the byte constructors all leave `content_hash` == the uncached walk.
    #[test]
    fn hash_memo_stays_equal_to_the_uncached_hash_through_every_mutator() {
        let check = |b: &RgbaBuffer, what: &str| {
            assert_eq!(b.content_hash(), b.content_hash_uncached(), "{}", what);
            assert_eq!(b.content_hash(), b.content_hash(), "{}: stable", what);
        };
        let mut b = RgbaBuffer::new(96, 64);
        check(&b, "fresh");
        b.set(3, 3, Rgba8::rgb(9, 8, 7));
        check(&b, "set");
        b.blend_over(4, 4, Rgba8::new(0, 0, 255, 128));
        check(&b, "blend_over");
        b.fill_rect(IRect::new(10, 10, 40, 20), Rgba8::rgb(1, 1, 1));
        check(&b, "fill_rect");
        let src = b.subimage(IRect::new(0, 0, 40, 40));
        check(&src, "subimage");
        b.blit(&src, Point::new(50, 20));
        check(&b, "blit");
        b.blit_over(&src, Point::new(20, 30));
        check(&b, "blit_over");
        b.blit_wrapped(&src, 5, 7, IRect::new(0, 0, 96, 64), EdgeWrap::BOTH);
        check(&b, "blit_wrapped");
        let snap = b.snapshot();
        b.fill_all(Rgba8::rgb(5, 5, 5));
        check(&b, "fill_all");
        let patch = b.diff_from(&snap);
        b.apply_before(&patch);
        check(&b, "apply_before");
        b.apply_after(&patch);
        check(&b, "apply_after");
        b.restore_snapshot(&snap);
        check(&b, "restore_snapshot");
        b.set(90, 60, Rgba8::WHITE);
        b.set(90, 60, Rgba8::TRANSPARENT);
        check(&b, "set transparent");
        b.compact();
        check(&b, "compact");
        let tile_bytes = vec![200u8; TILE_AREA * 4];
        b.put_tile_bytes(1, &tile_bytes);
        check(&b, "put_tile_bytes");
        let t = b.tile_arc(1).cloned();
        b.set_tile(2, t);
        check(&b, "set_tile");
        b.set_tile(2, None);
        check(&b, "set_tile none");
        b.clear_in_place();
        check(&b, "clear_in_place (shared table)");
        drop(snap);
        b.set(1, 1, Rgba8::WHITE);
        b.clear_in_place();
        check(&b, "clear_in_place (owned table)");
        b.set(1, 1, Rgba8::WHITE);
        let c = b.clone();
        check(&c, "clone");
        b.clear();
        check(&b, "clear");
        check(&c, "clone after the original cleared");
        let f = RgbaBuffer::from_rgba_bytes(8, 8, &[7u8; 8 * 8 * 4]);
        check(&f, "from_rgba_bytes");
        assert_ne!(f.content_hash(), b.content_hash(), "different content, different hash");
    }

    #[test]
    fn set_get_and_sparsity() {
        let mut b = RgbaBuffer::new(64, 64);
        assert_eq!(b.present_tiles(), 0);
        b.set(10, 10, Rgba8::rgb(1, 2, 3));
        assert_eq!(b.get(10, 10), Rgba8::rgb(1, 2, 3));
        assert_eq!(b.present_tiles(), 1); // only one 32×32 tile materialized
        // transparent write into absent tile stays sparse
        b.set(60, 60, Rgba8::TRANSPARENT);
        assert_eq!(b.present_tiles(), 1);
    }

    #[test]
    fn oob_is_transparent_and_ignored() {
        let mut b = RgbaBuffer::new(16, 16);
        b.set(-1, 5, Rgba8::WHITE);
        b.set(100, 5, Rgba8::WHITE);
        assert!(b.is_empty());
        assert_eq!(b.get(-5, -5), Rgba8::TRANSPARENT);
    }

    #[test]
    fn cow_diff_detects_only_changed_tiles() {
        let mut b = RgbaBuffer::new(96, 96); // 3×3 tiles
        b.set(0, 0, Rgba8::WHITE);
        let before = b.snapshot();
        b.set(70, 70, Rgba8::BLACK); // touch a different tile
        let patch = b.diff_from(&before);
        assert_eq!(patch.changed.len(), 1);
        // undo
        b.apply_before(&patch);
        assert_eq!(b.get(70, 70), Rgba8::TRANSPARENT);
        b.apply_after(&patch);
        assert_eq!(b.get(70, 70), Rgba8::BLACK);
    }

    #[test]
    fn clear_in_place_reuses_unique_table_and_preserves_snapshots() {
        let mut b = RgbaBuffer::new(96, 96); // 3×3 tiles
        b.set(10, 10, Rgba8::WHITE);
        b.set(70, 70, Rgba8::BLACK);
        // Uniquely owned → clears in place, keeping the same table allocation.
        let ptr_before = b.table_ptr();
        b.clear_in_place();
        assert!(b.is_empty(), "clear_in_place empties the buffer");
        assert_eq!(b.table_ptr(), ptr_before, "unique table is reused, not reallocated");

        // Shared with a snapshot → must NOT mutate the snapshot; falls back to a fresh table.
        b.set(10, 10, Rgba8::WHITE);
        let snap = b.snapshot(); // shares the same Arc<TileTable>
        assert_eq!(Arc::as_ptr(&snap) as *const (), b.table_ptr(), "snapshot shares the table");
        b.clear_in_place();
        assert!(b.is_empty(), "buffer is cleared");
        assert_ne!(b.table_ptr(), Arc::as_ptr(&snap) as *const (), "shared table was not zeroed in place");
        // The snapshot still holds the pre-clear content.
        assert!(snap.iter().any(|t| t.is_some()), "snapshot content survives the clear");
    }

    #[test]
    fn hash_changes_with_content() {
        let mut b = RgbaBuffer::new(32, 32);
        let h0 = b.content_hash();
        b.set(1, 1, Rgba8::WHITE);
        assert_ne!(h0, b.content_hash());
        b.set(1, 1, Rgba8::TRANSPARENT);
        b.compact();
        assert_eq!(h0, b.content_hash()); // back to empty
    }

    #[test]
    fn bytes_roundtrip() {
        let mut b = RgbaBuffer::new(40, 24);
        b.set(5, 5, Rgba8::new(9, 8, 7, 6));
        b.set(39, 23, Rgba8::WHITE);
        let bytes = b.to_rgba_bytes();
        let b2 = RgbaBuffer::from_rgba_bytes(40, 24, &bytes);
        assert_eq!(b.content_hash(), b2.content_hash());
    }

    #[test]
    fn opaque_bounds_correct() {
        let mut b = RgbaBuffer::new(64, 64);
        b.set(10, 12, Rgba8::WHITE);
        b.set(20, 30, Rgba8::WHITE);
        assert_eq!(b.opaque_bounds(), Some(IRect::new(10, 12, 11, 19)));
    }

    /// The byte writers and the wash against pixel-by-pixel references, over odd sizes and
    /// windows that cut tiles or reach past the buffer.
    #[test]
    fn rect_bytes_and_wash_match_the_pixels() {
        let mut b = RgbaBuffer::new(75, 70);
        b.fill_rect(IRect::new(10, 3, 50, 40), Rgba8::new(200, 100, 50, 129));
        b.fill_rect(IRect::new(70, 60, 5, 10), Rgba8::rgb(1, 2, 3));
        for r in [IRect::new(0, 0, 75, 70), IRect::new(33, 1, 30, 69), IRect::new(60, 50, 40, 40)] {
            let mut want = Vec::new();
            let mut want_pm = Vec::new();
            for y in r.y..r.bottom() {
                for x in r.x..r.right() {
                    let c = b.get(x, y);
                    let m = |v: u8| (v as u32 * c.a as u32 / 255) as u8;
                    want.extend([c.r, c.g, c.b, c.a]);
                    want_pm.extend([m(c.r), m(c.g), m(c.b), c.a]);
                }
            }
            assert_eq!(b.to_rgba_bytes_rect(r), want);
            let mut out = vec![0xAA; want.len() + 3]; // an older picture, and slack at the end
            assert_eq!(b.write_rgba_rect(r, &mut out, true), Some(want.len()));
            assert_eq!(out[..want.len()], want_pm[..]);
            assert_eq!(b.write_rgba_rect(r, &mut [0; 8], false), None);
        }
        for keep in [IRect::new(20, 10, 40, 33), IRect::new(0, 0, 64, 64)] {
            let wash = Rgba8::new(0, 0, 0, 130);
            let (mut a, mut e) = (b.clone(), b.clone());
            a.wash_outside(keep, wash);
            for y in 0..70 {
                for x in 0..75 {
                    if !keep.contains(Point::new(x, y)) {
                        e.blend_over(x, y, wash);
                    }
                }
            }
            assert_eq!(a.to_rgba_bytes(), e.to_rgba_bytes());
        }
    }
}
