// Liqviz: liquid-glass lyrics and a live music visualizer for the Mac's notch.
//
// Reads now-playing info from the bundled media adapter (Player), synced lyrics from LRCLIB, and separated stems
// from its stem separator (StemFeed, UDP 127.0.0.1:47802). Its audio helper taps Spotify or Firefox and streams
// the sound to the separator. It starts and stops both helpers itself (Helpers).

import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
