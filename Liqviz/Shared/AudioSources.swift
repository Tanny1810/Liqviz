import Foundation

/// App and helper share the capture allowlist. A dot boundary includes browser helpers without matching other apps.
enum AudioSources {
    static let bundleIDs = ["com.spotify.client", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
                            "com.apple.music", "com.apple.safari", "com.google.chrome"]
    static let names = "Spotify, Firefox, Apple Music, Safari or Chrome"

    static func matches(_ bundle: String, targets: [String] = bundleIDs) -> Bool {
        let bundle = bundle.lowercased()
        return targets.contains { bundle == $0.lowercased() || bundle.hasPrefix($0.lowercased() + ".") }
    }

    /// WebKit's GPU/WebContent bundle is shared by many apps. Only its owning app may opt it into capture.
    static func isWebKit(_ bundle: String) -> Bool {
        ["com.apple.webkit.gpu", "com.apple.webkit.webcontent"].contains(bundle.lowercased())
    }

    /// launchctl exposes the owning app in the resource coalition, even for XPC processes whose parent is launchd.
    /// Missing or changed output fails closed: never capture a WebKit process whose owner cannot be identified.
    static func coalitionBundleID(_ output: String) -> String? {
        var inCoalition = false
        for line in output.split(separator: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line == "resource coalition = {" { inCoalition = true }
            else if inCoalition && line == "}" { return nil }
            else if inCoalition && line.hasPrefix("bundle ID = ") {
                let bundle = String(line.dropFirst("bundle ID = ".count))
                return bundle.isEmpty ? nil : bundle
            }
        }
        return nil
    }
}
