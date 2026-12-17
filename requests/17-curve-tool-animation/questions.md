# Notes

Made 2026-12-17. No questions were asked: the request fixed the subject, the format and the number
of versions, and the rest follows requests 14 and 15 (128 x 128, English, named layers).

## How it is built

    python make_scripts.py --build    # writes the three scripts, then runs mkpx on each

`curve.py` is a port of the app's own curve geometry (`app/lib/editor/curve_shape.dart`) plus the
Draft's handles and the pointing hand; `kit.py` (from request 15) holds the pixel layers, the font
reader and the script writer; `whale.py`, `coaster.py` and `neon.py` each compose one animation.
The curves are `CurveStamp`s, the verb the Curve tool commits with, and the writing is
`MaskStamp`s in the app's bundled fonts. Plain v10 files, no Live layers.

| File | Frames | Loop | Layers a frame |
|---|---|---|---|
| `curve-tool-one-line-whale.mkpx` | 128 | 14.9 s | 2 to 9 |
| `curve-tool-coaster.mkpx` | 136 | 10.9 s | 14 |
| `curve-tool-neon-loop.mkpx` | 120 | 9.6 s | 7 to 8 |

Checked: `assert.roundtrip.bytes` passes on all three, and engine-rendered frames of the saved
files were looked over. Not opened in the app or on a device.

## Decided without asking

- **Whale** shows the real gestures in order: drag, pull, tap to add points, corner, close the loop.
- **Coaster** shows points being dragged. Building a loop-the-loop in one pull is artistic license.
- **Neon loop** moves all twelve points at once, which the tool does not do; the amber grips are left out.
- The handles keep the app's colors (blue points, green start, amber grips), redrawn as pixel art.
- All three say "coming soon" and give no version number.
