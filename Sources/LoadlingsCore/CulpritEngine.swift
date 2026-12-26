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
        public var gpu = 0.8
        public var disk = 200.0 * 1_048_576
        /// Watts, and the least share of all apps' energy that counts as dominating it.
        public var energy = 3.0, energyShare = 0.5
        public var cpuSeconds = 30.0, gpuSeconds = 60.0, diskSeconds = 60.0, memorySeconds = 60.0, energySeconds = 300.0
        public var quietSeconds = 900.0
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

    public init(limits: Limits = Limits()) { self.limits = limits }

    /// Feed every snapshot, with a steady clock in seconds. Returns a culprit only when it deserves an interruption.
    public mutating func update(_ s: Snapshot, at now: Double, frontmost: String? = nil) -> Culprit? {
        // After sleep, nothing is known about the gap, so timers start again.
        if let lastUpdate, now - lastUpdate > 60 { since = [:] }
        lastUpdate = now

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
            consider(app, .cpu, app.usage.cpu / limits.cpu)
            consider(app, .disk, app.usage.disk / limits.disk)
            if s.onBattery, app.usage.energy >= s.total.energy * limits.energyShare { consider(app, .energy, app.usage.energy / limits.energy) }
            // Heavy GPU use is expected from the app in front.
            if app.app.id != frontmost { consider(app, .gpu, app.usage.gpu / limits.gpu) }
        }
        // Low memory belongs to the Mac, so blame the biggest app a person could quit.
        if s.pressure != .normal, let big = s.ranked(by: .memory).first(where: { $0.app != .macOS && !ignored.contains($0.app.id) }) {
            // Keep the clock running if another app becomes the biggest.
            let running = since.filter { $0.key.resource == .memory }.map(\.value).min()
            if let running { since[Key(app: big.app.id, resource: .memory)] = running }
            consider(big, .memory, s.pressure == .critical ? 10 : 1)
        }
        since = Dictionary(uniqueKeysWithValues: found.map { ($0.key, now - $0.culprit.duration) })

        func lasted(_ f: (key: Key, culprit: Culprit, severity: Double)) -> Bool {
            switch f.culprit.resource {
            case .cpu: f.culprit.duration >= limits.cpuSeconds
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
        if let before = surfaced[worst.key], now - before.time < limits.quietSeconds, worst.culprit.value < before.value * 1.5 { return nil }
        surfaced[worst.key] = (now, worst.culprit.value)
        return worst.culprit
    }
}
