import Foundation

/// The app straining the Mac most, and on what.
public struct Culprit: Sendable, Equatable {
    public var app: AppIdentity
    public var resource: Resource
    public var value: Double
    /// How long it has been over its limit, in seconds.
    public var duration: Double
    public init(app: AppIdentity, resource: Resource, value: Double, duration: Double) { self.app = app; self.resource = resource; self.value = value; self.duration = duration }
}

/// Decides whether an app is a problem, and whether the problem has lasted long enough to interrupt someone.
public struct CulpritEngine: Sendable {
    public struct Limits: Sendable {
        /// Fraction of the whole Mac. 1.5 cores.
        public var cpu = 1.5 / Double(ProcessInfo.processInfo.processorCount)
        /// Half a core. A leftover does nothing useful, so it needn't be heavy to matter.
        public var leftover = 0.5 / Double(ProcessInfo.processInfo.processorCount)
        public var gpu = 0.8
        public var disk = 200.0 * 1_048_576
        /// Watts, and the least share of all apps' energy that counts as dominating it.
        public var energy = 3.0, energyShare = 0.5
        /// Off until the estimate has been checked against another tool. Blaming the wrong app is worse than saying nothing.
        public var blamesEnergy = false
        public var cpuSeconds = 30.0, leftoverSeconds = 300.0, gpuSeconds = 60.0, diskSeconds = 60.0, memorySeconds = 60.0, energySeconds = 300.0
        public var quietSeconds = 900.0
        /// How long memory must be fine before running low counts as a new problem.
        public var recoverySeconds = 600.0
        public init() {}
    }

    private struct Key: Hashable { var app: String, resource: Resource }
    public var limits: Limits
    /// Apps the person has chosen not to hear about.
    public var ignored: Set<String> = []
    /// The worst offender right now, however briefly. Nil means all calm.
    public private(set) var current: Culprit?
    /// True once the current problem has lasted long enough to count.
    public private(set) var isSustained = false
    private var since: [Key: Double] = [:]
    private var surfaced: [Key: (time: Double, value: Double)] = [:]
    private var lastUpdate: Double?
    /// The worst memory pressure already mentioned, and since when memory has been fine again.
    private var toldMemory: MemoryPressure?
    private var memoryFineSince: Double?
    /// The name used when several simulated phones together are the biggest use of memory.
    public static let phones = "Simulated phones"

    /// The biggest use of memory a person could end. Phones count together, or splitting them up would shift the blame to something smaller.
    private func biggest(_ s: Snapshot) -> AppUsage? {
        let apps = s.ranked(by: .memory).filter { $0.app != .macOS && !ignored.contains($0.app.id) }
        let phones = apps.filter { $0.app.simulatedDevice != nil }, sum = phones.reduce(0) { $0 + $1.usage.memory }
        guard phones.count > 1, var all = phones.first, sum > apps[0].usage.memory else { return apps.first }
        // It keeps the biggest phone's id, so "Look inside" opens that one.
        all.app.name = Self.phones; all.usage.memory = sum
        return all
    }

    public init(limits: Limits = Limits()) { self.limits = limits }

    /// Feed every snapshot, with a steady clock in seconds. Returns a culprit only when it deserves an interruption.
    public mutating func update(_ s: Snapshot, at now: Double, frontmost: String? = nil) -> Culprit? {
        // After sleep, nothing is known about the gap, so timers start again.
        if let lastUpdate, now - lastUpdate > 60 { since = [:] }
        lastUpdate = now

        if s.pressure == .normal {
            memoryFineSince = memoryFineSince ?? now
            if now - memoryFineSince! >= limits.recoverySeconds { toldMemory = nil }
        } else { memoryFineSince = nil }

        var found: [(key: Key, culprit: Culprit, severity: Double)] = []
        func consider(_ app: AppUsage, _ r: Resource, _ severity: Double) {
            let key = Key(app: app.app.id, resource: r)
            // Once over the limit, it must fall clearly below it to count as finished.
            guard severity >= (since[key] == nil ? 1 : 0.8) else { return }
            let start = since[key] ?? now
            found.append((key, Culprit(app: app.app, resource: r, value: app.usage[r], duration: now - start), severity))
        }
        let apps = s.apps.filter { !ignored.contains($0.app.id) }
        for app in apps {
            consider(app, .cpu, app.usage.cpu / (app.app.isLeftover ? limits.leftover : limits.cpu))
            consider(app, .disk, app.usage.disk / limits.disk)
            if limits.blamesEnergy, s.onBattery, app.usage.energy >= s.total.energy * limits.energyShare { consider(app, .energy, app.usage.energy / limits.energy) }
            // Heavy GPU use is expected from the app in front.
            if app.app.id != frontmost { consider(app, .gpu, app.usage.gpu / limits.gpu) }
        }
        // Low memory belongs to the Mac, so blame the biggest app a person could quit.
        if s.pressure != .normal, let big = biggest(s) {
            // Keep the clock running if another app becomes the biggest.
            let running = since.filter { $0.key.resource == .memory }.map(\.value).min()
            if let running { since[Key(app: big.app.id, resource: .memory)] = running }
            consider(big, .memory, s.pressure == .critical ? 10 : 1)
        }
        since = Dictionary(found.map { ($0.key, now - $0.culprit.duration) }, uniquingKeysWith: min)

        func lasted(_ f: (key: Key, culprit: Culprit, severity: Double)) -> Bool {
            switch f.culprit.resource {
            case .cpu: f.culprit.duration >= (f.culprit.app.isLeftover ? limits.leftoverSeconds : limits.cpuSeconds)
            case .gpu: f.culprit.duration >= limits.gpuSeconds
            case .disk: f.culprit.duration >= limits.diskSeconds
            case .memory: s.pressure == .critical || f.culprit.duration >= limits.memorySeconds
            case .energy: f.culprit.duration >= limits.energySeconds
            case .network: false
            }
        }
        // A lasting problem outranks a brief spike.
        let worst = found.max { (lasted($0) ? 1 : 0, $0.severity) < (lasted($1) ? 1 : 0, $1.severity) }
        current = worst?.culprit
        isSustained = worst.map(lasted) ?? false
        guard let worst, isSustained else { return nil }
        // Memory can stay low all day. Say so once, and again only if it turns critical or comes back after a real recovery.
        if worst.key.resource == .memory {
            if let toldMemory, toldMemory == .critical || s.pressure != .critical { return nil }
            toldMemory = s.pressure
            return worst.culprit
        }
        let before = surfaced[worst.key]
        if let before, now - before.time < limits.quietSeconds, worst.culprit.value < before.value * 1.5 { return nil }
        surfaced[worst.key] = (now, worst.culprit.value)
        return worst.culprit
    }
}
