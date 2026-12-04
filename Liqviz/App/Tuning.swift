import AppKit
import SwiftUI

enum DisappearStyle: String, CaseIterable {
    case meltAway, intoNotch

    var label: String { self == .intoNotch ? "Into notch" : "Melt away" }
}

/// The visualizer's look, edited in Settings and saved in UserDefaults (keys "t.*").
final class Tuning: ObservableObject {
    static let shared = Tuning()
    /// Defaults: the look saved on 2026-12-02 (revision d). Every setting is per flow: drums, bass, melody, voice.
    static let defaultColors: [[Double]] = [[0.019, 0, 1, 1], [1, 0.64, 0, 1], [0.142, 1, 0, 1], [1, 0, 0.033, 1]]
    static let defaults: [String: [Double]] = [
        "damping": [14, 14, 14, 24], "spread": [561, 561, 561, 6000], "maxOut": [18.5, 18.5, 18.5, 21.2],
        "maxIn": [8.3, 8.3, 8.3, 9.8], "lineWidth": [3, 3, 3, 3], "glow": [1.14, 1.14, 1.14, 0.76],
        "gains": [1.55, 1.53, 1.49, 5], "hitW": [2, 1.07, 2, 4], "holdW": [0, 0, 0, 0], "curve": [0.3, 0.3, 0.3, 0.3]]
    static let defaultLook: [String: Any] = (defaults as [String: Any]).merging(
        ["colors": defaultColors, "scheme": 0, "baseHue": 30.0, "awayAfter": 15.0, "meltTime": 1.35, "meltOutward": false,
         "animateLyrics": true, "rightSlot": RightSlotContent.playbackModes.rawValue,
         "handoffStyle": HandoffStyle.throughNotch.rawValue, "lyricDelay": 0.0,
         "disappearStyle": DisappearStyle.meltAway.rawValue, "glassFrost": 1.0,
         "tintGlassWithWaves": true, "frostWaves": false]) { a, _ in a }
    private let ud = UserDefaults.standard
    @Published var damping: [Double] { didSet { save("damping", damping) } }
    @Published var spread: [Double] { didSet { save("spread", spread) } }
    @Published var maxOut: [Double] { didSet { save("maxOut", maxOut) } }
    @Published var maxIn: [Double] { didSet { save("maxIn", maxIn) } }
    @Published var lineWidth: [Double] { didSet { save("lineWidth", lineWidth) } }
    @Published var glow: [Double] { didSet { save("glow", glow) } }
    /// Overall strength.
    @Published var gains: [Double] { didSet { save("gains", gains) } }
    /// How much a hit or jump counts, how much steady sound counts, and the curve on the stem's share of the mix
    /// (above 1 shrinks quiet layers further).
    @Published var hitW: [Double] { didSet { save("hitW", hitW) } }
    @Published var holdW: [Double] { didSet { save("holdW", holdW) } }
    @Published var curve: [Double] { didSet { save("curve", curve) } }
    /// RGBA per flow, used by the Custom scheme.
    @Published var colors: [[Double]] { didSet { ud.set(colors, forKey: "t.f.colors") } }
    /// 0 Custom, 1 Balanced (OKLCH square around `baseHue`), 2 Album (Balanced around the artwork's hue).
    @Published var scheme: Int { didSet { ud.set(scheme, forKey: "t.f.scheme") } }
    @Published var baseHue: Double { didSet { ud.set(baseHue, forKey: "t.f.baseHue") } }
    /// The artwork's main OKLCH hue in degrees; set by Player.
    var albumHue: Double = 30
    @Published var glassFrost = Tuning.frostAmount(
        UserDefaults.standard.object(forKey: "t.glassFrost"),
        previousFinish: UserDefaults.standard.string(forKey: "t.glassFinish")
    ) ?? 1 {
        didSet { ud.set(glassFrost, forKey: "t.glassFrost") }
    }
    @Published var tintGlassWithWaves = UserDefaults.standard.object(forKey: "t.tintGlassWithWaves") as? Bool ?? true {
        didSet { ud.set(tintGlassWithWaves, forKey: "t.tintGlassWithWaves") }
    }
    @Published var frostWaves = UserDefaults.standard.bool(forKey: "t.frostWaves") {
        didSet { ud.set(frostWaves, forKey: "t.frostWaves") }
    }
    @Published var rightSlot = RightSlotContent(rawValue: UserDefaults.standard.string(forKey: "t.rightSlot") ?? "") ?? .playbackModes {
        didSet { ud.set(rightSlot.rawValue, forKey: "t.rightSlot") }
    }
    @Published var handoffStyle = HandoffStyle(rawValue: UserDefaults.standard.string(forKey: "t.handoffStyle") ?? "") ?? .throughNotch {
        didSet { ud.set(handoffStyle.rawValue, forKey: "t.handoffStyle") }
    }
    @Published var lyricDelay = min(3, max(-3, UserDefaults.standard.double(forKey: "t.lyricDelay"))) {
        didSet { ud.set(lyricDelay, forKey: "t.lyricDelay") }
    }
    /// Original voice pulse and animated line changes; long-line scrolling stays readable when disabled.
    @Published var animateLyrics: Bool = UserDefaults.standard.object(forKey: "t.animateLyrics") as? Bool ?? true {
        didSet { ud.set(animateLyrics, forKey: "t.animateLyrics") }
    }
    /// Disappear: seconds with nothing playing before the glass melts, how long the melt takes, and its direction.
    @Published var awayAfter: Double = UserDefaults.standard.object(forKey: "t.awayAfter") as? Double ?? 15 {
        didSet { ud.set(awayAfter, forKey: "t.awayAfter") }
    }
    @Published var meltTime: Double = UserDefaults.standard.object(forKey: "t.meltTime") as? Double ?? 1.35 {
        didSet { ud.set(meltTime, forKey: "t.meltTime") }
    }
    @Published var meltOutward: Bool = UserDefaults.standard.bool(forKey: "t.meltOutward") {
        didSet { ud.set(meltOutward, forKey: "t.meltOutward") }
    }
    @Published var disappearStyle = DisappearStyle(rawValue: UserDefaults.standard.string(forKey: "t.disappearStyle") ?? "") ?? .meltAway {
        didSet { ud.set(disappearStyle.rawValue, forKey: "t.disappearStyle") }
    }

    private func save(_ k: String, _ v: [Double]) { ud.set(v, forKey: "t.f." + k) }

    private init() {
        let store = UserDefaults.standard
        func a(_ k: String) -> [Double] {
            (store.array(forKey: "t.f." + k) as? [Double]).flatMap { $0.count == 4 ? $0 : nil } ?? Tuning.defaults[k]!
        }
        damping = a("damping"); spread = a("spread"); maxOut = a("maxOut"); maxIn = a("maxIn")
        lineWidth = a("lineWidth"); glow = a("glow"); gains = a("gains")
        hitW = a("hitW"); holdW = a("holdW"); curve = a("curve")
        colors = store.array(forKey: "t.f.colors") as? [[Double]] ?? Tuning.defaultColors
        scheme = store.object(forKey: "t.f.scheme") as? Int ?? 0
        baseHue = store.object(forKey: "t.f.baseHue") as? Double ?? 30
    }

    func reset() { apply(Tuning.defaultLook) }

    // MARK: Saved looks: name → every setting, in UserDefaults "t.looks".
    @Published private(set) var looks: [String] = (UserDefaults.standard.dictionary(forKey: "t.looks") ?? [:]).keys.sorted()

    private var look: [String: Any] {
        ["damping": damping, "spread": spread, "maxOut": maxOut, "maxIn": maxIn, "lineWidth": lineWidth, "glow": glow,
         "gains": gains, "hitW": hitW, "holdW": holdW, "curve": curve, "colors": colors, "scheme": scheme, "baseHue": baseHue,
         "awayAfter": awayAfter, "meltTime": meltTime, "meltOutward": meltOutward, "animateLyrics": animateLyrics,
         "rightSlot": rightSlot.rawValue, "handoffStyle": handoffStyle.rawValue, "lyricDelay": lyricDelay,
         "disappearStyle": disappearStyle.rawValue, "glassFrost": glassFrost,
         "tintGlassWithWaves": tintGlassWithWaves, "frostWaves": frostWaves]
    }

    /// Stores the current settings under `name`, replacing a look of the same name.
    func saveLook(_ name: String) {
        var all = ud.dictionary(forKey: "t.looks") ?? [:]
        all[name] = look
        ud.set(all, forKey: "t.looks")
        looks = all.keys.sorted()
    }

    func loadLook(_ name: String) {
        if let l = ud.dictionary(forKey: "t.looks")?[name] as? [String: Any] { apply(l) }
    }

    func deleteLook(_ name: String) {
        var all = ud.dictionary(forKey: "t.looks") ?? [:]
        all[name] = nil
        ud.set(all, forKey: "t.looks")
        looks = all.keys.sorted()
    }

    /// Sets every setting found in `l`; anything missing or malformed keeps its current value.
    private func apply(_ l: [String: Any]) {
        func a(_ k: String) -> [Double]? { (l[k] as? [Double]).flatMap { $0.count == 4 ? $0 : nil } }
        damping = a("damping") ?? damping; spread = a("spread") ?? spread; maxOut = a("maxOut") ?? maxOut
        maxIn = a("maxIn") ?? maxIn; lineWidth = a("lineWidth") ?? lineWidth; glow = a("glow") ?? glow
        gains = a("gains") ?? gains; hitW = a("hitW") ?? hitW; holdW = a("holdW") ?? holdW; curve = a("curve") ?? curve
        colors = (l["colors"] as? [[Double]]).flatMap { $0.count == 4 ? $0 : nil } ?? colors
        scheme = l["scheme"] as? Int ?? scheme
        baseHue = l["baseHue"] as? Double ?? baseHue
        awayAfter = l["awayAfter"] as? Double ?? awayAfter
        meltTime = l["meltTime"] as? Double ?? meltTime
        meltOutward = l["meltOutward"] as? Bool ?? meltOutward
        if let raw = l["disappearStyle"] as? String, let style = DisappearStyle(rawValue: raw) { disappearStyle = style }
        glassFrost = Self.frostAmount(l["glassFrost"], previousFinish: l["glassFinish"] as? String) ?? glassFrost
        tintGlassWithWaves = l["tintGlassWithWaves"] as? Bool ?? tintGlassWithWaves
        frostWaves = l["frostWaves"] as? Bool ?? frostWaves
        animateLyrics = l["animateLyrics"] as? Bool ?? animateLyrics
        if let raw = l["rightSlot"] as? String, let content = RightSlotContent(rawValue: raw) { rightSlot = content }
        if let raw = l["handoffStyle"] as? String, let style = HandoffStyle(rawValue: raw) { handoffStyle = style }
        if let delay = l["lyricDelay"] as? Double { lyricDelay = min(3, max(-3, delay)) }
    }

    private static func frostAmount(_ value: Any?, previousFinish: String?) -> Double? {
        if let amount = value as? Double, amount.isFinite { return min(1, max(0, amount)) }
        switch previousFinish {
        case "clear": return 0
        case "frosted": return 1
        default: return nil
        }
    }

    /// The colours drawn. Balanced and Album: four hues 90° apart at equal perceived lightness and chroma
    /// (OKLCH), so no flow looks brighter than another; drums and voice, the two leads, sit opposite each other.
    var shownColors: [[Double]] {
        guard scheme != 0 else { return colors }
        let base = scheme == 2 ? albumHue : baseHue
        return [0.0, 90, 270, 180].map { OKLCH.srgb(l: 0.78, c: 0.16, h: base + $0) + [1] }   // drums, bass, melody, voice
    }

    /// Hue, saturation, brightness or opacity (component 0–3) of a strand's colour, as a slider binding.
    func hsba(_ i: Int, _ comp: Int) -> Binding<Double> {
        Binding(get: {
            let c = self.colors[i]
            let ns = NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
            return [ns.hueComponent, ns.saturationComponent, ns.brightnessComponent, ns.alphaComponent].map { Double($0) }[comp]
        }, set: { v in
            let c = self.colors[i]
            let ns = NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
            var h = [ns.hueComponent, ns.saturationComponent, ns.brightnessComponent, ns.alphaComponent]
            h[comp] = CGFloat(v)
            guard let out = NSColor(hue: h[0], saturation: h[1], brightness: h[2], alpha: h[3]).usingColorSpace(.sRGB) else { return }
            self.colors[i] = [out.redComponent, out.greenComponent, out.blueComponent, out.alphaComponent].map { Double($0) }
        })
    }

    func color(_ i: Int) -> Binding<Color> {
        Binding(get: {
            let c = self.colors[i]
            return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c[3])
        }, set: { new in
            guard let ns = NSColor(new).usingColorSpace(.sRGB) else { return }
            self.colors[i] = [ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent].map { Double($0) }
        })
    }
}
