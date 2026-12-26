import Foundation

/// Spots command-line processes that stay busy after whatever started them has closed. They would otherwise hide under "macOS".
struct LeftoverWatch {
    static let prefix = "leftover:"
    /// Half of one core, for a minute.
    static let cores = 0.5, seconds = 60.0

    private var since: [ProcessKey: Double] = [:]
    private var background: Set<ProcessKey> = []
    private(set) var found: Set<ProcessKey> = []

    /// `cores` is how much each parentless process and its children are using. `isJob` is asked only about ones that qualify.
    mutating func update(_ cores: [ProcessKey: Double], at now: Double, isJob: (Int32) -> Bool) {
        // Once found, it stays named until it ends.
        found.formIntersection(cores.keys); background.formIntersection(cores.keys)
        since = since.filter { (cores[$0.key] ?? 0) >= Self.cores }
        for (key, used) in cores where used >= Self.cores && !found.contains(key) && !background.contains(key) {
            let start = since[key] ?? now
            since[key] = start
            guard now - start >= Self.seconds else { continue }
            if isJob(key.pid) { background.insert(key) } else { found.insert(key) }
        }
    }

    static func identity(_ key: ProcessKey, path: String) -> AppIdentity {
        AppIdentity(id: "\(prefix)\(key.pid):\(key.started)", name: "Leftover " + Guide.toolName(path))
    }

    /// Whether macOS itself runs this in the background, on purpose.
    static func isBackgroundJob(_ pid: Int32) -> Bool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = ["list"]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        // If in doubt, don't call it a leftover.
        guard (try? p.run()) != nil else { return true }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return p.terminationStatus != 0 || text.split(separator: "\n").contains { $0.prefix { $0 != "\t" } == "\(pid)" }
    }
}
