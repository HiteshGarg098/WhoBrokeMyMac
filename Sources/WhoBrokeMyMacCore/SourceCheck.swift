import Foundation

/// Tries each place readings come from. Several aren't documented by Apple or Anthropic, so an update can break one without warning.
public enum SourceCheck {
    public struct Result: Sendable { public var name: String, works: Bool, note: String }

    /// Blocks for a moment, because it runs nettop once.
    public static func run() -> [Result] {
        let all = ProcessReader().read(), system = SystemReader.read(), grouper = AppGrouper()
        var disks: [UInt64: Bool] = [:]
        let claude = all.readable.values.filter { Guide.toolName(AppGrouper.path($0.pid)) == "claude" }.count
        let read = ClaudeReader.read(all.readable) { Guide.toolName(AppGrouper.path($0.pid)) == "claude" }.count
        return [
            Result(name: "Processes", works: !all.readable.isEmpty, note: "\(all.readable.count) readable, \(all.hidden) private"),
            Result(name: "Energy", works: all.readable.values.contains { $0.energyNanojoules > 0 }, note: "estimated by macOS"),
            Result(name: "Memory", works: system.memoryUsed > 0 && system.memoryCapacity > 0, note: "\(formatBytes(Double(system.memoryUsed))) used"),
            Result(name: "GPU", works: RegistryReader.gpu() != nil, note: "undocumented"),
            Result(name: "Disk", works: RegistryReader.diskBytes(known: &disks) != nil, note: ""),
            Result(name: "Network", works: NetworkReader.read() != nil, note: "from nettop"),
            Result(name: "App grouping", works: grouper.asksMacOS, note: grouper.asksMacOS ? "undocumented" : "falls back to parent processes"),
            Result(name: "Keep awake list", works: AwakeReader.isAvailable, note: ""),
            Result(name: "Claude Code status", works: claude == 0 || read > 0, note: claude == 0 ? "no session open, so not checked" : "undocumented, \(read) of \(claude) processes"),
        ]
    }
}
