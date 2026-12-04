// Now playing (title, artist, artwork, position) from the bundled media adapter, synced lyrics from LRCLIB, and
// playback commands. Polls once a second.

import AppKit
import SwiftUI

@MainActor
final class Player: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var art: NSImage?
    @Published var palette: [Color] = [Color(red: 0.55, green: 0.3, blue: 0.9), .pink, .blue]
    @Published var lines: [LyricLine] = []
    /// The chosen visualizer. Saved; the separator runs only for the stem visualizers.
    @Published var visualizer = Visualizer.saved {
        didSet {
            UserDefaults.standard.set(visualizer.rawValue, forKey: "visualizer")
            Helpers.shared.setStems(visualizer.usesStems)
        }
    }
    /// Each lyric line's width at the rendered base font size (for shrink-then-slide).
    var lineWidths: [CGFloat] = []
    @Published private(set) var playbackModes = PlaybackModes()
    @Published private(set) var pendingMode: PlaybackMode?
    private var modeRevision = 0
    private var snapshotRevision = 0
    var modeCommandPending: Bool { pendingMode != nil }
    @Published private(set) var modeError: String?
    // Fallback for players/adapters that omit live mode metadata; reported state always takes precedence.
    @Published private(set) var requestedMode: PlaybackMode?
    var displayedMode: PlaybackMode? { pendingMode ?? playbackModes.reportedMode ?? requestedMode }
    @Published private var clock = PlaybackClock()
    @Published private(set) var playing = false
    /// The pointer is over the notch and glass: the glass shows playback controls.
    @Published var hovering = false
    @Published var hoveringArtwork = false
    @Published var hoveringNextArtwork = false
    @Published private(set) var nextTrack: UpcomingTrack?
    private(set) var nextArtwork: NSImage?
    @Published private(set) var handoff: TrackHandoff?
    private(set) var handoffArtwork: NSImage?
    private(set) var outgoingArtwork: NSImage?
    private var currentItemID: String?
    private var previousRequestedAt: Date?
    private var pollRunning = false
    /// The app that is playing, as reported by Now Playing.
    private var sourceApp = ""
    private var lastPlaying = Date()
    /// Nothing has played for 3 s (animations paused).
    @Published var idle = false
    /// Nothing has played for 15 s: the glass melts away until playback (or a hover) brings it back.
    @Published var away = false
    private var duration: Double = 0
    private var lyricTrack: LyricTrack?
    private var lyricTask: Task<Void, Never>?
    private var artKey = ""
    private var album = ""

    /// Sends a transport command to the playing app, then refreshes.
    func send(_ command: Int) {
        guard !adapterScript.isEmpty else { return }
        snapshotRevision += 1 // a queue read started before this transport action is stale
        if command == 5 { previousRequestedAt = Date() }
        if command == 4 { previousRequestedAt = nil }
        if command == 2 {
            clock.setPlaying(!playing, at: Date())
            playing = clock.playing   // show the new state at once; the next poll confirms it
        }
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = [adapterScript, adapterFramework, "send", "\(command)"]
            do { try p.run(); p.waitUntilExit() }
            catch { NSLog("Playback command: \(error)") }
            try? await Task.sleep(for: .milliseconds(400))
            await MainActor.run {
                self.poll()
            }
        }
    }

    func cyclePlaybackMode() {
        guard !adapterScript.isEmpty, !modeCommandPending,
              let next = playbackModes.next(after: displayedMode) else { return }
        let commands = playbackModes.commands(for: next)
        let source = sourceApp
        modeRevision += 1
        snapshotRevision += 1
        let revision = modeRevision
        pendingMode = next // immediate feedback while Music acknowledges the requested mode
        modeError = nil
        Task.detached {
            var success = true
            for command in commands {
                guard await self.modeRevision == revision else { return }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
                process.arguments = [adapterScript, adapterFramework] + command
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 { success = false; break }
                } catch { success = false; break }
            }
            var confirmed: [String: Any]?
            if success {
                let deadline = ContinuousClock.now + .seconds(1)
                repeat {
                    guard await self.modeRevision == revision else { return }
                    if let snapshot = Self.readSnapshot() {
                        if let reportedSource = snapshot["bundleIdentifier"] as? String, reportedSource != source {
                            await MainActor.run { if self.modeRevision == revision { self.apply(snapshot) } }
                            return
                        }
                        if snapshot["bundleIdentifier"] as? String == source,
                           PlaybackModes(snapshot: snapshot).confirms(next) { confirmed = snapshot; break }
                    }
                    try? await Task.sleep(for: .milliseconds(40))
                } while ContinuousClock.now < deadline
                success = confirmed != nil
            }
            let succeeded = success
            let snapshot = confirmed
            await MainActor.run {
                guard self.modeRevision == revision else { return }
                self.modeRevision += 1
                self.snapshotRevision += 1 // discard polls that began before this acknowledgement
                if let snapshot { self.apply(snapshot) }
                self.requestedMode = succeeded ? next : nil
                self.pendingMode = nil
                self.modeError = succeeded ? nil : "Could not change playback mode. Try again."
                if !succeeded { self.poll() }
            }
        }
    }

    /// Brings the playing app to the front (Firefox cannot be told which tab).
    func openSource() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sourceApp) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func position(at now: Date) -> Double { clock.position(at: now) }

    func start() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in Task { @MainActor in self.poll() } }
        poll()
    }

    private func poll() {
        guard !adapterScript.isEmpty, !pollRunning else { return }
        pollRunning = true
        let revision = snapshotRevision
        let includeQueue = Tuning.shared.rightSlot == .upNext
        if !includeQueue && nextTrack != nil { nextArtwork = nil; nextTrack = nil }
        Task.detached {
            let json = Self.readSnapshot(includeQueue: includeQueue)
            await MainActor.run {
                self.pollRunning = false
                guard self.snapshotRevision == revision else { return }
                if let json { self.apply(json) }
                else { self.nextArtwork = nil; self.nextTrack = nil }
            }
        }
    }

    nonisolated private static func readSnapshot(includeQueue: Bool = false) -> [String: Any]? {
        let arguments = [adapterScript, adapterFramework, includeQueue ? "get_queue" : "get"]
        if let snapshot = AdapterProcess.snapshot(arguments: arguments) {
            return snapshot
        }
        // Keep metadata and controls available with an older adapter or a stalled queue lookup.
        if includeQueue, var fallback = readSnapshot() {
            fallback["upNext"] = NSNull()
            return fallback
        }
        return nil
    }

    private func apply(_ j: [String: Any]) {
        let modes = PlaybackModes(snapshot: j)
        if modes != playbackModes { playbackModes = modes }
        let title = j["title"] as? String ?? ""
        let artist = j["artist"] as? String ?? ""
        album = j["album"] as? String ?? ""
        let timing = PlaybackTiming(snapshot: j)
        duration = timing.duration
        let nowPlaying = j["playing"] as? Bool ?? false
        let source = j["bundleIdentifier"] as? String ?? sourceApp
        let sourceChanged = source != sourceApp
        let itemID = UpcomingTrack.identifier(j["contentItemIdentifier"])
        let itemChanged = itemID != currentItemID
        let now = Date()
        let incomingNext = UpNextSnapshot(snapshot: j)?.next
        let requestedPrevious = previousRequestedAt.map { now.timeIntervalSince($0) < 1.5 } ?? false
        let direction = sourceChanged ? nil : TrackHandoff.direction(
            source: source, previousID: currentItemID, currentID: itemID, oldNext: nextTrack,
            newNext: incomingNext, requestedPrevious: requestedPrevious)
        let promotedArtwork = direction == .forward ? nextArtwork : nil
        if sourceChanged {
            modeRevision += 1
            snapshotRevision += 1
            pendingMode = nil
            requestedMode = nil
            modeError = nil
        }
        if sourceChanged || itemChanged {
            previousRequestedAt = nil
            if let direction, Tuning.shared.rightSlot == .upNext,
               nextTrack != nil || incomingNext != nil,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                outgoingArtwork = direction == .forward ? art : nil
                handoffArtwork = direction == .forward ? promotedArtwork : art
                let event = TrackHandoff(direction: direction, started: now)
                handoff = event
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(TrackHandoff.duration))
                    guard let self, self.handoff == event else { return }
                    self.handoff = nil
                    self.handoffArtwork = nil
                    self.outgoingArtwork = nil
                }
            } else {
                handoff = nil
                handoffArtwork = nil
                outgoingArtwork = nil
            }
        }
        currentItemID = itemID
        if j.keys.contains("upNext") {
            if incomingNext != nextTrack {
                nextArtwork = incomingNext?.artworkData.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) }
                nextTrack = incomingNext
            }
        } else if sourceChanged || itemChanged {
            nextArtwork = nil
            nextTrack = nil
        }
        var updatedClock = clock
        updatedClock.update(elapsed: timing.elapsed, timestamp: timing.timestamp,
                            playing: nowPlaying, at: now,
                            reset: title != self.title || artist != self.artist || sourceChanged || itemChanged,
                            rate: j["playbackRate"] as? Double)
        if updatedClock != clock { clock = updatedClock }
        if nowPlaying != playing { playing = nowPlaying }
        sourceApp = source
        // Idle 3 s after playback stops: every animation pauses until it plays again.
        if playing { lastPlaying = now }
        let nowIdle = !playing && now.timeIntervalSince(lastPlaying) > 3
        if nowIdle != idle { DrawClock.paused = nowIdle; idle = nowIdle; Backdrop.shared.setIdle(nowIdle) }
        let nowAway = !playing && now.timeIntervalSince(lastPlaying) > Tuning.shared.awayAfter
        if nowAway != away { away = nowAway }
        if title != self.title || artist != self.artist || sourceChanged || itemChanged {
            self.title = title
            self.artist = artist
            art = promotedArtwork
            artKey = ""
            lookUpArtworkIfMissing()
        }
        // Every poll, not only on a title change: another take with the same tags differs only in length.
        fetchLyrics()
        // Artwork can arrive a poll or two after the title, so load it whenever it changes.
        // Plain equality: a byte compare. (`.count` on this ~100 KB bridged string walked every character each poll.)
        if let b64 = j["artworkData"] as? String, b64 != artKey,
           let d = Data(base64Encoded: b64), let img = NSImage(data: d) {
            artKey = b64
            art = img
            palette = Self.palette(of: img)
            if let c = NSColor(palette[0]).usingColorSpace(.sRGB) {
                Tuning.shared.albumHue = OKLCH.hue(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
            }
        }
    }

    /// Firefox (YT Music) sends no artwork to Now Playing. If none has arrived 2 s after a new song, take the best
    /// match's cover from the iTunes Search API (free, no key).
    /// Only an exact enough match counts (same artist, and the same album or most of the title's words); a wrong
    /// cover is worse than the music-note tile.
    private func lookUpArtworkIfMissing() {
        let key = "\(title)|\(artist)", title = title, artist = artist, album = album
        guard !title.isEmpty else { return }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "*" }.map(String.init).filter { $0.count > 1 && !$0.contains("*") })
        }
        func search(_ term: String, _ entity: String) async -> [[String: Any]] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [URLQueryItem(name: "term", value: term), URLQueryItem(name: "entity", value: entity),
                            URLQueryItem(name: "limit", value: "25")]
            guard let (data, _) = try? await URLSession.shared.data(from: c.url!) else { return [] }
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard self.art == nil, key == "\(self.title)|\(self.artist)" else { return }
            let a = artist.lowercased()
            let byArtist = { (r: [String: Any]) in (r["artistName"] as? String)?.lowercased().contains(a) == true }
            var pick: [String: Any]?
            if !album.isEmpty {
                pick = await search("\(artist) \(album)", "album").first {
                    byArtist($0) && (($0["collectionName"] as? String)?.lowercased().hasPrefix(album.lowercased()) == true)
                }
            }
            if pick == nil {
                let want = words(title)
                pick = await search("\(artist) \(title)", "song").first {
                    let have = words($0["trackName"] as? String ?? "")
                    return byArtist($0) && !want.isEmpty && Double(want.intersection(have).count) / Double(want.count) >= 0.6
                }
            }
            guard let small = pick?["artworkUrl100"] as? String,
                  let url = URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
                  let (img, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: img),
                  self.art == nil, key == "\(self.title)|\(self.artist)" else { return }
            self.art = image
            self.palette = Self.palette(of: image)
            if let c = NSColor(self.palette[0]).usingColorSpace(.sRGB) {
                Tuning.shared.albumHue = OKLCH.hue(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
            }
        }
    }

    private func fetchLyrics() {
        let track = LyricTrack(title: title, artist: artist, duration: duration)
        if let last = lyricTrack, last.sameSong(as: track) { return }
        lyricTrack = track
        lyricTask?.cancel()
        lines = []
        guard !title.isEmpty, duration > 0 else { return }
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        lyricTask = Task {
            guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
                  !Task.isCancelled,
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let hit = track.bestLyricMatch(in: arr),
                  let lrc = hit["syncedLyrics"] as? String else { return }
            let parsed = KaraokeTimeline.parseLRC(lrc)
            if track == self.lyricTrack {
                self.lines = parsed
                let font = NSFont.systemFont(ofSize: LyricMarquee.fontSize, weight: .semibold)
                self.lineWidths = parsed.map { ($0.text as NSString).size(withAttributes: [.font: font]).width }
            }
        }
    }

    /// Three vivid colours from the artwork: hue buckets weighted by saturation and brightness.
    static func palette(of img: NSImage) -> [Color] {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [.purple, .pink, .blue] }
        let size = 24
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [.purple] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        let px = ctx.data!.bindMemory(to: UInt8.self, capacity: size * size * 4)
        var buckets = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in 0..<(size * size) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let c = NSColor(red: r, green: g, blue: b, alpha: 1)
            let w = c.saturationComponent * c.brightnessComponent + 0.02
            let k = min(11, Int(c.hueComponent * 12))
            buckets[k] = (buckets[k].w + w, buckets[k].r + r * w, buckets[k].g + g * w, buckets[k].b + b * w)
        }
        let top = buckets.sorted { $0.w > $1.w }.prefix(3).filter { $0.w > 0 }
        let colors = top.map { b -> Color in
            let c = NSColor(red: b.r / b.w, green: b.g / b.w, blue: b.b / b.w, alpha: 1)
            // lift dull colours so the glow reads on a dark desktop
            return Color(nsColor: NSColor(hue: c.hueComponent, saturation: max(c.saturationComponent, 0.45),
                                          brightness: max(c.brightnessComponent, 0.75), alpha: 1))
        }
        return colors.count >= 3 ? colors : colors + [.purple, .pink, .blue].prefix(3 - colors.count)
    }
}
