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

// MARK: - Playback modes: only supported actions, no invented off state

let unknownModes = PlaybackModes()
expect("unknown player has no shuffle action", unknownModes.canShuffle, false)
expect("unknown player has no repeat action", unknownModes.canRepeat, false)
let musicModes = PlaybackModes(snapshot: ["bundleIdentifier": "com.apple.Music"])
expect("bundled adapter can toggle Apple Music shuffle", musicModes.canShuffle, true)
expect("bundled adapter can cycle Apple Music repeat", musicModes.canRepeat, true)
expect("missing shuffle state remains unknown", musicModes.shuffle, nil)
expect("missing repeat state remains unknown", musicModes.repeatMode, nil)
expect("browser does not imply shuffle support", PlaybackModes(snapshot: ["bundleIdentifier": "com.apple.Safari"]).canShuffle, false)
expect("browser does not imply repeat support", PlaybackModes(snapshot: ["bundleIdentifier": "com.google.Chrome"]).canRepeat, false)
let advertised = PlaybackModes(snapshot: ["supportedCommands": [["id": 6, "enabled": true], ["id": 7, "enabled": false]], "shuffleMode": 3, "repeatMode": 2])
expect("advertised shuffle is available", advertised.canShuffle, true)
expect("disabled repeat stays unavailable", advertised.canRepeat, false)
expect("advertised shuffle state is preserved", advertised.shuffle, 3)
expect("repeat-one state is preserved", advertised.repeatMode, 2)
expect("explicit capability list overrides Apple Music fallback", PlaybackModes(snapshot: ["bundleIdentifier": "com.apple.Music", "supportedCommands": []]).canShuffle, false)
expect("command without enabled flag stays unavailable", PlaybackModes(snapshot: ["supportedCommands": [["id": 6]]]).canShuffle, false)
expect("unrecognized shuffle state stays unknown", PlaybackModes(snapshot: ["shuffleMode": 0]).shuffle, nil)
expect("unrecognized repeat state stays unknown", PlaybackModes(snapshot: ["repeatMode": 4]).repeatMode, nil)

// A complete click cycle must also clear the other mode, including when initial state is unknown.
expect("unreported modes do not imply normal playback", musicModes.reportedMode, nil)
expect("first click selects shuffle without assuming an initial state", musicModes.next(after: nil), .shuffle)
expect("normal advances to shuffle", musicModes.next(after: .normal), .shuffle)
expect("shuffle advances to repeat all", musicModes.next(after: .shuffle), .repeatAll)
expect("repeat all advances to repeat one", musicModes.next(after: .repeatAll), .repeatOne)
expect("repeat one returns to normal", musicModes.next(after: .repeatOne), .normal)
expect("shuffle request clears repeat", musicModes.commands(for: .shuffle), [["shuffle", "3"], ["repeat", "1"]])
expect("repeat all request clears shuffle", musicModes.commands(for: .repeatAll), [["shuffle", "1"], ["repeat", "3"]])
expect("repeat one request clears shuffle", musicModes.commands(for: .repeatOne), [["shuffle", "1"], ["repeat", "2"]])
expect("normal request clears both modes", musicModes.commands(for: .normal), [["shuffle", "1"], ["repeat", "1"]])
expect("unsupported player has no next mode", unknownModes.next(after: nil), nil)
expect("shuffle-only player skips repeat", advertised.next(after: .shuffle), .normal)
expect("shuffle-only player does not send repeat setters", advertised.commands(for: .normal), [["shuffle", "1"]])
expect("reported repeat one determines the displayed mode", PlaybackModes(snapshot: ["shuffleMode": 1, "repeatMode": 2]).reportedMode, .repeatOne)
expect("reported normal differs from unknown", PlaybackModes(snapshot: ["shuffleMode": 1, "repeatMode": 1]).reportedMode, .normal)

// Apple Music's native mode changes arrive in supported-command options, without a track change.
func musicSnapshot(shuffle: Any = 1, repeatMode: Any = 1) -> [String: Any] {
    ["bundleIdentifier": "com.apple.Music", "title": "Same song", "supportedCommands": [
        ["id": 6, "enabled": true, "options": ["kMRMediaRemoteCommandInfoShuffleMode": shuffle]],
        ["id": 7, "enabled": true, "options": ["kMRMediaRemoteCommandInfoRepeatMode": repeatMode]]
    ]]
}
let liveNormal = PlaybackModes(snapshot: musicSnapshot())
let liveShuffle = PlaybackModes(snapshot: musicSnapshot(shuffle: 3))
let liveRepeatAll = PlaybackModes(snapshot: musicSnapshot(repeatMode: 3))
let liveRepeatOne = PlaybackModes(snapshot: musicSnapshot(repeatMode: 2))
expect("Music command options report normal playback", liveNormal.reportedMode, .normal)
expect("Music command options report shuffle", liveShuffle.reportedMode, .shuffle)
expect("Music command options report repeat all", liveRepeatAll.reportedMode, .repeatAll)
expect("Music command options report repeat one", liveRepeatOne.reportedMode, .repeatOne)
expect("an external mode change updates state with identical track metadata", liveNormal == liveRepeatOne, false)
expect("next click follows Music's external repeat-one selection", liveRepeatOne.next(after: liveRepeatOne.reportedMode), .normal)
var topLevelMode = musicSnapshot()
topLevelMode["shuffleMode"] = 3
expect("top-level mode takes precedence over command options", PlaybackModes(snapshot: topLevelMode).reportedMode, .shuffle)
expect("invalid command-option mode stays unknown", PlaybackModes(snapshot: musicSnapshot(shuffle: 0)).shuffle, nil)
expect("string command-option mode stays unknown", PlaybackModes(snapshot: musicSnapshot(repeatMode: "3")).repeatMode, nil)
expect("boolean command-option mode stays unknown", PlaybackModes(snapshot: musicSnapshot(shuffle: NSNumber(value: true))).shuffle, nil)
let simultaneous = PlaybackModes(snapshot: musicSnapshot(shuffle: 3, repeatMode: 2))
expect("simultaneous shuffle and repeat keep the repeat symbol", simultaneous.reportedMode, .repeatOne)
expect("simultaneous shuffle and repeat show the shuffle mark", simultaneous.shuffleAndRepeat, true)
expect("repeat by itself has no shuffle mark", liveRepeatAll.shuffleAndRepeat, false)
expect("album shuffle also reports an active shuffle mode", PlaybackModes(snapshot: musicSnapshot(shuffle: 2)).reportedMode, .shuffle)
expect("unrelated command options cannot supply Music modes", PlaybackModes(snapshot: ["supportedCommands": [["id": 42, "options": ["kMRMediaRemoteCommandInfoShuffleMode": 3]]]]).shuffle, nil)
expect("old mode snapshot does not acknowledge a shuffle request", liveNormal.confirms(.shuffle), false)
expect("matching snapshot acknowledges a shuffle request", liveShuffle.confirms(.shuffle), true)
expect("repeat all acknowledges only repeat all", liveRepeatAll.confirms(.repeatAll), true)
expect("repeat all does not acknowledge repeat one", liveRepeatAll.confirms(.repeatOne), false)
expect("combined shuffle and repeat cannot acknowledge clearing shuffle", simultaneous.confirms(.repeatOne), false)
expect("normal snapshot acknowledges clearing both modes", liveNormal.confirms(.normal), true)
expect("legacy adapters without state can finish a successful request", musicModes.confirms(.shuffle), true)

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

// MARK: - Verified upcoming track, automatic fallback and bounded right-to-left handoff
func upcomingPacket() -> [String: Any] {
    ["bundleIdentifier": "com.apple.Music", "contentItemIdentifier": "current",
     "upNext": ["source": "com.apple.Music", "currentID": "current", "next": ["id": "next", "title": "Next song", "artist": "Artist"]]]
}
let upcoming = UpNextSnapshot(snapshot: upcomingPacket())?.next
expect("queue preview uses its real title", upcoming?.title, "Next song")
expect("queue preview keeps its source identity", upcoming?.source, "com.apple.Music")
var changedSourceQueue = upcomingPacket()
changedSourceQueue["bundleIdentifier"] = "com.apple.Safari"
expect("queue from another source is rejected", UpNextSnapshot(snapshot: changedSourceQueue), nil)
var changedItemQueue = upcomingPacket()
changedItemQueue["contentItemIdentifier"] = "a different current song"
expect("queue for a stale current item is rejected", UpNextSnapshot(snapshot: changedItemQueue), nil)
expect("missing queue does not guess the next song", UpNextSnapshot(snapshot: ["bundleIdentifier": "com.apple.Music"]), nil)
expect("boolean identifiers cannot masquerade as item IDs", UpcomingTrack.identifier(NSNumber(value: true)), nil)
expect("numeric browser identifiers remain comparable", UpcomingTrack.identifier(NSNumber(value: 123)), "123")
var noNext = upcomingPacket()
noNext["upNext"] = ["source": "com.apple.Music", "currentID": "current", "next": NSNull()]
expect("end of queue has no upcoming track", UpNextSnapshot(snapshot: noNext)?.next, nil)
var malformedNext = upcomingPacket()
malformedNext["upNext"] = ["source": "com.apple.Music", "currentID": "current", "next": ["id": "next", "title": "  "]]
expect("blank upcoming titles are rejected", UpNextSnapshot(snapshot: malformedNext), nil)
expect("selected preview falls back when no next song is exposed", RightSlotContent.upNext.resolved(for: nil), .playbackModes)
expect("selected preview returns when a real next song appears", RightSlotContent.upNext.resolved(for: upcoming), .upNext)
expect("explicit controls choice stays controls even with a queue", RightSlotContent.playbackModes.resolved(for: upcoming), .playbackModes)
expect("known next song is promoted", TrackHandoff.promotes(upcoming, source: "com.apple.Music", previousID: "current", currentID: "next"), true)
expect("same-track metadata refresh does not animate", TrackHandoff.promotes(upcoming, source: "com.apple.Music", previousID: "next", currentID: "next"), false)
expect("a skipped-to unrelated song does not fake a promotion", TrackHandoff.promotes(upcoming, source: "com.apple.Music", previousID: "current", currentID: "elsewhere"), false)
expect("switching players cannot promote the old queue", TrackHandoff.promotes(upcoming, source: "com.apple.Safari", previousID: "current", currentID: "next"), false)
expect("cold startup cannot animate a handoff", TrackHandoff.promotes(upcoming, source: "com.apple.Music", previousID: nil, currentID: "next"), false)
let repeatingNext = UpcomingTrack(source: "com.apple.Music", packet: ["id": "current", "title": "Same song", "repeating": true])
expect("repeat-one can show the current track again", repeatingNext?.repeating, true)
expect("repeat-one does not trigger a new-song handoff", TrackHandoff.promotes(repeatingNext, source: "com.apple.Music", previousID: "old", currentID: "current"), false)
do {
    let effect = TrackHandoff(direction: .forward, started: origin)
    near("handoff begins on the right", effect.progress(at: origin) ?? -1, 0)
    near("handoff crosses centre at half its duration", effect.progress(at: origin.addingTimeInterval(TrackHandoff.duration / 2)) ?? -1, 0.5)
    expect("handoff expires without a lingering animation", effect.progress(at: origin.addingTimeInterval(TrackHandoff.duration + 0.01)), nil)
    near("a slightly older render timestamp holds the starting position", effect.progress(at: origin.addingTimeInterval(-0.01)) ?? -1, 0)
    let positions = (0..<100).compactMap { effect.progress(at: origin.addingTimeInterval(Double($0) * TrackHandoff.duration / 100)) }
    let forward = positions.map { TrackHandoff.Direction.forward.position(at: $0) }
    let backward = positions.map { TrackHandoff.Direction.backward.position(at: $0) }
    expect("handoff moves steadily right to left", zip(forward, forward.dropFirst()).allSatisfy { $0 >= $1 }, true)
    expect("Previous mirrors the artwork path", zip(backward, backward.dropFirst()).allSatisfy { $0 <= $1 }, true)
    let middle = origin.addingTimeInterval(TrackHandoff.duration / 2)
    expect("visualizer ripple accompanies the moving artwork", effect.ripple(at: middle, position: 0.5) > 0.9, true)
    expect("ripple stays localized instead of jumping the whole panel", effect.ripple(at: middle, position: 0) < 0.001, true)
    near("ripple stops when the handoff ends", Double(effect.ripple(at: origin.addingTimeInterval(1), position: 0.5)), 0)
    let reverseEffect = TrackHandoff(direction: .backward, started: origin)
    let early = origin.addingTimeInterval(TrackHandoff.duration / 3)
    near("Previous mirrors the ripple", Double(reverseEffect.ripple(at: early, position: 0.3)),
         Double(effect.ripple(at: early, position: 0.7)))
}
let music = "com.apple.Music"
let oldCurrent = UpcomingTrack(source: music, packet: ["id": "current", "title": "Outgoing"])
expect("Previous button reverses when the player confirms a different track",
       TrackHandoff.direction(source: music, previousID: "current", currentID: "earlier", oldNext: upcoming,
                              newNext: nil, requestedPrevious: true), .backward)
expect("Previous restarting the same track does not animate",
       TrackHandoff.direction(source: music, previousID: "current", currentID: "current", oldNext: upcoming,
                              newNext: nil, requestedPrevious: true), nil)
expect("native Previous reverses when the outgoing cover is now next",
       TrackHandoff.direction(source: music, previousID: "current", currentID: "earlier", oldNext: upcoming,
                              newNext: oldCurrent, requestedPrevious: false), .backward)
expect("a two-track repeat-all queue still advances into its verified next track",
       TrackHandoff.direction(source: music, previousID: "current", currentID: "next", oldNext: upcoming,
                              newNext: oldCurrent, requestedPrevious: false), .forward)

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

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
