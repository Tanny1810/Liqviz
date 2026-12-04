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
    let origin = Date(timeIntervalSince1970: 1_000)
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

// MARK: - Adapter subprocess deadline

let adapterStart = Date()
expect("a hung adapter returns no snapshot", AdapterProcess.run(arguments: ["-e", "$SIG{TERM} = 'IGNORE'; sleep 10"], timeout: 0.15), nil)
expect("a hung adapter returns promptly", Date().timeIntervalSince(adapterStart) < 1, true)
let adapterPayload = AdapterProcess.run(arguments: ["-e", "print 'x' x 262144"])
expect("the next adapter call recovers and carries artwork-sized output", adapterPayload?.count, 262144)

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
