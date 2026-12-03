// Renders Liqviz's icons from code: AppIcon.icns (smoked liquid glass with the four flows) and the menu bar
// template images. Run from the repo root: swift Liqviz/Icon/make-icon.swift (writes into Liqviz/Icon/).
import AppKit
import SwiftUI

let out = URL(fileURLWithPath: "Liqviz/Icon")
/// The four flows: drums, bass, melody, voice (the default strand colours).
let flows: [Color] = [Color(red: 0.12, green: 0.30, blue: 1.0), Color(red: 1.0, green: 0.62, blue: 0.0),
                      Color(red: 0.25, green: 0.95, blue: 0.15), Color(red: 1.0, green: 0.15, blue: 0.25)]
/// Each strand: amplitude (share of height), cycles, phase.
let specs: [(CGFloat, CGFloat, CGFloat)] = [(0.28, 1.0, 0.0), (0.21, 1.5, 1.6), (0.15, 2.5, 3.1), (0.24, 2.0, 4.4)]

/// A strand pinned at both ends: a sine wave whose amplitude swells in the middle.
struct Strand: Shape {
    var amp: CGFloat, freq: CGFloat, phase: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0...240 {
            let u = CGFloat(i) / 240
            let pt = CGPoint(x: r.minX + u * r.width, y: r.midY + amp * r.height * sin(.pi * u) * sin(u * freq * 2 * .pi + phase))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// The strands as liquid tubes: glow, a shaded body, a highlight along the top.
struct Tubes: View {
    var w: CGFloat
    var glow = true
    var body: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { k in
                let s = Strand(amp: specs[k].0, freq: specs[k].1, phase: specs[k].2)
                if glow { s.stroke(flows[k], style: StrokeStyle(lineWidth: w * 2.4, lineCap: .round)).blur(radius: w * 1.2).opacity(0.5) }
                s.stroke(flows[k].mix(with: .black, by: 0.35), style: StrokeStyle(lineWidth: w, lineCap: .round)).offset(y: w * 0.12)
                s.stroke(flows[k], style: StrokeStyle(lineWidth: w * 0.78, lineCap: .round))
                s.stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: w * 0.18, lineCap: .round)).offset(y: -w * 0.2).blur(radius: w * 0.04)
            }
        }
    }
}

/// The 1024 px icon canvas: an 824 px tile of dark smoked glass. `small` (≤ 64 px): thicker strands, plainer glass.
struct AppIcon: View {
    var small = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 185, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.25), Color(red: 0.03, green: 0.03, blue: 0.06)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            // the strands' light spreading through the glass
            Tubes(w: 60).frame(width: 700, height: 460).blur(radius: 90).opacity(0.35)
            if small {
                Tubes(w: 46, glow: false).frame(width: 640, height: 400)
            } else {
                // seen through thick glass: a soft, larger copy behind the sharp strands
                Tubes(w: 26).frame(width: 660, height: 420).scaleEffect(1.08).blur(radius: 18).opacity(0.55)
                Tubes(w: 20).frame(width: 660, height: 420)
            }
            // light on the curved top edge, fading into the glass (no hard line)
            shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 90)
                .blur(radius: 40).mask(shape)
            RadialGradient(colors: [.white.opacity(0.16), .clear], center: UnitPoint(x: 0.3, y: 0.05), startRadius: 0, endRadius: 520)
            // thickness: shade along the bottom inside edge
            shape.stroke(.black.opacity(0.4), lineWidth: 50).blur(radius: 34).offset(y: 22).mask(shape)
            // rim: bright where light catches the edge (top-left), faint elsewhere
            shape.stroke(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.12), .white.opacity(0.06), .white.opacity(0.4)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: small ? 10 : 6)
        }
        .frame(width: 824, height: 824)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 26, y: 16)
        .frame(width: 1024, height: 1024)
    }
}

/// Menu bar glyph: three strands of different heights, one colour (a template image, so macOS tints it for light
/// and dark menu bars). Fewer crossings than the icon, so it stays legible at 18 pt.
struct MenuGlyph: View {
    var body: some View {
        ZStack {
            Strand(amp: 0.46, freq: 1.0, phase: 0).stroke(.black, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            Strand(amp: 0.30, freq: 1.0, phase: .pi).stroke(.black.opacity(0.8), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            Strand(amp: 0.16, freq: 2.0, phase: 0).stroke(.black.opacity(0.65), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        .frame(width: 20, height: 15)
        .frame(width: 22, height: 18)
    }
}

@MainActor func png<V: View>(_ v: V, scale: CGFloat, to url: URL) {
    let r = ImageRenderer(content: v)
    r.scale = scale
    guard let cg = r.cgImage, let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
        fatalError("render failed: \(url.lastPathComponent)")
    }
    try! data.write(to: url)
}

MainActor.assumeIsolated {
    let set = out.appendingPathComponent("AppIcon.iconset")
    try? FileManager.default.removeItem(at: set)
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for pt in [16, 32, 128, 256, 512] {
        for x in [1, 2] {
            let px = CGFloat(pt * x)
            let name = x == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
            png(AppIcon(small: px <= 64), scale: px / 1024, to: set.appendingPathComponent(name))
        }
    }
    png(AppIcon(), scale: 1, to: out.appendingPathComponent("AppIcon-1024.png"))
    png(MenuGlyph(), scale: 1, to: out.appendingPathComponent("MenuBarIcon.png"))
    png(MenuGlyph(), scale: 2, to: out.appendingPathComponent("MenuBarIcon@2x.png"))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
    try! p.run(); p.waitUntilExit()
    try? FileManager.default.removeItem(at: set)
    print("wrote Liqviz/Icon/AppIcon.icns, AppIcon-1024.png, MenuBarIcon.png, MenuBarIcon@2x.png")
}
