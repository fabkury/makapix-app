"""Build the three animations of request 27. Run from anywhere: `python make.py [tree|cabin|sleigh]`.

Needs the engine's harness: `cargo build -p makapix-cli --release` at the repository root.
Writes `out/<name>.mkpx` (the deliverables), `out/<name>.webp` and `out/<name>-frame1-4x.png`
(previews made from the engine's own renders of the saved file).
"""
import sys

import numpy as np

import cabin
import kit
import sleigh
import tree

PIECES = {
    "tree": ("merry-christmas-pixel-tree", tree, "Pixel tree"),
    "cabin": ("merry-christmas-cabin", cabin, "Cabin in the snow"),
    "sleigh": ("merry-christmas-sleigh", sleigh, "Sleigh over the moon"),
}

if __name__ == "__main__":
    for key in (sys.argv[1:] or list(PIECES)):
        slug, mod, palette_name = PIECES[key]
        frames = mod.frames(mod.N + 1)
        # The loop closes: what would be drawn one frame past the end is frame 1 again.
        for (name, a), (_, b) in zip(frames[mod.N], frames[0]):
            assert np.array_equal(a, b), f"{key}: layer '{name}' does not loop"
        kit.build(slug, frames[:mod.N], mod.MS, palette=mod.PALETTE, palette_name=palette_name)
