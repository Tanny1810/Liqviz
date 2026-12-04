import Foundation
import CoreFoundation

enum RightSlotContent: String, CaseIterable {
    case playbackModes, upNext
    var label: String { self == .playbackModes ? "Shuffle / repeat" : "Up next" }
    func resolved(for track: UpcomingTrack?) -> Self { self == .upNext && track != nil ? .upNext : .playbackModes }
}

enum HandoffStyle: String, CaseIterable {
    case throughNotch, belowNotch

    var label: String { self == .throughNotch ? "Through notch" : "Below notch" }
}

struct UpcomingTrack: Equatable, Sendable {
    let source: String
    let id: String
    let title: String
    let artist: String
    let artworkData: String?
    let repeating: Bool

    static func identifier(_ value: Any?) -> String? {
        if let string = value as? String { return string.isEmpty ? nil : string }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return nil
    }

    init?(source: String, packet: [String: Any]) {
        guard let id = Self.identifier(packet["id"]), let title = packet["title"] as? String,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.source = source
        self.id = id
        self.title = title
        artist = packet["artist"] as? String ?? ""
        artworkData = (packet["artworkData"] as? String).flatMap { $0.utf8.count <= 1024 * 1024 ? $0 : nil }
        repeating = packet["repeating"] as? Bool ?? false
    }
}

/// Only accept a queue tied to the same source and current item as the Now Playing snapshot.
struct UpNextSnapshot: Equatable, Sendable {
    let next: UpcomingTrack?
    init?(snapshot: [String: Any]) {
        guard let source = snapshot["bundleIdentifier"] as? String, !source.isEmpty,
              let current = UpcomingTrack.identifier(snapshot["contentItemIdentifier"]),
              let queue = snapshot["upNext"] as? [String: Any], queue["source"] as? String == source,
              UpcomingTrack.identifier(queue["currentID"]) == current else { return nil }
        if queue["next"] is NSNull { next = nil; return }
        guard let packet = queue["next"] as? [String: Any], let track = UpcomingTrack(source: source, packet: packet),
              track.id != current || track.repeating else { return nil }
        next = track
    }
}

/// The moving cover is always the track that crosses from one shoulder to the other.
struct TrackHandoff: Equatable, Sendable {
    enum Direction: Equatable, Sendable {
        case forward, backward

        /// Position measured from the left shoulder (0) to the right shoulder (1).
        func position(at progress: Double) -> Double {
            self == .forward ? 1 - progress : progress
        }
    }

    static let duration = 0.7
    let direction: Direction
    let started: Date

    func progress(at now: Date) -> Double? {
        let age = now.timeIntervalSince(started)
        guard age < Self.duration else { return nil }
        let p = max(0, age) / Self.duration
        return p * p * (3 - 2 * p)
    }

    func ripple(at now: Date, position: Float) -> Float {
        guard let p = progress(at: now) else { return 0 }
        let centre = Float(0.12 + 0.76 * direction.position(at: p))
        let distance = (position - centre) / 0.09
        return Float(sin(.pi * p)) * exp(-distance * distance)
    }

    static func promotes(_ next: UpcomingTrack?, source: String, previousID: String?, currentID: String?) -> Bool {
        guard let next, let currentID, let previousID, previousID != currentID else { return false }
        return next.source == source && next.id == currentID && !next.repeating
    }

    static func direction(source: String, previousID: String?, currentID: String?, oldNext: UpcomingTrack?,
                          newNext: UpcomingTrack?, requestedPrevious: Bool) -> Direction? {
        guard let previousID, let currentID, previousID != currentID else { return nil }
        if requestedPrevious { return .backward }
        if promotes(oldNext, source: source, previousID: previousID, currentID: currentID) { return .forward }
        // A native Previous action puts the outgoing song next in the queue.
        if newNext?.source == source && newNext?.id == previousID && newNext?.repeating == false { return .backward }
        return nil
    }
}
