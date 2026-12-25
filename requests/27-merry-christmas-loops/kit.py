"""Toolkit for request 27: draw layered pixel-art frames in Python, then have the real engine
(`mkpx`, the repository's headless harness) build the `.mkpx` from them.

A scene is a list of frames; a frame is an ordered list of `(layer name, RGBA array)`, bottom
layer first, with the same names in every frame. `build()` turns that into an action script of
`SpriteStamp` lines (one stamp per 16x16 tile that holds pixels), runs it through `mkpx` with a
`save:` probe, then loads the saved file back, renders every frame with the engine and compares
it with the Python composite. Nothing here reads any earlier request.
"""
import os
import subprocess
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", ".."))
MKPX = os.path.join(REPO, "target", "release", "mkpx.exe" if os.name == "nt" else "mkpx")
OUT = os.path.join(HERE, "out")
WORK = os.path.join(HERE, "work")  # git-ignored scratch: scripts and engine renders


# ---------------------------------------------------------------- colors and buffers

def col(h, a=None):
    """'#RRGGBB' or '#RRGGBBAA' -> (r, g, b, a)."""
    h = h.lstrip("#")
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    al = int(h[6:8], 16) if len(h) == 8 else 255
    return (r, g, b, al if a is None else a)


def blank(w, h):
    return np.zeros((h, w, 4), dtype=np.uint8)


def px(img, x, y, c):
    h, w = img.shape[:2]
    if 0 <= x < w and 0 <= y < h:
        img[y, x] = c


def rect(img, x0, y0, x1, y1, c):
    """Filled rectangle, both corners inclusive, clipped."""
    h, w = img.shape[:2]
    x0, x1 = max(0, min(x0, x1)), min(w - 1, max(x0, x1))
    y0, y1 = max(0, min(y0, y1)), min(h - 1, max(y0, y1))
    if x0 <= x1 and y0 <= y1:
        img[y0:y1 + 1, x0:x1 + 1] = c


def hline(img, x0, x1, y, c):
    rect(img, x0, y, x1, y, c)


def vline(img, x, y0, y1, c):
    rect(img, x, y0, x, y1, c)


def disc(img, cx, cy, r, c):
    """Filled disc with a half-pixel center allowed (cx, cy floats)."""
    h, w = img.shape[:2]
    for y in range(int(cy - r - 1), int(cy + r + 2)):
        for x in range(int(cx - r - 1), int(cx + r + 2)):
            if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                px(img, x, y, c)


def over(dst, src, opacity=255):
    """Straight-alpha source-over of `src` onto `dst`, in place (both HxWx4 uint8)."""
    sa = src[..., 3:4].astype(np.float64) / 255.0 * (opacity / 255.0)
    da = dst[..., 3:4].astype(np.float64) / 255.0
    oa = sa + da * (1 - sa)
    rgb = src[..., :3].astype(np.float64) * sa + dst[..., :3].astype(np.float64) * da * (1 - sa)
    safe = np.where(oa > 0, oa, 1)
    dst[..., :3] = np.rint(rgb / safe).astype(np.uint8)
    dst[..., 3:4] = np.rint(oa * 255).astype(np.uint8)


def blit(img, spr, x, y):
    """Copy the non-transparent pixels of `spr` to `img` at (x, y), clipped."""
    h, w = img.shape[:2]
    sh, sw = spr.shape[:2]
    for sy in range(sh):
        ty = y + sy
        if not 0 <= ty < h:
            continue
        for sx in range(sw):
            tx = x + sx
            if 0 <= tx < w and spr[sy, sx, 3] > 0:
                img[ty, tx] = spr[sy, sx]


def sprite(rows, pal):
    """ASCII art -> RGBA array. `pal` maps a character to a color; '.' and ' ' are empty."""
    w = max(len(r) for r in rows)
    out = blank(w, len(rows))
    for y, r in enumerate(rows):
        for x, ch in enumerate(r):
            if ch not in ". ":
                out[y, x] = pal[ch]
    return out


def flip_h(spr):
    return spr[:, ::-1].copy()


def scale_up(spr, k):
    return np.repeat(np.repeat(spr, k, axis=0), k, axis=1)


def vgradient(w, h, stops):
    """Soft vertical gradient. `stops` is [(y, '#RRGGBB'), ...] with ascending y."""
    out = blank(w, h)
    for y in range(h):
        for (y0, c0), (y1, c1) in zip(stops, stops[1:]):
            if y0 <= y <= y1:
                t = (y - y0) / max(1, y1 - y0)
                a, b = col(c0), col(c1)
                out[y, :] = [round(a[i] + (b[i] - a[i]) * t) for i in range(3)] + [255]
                break
        else:
            out[y, :] = col(stops[0][1] if y < stops[0][0] else stops[-1][1])
    return out


def glow(w, h, cx, cy, r, color, peak):
    """A soft radial glow: alpha falls from `peak` at the center to 0 at radius `r`."""
    out = blank(w, h)
    c = col(color)
    for y in range(max(0, int(cy - r)), min(h, int(cy + r) + 1)):
        for x in range(max(0, int(cx - r)), min(w, int(cx + r) + 1)):
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            if d < r:
                a = round(peak * (1 - d / r) ** 2)
                if a > 0:
                    out[y, x] = (c[0], c[1], c[2], a)
    return out


# ---------------------------------------------------------------- fonts

# 3x5, the letterforms of the app's own "MAKAPIX CLUB" wordmark (app/assets/icons/wordmark.png,
# which is this font at 2x with a shadow), completed with the letters the greeting needs.
FONT3 = {
    "A": [".#.", "#.#", "###", "#.#", "#.#"], "B": ["##.", "#.#", "##.", "#.#", "##."],
    "C": [".##", "#..", "#..", "#..", ".##"], "E": ["###", "#..", "##.", "#..", "###"],
    "F": ["###", "#..", "##.", "#..", "#.."], "H": ["#.#", "#.#", "###", "#.#", "#.#"],
    "I": ["###", ".#.", ".#.", ".#.", "###"], "K": ["#.#", "#.#", "##.", "#.#", "#.#"],
    "L": ["#..", "#..", "#..", "#..", "###"], "M": ["#.#", "###", "#.#", "#.#", "#.#"],
    "O": ["###", "#.#", "#.#", "#.#", "###"], "P": ["##.", "#.#", "##.", "#..", "#.."],
    "R": ["##.", "#.#", "##.", "#.#", "#.#"], "S": [".##", "#..", ".#.", "..#", "##."],
    "T": ["###", ".#.", ".#.", ".#.", ".#."], "U": ["#.#", "#.#", "#.#", "#.#", "###"],
    "X": ["#.#", "#.#", ".#.", "#.#", "#.#"], "Y": ["#.#", "#.#", ".#.", ".#.", ".#."],
    " ": ["...", "...", "...", "...", "..."],
}

# 5x7, drawn for this request.
FONT5 = {
    "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
    "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
    "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
    "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
    "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "I": ["###", ".#.", ".#.", ".#.", ".#.", ".#.", "###"],
    "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
    "L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
    "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
    "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
    "P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
    "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
    "S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
    "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
    "U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
    "X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
    "Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
    " ": ["...", "...", "...", "...", "...", "...", "..."],
}


def text_mask(s, font, spacing=1):
    """A boolean HxW mask of `s` set in `font`."""
    glyphs = [font[ch] for ch in s]
    h = len(glyphs[0])
    w = sum(len(g[0]) for g in glyphs) + spacing * (len(glyphs) - 1)
    m = np.zeros((h, w), dtype=bool)
    x = 0
    for g in glyphs:
        for y, row in enumerate(g):
            for dx, ch in enumerate(row):
                if ch == "#":
                    m[y, x + dx] = True
        x += len(g[0]) + spacing
    return m


def mask_up(m, k):
    return np.repeat(np.repeat(m, k, axis=0), k, axis=1)


def paint_mask(img, m, x, y, c):
    h, w = img.shape[:2]
    ys, xs = np.nonzero(m)
    for my, mx in zip(ys, xs):
        px(img, x + int(mx), y + int(my), c)


# ---------------------------------------------------------------- build, verify, preview

def composite(frame, opacities=None):
    """What the engine should show for a frame: its layers source-over, bottom first."""
    h, w = frame[0][1].shape[:2]
    out = blank(w, h)
    for name, img in frame:
        over(out, img, (opacities or {}).get(name, 255))
    return out


def _stamps(img, tile=16):
    """SpriteStamp lines for every tile of `img` that holds a pixel, cropped to its content."""
    h, w = img.shape[:2]
    lines = []
    for ty in range(0, h, tile):
        for tx in range(0, w, tile):
            t = img[ty:ty + tile, tx:tx + tile]
            ys, xs = np.nonzero(t[..., 3])
            if len(ys) == 0:
                continue
            y0, y1, x0, x1 = ys.min(), ys.max(), xs.min(), xs.max()
            part = t[y0:y1 + 1, x0:x1 + 1]
            hexs = part.reshape(-1, 4).tobytes().hex().upper()
            lines.append(f"SpriteStamp({tx + x0}, {ty + y0}, 1, {part.shape[1]}, {part.shape[0]}, {hexs})")
    return lines


def script_for(frames, duration_ms, palette=None, palette_name=None, opacities=None):
    h, w = frames[0][0][1].shape[:2]
    names = [n for n, _ in frames[0]]
    L = [f"NewDocument({w}, {h})"]
    if palette:
        L.append(f"NewPalette({palette_name})")
        L += [f"AddPaletteColor({c.upper() if len(c) == 9 else c.upper() + 'FF'})" for c in palette]
    for i, (name, img) in enumerate(frames[0]):
        if i > 0:
            L.append("AddLayer()")
        L.append(f"RenameLayer({i}, {name})")
        if opacities and name in opacities:
            L.append(f"SetLayerOpacity({i}, {opacities[name]})")
        L += _stamps(img)
    for f in range(1, len(frames)):
        assert [n for n, _ in frames[f]] == names, f"frame {f}: layer names differ"
        L.append(f"DuplicateFrame({f - 1})")
        for i, (name, img) in enumerate(frames[f]):
            if not np.array_equal(img, frames[f - 1][i][1]):
                L.append(f"SetActiveLayer({i})")
                L.append(f"ClearLayers({i})")
                L += _stamps(img)
    L.append(f"SetFrameDurations(0-{len(frames) - 1}, {duration_ms})")
    L.append("SetLoopMode(Loop)")
    L.append("SetActiveFrame(0)")
    L.append(f"SetActiveLayer({len(names) - 1})")
    return "\n".join(L) + "\n"


def build(slug, frames, duration_ms, palette=None, palette_name=None, opacities=None):
    """Write out/<slug>.mkpx through the engine, verify it, and write the previews."""
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(WORK, exist_ok=True)
    script = os.path.join(WORK, f"{slug}.txt")
    with open(script, "w", newline="\n") as fh:
        fh.write(script_for(frames, duration_ms, palette, palette_name, opacities))
    rel_out = f"out/{slug}.mkpx"
    r = subprocess.run([MKPX, "run", script, "assert.roundtrip.bytes", f"save:{rel_out}"],
                       cwd=HERE, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{slug}: mkpx build failed ({r.returncode})\n{r.stdout[-2000:]}\n{r.stderr[-2000:]}")
    # Load the saved file back and let the engine render every frame.
    probes = [f"render:{f}:work/{slug}-{f:03d}.png" for f in range(len(frames))]
    r = subprocess.run([MKPX, "load", rel_out, "state"] + probes, cwd=HERE, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{slug}: mkpx load failed ({r.returncode})\n{r.stderr[-2000:]}")
    worst = 0
    shots = []
    for f, frame in enumerate(frames):
        got = np.array(Image.open(os.path.join(WORK, f"{slug}-{f:03d}.png")).convert("RGBA")).astype(int)
        want = composite(frame, opacities).astype(int)
        worst = max(worst, int(np.abs(got - want).max()))
        shots.append(Image.fromarray(got.astype(np.uint8), "RGBA"))
    if worst > 2:
        sys.exit(f"{slug}: engine render differs from the design by {worst} levels")
    # Previews, made from the ENGINE's renders: an animated lossless WebP at native size and a
    # 4x still of frame 0.
    shots[0].save(os.path.join(OUT, f"{slug}.webp"), save_all=True, append_images=shots[1:],
                  duration=duration_ms, loop=0, lossless=True, method=6)
    w, h = shots[0].size
    shots[0].resize((w * 4, h * 4), Image.NEAREST).save(os.path.join(OUT, f"{slug}-frame1-4x.png"))
    size = os.path.getsize(os.path.join(HERE, rel_out))
    wsize = os.path.getsize(os.path.join(OUT, f"{slug}.webp"))
    print(f"{slug}: {w}x{h}, {len(frames)} frames x {duration_ms} ms, {len(frames[0])} layers, "
          f".mkpx {size} bytes, preview WebP {wsize} bytes, max render difference {worst}")


def sheet(frames, picks, scale, path, opacities=None, cols=4):
    """A contact sheet of the Python composites of some frames (for looking at while drawing)."""
    tiles = [Image.fromarray(composite(frames[f], opacities), "RGBA") for f in picks]
    w, h = tiles[0].size
    rows = (len(tiles) + cols - 1) // cols
    out = Image.new("RGBA", (cols * (w * scale + 4), rows * (h * scale + 4)), (40, 40, 40, 255))
    for i, t in enumerate(tiles):
        out.paste(t.resize((w * scale, h * scale), Image.NEAREST),
                  ((i % cols) * (w * scale + 4) + 2, (i // cols) * (h * scale + 4) + 2))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    out.save(path)
