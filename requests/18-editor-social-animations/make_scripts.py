"""Request 18: write the action scripts of the six animations about the Makapix Editor.

    python make_scripts.py [name ...]       # writes layers.txt, onion.txt, ...
    python make_scripts.py --build          # also runs mkpx (the .mkpx files) and render_webp.py

The scripts are plain Makapix Editor DSL, 128 x 128. Each frame is a stack of named layers, and a
layer with nothing on it is left out. The engine paints every pixel.
"""
import importlib
import os
import subprocess
import sys

import kit

HERE = os.path.dirname(os.path.abspath(__file__))
MKPX = os.path.join(HERE, "..", "..", "target", "release", "mkpx.exe")
FILES = {
    "layers": ("layers pulled apart", "makapix-editor-layers-pulled-apart"),
    "onion": ("the onion-skin walk", "makapix-editor-onion-skin-walk"),
    "mirror": ("the mirror mandala", "makapix-editor-mirror-mandala"),
    "palette": ("the palette swap", "makapix-editor-palette-swap"),
    "typer": ("the Text tool", "makapix-editor-text-tool"),
    "dither": ("the dither sunset", "makapix-editor-dither-sunset"),
}


def main():
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    for name, (title, file) in FILES.items():
        if only and name not in only:
            continue
        frames = importlib.import_module(name).frames()
        with open(os.path.join(HERE, name + ".txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(kit.write_script(title, frames))
        layers = [sum(1 for _, l in stack if l) for _, stack in frames]
        print(f"{name}: {len(frames)} frames, {sum(d for d, _ in frames)} ms, {min(layers)} to {max(layers)} layers a frame")
        if "--build" in sys.argv:
            subprocess.run([MKPX, "run", name + ".txt", "save:" + file + ".mkpx", "assert.roundtrip.bytes"], cwd=HERE, check=True)
            subprocess.run([sys.executable, "render_webp.py", file + ".mkpx"], cwd=HERE, check=True)


if __name__ == "__main__":
    main()
