#!/usr/bin/env python3
"""Engine-rendered demo art for the Wall campaign.

Every PNG here is a real engine render: this script writes mkpx DSL, runs the release `mkpx`
CLI, and keeps the `render` probe's output. Run from the repo root:

    cargo build -p makapix-cli --release
    python docs/marketing/wall/src/gen_walls.py [group ...]

Groups: patterns dithers gradients brushes sizes symmetry wrap iso blend (default: all).
Output: docs/marketing/wall/art/<group>/*.png plus art/index.json (what each file is).
"""
import json
import math
import subprocess
import sys
from pathlib import Path

from PIL import Image

import kit

HERE = Path(__file__).resolve().parent
REPO = kit.REPO
ART = kit.ART.relative_to(REPO)          # the palette (WALL_THEME) picks the folder: see kit.py
TMP = Path("docs/marketing/wall/src/_dsl")
MKPX = Path("target/release/mkpx.exe")

INK, PAPER, YELLOW, RED, VIOLET, MINT, BLUE, PINK, ORANGE, TEAL = (
    getattr(kit, k) + "FF" for k in ("INK", "PAPER", "YELLOW", "RED", "VIOLET", "MINT", "BLUE", "PINK",
                                    "ORANGE", "TEAL"))

INDEX = {}


def run(name, lines, w=None):
    """Runs a DSL script and renders frame 0 to art/<name>.png (recompressed)."""
    TMP.mkdir(parents=True, exist_ok=True)
    out = ART / f"{name}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    script = TMP / (name.replace("/", "_") + ".txt")
    script.write_text("\n".join(lines) + "\n", encoding="utf-8")
    r = subprocess.run([str(MKPX), "run", str(script), f"render:0:{out.as_posix()}:1"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        raise SystemExit(f"{name}: mkpx exit {r.returncode}")
    Image.open(out).save(out, optimize=True)  # mkpx writes uncompressed PNGs
    return out


def tile_hex(w, h, on):
    v = 0
    for y in range(h):
        for x in range(w):
            if on(x, y):
                v |= 1 << (y * w + x)
    return f"{v:0{(w * h + 3) // 4}x}"


# ------------------------------------------------------------------ patterns

def bayer_matrix(n):
    m = [[0, 2], [3, 1]]
    while len(m) < n:
        k = len(m)
        out = [[0] * (2 * k) for _ in range(2 * k)]
        for y in range(k):
            for x in range(k):
                v = 4 * m[y][x]
                out[y][x], out[y][x + k], out[y + k][x], out[y + k][x + k] = v, v + 2, v + 3, v + 1
        m = out
    return m


def catalog():
    """The 45 tiles of app/lib/editor/patterns/patterns_catalog.dart, in page order:
    (id, family, w, h, on(x, y))."""
    b4, b8 = bayer_matrix(4), bayer_matrix(8)
    out = []
    for lv in (1, 2, 3):
        out.append((f"bayer.{lv}/64", "bayer", 8, 8, lambda x, y, lv=lv: b8[y][x] < lv))
    for lv in range(1, 16):
        out.append((f"bayer.{lv}/16", "bayer", 4, 4, lambda x, y, lv=lv: b4[y][x] < lv))
    for lv in (61, 62, 63):
        out.append((f"bayer.{lv}/64", "bayer", 8, 8, lambda x, y, lv=lv: b8[y][x] < lv))
    for p in (2, 3, 4):
        out.append((f"lines.h{p}", "lines", 1, p, lambda x, y: y == 0))
        out.append((f"lines.v{p}", "lines", p, 1, lambda x, y: x == 0))
    for p in (3, 4, 8):
        out.append((f"diag.up{p}", "diagonals", p, p, lambda x, y, p=p: (x + y) % p == 0))
        out.append((f"diag.down{p}", "diagonals", p, p, lambda x, y, p=p: (x - y) % p == 0))
        out.append((f"cross{p}", "diagonals", p, p,
                    lambda x, y, p=p: (x + y) % p == 0 or (x - y) % p == 0))
    out.append(("dots3", "dots", 3, 3, lambda x, y: x == 0 and y == 0))
    for p in (3, 4, 8):
        out.append((f"grid{p}", "dots", p, p, lambda x, y: x == 0 or y == 0))

    def mortar(bw, bh):
        return lambda x, y: y % bh == 0 or (x + (bw // 2 if (y // bh) % 2 else 0)) % bw == 0
    out.append(("bricks4x2", "dots", 4, 4, mortar(4, 2)))
    out.append(("bricks8x4", "dots", 8, 8, mortar(8, 4)))
    for c in (2, 3, 4):
        out.append((f"checker{c}", "dots", 2 * c, 2 * c, lambda x, y, c=c: (x // c + y // c) % 2 == 0))
    assert len(out) == 45, len(out)
    return out


def gen_patterns():
    """Each catalog tile, Bucket-filled through the pattern gate on a 24x24 canvas (24 is a
    whole number of every tile period: 2, 3, 4, 6, 8)."""
    items = []
    for i, (pid, fam, w, h, on) in enumerate(catalog()):
        name = f"patterns/{i:02d}"
        run(name, ["NewDocument(24, 24)", "SelectTool(Bucket)",
                   f"SetPattern({w},{h},{tile_hex(w, h, on)})",
                   f"SetPrimaryColor({INK})", "Tap(12,12)"])
        items.append({"file": name + ".png", "id": pid, "family": fam})
    INDEX["patterns"] = items


# ------------------------------------------------------------------ gradients

DITHERS = [("0", "SMOOTH"), ("2", "BAYER 2"), ("4", "BAYER 4"), ("8", "BAYER 8"),
           ("blue", "BLUE NOISE"), ("halftone4", "HALFTONE 4"), ("halftone8", "HALFTONE 8"),
           ("hlines2", "LINES H2"), ("hlines4", "LINES H4"), ("hlines8", "LINES H8"),
           ("vlines2", "LINES V2"), ("vlines4", "LINES V4"), ("vlines8", "LINES V8"),
           ("diag4", "DIAGONAL 4"), ("diag8", "DIAGONAL 8"), ("noise", "WHITE NOISE"),
           ("ign", "INTERLEAVED")]


def gen_dithers():
    items = []
    for tok, label in DITHERS:
        name = f"dithers/{tok}"
        run(name, ["NewDocument(96, 16)", "SelectTool(Gradient)", "SetGradientType(Linear)",
                   f"SetGradientStops([{INK}@0, {MINT}@1])", f"SetGradientDither({tok})",
                   "Stroke([(0,8),(95,8)])"])
        items.append({"file": name + ".png", "token": tok, "label": label})
    INDEX["dithers"] = items


SUNSET = ["#1B1440FF", "#3B2A8CFF", "#7C5CFFFF", "#FF77B7FF", "#FF5A3CFF", "#FF9A1FFF",
          "#FFD21FFF", "#F5F0E6FF"]


def gen_gradients():
    stops = ", ".join(f"{c}@{i / 7:.3f}" for i, c in enumerate(SUNSET))
    items = []
    for mode, a, b in [("Linear", (0, 0), (47, 47)), ("Reflected", (24, 24), (47, 47)),
                       ("Radial", (24, 24), (47, 40)), ("Diamond", (24, 24), (47, 24)),
                       ("Conical", (24, 24), (24, 0))]:
        for dith in ("0", "4"):
            name = f"gradients/{mode.lower()}_{dith}"
            run(name, ["NewDocument(48, 48)", "SelectTool(Gradient)", f"SetGradientType({mode})",
                       f"SetGradientStops([{stops}])", f"SetGradientDither({dith})",
                       f"Stroke([({a[0]},{a[1]}),({b[0]},{b[1]})])"])
            items.append({"file": name + ".png", "mode": mode, "dither": dith})
    INDEX["gradients"] = items


# ------------------------------------------------------------------ brushes

def wave(w, h, margin=7, turns=1.0, n=40):
    pts = []
    for i in range(n + 1):
        t = i / n
        x = margin + t * (w - 1 - 2 * margin)
        y = (h - 1) / 2 + math.sin(t * math.tau * turns) * (h / 2 - margin)
        pts.append((round(x), round(y)))
    out = [pts[0]]
    for p in pts[1:]:
        if p != out[-1]:
            out.append(p)
    return "[" + ",".join(f"({x},{y})" for x, y in out) + "]"


def stripes(w, h, colors):
    """A backing picture for the brushes that change what is already drawn."""
    lines = ["SelectTool(Line)", "SetLineWidth(1)", "SetAA(false)"]
    bw = w / len(colors)
    for i, c in enumerate(colors):
        lines.append(f"SetPrimaryColor({c})")
        x0, x1 = round(i * bw), round((i + 1) * bw) - 1
        for y in range(h):
            lines.append(f"Stroke([({x0},{y}),({x1},{y})])")
    return lines


def gen_brushes():
    W, H = 64, 32
    path = wave(W, H)
    items = []

    def card(key, label, lines):
        run(f"brushes/{key}", [f"NewDocument({W}, {H})", "SetSeed(7)"] + lines)
        items.append({"file": f"brushes/{key}.png", "key": key, "label": label})

    col = f"SetPrimaryColor({INK})"
    card("pencil", "PENCIL", ["SelectTool(Pencil)", "SetPixelPerfect(true)", "SetBrushSize(1)", col, f"Stroke({path})"])
    card("brush", "BRUSH", ["SelectTool(Brush)", "SetBrushShape(Round)", "SetBrushSize(7)", "SetAA(false)", col, f"Stroke({path})"])
    card("brush_aa", "BRUSH + AA", ["SelectTool(Brush)", "SetBrushShape(Round)", "SetBrushSize(7)", "SetAA(true)", col, f"Stroke({path})"])
    card("brush_sq", "SQUARE", ["SelectTool(Brush)", "SetBrushShape(Square)", "SetBrushSize(5)", "SetAA(false)", col, f"Stroke({path})"])
    card("air_dots", "AIRBRUSH DOTS", ["SelectTool(Airbrush)", "SetBrushSize(12)", "SetIntensity(120)", col] + [f"Stroke({path})"] * 2)
    card("air_soft", "AIRBRUSH SOFT", ["SelectTool(AirbrushSoft)", "SetBrushSize(12)", "SetIntensity(140)", col, f"Stroke({path})"])
    card("air_mist", "AIRBRUSH MIST", ["SelectTool(AirbrushMist)", "SetBrushSize(12)", "SetIntensity(160)", col] + [f"Stroke({path})"] * 3)
    b4 = bayer_matrix(4)
    card("pattern", "PATTERN", ["SelectTool(Brush)", "SetBrushShape(Round)", "SetBrushSize(11)", "SetAA(false)",
                               f"SetPattern(4,4,{tile_hex(4, 4, lambda x, y: b4[y][x] < 8)})", col, f"Stroke({path})"])
    card("pattern_hatch", "CROSSHATCH", ["SelectTool(Brush)", "SetBrushShape(Round)", "SetBrushSize(11)", "SetAA(false)",
                                        f"SetPattern(4,4,{tile_hex(4, 4, lambda x, y: (x + y) % 4 == 0 or (x - y) % 4 == 0)})",
                                        col, f"Stroke({path})"])
    back = stripes(W, H, [VIOLET, BLUE, TEAL, MINT, YELLOW, ORANGE, RED, PINK])
    card("eraser", "ERASER", back + ["SelectTool(Eraser)", "SetBrushShape(Round)", "SetBrushSize(7)", "SetEraseIntensity(255)", f"Stroke({path})"])
    card("eraser_soft", "SOFT ERASER", back + ["SelectTool(Eraser)", "SetBrushShape(Round)", "SetBrushSize(9)", "SetAA(true)", "SetEraseIntensity(120)", f"Stroke({path})"])
    dark = stripes(W, H, ["#3B2A8CFF", "#17378FFF", "#0B6468FF", "#136B4CFF", "#8A6E00FF", "#8A4E06FF", "#8F2412FF", "#8C2A5CFF"])
    card("dodge", "DODGE", dark + ["SelectTool(Dodge)", "SetBrushSize(9)", "SetIntensity(150)", f"Stroke({path})"])
    card("burn", "BURN", back + ["SelectTool(Burn)", "SetBrushSize(9)", "SetIntensity(110)", f"Stroke({path})"])
    fine = stripes(W, H, [INK, PAPER] * 16)
    card("blur", "BLUR", fine + ["SelectTool(Blur)", "SetBrushShape(Round)", "SetBrushSize(13)", "SetAA(true)", "SetIntensity(140)", f"Stroke({path})"])
    INDEX["brushes"] = items


def gen_sizes():
    """One dab at each size: a stamp is exactly Size pixels wide (ADR 0036)."""
    sizes = [1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16, 24, 32, 48, 64]
    for shape in ("Round", "Square"):
        gap, x, lines, marks = 4, 3, [], []
        H = 70
        for s in sizes:
            lo = (s - 1) // 2
            cx = x + lo
            lines += [f"SetBrushSize({s})", f"Tap({cx},{H - 3 - (s - s // 2)})"]
            marks.append({"size": s, "x": x, "w": s})
            x += s + gap
        W = x
        run(f"sizes/{shape.lower()}", [f"NewDocument({W}, {H})", "SelectTool(Brush)", f"SetBrushShape({shape})",
                                     "SetAA(false)", f"SetPrimaryColor({INK})"] + lines)
        INDEX[f"sizes_{shape.lower()}"] = {"file": f"sizes/{shape.lower()}.png", "w": W, "h": H, "marks": marks}


# ------------------------------------------------------------------ symmetry, wrap, iso

def gen_symmetry():
    """A few strokes under four-way symmetry."""
    lines = ["NewDocument(48, 48)", "SetSymmetry(both)", "SelectTool(Brush)", "SetBrushShape(Round)", "SetAA(false)"]
    strokes = [
        (VIOLET, 3, [(23, 23), (23, 4)]),
        (VIOLET, 3, [(23, 23), (4, 23)]),
        (PINK, 2, [(23, 14), (16, 7), (16, 3)]),
        (PINK, 2, [(14, 23), (7, 16), (3, 16)]),
        (BLUE, 2, [(20, 20), (9, 9)]),
        (MINT, 2, [(9, 9), (9, 4)]),
        (MINT, 2, [(9, 9), (4, 9)]),
        (YELLOW, 3, [(12, 18), (12, 18)]),
        (YELLOW, 3, [(18, 12), (18, 12)]),
        (RED, 4, [(23, 23), (23, 23)]),
    ]
    for c, s, pts in strokes:
        lines += [f"SetPrimaryColor({c})", f"SetBrushSize({s})",
                  "Stroke([" + ",".join(f"({x},{y})" for x, y in pts) + "])"]
    run("symmetry/both", lines)
    INDEX["symmetry"] = {"file": "symmetry/both.png"}


def gen_wrap():
    """A tile drawn with the Wrap tool on: strokes that leave one edge come back on the other,
    so the tile repeats without a seam."""
    lines = ["NewDocument(32, 32)", "SelectTool(Bucket)", f"SetPrimaryColor({BLUE})", "Tap(1,1)",
             "SetWrapMode(both)", "SelectTool(Brush)", "SetBrushShape(Round)", "SetAA(false)"]
    for c, s, pts in [
        (TEAL, 5, [(-6, 10), (6, 4), (16, 10), (26, 4), (38, 10)]),
        (PAPER, 2, [(-6, 12), (6, 6), (16, 12), (26, 6), (38, 12)]),
        (TEAL, 5, [(-6, 26), (6, 20), (16, 26), (26, 20), (38, 26)]),
        (PAPER, 2, [(-6, 28), (6, 22), (16, 28), (26, 22), (38, 28)]),
        (YELLOW, 3, [(16, 18), (16, 18)]),
        (YELLOW, 3, [(0, 2), (0, 2)]),
        (PINK, 2, [(30, 16), (34, 16)]),
    ]:
        lines += [f"SetPrimaryColor({c})", f"SetBrushSize({s})",
                  "Stroke([" + ",".join(f"({x},{y})" for x, y in pts) + "])"]
    run("wrap/tile", lines)
    INDEX["wrap"] = {"file": "wrap/tile.png"}


def gen_iso():
    """Isometric boxes from the Line tool on the three iso axes (vertical, or a 2:1 slope)."""
    lines = ["NewDocument(64, 48)", "SelectTool(Line)", "SetLineWidth(1)", "SetAA(false)"]

    def box(ox, oy, a, b, hgt, top, left, right):
        # top face corners: back, right, front, left (2:1 slopes)
        back = (ox, oy)
        rgt = (ox + a, oy + a // 2)
        lft = (ox - b, oy + b // 2)
        frt = (ox + a - b, oy + (a + b) // 2)
        segs = [(back, rgt), (back, lft), (rgt, frt), (lft, frt),
                (lft, (lft[0], lft[1] + hgt)), (frt, (frt[0], frt[1] + hgt)), (rgt, (rgt[0], rgt[1] + hgt)),
                ((lft[0], lft[1] + hgt), (frt[0], frt[1] + hgt)), ((frt[0], frt[1] + hgt), (rgt[0], rgt[1] + hgt))]
        out = [f"SetPrimaryColor({INK})"]
        for (x0, y0), (x1, y1) in segs:
            out.append(f"Stroke([({x0},{y0}),({x1},{y1})])")
        out += ["SelectTool(Bucket)", "SetContiguous(true)",
                f"SetPrimaryColor({top})", f"Tap({ox + (a - b) // 2},{oy + (a + b) // 4})",
                f"SetPrimaryColor({left})", f"Tap({(lft[0] + frt[0]) // 2},{(lft[1] + frt[1]) // 2 + hgt // 2})",
                f"SetPrimaryColor({right})", f"Tap({(rgt[0] + frt[0]) // 2},{(rgt[1] + frt[1]) // 2 + hgt // 2})",
                "SelectTool(Line)"]
        return out

    lines += box(24, 4, 20, 20, 14, YELLOW, ORANGE, RED)
    lines += box(53, 27, 9, 9, 7, MINT, TEAL, BLUE)
    run("iso/boxes", lines)
    INDEX["iso"] = {"file": "iso/boxes.png"}


def gen_blend():
    """Two layers, one result per blend mode."""
    modes = ["Normal", "Multiply", "Screen", "Overlay", "Darken", "Lighten", "Addition",
             "Subtract", "Difference", "Exclusion", "HardLight"]
    items = []
    stops = ", ".join(f"{c}@{i / 3:.3f}" for i, c in enumerate([VIOLET, PINK, ORANGE, YELLOW]))
    for m in modes:
        name = f"blend/{m.lower()}"
        run(name, ["NewDocument(32, 32)", "SelectTool(Gradient)", "SetGradientType(Linear)",
                   f"SetGradientStops([{stops}])", "Stroke([(0,0),(31,31)])",
                   "AddLayer()", "SelectTool(Gradient)", "SetGradientType(Radial)",
                   f"SetGradientStops([{PAPER}@0, {TEAL}@0.55, {INK}@1])", "Stroke([(16,16),(16,-4)])",
                   f"SetLayerBlend(1, {m})"])
        items.append({"file": name + ".png", "mode": m})
    INDEX["blend"] = items


GROUPS = {"patterns": gen_patterns, "dithers": gen_dithers, "gradients": gen_gradients,
          "brushes": gen_brushes, "sizes": gen_sizes, "symmetry": gen_symmetry, "wrap": gen_wrap,
          "iso": gen_iso, "blend": gen_blend}

if __name__ == "__main__":
    import os
    os.chdir(REPO)
    picks = sys.argv[1:] or list(GROUPS)
    idx_path = ART / "index.json"
    if idx_path.exists():
        INDEX.update(json.loads(idx_path.read_text(encoding="utf-8")))
    for g in picks:
        GROUPS[g]()
        print("ok", g)
    ART.mkdir(parents=True, exist_ok=True)
    idx_path.write_text(json.dumps(INDEX, indent=1), encoding="utf-8")
