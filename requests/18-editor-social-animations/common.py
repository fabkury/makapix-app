"""Request 18, shared parts: colors, the title and caption every animation carries, previews."""
import os

from kit import SIZE, Px

HERE = os.path.dirname(os.path.abspath(__file__))
BG = "#17171C"
PANEL = "#2B2B35"
LINE = "#3A3A46"
TEXT = "#E8E8F0"
DIM = "#8A8A99"
SKY = "#7DB4E8"
CHECK_A = "#D2D2DA"
CHECK_B = "#E6E6EC"
INK = "#2A1B3D"


def ease(k):
    k = max(0.0, min(1.0, k))
    return k * k * (3 - 2 * k)


def background(c=BG):
    return Px().rect(0, 0, SIZE - 1, SIZE - 1, c)


def title(c=TEXT, shadow="#0C0C10"):
    return Px().text("latin_pixellari", "Makapix Editor", 64, 4, c, align="center", shadow=(1, 1, shadow))


def caption(s, c=SKY, shadow="#0C0C10"):
    return Px().text("latin_pixoid_sans", s, 64, 115, c, align="center", shadow=(1, 1, shadow))


def checker(p, x0, y0, x1, y1, cell=4):
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            p.put(x, y, CHECK_A if ((x - x0) // cell + (y - y0) // cell) % 2 else CHECK_B)
    return p


def preview(name, frames, pick=None, scale=2, cols=6):
    """A contact sheet of the generator's own frames (no engine), for a look before building."""
    from PIL import Image
    pick = list(range(len(frames))) if pick is None else pick
    rows = (len(pick) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (SIZE + 2), rows * (SIZE + 2)), (255, 0, 255))
    for n, f in enumerate(pick):
        im = Image.new("RGB", (SIZE, SIZE))
        px = im.load()
        for _, layer in frames[f][1]:
            for (x, y), c in layer.flat().items():
                px[x, y] = tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))
        sheet.paste(im, (n % cols * (SIZE + 2), n // cols * (SIZE + 2)))
    sheet = sheet.resize((sheet.width * scale, sheet.height * scale), Image.NEAREST)
    out = os.path.join(os.environ.get("PREVIEW_DIR", HERE), name + "-preview.png")
    sheet.save(out)
    return out
