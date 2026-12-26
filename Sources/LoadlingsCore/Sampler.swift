import Darwin

/// Reads the Mac on demand. Call `next()` repeatedly; each result covers the time since the previous call.
public final class Sampler {
    /// Network figures refresh at most this often, in seconds, and hold their last value in between.
    public var networkInterval: Double

    private let reader = ProcessReader()
    private let grouper = AppGrouper()
    private var disks: [UInt64: Bool] = [:]
    private var last: RawSample?
    private var network: NetworkSample?
    private var networkRates: [Int32: Double]?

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
        var s = Comparison.snapshot(from: last, to: now, network: networkRates, identify: grouper.identify)
        var awake: [AppIdentity: Bool] = [:]
        for (pid, screen) in AwakeReader.read() where pid != getpid() {
            // Processes that can't be read belong to macOS.
            let app = now.processes[pid].map { grouper.identify($0).app } ?? .macOS
            awake[app] = (awake[app] ?? false) || screen
        }
        s.awake = awake.map { AwakeHolder(app: $0.key, screen: $0.value) }.sorted { ($0.app == .macOS ? 1 : 0, $0.app.name) < ($1.app == .macOS ? 1 : 0, $1.app.name) }
        return s
    }

    private func readNetworkIfDue() -> NetworkSample? {
        let mach = mach_absolute_time(), nanos = reader.nanos(mach)
        if let network, Double(nanos - network.nanos) / 1e9 < networkInterval - 0.05 { return nil }
        guard let bytes = NetworkReader.read() else { network = nil; networkRates = nil; return nil }
        return NetworkSample(machTime: mach, nanos: nanos, bytes: bytes)
    }

    private func read() -> RawSample {
        let gpu = RegistryReader.gpu()
        var system = SystemReader.read()
        system.gpuBusy = gpu.busy
        system.diskBytes = RegistryReader.diskBytes(known: &disks)
        let mach = mach_absolute_time()
        let p = reader.read()
        return RawSample(machTime: mach, nanos: reader.nanos(mach), processes: p.readable, hiddenProcessCount: p.hidden,
                         gpuClients: gpu.clients, system: system)
    }
}
