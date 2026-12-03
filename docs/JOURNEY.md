# How Liqviz came to be

Liqviz took two days to go from "lyrics in the notch" to a free app on GitHub. It was built by
[TrizteX](https://github.com/TrizteX) and [Claude Code](https://claude.com/claude-code) together: TrizteX had the
idea, made every call on how it should look and feel, and tested each step on a real Mac; Claude wrote the code, ran
the experiments and measurements, and wrote these docs. This is the path: what we tried,
what broke, what we measured, and what we would tell ourselves at the start. Every number below was measured at
the time, and the dated design notes and decision log behind it live in the development repo.

## 1. The idea: lyrics that arrive on time are too late

It began as a personal fork of [Boring Notch](https://github.com/TheBoredTeam/boring.notch), the open-source app
that turns the MacBook notch into a little dashboard. The goal was karaoke: Spotify in its desktop app, YouTube
Music in Firefox, and the lyrics in the notch.

The first lesson came fast. Synced lyrics mark when a line *starts* being sung. If the line appears at that moment,
you are already behind. So lines appear early. A fixed one-second lead broke on rap: in one track a line
lasts 0.97 s, so the next line replaced it before it was sung. The rule became: lead by up to 0.3 s, but never more
than 35% of the previous line's length. A plain unit test now guards that exact line.

Other early lessons:
- **Wrong lyrics are worse than none.** A search for a regional Indian song returned Chinese lyrics for a
  different song. Lyrics are now accepted only when their length is within 3 s of the song's.
- **Word-by-word glow needs word timing, and the audio can't give it reliably.** A spike that aligned words from
  the audio itself got 72–74% of words within 0.25 s, in English only, and only on replays. It was dropped for
  clean rolling lines.
- **One source of truth for "what's playing".** macOS's Now Playing (read through
  [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)) follows Spotify and Firefox without any
  per-app code.

## 2. Glass: 22 experiments

Before building our own app, we built a test bench, a window over the notch that could switch between visual
"scenes" from the menu bar. There were 22 of them in the end:

- **0–8, concepts:** a plain glass panel, a waveform for the notch's bottom edge, ink-like black that swells with
  the bass, album-colour light, liquid album art, a retro LED spectrum, a typographic poster.
- **10–13, shape × width:** a floating panel cradling the notch, or a droplet joined to it by a neck, each at notch
  width or as wide as the longest lyric line. The floating cradle at notch width won.
- **14–16, real glass:** joined to the notch with no gap, then Apple's clear glass, then our own glass shader over
  a live capture of the screen behind it. The capture is what makes it read as glass: your actual wallpaper and
  windows, bent at the edges.
- **17, wrapped:** black only over the hardware notch, with glass wrapping it from the top of the screen down. No
  seams, no horns. This is the "calm glass" that ships.
- **18–22, strands:** lines that live on the glass's lower edge and move with the music. Scenes 21 and 22 ship as
  "stem strands" and "stem waves".

One detail took several tries: macOS draws the screen capture *including* our own window's redraws, so a frame
could arrive with identical pixels and trigger a redraw, which triggered another frame. The fix was to checksum
each frame and ignore any that did not change.

## 3. Listening to music

The first strands tried to tell drums, bass, voice and melody apart from the full mix: onset detection for drums,
an Apple sound classifier for singing, spectral flatness for "riffs", tempo tracking for the beat grid. On a bench
of 9 short clips with a hand-made answer key, these detectors were barely better than chance at telling the layers
apart. A pretty visualizer that moves at the wrong moments just looks random.

So we separated the music for real. [StemgenRT](https://github.com/sweetspotsoundsystem/StemgenRT-5.8), a
streaming HS-TasNet model, splits stereo audio into drums, bass, vocals and other in 128-sample hops (about 3 ms).
On the same bench its hits beat chance by +0.40 for drums, +0.21 for bass, +0.30 for vocals and +0.26 for other,
for about 47% of one CPU core. Every strand finally moved with its own part.

The motion borrowed two ideas from older visualizers: [HyperHDR](https://github.com/awawa-dev/HyperHDR)'s meters
(rise instantly, fall slowly and then faster, so each syllable reads as its own jump) and
[projectM](https://github.com/projectM-visualizer/projectm)'s waveform alignment (shift each frame to match the last,
so a waveform doesn't jitter).

## 4. What people actually notice

The strands were correct, and still felt wrong: a held synth pad stood as tall as the singer. Loudness is not what
you notice. You notice *change*: a drum hit, a new syllable, a struck chord.

So each strand's strength became `hit weight × novelty + hold weight × share^curve`, where novelty is a fresh hit
or a sudden jump, and share is the stem's part of the whole mix. It rises fast and falls slowly. After tuning, the
favourite settings ignore steady sound entirely (hold weight 0). Only change moves the lines.

## 5. The laptop got hot while nothing was playing

One evening the Mac was warm with the music paused. Measured with `top`, paused:

| Process | Before | After |
|---|---|---|
| The notch app | 10.7% | 2.4% |
| WindowServer | 40.3% | 26.0% (its normal level with the app stopped) |

Three causes:
1. **A forgotten animation.** One tiny view (bars beside the cover art) didn't listen for "paused", so it kept the
   whole window redrawing 60 times a second, forever.
2. **Screen capture kept running.** The app dropped the frames, but WindowServer still paid to capture 30 a
   second. Capture now stops 3 s after playback stops.
3. **A 100 KB string, counted every second.** The cover art arrives as text; checking whether it changed used
   `.count`, which walks every character in Swift. A plain equality check fixed it.

Today, paused, every Liqviz process sits at about 1% or less.

## 6. Shortcuts that failed

We tried to make the separator cheaper. None of these made it:

- **8-bit model (int8 quantization):** every output was NaN; the model's recurrent state broke. Even if it had
  worked, it was only 12% cheaper, because most of the time is spent in about 900 small shape operations that
  int8 does not touch.
- **GPU and Neural Engine (CoreML):** slower than the CPU. 3.2 ms per hop, but a hop is only 2.9 ms of audio, so it
  could not keep up. Tiny batches every 3 ms are the worst case for accelerators: the cost of handing work over
  dominates. (The Rust runtime even picked CoreML by default and crashed; it now pins the CPU.)
- **Spleeter**, the community's go-to separator: it works on fixed windows of about 11.9 s, so the strands would
  lag the music by 12 s. Re-running it on a sliding window would cost about 140% of a core.
- **Newer models:** a tiny streaming model from late 2025 (RT-STT) looked ideal on paper but had no public weights;
  streamed versions of HT-Demucs only run in real time on a GPU.

## 7. Python to Rust, and what it bought

The separator was a Python program. Before porting, we profiled it: 41 of its 44 percentage points of CPU were
inside onnxruntime, which is C++ either way. Rust could only save about 3 points.

We ported it anyway, for a different reason: shipping. Bundling Python, numpy and onnxruntime adds about 200 MB
and breaks easily under code signing. The Rust version is one 28 MB binary. On the 9 bench clips it produced the
*same packets* as Python on all 23,280 frames, including the same 2,343 hits, at 40% CPU against Python's 44%.
Then the Python version was deleted.

## 8. Shipping it

- **Following both players.** The audio tap was fixed to Spotify at launch. Now it checks once a second which
  allowed app is making sound and moves the tap there, so YouTube Music in Firefox works too.
- **Cover art for YouTube Music.** Firefox sends no artwork to macOS. Liqviz asks the iTunes Search API, but only
  accepts a cover when the artist matches and the album or most of the title's words do. A wrong cover is worse
  than a music-note tile.
- **The melt.** When nothing plays for 15 s, the glass pinches, sags in a slow wave, blurs and fades. It is drawn
  only while it moves; once gone, nothing animates or captures.
- **Permissions on modern macOS.** The "Allow" button in our first welcome screen did nothing visible: macOS only
  lets you switch these on in System Settings. The welcome screen now opens the right pane and ticks each
  permission live, the moment it starts working.
- **A helper that outlived the app.** Force-quitting the app left the audio helper running, stuck waiting on a
  permission prompt before it could notice. Each helper now checks for its parent first, on its own thread.
- **Cleanup.** Only 3 of the 22 scenes ship. Removing the rest, plus the audio helper's spectrum analysis and sound
  classifier (nothing used them any more), took the code from about 3,400 to about 1,700 lines and the helper from
  4.8% to 1.5% CPU while playing.
- **Name and icon.** Liqviz: liquid glass plus visualizer. The icon is four strands inside smoked glass, drawn in
  code (`Liqviz/Icon/make-icon.swift`).

## What we would tell ourselves at the start

1. **Build a bench before tuning by eye.** Nine short clips and an answer key settled arguments that screenshots
   never would have.
2. **Measure before you port.** The Rust rewrite was worth it for packaging, not for speed, and the profile said
   so before a line was written.
3. **Accelerators are not automatically faster.** Small, steady, real-time batches can lose to the CPU.
4. **Idle is a feature.** The hottest bug was in the paused state, the one nobody watches.
5. **People notice change, not loudness.** That one idea made the visualizer feel musical.
6. **When unsure, show nothing.** No lyrics beats wrong lyrics; a music-note tile beats the wrong cover.
