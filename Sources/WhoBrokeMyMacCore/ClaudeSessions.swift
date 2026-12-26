import Foundation

/// A Claude Code session on this Mac, and whether it is working.
public struct ClaudeSession: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case working, idle, waiting }
    public var key: ProcessKey
    /// The name of the folder it was opened in.
    public var folder: String
    public var status: Status
    public init(key: ProcessKey, folder: String, status: Status) { self.key = key; self.folder = folder; self.status = status }
}

/// Reads the small status file Claude Code keeps for each open session. The format isn't documented, so anything unfamiliar is skipped.
/// Only the process number, status and folder are used. Conversations are kept elsewhere and never read.
enum ClaudeReader {
    static let place = NSHomeDirectory() + "/.claude/sessions"

    static func read(_ live: [Int32: ProcessCounters], isClaude: (ProcessCounters) -> Bool) -> [ClaudeSession] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: place) else { return [] }
        return files.compactMap { f in
            // A session that crashed leaves its file behind, and its number may since belong to something else.
            guard f.hasSuffix(".json"), let pid = Int32(f.dropLast(5)), let p = live[pid], isClaude(p),
                  let data = FileManager.default.contents(atPath: place + "/" + f) else { return nil }
            return parse(data, key: ProcessKey(pid: pid, started: p.started))
        }.sorted { $0.key.pid < $1.key.pid }
    }

    static func parse(_ data: Data, key: ProcessKey) -> ClaudeSession? {
        struct File: Decodable { var pid: Int32, status: String, cwd: String }
        guard let f = try? JSONDecoder().decode(File.self, from: data), f.pid == key.pid,
              let status = ["busy": ClaudeSession.Status.working, "idle": .idle, "waiting": .waiting][f.status] else { return nil }
        return ClaudeSession(key: key, folder: f.cwd.split(separator: "/").last.map(String.init) ?? "/", status: status)
    }
}

/// Decides when a session stopping is worth mentioning: only after a good stretch of work.
public struct ClaudeWatch: Sendable {
    public static let seconds = 60.0
    /// How long a status may be unreadable before the session counts as gone. Claude Code rewrites the file while it is being read.
    public static let patience = 60.0
    private var working: [ProcessKey: (since: Double, seen: Double)] = [:]
    public init() {}

    /// The sessions that have just stopped. Two can stop between one reading and the next.
    public mutating func update(_ sessions: [ClaudeSession], at now: Double) -> [ClaudeSession] {
        var stopped: [ClaudeSession] = []
        for s in sessions {
            if s.status == .working { working[s.key] = (working[s.key]?.since ?? now, now) }
            else if let w = working.removeValue(forKey: s.key), now - w.since >= Self.seconds { stopped.append(s) }
        }
        working = working.filter { now - $0.value.seen < Self.patience }
        return stopped
    }
}

/// Decides when one session has finished working, for Keep awake. A status that can't be read isn't an answer.
public struct ClaudeWait: Sendable {
    private var seen: Double
    private var misses = 0
    public init(at now: Double) { seen = now }

    public mutating func isOver(_ status: ClaudeSession.Status?, at now: Double) -> Bool {
        guard let status else {
            misses += 1
            // Counted as well as timed, because the clock jumps ahead when the Mac sleeps.
            return misses >= 3 && now - seen >= ClaudeWatch.patience
        }
        seen = now; misses = 0
        return status != .working
    }
}
