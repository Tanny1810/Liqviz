# Contributing to Liqviz

Thanks for wanting to help. Bug reports, ideas and pull requests are all welcome. The repository owner reviews and
merges every change into `main`; nobody else can push to it.

## Before you start
- **Bugs:** open an issue with the bug template. Include your Mac, macOS version, the player (Spotify, Apple Music,
  or music in Firefox, Safari or Chrome), what you expected and what happened. Logs help: `~/Library/Logs/Liqviz/`.
- **Features or larger changes:** open an issue first, so we can agree on the idea before you spend time on code.
- **Small fixes** (typos, an obvious bug): send a pull request directly.

## Set up
You need a Mac with Apple Silicon and macOS 26, Xcode 26, and Rust ([rustup.rs](https://rustup.rs)).

1. Fork the repository on GitHub and clone your fork.
2. Get the separator's model: `scripts/fetch-model.sh` (32 MB, checksum-verified, saved to `build/`).
3. Open `Liqviz.xcodeproj` and press Run. The first build also compiles the Rust separator, which takes a few
   minutes, and downloads and compiles the pinned MediaRemote adapter source.
4. Quit any installed copy of Liqviz first: two copies draw two notches.

Command-line alternative: `scripts/build-app.sh` builds `build/Liqviz.app`, and `scripts/make-dmg.sh` packs it into a
disk image.

**Permissions during development.** Builds are signed ad hoc, so macOS treats each rebuild as a new app and asks for
System Audio Recording and Screen Recording again. To stop that, create a self-signed code-signing certificate in
Keychain Access (Certificate Assistant → Create a Certificate, type "Code Signing") and build with
`LIQVIZ_SIGN_ID="<its name>" scripts/build-app.sh`.

## How the code is laid out

```
Liqviz/
  App/            the menu bar app (Swift, SwiftUI, Metal)
    main.swift          entry point
    AppDelegate.swift   notch window, menu bar item, Settings and Permissions windows, hover zone
    NotchView.swift     what you see: the glass, strands, lyrics, hover controls, the melt
    Shaders.metal       the glass and strands (laneRim) and the melt
    Player.swift        Now Playing, lyrics (LRCLIB), cover art (iTunes Search), playback commands
    StemFeed.swift      reads the separator's packets and turns them into the four strands
    Backdrop.swift      captures the screen behind the glass
    Tuning.swift        every visualizer setting, saved looks
    SettingsView.swift  the Settings window
    WelcomeView.swift   the Permissions window
    Helpers.swift       starts and stops the two helper processes
    KaraokeTimeline.swift, OKLCH.swift   pure logic, covered by tests
    Support.swift       shared constants, notch geometry, the visualizer list
  Shared/         capture allowlist shared by the app, audio helper and tests
  AudioHelper/    liqviz-audio: taps supported players and browsers and streams the audio to the separator
  Separator/      liqviz-stems (Rust): live stem separation with the StemgenRT model
  Icon/           the app and menu bar icons, drawn in code (make-icon.swift)
  Tests/          plain-Swift tests
  Info.plist      the app's version lives here
scripts/          build-app, embed, make-dmg, fetch-model, test
```

The three processes talk over UDP on 127.0.0.1:
- 47801: the audio helper sends 44.1 kHz stereo audio to the separator.
- 47802: the separator sends the app each stem's level, hits, stereo position and waveform, about 86 times a second.
  The packet layout is at the top of `Liqviz/Separator/src/main.rs`.
- 47800: the audio helper tells the app it is alive.

## Making a change
1. Create a branch from `main` in your fork.
2. Keep the change focused: one fix or feature per pull request.
3. Match the style around you: short functions, a doc comment that says *why* where it isn't obvious, no new
   dependency without a reason in the pull request. Keep generated binaries and preview images out of Git.
4. Run the tests: `scripts/test.sh`. Add a test when you change pure logic (lyric timing, colours).
5. Build with no new compiler warnings, and run the app.
6. Watch the cost: paused, each Liqviz process should stay at about 1% CPU (`top -o cpu`). Say in the pull request
   if your change affects CPU while playing.
7. Open a pull request into `TrizteX/Liqviz:main` and fill in the template. Screenshots or a short screen recording
   help for anything visual.

## Licences
Liqviz is GPL-3.0. By contributing, you agree that your contribution is licensed under GPL-3.0 too. The bundled
model weights are CC BY-NC-SA 4.0 (non-commercial); see `THIRD_PARTY_NOTICES.md`.

## Be kind
Assume good intent, keep feedback about the code, and help newcomers along.
