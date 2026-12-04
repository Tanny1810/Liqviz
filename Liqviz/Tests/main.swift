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
let embeddedOffset = KaraokeTimeline.parseLRC("[00:05.25][00:01.25] Refrain\r\n[offset:+250]")
expect("LRC: offset and repeated timestamps are applied in chronological order", embeddedOffset,
       [LyricLine(time: 1, text: "Refrain"), LyricLine(time: 5, text: "Refrain")])
expect("line lookup uses the ordered track directly", KaraokeTimeline.state(lines: embeddedOffset, at: 2, lead: 0),
       KaraokeState(current: 0, next: 1))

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
let lyricCandidates: [[String: Any]] = [
    ["trackName": "Fix You (Live)", "artistName": "Coldplay", "duration": 295.9, "syncedLyrics": "live"],
    ["trackName": "Fix You", "artistName": "Coldplay", "duration": 298.0, "syncedLyrics": "different edit"],
    ["trackName": "Fix You", "artistName": "Coldplay", "duration": 296.2, "syncedLyrics": "album"]
]
expect("lyric match prefers the correct version and closest duration",
       album.bestLyricMatch(in: lyricCandidates)?["syncedLyrics"] as? String, "album")
expect("same title, artist and length: same song", album.sameSong(as: album), true)
expect("length jitter of 0.4 s: same song",
       album.sameSong(as: LyricTrack(title: "Fix You", artist: "Coldplay", duration: 296.4)), true)
expect("album 296 s vs single 277 s, same tags: different song",
       album.sameSong(as: LyricTrack(title: "Fix You", artist: "Coldplay", duration: 277)), false)
expect("different title: different song",
       album.sameSong(as: LyricTrack(title: "Yellow", artist: "Coldplay", duration: 296)), false)
expect("length unknown (0) then known: different song, so lyrics load once it arrives",
       LyricTrack(title: "Fix You", artist: "Coldplay", duration: 0).sameSong(as: album), false)

// MARK: - Lyric marquee: sentence beginnings visible, bounded smooth scrolling

near("short current lyrics stay centered", LyricMarquee.offset(width: 200, available: 250, elapsed: 5, duration: 10, current: true), 0)
near("long preview shows the beginning instead of clipping its first words", LyricMarquee.offset(width: 600, available: 250, elapsed: 0, duration: 10, current: false), 175)
near("long current line initially shows its beginning", LyricMarquee.offset(width: 400, available: 250, elapsed: 0, duration: 10, current: true), 75)
near("marquee holds its beginning for 10 percent", LyricMarquee.offset(width: 400, available: 250, elapsed: 1, duration: 10, current: true), 75)
near("marquee crosses center halfway through its movement", LyricMarquee.offset(width: 400, available: 250, elapsed: 4.75, duration: 10, current: true), 0)
near("marquee reaches its end before the line finishes", LyricMarquee.offset(width: 400, available: 250, elapsed: 8.5, duration: 10, current: true), -75)
near("marquee does not run past the last word", LyricMarquee.offset(width: 400, available: 250, elapsed: 20, duration: 10, current: true), -75)
near("line shown early does not overscroll", LyricMarquee.offset(width: 400, available: 250, elapsed: -0.3, duration: 10, current: true), 75)
near("scaled preview that fits has no offset", LyricMarquee.offset(width: 350 * 0.85 * 0.8, available: 250, elapsed: 2, duration: 10, current: false), 0)
expect("zero duration gives a finite offset", LyricMarquee.offset(width: 400, available: 250, elapsed: 1, duration: 0, current: true).isFinite, true)
let scroll = (0...100).map { LyricMarquee.offset(width: 400, available: 250, elapsed: Double($0) / 10, duration: 10, current: true) }
expect("scroll moves steadily left without jumping backward", zip(scroll, scroll.dropFirst()).allSatisfy { $0 >= $1 }, true)
expect("every scroll position stays within the measured overflow", scroll.allSatisfy { abs($0) <= 75 }, true)

// MARK: - Pause/resume clock: stale snapshots must not advance through a pause or select empty lyrics

let origin = Date(timeIntervalSince1970: 1_000)
func clockTime(_ seconds: Double) -> Date { origin.addingTimeInterval(seconds) }
var clock = PlaybackClock()
clock.update(elapsed: 20, timestamp: origin, playing: true, at: origin)
near("clock interpolates a playing snapshot", clock.position(at: clockTime(2)), 22)
clock.update(elapsed: 20, timestamp: origin, playing: true, at: clockTime(5))
near("identical polls do not re-anchor playback", clock.position(at: clockTime(5)), 25)
clock.update(elapsed: 20, timestamp: origin, playing: false, at: clockTime(5))
near("pause event before refreshed position freezes the displayed time", clock.position(at: clockTime(30)), 25)
clock.update(elapsed: 25, timestamp: clockTime(5), playing: false, at: clockTime(6))
near("fresh paused position is adopted", clock.position(at: clockTime(40)), 25)
clock.update(elapsed: 25, timestamp: clockTime(5), playing: true, at: clockTime(40))
near("resume with stale timestamp does not count the pause", clock.position(at: clockTime(40)), 25)
clock.update(elapsed: 25, timestamp: clockTime(5), playing: true, at: clockTime(42))
near("duplicate resumed snapshot continues from the frozen position", clock.position(at: clockTime(42)), 27)
clock.update(elapsed: 25, timestamp: clockTime(40), playing: true, at: clockTime(42))
near("timestamp-only refresh is adopted even with unchanged elapsed", clock.position(at: clockTime(42)), 27)
let unchangedClock = clock
clock.update(elapsed: 25, timestamp: clockTime(40), playing: true, at: clockTime(43))
expect("identical metadata does not trigger an observable clock change", clock, unchangedClock)
var timestampOnly = PlaybackClock()
timestampOnly.update(elapsed: 30, timestamp: origin, playing: true, at: origin)
timestampOnly.update(elapsed: 30, timestamp: clockTime(10), playing: true, at: clockTime(10))
near("timestamp refresh corrects playback even when pause/resume happened between polls", timestampOnly.position(at: clockTime(10)), 30)
clock.update(elapsed: 70, timestamp: clockTime(44), playing: false, at: clockTime(44))
near("seek while paused updates visible position", clock.position(at: clockTime(50)), 70)
clock.update(elapsed: 10, timestamp: clockTime(50), playing: true, at: clockTime(51))
near("seek backward while playing updates visible position", clock.position(at: clockTime(51)), 11)

var localClock = PlaybackClock()
localClock.update(elapsed: 40, timestamp: origin, playing: true, at: origin)
localClock.setPlaying(false, at: clockTime(2))
near("local pause freezes interpolated position rather than last raw elapsed", localClock.position(at: clockTime(60)), 42)
localClock.update(elapsed: 40, timestamp: origin, playing: false, at: clockTime(3))
localClock.setPlaying(true, at: clockTime(60))
localClock.update(elapsed: 40, timestamp: origin, playing: true, at: clockTime(61))
near("local resume does not reuse the pre-pause timestamp", localClock.position(at: clockTime(61)), 43)
localClock.setPlaying(false, at: clockTime(62))
near("second pause cycle freezes correctly", localClock.position(at: clockTime(100)), 44)
localClock.setPlaying(true, at: clockTime(100))
near("second resume cycle preserves the lyric position", localClock.position(at: clockTime(101)), 45)
localClock.update(elapsed: 40, timestamp: origin, playing: false, at: clockTime(102), reset: true)
near("new track or source resets even with identical snapshot payload", localClock.position(at: clockTime(102)), 40)

var staleResume = PlaybackClock()
staleResume.update(elapsed: 11.668, timestamp: origin, playing: false, at: origin)
staleResume.update(elapsed: 11.668, timestamp: origin, playing: true, at: clockTime(19.695))
near("captured Apple Music stale resume stays at 11.668 seconds", staleResume.position(at: clockTime(19.695)), 11.668)
expect("long pause does not jump onto an empty trailing lyric",
       KaraokeTimeline.state(times: [0, 20], at: staleResume.position(at: clockTime(19.695)), lead: 0.3).current, 0)
staleResume.update(elapsed: 11.828, timestamp: clockTime(19), playing: true, at: clockTime(21))
near("fresh Apple Music position replaces provisional resume anchor", staleResume.position(at: clockTime(21)), 13.828)

var noTimestamp = PlaybackClock()
noTimestamp.update(elapsed: 4, timestamp: nil, playing: true, at: origin)
noTimestamp.update(elapsed: 4, timestamp: nil, playing: true, at: clockTime(5))
near("missing timestamps do not restart interpolation on every poll", noTimestamp.position(at: clockTime(5)), 9)
var futureTimestamp = PlaybackClock()
futureTimestamp.update(elapsed: 4, timestamp: clockTime(1), playing: true, at: origin)
near("future timestamp never moves lyrics backward", futureTimestamp.position(at: origin), 4)
var variableSpeed = PlaybackClock()
variableSpeed.update(elapsed: 10, timestamp: origin, playing: true, at: origin, rate: 1.5)
near("playback speed advances lyrics at the reported rate", variableSpeed.position(at: clockTime(4)), 16)
variableSpeed.update(elapsed: 10, timestamp: origin, playing: true, at: clockTime(4), rate: 0.5)
near("speed-only update preserves position at the switch", variableSpeed.position(at: clockTime(6)), 17)

// MARK: - Adapter subprocess deadline

let preciseTiming = PlaybackTiming(snapshot: [
    "elapsedTimeMicros": 4_950_332.0, "durationMicros": 260_826_000.0, "timestampEpochMicros": 1_000_716_257.0
])
near("precise playback elapsed remains in seconds", preciseTiming.elapsed, 4.950332)
near("precise duration remains in seconds for lyric matching", preciseTiming.duration, 260.826)
near("timestamp keeps its fractional second", preciseTiming.timestamp?.timeIntervalSince1970 ?? 0, 1000.716257)
let legacyTiming = PlaybackTiming(snapshot: [
    "elapsedTime": 4.950332, "duration": 260.826, "timestamp": "1970-01-01T00:16:40Z"
])
near("previous adapter elapsed still works", legacyTiming.elapsed, 4.950332)
near("previous adapter timestamp still works", legacyTiming.timestamp?.timeIntervalSince1970 ?? 0, 1000)
let fractionalTiming = PlaybackTiming(snapshot: ["timestamp": "1970-01-01T00:16:40.716257Z"])
near("fractional ISO timestamp still works", fractionalTiming.timestamp?.timeIntervalSince1970 ?? 0, 1000.716257)
let frameTime = Date(timeIntervalSince1970: 1000.8)
var preciseClock = PlaybackClock()
preciseClock.update(elapsed: preciseTiming.elapsed, timestamp: preciseTiming.timestamp, playing: true, at: frameTime)
expect("fractional anchor keeps the following lyric from appearing early",
       KaraokeTimeline.state(times: [0, 5.5], at: preciseClock.position(at: frameTime), lead: 0).current, 0)
let preciseResponse = AdapterProcess.snapshot(arguments: ["-e",
    "print '{\"precise\":true}' if exists $ENV{MEDIAREMOTEADAPTER_OPTION_micros}"])
expect("metadata and queue reads request precise adapter timing", preciseResponse?["precise"] as? Bool, true)

let adapterStart = Date()
expect("a hung adapter returns no snapshot", AdapterProcess.run(arguments: ["-e", "$SIG{TERM} = 'IGNORE'; sleep 10"], timeout: 0.15), nil)
expect("a hung adapter returns promptly", Date().timeIntervalSince(adapterStart) < 1, true)
let adapterPayload = AdapterProcess.run(arguments: ["-e", "print 'x' x 262144"])
expect("the next adapter call recovers and carries artwork-sized output", adapterPayload?.count, 262144)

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
