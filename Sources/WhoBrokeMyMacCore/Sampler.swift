import Darwin

/// Reads the Mac on demand. Call `next()` repeatedly; each result covers the time since the previous call.
public final class Sampler {
    /// Network figures refresh at most this often, in seconds, and hold their last value in between.
    public var networkInterval: Double

    private let reader = ProcessReader()
    private let grouper = AppGrouper()
    private var disks: [UInt64: Bool] = [:]
    private var last: RawSample?
    private var leftovers = LeftoverWatch()
    private var network: NetworkSample?
    private var networkRates: [Int32: Double]?
    private var networkFailed: UInt64?

    public init(networkInterval: Double = 5) { self.networkInterval = networkInterval }

    public func next() -> Snapshot? {
        let fresh = readNetworkIfDue()
        let now = read()
        defer { last = now }
        // A process that has exited no longer uses the network.
        for pid in last?.processes.keys ?? [:].keys where now.processes[pid] == nil { networkRates?[pid] = nil }
        if let fresh {
            if let network { networkRates = Comparison.networkRates(from: network, to: fresh, processes: now.processes) }
            network = fresh
        }
        guard let last else { return nil }
        grouper.keep(now.processes)
        var s = Comparison.snapshot(from: last, to: now, network: networkRates, identify: identify(last, now))
        s.claude = ClaudeReader.read(now.processes) { Guide.toolName(grouper.identify($0).path) == "claude" }
        var awake: [AppIdentity: Bool] = [:]
        for (pid, screen) in AwakeReader.read() where pid != getpid() {
            // Processes that can't be read belong to macOS.
            let app = now.processes[pid].map { grouper.identify($0).app } ?? .macOS
            awake[app] = (awake[app] ?? false) || screen
        }
        s.awake = awake.map { AwakeHolder(app: $0.key, screen: $0.value) }.sorted { ($0.app == .macOS ? 1 : 0, $0.app.name) < ($1.app == .macOS ? 1 : 0, $1.app.name) }
        return s
    }

    /// The grouper's answer, except that a busy leftover is named instead of being counted as macOS.
    private func identify(_ a: RawSample, _ b: RawSample) -> (ProcessCounters) -> (app: AppIdentity, path: String) {
        let seconds = max(Double(b.nanos &- a.nanos) / 1e9, 0.001)
        func top(_ p: ProcessCounters) -> ProcessKey? { grouper.orphan(p).flatMap { b.processes[$0] }.map { ProcessKey(pid: $0.pid, started: $0.started) } }
        var cores: [ProcessKey: Double] = [:]
        for (pid, p) in b.processes {
            guard let key = top(p) else { continue }
            let before = a.processes[pid].flatMap { $0.started == p.started ? $0.cpuNanos : nil } ?? p.cpuNanos
            cores[key, default: 0] += Double(p.cpuNanos - min(before, p.cpuNanos)) / 1e9 / seconds
        }
        leftovers.update(cores, at: Double(b.nanos) / 1e9, isJob: LeftoverWatch.isBackgroundJob)
        let found = leftovers.found
        return { [grouper] p in
            let known = grouper.identify(p)
            guard !found.isEmpty, let key = top(p), found.contains(key), let first = b.processes[key.pid] else { return known }
            return (LeftoverWatch.identity(key, path: grouper.identify(first).path), known.path)
        }
    }

    private func readNetworkIfDue() -> NetworkSample? {
        let mach = mach_absolute_time(), nanos = reader.nanos(mach)
        if let network, Double(nanos - network.nanos) / 1e9 < networkInterval - 0.05 { return nil }
        if let networkFailed, Double(nanos - networkFailed) / 1e9 < 60 { return nil }
        // After a failure, leave nettop alone for a minute instead of trying at every reading.
        guard let bytes = NetworkReader.read() else { network = nil; networkRates = nil; networkFailed = nanos; return nil }
        networkFailed = nil
        return NetworkSample(machTime: mach, nanos: nanos, bytes: bytes)
    }

    private func read() -> RawSample {
        var system = SystemReader.read()
        system.diskBytes = RegistryReader.diskBytes(known: &disks)
        let mach = mach_absolute_time()
        let p = reader.read()
        return RawSample(machTime: mach, nanos: reader.nanos(mach), processes: p.readable, hiddenProcessCount: p.hidden,
                         gpuClients: RegistryReader.gpu(), system: system)
    }
}
