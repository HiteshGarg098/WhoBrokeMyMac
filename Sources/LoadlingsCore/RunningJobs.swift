import Darwin
import Foundation

/// Something that does one job and then closes, such as a build. Worth staying awake for.
public struct RunningJob: Identifiable, Sendable, Equatable {
    public var key: ProcessKey
    public var title: String
    public var app: AppIdentity
    /// "the MyApp folder", if it was started in one.
    public var folder: String?
    public var seconds: Double
    public var id: ProcessKey { key }

    public var detail: String {
        let place = folder.map { $0 == "your home folder" ? "" : ", \($0)" } ?? ""
        return "\(app.name)\(place), \(Self.length(seconds))"
    }

    public static func length(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        return m < 1 ? "under 1 min" : m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Jobs in the latest reading, newest first. A job started by another job is left out, because the outer one is the one to wait for.
    public static func find(in s: Snapshot) -> [RunningJob] {
        var found: [RunningJob] = []
        for a in s.apps where a.app != .macOS && a.app.simulatedDevice == nil && a.app.id != "Simulator" {
            for p in a.processes where Guide.mayBeJob(p.path) {
                let d = LaunchDetails.read(p.key, path: p.path), i = Guide.introduce(d, app: a.app, isMain: false)
                let age = age(p.started)
                // Most tools are over in a moment. Listing those would only flicker.
                guard i.isJob, age >= 3 else { continue }
                found.append(RunningJob(key: p.key, title: i.title, app: a.app, folder: Guide.folderName(d.folder), seconds: age))
            }
        }
        let pids = Set(found.map(\.key.pid))
        return found.filter { !hasAncestor($0.key.pid, in: pids, parent: AppGrouper.parent) }.sorted { ($0.seconds, $0.key.pid) < ($1.seconds, $1.key.pid) }
    }

    static func hasAncestor(_ pid: Int32, in pids: Set<Int32>, parent: (Int32) -> Int32) -> Bool {
        var p = parent(pid), steps = 0
        while p > 1, steps < 32 { if pids.contains(p) { return true }; p = parent(p); steps += 1 }
        return false
    }

    private static func age(_ started: UInt64) -> Double {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t)
        let now = mach_absolute_time()
        return now < started ? 0 : Double(now - started) * Double(t.numer) / Double(t.denom) / 1e9
    }
}

/// Time the Mac has spent asleep, from two of macOS's own clocks: one stops during sleep and the other doesn't.
public enum SleepClock {
    public static var asleep: Double {
        let total = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return total > awake ? Double(total - awake) / 1e9 : 0
    }
}
