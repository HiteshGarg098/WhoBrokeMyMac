import Foundation

public enum Resource: String, CaseIterable, Codable, Sendable {
    case cpu, memory, gpu, energy, network, disk
}

/// Running totals for one process, as read at one moment. Rates come from comparing two of these.
public struct ProcessCounters: Sendable, Equatable {
    public var pid: Int32
    public var parent: Int32
    /// Mach time at launch. Together with the pid it survives pid reuse.
    public var started: UInt64
    public var cpuNanos: UInt64
    /// CPU time of children that have already finished, including their own finished children.
    public var finishedChildrenNanos: UInt64
    public var memoryBytes: UInt64
    public var energyNanojoules: UInt64
    public var diskBytes: UInt64

    public init(pid: Int32, parent: Int32 = 1, started: UInt64 = 0, cpuNanos: UInt64 = 0,
                finishedChildrenNanos: UInt64 = 0, memoryBytes: UInt64 = 0,
                energyNanojoules: UInt64 = 0, diskBytes: UInt64 = 0) {
        self.pid = pid; self.parent = parent; self.started = started; self.cpuNanos = cpuNanos
        self.finishedChildrenNanos = finishedChildrenNanos; self.memoryBytes = memoryBytes
        self.energyNanojoules = energyNanojoules; self.diskBytes = diskBytes
    }
}

/// GPU time used through one connection to the graphics driver. A process can hold several.
public struct GPUClient: Sendable, Equatable {
    public var pid: Int32
    public var nanos: UInt64
    public init(pid: Int32, nanos: UInt64) { self.pid = pid; self.nanos = nanos }
}

public enum MemoryPressure: Int, Codable, Sendable { case normal = 1, warning = 2, critical = 4 }

public struct SystemCounters: Sendable, Equatable {
    public var cpuBusyTicks: UInt64 = 0
    public var cpuTotalTicks: UInt64 = 0
    public var memoryUsed: UInt64 = 0
    public var memoryCapacity: UInt64 = 0
    public var pressure: MemoryPressure = .normal
    public var swapUsed: UInt64 = 0
    public var diskBytes: UInt64?
    public var onBattery = false
    public init() {}
}

/// Bytes moved per process so far. Read less often than the rest, because it costs the most.
public struct NetworkSample: Sendable {
    public var machTime: UInt64
    public var nanos: UInt64
    public var bytes: [Int32: UInt64]
}

/// Everything read at one moment. A nil source means macOS did not provide it.
public struct RawSample: Sendable {
    public var machTime: UInt64
    public var nanos: UInt64
    public var processes: [Int32: ProcessCounters]
    public var hiddenProcessCount: Int
    public var gpuClients: [UInt64: GPUClient]?
    public var system: SystemCounters

    public init(machTime: UInt64, nanos: UInt64, processes: [Int32: ProcessCounters], hiddenProcessCount: Int = 0,
                gpuClients: [UInt64: GPUClient]? = nil, system: SystemCounters) {
        self.machTime = machTime; self.nanos = nanos; self.processes = processes
        self.hiddenProcessCount = hiddenProcessCount; self.gpuClients = gpuClients
        self.system = system
    }
}

/// CPU and GPU: fraction of the whole Mac, 0 to 1. Memory: bytes. Energy: watts. Network and disk: bytes per second.
public struct Usage: Codable, Sendable, Equatable {
    public var cpu = 0.0, memory = 0.0, gpu = 0.0, energy = 0.0, network = 0.0, disk = 0.0
    public init() {}

    public subscript(_ r: Resource) -> Double {
        get {
            switch r {
            case .cpu: cpu; case .memory: memory; case .gpu: gpu
            case .energy: energy; case .network: network; case .disk: disk
            }
        }
        set {
            switch r {
            case .cpu: cpu = newValue; case .memory: memory = newValue; case .gpu: gpu = newValue
            case .energy: energy = newValue; case .network: network = newValue; case .disk: disk = newValue
            }
        }
    }

    static func += (a: inout Usage, b: Usage) { for r in Resource.allCases { a[r] += b[r] } }
}

/// One particular process. The launch time tells it apart from a later process given the same number.
public struct ProcessKey: Codable, Sendable, Hashable {
    public var pid: Int32
    public var started: UInt64
    public init(pid: Int32, started: UInt64) { self.pid = pid; self.started = started }
}

public struct ProcessUsage: Codable, Sendable {
    public var pid: Int32
    /// Mach time at launch.
    public var started: UInt64
    public var key: ProcessKey { ProcessKey(pid: pid, started: started) }
    public var name: String
    public var path: String
    public var usage: Usage
}

public struct AppIdentity: Codable, Sendable, Hashable {
    /// Bundle path, executable path, or "macOS".
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
    /// Two copies of one app can have different names. They are still one app.
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
    public static let macOS = AppIdentity(id: "macOS", name: "macOS")
}

public struct AppUsage: Codable, Sendable {
    public var app: AppIdentity
    public var usage: Usage
    public var processes: [ProcessUsage]
}

public struct Snapshot: Codable, Sendable {
    public var seconds: Double
    public var total: Usage
    public var memoryCapacity: Double
    public var pressure: MemoryPressure
    public var swapUsed: Double
    public var apps: [AppUsage]
    public var hiddenProcessCount: Int
    public var unavailable: [Resource]
    public var onBattery = false
    /// Apps stopping the Mac from sleeping, leaving out WhoBrokeMyMac itself.
    public var awake: [AwakeHolder] = []
    public var claude: [ClaudeSession] = []

    public func ranked(by r: Resource) -> [AppUsage] {
        apps.filter { $0.usage[r] > 0 }.sorted { $0.usage[r] > $1.usage[r] }
    }
}
