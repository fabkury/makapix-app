"""Ask two builds of the engine for their circles and keep the pixels in `circles.json`.

    python extract.py OLD_MKPX NEW_MKPX

OLD_MKPX is the `mkpx` harness built from the commit before the fix (`cc83199^`, in a spare
worktree), NEW_MKPX the one built from this tree. For every size from 2 to 64 px each engine draws
a circle with the Shape tool (Ellipse, hard edges) in an N x N box, once as a 1 px outline and once
filled. `circles.json` holds, per engine and kind, one list of rows per size; a row is the
hexadecimal of its pixels read as a binary number, leftmost pixel first.
"""
import json
import os
import subprocess
import sys
import tempfile

SIZES = range(2, 65)
PAD = 2  # empty cells around the box, so a pixel outside it would show


def circles(mkpx, fill):
    lines = [f"NewDocument({64 + 2 * PAD}, {64 + 2 * PAD})",
             f"SelectTool(Ellipse); SetShapeFill({'true' if fill else 'false'}); SetLineWidth(1)",
             "SetPrimaryColor(#FFFFFFFF)"]
    probes = []
    for i, n in enumerate(SIZES):
        if i:
            lines.append("AddFrame()")
        lines.append(f"Stroke([({PAD},{PAD}),({PAD + n - 1},{PAD + n - 1})])")
        probes.append(f"ascii:{i}:0")
    with tempfile.TemporaryDirectory() as tmp:
        script = os.path.join(tmp, "circles.txt")
        with open(script, "w", newline="\n") as fh:
            fh.write("\n".join(lines) + "\n")
        r = subprocess.run([mkpx, "run", script] + probes, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{mkpx}: {r.returncode}\n{r.stdout[-1500:]}\n{r.stderr[-1500:]}")
    out = {}
    blocks = r.stdout.split("# ascii frame=")[1:]
    assert len(blocks) == len(SIZES), len(blocks)
    for n, block in zip(SIZES, blocks):
        grid = [row.split() for row in block.splitlines()[2:] if row.strip()]
        on = [[c != "." for c in row] for row in grid]
        # Nothing may land outside the box the circle was dragged in.
        for y, row in enumerate(on):
            for x, v in enumerate(row):
                assert not v or (PAD <= x < PAD + n and PAD <= y < PAD + n), (mkpx, n, x, y)
        out[str(n)] = ["".join("#" if v else "." for v in row[PAD:PAD + n]) for row in on[PAD:PAD + n]]
    return out


if __name__ == "__main__":
    old, new = sys.argv[1], sys.argv[2]
    data = {"old": {"outline": circles(old, False), "fill": circles(old, True)},
            "new": {"outline": circles(new, False), "fill": circles(new, True)}}
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, "circles.json"), "w", newline="\n") as fh:
        packed = {e: {k: {n: [format(int(r.replace("#", "1").replace(".", "0"), 2), "x") for r in rows]
                          for n, rows in sizes.items()} for k, sizes in kinds.items()}
                  for e, kinds in data.items()}
        json.dump(packed, fh, separators=(",", ":"))
        fh.write("\n")
    for eng in data:
        for kind in data[eng]:
            lop = 0
            for n, rows in data[eng][kind].items():
                t = ["".join(r[i] for r in rows) for i in range(len(rows))]
                if rows != rows[::-1] or rows != [r[::-1] for r in rows] or rows != t:
                    lop += 1
            print(f"{eng} {kind}: {lop} of {len(data[eng][kind])} sizes are not their own mirror image")
