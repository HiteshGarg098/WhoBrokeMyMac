import Foundation

/// Bytes sent and received per process, from the nettop tool that ships with macOS.
/// Start it afresh for each reading: left running, it uses more than a full core.
enum NetworkReader {
    static func read() -> [Int32: UInt64]? {
        // -n skips name lookups, which otherwise add about 5 seconds.
        guard let data = Tool.run("/usr/bin/nettop", ["-P", "-n", "-L", "1", "-x", "-J", "bytes_in,bytes_out"], limit: 10) else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// Lines look like "Google Chrome H.812,1024,2048,". Names may hold dots, commas and spaces, so read from the right.
    static func parse(_ text: String) -> [Int32: UInt64]? {
        var result: [Int32: UInt64] = [:]
        for line in text.split(separator: "\n") {
            var f = line.split(separator: ",", omittingEmptySubsequences: false)
            if f.last?.isEmpty == true { f.removeLast() }
            guard f.count >= 3, let sent = UInt64(f[f.count - 1]), let got = UInt64(f[f.count - 2]),
                  let dot = f[f.count - 3].lastIndex(of: "."), let pid = Int32(f[f.count - 3][dot...].dropFirst()) else { continue }
            result[pid, default: 0] += sent + got
        }
        return result.isEmpty ? nil : result
    }
}
