import SwiftUI

/// A system backdrop for when Liqviz has no captured frame to refract.
struct FrostedBackdrop: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.appearance = NSAppearance(named: .darkAqua)
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        guard view.maskImage?.size != size else { return }
        view.maskImage = NSImage(size: size, flipped: false) { bounds in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 17, yRadius: 17).fill()
            NSBezierPath(rect: CGRect(x: 0, y: bounds.midY, width: bounds.width, height: bounds.height / 2)).fill()
            return true
        }
    }
}
