# The Club scales pixel art with nearest neighbor, and bilinear only when shrinking

**Decided and implemented 2026-12-02** (user decisions, from a side-by-side comparison on real
artworks and a short design interview).

**What.** Everything the Club draws as pixel art (artworks static and animated, avatars, badge
icons, the publish preview) picks its filter from one function, `pixelArtFilterFor`
(`app/lib/club/ui/widgets/pixel_scaled_image.dart`). Its input is the scale the image is drawn
at, in **device pixels per image pixel**:

- **0.95 or more: nearest neighbor.** Enlarged pixel art keeps hard pixels. It is never smoothed.
- **Below 0.95: bilinear** (`FilterQuality.low`).

Before this, artworks were nearest neighbor at every size. Avatars already had the two-way rule
since the day before (commit `6aa75fd2`), with `FilterQuality.medium` and a strict 1.0 cutoff.
The editor is not covered: its display stays nearest neighbor everywhere.

**Decisions.**

- **Shrinking is smoothed.** Nearest neighbor shrinks by dropping whole rows and columns. A
  checkerboard dither at half size collapses to one of its two colors, other ratios turn it into
  moiré bands, and one-pixel lines vanish or double. This happens where the Club looks worst:
  large canvases in feed tiles and almost anything in 40 dp thumbnails, more often on desktop
  (pixel ratio 1) than on a phone. Bilinear shows the blended tone instead. The cost is accepted:
  a shrunk thumbnail carries blended colors that are not in the artwork's palette, and the same
  artwork is soft in a small tile and crisp on the detail page.
- **Low, not medium or high.** In the scaling lab, on real feed artworks at thumbnail and tile
  sizes, low looked 95-99% as good as medium. Medium and high build mipmaps, about a third more
  texture memory per shrunk image and for every frame of an animated one. Android's fast-browse
  crash is texture pressure on PowerVR (the Impeller note in `CLAUDE.md`), on exactly this
  surface, a fast-scrolling grid. Low adds no memory. Known limit: plain bilinear reads four
  texels, so below about half size it aliases again, less than nearest neighbor does.
- **A 0.95 tolerance, not a strict 1.0.** A fit that lands a hair under 1:1, from rounding or a
  near-exact box, is not shrunk in any way a person sees, and bilinear there would soften every
  pixel edge for nothing. Declined: a lower cutoff around 0.8 that would keep the whole
  just-under-1 range on nearest neighbor.
- **Device pixels, not logical pixels.** A 64 px file in a 32 dp box on a 3x phone is drawn at
  1.5x and stays nearest neighbor. The scale is taken from the laid-out box and the device pixel
  ratio, per fit (`pixelArtScale`).
- **The profile picture viewer is the exception: always nearest neighbor.** It is the one Club
  surface that zooms (pinch to 16x). The filter is chosen from the layout box, which does not
  see the zoom, so a smoothed picture would stay soft once zoomed in. Declined: re-picking the
  filter from the live zoom level, more code and a visible flip while pinching.
- **One rule for avatars and artworks.** Avatars moved from medium to low and took the 0.95
  tolerance, so the two cannot drift apart.
- **Unknown size reads as 1:1.** Until an image's own size is known, and under unbounded
  constraints, it draws with nearest neighbor.

**How it is wired.** `PixelScaledImage` listens for the image's own size and applies the rule;
the static artwork path (`cachedNetworkArtImage`) and the badge icons hand it their provider
through `CachedNetworkImage.imageBuilder`, so the disk cache, placeholder and error looks are
unchanged. The synced animation path knows each frame's size and applies
`pixelArtFilterForLayout` to its `RawImage`. `flutter test test/avatar_pixels_test.dart` pins
the rule, the scale arithmetic and the viewer exception.

**The scaling lab.** `ScalingLabPage` draws Recent-feed artworks twice in the same box, nearest
neighbor beside low, medium or high, at 32 to 96 dp and at the feed tile's size. It is compiled in
only with `--dart-define=SCALING_LAB=true` (`build.ps1 -ScalingLab`,
`build_android.ps1 -ScalingLab`, never with `-Bundle`) and opens from an app-bar icon in Club
Settings. It is kept so the rule can be re-checked per device.

**Consequences.** A new Club surface that draws pixel art must go through `PixelArtImage`,
`PixelScaledImage` or `pixelArtFilterFor`, not a hardcoded `FilterQuality`. Anything that scales
by a transform instead of by layout (a zoom viewer, a Hero flight, an animated scale) is not seen
by the rule and has to choose its filter on purpose. The rule was checked on Windows and lightly
on a Pixel 10 Pro XL (Skia on both); iOS runs Impeller, where low is also plain bilinear, and has
not been looked at. Not addressed: nearest neighbor at a non-integer enlargement still gives
pixels of uneven width.
