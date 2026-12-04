import Darwin
import Foundation

enum AdapterProcess {
    // Both metadata and queue reads use the same adapter, which can return subsecond timestamps.
    private static let snapshotEnvironment = ProcessInfo.processInfo.environment.merging(
        ["MEDIAREMOTEADAPTER_OPTION_micros": ""], uniquingKeysWith: { _, requested in requested }
    )

    static func snapshot(arguments: [String]) -> [String: Any]? {
        guard let data = run(arguments: arguments, environment: snapshotEnvironment) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func run(arguments: [String], timeout: TimeInterval = 2, environment: [String: String]? = nil) -> Data? {
        // Artwork can exceed a pipe's buffer. An unlinked file handles large responses without leaving metadata on disk.
        var path = Array(FileManager.default.temporaryDirectory.appendingPathComponent("liqviz-adapter.XXXXXX").path.utf8CString)
        let descriptor = mkstemp(&path)
        guard descriptor >= 0 else { return nil }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard unlink(&path) == 0 else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
            guard finished.wait(timeout: .now() + timeout) == .success else {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                return nil
            }
            guard process.terminationStatus == 0 else { return nil }
            try output.seek(toOffset: 0)
            return try output.readToEnd()
        } catch {
            return nil
        }
    }
}
