import Darwin
import Foundation
import IOKit.ps

enum SystemReader {
    static func read() -> SystemCounters {
        var s = SystemCounters()
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var load = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) }
        }
        let t = load.cpu_ticks // user, system, idle, nice
        s.cpuBusyTicks = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        s.cpuTotalTicks = s.cpuBusyTicks + UInt64(t.2)

        var vm = vm_statistics64()
        n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        // The same sum Activity Monitor calls "Memory Used": app + wired + compressed.
        let app = UInt64(vm.internal_page_count) - min(UInt64(vm.purgeable_count), UInt64(vm.internal_page_count))
        s.memoryUsed = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * UInt64(getpagesize())
        s.memoryCapacity = sysctl("hw.memsize") ?? 0
        s.pressure = MemoryPressure(rawValue: Int(sysctl("kern.memorystatus_vm_pressure_level", as: Int32.self) ?? 1)) ?? .normal
        s.swapUsed = sysctl("vm.swapusage", as: xsw_usage.self)?.xsu_used ?? 0
        s.networkBytes = interfaceBytes()
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let kind = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            s.onBattery = kind as String == kIOPMBatteryPowerKey
        }
        return s
    }

    static func sysctl<T>(_ name: String, as: T.Type = UInt64.self) -> T? {
        let p = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { p.deallocate() }
        var size = MemoryLayout<T>.size
        return sysctlbyname(name, p, &size, nil, 0) == 0 ? p.pointee : nil
    }

    /// Traffic through physical (en) interfaces. Leaves out loopback, and VPN tunnels whose traffic also crosses en.
    private static func interfaceBytes() -> UInt64? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], len = 0
        guard Darwin.sysctl(&mib, 6, nil, &len, nil, 0) == 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard Darwin.sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return nil }
        var sum: UInt64 = 0, at = 0
        buf.withUnsafeBytes { raw in
            while at + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard h.ifm_msglen > 0 else { break }
                if Int32(h.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= len {
                    let m = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if if_indextoname(UInt32(m.ifm_index), &name) != nil, name[0] == 101, name[1] == 110 {
                        sum += m.ifm_data.ifi_ibytes + m.ifm_data.ifi_obytes
                    }
                }
                at += Int(h.ifm_msglen)
            }
        }
        return sum
    }
}
