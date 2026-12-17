"""Request 17: write the action scripts of the three animations about the Curve tool.

    python make_scripts.py [name ...]       # writes whale.txt, coaster.txt, neon.txt
    python make_scripts.py --build          # also runs mkpx, which writes the three .mkpx files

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
    "whale": ("one line becomes a whale", "curve-tool-one-line-whale.mkpx"),
    "coaster": ("the curve coaster", "curve-tool-coaster.mkpx"),
    "neon": ("the neon loop", "curve-tool-neon-loop.mkpx"),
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
            subprocess.run([MKPX, "run", name + ".txt", "save:" + file, "assert.roundtrip.bytes"], cwd=HERE, check=True)


if __name__ == "__main__":
    main()
