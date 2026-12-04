import Foundation

/// Starts and stops the bundled helpers: liqviz-audio always, liqviz-stems only for the stem visualizers. A helper
/// that exits on its own is restarted after 5 s; each helper also exits by itself when Liqviz is gone.
@MainActor
final class Helpers {
    static let shared = Helpers()
    private var audio: Process?, stems: Process?
    private var stopping = false

    func start(stems on: Bool) {
        audio = launch("liqviz-audio", [AudioSources.bundleIDs.joined(separator: ","), logDir.appendingPathComponent("audio.log").path]) { [weak self] in
            self?.audio = nil
        }
        setStems(on)
    }

    func setStems(_ on: Bool) {
        if on, stems == nil, let model = Bundle.main.url(forResource: "stemgenrt-independent", withExtension: "onnx") {
            stems = launch("liqviz-stems", [model.path], log: "stems.log") { [weak self] in self?.stems = nil }
        } else if !on, let s = stems {
            stems = nil
            s.terminationHandler = nil
            s.terminate()
        }
    }

    func stopAll() {
        stopping = true
        for p in [audio, stems].compactMap({ $0 }) { p.terminationHandler = nil; p.terminate() }
        audio = nil; stems = nil
    }

    /// Runs Contents/MacOS/<name>; `ended` runs if it exits unasked, then it is restarted after 5 s.
    private func launch(_ name: String, _ args: [String], log: String? = nil, ended: @escaping () -> Void) -> Process? {
        guard let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(name) else { return nil }
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        if let log {
            let path = logDir.appendingPathComponent(log).path
            FileManager.default.createFile(atPath: path, contents: nil)
            p.standardOutput = FileHandle(forWritingAtPath: path)
            p.standardError = p.standardOutput
        }
        p.terminationHandler = { _ in
            Task { @MainActor in
                ended()
                guard !self.stopping else { return }
                try? await Task.sleep(for: .seconds(5))
                if name == "liqviz-audio", self.audio == nil {
                    self.audio = self.launch(name, args, log: log, ended: ended)
                } else if name == "liqviz-stems", self.stems == nil, Visualizer.saved.usesStems {
                    self.stems = self.launch(name, args, log: log, ended: ended)
                }
            }
        }
        do { try p.run() } catch { NSLog("Liqviz: cannot start \(name): \(error)"); return nil }
        return p
    }
}
