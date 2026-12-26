import Foundation

/// Simulated phones. Each one runs hundreds of processes under its own `launchd_sim`, with or without a window.
public enum Simulators {
    static let prefix = "sim:"

    /// The device in a `launchd_sim`'s arguments, which name a file inside that device's folder.
    static func device(in arguments: [String]) -> String? {
        for a in arguments {
            guard let r = a.range(of: "/CoreSimulator/Devices/") else { continue }
            let id = String(a[r.upperBound...].prefix(36))
            if UUID(uuidString: id) != nil { return id }
        }
        return nil
    }

    static func name(of device: String) -> String? {
        let file = NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices/\(device)/device.plist"
        return NSDictionary(contentsOfFile: file)?["name"] as? String
    }

    /// Asks Apple's own tool to turn one phone off. Its apps and data stay. Call it away from the main thread.
    public static func shutDown(_ device: String, developerFolder: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: developerFolder + "/usr/bin/simctl")
        p.arguments = ["shutdown", device]
        p.environment = ProcessInfo.processInfo.environment.merging(["DEVELOPER_DIR": developerFolder]) { $1 }
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// The developer folder holding `simctl`: the selected one, or else the given Xcode's.
    public static func developerFolder(xcode: URL?) -> String? {
        let chosen = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")
        return [chosen, xcode?.appendingPathComponent("Contents/Developer").path].compactMap { $0 }
            .first { FileManager.default.isExecutableFile(atPath: $0 + "/usr/bin/simctl") }
    }
}

extension AppIdentity {
    /// The simulated phone this stands for.
    public var simulatedDevice: String? { id.hasPrefix(Simulators.prefix) ? String(id.dropFirst(Simulators.prefix.count)) : nil }
    public var isLeftover: Bool { id.hasPrefix(LeftoverWatch.prefix) }
}
