import Foundation
import CoreFoundation

enum PlaybackMode: CaseIterable, Equatable, Sendable {
    case normal, shuffle, repeatAll, repeatOne

    var symbol: String {
        switch self {
        case .normal, .shuffle: "shuffle"
        case .repeatAll: "repeat"
        case .repeatOne: "repeat.1"
        }
    }

    var label: String {
        switch self {
        case .normal: "Normal playback"
        case .shuffle: "Shuffle"
        case .repeatAll: "Repeat all"
        case .repeatOne: "Repeat one"
        }
    }
}

/// Do not infer an off state from missing metadata, or offer browser controls that the player cannot handle.
struct PlaybackModes: Equatable {
    static let shuffleCommand = 6, repeatCommand = 7
    var shuffle: Int?
    var repeatMode: Int?
    var canShuffle = false
    var canRepeat = false

    init(snapshot: [String: Any] = [:]) {
        let commands = snapshot["supportedCommands"] as? [[String: Any]]
        func mode(_ raw: Any?) -> Int? {
            guard let value = raw as? Int, (1...3).contains(value),
                  let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return value
        }
        func commandMode(_ command: Int, key: String) -> Int? {
            let options = commands?.first(where: { ($0["id"] as? Int) == command })?["options"] as? [String: Any]
            return mode(options?[key])
        }
        func supports(_ command: Int) -> Bool {
            if let commands {
                return commands.contains { ($0["id"] as? Int) == command && ($0["enabled"] as? Bool) == true }
            }
            // Retain compatibility with older adapters that omit command metadata.
            return snapshot["bundleIdentifier"] as? String == "com.apple.Music"
        }
        shuffle = mode(snapshot["shuffleMode"]) ?? commandMode(Self.shuffleCommand, key: "kMRMediaRemoteCommandInfoShuffleMode")
        repeatMode = mode(snapshot["repeatMode"]) ?? commandMode(Self.repeatCommand, key: "kMRMediaRemoteCommandInfoRepeatMode")
        canShuffle = supports(Self.shuffleCommand)
        canRepeat = supports(Self.repeatCommand)
    }

    var reportedMode: PlaybackMode? {
        guard let shuffle, let repeatMode else { return nil }
        if repeatMode == 2 { return .repeatOne }
        if repeatMode == 3 { return .repeatAll }
        return shuffle != 1 ? .shuffle : .normal
    }

    var shuffleAndRepeat: Bool { shuffle.map { $0 != 1 } == true && repeatMode.map { $0 != 1 } == true }

    /// Wait for known mode values to agree; older players may omit live state entirely.
    func confirms(_ mode: PlaybackMode) -> Bool {
        let targetShuffle = mode == .shuffle ? 3 : 1
        let targetRepeat = mode == .repeatAll ? 3 : mode == .repeatOne ? 2 : 1
        return (!canShuffle || shuffle == nil || shuffle == targetShuffle)
            && (!canRepeat || repeatMode == nil || repeatMode == targetRepeat)
    }

    func next(after current: PlaybackMode?) -> PlaybackMode? {
        let available = PlaybackMode.allCases.filter {
            switch $0 {
            case .normal: canShuffle || canRepeat
            case .shuffle: canShuffle
            case .repeatAll, .repeatOne: canRepeat
            }
        }
        guard !available.isEmpty else { return nil }
        guard let current, let index = available.firstIndex(of: current) else {
            return available.first { $0 != .normal }
        }
        return available[(index + 1) % available.count]
    }

    /// Explicit setters make the cycle deterministic even when the player omits its mode metadata.
    func commands(for mode: PlaybackMode) -> [[String]] {
        var commands: [[String]] = []
        if canShuffle { commands.append(["shuffle", mode == .shuffle ? "3" : "1"]) }
        if canRepeat { commands.append(["repeat", mode == .repeatAll ? "3" : mode == .repeatOne ? "2" : "1"]) }
        return commands
    }
}
