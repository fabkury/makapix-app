# Questions and answers

Asked 2026-12-06, after reading thread `messages/0018-live-updates-push/`,
`docs/push-notifications.md`, and requests 09 to 11 (how a layered animation is generated as DSL
and built with `mkpx`).

## 1. Concept

**Q.** What should the push notifications animation show? Pick one or more; each choice becomes
its own `.mkpx` file.

- Pocket buzz (recommended): a phone lies on a desk with its screen dark. It buzzes, the screen
  lights up and notification banners drop in one by one: a reaction, a comment, a new follower.
  A finger taps one and the artwork opens. The screen dims and the loop starts over.
- From their screen to yours: two phones. On the left someone taps a reaction under an artwork;
  a spark flies across the canvas to the right phone, which buzzes and shows a banner. Repeats
  with a comment bubble.
- Ringing bell: no interface. A big bell swings and throws out hearts, lightning bolts, speech
  bubbles and a plus-person while its red badge counts 1, 2, 3. Seamless loop.
- While you were away: a small pixel artist walks away from the easel; the phone in their
  pocket buzzes with a bubble showing a bell and a heart, and they smile and run back.

**A.** All four. Four files.

## 2. Canvas

**Q.** Canvas size? 64x64 (recommended), 128x128, or you decide per concept.

**A.** You decide per concept.

## 3. Words

**Q.** Should words appear? Symbols only (recommended), English words, or you decide.

**A.** Symbols only.

## 4. Loop

**Q.** How should it loop? Seamless if possible (recommended), or a cut is fine.

**A.** Seamless if possible.

## How it is built

    python make_scripts.py                                                   # writes the four .txt scripts
    mkpx run pocket-buzz.txt      save:push-pocket-buzz.mkpx         assert.roundtrip
    mkpx run screen-to-screen.txt save:push-screen-to-screen.mkpx    assert.roundtrip
    mkpx run ringing-bell.txt     save:push-ringing-bell.mkpx        assert.roundtrip
    mkpx run while-away.txt       save:push-while-you-were-away.mkpx assert.roundtrip

`make_scripts.py` composes each frame as a stack of named layers and writes DSL only; the
engine paints every pixel. All four pass `assert.roundtrip`, and no frame carries an empty
layer. The files are plain v10 `.mkpx` (no Live layers), so every released app opens them.

| File | Canvas | Frames | Loop | Layers a frame |
|---|---|---|---|---|
| `push-pocket-buzz.mkpx` | 64 x 64 | 28 | 5.8 s | 3 to 9 |
| `push-screen-to-screen.mkpx` | 128 x 128 | 46 | 6.7 s | 9 to 13 |
| `push-ringing-bell.mkpx` | 64 x 64 | 40 | 2.8 s | 4 to 8 |
| `push-while-you-were-away.mkpx` | 64 x 64 | 35 | 6.2 s | 9 to 11 |

## Decided without asking

- **Sizes.** Three at 64 x 64; "From their screen to yours" at 128 x 128, because two phones
  with readable screens do not fit in 64.
- **Pocket buzz.** A phone with a dark screen. It buzzes three times; each buzz lights the lock
  screen and drops a banner in from the top, pushing the older ones down: a reaction (bolt), a
  comment (bubble), a new follower (person with a plus). A finger taps the comment banner, which
  grows into the artwork page with the new comment's row lit. The screen dims back to dark,
  which is the first frame. Layers: Backdrop, Phone, Screen, Reaction banner, Comment banner,
  Follower banner, Opening, Artwork page, Artwork, Reactions, New comment, Buzz, Tap, Finger.
- **From their screen to yours.** The fan's phone on the left shows a feed; the artist's phone on
  the right is asleep. The fan taps the bolt under a sunset: the chip lights, a bolt flies along
  a dotted arc and the artist's phone buzzes awake with a banner. The feed scrolls to a sailboat;
  the fan types a comment and sends it, and a bubble makes the same trip. The feed scrolls back
  to the sunset, so the loop closes. Layers: Night sky, Path, Fan's phone, Feed, Artwork,
  Reactions, Comments, Comment field, Artist's phone, Lock screen, Banner, Sparkles, Trail,
  Spark, Buzz, Tap, Finger.
- **Ringing bell.** A bell swings five times over turning rays. On each of the first four swings
  an icon leaves it for a corner (heart, bolt, comment bubble, new follower) and the red badge
  counts 1 to 4, then shrinks away before the loop restarts. Seamless. Layers: Backdrop, Rays,
  Ring lines, Clapper, Bell, Heart, Bolt, Comment, Follower, Badge.
- **While you were away.** The artist finishes a painting and publishes it (an arrow rises from
  the easel), walks to the armchair and dozes while the window goes from day to night to
  morning. The phone buzzes; bubbles over their head show a bell, a heart, a bolt and a comment,
  and they run back to the easel, where the loop began. Layers: Wall, Floor, Window, Window
  frame, Easel, Painting, Armchair, Artist, Arm, Armchair front, Effects, Bubble.
- **The reaction is a bolt** wherever one is tapped, since ⚡ is the Club's signature reaction;
  the bell and the last animation also show a heart.
- **The digits 1 to 4 on the bell's badge** are the only characters in the four files. A badge
  count is a symbol of the feature, not a word.
- **The two artworks on the phones** (a sunset, a sailboat) are original and drawn by the script.
- **Loops.** The bell is seamless frame to frame. The other three end where they begin (dark
  screen, same post, artist at the easel), with a short fade or walk bridging the last frame to
  the first.
- No preview image is committed; open a `.mkpx` in the Editor to play or export it.
