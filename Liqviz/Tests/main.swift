// Plain-Swift tests for Liqviz's pure logic (no XCTest needed). Run with scripts/test.sh.
import Foundation

var failures = 0
func expect<T: Equatable>(_ name: String, _ got: T, _ want: T, line: Int = #line) {
    if got != want {
        failures += 1
        print("FAIL \(name) (line \(line)): got \(got), want \(want)")
    } else {
        print("ok   \(name)")
    }
}
func near(_ name: String, _ got: Double, _ want: Double, line: Int = #line) {
    if abs(got - want) > 0.001 { failures += 1; print("FAIL \(name) (line \(line)): got \(got), want \(want)") }
    else { print("ok   \(name)") }
}

// MARK: - KaraokeTimeline

let t: [Double] = [10, 20]
expect("empty lyrics", KaraokeTimeline.state(times: [], at: 5, lead: 1), KaraokeState(current: nil, next: nil))
expect("before the first line is due: first line waits as next",
       KaraokeTimeline.state(times: t, at: 0, lead: 1), KaraokeState(current: nil, next: 0))
expect("shown lead seconds early", KaraokeTimeline.state(times: t, at: 9, lead: 1), KaraokeState(current: 0, next: 1))
expect("lead 0: switches exactly on the timestamp",
       KaraokeTimeline.state(times: t, at: 10, lead: 0), KaraokeState(current: 0, next: 1))
near("slow line: full lead", KaraokeTimeline.switchTimes(t, lead: 1)[1], 19)
near("fast line: lead capped at 35% of the previous line (0.97 s -> 0.34 s)",
     KaraokeTimeline.switchTimes([61.32, 62.29], lead: 1)[1], 62.29 - 0.3395)
// A rap line at 61.32 s that lasts 0.97 s: a fixed 1 s lead replaced it at 61.29, before it was sung.
expect("rap: a 0.97 s line stays current while it is sung",
       KaraokeTimeline.state(times: [59.60, 61.32, 62.29], at: 61.8, lead: 1), KaraokeState(current: 1, next: 2))
expect("last line: nothing after it", KaraokeTimeline.state(times: t, at: 100, lead: 1), KaraokeState(current: 1, next: nil))

// MARK: - LRC

let lrc = KaraokeTimeline.parseLRC("""
[ar: Someone]
[00:12.50] I've been tryna call
[01:02.04]
[1:05] Sin City's cold and empty
""")
expect("LRC: tag lines without a time are skipped", lrc.count, 3)
expect("LRC: text trimmed", lrc.first, LyricLine(time: 12.5, text: "I've been tryna call"))
expect("LRC: an empty line is kept (instrumental gap)", lrc[1], LyricLine(time: 62.04, text: ""))
near("LRC: one-digit minutes, no hundredths", lrc[2].time, 65)

// MARK: - OKLCH (the Balanced and Album colour schemes)

let white = OKLCH.srgb(l: 1, c: 0, h: 0)
near("OKLCH: L 1, no chroma is white (r)", white[0], 1)
near("OKLCH: L 1, no chroma is white (b)", white[2], 1)
// Pure sRGB red has OKLab hue 29.23°.
expect("OKLCH: hue of pure red", (OKLCH.hue(r: 1, g: 0, b: 0) * 100).rounded() / 100, 29.23)
let back = OKLCH.srgb(l: 0.78, c: 0.16, h: 120)
expect("OKLCH: hue survives a round trip", OKLCH.hue(r: back[0], g: back[1], b: back[2]).rounded(), 120)

// MARK: - LyricTrack: when lyrics must reload

let album = LyricTrack(title: "Fix You", artist: "Coldplay", duration: 296)
expect("same title, artist and length: same song", album.sameSong(as: album), true)
expect("length jitter of 0.4 s: same song",
       album.sameSong(as: LyricTrack(title: "Fix You", artist: "Coldplay", duration: 296.4)), true)
expect("album 296 s vs single 277 s, same tags: different song",
       album.sameSong(as: LyricTrack(title: "Fix You", artist: "Coldplay", duration: 277)), false)
expect("different title: different song",
       album.sameSong(as: LyricTrack(title: "Yellow", artist: "Coldplay", duration: 296)), false)
expect("length unknown (0) then known: different song, so lyrics load once it arrives",
       LyricTrack(title: "Fix You", artist: "Coldplay", duration: 0).sameSong(as: album), false)

// MARK: - Audio sources: include browser helpers, exclude unrelated apps and ambiguous WebKit owners

for bundle in ["com.spotify.client", "org.mozilla.firefox", "com.apple.Music", "com.apple.Safari", "com.google.Chrome",
               "com.google.Chrome.helper", "org.mozilla.firefox.plugin-container",
               "org.mozilla.firefoxdeveloperedition", "org.mozilla.firefoxdeveloperedition.plugin-container"] {
    expect("audio source: \(bundle)", AudioSources.matches(bundle), true)
}
for bundle in ["", "net.whatsapp.WhatsApp", "com.apple.SafariTechnologyPreview", "com.google.Chromecast",
               "other.com.google.Chrome", "com.apple.WebKit.GPU", "com.apple.WebKit.WebContent"] {
    expect("unrelated audio excluded: \(bundle)", AudioSources.matches(bundle), false)
}
expect("WebKit GPU needs ownership", AudioSources.isWebKit("com.apple.WebKit.GPU"), true)
expect("WebKit web content needs ownership", AudioSources.isWebKit("com.apple.WebKit.WebContent"), true)
expect("other WebKit services are not audio sources", AudioSources.isWebKit("com.apple.WebKit.Networking"), false)
let coalition = """
pid/123 = {
    bundle ID = unrelated.outside.coalition
    resource coalition = {
        ID = 799
        bundle ID = com.apple.Safari
    }
    jetsam coalition = {
        bundle ID = another.owner
    }
}
"""
expect("Safari XPC owner comes from resource coalition", AudioSources.coalitionBundleID(coalition), "com.apple.Safari")
expect("Safari-owned WebKit allowed", AudioSources.matches(AudioSources.coalitionBundleID(coalition) ?? ""), true)
expect("another app's WebKit excluded",
       AudioSources.matches(AudioSources.coalitionBundleID(coalition.replacingOccurrences(of: "com.apple.Safari", with: "net.whatsapp.WhatsApp")) ?? ""), false)
expect("unavailable ownership fails closed", AudioSources.coalitionBundleID("permission denied"), nil)
expect("empty resource coalition ignores later IDs",
       AudioSources.coalitionBundleID("resource coalition = {\n}\nbundle ID = com.apple.Safari"), nil)
expect("empty bundle ID fails closed", AudioSources.coalitionBundleID("resource coalition = {\nbundle ID = \n}"), nil)

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
