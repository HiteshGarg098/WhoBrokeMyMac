import Darwin

/// Per-process CPU, memory, energy and disk totals. Processes owned by other users are refused by macOS.
struct ProcessReader {
    private let timebase: (numer: UInt64, denom: UInt64)

    init() {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        timebase = (UInt64(t.numer), UInt64(t.denom))
    }

    func nanos(_ mach: UInt64) -> UInt64 {
        let (q, r) = mach.quotientAndRemainder(dividingBy: timebase.denom)
        return q * timebase.numer + r * timebase.numer / timebase.denom
    }

    func read() -> (readable: [Int32: ProcessCounters], hidden: Int) {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        var out = [Int32: ProcessCounters](minimumCapacity: n), hidden = 0
        for pid in pids.prefix(max(0, n)) where pid > 0 {
            var u = rusage_info_v6()
            let ok = withUnsafeMutablePointer(to: &u) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard ok == 0 else { if errno == EPERM { hidden += 1 }; continue }
            var b = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            let parent = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size ? Int32(bitPattern: b.pbi_ppid) : 1
            out[pid] = ProcessCounters(
                pid: pid, parent: parent, started: u.ri_proc_start_abstime,
                cpuNanos: nanos(u.ri_user_time + u.ri_system_time),
                finishedChildrenNanos: nanos(u.ri_child_user_time + u.ri_child_system_time),
                memoryBytes: u.ri_phys_footprint, energyNanojoules: u.ri_energy_nj,
                diskBytes: u.ri_diskio_bytesread + u.ri_diskio_byteswritten)
        }
        return (out, hidden)
    }
}
