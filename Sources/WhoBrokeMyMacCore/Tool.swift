import Foundation

/// Runs one of macOS's own command-line tools, and gives up on it after a while. A tool that hangs must not take the readings with it.
enum Tool {
    private final class Box: @unchecked Sendable { var data = Data(), status: Int32 = -1 }

    enum Outcome { case output(Data), failed, timedOut }

    /// What it printed, or nil if it failed to start, reported an error or ran out of time.
    static func run(_ path: String, _ arguments: [String], limit seconds: Double) -> Data? {
        if case .output(let d) = attempt(path, arguments, limit: seconds) { d } else { nil }
    }

    /// Blocks until it ends or time is up, so call it away from the main thread.
    static func attempt(_ path: String, _ arguments: [String], environment: [String: String]? = nil, limit seconds: Double) -> Outcome {
        let p = Process(), out = Pipe(), box = Box(), done = DispatchSemaphore(value: 0)
        p.executableURL = URL(fileURLWithPath: path); p.arguments = arguments
        if let environment { p.environment = environment }
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return .failed }
        DispatchQueue.global(qos: .userInitiated).async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            box.status = p.terminationStatus
            done.signal()
        }
        if done.wait(timeout: .now() + seconds) == .timedOut {
            // Still a child of this process, so its number can't have been reused.
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            return .timedOut
        }
        return box.status == 0 ? .output(box.data) : .failed
    }
}
