import Darwin
import Foundation

enum AdapterProcess {
    static func run(arguments: [String], timeout: TimeInterval = 2) -> Data? {
        // Artwork can exceed a pipe's buffer. An unlinked file handles large responses without leaving metadata on disk.
        var path = Array(FileManager.default.temporaryDirectory.appendingPathComponent("liqviz-adapter.XXXXXX").path.utf8CString)
        let descriptor = mkstemp(&path)
        guard descriptor >= 0 else { return nil }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard unlink(&path) == 0 else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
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
