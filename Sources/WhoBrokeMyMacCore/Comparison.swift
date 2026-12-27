import Foundation

/// Turns two raw readings into usage. Pure arithmetic, so it can be tested with made-up numbers.
public enum Comparison {
    public static func snapshot(from a: RawSample, to b: RawSample, network: [Int32: Double]? = nil,
                                identify: (ProcessCounters) -> (app: AppIdentity, path: String)) -> Snapshot {
        let seconds = max(Double(b.nanos &- a.nanos) / 1e9, 0.001)
        let busy = delta(a.system.cpuBusyTicks, b.system.cpuBusyTicks)
        let ticks = delta(a.system.cpuTotalTicks, b.system.cpuTotalTicks)
        let cpuTotal = ticks > 0 ? min(1, busy / ticks) : 0
        let coreNanos = seconds * 1e9 * Double(ProcessInfo.processInfo.processorCount)

        // CPU time already counted for processes that have since ended. macOS adds it to the parent, and if the parent ended too,
        // to the parent's parent, so it is set against the nearest one still running.
        func hasEnded(_ pid: Int32) -> Bool { a.processes[pid].map { b.processes[pid]?.started != $0.started } ?? false }
        var seenOfEnded: [Int32: UInt64] = [:]
        for (pid, p) in a.processes where hasEnded(pid) {
            var heir = p.parent, steps = 0
            while hasEnded(heir), steps < 64 { heir = a.processes[heir]!.parent; steps += 1 }
            seenOfEnded[heir, default: 0] += p.cpuNanos + p.finishedChildrenNanos
        }
        // First sight of an old process has no baseline. First sight of a new one starts from zero.
        func base(_ now: ProcessCounters) -> ProcessCounters {
            if let old = a.processes[now.pid], old.started == now.started { return old }
            return now.started > a.machTime ? ProcessCounters(pid: now.pid) : now
        }
        // Time from finished children can arrive long after it was used. It may fill what the running processes left over, and no more.
        var ended: [Int32: Double] = [:], running = 0.0
        for (pid, now) in b.processes {
            let base = base(now)
            running += delta(base.cpuNanos, now.cpuNanos)
            ended[pid] = max(0, delta(base.finishedChildrenNanos, now.finishedChildrenNanos) - Double(seenOfEnded[pid] ?? 0))
        }
        let late = ended.values.reduce(0, +), fits = late > 0 ? min(1, max(0, coreNanos - running) / late) : 1
        var gpu: [Int32: Double] = [:]
        if let before = a.gpuClients, let after = b.gpuClients {
            // A connection opened since the last reading did all its work in between.
            for (id, c) in after { gpu[c.pid, default: 0] += delta(before[id]?.nanos ?? 0, c.nanos) / (seconds * 1e9) }
        }
        var net = network ?? [:]

        var groups: [AppIdentity: AppUsage] = [:]
        for (pid, now) in b.processes {
            let base = base(now)
            var u = Usage()
            u.cpu = (delta(base.cpuNanos, now.cpuNanos) + (ended[pid] ?? 0) * fits) / coreNanos
            u.memory = Double(now.memoryBytes)
            u.energy = delta(base.energyNanojoules, now.energyNanojoules) / 1e9 / seconds
            u.disk = delta(base.diskBytes, now.diskBytes) / seconds
            u.gpu = gpu.removeValue(forKey: pid) ?? 0
            u.network = net.removeValue(forKey: pid) ?? 0
            let (app, path) = identify(now)
            let name = path.split(separator: "/").last.map(String.init) ?? "Process \(pid)"
            groups[app, default: AppUsage(app: app, usage: Usage(), processes: [])].usage += u
            groups[app]!.processes.append(ProcessUsage(pid: pid, started: now.started, name: name, path: path, usage: u))
        }

        var known = Usage()
        for g in groups.values { known += g.usage }
        // Whatever the Mac used beyond the processes we can read belongs to processes macOS keeps private.
        var hidden = Usage()
        hidden.gpu = gpu.values.reduce(0, +)
        hidden.network = net.values.reduce(0, +)
        hidden.cpu = max(0, cpuTotal - known.cpu)
        hidden.memory = max(0, Double(b.system.memoryUsed) - known.memory)
        let disk = zip2(a.system.diskBytes, b.system.diskBytes).map { delta($0, $1) / seconds }
        hidden.disk = max(0, (disk ?? 0) - known.disk)
        groups[.macOS, default: AppUsage(app: .macOS, usage: Usage(), processes: [])].usage += hidden

        var total = known
        total += hidden
        total.cpu = max(cpuTotal, min(1, known.cpu))
        total.memory = Double(b.system.memoryUsed)
        total.gpu = min(1, total.gpu)

        var missing: [Resource] = []
        if a.gpuClients == nil || b.gpuClients == nil { missing.append(.gpu) }
        if network == nil { missing.append(.network) }
        return Snapshot(seconds: seconds, total: total, memoryCapacity: Double(b.system.memoryCapacity),
                        pressure: b.system.pressure, swapUsed: Double(b.system.swapUsed),
                        apps: groups.values.sorted { $0.app.name < $1.app.name },
                        hiddenProcessCount: b.hiddenProcessCount, unavailable: missing, onBattery: b.system.onBattery)
    }

    /// Counters can restart; treat a drop as no change.
    private static func delta(_ a: UInt64, _ b: UInt64) -> Double { b > a ? Double(b - a) : 0 }
    private static func zip2(_ a: UInt64?, _ b: UInt64?) -> (UInt64, UInt64)? { a.flatMap { x in b.map { (x, $0) } } }

    /// Bytes per second for each process between two network readings.
    static func networkRates(from a: NetworkSample, to b: NetworkSample, processes: [Int32: ProcessCounters]) -> [Int32: Double] {
        let seconds = max(Double(b.nanos &- a.nanos) / 1e9, 0.001)
        var rates: [Int32: Double] = [:]
        for (pid, now) in b.bytes {
            let launchedSince = (processes[pid]?.started ?? 0) > a.machTime
            rates[pid] = delta(launchedSince ? 0 : a.bytes[pid] ?? now, now) / seconds
        }
        return rates
    }
}
