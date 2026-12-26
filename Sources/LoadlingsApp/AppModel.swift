import AppKit
import Observation
import LoadlingsCore

/// Runs the engine away from the main thread, one reading at a time.
private final class Worker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "loadlings.sampler", qos: .utility)
    private let sampler = Sampler(networkInterval: 30)
    private var timer: DispatchSourceTimer?
    private let deliver: @Sendable (Snapshot) -> Void

    init(deliver: @escaping @Sendable (Snapshot) -> Void) { self.deliver = deliver }

    func run(every seconds: Double?, network: Double) {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            sampler.networkInterval = network
            guard let seconds else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 100)))
            t.setEventHandler { [self] in if let s = sampler.next() { deliver(s) } }
            t.resume()
            timer = t
        }
    }
}

struct Column: Identifiable, Equatable {
    var id: String
    var name: String
    var value: Double
    var share: Double
    var isHot: Bool
}

@MainActor @Observable
final class AppModel {
    private(set) var state = NotchState.asleep
    private(set) var snapshot: Snapshot?
    private(set) var culprit: Culprit?
    private(set) var isSustained = false
    private(set) var columns: [Column] = []
    var resource = Resource.cpu { didSet { if resource != oldValue { order = []; arrange() } } }
    var layout: NotchLayout

    @ObservationIgnored var onSurface: () -> Void = {}
    @ObservationIgnored var onReading: () -> Void = {}
    @ObservationIgnored private var engine = CulpritEngine()
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var peaks: [(time: Double, usage: Usage)] = []
    @ObservationIgnored private var worker: Worker!
    @ObservationIgnored private var paused = false

    init(layout: NotchLayout) {
        self.layout = layout
        worker = Worker { [weak self] s in Task { @MainActor in self?.receive(s) } }
    }

    func start() { applyRate() }
    func pause(_ on: Bool) { paused = on; applyRate() }

    func enter(_ new: NotchState) {
        let wasIdle = state == .asleep || state == .surfacing
        state = new
        if new == .open { resource = culprit?.resource ?? .cpu; order = []; arrange() }
        if wasIdle != (new == .asleep || new == .surfacing) { applyRate() }
    }

    private func applyRate() {
        let idle = state == .asleep || state == .surfacing
        worker.run(every: paused ? nil : idle ? 5 : 1, network: idle ? 30 : 5)
    }

    private func receive(_ s: Snapshot) {
        snapshot = s
        let now = ProcessInfo.processInfo.systemUptime
        peaks.append((now, s.total))
        peaks.removeAll { now - $0.time > 3600 }
        let surfaced = engine.update(s, at: now, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        culprit = engine.current
        isSustained = engine.isSustained
        arrange()
        onReading()
        if surfaced != nil { onSurface() }
    }

    /// What the Whole Mac bar is measured against.
    var capacity: Double {
        switch resource {
        case .cpu, .gpu: 1
        case .memory: snapshot?.memoryCapacity ?? 1
        default: max(peaks.map { $0.usage[resource] }.max() ?? 0, .leastNonzeroMagnitude)
        }
    }

    /// Up to 8 apps plus "Everything else". Apps hold their places while the panel is open.
    private func arrange() {
        guard state == .open, let s = snapshot else { return }
        let ranked = s.ranked(by: resource), sum = ranked.reduce(0) { $0 + $1.usage[resource] }
        guard sum > 0 else { columns = []; return }
        let worth = ranked.filter { $0.usage[resource] / sum >= 0.004 }
        let near = Set(worth.prefix(10).map(\.app.id))
        order = order.filter(near.contains)
        for a in worth where order.count < 8 && !order.contains(a.app.id) { order.append(a.app.id) }
        // A newcomer that matters takes the place of the smallest app shown.
        for a in worth.prefix(5) where !order.contains(a.app.id) {
            if let last = ranked.last(where: { order.contains($0.app.id) }), let i = order.firstIndex(of: last.app.id) { order[i] = a.app.id }
        }
        let byID = Dictionary(ranked.map { ($0.app.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out = order.compactMap { byID[$0] }.map {
            Column(id: $0.app.id, name: $0.app.name, value: $0.usage[resource], share: $0.usage[resource] / sum,
                   isHot: culprit?.app == $0.app && culprit?.resource == resource)
        }
        let rest = sum - out.reduce(0) { $0 + $1.value }
        if rest / sum > 0.001 { out.append(Column(id: "rest", name: "Other apps", value: rest, share: rest / sum, isHot: false)) }
        columns = out
    }

    // MARK: Words

    var headline: String {
        guard let c = culprit else { return snapshot == nil ? "Waking up" : "All calm" }
        return switch c.resource {
        case .cpu: "\(c.app.name) is using the most CPU"
        case .memory: "\(c.app.name) is filling your memory"
        case .gpu: "\(c.app.name) is working your GPU hard"
        case .disk: "\(c.app.name) is keeping your disk busy"
        case .energy: "\(c.app.name) is draining your battery"
        case .network: "\(c.app.name) is using most of your network"
        }
    }

    var detail: String {
        guard let c = culprit else { return snapshot == nil ? "Taking a first reading." : "Nothing is straining your Mac." }
        let time = c.duration < 5 ? "just now" : "for \(formatDuration(c.duration))"
        return switch c.resource {
        case .cpu, .gpu: "\(c.resource.format(c.value)) of all \(c.resource.title), \(time)"
        case .memory: "\(formatBytes(c.value)) used. Memory has been low \(time)"
        default: "\(c.resource.format(c.value)), \(time)"
        }
    }

    var overall: String {
        guard let s = snapshot else { return "" }
        return "Whole Mac: \(Resource.cpu.format(s.total.cpu)) CPU, \(formatBytes(s.total.memory)) memory"
    }

    var overallForResource: String {
        guard let s = snapshot else { return "" }
        if s.unavailable.contains(resource) { return "Unavailable" }
        let v = resource.format(s.total[resource])
        return switch resource {
        case .cpu, .gpu: "\(v) of \(resource.title) used"
        case .memory: "\(v) of \(formatBytes(s.memoryCapacity)) used"
        default: "\(v) now. Full bar is the last hour's peak, \(resource.format(capacity))"
        }
    }
}
