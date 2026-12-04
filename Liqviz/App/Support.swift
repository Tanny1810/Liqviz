// Shared constants: bundled resources, log folder, the drawing clock, and the notch's size and position.

import AppKit
import SwiftUI

/// The bundled media adapter: a Perl script plus its framework (github.com/ungive/mediaremote-adapter, BSD-3).
let adapterScript = Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter.pl").path ?? ""
let adapterFramework = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework").path ?? ""

/// ~/Library/Logs/Liqviz: the helpers' logs.
let logDir: URL = {
    let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Liqviz")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}()

/// One clock for every animated view: at most 60 fps (the display can run at 120), stopped while nothing plays.
enum DrawClock { nonisolated(unsafe) static var paused = false }
extension TimelineSchedule where Self == AnimationTimelineSchedule {
    static var drawClock: AnimationTimelineSchedule { .animation(minimumInterval: 1.0 / 60, paused: DrawClock.paused) }
}

/// The notch window: centred at the top of the screen. Only its top band (`glassBand`) holds the glass, the
/// strands and their glow; only that band is shaded.
let windowSize = CGSize(width: 720, height: 300)
let glassBand: CGFloat = 130

struct NotchGeometry {
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    /// Notch centre minus screen centre (pt); on some Macs the notch sits half a point off centre.
    var centerOffset: CGFloat = 0

    var artworkSize: CGFloat { notchHeight - 10 }
    var nextArtworkSize: CGFloat { artworkSize * 0.84 }
    func artworkSize(at position: Double) -> CGFloat {
        artworkSize + (nextArtworkSize - artworkSize) * position
    }
    var glassWidth: CGFloat { notchWidth + 102 }
    var renderWidth: CGFloat { min(windowSize.width, glassWidth + 64 + 2 * abs(centerOffset)) }
    var slotCenter: CGFloat { (notchWidth + glassWidth) / 4 }

    /// Centres artwork between the hardware notch and the outer glass edge.
    func artworkFrame(in screen: CGRect) -> CGRect {
        CGRect(x: screen.midX + centerOffset - slotCenter - artworkSize / 2,
               y: screen.maxY - (notchHeight + artworkSize) / 2,
               width: artworkSize, height: artworkSize)
    }

    func rightSlotFrame(in screen: CGRect) -> CGRect {
        CGRect(x: screen.midX + centerOffset + slotCenter - nextArtworkSize / 2,
               y: screen.maxY - (notchHeight + nextArtworkSize) / 2,
               width: nextArtworkSize, height: nextArtworkSize)
    }

    /// The built-in display's notch; a 200 × 32 pt stand-in on a screen without one.
    static func current() -> NotchGeometry {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        guard let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else {
            return NotchGeometry(notchWidth: 200, notchHeight: max(s.safeAreaInsets.top, 32))
        }
        return NotchGeometry(notchWidth: r.minX - l.maxX, notchHeight: max(s.safeAreaInsets.top, 32),
                             centerOffset: (l.maxX + r.minX) / 2 - s.frame.midX)
    }
}

/// The three visualizers. The raw values are the stored choice (UserDefaults "visualizer"): numbers from the
/// early experiments, kept so existing installs keep their choice.
enum Visualizer: Int, CaseIterable {
    case waves = 22, strands = 21, calm = 17

    var title: String {
        switch self {
        case .waves: "Stem waves"
        case .strands: "Stem strands"
        case .calm: "Calm glass (lyrics only)"
        }
    }
    /// Needs the stem separator running.
    var usesStems: Bool { self != .calm }

    static var saved: Visualizer {
        Visualizer(rawValue: UserDefaults.standard.integer(forKey: "visualizer")) ?? .waves
    }
}
