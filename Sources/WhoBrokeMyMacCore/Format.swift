import Foundation

public func formatBytes(_ v: Double) -> String {
    if v >= 1_073_741_824 { return String(format: "%.1f GB", v / 1_073_741_824) }
    if v > 0 && v < 1024 { return "<1 KB" }
    return v >= 1_048_576 ? String(format: "%.0f MB", v / 1_048_576) : String(format: "%.0f KB", v / 1024)
}

extension Resource {
    public func format(_ v: Double) -> String {
        switch self {
        case .cpu, .gpu: v > 0 && v < 0.0005 ? "<0.1%" : String(format: v < 0.0995 ? "%.1f%%" : "%.0f%%", v * 100)
        case .memory: formatBytes(v)
        case .energy: String(format: "%.1f W", v)
        case .network, .disk: formatBytes(v) + "/s"
        }
    }

    public var title: String {
        switch self {
        case .cpu: "CPU"; case .memory: "Memory"; case .gpu: "GPU"
        case .energy: "Energy"; case .network: "Network"; case .disk: "Disk"
        }
    }
}

public func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds)
    if s < 60 { return "\(s) seconds" }
    return s < 120 ? "1 minute" : s < 3600 ? "\(s / 60) minutes" : "over an hour"
}
