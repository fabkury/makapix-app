"""Request 15: write the action scripts of the three animations about the Makapix Editor.

    python make_scripts.py            # writes draw.txt, parade.txt, pocket.txt
    python make_scripts.py --preview  # also writes preview-*.png contact sheets (needs Pillow)

The scripts are plain Makapix Editor DSL, 128 x 128. Build each one with the engine's CLI:

    mkpx run draw.txt    save:makapix-editor-a-drawing-draws-itself.mkpx  assert.roundtrip
    mkpx run parade.txt  save:makapix-editor-tool-parade.mkpx             assert.roundtrip
    mkpx run pocket.txt  save:makapix-editor-pocket-studio.mkpx           assert.roundtrip

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel: rectangle fills for the art, and one `MaskStamp` (the Text tool's own verb)
for each piece of writing, set in the app's bundled fonts (`kit.py` reads the `.mkf` files).
"""
import os
import sys

import kit

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    import draw
    import parade
    import pocket
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    for name, title, mod in (("draw", "a drawing draws itself", draw), ("parade", "the tool parade", parade), ("pocket", "the pocket studio", pocket)):
        if only and name not in only:
            continue
        frames = mod.frames()
        with open(os.path.join(HERE, name + ".txt"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(kit.write_script(title, frames))
        total = sum(d for d, _ in frames)
        layers = [sum(1 for _, l in stack if l) for _, stack in frames]
        print(f"{name}: {len(frames)} frames, {total} ms, {min(layers)} to {max(layers)} layers a frame")
        if "--preview" in sys.argv:
            kit.preview(name, frames, scale=2, cols=8, every=2)


if __name__ == "__main__":
    main()
