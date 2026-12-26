import Foundation
import IOKit

/// GPU time per process, plus system-wide GPU and disk figures, from the I/O Registry.
/// The GPU keys are undocumented, so every lookup may fail and the caller then sees nil.
enum RegistryReader {
    static func gpu() -> (clients: [UInt64: GPUClient]?, busy: Double?) {
        var clients: [UInt64: GPUClient] = [:], busy: Double?, found = false
        each("IOAccelerator") { gpu in
            if let stats = property(gpu, "PerformanceStatistics") as? [String: Any],
               let percent = stats["Device Utilization %"] as? Double { busy = max(busy ?? 0, percent / 100) }
            var it = io_iterator_t()
            guard IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &it) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(it) }
            while case let child = IOIteratorNext(it), child != 0 {
                defer { IOObjectRelease(child) }
                guard let creator = property(child, "IOUserClientCreator") as? String, let pid = pid(from: creator),
                      let usage = property(child, "AppUsage") as? [[String: Any]] else { continue }
                found = true
                var id: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(child, &id)
                let time = usage.reduce(UInt64(0)) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
                clients[id] = GPUClient(pid: pid, nanos: time)
            }
        }
        return (found ? clients : nil, busy)
    }

    /// Bytes read and written by physical disks. Disk images are skipped: their data is already counted beneath them.
    /// `known` remembers which disks are images, because looking that up is slow.
    static func diskBytes(known: inout [UInt64: Bool]) -> UInt64? {
        var sum: UInt64 = 0, found = false
        each("IOBlockStorageDriver") { disk in
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(disk, &id)
            let virtual = known[id] ?? isVirtual(disk)
            known[id] = virtual
            if virtual { return }
            guard let s = property(disk, "Statistics") as? [String: Any] else { return }
            found = true
            for key in ["Bytes (Read)", "Bytes (Write)"] { sum &+= (s[key] as? NSNumber)?.uint64Value ?? 0 }
        }
        return found ? sum : nil
    }

    private static func isVirtual(_ disk: io_registry_entry_t) -> Bool {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let proto = IORegistryEntrySearchCFProperty(disk, kIOServicePlane, "Protocol Characteristics" as CFString, nil, options) as? [String: Any]
        return proto?["Physical Interconnect"] as? String == "Virtual Interface"
    }

    /// "pid 161, WindowServer" -> 161
    static func pid(from creator: String) -> Int32? {
        guard creator.hasPrefix("pid ") else { return nil }
        return Int32(creator.dropFirst(4).prefix { $0.isNumber })
    }

    private static func property(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private static func each(_ cls: String, _ body: (io_registry_entry_t) -> Void) {
        var it = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let e = IOIteratorNext(it), e != 0 { body(e); IOObjectRelease(e) }
    }
}
