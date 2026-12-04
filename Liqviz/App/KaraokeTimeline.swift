// Picks which synced lyric line is current. Lines hand off a little early, so you can read a line before it is
// sung. Pure logic with no app dependencies, so scripts/test.sh can compile it alone.

import Foundation

struct LyricLine: Equatable {
    let time: Double
    let text: String
}

/// The song lyrics were fetched for. Two takes can share title and artist but not length (album vs single edit,
/// studio vs live), so length is part of what makes a song.
struct LyricTrack: Equatable {
    let title: String
    let artist: String
    let duration: Double

    /// The same lyrics apply: same title and artist, lengths within 2 s (reported lengths jitter by fractions of a
    /// second; the lyric lookup itself allows 3 s). An unknown length (0) differs from a known one, so lyrics load
    /// once the length arrives.
    func sameSong(as other: LyricTrack) -> Bool {
        title == other.title && artist == other.artist && (duration > 0) == (other.duration > 0)
            && abs(duration - other.duration) <= 2
    }

    func bestLyricMatch(in candidates: [[String: Any]]) -> [String: Any]? {
        func normalize(_ name: String) -> String {
            name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        let titleKey = normalize(title), artistKey = normalize(artist)
        return candidates.compactMap { item -> (item: [String: Any], score: Double)? in
            guard let lyrics = item["syncedLyrics"] as? String, !lyrics.isEmpty,
                  let length = item["duration"] as? Double, abs(length - duration) <= 3 else { return nil }
            let titlePenalty = normalize(item["trackName"] as? String ?? "") == titleKey ? 0.0 : 6.0
            let artistPenalty = normalize(item["artistName"] as? String ?? "") == artistKey ? 0.0 : 2.0
            return (item, abs(length - duration) + titlePenalty + artistPenalty)
        }.min { $0.score < $1.score }?.item
    }
}

struct KaraokeState: Equatable {
    /// Index of the line to show now, or nil before the first line is due.
    let current: Int?
    /// Index of the line after it, or nil after the last line.
    let next: Int?
}

/// Playback timing from either the precise adapter snapshot or its older seconds-based response.
struct PlaybackTiming {
    let elapsed: Double
    let duration: Double
    let timestamp: Date?

    init(snapshot: [String: Any]) {
        func seconds(_ key: String) -> Double {
            if let micros = snapshot[key + "Micros"] as? Double { return micros / 1_000_000 }
            return snapshot[key] as? Double ?? 0
        }
        elapsed = seconds("elapsedTime")
        duration = seconds("duration")
        if let micros = snapshot["timestampEpochMicros"] as? Double, micros.isFinite {
            timestamp = Date(timeIntervalSince1970: micros / 1_000_000)
        } else if let raw = snapshot["timestamp"] as? String {
            timestamp = try? Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains(".")).parse(raw)
        } else {
            timestamp = nil
        }
    }
}

/// Interpolates an elapsed-time/timestamp pair without counting time spent paused as playback.
struct PlaybackClock: Equatable {
    private(set) var playing = false
    private var elapsed: Double = 0
    private var anchor = Date.distantPast
    private var snapshotElapsed: Double?
    private var snapshotTimestamp: Date?
    private var rate = 1.0

    func position(at now: Date) -> Double {
        max(0, elapsed + (playing ? max(0, now.timeIntervalSince(anchor)) * rate : 0))
    }

    /// Local controls freeze/resume the displayed position immediately, before the adapter confirms the command.
    mutating func setPlaying(_ value: Bool, at now: Date) {
        guard value != playing else { return }
        elapsed = position(at: now)
        anchor = now
        playing = value
    }

    mutating func update(elapsed value: Double, timestamp: Date?, playing: Bool, at now: Date, reset: Bool = false,
                         rate reportedRate: Double? = nil) {
        let newRate = reportedRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        // A playback-state event can precede the new position snapshot. Reusing its old timestamp on resume
        // would add the entire pause to the lyric position. Preserve the frozen position until fresh data arrives.
        if !reset, snapshotElapsed == value, snapshotTimestamp == timestamp {
            setPlaying(playing, at: now)
            if let newRate, newRate != rate {
                elapsed = position(at: now)
                anchor = now
                rate = newRate
            }
            return
        }
        elapsed = max(0, value)
        anchor = timestamp ?? now
        rate = newRate ?? (reset ? 1 : rate)
        self.playing = playing
        snapshotElapsed = value
        snapshotTimestamp = timestamp
    }
}

/// Text is measured and drawn at the same base size. Long rows start with their first words visible.
enum LyricMarquee {
    static let fontSize: CGFloat = 14

    static func offset(width: CGFloat, available: CGFloat, elapsed: Double, duration: Double, current: Bool) -> CGFloat {
        let overflow = max(0, width - available)
        guard current else { return overflow / 2 }
        let progress = min(1, max(0, (elapsed / max(0.5, duration) - 0.1) / 0.75))
        return overflow * (0.5 - progress * progress * (3 - 2 * progress))
    }
}

enum KaraokeTimeline {
    /// A line may appear early by at most this share of the previous line's length, so fast lines
    /// (rap) are not replaced before they are sung.
    static let leadFraction: Double = 0.35

    /// When each line becomes current: its timestamp minus min(lead, leadFraction × previous line's length).
    static func switchTimes(_ times: [Double], lead: Double) -> [Double] {
        times.indices.map { i in
            let cap = i == 0 ? lead : min(lead, leadFraction * (times[i] - times[i - 1]))
            return times[i] - max(cap, 0)
        }
    }

    /// - Parameters:
    ///   - times: line timestamps in seconds, ascending.
    ///   - elapsed: playback position in seconds.
    ///   - lead: the longest a line may hand off before its timestamp.
    static func state(times: [Double], at elapsed: Double, lead: Double) -> KaraokeState {
        state(count: times.count, at: elapsed, lead: lead) { times[$0] }
    }

    static func state(lines: [LyricLine], at elapsed: Double, lead: Double) -> KaraokeState {
        state(count: lines.count, at: elapsed, lead: lead) { lines[$0].time }
    }

    private static func state(count: Int, at elapsed: Double, lead: Double, time: (Int) -> Double) -> KaraokeState {
        // Last index whose switch time has passed.
        var low = 0, high = count - 1
        var current: Int? = nil
        while low <= high {
            let mid = (low + high) / 2
            let stamp = time(mid)
            let cap = mid == 0 ? lead : min(lead, leadFraction * (stamp - time(mid - 1)))
            if stamp - max(cap, 0) <= elapsed {
                current = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        let nextIndex = (current ?? -1) + 1
        return KaraokeState(current: current, next: nextIndex < count ? nextIndex : nil)
    }

    /// Parses synced lyrics in LRC form (`[mm:ss.xx] text`, one line each). Lines without a timestamp are skipped.
    static func parseLRC(_ lrc: String) -> [LyricLine] {
        let rows = lrc.split(whereSeparator: \.isNewline)
        let offset = rows.compactMap { row -> Double? in
            guard row.hasPrefix("[offset:"), row.hasSuffix("]") else { return nil }
            return Double(row.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        }.first ?? 0
        return rows.flatMap { raw -> [LyricLine] in
            var rest = raw
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                guard parts.count == 2, let min = Int(parts[0]), min >= 0,
                      let sec = Double(parts[1]), sec.isFinite, sec >= 0, sec < 60 else { break }
                times.append(max(0, Double(min) * 60 + sec - offset / 1000))
                rest = rest[rest.index(after: end)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            return times.map { LyricLine(time: $0, text: text) }
        }.sorted { $0.time < $1.time }
    }
}
