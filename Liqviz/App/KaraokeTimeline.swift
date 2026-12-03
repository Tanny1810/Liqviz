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
        title == other.title && artist == other.artist && abs(duration - other.duration) <= 2
    }
}

struct KaraokeState: Equatable {
    /// Index of the line to show now, or nil before the first line is due.
    let current: Int?
    /// Index of the line after it, or nil after the last line.
    let next: Int?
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
        guard !times.isEmpty else { return KaraokeState(current: nil, next: nil) }
        let switches = switchTimes(times, lead: lead)
        // Last index whose switch time has passed.
        var low = 0, high = switches.count - 1
        var current: Int? = nil
        while low <= high {
            let mid = (low + high) / 2
            if switches[mid] <= elapsed {
                current = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        let nextIndex = (current ?? -1) + 1
        return KaraokeState(current: current, next: nextIndex < times.count ? nextIndex : nil)
    }

    /// Parses synced lyrics in LRC form (`[mm:ss.xx] text`, one line each). Lines without a timestamp are skipped.
    static func parseLRC(_ lrc: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: #"^\[(\d+):(\d+(?:\.\d+)?)\](.*)$"#)
        return lrc.split(separator: "\n").compactMap { raw in
            let s = String(raw), ns = s as NSString
            guard let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            let t = (Double(ns.substring(with: m.range(at: 1))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 2))) ?? 0)
            return LyricLine(time: t, text: ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces))
        }
    }
}
