<p align="center">
  <img src="Liqviz/Icon/AppIcon-1024.png" width="128" alt="Liqviz icon: four coloured strands inside smoked glass">
</p>

<h1 align="center">Liqviz</h1>

<p align="center">
  Karaoke lyrics and a live music visualizer in liquid glass, around your MacBook's notch.<br>
  Free and open source. Runs entirely on your Mac.
</p>

<p align="center">
  <a href="https://github.com/TrizteX/Liqviz/actions/workflows/ci.yml"><img src="https://github.com/TrizteX/Liqviz/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
</p>

> **Author's note**
>
> I've always wanted to bring back visualizers and try my hand on UI/UX, I'm new to this and just wanted to have fun building something I'd use daily. The floating lyrics were the inception point and it quickly had me looking into sync issues. I tried highlighting the current word but it looked off when a word was stretched or had syllable variations. Then came the liquid glass experiment, took a few tries and got to learn about how its actually rendered and how to keep cpu usage low. Finally came the visualizer, this was the toughest battle of the entire project. I did not want it to be random at all, I wanted the components to sync to the beat, the drums, the bass and the vocals. Ran into a ton of misclassification/latency/optimization issues, tried spleeter and a few other models and landed on StemgenRT v0.7.0 ONNX, 32 MB, full 32-bit precision. Had to find the accurate wave/weights for each component to make it distinguishable instead of just a bunch of waves colliding. Went from Python to Rust as another experiment to shave off any excess usage. Got it down to 0.2% on idle and 5.5% cpu usage when running on an M4 Pro 12 Core variant. It was a fun project and hopefully it can be extended with more visualizers or other skins. GLHF.

https://github.com/user-attachments/assets/33d0a75b-1fd5-4034-9bb9-91703f7be759

<p align="center"><sub>Sound on. Also on <a href="https://www.youtube.com/watch?v=GCJcX5NoG70">YouTube</a> in 1440p.</sub></p>

---

Play a song in Spotify, Apple Music, or a music site in Firefox, Safari or Chrome. Liqviz wraps the notch in clear,
liquid glass, shows the lyrics a moment before they are sung, and splits the music, live, into drums, bass, voice and melody. Each one gets its own glowing
strand that moves only with its own part. When the music stops, the glass melts away.

<p align="center"><img src="docs/hero.gif" width="720" alt="Three Liqviz styles playing the same song side by side"></p>

## What it does

**Lyrics**
- Synced lyrics for whatever is playing, from [LRCLIB](https://lrclib.net). Accepted only when the song length
  matches, so a different song with the same name is ignored.
- Each line appears slightly before it is sung (up to 0.3 s), so you can sing along instead of reading after the
  fact. Fast lines (rap) get less lead, so a line is never replaced before it is sung.
- Two rolling lines: the current one, and the next one rising behind it. A line too long for the glass shrinks a
  little, then glides from its start to its end while it is sung.
- **Settings → Lyrics → Animate lyrics** turns the original vocal pulse and animated line changes on or off.
  It starts enabled and remembers your choice. Long lines still scroll when animation is off.
- **Lyric delay** fine-tunes sync. Positive amounts show lyrics later.
- Short rows stay centered. Long rows show their first words; overflow fades at the right edge and becomes
  clear as the current line scrolls inward. Departing letters fade at the left edge as scrolling begins.
  Preview lines keep their beginning visible.
- No synced lyrics? It shows the title and artist instead.

**Visualizer**
- **Live stem separation on your Mac:** a small neural network (StemgenRT) splits the music into drums, bass,
  vocals and everything else about 86 times a second. Nothing is uploaded.
- Three visualizers, chosen from the menu bar:
  - **Stem waves** (default): each strand draws its stem's own waveform. Drums spike and snap back, bass swells,
    vocals round out, melody shimmers. The part that just changed most takes the spotlight.
  - **Stem strands:** elastic strings. Each hit, note or syllable kicks its strand at the spot in the stereo field
    where the sound is, and the kick ripples outward.
  - **Calm glass:** the glass and lyrics only, with no strands. The stem separator does not run at all.
- Strands react to what you hear, not to raw volume: a new hit, syllable or chord jumps; a held pad fades back.
- The voice strand also makes the current lyric line glow and swell slightly as the singer pushes.

**Glass**
- **Settings → Glass → Frost amount** adjusts the backdrop from **Clear** to **Frosted**. The default is fully
  frosted. With Screen Recording allowed, the glass rim also refracts the backdrop.
- **Tint glass with wave colors** blends the active colors into the frosted background in **Stem waves** and
  **Stem strands**. It is on by default. **Soften waves with glass** separately makes their glow follow the frost amount.
- Its lower edge follows the outermost strand, so the glass itself moves with the music.
- **Disappear:** after 15 s with nothing playing, the glass hides. Choose **Melt away** for the original
  downward animation or **Into notch** to have the glass narrow and tuck upward in one motion. It follows
  the same path in reverse when music plays or you point at the notch.

**Controls**
- **Settings → Notch → Right side** switches between **Shuffle / repeat** and **Up next**. Up next shows the
  queued song's artwork in a smaller muted tile. It grows as it becomes current and shrinks on the reverse
  handoff. Hover either cover to read the title and artists. Long labels
  scroll in place. Players with no upcoming-song queue (including
  typical Safari/Chrome playback), or an empty queue, automatically show the shuffle/repeat control instead.
  The Up next choice stays saved and returns automatically when queue data is available again.
- **Settings → Notch → Song transition** chooses **Through notch** or **Below notch**. When the previewed song
  becomes current, its cover moves right-to-left and the strands get a brief travelling ripple. Previous
  reverses the cover and ripple as the outgoing song returns to Up next. Repeat-one shows the
  repeating track without a false handoff. Calm glass stays calm, and Reduce Motion suppresses this animation.
- Point at the notch: previous, play/pause and next appear in the glass.
- Hover over the cover art to show the song title in place of lyrics. Move off the artwork to return to the
  usual lyrics or playback controls. Clicking the artwork still opens the playing app.
- The upper-right icon matches the transport buttons. Each click cycles **Shuffle → Repeat all → Repeat one
  → Normal playback**, without a pop-up. Normal playback dims the shuffle symbol. The click target stays the
  size of the artwork. Unsupported modes are skipped; players with no mode controls show a dimmed icon.
  The icon responds immediately; Music confirms the change before another mode click is accepted. A failed
  change rolls back to the reported mode. There is no fixed delay after a mode command.
  The icon follows Apple Music's live shuffle/repeat settings through the existing one-second poll, including
  changes made directly in Music. When both are enabled, the repeat symbol carries a small shuffle mark.
  Other players use reported state when available, with the last Liqviz selection as a fallback. Apple Music
  radio and AutoPlay queues may ignore mode commands when its own controls are inactive.
- Click the cover art to bring the playing app or browser to the front.
- Cover art for YouTube Music, which sends none to macOS, is looked up on the iTunes Search API. A cover is shown
  only when the artist and the album or title match; otherwise you see a music-note tile.
- The tap follows whichever app is playing: switch between supported players and the visualizer follows within
  a couple of seconds.

**Make it yours** (menu bar icon → Settings…)
- Per strand (drums, bass, melody, voice): colour (wheel, brightness, opacity), strength (overall, hits and jumps,
  steady sound, quiet-layer curve), motion (damping, spread), size (max bulge out, max dip in), and look
  (thickness, glow). Every setting has a (?) that explains it.
- Colour schemes: **Custom** (your colours), **Balanced** (four hues 90° apart at equal perceived brightness, with
  a base-hue slider), or **Album** (Balanced, built around the cover's main colour, so it changes with each song).
- Disappear: style, wait time, animation length and direction for Melt away.
- **Saved looks:** name the current settings, then load or delete them later. Reset to defaults any time.
- Launch at login, from the menu bar.

**Light on your Mac**
- Paused: about 1% CPU or less per process. Animations stop, screen capture stops, and the separator idles.
- Playing: the separator uses about half of one CPU core; the app itself about 16%. Measured on Apple Silicon.

## Requirements
- A Mac with Apple Silicon (M1 or later) and a notch.
- macOS 26 (Tahoe) or later.
- Spotify or Apple Music (desktop apps), or a music site in Firefox, Safari or Google Chrome.

## Install
1. Download `Liqviz-<version>.dmg` from [Releases](../../releases/latest).
2. Open it and drag **Liqviz** onto **Applications**.
3. Open Liqviz from Applications. macOS will say it cannot verify the developer, because Liqviz is not signed with
   a paid Apple Developer ID. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Liqviz. Confirm.
   You only do this once.
5. Liqviz's welcome window asks for two permissions. Each row gets a tick once it works:
   - **System Audio Recording**, so the visualizer can hear the music. Its Working tick appears only after a
     supported player connects; a missing tick alone does not mean permission was denied.
   - **Screen Recording**, so the glass can show what is behind it.

   Both live in **System Settings → Privacy & Security → Screen & System Audio Recording**. Reopen the welcome
   window any time from the menu bar icon → **Permissions…**.

Prefer Terminal? After step 2, `xattr -dr com.apple.quarantine /Applications/Liqviz.app` skips steps 3 and 4.

### Updating
Quit Liqviz (menu bar icon → **Quit**), then repeat steps 1–4. macOS then remembers the old copy's permissions,
not the new one's. The switch for Liqviz looks on, but the glass stays dark and Screen Recording has no tick. To
fix it:
1. Open **System Settings → Privacy & Security → Screen & System Audio Recording**.
2. Select **Liqviz** in the top list and click **−**.
3. Click **+**, choose **Applications → Liqviz**, and turn it on.
4. Quit and reopen Liqviz.

If the visualizer stays flat, do the same in the **System Audio Recording Only** list. This happens on every
update, because Liqviz is not signed with a paid Apple Developer ID.

## Privacy
- Audio is captured only from Spotify, Firefox, Apple Music, Safari and Chrome, and it is analysed on your Mac.
  It never leaves it. Browser capture includes audio from all playing tabs, not only music sites. Safari’s shared
  WebKit audio process is captured only when its owning app is identified as Safari.
- Refracted glass reads a narrow strip behind the notch with Screen Recording permission. Liqviz processes
  those frames locally and does not save or send them.
- Over the internet, Liqviz sends only the song's title, artist, album and length: to LRCLIB for lyrics, and to the
  iTunes Search API for missing cover art. No accounts, no analytics.

## Build from source
You need Xcode 26 and Rust ([rustup.rs](https://rustup.rs)).
```sh
git clone https://github.com/TrizteX/Liqviz.git && cd Liqviz
scripts/fetch-model.sh          # the separator's model (32 MB), checksum-verified
open Liqviz.xcodeproj           # then press Run
```
Or without the IDE: `scripts/build-app.sh` builds `build/Liqviz.app`, and `scripts/make-dmg.sh` packs it.
See [CONTRIBUTING.md](CONTRIBUTING.md) for how the code is laid out and how to send a change.

## The story
Liqviz started as a karaoke fork of Boring Notch: lyrics that arrive on time are already too late to sing. Then it
became an experiment in what a notch could look like: 22 visual experiments, a benchmark that ruled out four shortcuts, a laptop that ran hot while paused, and a Python program rewritten in Rust that
matched it exactly. The whole path, with the numbers and the mistakes, is in [docs/JOURNEY.md](docs/JOURNEY.md).

## Credits
- Made by [TrizteX](https://github.com/TrizteX) (idea, direction, design calls and every test on a real Mac) and
  [Claude Code](https://claude.com/claude-code) (the code, the experiments and the docs), pair-programming over two days.
- [StemgenRT](https://github.com/sweetspotsoundsystem/StemgenRT-5.8) by Axel Delafosse: the stem separation model
  (weights CC BY-NC-SA 4.0).
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg: Now Playing access.
- [Boring Notch](https://github.com/TheBoredTeam/boring.notch) by TheBoredTeam: where this started.
- [LRCLIB](https://lrclib.net): community synced lyrics.
- Motion ideas from [HyperHDR](https://github.com/awawa-dev/HyperHDR) (meters) and
  [projectM](https://github.com/projectM-visualizer/projectm) (aligned waveforms).

**The launch film**
- Music, a few seconds each: "Sweater Weather" by The Neighbourhood, "i" by Kendrick Lamar, "Dheere Se" by The Yellow
  Diary. All rights belong to their owners; the clips only show the app at work.
- MacBook Pro 14-inch (M5) 3D model by [Apple User on Sketchfab](https://sketchfab.com/3d-models/macbook-pro-14-inch-m5-652a992f4f244122ae251f9cbb81da1e),
  rendered with [Blender](https://www.blender.org).
- Type: [Vercetti](https://www.filipposfragkogiannis.com) by Richard Mandona, and Noto Sans Devanagari and Noto Sans JP
  by Google.
- Edited in code with [Remotion](https://www.remotion.dev).

Details and licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License
Liqviz is free software under the [GNU GPL v3.0](LICENSE). If you use or build on it, a credit and a link back are
appreciated. The bundled model weights are **non-commercial** (CC BY-NC-SA 4.0), so builds that include them may
not be sold.
