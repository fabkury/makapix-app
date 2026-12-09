"""Request 14: write the action scripts of the three "Coming in 1.28" animations.

    python make_scripts.py            # writes the three .txt scripts
    python make_scripts.py --preview  # also writes preview-*.png contact sheets (needs Pillow)

The scripts are plain Makapix Editor DSL, 128 x 128. Build each one with the engine's CLI:

    mkpx run reel.txt     save:coming-in-1.28-feature-reel.mkpx     assert.roundtrip
    mkpx run marquee.txt  save:coming-in-1.28-cinema-marquee.mkpx   assert.roundtrip
    mkpx run rocket.txt   save:coming-in-1.28-rocket-delivery.mkpx  assert.roundtrip

Each frame is a stack of named layers, and a layer with nothing on it is left out. The engine
paints every pixel: rectangle fills for the art, and one `MaskStamp` (the Text tool's own verb)
for each piece of writing, set in the app's bundled fonts (`kit.py` reads the `.mkf` files).
"""
import os
import sys

import kit

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    import marquee
    import reel
    import rocket
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    for name, title, mod in (("reel", "the feature reel", reel), ("marquee", "the cinema marquee", marquee), ("rocket", "the rocket delivery", rocket)):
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
