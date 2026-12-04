import CoreImage
import ScreenCaptureKit
import SwiftUI

/// Live copy of the screen behind the notch window's glass band (our own windows excluded), for the captured glass.
/// Needs Screen Recording permission. Only changed frames are rendered and published.
final class Backdrop: NSObject, ObservableObject, SCStreamOutput, @unchecked Sendable {
    static let shared = Backdrop()
    @Published private var frame: (frost: Double, image: CGImage)?
    var image: CGImage? { frame?.image }

    func image(for frost: Double) -> CGImage? {
        frame?.frost == frost ? frame?.image : nil
    }

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "backdrop")
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    // Kept on the sample queue so changing Settings can re-render a paused capture.
    private var capture: CIImage?
    private var frost: Double = 1
    private var nextFrostedFrame = DispatchTime(uptimeNanoseconds: 0)
    private var pendingRender: DispatchWorkItem?
    private var lastSum: UInt64 = 0, lastLook = Date.distantPast

    private weak var window: NSWindow?
    /// Screen Recording was just switched on: start the capture that failed at launch, without a relaunch.
    @MainActor func retry() {
        if stream == nil, let window { start(window: window) }
    }

    @MainActor func start(window: NSWindow) {
        self.window = window
        guard stream == nil, let screen = window.screen else { return }
        let frame = window.frame, sf = screen.frame, scale = screen.backingScaleFactor
        let width = min(frame.width, NotchGeometry.current().renderWidth)
        let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == did }) else { return }
                // Exclude our own windows by window, not app: a background (accessory) app may not match by app.
                let mine = content.windows.filter { $0.owningApplication?.processID == getpid() }
                let filter = SCContentFilter(display: display, excludingWindows: mine)
                let cfg = SCStreamConfiguration()
                cfg.sourceRect = CGRect(x: frame.midX - sf.minX - width / 2, y: sf.maxY - frame.maxY,
                                        width: width, height: glassBand)
                cfg.width = Int((width * scale).rounded())
                cfg.height = Int(glassBand * scale)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)   // the menu bar behind rarely moves
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                cfg.showsCursor = false
                cfg.queueDepth = 3
                let s = SCStream(filter: filter, configuration: cfg, delegate: nil)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await s.startCapture()
                self.stream = s
            } catch {
                NSLog("Backdrop: capture failed: \(error)")
            }
        }
    }

    /// Idle: stop capturing; WindowServer pays for every captured frame even when we drop it. The last frame stays.
    func setIdle(_ idle: Bool) {
        guard let s = stream else { return }
        Task { if idle { try? await s.stopCapture() } else { try? await s.startCapture() } }
    }

    func setFrost(_ frost: Double) {
        queue.async {
            guard self.frost != frost else { return }
            self.frost = frost
            self.pendingRender?.cancel()
            self.pendingRender = nil
            self.publishCapture()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        // Skip frames where nothing behind the glass changed (most of the time, it is the menu bar).
        guard type == .screen, let pb = sb.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        // Our own window's redraws mark this area dirty even though the window is excluded, so a frame can arrive
        // with identical pixels; publishing it would redraw us and loop. Skip it unless the pixels changed.
        if DrawClock.paused {   // paused: look at most twice a second
            guard Date().timeIntervalSince(lastLook) > 0.5 else { return }
            lastLook = Date()
        }
        guard let (checksum, hasColor) = Self.signature(pb), checksum != lastSum else { return }
        lastSum = checksum
        capture = hasColor ? CIImage(cvPixelBuffer: pb) : nil
        scheduleCaptureRender()
    }

    private func scheduleCaptureRender() {
        // Coalesce moving backgrounds while frosted. The wave and lyric timelines still draw independently.
        guard pendingRender == nil else { return }
        guard frost > 0, DispatchTime.now() < nextFrostedFrame else {
            publishCapture()
            return
        }
        let render = DispatchWorkItem { [weak self] in
            self?.pendingRender = nil
            self?.publishCapture()
        }
        pendingRender = render
        queue.asyncAfter(deadline: nextFrostedFrame, execute: render)
    }

    private func publishCapture() {
        nextFrostedFrame = .now() + .milliseconds(67)
        let frost = self.frost
        let image = capture.flatMap { Self.render($0, frost: frost) }
        DispatchQueue.main.async { self.frame = image.map { (frost, $0) } }
    }

    static func render(_ source: CIImage, frost: Double) -> CGImage? {
        guard frost > 0 else { return imageContext.createCGImage(source, from: source.extent) }
        let sigma = 7 * frost * source.extent.height / glassBand
        // A strong blur removes fine detail. Rendering fewer pixels also reduces texture uploads.
        let scale = min(1, max(0.25, 2 / sigma))
        let reduced = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = reduced.clampedToExtent().applyingGaussianBlur(sigma: sigma * scale)
        return imageContext.createCGImage(blurred, from: reduced.extent.integral)
    }

    /// Ignore row padding and alpha when checking whether the capture contains visible pixels.
    private static func signature(_ pb: CVPixelBuffer) -> (UInt64, Bool)? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let width = CVPixelBufferGetWidth(pb), stride = CVPixelBufferGetBytesPerRow(pb)
        var hash: UInt64 = 1469598103934665603
        var rgb: UInt32 = 0
        for y in 0..<CVPixelBufferGetHeight(pb) {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let pixel = row[x] & 0x00ffffff
                rgb |= pixel
                hash = (hash ^ UInt64(pixel)) &* 1099511628211
            }
        }
        return (hash, rgb != 0)
    }
}
