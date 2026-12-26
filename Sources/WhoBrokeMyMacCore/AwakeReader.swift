import Foundation
import IOKit.pwr_mgt

/// An app that is stopping the Mac from sleeping.
public struct AwakeHolder: Codable, Sendable, Equatable {
    public var app: AppIdentity
    /// It keeps the screen on as well.
    public var screen: Bool
    public init(app: AppIdentity, screen: Bool) { self.app = app; self.screen = screen }
}

public enum AwakeReader {
    static var isAvailable: Bool {
        var out: Unmanaged<CFDictionary>?
        defer { out?.release() }
        return IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess
    }

    /// Whether macOS itself lists this process under this name as stopping sleep.
    public static func lists(_ pid: Int32, named name: String) -> Bool {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess, let all = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return all[NSNumber(value: pid)]?.contains { $0["AssertName"] as? String == name && ($0["AssertLevel"] as? Int ?? 255) > 0 } ?? false
    }

    /// Processes asking macOS not to sleep, and whether each also keeps the screen on.
    static func read() -> [Int32: Bool] {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess,
              let all = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [:] }
        return holders(all.reduce(into: [:]) { $0[$1.key.int32Value] = $1.value })
    }

    static func holders(_ all: [Int32: [[String: Any]]]) -> [Int32: Bool] {
        let screen = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
        let system = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion"]
        var found: [Int32: Bool] = [:]
        for (pid, list) in all {
            for a in list {
                guard let type = a["AssertType"] as? String, screen.contains(type) || system.contains(type), (a["AssertLevel"] as? Int ?? 255) > 0 else { continue }
                // macOS's own note that the screen is on. It ends by itself when the screen turns off.
                if a["Process Name"] as? String == "powerd" { continue }
                // The sound service holds the Mac awake for whichever app is playing.
                let who = (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pid
                found[who] = (found[who] ?? false) || screen.contains(type)
            }
        }
        return found
    }
}
