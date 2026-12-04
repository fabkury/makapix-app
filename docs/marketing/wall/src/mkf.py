"""Readers for the app's own bundled assets: the Text tool's bitmap fonts (.mkf, format in
tools/fonts/build_fonts.py) and the Emoji tool's sprites (emoji.bin, tools/emoji/build_emoji.py).
The campaign's pixel type and its font and emoji walls are drawn from these files, so what the
slides show is what the Editor ships."""
import json
import struct
from functools import lru_cache
from pathlib import Path

from PIL import Image

REPO = Path(__file__).resolve().parents[4]
FONT_DIR = REPO / "app/assets/pixel_fonts"
EMOJI_DIR = REPO / "app/assets/emoji"


class Font:
    def __init__(self, path):
        b = Path(path).read_bytes()
        assert b[:4] == b"MKPF" and b[4] == 1, path
        self.flags = b[5]
        self.px, self.ascent, self.descent, self.gap = struct.unpack_from("<Hhhh", b, 6)
        n, k, _nbytes = struct.unpack_from("<III", b, 16)
        o = 28
        cps = struct.unpack_from(f"<{n}I", b, o); o += 4 * n
        adv = b[o:o + n]; o += n
        xoff = struct.unpack_from(f"<{n}b", b, o); o += n
        top = struct.unpack_from(f"<{n}b", b, o); o += n
        w = b[o:o + n]; o += n
        h = b[o:o + n]; o += n
        kl = struct.unpack_from(f"<{k}I", b, o); o += 4 * k
        kr = struct.unpack_from(f"<{k}I", b, o); o += 4 * k
        ka = struct.unpack_from(f"<{k}b", b, o); o += k
        self.kern = {(kl[i], kr[i]): ka[i] for i in range(k)}
        self.glyphs = {}
        for i in range(n):
            size = (w[i] * h[i] + 7) // 8
            self.glyphs[cps[i]] = (adv[i], xoff[i], top[i], w[i], h[i], b[o:o + size])
            o += size

    def has(self, ch):
        return ord(ch) in self.glyphs


class Face:
    """A font as the manifest lists it: one or more layers, looked up in order."""

    def __init__(self, entry):
        self.entry = entry
        self.name = entry["name"]
        self.px = entry["px"]
        self.layers = [Font(FONT_DIR / f) for f in entry["files"]]
        self.ascent = max(l.ascent for l in self.layers)
        self.descent = max(l.descent for l in self.layers)

    def glyph(self, ch):
        if ch == " ":       # a no-break space is drawn as a space (French puts one before a colon)
            ch = " "
        for l in self.layers:
            g = l.glyphs.get(ord(ch))
            if g:
                return g, l
        return None, None

    def covers(self, text):
        return all(self.glyph(c)[0] for c in text if c not in "  ")

    def cells(self, text, spacing=0):
        """The set of ON pixels of one line of text, as (x, y) with y = 0 at the line top,
        plus the (width, height) of the tight box they are shifted into."""
        pts, x, prev = set(), 0, None
        for ch in text:
            g, layer = self.glyph(ch)
            if g is None:
                x += max(2, self.px // 2)
                prev = None
                continue
            adv, xo, top, w, h, bits = g
            if prev is not None:
                x += layer.kern.get((prev, ord(ch)), 0)
            for i in range(w * h):
                if bits[i // 8] >> (i % 8) & 1:
                    pts.add((x + xo + i % w, self.ascent - top + i // w))
            x += adv + spacing
            prev = ord(ch)
        if not pts:
            return set(), (0, 0)
        x0 = min(p[0] for p in pts); y0 = min(p[1] for p in pts)
        x1 = max(p[0] for p in pts); y1 = max(p[1] for p in pts)
        return {(px - x0, py - y0) for px, py in pts}, (x1 - x0 + 1, y1 - y0 + 1)

    def image(self, text, color=(255, 255, 255, 255), spacing=0):
        pts, (w, h) = self.cells(text, spacing)
        im = Image.new("RGBA", (max(w, 1), max(h, 1)), (0, 0, 0, 0))
        for p in pts:
            im.putpixel(p, color)
        return im


@lru_cache(None)
def manifest():
    return json.loads((FONT_DIR / "fonts.json").read_text(encoding="utf-8"))


@lru_cache(None)
def faces():
    return [Face(e) for e in manifest()["fonts"]]


@lru_cache(None)
def face(font_id):
    for f in faces():
        if f.entry["id"] == font_id:
            return f
    raise KeyError(font_id)


@lru_cache(None)
def emoji():
    """[(code point string, group id, RGBA image)] in picker order."""
    b = (EMOJI_DIR / "emoji.bin").read_bytes()
    assert b[:4] == b"MKEM" and b[4] == 1
    n = struct.unpack_from("<H", b, 6)[0]
    meta = json.loads((EMOJI_DIR / "emoji.json").read_text(encoding="utf-8"))
    out, o = [], 8
    for _ in range(n):
        w, h = b[o], b[o + 1]
        out.append(Image.frombytes("RGBA", (w, h), b[o + 2:o + 2 + w * h * 4]))
        o += 2 + w * h * 4
    return out, meta


if __name__ == "__main__":
    fs = faces()
    print(len(fs), "faces")
    ims, meta = emoji()
    print(len(ims), "emoji", {im.size for im in ims}, list(meta.keys()) if isinstance(meta, dict) else type(meta))
